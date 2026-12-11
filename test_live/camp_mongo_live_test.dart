// Manual tool (not part of `flutter test`): the app's ApiClient against a local NEXTX backend on MongoDB
// (Camp / `/api/chat`): people search, sending with client_msg_id, chat file links.
// QA_TOKEN_FILE=… QA_ROOM=<a room I am in> [QA_PEOPLE_Q=camp] flutter test test_live/camp_mongo_live_test.dart
// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member
import 'dart:io';

import 'package:dio/dio.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/chat_people_search.dart';
import 'package:nextx_mobile/services/api_client.dart';
import 'package:nextx_mobile/services/chat_outbox.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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

      // the same client_msg_id twice (a retry after a lost answer) → one message
      final cid = 'mb-live-${DateTime.now().millisecondsSinceEpoch}';
      final a = await api.postChatMessage(room, 'mobile live $cid', clientMsgId: cid);
      final b = await api.postChatMessage(room, 'mobile live $cid', clientMsgId: cid);
      print('[send] ${a['id']} / ${b['id']}');
      expect('${b['id']}', '${a['id']}');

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

  testWidgets('message window, mark unread, notify level, outbox resend (live)', (tester) async {
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      final env = Platform.environment;
      final token = File(env['QA_TOKEN_FILE']!).readAsStringSync().trim();
      final room = env['QA_ROOM'] ?? '1';
      final api = ApiClient()..attachSession(baseUrl: 'http://127.0.0.1:4000', accessToken: token, businessId: '1');
      final stamp = DateTime.now().millisecondsSinceEpoch;

      // more newer messages than the server's window holds (≥ 30, half after the target)
      final sent = [for (var i = 0; i < 20; i++) await api.postChatMessage(room, 'mobile window $stamp #$i')];
      final mid = '${sent[1]['id']}';

      // deep link: the window around an older message
      final win = await api.getChatMessageWindow(room, focusMessageId: mid, limit: 30);
      print('[window] focus=$mid → ${win.items.map((m) => m['id']).join(',')} before=${win.hasMoreBefore} after=${win.hasMoreAfter}');
      expect(win.items.any((m) => '${m['id']}' == mid), isTrue);
      expect(win.hasMoreAfter, isTrue, reason: '18 newer messages, the window holds 15 after the target');
      final rest = await api.getChatMessageWindow(room, after: '${win.items.last['created_at']}', limit: 50);
      expect(rest.items.map((m) => '${m['id']}'), contains('${sent.last['id']}'), reason: 'paging down reaches the newest');
      expect('${(await api.getChatMessage(room, mid))['id']}', mid);

      // mark unread from the 2nd message on
      final st = await api.markChatUnread(room, mid);
      print('[unread] $st');
      expect('${st['room_id']}', room);
      expect(st.containsKey('unread_count'), isTrue);
      await api.markChatRead(room, '${sent.last['id']}');

      // per-room notify level, read back from the room list, then restored
      final before = (await api.getChatRooms()).firstWhere((r) => '${r['id']}' == room)['notify_level'] ?? 'all';
      await api.setChatRoomPrefs(room, notifyLevel: 'mentions');
      final now = (await api.getChatRooms()).firstWhere((r) => '${r['id']}' == room)['notify_level'];
      print('[notify] $before → $now');
      expect(now, 'mentions');
      await api.setChatRoomPrefs(room, notifyLevel: '$before');

      // outbox: the kept message sent twice (answer lost, then resent after a restart) → one message
      final item = {'client_msg_id': 'mb-live-outbox-$stamp', 'scope': 'live', 'room_id': room, 'body': 'mobile outbox $stamp', 'source_ui': 'camp'};
      await ChatOutbox.instance.save(item);
      final first = await ChatOutbox.instance.send(api, item);
      await ChatOutbox.instance.save(item);
      final again = await ChatOutbox.instance.send(api, item);
      print('[outbox] ${first['id']} / ${again['id']}');
      expect('${again['id']}', '${first['id']}');
      expect(await ChatOutbox.instance.all(), isEmpty);
    });
  });
}
