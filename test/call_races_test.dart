// Calls from the Communication menu: races that crashed or broke calls.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/services/calls/call_media.dart';
import 'package:nextx_mobile/services/calls/call_service.dart';

import 'r40_call_test.dart' show FakeSignaling, FakeMedia, FakePeer;

const _id = '7b2f5d7e-2222-4c4c-9a9a-123456789abc';

/// Opening the mic waits until [gate] completes (permission dialog on screen).
class SlowMedia extends FakeMedia {
  final gate = Completer<void>();
  @override
  Future<bool> openLocal({required bool video}) async {
    await gate.future;
    return super.openLocal(video: video);
  }
}

/// createPeer takes a moment, like the native call.
class SlowPeerMedia extends FakeMedia {
  @override
  Future<CallPeer> createPeer(List<Map<String, dynamic>> iceServers, {bool relayOnly = false}) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final p = FakePeer();
    peers.add(p);
    return p;
  }
}

Map<String, dynamic> _call() => {'call_id': _id, 'chat_room_id': 1, 'room_name': 'R', 'media': 'audio', 'caller_id': 3, 'caller_name': 'Me', 'invitees': const []};

Future<void> _flush() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('hang up while the mic is opening: mic released, no ghost call on the server', () async {
    final sig = FakeSignaling();
    final media = SlowMedia();
    final svc = CallService(signaling: sig, media: () => media, myUserId: '3');
    sig.acks['rtc:start'] = {'ok': true, 'call': _call()};
    final f = svc.start(roomId: '1', roomTitle: 'R', video: false);
    await _flush();
    expect(svc.phase, CallPhase.outgoing);
    expect(svc.media, isNull, reason: 'no mic yet → no call notification (Android 14 microphone service)');
    await svc.hangUp();
    media.gate.complete();
    expect(await f, 'cancelled');
    expect(media.closed, isTrue);
    expect(svc.media, isNull);
    expect(svc.phase, CallPhase.idle);
    expect(sig.sent('rtc:start'), isEmpty, reason: 'call never started on the server');
  });

  test('double tap on answer accepts once', () async {
    final sig = FakeSignaling();
    var opened = 0;
    final svc = CallService(
      signaling: sig,
      media: () {
        opened++;
        return FakeMedia();
      },
      myUserId: '3',
    );
    sig.push('rtc:ring', {..._call(), 'caller_id': 4, 'caller_name': 'Other'});
    await _flush();
    sig.acks['rtc:accept'] = {'ok': true, 'call': {..._call(), 'caller_id': 4}, 'peers': const [], 'ice': {'ice_servers': []}};
    await Future.wait([svc.accept(), svc.accept()]);
    expect(opened, 1);
    expect(sig.sent('rtc:accept').length, 1);
    expect(svc.phase, CallPhase.active);
    expect(svc.accepting, isFalse);
  });

  test('joined + first offer at the same time → one peer connection', () async {
    final sig = FakeSignaling();
    final media = SlowPeerMedia();
    final svc = CallService(signaling: sig, media: () => media, myUserId: '3');
    sig.acks['rtc:start'] = {'ok': true, 'call': _call(), 'ice': {'ice_servers': []}};
    await svc.start(roomId: '1', roomTitle: 'R', video: false);
    sig.push('rtc:joined', {'call_id': _id, 'user_id': 2, 'socket_id': 'sB', 'name': 'B'});
    sig.push('rtc:signal', {'call_id': _id, 'from_socket_id': 'sB', 'from_user_id': 2, 'data': {'type': 'offer', 'sdp': 'o'}});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await _flush();
    expect(media.peers.length, 1);
    expect(svc.participants.keys, ['sB']);
    expect(media.peers.single.log, contains('answer'));
  });
}
