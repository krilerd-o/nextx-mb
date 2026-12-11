// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_list_filter.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_activity_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_home_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'dart:convert';
import 'package:nextx_mobile/screens/chat/chat_search_screen.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';

final _now = DateTime.now().toUtc();
String _ago(Duration d) => _now.subtract(d).toIso8601String();

Map<String, dynamic> _room(int id, String name, {String type = 'channel', int unread = 0, bool starred = false, bool muted = false, Duration ago = const Duration(minutes: 5), int? peer, int? lastRead}) => {
      'id': id,
      'name': name,
      'display_name': name,
      'room_type': type,
      'unread_count': unread,
      'starred': starred,
      'muted': muted,
      'member_count': type == 'dm' ? 2 : 5,
      if (peer != null) 'peer': {'id': peer, 'name': name},
      'my_last_read_message_id': ?lastRead,
      'last_message_at': _ago(ago),
      'last_message': {'id': id * 10, 'user_id': 9, 'body': '[QA] ข้อความ $name', 'sender_name': '[QA] Nine'},
    };

final _rooms = [
  _room(1, '[QA] Alice', type: 'dm', unread: 2, peer: 21, ago: const Duration(minutes: 3), lastRead: 5),
  _room(2, '[QA] ทีมขาย', unread: 1, starred: true, ago: const Duration(hours: 2), lastRead: 100),
  _room(3, '[QA] Bob', type: 'dm', peer: 22, ago: const Duration(days: 10)),
  _room(4, '[QA] ฝ่ายบริการ', muted: true, unread: 4, ago: const Duration(minutes: 30)),
];

Future<AppConfig> _pump(WidgetTester tester, Widget screen, FakeNextxAdapter adapter, {bool v3 = true}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(v3 ? const MobileServerInfo(features: {'chat_v2', 'chat_v3'}) : null);
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: screen)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  return config;
}

Future<void> _tapVisible(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pump();
  await tester.tap(find.byKey(key));
}

