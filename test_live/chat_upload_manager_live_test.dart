// Manual tool (not part of `flutter test`): the app-wide upload manager against a local NEXTX backend —
// pause a big file mid-upload, resume, the message goes out with every file, bytes identical.
// QA_TOKEN_FILE=… QA_ROOM=<a room I am in> [QA_BASE=http://127.0.0.1:3001] flutter test test_live/chat_upload_manager_live_test.dart
// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/chat_picked_file.dart';
import 'package:nextx_mobile/core/chat_upload_jobs.dart';
import 'package:nextx_mobile/services/api_client.dart';
import 'package:nextx_mobile/services/chat_outbox.dart';
import 'package:nextx_mobile/services/chat_upload_manager.dart';

class _Keep implements ChatUploadKeepAlive {
  final log = <String>[];
  @override
  Future<void> update({required String title, required String body, required int percent}) async => log.add('on $body');
  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> notify(String title, String body) async => log.add('notify $title $body');
}

void main() {
  testWidgets('manager: pause mid-upload, resume, message with all files, same bytes (live)', (tester) async {
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      final env = Platform.environment;
      final token = File(env['QA_TOKEN_FILE']!).readAsStringSync().trim();
      final room = env['QA_ROOM'] ?? '54';
      final base = env['QA_BASE'] ?? 'http://127.0.0.1:3001';
      final api = ApiClient()..attachSession(baseUrl: base, accessToken: token, businessId: '1');
      final m = ChatUploadManager.instance..resetForTest();
      final keep = _Keep();
      m.keepAlive = keep;
      m.inBackground = () => true; // as if the screen were off
      ChatOutbox.instance.resetForTest();
      await m.attach(api, 'live|b1');

      final dir = await Directory.systemTemp.createTemp('live-mgr');
      final seed = DateTime.now().microsecondsSinceEpoch;
      final big = Uint8List(26 * 1024 * 1024 + 77);
      for (var i = 0; i < big.length; i++) {
        big[i] = (i * 13 + seed + (i >> 10)) & 0xff;
      }
      final bigFile = File('${dir.path}/วิดีโอ $seed.mp4')..writeAsBytesSync(big);
      final small = File('${dir.path}/ใบงาน $seed.txt')..writeAsStringSync('ใบงานทดสอบ $seed');

      final sent = Completer<Map<String, dynamic>>();
      final sub = ChatOutbox.instance.sent.listen((s) {
        if (!sent.isCompleted) sent.complete(s.message);
      });
      final job = await m.enqueue(roomId: room, roomName: 'ห้องทดสอบ', text: 'ส่งจากตัวจัดการอัปโหลด $seed', sourceUi: 'camp', files: [
        ChatPickedFile(path: bigFile.path, name: bigFile.uri.pathSegments.last),
        ChatPickedFile(path: small.path, name: small.uri.pathSegments.last),
      ]);
      final bigItem = job.items.first;
      // pause once 10 MB are up
      while (bigItem.sent < 10 * 1024 * 1024) {
        if (bigItem.status == ChatUploadStatus.error) fail('upload failed: ${bigItem.error}');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await m.pause(bigItem);
      final pausedAt = bigItem.sent;
      print('[pause] at $pausedAt bytes; status ${bigItem.status.name}');
      // the small file goes meanwhile
      while (job.items.last.status != ChatUploadStatus.done) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      print('[small] done while the big one is paused');
      final kept = await ChatUploadJobs.loadAll('live|b1');
      print('[kept] ${kept.single.items.map((i) => '${i.name}:${i.status.name}').join(', ')}');
      await m.resume(bigItem);
      final firstAfter = Completer<int>();
      void watch() {
        if (bigItem.status == ChatUploadStatus.uploading && bigItem.sent > 0 && !firstAfter.isCompleted) firstAfter.complete(bigItem.sent);
      }

      m.addListener(watch);
      final resumedFrom = await firstAfter.future.timeout(const Duration(seconds: 30));
      m.removeListener(watch);
      print('[resume] first progress after resume: $resumedFrom bytes (paused at $pausedAt)');
      expect(resumedFrom, greaterThanOrEqualTo(8 * 1024 * 1024), reason: 'continued from the server bytes, not from zero');

      final msg = await sent.future.timeout(const Duration(minutes: 2));
      await sub.cancel();
      final atts = (msg['attachments'] as List).cast<Map>();
      print('[message] ${msg['id']}: ${atts.map((a) => '${a['file_name']} ${a['file_size']}').join(' | ')}');
      expect(atts.map((a) => a['file_name']), [bigFile.uri.pathSegments.last, small.uri.pathSegments.last]);
      expect(m.jobs, isEmpty);
      expect(await ChatUploadJobs.loadAll('live|b1'), isEmpty);

      List<int>? got;
      for (final url in api.chatFileUrls('${atts.first['file_path']}')) {
        try {
          got = await api.downloadChatFile(url);
          break;
        } catch (_) {}
      }
      expect(got != null && listEquals(got, big), isTrue, reason: 'same bytes on the server');
      print('[bytes] ${got!.length} identical');
      print('[keep-alive] ${keep.log.where((l) => !l.startsWith('on ')).join(' | ')} (updates: ${keep.log.where((l) => l.startsWith('on ')).length})');
      m.resetForTest();
      await dir.delete(recursive: true);
    });
  });
}
