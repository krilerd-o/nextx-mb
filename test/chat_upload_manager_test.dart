import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/chat_picked_file.dart';
import 'package:nextx_mobile/core/chat_upload_jobs.dart';
import 'package:nextx_mobile/core/nx_network.dart';
import 'package:nextx_mobile/services/api_client.dart';
import 'package:nextx_mobile/services/api_exceptions.dart';
import 'package:nextx_mobile/services/chat_outbox.dart';
import 'package:nextx_mobile/services/chat_upload_manager.dart';

import 'support/fake_api.dart';

Uint8List _b(int n) => Uint8List(n)..fillRange(0, n, 7);

class _KeepAlive implements ChatUploadKeepAlive {
  final updates = <String>[];
  var stops = 0;
  final notes = <String>[];

  @override
  Future<void> update({required String title, required String body, required int percent}) async => updates.add('$title|$body');

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> notify(String title, String body) async => notes.add('$title|$body');
}

/// One file upload the test finishes / fails by hand.
class _Call {
  _Call(this.file, this.progress, this.cancel) {
    cancel.whenCancel.then((e) {
      if (!done.isCompleted) done.completeError(e);
    });
  }
  final ChatPickedFile file;
  final void Function(int, int) progress;
  final CancelToken cancel;
  final done = Completer<Map<String, dynamic>>();

  void ok() => done.complete({'file_path': 'chat/${file.name}', 'file_name': file.name, 'file_size': file.size});
  void fail(Object e) => done.completeError(e);
}

