import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_format.dart';
import 'package:nextx_mobile/core/chat_rules.dart';
import 'package:nextx_mobile/core/navigation/app_routes.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_home_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_later_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/services/api_client.dart';
import 'package:nextx_mobile/services/chat_outbox.dart';
import 'package:nextx_mobile/services/device_push_service.dart';

import 'support/fake_api.dart';

final _now = DateTime.now().toUtc();
String _ago(Duration d) => _now.subtract(d).toIso8601String();

Future<AppConfig> _pump(WidgetTester tester, Widget screen, FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(adapter);
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: screen)));
  await _settle(tester);
  return config;
}

Future<void> _settle(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Map<String, dynamic> _json(FakeNextxAdapter a, String key) {
  final c = a.calls.lastWhere((c) => '${c.method.toUpperCase()} ${c.path}' == key);
  final d = c.data;
  if (d == null) return const {};
  return d is String ? jsonDecode(d) as Map<String, dynamic> : Map<String, dynamic>.from(d as Map);
}

Map<String, dynamic> _msg(int id, int user, String body, {Map<String, dynamic> extra = const {}}) => {
      'id': id,
      'room_id': 1,
      'user_id': user,
      'first_name': '[QA]',
      'last_name': user == 3 ? 'Me' : 'Other',
      'body': body,
      'created_at': _ago(Duration(minutes: 60 - id)),
      'attachments': <Map<String, dynamic>>[],
      ...extra,
    };

const _users = [
  {'id': 2, 'first_name': '[QA]', 'last_name': 'Second', 'email1': 'b@x.co'},
  {'id': 3, 'first_name': '[QA]', 'last_name': 'Me', 'email1': 'me@x.co'},
  {'id': 4, 'first_name': '[QA]', 'last_name': 'Third', 'email1': 'c@x.co'},
];

final _rooms = [
  {
    'id': 1,
    'room_type': 'channel',
    'name': '[QA] general',
    'unread_count': 4,
    'mention_count': 1,
    'notify_level': 'all',
    'last_message_at': _ago(const Duration(minutes: 2)),
    'last_message': {'id': 9, 'user_id': 2, 'body': 'hi', 'sender_name': '[QA] Second'},
  },
  {
    'id': 5,
    'room_type': 'channel',
    'name': '[QA] quiet',
    'unread_count': 0,
    'last_message_at': _ago(const Duration(hours: 2)),
    'last_message': {'id': 12, 'user_id': 2, 'body': 'old'},
  },
  {
    'id': 2,
    'room_type': 'dm',
    'display_name': '[QA] Second',
    'peer': {'id': 2, 'name': '[QA] Second'},
    'unread_count': 2,
    'last_message_at': _ago(const Duration(minutes: 5)),
    'last_message': {'id': 8, 'user_id': 2, 'body': 'yo'},
  },
];

FakeNextxAdapter _api([Map<String, Object?> extra = const {}]) => FakeNextxAdapter({
      'GET /api/chat/rooms': _rooms,
      'GET /api/chat/sidebar': {'sections': [], 'collapsed_builtin': []},
      'GET /api/presence': {'presence': {}},
      'GET /api/users': _users,
      'GET /api/chat/rooms/1/messages': {
        'list': [_msg(1, 2, 'first'), _msg(2, 3, 'mine'), _msg(3, 2, 'new one')],
        'read_receipts': {},
        'my_last_read_message_id': 2,
        'has_more_before': false,
        'has_more_after': false,
      },
      'GET /api/chat/rooms/1/pins': {'list': []},
      'GET /api/chat/rooms/1/members': {'list': [for (final u in _users) {'user_id': u['id'], 'first_name': u['first_name'], 'last_name': u['last_name']}]},
      'GET /api/chat/drafts': {'list': []},
      'POST /api/chat/rooms/1/read': {'ok': true},
      'POST /api/chat/rooms/1/threads/1/read': {'ok': true},
      'POST /api/chat/rooms/1/messages': {'id': 50, 'room_id': 1, 'user_id': 3, 'body': 'x', 'created_at': _now.toIso8601String()},
      'POST /api/chat/rooms/5/unread': {'unread_count': 1},
      'PATCH /api/chat/rooms/1/me': {'notify_level': 'mentions'},
      'POST /api/chat/rooms/1/threads/1/follow': {'room_id': 1, 'thread_root_id': 1, 'following': true},
      'DELETE /api/chat/rooms/1/threads/1/follow': {'room_id': 1, 'thread_root_id': 1, 'following': false},
      'POST /api/chat/rooms/1/scheduled': {'id': 'sch1', 'status': 'pending'},
      'POST /api/chat/rooms': {'id': 77, 'room_type': 'channel', 'name': 'qa-launch', 'visibility': 'public'},
      'POST /api/chat/rooms/mpim': {'id': 88, 'room_type': 'mpim', 'mpim_user_ids': [2, 4]},
      'GET /api/chat/rooms/77/messages': {'list': [], 'read_receipts': {}},
      'GET /api/chat/rooms/88/messages': {'list': [], 'read_receipts': {}},
      'GET /api/chat/unfurl': {},
      ...extra,
    });

void main() {
  setUp(() => ChatOutbox.instance.resetForTest());

  group('rules (pure)', () {
    test('markdown: strike, code block, ordered list, inline code', () {
      expect(chatMarkdownToHtml('~~gone~~'), contains('<s>gone</s>'));
      expect(chatMarkdownToHtml('```\na < b\n```'), contains('<pre><code>a &lt; b'));
      final ol = chatMarkdownToHtml('1. one\n2. two');
      expect(ol, contains('<ol'));
      expect(ol, contains('<li>two</li>'));
      expect(chatMarkdownToHtml('`*x*`'), '<code>*x*</code>');
    });

    test('badges: DMs count unread unless muted, channels count mentions only', () {
      expect(chatRoomBadge({'room_type': 'dm', 'unread_count': 3}), 3);
      expect(chatRoomBadge({'room_type': 'dm', 'unread_count': 3, 'muted': true}), 0);
      expect(chatRoomBadge({'room_type': 'mpim', 'unread_count': 2}), 2);
      expect(chatRoomBadge({'room_type': 'channel', 'unread_count': 9, 'mention_count': 1}), 1);
      expect(chatRoomBold({'room_type': 'channel', 'unread_count': 9, 'muted': true}), isFalse);
      expect(chatRoomBold({'room_type': 'channel', 'unread_count': 9, 'muted': true, 'mention_count': 1}), isTrue);
      expect(chatDmTabBadge(_rooms), 2);
      expect(chatHomeTabBadge(_rooms), 1);
      expect(chatRoomArchived({'archived_at': '2026-01-01'}), isTrue);
      expect(chatRoomArchived({'archived_at': null}), isFalse);
    });

    test('group DM names from member names, "+N" after four', () {
      final names = {'2': 'Ann', '4': 'Bo', '5': 'Cee', '6': 'Dee', '7': 'Eve'};
      expect(chatMpimTitle({'mpim_user_ids': [2, 4]}, names), 'Ann, Bo');
      expect(chatMpimTitle({'mpim_user_ids': [2, 4, 5, 6, 7]}, names), 'Ann, Bo, Cee, Dee +1');
      final named = chatNameMpims([
        {'id': 1, 'room_type': 'mpim', 'mpim_user_ids': [2, 4]},
      ], names);
      expect(chatRoomTitle(named.first), 'Ann, Bo');
    });

    test('home sections: starred → custom → channels → DMs; hidden rooms dropped; unread filter', () {
      final rooms = [
        {'id': 1, 'room_type': 'channel', 'name': 'a'},
        {'id': 2, 'room_type': 'channel', 'name': 'b', 'starred': true},
        {'id': 3, 'room_type': 'dm', 'display_name': 'c', 'unread_count': 1},
        {'id': 4, 'room_type': 'channel', 'name': 'd', 'hidden': true},
        {'id': 5, 'room_type': 'channel', 'name': 'e'},
      ];
      final s = chatHomeSections(rooms, {
        'sections': [
          {'id': 'x', 'name': 'Team', 'room_ids': [5, 2]},
        ],
      });
      expect(s.map((e) => e.key), ['starred', 'custom:x', 'channels', 'dms']);
      expect(s[0].rooms.map((r) => r['id']), [2]);
      expect(s[1].rooms.map((r) => r['id']), [5], reason: 'starred wins over the custom section');
      expect(s[2].rooms.map((r) => r['id']), [1]);
      final unread = chatHomeSections(rooms, null, unreadOnly: true);
      expect(unread.map((e) => e.key), ['dms']);
    });

    test('outbox: pending bubble, echo replaces it once, per-room filter', () {
      final cid = newChatClientMsgId();
      expect(cid, startsWith('m-'));
      expect(cid.length, lessThanOrEqualTo(64));
      expect(newChatClientMsgId(), isNot(cid));
      final item = {'client_msg_id': cid, 'room_id': '1', 'body': 'hi', 'state': chatOutboxQueued, 'created_at': _now.toIso8601String()};
      final pending = chatPendingMessage(item, me: '3');
      expect(chatIsLocal(pending), isTrue);
      expect(pending['_state'], chatOutboxQueued);
      var list = <Map<String, dynamic>>[_msg(1, 2, 'a'), pending];
      list = chatApplyEcho(list, {'id': 7, 'client_msg_id': cid, 'body': 'hi', 'created_at': _now.toIso8601String()}, (l, m) => [...l, m]);
      expect(list.where((m) => m['client_msg_id'] == cid), hasLength(1));
      expect(list.last['id'], 7);
      final items = [
        item,
        {'client_msg_id': 'b', 'room_id': '1', 'thread_root_id': '5'},
        {'client_msg_id': 'c', 'room_id': '2'},
      ];
      expect(chatOutboxFor(items, '1').map((i) => i['client_msg_id']), [cid]);
      expect(chatOutboxFor(items, '1', threadRootId: '5').map((i) => i['client_msg_id']), ['b']);
      expect(chatIsNetworkError(ApiException(0, 'offline')), isTrue);
      expect(chatIsNetworkError(ApiException(409, 'archived')), isFalse);
    });

    test('links: permalink round trip, web/app link forms, only this server is internal', () {
      final link = chatPermalink('https://app.nextx.co/', '5', '9', threadRootId: '4');
      expect(link, 'https://app.nextx.co/camp?room=5&mid=9&thread=4');
      final p = parseChatLink(link)!;
      expect((p.roomId, p.messageId, p.threadRootId), ('5', '9', '4'));
      expect(parseChatLink('/community-chat?room=3')!.roomId, '3');
      expect(parseChatLink('/chat/12')!.roomId, '12');
      expect(parseChatLink('https://x.co/other?room=1'), isNull);
      expect(chatPermalink('https://a.co', '1', '2', threadRootId: '2'), 'https://a.co/camp?room=1&mid=2');
      final found = chatInternalLinks('see https://app.nextx.co/camp?room=5&mid=9 and https://evil.co/camp?room=5&mid=1', 'https://app.nextx.co');
      expect(found.map((l) => l.messageId), ['9']);
      expect(chatEncodeChannelLinks('go #qa-launch now', {'qa-launch': '77'}, 'https://a.co/'), 'go https://a.co/camp?room=77 now');
      expect(
        chatPrettyRoomLinks('<a href="https://a.co/camp?room=77">https://a.co/camp?room=77</a>', {'77': 'qa-launch'}),
        '<a href="https://a.co/camp?room=77">#qa-launch</a>',
      );
    });

    test('deep links: chat route carries message and thread; open-room pushes are quiet', () {
      expect(AppRoutes.chatRoom('5'), '/chat/5');
      expect(AppRoutes.chatRoom('5', messageId: '9', threadRootId: '4'), '/chat/5?mid=9&thread=4');
      expect(isPushForOpenChatRoom({'event': 'chat_message', 'url': '/camp?room=5&mid=9'}, '5'), isTrue);
      expect(isPushForOpenChatRoom({'event': 'chat_message', 'url': '/camp?room=6&mid=9'}, '5'), isFalse);
      expect(isPushForOpenChatRoom({'event': 'chat_message', 'url': '/camp?room=5'}, null), isFalse);
      expect(isPushForOpenChatRoom({'event': 'leave_result', 'url': '/leave/5'}, '5'), isFalse);
    });

    test('emoji: shortcodes, suggestions, frequent order', () {
      expect(chatReplaceShortcodes('nice :fire: :nope:'), 'nice 🔥 :nope:');
      expect(chatEmojiSuggestions('thu').map((e) => e.emoji), contains('👍'));
      expect(chatEmojiSuggestions('t'), isEmpty);
      var counts = <String, int>{};
      for (final e in ['👍', '🔥', '🔥', '🎉']) {
        counts = chatBumpEmoji(counts, e);
      }
      expect(chatTopEmoji(counts, max: 2), ['🔥', '👍']);
    });

    test('time presets: reminder and schedule choices are in the future', () {
      final now = DateTime(2026, 12, 10, 18, 30); // Thursday evening
      final r = chatReminderPresets(now);
      expect(r.map((p) => p.key), containsAll(['20m', '1h', 'tomorrow', 'monday']));
      expect(r.every((p) => p.at.isAfter(now)), isTrue);
      final s = chatSchedulePresets(now);
      expect(s.map((p) => p.key), isNot(contains('today')), reason: 'after 17:00 there is no "today"');
      expect(s.firstWhere((p) => p.key == 'monday').at.weekday, DateTime.monday);
      expect(chatSchedulePresets(DateTime(2026, 12, 10, 9)).first.key, 'today');
      expect(chatDndActive(DateTime.now().add(const Duration(hours: 1)).toUtc().toIso8601String()), isTrue);
      expect(chatDndActive(null), isFalse);
    });

    test('message page: hints from the server, fallbacks for older servers', () {
      final p = ChatMessagePage.fromData({
        'list': [_msg(1, 2, 'a')],
        'my_last_read_message_id': 1,
        'has_more_before': true,
        'has_more_after': true,
        'thread_following': false,
        'read_receipts': {
          '1': [
            {'user_id': 2},
          ],
        },
      });
      expect(p.hasMoreBefore, isTrue);
      expect(p.hasMoreAfter, isTrue);
      expect(p.myLastReadMessageId, '1');
      expect(p.threadFollowing, isFalse);
      expect(p.readers['1'], ['2']);
      final old = ChatMessagePage.fromData([for (var i = 0; i < 50; i++) _msg(i, 2, 'x')]);
      expect(old.hasMoreBefore, isTrue);
      expect(old.hasMoreAfter, isFalse);
    });

    test('Block Kit: the parts the app shows', () {
      final b = chatParseBlocks([
        {'type': 'header', 'text': {'type': 'plain_text', 'text': 'Deploy'}},
        {
          'type': 'section',
          'text': {'type': 'mrkdwn', 'text': '*done* in <https://ci.example|CI>'},
          'fields': [
            {'type': 'mrkdwn', 'text': '_env_'},
          ],
        },
        {'type': 'divider'},
        {
          'type': 'actions',
          'elements': [
            {'type': 'button', 'text': {'type': 'plain_text', 'text': 'Open'}, 'url': 'https://ci.example/1'},
          ],
        },
        {'type': 'rich_text'},
      ]);
      expect(b.map((e) => e['type']), ['header', 'section', 'divider', 'actions']);
      expect(b[1]['text'], startsWith('**done** in CI'));
      expect((b[3]['buttons'] as List).first['url'], 'https://ci.example/1');
    });
  });

  group('outbox (offline send)', () {
    testWidgets('network failure → queued; retry sends with the same client_msg_id', (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final config = AppConfig();
      config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
      await tester.pump();
      await tester.runAsync(() async {
      final adapter = _api()..offline.add('POST /api/chat/rooms/1/messages');
      config.apiClient.debugSetHttpAdapter(adapter);
      final box = ChatOutbox.forTest();
      await box.attach(config.apiClient);
      final out = await box.enqueue({'room_id': '1', 'body': 'hello'});
      expect(out, isNull);
      expect(box.items.single['state'], chatOutboxQueued);
      final cid = box.items.single['client_msg_id'];
      adapter.offline.clear();
      final sent = await box.retry('$cid');
      expect(sent?['id'], 50);
      expect(box.items, isEmpty);
      final posts = adapter.calls.where((c) => c.method == 'POST' && c.path == '/api/chat/rooms/1/messages').toList();
      expect(posts, hasLength(2));
      for (final p in posts) {
        expect((p.data as Map)['client_msg_id'], cid);
      }
      });
      await _settle(tester);
    });

    testWidgets('server refusal → failed, kept until removed', (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final config = AppConfig();
      config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
      await tester.pump();
      await tester.runAsync(() async {
      final adapter = _api()
        ..errorsFor['POST /api/chat/rooms/1/messages'] = {'error_code': 'CHAT_ROOM_ARCHIVED', 'message': 'archived'};
      config.apiClient.debugSetHttpAdapter(adapter);
      final box = ChatOutbox.forTest();
      await box.attach(config.apiClient);
      await box.enqueue({'room_id': '1', 'body': 'hello'});
      expect(box.items.single['state'], chatOutboxFailed);
      expect(box.items.single['archived'], isTrue);
      await box.remove('${box.items.single['client_msg_id']}');
      expect(box.items, isEmpty);
      });
      await _settle(tester);
    });
  });

  group('screens (request bodies)', () {
    testWidgets('room list: long press → mark unread posts the last message id', (tester) async {
      final api = _api();
      await _pump(tester, const ChatHomeScreen(), api);
      await tester.longPress(find.byKey(const ValueKey('chat-room-5')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-room-act-unread')));
      await _settle(tester);
      expect(_json(api, 'POST /api/chat/rooms/5/unread')['message_id'], 12);
    });

    testWidgets('room list: notification level → PATCH /me {notify_level}', (tester) async {
      final api = _api();
      await _pump(tester, const ChatHomeScreen(), api);
      await tester.longPress(find.byKey(const ValueKey('chat-room-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-room-act-notify')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-notify-mentions')));
      await _settle(tester);
      expect(_json(api, 'PATCH /api/chat/rooms/1/me'), {'notify_level': 'mentions'});
    });

    testWidgets('channel badge shows @mentions; DM badge shows unread', (tester) async {
      await _pump(tester, const ChatHomeScreen(), _api());
      expect(find.descendant(of: find.byKey(const ValueKey('chat-unread-1')), matching: find.text('@1')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('chat-unread-2')), matching: find.text('2')), findsOneWidget);
    });

    testWidgets('new channel: public by default, with picked members', (tester) async {
      final api = _api();
      await _pump(tester, const ChatHomeScreen(), api);
      await tester.tap(find.byKey(const ValueKey('chat-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-new-channel')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('chat-channel-name')), 'qa-launch');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-channel-create')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-user-4')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-user-next')));
      await _settle(tester, 12);
      final body = _json(api, 'POST /api/chat/rooms');
      expect(body['name'], 'qa-launch');
      expect(body['visibility'], 'public');
      expect((body['member_ids'] as List).map((e) => '$e'), ['4']);
    });

    testWidgets('group DM: two people → POST /rooms/mpim {user_ids}', (tester) async {
      final api = _api();
      await _pump(tester, const ChatHomeScreen(), api);
      await tester.tap(find.byKey(const ValueKey('chat-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-new-group')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-user-2')));
      await tester.tap(find.byKey(const ValueKey('chat-user-4')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-user-next')));
      await _settle(tester, 12);
      expect(_json(api, 'POST /api/chat/rooms/mpim'), {'user_ids': [2, 4]});
    });

    testWidgets('room: "New" divider after my last read message; send carries a client_msg_id', (tester) async {
      final api = _api();
      await _pump(tester, const ChatRoomScreen(room: {'id': 1, 'room_type': 'channel', 'name': '[QA] general'}), api);
      expect(find.byKey(const ValueKey('chat-new-divider')), findsOneWidget);
      final y = tester.getTopLeft(find.byKey(const ValueKey('chat-new-divider'))).dy;
      expect(y, lessThan(tester.getTopLeft(find.textContaining('new one', findRichText: true)).dy));
      expect(y, greaterThan(tester.getTopLeft(find.textContaining('mine', findRichText: true)).dy));
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'hello');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _settle(tester);
      final body = _json(api, 'POST /api/chat/rooms/1/messages');
      expect(body['body'], 'hello');
      expect('${body['client_msg_id']}', startsWith('m-'));
      expect(ChatOutbox.instance.items, isEmpty);
    });

    testWidgets('room: offline send shows a waiting bubble, then a failed one can be retried', (tester) async {
      final api = _api()..offline.add('POST /api/chat/rooms/1/messages');
      await _pump(tester, const ChatRoomScreen(room: {'id': 1, 'room_type': 'channel', 'name': '[QA] general'}), api);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'later please');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _settle(tester);
      final cid = ChatOutbox.instance.items.single['client_msg_id'];
      expect(find.byKey(ValueKey('chat-pending-local:$cid')), findsOneWidget);
      expect(find.textContaining('later please', findRichText: true), findsOneWidget);
      api.offline.clear();
      unawaited(ChatOutbox.instance.flush());
      await _settle(tester);
      expect(ChatOutbox.instance.items, isEmpty);
      expect(find.byKey(ValueKey('chat-pending-local:$cid')), findsNothing);
    });

    testWidgets('room: archived → read-only composer', (tester) async {
      await _pump(tester, ChatRoomScreen(room: {'id': 1, 'room_type': 'channel', 'name': '[QA] general', 'archived_at': _ago(const Duration(days: 1))}), _api());
      expect(find.byKey(const ValueKey('chat-archived-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-composer-disabled')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-input')), findsNothing);
    });

    testWidgets('room: hold send → schedule for tomorrow 09:00', (tester) async {
      final api = _api();
      await _pump(tester, const ChatRoomScreen(room: {'id': 1, 'room_type': 'channel', 'name': '[QA] general'}), api);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'morning note');
      await tester.pumpAndSettle();
      await tester.longPress(find.byKey(const ValueKey('chat-send')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-schedule-tomorrow')));
      await _settle(tester);
      final body = _json(api, 'POST /api/chat/rooms/1/scheduled');
      expect(body['body'], 'morning note');
      final at = DateTime.parse('${body['send_at']}').toLocal();
      final t = DateTime.now().add(const Duration(days: 1));
      expect((at.year, at.month, at.day, at.hour, at.minute), (t.year, t.month, t.day, 9, 0));
      expect(api.callKeys, isNot(contains('POST /api/chat/rooms/1/messages')));
    });

    testWidgets('thread: unfollow, and "also send to channel" on a reply', (tester) async {
      final api = _api({
        'GET /api/chat/rooms/1/messages': {
          'list': [_msg(1, 2, 'root'), _msg(4, 2, 'reply', extra: {'thread_root_id': 1})],
          'read_receipts': {},
          'thread_following': true,
        },
      });
      await _pump(tester, const ChatRoomScreen(room: {'id': 1, 'room_type': 'channel', 'name': '[QA] general'}, threadRoot: {'id': 1}), api);
      expect(api.calls.any((c) => c.path == '/api/chat/rooms/1/messages' && c.queryParameters['thread_root'] == '1'), isTrue);
      await tester.tap(find.byKey(const ValueKey('chat-thread-follow')));
      await _settle(tester);
      expect(api.callKeys, contains('DELETE /api/chat/rooms/1/threads/1/follow'));
      await tester.tap(find.byKey(const ValueKey('chat-also-broadcast')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'shipping');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _settle(tester);
      final body = _json(api, 'POST /api/chat/rooms/1/messages');
      expect(body['thread_root_id'], 1);
      expect(body['also_broadcast_to_channel'], isTrue);
    });

    testWidgets('composer: @here and :shortcode: suggestions', (tester) async {
      await _pump(tester, const ChatRoomScreen(room: {'id': 1, 'room_type': 'channel', 'name': '[QA] general'}), _api());
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'hey @he');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-mention-here')));
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('chat-input'))).controller!.text, 'hey @here ');
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'so :fir');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('chat-emoji-suggest-fire')));
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('chat-input'))).controller!.text, 'so 🔥 ');
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '');
      await tester.pumpAndSettle();
    });

    testWidgets('later: tick a saved item → PATCH /saved/:id {completed:true}', (tester) async {
      final api = _api({
        'GET /api/chat/saved': {
          'list': [
            {'message_id': 31, 'saved_at': _ago(const Duration(hours: 1)), 'message': _msg(31, 2, '[QA] check this')},
          ],
        },
        'GET /api/chat/reminders': {'list': []},
        'PATCH /api/chat/saved/31': {'ok': true},
      });
      await _pump(tester, const ChatLaterScreen(), api);
      await tester.tap(find.byKey(const ValueKey('chat-later-check-31')));
      await _settle(tester);
      expect(_json(api, 'PATCH /api/chat/saved/31'), {'completed': true});
    });
  });
}
