// Manual tool (not part of `flutter test`): the app's ApiClient against a local NEXTX backend on MongoDB
// (Camp / `/api/chat`), seeded with rooms and messages. Checks what the chat screens assume of the API.
// The room needs a recent message sent from the web Camp composer (it carries Block Kit `blocks`).
// QA_TOKEN_FILE=… [QA_ROOM=1 QA_THREAD_ROOT=181] flutter test test_live/camp_mongo_live_test.dart
// People search + chat file links only (any room I am in):
// QA_TOKEN_FILE=… QA_ROOM=… [QA_PEOPLE_Q=camp] flutter test test_live/camp_mongo_live_test.dart --plain-name 'people search'
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:dio/dio.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/chat_rules.dart';
import 'package:nextx_mobile/services/api_client.dart';

void main() {
  testWidgets('Camp chat API (Mongo) live', (tester) async {
    await tester.runAsync(() async {
      HttpOverrides.global = null; // real network
      final env = Platform.environment;
      final token = File(env['QA_TOKEN_FILE']!).readAsStringSync().trim();
      final room = env['QA_ROOM'] ?? '1';
      final root = env['QA_THREAD_ROOT'] ?? '181';
      final api = ApiClient()..attachSession(baseUrl: 'http://127.0.0.1:4000', accessToken: token, businessId: '1');

      // rooms
      final rooms = await api.getChatRooms();
      expect(rooms.any((r) => '${r['id']}' == room), isTrue, reason: 'room $room in my list');

      // newest window, then older (before) and newer (after) pages, then a window around one message
      final latest = await api.getChatMessageWindow(room, limit: 20);
      print('[window] latest ${latest.items.length} more_before=${latest.hasMoreBefore} last_read=${latest.myLastReadMessageId}');
      expect(latest.items, isNotEmpty);
      expect(latest.hasMoreBefore, isTrue);
      final older = await api.getChatMessageWindow(room, limit: 20, before: '${latest.items.first['created_at']}');
      final latestIds = latest.items.map((m) => '${m['id']}').toSet();
      expect(older.items, isNotEmpty);
      expect(older.items.every((m) => !latestIds.contains('${m['id']}')), isTrue, reason: 'before → no overlap');
      final newer = await api.getChatMessageWindow(room, limit: 20, after: '${older.items.last['created_at']}');
      expect(newer.items.map((m) => '${m['id']}'), contains('${latest.items.first['id']}'));
      final focusId = '${older.items[older.items.length ~/ 2]['id']}';
      final around = await api.getChatMessageWindow(room, limit: 20, focusMessageId: focusId);
      expect(around.items.map((m) => '${m['id']}'), contains(focusId));
      expect(around.hasMoreAfter, isTrue, reason: 'a window in the middle has newer pages');
      print('[window] older ${older.items.length}, around $focusId: ${around.items.length} (more_after=${around.hasMoreAfter})');

      // one message (link previews)
      final one = await api.getChatMessage(room, focusId);
      expect('${(one['message'] ?? one)['id']}', focusId);

      // send twice with the same client_msg_id → one message
      final cid = 'mb-live-${DateTime.now().millisecondsSinceEpoch}';
      final a = await api.postChatMessage(room, 'mobile live ทดสอบ $cid', clientMsgId: cid);
      final b = await api.postChatMessage(room, 'mobile live ทดสอบ $cid', clientMsgId: cid);
      String idOf(Map<String, dynamic> m) => '${m['id'] ?? (m['message'] is Map ? (m['message'] as Map)['id'] : '')}';
      print('[send] ${idOf(a)} / ${idOf(b)} duplicate=${b['duplicate']}');
      expect(idOf(a), isNotEmpty);
      expect(idOf(b), idOf(a));
      final after = await api.getChatMessageWindow(room, limit: 10);
      expect(after.items.where((m) => '${m['body']}'.contains(cid)).length, 1);

      // mark unread from a message → the server's read pointer and count
      final unread = await api.markChatUnread(room, focusId);
      print('[unread] $unread');
      expect(unread.containsKey('last_read_message_id'), isTrue);
      expect((unread['unread_count'] as num?) ?? 0, greaterThan(0));
      final w2 = await api.getChatMessageWindow(room, limit: 5);
      expect(w2.myLastReadMessageId, '${unread['last_read_message_id']}');

      // thread follow on / off, read back from the thread window
      await api.setChatThreadFollow(room, root, follow: true);
      expect((await api.getChatMessageWindow(room, threadRoot: root)).threadFollowing, isTrue);
      await api.setChatThreadFollow(room, root, follow: false);
      expect((await api.getChatMessageWindow(room, threadRoot: root)).threadFollowing, isFalse);
      await api.setChatThreadFollow(room, root, follow: true);

      // presence
      final p = await api.setPresence(status: 'online', statusMessage: 'mobile live');
      print('[presence] $p');

      // Block Kit rich_text from the web composer parses into paragraphs on the phone
      final withBlocks = [...latest.items, ...older.items].where((m) => m['blocks'] is List && (m['blocks'] as List).isNotEmpty).toList();
      print('[blocks] ${withBlocks.length} messages with blocks');
      expect(withBlocks, isNotEmpty, reason: 'messages sent from the web Camp composer carry blocks');
      final parsed = chatParseBlocks(withBlocks.first['blocks']);
      expect(parsed.any((x) => x['type'] == 'rich_text' && '${x['plain']}'.trim().isNotEmpty), isTrue);
      print('[blocks] "${parsed.firstWhere((x) => x['type'] == 'rich_text')['plain']}"');
    });
  });

  testWidgets('people search and chat file links (live)', (tester) async {
    await tester.runAsync(() async {
      HttpOverrides.global = null; // real network
      final env = Platform.environment;
      final token = File(env['QA_TOKEN_FILE']!).readAsStringSync().trim();
      final room = env['QA_ROOM'] ?? '1';
      final api = ApiClient()..attachSession(baseUrl: 'http://127.0.0.1:4000', accessToken: token, businessId: '1');

      // the picker's server search: one word, matched on name / email / username
      final q = env['QA_PEOPLE_Q'] ?? 'camp';
      final found = await api.getUsers(q: q, limit: 20);
      print('[people] q=$q → ${found.length}: ${found.take(5).map((u) => '${u['id']}:${u['first_name']} ${u['last_name']}').join(', ')}');
      expect(found, isNotEmpty);
      expect(found.every((u) => chatUserMatchesWords(u, [q])), isTrue, reason: 'what the server found also passes the local filter');

      // a picture as the chat screens load it: the first candidate URL, no Authorization header (like an image widget)
      final png = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 8, 0, 0, 0, 8, 8, 2, 0, 0, 0, 75, 109, 41, 220, 0, 0, 0, 22, 73, 68, 65, 84, 120, 156, 99, 252, 207, 192, 0, 21, 48, 49, 17, 6, 70, 21, 0, 0, 192, 132, 1, 13, 247, 89, 234, 245, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130];
      final up = await api.uploadChatFile(room, MultipartFile.fromBytes(png, filename: 'live ภาพ.png'));
      print('[upload] ${up['file_path']} "${up['file_name']}"');
      await api.ensureChatFileToken();
      final urls = api.chatFileUrls('${up['file_path']}');
      print('[file] first url: ${urls.first.replaceFirst(RegExp(r'ft=[^&]+'), 'ft=…')}');
      final http = HttpClient();
      Future<int> status(String u) async => (await (await http.getUrl(Uri.parse(u))).close()).statusCode;
      expect(await status(urls.first), 200, reason: 'loads without a header');
      if (urls.first.contains('ft=')) {
        print('[file] server requires a file token: /uploads → ${await status(urls.last)}');
        expect(await status(urls.first.replaceFirst(RegExp(r'\?ft=.*'), '')), 401, reason: 'no token → 401');
      }
      http.close();
    });
  });
}
