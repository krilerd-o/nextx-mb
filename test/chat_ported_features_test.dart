// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_blocks.dart';
import 'package:nextx_mobile/core/chat_recent_searches.dart';
import 'package:nextx_mobile/core/navigation/app_routes.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_search_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_file_viewer.dart';
import 'package:nextx_mobile/screens/chat/room/chat_message_bubble.dart';
import 'package:nextx_mobile/screens/chat/room/chat_notify_level.dart';
import 'package:nextx_mobile/screens/chat/room/chat_room_info_screen.dart';
import 'package:nextx_mobile/services/api_exceptions.dart';
import 'package:nextx_mobile/services/chat_outbox.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';

final _now = DateTime.now().toUtc();
String _ago(Duration d) => _now.subtract(d).toIso8601String();

Map<String, dynamic> _msg(int id, int user, String body, {int minutesAgo = 0}) => {
      'id': id,
      'room_id': 2,
      'user_id': user,
      'first_name': user == 3 ? 'Me' : '[QA]',
      'last_name': user == 3 ? '' : 'Alice',
      'body': body,
      'created_at': _ago(Duration(minutes: minutesAgo == 0 ? 600 - id : minutesAgo)),
      'attachments': <Map<String, dynamic>>[],
    };

const _room = {'id': 2, 'name': '[QA] ทีมขาย', 'room_type': 'channel', 'unread_count': 0, 'member_count': 2};

Map<String, Object?> _base({Object? messages}) => {
      'GET /api/chat/rooms/2/messages': messages ??
          {
            'list': [_msg(1, 3, 'เช้านี้ประชุม'), _msg(2, 21, 'รับทราบ'), _msg(3, 21, 'ส่งไฟล์ให้แล้ว'), _msg(4, 21, 'ตรวจด้วยนะ')],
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
      'GET /api/chat/rooms/2/files': {'list': []},
      'GET /api/chat/unfurl': {},
    };

Future<AppConfig> _pump(WidgetTester tester, Widget screen, FakeNextxAdapter adapter, {bool keepPrefs = false}) async {
  if (!keepPrefs) SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3'}));
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: screen)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  return config;
}