void main() {
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  group('applyChatListQuery', () {
    test('quick filters combine; dm and groups exclude each other; starred stays on top', () {
      var q = const ChatListQuery();
      expect(applyChatListQuery(_rooms, q).map((r) => r['id']), [2, 1, 4, 3]);
      q = q.toggle(ChatFilter.unread);
      expect(applyChatListQuery(_rooms, q).map((r) => r['id']), [2, 1, 4]);
      q = q.toggle(ChatFilter.dm);
      expect(applyChatListQuery(_rooms, q).map((r) => r['id']), [1]);
      q = q.toggle(ChatFilter.groups);
      expect(q.filters, {ChatFilter.unread, ChatFilter.groups});
      expect(applyChatListQuery(_rooms, q).map((r) => r['id']), [2, 4]);
      expect(q.toggle(ChatFilter.all).filters, isEmpty);
    });

    test('sort by name / unread first, hide muted, active within, text', () {
      expect(applyChatListQuery(_rooms, const ChatListQuery(sort: ChatSort.name)).map((r) => r['id']), [2, 1, 3, 4]);
      expect(applyChatListQuery(_rooms, const ChatListQuery(sort: ChatSort.unreadFirst)).map((r) => r['id']), [2, 1, 4, 3]);
      expect(applyChatListQuery(_rooms, const ChatListQuery(hideMuted: true)).map((r) => r['id']), [2, 1, 3]);
      expect(applyChatListQuery(_rooms, const ChatListQuery(activeWithin: ChatActiveWithin.week)).map((r) => r['id']), [2, 1, 4]);
      expect(applyChatListQuery(_rooms, const ChatListQuery(text: 'bob')).map((r) => r['id']), [3]);
      expect(const ChatListQuery(sort: ChatSort.name, hideMuted: true).sheetCount, 2);
    });

    test('unread mentions: newer than the read cursor, none when the room is read', () {
      final mentions = [
        {'message': {'id': 7, 'room_id': 1}},
        {'message': {'id': 4, 'room_id': 1}}, // already read (cursor 5)
        {'message': {'id': 101, 'room_id': 2}},
        {'message': {'id': 50, 'room_id': 3}}, // room 3 has nothing unread
      ];
      expect(chatUnreadMentionCounts(mentions, _rooms), {'1': 1, '2': 1});
      final counts = chatUnreadMentionCounts(mentions, _rooms);
      expect(applyChatListQuery(_rooms, const ChatListQuery(filters: {ChatFilter.mentions}), mentionCounts: counts).map((r) => r['id']), [2, 1]);
    });
  });

  group('chat home', () {
    FakeNextxAdapter adapter() => FakeNextxAdapter({
          'GET /api/chat/rooms': _rooms,
          'GET /api/chat/mentions': [
            {'type': 'mention', 'message': {'id': 7, 'room_id': 1}},
          ],
          'GET /api/presence': {
            'presence': {
              '21': {'status': 'online'},
              '22': {'status': 'away', 'status_type': 'vacation'},
            },
          },
          'POST /api/chat/stars/3': {'ok': true},
          'PATCH /api/chat/rooms/1/me': {'ok': true},
        });

    testWidgets('chips filter the list; counts on unread and @me; online dot and strip', (tester) async {
      final a = adapter();
      await _pump(tester, const ChatHomeScreen(), a);
      for (final id in [1, 2, 3, 4]) {
        expect(find.byKey(ValueKey('chat-room-$id')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('chat-mention-badge-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-presence-1')), findsWidgets);
      expect(find.byKey(const ValueKey('chat-online-strip')), findsOneWidget);
      expect(find.text('ติดดาว (1)'), findsOneWidget);

      await _tapVisible(tester, const ValueKey('chat-filter-mentions'));
      await tester.pump();
      expect(find.byKey(const ValueKey('chat-room-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-room-3')), findsNothing);
      expect(find.byKey(const ValueKey('chat-online-strip')), findsNothing);

      await _tapVisible(tester, const ValueKey('chat-filter-all'));
      await _tapVisible(tester, const ValueKey('chat-filter-dm'));
      await tester.pump();
      expect(find.byKey(const ValueKey('chat-room-2')), findsNothing);
      expect(find.byKey(const ValueKey('chat-room-3')), findsOneWidget);
    });

    testWidgets('typing in the always-on search filters at once and offers a message search', (tester) async {
      await _pump(tester, const ChatHomeScreen(), adapter());
      await tester.enterText(find.byKey(const ValueKey('chat-search-input')), 'ทีม');
      await tester.pump();
      expect(find.byKey(const ValueKey('chat-room-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-room-1')), findsNothing);
      expect(find.byKey(const ValueKey('chat-search-everywhere')), findsOneWidget);
      final field = tester.widget<TextField>(find.byKey(const ValueKey('chat-search-input')));
      expect(field.focusNode!.hasFocus, isTrue);
    });

    testWidgets('filter sheet: sort by name and hide muted; badge counts them', (tester) async {
      await _pump(tester, const ChatHomeScreen(), adapter());
      await tester.tap(find.byKey(const ValueKey('chat-filter-sheet')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-sort-name')));
      await tester.tap(find.byKey(const ValueKey('chat-hide-muted')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-filter-apply')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-room-4')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('chat-filter-sheet')), matching: find.text('2')), findsOneWidget);
    });

    testWidgets('swipe right stars, swipe left mutes (server + row)', (tester) async {
      final a = adapter();
      await _pump(tester, const ChatHomeScreen(), a);
      await tester.drag(find.byKey(const ValueKey('chat-room-3')), const Offset(260, 0));
      await tester.pumpAndSettle();
      expect(a.calls.any((c) => c.method == 'POST' && c.path == '/api/chat/stars/3'), isTrue);
      expect(find.text('ติดดาว (2)'), findsOneWidget);
      await tester.drag(find.byKey(const ValueKey('chat-room-1')), const Offset(-260, 0));
      await tester.pumpAndSettle();
      expect(a.calls.any((c) => c.method == 'PATCH' && c.path == '/api/chat/rooms/1/me'), isTrue);
    });

    testWidgets('older server: no @me chip, no mentions call', (tester) async {
      final a = adapter();
      await _pump(tester, const ChatHomeScreen(), a, v3: false);
      expect(find.byKey(const ValueKey('chat-filter-mentions')), findsNothing);
      expect(a.calls.any((c) => c.path == '/api/chat/mentions'), isFalse);
    });
  });

  group('search', () {
    testWidgets('one search: rooms, people and messages; filters go to the server', (tester) async {
      final a = FakeNextxAdapter({
        'GET /api/users': [
          {'id': 21, 'first_name': '[QA]', 'last_name': 'Alice ขาย'},
          {'id': 3, 'first_name': 'Me'},
        ],
        'GET /api/chat/search': [
          {'id': 70, 'room_id': 2, 'user_id': 21, 'body': 'ยอดขายเดือนนี้ดีมาก', 'created_at': _ago(const Duration(hours: 1))},
        ],
      });
      await _pump(tester, ChatSearchScreen(rooms: _rooms, initialQuery: 'ขาย'), a);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('chat-search-room-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-search-person-21')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-search-hit-70')), findsOneWidget);

      await _tapVisible(tester, const ValueKey('chat-search-scope-messages'));
      await tester.pump(const Duration(milliseconds: 100));
      await _tapVisible(tester, const ValueKey('chat-search-days'));
      await tester.pump(const Duration(milliseconds: 300));
      final last = a.calls.lastWhere((c) => c.path == '/api/chat/search');
      expect(last.queryParameters['q'], 'ขาย');
      expect(last.queryParameters['after'], isNotNull);
    });

    testWidgets('in one room: only messages, room filter is sent', (tester) async {
      final a = FakeNextxAdapter({'GET /api/users': [], 'GET /api/chat/search': []});
      await _pump(tester, ChatSearchScreen(rooms: _rooms, roomId: '2', initialQuery: 'ราคา'), a);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('chat-search-scope-people')), findsNothing);
      expect(a.calls.lastWhere((c) => c.path == '/api/chat/search').queryParameters['room_id'], '2');
      expect(find.text('ไม่พบผลลัพธ์'), findsOneWidget);
    });
  });


  group('room', () {
    Map<String, dynamic> msg(int id, int user, String body) => {
          'id': id, 'room_id': 2, 'user_id': user, 'first_name': user == 3 ? 'Me' : '[QA]', 'last_name': user == 3 ? '' : 'Alice',
          'body': body, 'created_at': _ago(Duration(minutes: 30 - id)), 'attachments': <Map<String, dynamic>>[],
        };
    FakeNextxAdapter roomAdapter() => FakeNextxAdapter({
          'GET /api/chat/rooms/2/messages': {
            'list': [msg(1, 3, 'เช้านี้ประชุม'), msg(2, 21, 'รับทราบ'), msg(3, 21, 'ส่งไฟล์ให้แล้ว'), msg(4, 21, 'ตรวจด้วยนะ')],
            'read_receipts': {},
          },
          'GET /api/chat/rooms/2/pins': {'list': []},
          'GET /api/chat/rooms/2/members': {
            'list': [
              {'user_id': 3, 'role': 'admin', 'first_name': 'Me'},
              {'user_id': 21, 'role': 'member', 'first_name': '[QA]', 'last_name': 'Alice'},
            ],
          },
          'POST /api/chat/rooms/2/read': {'ok': true},
          'POST /api/chat/rooms/2/messages': {'id': 99, 'room_id': 2, 'user_id': 3, 'body': 'ok', 'created_at': _now.toIso8601String()},
          'POST /api/chat/rooms/2/leave': {'ok': true},
          'GET /api/chat/rooms/2/files': {'list': []},
          'GET /api/chat/unfurl': {},
        });
    const room = {'id': 2, 'name': '[QA] ทีมขาย', 'room_type': 'channel', 'unread_count': 3, 'member_count': 2};

    testWidgets('unread line above the first unread message; send carries source_ui', (tester) async {
      final a = roomAdapter();
      await _pump(tester, const ChatRoomScreen(room: room), a);
      expect(find.byKey(const ValueKey('chat-unread-divider')), findsOneWidget);
      final dividerY = tester.getTopLeft(find.byKey(const ValueKey('chat-unread-divider'))).dy;
      expect(tester.getTopLeft(find.textContaining('รับทราบ', findRichText: true).first).dy, greaterThan(dividerY));
      expect(tester.getTopLeft(find.textContaining('เช้านี้ประชุม', findRichText: true).first).dy, lessThan(dividerY));

      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'ok');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await tester.pump(const Duration(milliseconds: 200));
      final post = a.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/chat/rooms/2/messages');
      final body = post.data is String ? jsonDecode(post.data as String) : post.data;
      expect((body as Map)['source_ui'], 'community-chat');
    });

    testWidgets('a failed send stays with retry; retry delivers it', (tester) async {
      final a = roomAdapter()..offline.add('POST /api/chat/rooms/2/messages');
      await _pump(tester, const ChatRoomScreen(room: room, sourceUi: 'camp'), a);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '[QA] ข้อความสำคัญ');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // No network: kept (on the phone too) and marked to go out by itself; retry still works.
      expect(find.byKey(const ValueKey('chat-queued-l1')), findsOneWidget);
      expect(find.text('[QA] ข้อความสำคัญ'), findsOneWidget, reason: 'text is kept');
      a.offline.clear();
      await tester.tap(find.byKey(const ValueKey('chat-retry-l1')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const ValueKey('chat-queued-l1')), findsNothing);
      expect(find.text('ส่งไม่สำเร็จ'), findsNothing);
      final post = a.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/chat/rooms/2/messages');
      final body = post.data is String ? jsonDecode(post.data as String) : post.data;
      expect((body as Map)['source_ui'], 'camp');
    });

    testWidgets('read receipt opens who read; room info can leave the room', (tester) async {
      final a = roomAdapter();
      a.replies['GET /api/chat/rooms/2/messages'] = {
        'list': [msg(1, 21, 'hi'), msg(2, 3, 'ส่งแล้วครับ')],
        'read_receipts': {'2': [{'user_id': 21}]},
      };
      await _pump(tester, ChatRoomScreen(room: {...room, 'unread_count': 0}), a);
      await tester.tap(find.byKey(const ValueKey('chat-read-receipt')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-reader-21')), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('chat-room-title')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('room-info-leave')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('room-info-leave-confirm')));
      await tester.pumpAndSettle();
      expect(a.calls.any((c) => c.method == 'POST' && c.path == '/api/chat/rooms/2/leave'), isTrue);
    });
  });

  testWidgets('activity: mentions, thread replies and reactions with a type filter', (tester) async {
    final a = FakeNextxAdapter({
      'GET /api/chat/activity': [
        {'type': 'reaction', 'at': _ago(const Duration(minutes: 1)), 'emoji': '👍', 'actor': {'id': 21, 'name': '[QA] Alice'}, 'room': {'id': 2, 'name': '[QA] ทีมขาย'}, 'message': {'id': 80, 'room_id': 2, 'body': 'ส่งใบเสนอราคาแล้ว'}},
        {'type': 'mention', 'at': _ago(const Duration(minutes: 2)), 'room': {'id': 2, 'name': '[QA] ทีมขาย'}, 'message': {'id': 81, 'room_id': 2, 'body': '@[3:Me] ช่วยดูหน่อย', 'sender': {'id': 22, 'name': '[QA] Bob'}}},
      ],
    });
    await _pump(tester, const ChatActivityScreen(), a);
    expect(find.byKey(const ValueKey('chat-activity-reaction-80-👍')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-activity-mention-81-')), findsOneWidget);
    await _tapVisible(tester, const ValueKey('chat-activity-type-mention'));
    await tester.pump();
    expect(find.byKey(const ValueKey('chat-activity-reaction-80-👍')), findsNothing);
    expect(find.byKey(const ValueKey('chat-activity-mention-81-')), findsOneWidget);
  });
}