Future<void> _tick([int n = 5]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late ChatUploadManager m;
  late _KeepAlive alive;
  late List<_Call> calls;
  late FakeNextxAdapter adapter;
  late ApiClient api;
  late bool background;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ChatOutbox.instance.resetForTest();
    NxNetwork.instance.online.value = true;
    m = ChatUploadManager.instance..resetForTest();
    alive = _KeepAlive();
    calls = [];
    background = false;
    m
      ..keepAlive = alive
      ..backoff = const [Duration(milliseconds: 1)]
      ..inBackground = (() => background)
      ..uploader = (api, roomId, f, progress, cancel) {
        final c = _Call(f, progress, cancel);
        calls.add(c);
        return c.done.future;
      };
    adapter = FakeNextxAdapter({
      'POST /api/chat/rooms/54/messages': {'id': 501, 'room_id': 54, 'body': 'หน้างาน'},
    });
    api = ApiClient()..debugSetHttpAdapter(adapter);
    await m.attach(api, 'srv_1|b1');
  });

  tearDown(() => m.resetForTest());

  Map<String, dynamic> lastMessage() {
    final post = adapter.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/chat/rooms/54/messages');
    return Map<String, dynamic>.from((post.data is String ? jsonDecode(post.data as String) : post.data) as Map);
  }

  test('files go up one at a time, then one message with all of them (in picked order)', () async {
    final job = await m.enqueue(roomId: '54', roomName: 'ทีมขาย', text: 'หน้างาน', files: [
      ChatPickedFile(bytes: _b(10), name: 'a.jpg'),
      ChatPickedFile(bytes: _b(20), name: 'b.pdf'),
    ]);
    await _tick();
    expect(calls.map((c) => c.file.name), ['a.jpg']); // one at a time
    expect(job.items.first.status, ChatUploadStatus.uploading);
    expect(alive.updates, isNotEmpty); // foreground service / iOS task on while working
    calls.first.progress(5, 10);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(job.items.first.sent, 5);
    calls.first.ok();
    await _tick();
    expect(calls.map((c) => c.file.name), ['a.jpg', 'b.pdf']);
    calls.last.ok();
    await _tick(10);
    expect(m.jobs, isEmpty);
    final msg = lastMessage();
    expect(msg['body'], 'หน้างาน');
    expect((msg['attachments'] as List).map((a) => a['file_path']), ['chat/a.jpg', 'chat/b.pdf']);
    expect(alive.stops, greaterThan(0)); // nothing left: the service stops
    expect(await ChatUploadJobs.loadAll('srv_1|b1'), isEmpty);
  });

  test('pause stops the file, resume carries on; other files go meanwhile', () async {
    final job = await m.enqueue(roomId: '54', files: [
      ChatPickedFile(bytes: _b(10), name: 'big.mov'),
      ChatPickedFile(bytes: _b(10), name: 'small.jpg'),
    ]);
    await _tick();
    final big = job.items.first;
    await m.pause(big);
    expect(calls.first.cancel.isCancelled, isTrue);
    expect(big.status, ChatUploadStatus.paused);
    await _tick();
    expect(calls.last.file.name, 'small.jpg'); // next file started
    calls.last.ok();
    await _tick();
    expect(adapter.calls.where((c) => c.path.endsWith('/messages')), isEmpty); // waits for the paused one
    await m.resume(big);
    await _tick();
    expect(calls.last.file.name, 'big.mov');
    calls.last.ok();
    await _tick(10);
    expect((lastMessage()['attachments'] as List).map((a) => a['file_name']), ['big.mov', 'small.jpg']);
  });

  test('a refused file stays with its error until retried or removed; removing sends the rest', () async {
    final job = await m.enqueue(roomId: '54', files: [
      ChatPickedFile(bytes: _b(10), name: 'huge.zip'),
      ChatPickedFile(bytes: _b(10), name: 'ok.jpg'),
    ]);
    await _tick();
    calls.first.fail(ApiException(413, 'ไฟล์ใหญ่เกินกำหนด'));
    await _tick();
    final huge = job.items.first;
    expect(huge.status, ChatUploadStatus.error);
    expect(huge.retryable, isFalse);
    expect(calls.length, 2); // not retried by itself
    calls.last.ok();
    await _tick();
    expect(adapter.calls.where((c) => c.path.endsWith('/messages')), isEmpty);
    await m.remove(huge);
    await _tick(10);
    expect((lastMessage()['attachments'] as List).map((a) => a['file_name']), ['ok.jpg']);
  });

  test('network errors are retried, and with no network the file waits and goes on when back online', () async {
    final job = await m.enqueue(roomId: '54', files: [ChatPickedFile(bytes: _b(10), name: 'a.jpg')]);
    await _tick();
    calls.last.fail(ApiException(0, 'connection reset'));
    await _tick();
    expect(calls.length, 2); // retried after the backoff
    NxNetwork.instance.online.value = false;
    calls.last.fail(ApiException(0, 'no network'));
    await _tick();
    expect(job.items.single.status, ChatUploadStatus.error);
    expect(job.items.single.error, contains('สัญญาณ'));
    NxNetwork.instance.online.value = true;
    await _tick();
    expect(calls.length, 3);
    calls.last.ok();
    await _tick(10);
    expect(m.jobs, isEmpty);
  });

  test('cancel drops the job: nothing is sent and nothing kept', () async {
    final job = await m.enqueue(roomId: '54', files: [ChatPickedFile(bytes: _b(10), name: 'a.jpg')]);
    await _tick();
    await m.cancel(job);
    expect(calls.single.cancel.isCancelled, isTrue);
    await _tick();
    expect(m.jobs, isEmpty);
    expect(adapter.calls.where((c) => c.path.endsWith('/messages')), isEmpty);
    expect(await ChatUploadJobs.loadAll('srv_1|b1'), isEmpty);
  });

  test('after an app restart the kept job carries on by itself (no room open); a cleaned-away file waits to be removed', () async {
    final dir = await Directory.systemTemp.createTemp('mgr');
    final f = File('${dir.path}/site.pdf')..writeAsBytesSync(_b(30));
    final job = await m.enqueue(roomId: '54', roomName: 'ทีมขาย', text: 'ต่อ', files: [
      ChatPickedFile(path: f.path, name: 'site.pdf'),
      ChatPickedFile(path: '${dir.path}/gone.mov', name: 'gone.mov', size: 10),
    ]);
    await _tick();
    final key = job.key;
    // the app is killed
    m.resetForTest();
    calls.clear();
    m
      ..keepAlive = alive
      ..inBackground = (() => true)
      ..uploader = (api, roomId, file, progress, cancel) {
        final c = _Call(file, progress, cancel);
        calls.add(c);
        return c.done.future;
      };
    await m.attach(api, 'srv_1|b1'); // app start (AppConfig._connectRealtime)
    await _tick();
    final back = m.jobs.single;
    expect(back.key, key);
    expect(back.items.map((i) => '${i.name}:${i.status.name}'), ['site.pdf:uploading', 'gone.mov:error']);
    calls.single.ok();
    await _tick();
    await m.remove(back.items.last);
    await _tick(10);
    expect(lastMessage()['body'], 'ต่อ');
    expect(alive.notes.last, contains('ทีมขาย')); // "files sent" while in the background
    await dir.delete(recursive: true);
  });

  test('an open room sends the finished job itself', () async {
    final got = <Map<String, dynamic>>[];
    Future<void> deliver(Map<String, dynamic> item) async => got.add(item);
    m.attachRoom('54', null, deliver);
    await m.enqueue(roomId: '54', files: [ChatPickedFile(bytes: _b(10), name: 'a.jpg')], replyToId: '9', mentionIds: const [3]);
    await _tick();
    calls.single.ok();
    await _tick(10);
    expect(got.single['reply_to_id'], '9');
    expect(got.single['mention_ids'], [3]);
    expect((await ChatOutbox.instance.all()).single['client_msg_id'], got.single['client_msg_id']); // kept until sent
    m.detachRoom('54', null, deliver);
  });
}
