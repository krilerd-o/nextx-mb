// Manual tool (not part of `flutter test`): the app's resumable chat upload against a local NEXTX backend.
// QA_TOKEN_FILE=… QA_ROOM=<a room I am in> [QA_BASE=http://127.0.0.1:3001] flutter test test_live/chat_upload_live_test.dart
// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/chat_picked_file.dart';
import 'package:nextx_mobile/services/api_client.dart';

void main() {
  testWidgets('big file from disk: chunked, cut off mid-way, resumed, same bytes on the server (live)', (tester) async {
    await tester.runAsync(() async {
      HttpOverrides.global = null; // real network
      final env = Platform.environment;
      final token = File(env['QA_TOKEN_FILE']!).readAsStringSync().trim();
      final room = env['QA_ROOM'] ?? '54';
      final base = env['QA_BASE'] ?? 'http://127.0.0.1:3001';
      final api = ApiClient()..attachSession(baseUrl: base, accessToken: token, businessId: '1');

      // 21 MB on disk (3 chunks), different every run
      final dir = await Directory.systemTemp.createTemp('live-up');
      final seed = DateTime.now().microsecondsSinceEpoch;
      final data = Uint8List(21 * 1024 * 1024 + 123);
      for (var i = 0; i < data.length; i++) {
        data[i] = (i * 7 + seed + (i >> 12)) & 0xff;
      }
      final file = File('${dir.path}/วิดีโอหน้างาน $seed.mp4')..writeAsBytesSync(data);
      final picked = ChatPickedFile(path: file.path, name: file.uri.pathSegments.last);
      expect(picked.inMemory, isFalse);

      // 1st try: the connection "drops" once the first chunk is up
      final cancel = CancelToken();
      var cutAt = -1;
      try {
        await api.uploadChatFileChunked(room, picked, cancel: cancel, onProgress: (s, t) {
          if (s >= 12 * 1024 * 1024 && !cancel.isCancelled) {
            cutAt = s;
            cancel.cancel('cut');
          }
        });
        fail('should have been cut off');
      } catch (e) {
        print('[cut] after $cutAt bytes: ${e.runtimeType}');
      }
      expect(picked.inMemory, isFalse, reason: 'the file was read by ranges, never loaded whole');

      // 2nd try (as after an app restart: a new picked file for the same path) continues on the server
      final again = ChatPickedFile(path: file.path, name: picked.name);
      final seen = <int>[];
      final r = await api.uploadChatFileChunked(room, again, onProgress: (s, _) => seen.add(s));
      print('[resume] first offset ${seen.first}, result ${r['file_path']} ${r['file_size']} ${r['mime_type']}');
      expect(seen.first, greaterThanOrEqualTo(8 * 1024 * 1024), reason: 'resumed after the committed first chunk, not started over');
      expect(r['file_name'], picked.name);
      expect(r['file_size'], data.length);

      // the stored file is byte-for-byte the same
      List<int>? got;
      for (final url in api.chatFileUrls('${r['file_path']}')) {
        try {
          got = await api.downloadChatFile(url);
          print('[download] $url');
          break;
        } catch (e) {
          print('[download] $url → $e');
        }
      }
      if (got == null) fail('the stored file could not be downloaded');
      expect(got.length, data.length);
      expect(listEquals(got, data), isTrue, reason: 'same bytes on the server');
      print('[bytes] ${got.length} identical');

      // and it can be sent in a message
      final msg = await api.postChatMessage(room, 'ไฟล์ใหญ่จากมือถือ (ทดสอบ)', attachments: [r], sourceUi: 'camp');
      print('[message] ${msg['id']} with ${(msg['attachments'] as List?)?.length} attachment');
      await dir.delete(recursive: true);
    });
  });
}