Future<void> _frames(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Map<String, dynamic> _json(Object? data) => Map<String, dynamic>.from((data is String ? jsonDecode(data) : data) as Map);

void main() {
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
    ChatOutbox.instance.resetForTest();
  });

  group('Block Kit rich_text', () {
    test('lists, styles, mentions and links → paragraphs; a body that repeats them is a duplicate', () {
      final blocks = [
        {
          'type': 'rich_text',
          'elements': [
            {
              'type': 'rich_text_section',
              'elements': [
                {'type': 'text', 'text': 'สวัสดี '},
                {'type': 'user', 'user_id': '21'},
                {'type': 'text', 'text': ' ดูนี่', 'style': {'bold': true}},
              ],
            },
            {
              'type': 'rich_text_list',
              'style': 'ordered',
              'elements': [
                {'type': 'rich_text_section', 'elements': [{'type': 'text', 'text': 'ข้อแรก'}]},
                {'type': 'rich_text_section', 'elements': [{'type': 'link', 'url': 'https://example.com', 'text': 'ลิงก์'}]},
              ],
            },
            {'type': 'rich_text_preformatted', 'elements': [{'type': 'text', 'text': 'code()'}]},
          ],
        },
        {'type': 'unknown_kind'},
      ];
      final parsed = chatParseBlocks(blocks, userName: (id) => id == '21' ? 'Alice' : null);
      expect(parsed, hasLength(1));
      final paras = (parsed.single['paragraphs'] as List).cast<ChatRichParagraph>();
      expect([for (final p in paras) p.kind], ['section', 'item', 'item', 'pre']);
      expect(paras[0].runs[1], const ChatRichRun('@Alice', mention: true));
      expect(paras[0].runs[2].bold, isTrue);
      expect([paras[1].marker, paras[2].marker], ['1.', '2.']);
      expect(paras[2].runs.single.url, 'https://example.com');
      expect(paras[3].runs.single.code, isTrue);

      expect(chatBodyDuplicatesRichText('สวัสดี @Alice ดูนี่\nข้อแรก\nลิงก์\ncode()', parsed), isTrue);
      expect(chatBodyDuplicatesRichText('ข้อความอื่น', parsed), isFalse);
    });

    testWidgets('the bubble draws the blocks once (no repeated body)', (tester) async {
      final m = {
        ..._msg(5, 21, 'หัวข้อ ประชุม'),
        'raw_slack': {'ts': '1.0'},
        'blocks': [
          {
            'type': 'rich_text',
            'elements': [
              {'type': 'rich_text_section', 'elements': [{'type': 'text', 'text': 'หัวข้อ '}, {'type': 'text', 'text': 'ประชุม', 'style': {'italic': true}}]},
            ],
          },
        ],
      };
      await _pump(tester, Scaffold(body: ChatMessageBubble(message: m, me: '3', showName: true, showAvatar: true, onLongPress: () {})), FakeNextxAdapter({}));
      expect(find.byKey(const ValueKey('chat-rich-text')), findsOneWidget);
      expect(find.textContaining('ประชุม', findRichText: true), findsOneWidget);
    });
  });

  group('web composer body + blocks', () {
    // The web sends the body (mrkdwn) and blocks made from it: paragraphs as `section`,
    // lists as `rich_text`. The app showed both, so every announcement appeared twice.
    const body = 'ประกาศย้าย [moainext.moai-crm.com](https://moainext.moai-crm.com/)\n\n'
        '- สำหรับผู้ที่เข้าระบบไม่ได้\n- อัปเดตแอป\n\n@[7:Atthaphon Poosadet] ห้องแคมป์ของบอร์ด';
    final blocks = [
      {'type': 'section', 'text': {'type': 'mrkdwn', 'text': 'ประกาศย้าย [moainext.moai-crm.com](https://moainext.moai-crm.com/)'}},
      {
        'type': 'rich_text',
        'elements': [
          {
            'type': 'rich_text_list',
            'style': 'bullet',
            'elements': [
              {'type': 'rich_text_section', 'elements': [{'type': 'text', 'text': 'สำหรับผู้ที่เข้าระบบไม่ได้'}]},
              {'type': 'rich_text_section', 'elements': [{'type': 'text', 'text': 'อัปเดตแอป'}]},
            ],
          },
        ],
      },
      {'type': 'section', 'text': {'type': 'mrkdwn', 'text': '@[7:Atthaphon Poosadet] ห้องแคมป์ของบอร์ด'}},
    ];

    test('web/app messages show the body only; Slack imports keep their blocks', () {
      final parsed = chatParseBlocks(blocks);
      expect(parsed, isNotEmpty);
      final web = chatBlocksBesideBody(body: body, parsed: parsed, fromSlack: false, edited: false);
      expect(web.blocks, isEmpty);
      expect(web.dup, isFalse);
      final slack = chatBlocksBesideBody(body: body, parsed: parsed, fromSlack: true, edited: false);
      expect(slack.blocks, isNotEmpty);
      final noBody = chatBlocksBesideBody(body: '  ', parsed: parsed, fromSlack: false, edited: false);
      expect(noBody.blocks, parsed);
    });

    testWidgets('the bubble shows a web announcement once, with no raw @[id:name]', (tester) async {
      final m = {..._msg(6, 21, body), 'blocks': blocks};
      await _pump(tester, Scaffold(body: ChatMessageBubble(message: m, me: '3', showName: true, showAvatar: true, onLongPress: () {})), FakeNextxAdapter({}));
      expect(find.textContaining('สำหรับผู้ที่เข้าระบบไม่ได้', findRichText: true), findsOneWidget);
      expect(find.textContaining('ห้องแคมป์ของบอร์ด', findRichText: true), findsOneWidget);
      expect(find.textContaining('@[7:', findRichText: true), findsNothing);
      expect(find.byKey(const ValueKey('chat-rich-text')), findsNothing);
    });
  });

  group('deep links', () {
    test('chat and Camp links keep the message and the thread', () {
      expect(notificationDeepLink('/community-chat?room=6&mid=1'), '/chat/6?mid=1');
      expect(notificationDeepLink('/community-chat?room=6&mid=1&thread=4'), '/chat/6?mid=1&thread=4');
      expect(notificationDeepLink('/camp?room=5&mid=9&thread=7'), '/camp/5?mid=9&thread=7');
      expect(notificationDeepLink('/community-chat?room=6'), '/chat/6');
      expect(AppRoutes.chatRoom('6'), '/chat/6');
      expect(AppRoutes.chatRoom('6', mid: '1', thread: ''), '/chat/6?mid=1');
    });

    testWidgets('opening at an old message loads the window around it; "latest" goes back to the newest', (tester) async {
      final a = FakeNextxAdapter(_base(messages: {
        'list': [_msg(40, 21, 'ข้อความเก่า'), _msg(41, 21, 'ข้อความที่ลิงก์มา'), _msg(42, 3, 'ตอบ')],
        'read_receipts': {},
        'has_more_before': true,
        'has_more_after': true,
      }));
      await _pump(tester, const ChatRoomScreen(room: _room, focusMessageId: '41'), a);
      await _frames(tester);
      final first = a.calls.firstWhere((c) => c.path == '/api/chat/rooms/2/messages');
      expect(first.queryParameters['focus_message_id'], '41');
      expect(find.textContaining('ข้อความที่ลิงก์มา', findRichText: true), findsOneWidget);
      // Newer messages are not loaded: no read mark from the middle of history, a way back to the latest.
      expect(a.calls.where((c) => c.path == '/api/chat/rooms/2/read'), isEmpty);
      expect(find.byKey(const ValueKey('chat-jump-latest')), findsOneWidget);

      a.replies['GET /api/chat/rooms/2/messages'] = {'list': [_msg(90, 21, 'ล่าสุด')], 'read_receipts': {}};
      await tester.tap(find.byKey(const ValueKey('chat-jump-latest')));
      await _frames(tester);
      final last = a.calls.lastWhere((c) => c.path == '/api/chat/rooms/2/messages');
      expect(last.queryParameters.containsKey('focus_message_id'), isFalse);
      expect(find.textContaining('ล่าสุด', findRichText: true), findsOneWidget);
      await tester.pump(const Duration(seconds: 2)); // the jump highlight fades
    });
  });

  group('mark unread', () {
    testWidgets('from a message: the server is told, the "New" line moves there', (tester) async {
      final a = FakeNextxAdapter({
        ..._base(),
        'POST /api/chat/rooms/2/unread': {'room_id': 2, 'last_read_message_id': 2, 'unread_count': 2},
      });
      await _pump(tester, const ChatRoomScreen(room: _room), a);
      expect(find.byKey(const ValueKey('chat-unread-divider')), findsNothing);
      await tester.longPress(find.textContaining('ส่งไฟล์ให้แล้ว', findRichText: true).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-act-markUnread')));
      await _frames(tester);
      final call = a.calls.lastWhere((c) => c.path == '/api/chat/rooms/2/unread');
      expect(_json(call.data)['message_id'], 3);
      final dividerY = tester.getTopLeft(find.byKey(const ValueKey('chat-unread-divider'))).dy;
      expect(tester.getTopLeft(find.textContaining('ส่งไฟล์ให้แล้ว', findRichText: true).first).dy, greaterThan(dividerY));
      expect(tester.getTopLeft(find.textContaining('รับทราบ', findRichText: true).first).dy, lessThan(dividerY));
    });

    testWidgets('my own messages have no "mark unread"', (tester) async {
      await _pump(tester, const ChatRoomScreen(room: _room), FakeNextxAdapter(_base()));
      await tester.longPress(find.textContaining('เช้านี้ประชุม', findRichText: true).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-act-markUnread')), findsNothing);
    });

    testWidgets('first unread far above the screen: a pill jumps up to it', (tester) async {
      final list = [for (var i = 1; i <= 60; i++) _msg(i, 21, 'ข้อความที่ $i\nบรรทัดสอง')];
      final a = FakeNextxAdapter(_base(messages: {'list': list, 'read_receipts': {}}));
      await _pump(tester, ChatRoomScreen(room: {..._room, 'unread_count': 45}), a);
      await _frames(tester);
      expect(find.byKey(const ValueKey('chat-jump-unread')), findsOneWidget);
      expect(find.textContaining('45 ข้อความใหม่'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-jump-unread-dismiss')));
      await _frames(tester, 2);
      expect(find.byKey(const ValueKey('chat-jump-unread')), findsNothing);
    });
  });

  group('notify level', () {
    test('unknown / missing level reads as all', () {
      expect(chatNotifyLevelOf({'notify_level': 'mentions'}), 'mentions');
      expect(chatNotifyLevelOf({'notify_level': 'weird'}), 'all');
      expect(chatNotifyLevelOf({}), 'all');
    });

    testWidgets('room info sets "only mentions" on the server', (tester) async {
      final a = FakeNextxAdapter({..._base(), 'PATCH /api/chat/rooms/2/me': {'notify_level': 'mentions'}});
      Map<String, dynamic>? changed;
      await _pump(tester, ChatRoomInfoScreen(room: Map<String, dynamic>.from(_room), onChanged: (r) => changed = r), a);
      await tester.tap(find.byKey(const ValueKey('room-info-notify')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-notify-all')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-notify-mentions')));
      await _frames(tester);
      final call = a.calls.lastWhere((c) => c.method == 'PATCH' && c.path == '/api/chat/rooms/2/me');
      expect(_json(call.data), {'notify_level': 'mentions'});
      expect(changed?['notify_level'], 'mentions');
    });
  });

  group('recent searches', () {
    test('newest first, no repeats, at most 8, short words skipped', () {
      var l = <String>[];
      for (final q in ['ราคา', 'สัญญา', 'a', '  ราคา ', 'q1', 'q2', 'q3', 'q4', 'q5', 'q6', 'q7']) {
        l = ChatRecentSearches.push(l, q);
      }
      expect(l, ['q7', 'q6', 'q5', 'q4', 'q3', 'q2', 'q1', 'ราคา']);
      expect(ChatRecentSearches.push(['ABC'], 'abc'), ['abc']);
    });

    testWidgets('a search I ran shows next time; tap runs it; clear empties it', (tester) async {
      final a = FakeNextxAdapter({'GET /api/users': [], 'GET /api/chat/search': []});
      await _pump(tester, const ChatSearchScreen(rooms: []), a);
      await tester.enterText(find.byKey(const ValueKey('chat-search-input')), 'ใบเสนอราคา');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _frames(tester, 4);

      // Opened again (same phone): the search is listed.
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, const ChatSearchScreen(rooms: []), a, keepPrefs: true);
      await _frames(tester, 2);
      expect(find.byKey(const ValueKey('chat-search-recent-0')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-search-recent-0')));
      await _frames(tester, 4);
      expect(a.calls.lastWhere((c) => c.path == '/api/chat/search').queryParameters['q'], 'ใบเสนอราคา');

      await tester.enterText(find.byKey(const ValueKey('chat-search-input')), '');
      await tester.pump(const Duration(seconds: 3)); // search waits for typing to stop
      await _frames(tester, 2);
      await tester.tap(find.byKey(const ValueKey('chat-search-recent-clear')));
      await _frames(tester, 2);
      expect(find.byKey(const ValueKey('chat-search-recent-0')), findsNothing);
    });
  });

  group('PDF in the app', () {
    test('PDF by mime type or name', () {
      expect(chatFileIsPdf('a.PDF', null), isTrue);
      expect(chatFileIsPdf('scan', 'application/pdf'), isTrue);
      expect(chatFileIsPdf('a.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'), isFalse);
    });
  });

  group('offline outbox', () {
    test('only network trouble keeps a message queued', () {
      expect(ChatOutbox.isNetworkError(ApiException(0, 'network')), isTrue);
      expect(ChatOutbox.isNetworkError(ApiException(403, 'no')), isFalse);
    });

    testWidgets('a message typed offline survives an app restart and goes out once with the same id', (tester) async {
      final a = FakeNextxAdapter(_base())..offline.add('POST /api/chat/rooms/2/messages');
      await _pump(tester, const ChatRoomScreen(room: _room), a);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '[QA] ส่งตอนออฟไลน์');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _frames(tester);
      expect(find.byKey(const ValueKey('chat-queued-l1')), findsOneWidget);
      final firstTry = _json(a.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/chat/rooms/2/messages').data);
      final cid = firstTry['client_msg_id'] as String;
      final kept = (await tester.runAsync(() => SharedPreferences.getInstance()))!.getString(ChatOutbox.storageKey)!;
      expect(kept, contains(cid));
      expect(kept, contains('[QA] ส่งตอนออฟไลน์'));

      // "Restart": a fresh app (nothing in memory), the phone is online again.
      await tester.pumpWidget(const SizedBox());
      ChatOutbox.instance.resetForTest();
      final b = FakeNextxAdapter(_base());
      await _pump(tester, const ChatRoomScreen(room: _room), b, keepPrefs: true);
      await _frames(tester, 8);
      final posts = b.calls.where((c) => c.method == 'POST' && c.path == '/api/chat/rooms/2/messages').toList();
      expect(posts, hasLength(1));
      expect(_json(posts.single.data)['client_msg_id'], cid);
      expect(_json(posts.single.data)['body'], '[QA] ส่งตอนออฟไลน์');
      expect(find.byKey(const ValueKey('chat-queued-l1')), findsNothing);
      expect((await tester.runAsync(() => SharedPreferences.getInstance()))!.getString(ChatOutbox.storageKey), isNull);
    });

    testWidgets('a refusal is kept with retry / discard but not resent by itself', (tester) async {
      final a = FakeNextxAdapter(_base(), errorsFor: {
        'POST /api/chat/rooms/2/messages': {'error_code': 'FORBIDDEN', 'message': 'ไม่มีสิทธิ์'},
      }, statusFor: {'POST /api/chat/rooms/2/messages': 403});
      await _pump(tester, const ChatRoomScreen(room: _room), a);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '[QA] โดนปฏิเสธ');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _frames(tester);
      expect(find.text('ส่งไม่สำเร็จ'), findsOneWidget);
      await ChatOutbox.instance.flush();
      expect(a.calls.where((c) => c.method == 'POST' && c.path == '/api/chat/rooms/2/messages'), hasLength(1));
      await tester.tap(find.byKey(const ValueKey('chat-discard-l1')));
      await _frames(tester, 2);
      expect(await ChatOutbox.instance.all(), isEmpty);
    });
  });
}
