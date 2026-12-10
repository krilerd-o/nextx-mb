import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_rules.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_home_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_message_bubble.dart';
import 'package:nextx_mobile/services/chat_outbox.dart';
import 'package:nextx_mobile/services/realtime_service.dart';

import 'support/fake_api.dart';

final _now = DateTime.now().toUtc();

Map<String, dynamic> _msg(int id, int user, String body, {int total = 60, Map<String, dynamic> extra = const {}}) => {
      'id': id,
      'room_id': 1,
      'user_id': user,
      'first_name': '[QA]',
      'last_name': user == 3 ? 'Me' : 'Other',
      'body': body,
      'created_at': _now.subtract(Duration(minutes: total - id)).toIso8601String(),
      'attachments': <Map<String, dynamic>>[],
      ...extra,
    };

FakeNextxAdapter _api(List<Map<String, dynamic>> messages, {int? lastRead, Map<String, Object?> extra = const {}}) => FakeNextxAdapter({
      'GET /api/chat/rooms': [
        {'id': 1, 'room_type': 'channel', 'name': '[QA] general', 'unread_count': 0, 'last_message': {'id': messages.last['id'], 'user_id': 2, 'body': 'x'}},
        {'id': 2, 'room_type': 'dm', 'display_name': '[QA] Second', 'peer': {'id': 2, 'name': '[QA] Second'}, 'unread_count': 0, 'last_message': {'id': 8, 'user_id': 2, 'body': 'yo'}},
      ],
      'GET /api/chat/sidebar': {'sections': [], 'collapsed_builtin': []},
      'GET /api/presence': {'presence': {}},
      'GET /api/users': const [],
      'GET /api/chat/rooms/1/messages': {
        'list': messages,
        'read_receipts': {},
        'my_last_read_message_id': ?lastRead,
        'has_more_before': false,
        'has_more_after': false,
      },
      'GET /api/chat/rooms/1/pins': {'list': []},
      'GET /api/chat/rooms/1/members': {'list': []},
      'GET /api/chat/drafts': {'list': []},
      'POST /api/chat/rooms/1/read': {'ok': true},
      ...extra,
    });

Future<void> _settle(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _pump(WidgetTester tester, Widget home, FakeNextxAdapter adapter, {Size size = const Size(430, 932)}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(adapter);
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: home)));
  await _settle(tester);
}

int _reads(FakeNextxAdapter a) => a.callKeys.where((k) => k == 'POST /api/chat/rooms/1/read').length;

const _room = {'id': 1, 'room_type': 'channel', 'name': '[QA] general'};

void main() {
  setUp(() => ChatOutbox.instance.resetForTest());

  group('G1 mark unread keeps you in the room', () {
    test('new last-read marker: server value, else the message before it', () {
      final list = [_msg(4, 2, 'a'), _msg(7, 2, 'b'), _msg(9, 2, 'c')];
      expect(chatLastReadBefore(list, '9', serverLastRead: '6'), '6');
      expect(chatLastReadBefore(list, '9'), '7');
      expect(chatLastReadBefore(list, '4'), '3');
      expect(chatLastReadBefore(list, '9', serverLastRead: 'null'), '7');
    });

    testWidgets('stays open, moves "New" before the message, stops marking read, tells the room list', (tester) async {
      final api = _api(
        [_msg(1, 2, 'alpha one'), _msg(2, 2, 'bravo two'), _msg(3, 2, 'charlie three')],
        extra: {'POST /api/chat/rooms/1/unread': {'room_id': 1, 'last_read_message_id': 1, 'unread_count': 2}},
      );
      final events = <RealtimeEvent>[];
      final sub = RealtimeService.instance.on('read_state').listen(events.add);
      addTearDown(sub.cancel);
      await _pump(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('open'),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ChatRoomScreen(room: _room))),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        api,
      );
      await tester.tap(find.byKey(const ValueKey('open')));
      await _settle(tester, 12);
      expect(find.byKey(const ValueKey('chat-new-divider')), findsNothing);
      final readsBefore = _reads(api);

      await tester.longPress(find.textContaining('bravo two', findRichText: true));
      await tester.pumpAndSettle();
      final item = find.byKey(const ValueKey('chat-act-markUnread'));
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await _settle(tester, 12);

      // Still in the room.
      expect(find.byType(ChatRoomScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('open')), findsNothing);
      final unreadBody = api.calls.lastWhere((c) => c.path == '/api/chat/rooms/1/unread').data;
      expect(unreadBody is String ? jsonDecode(unreadBody) : unreadBody, {'message_id': 2});
      // "New" sits between alpha (read) and bravo (unread again).
      final y = tester.getTopLeft(find.byKey(const ValueKey('chat-new-divider'))).dy;
      expect(y, greaterThan(tester.getTopLeft(find.textContaining('alpha one', findRichText: true)).dy));
      expect(y, lessThan(tester.getTopLeft(find.textContaining('bravo two', findRichText: true)).dy));
      // The room list hears about it (badge).
      expect(events.last.roomId, '1');
      expect(events.last.data['unread_count'], 2);
      // Scrolling / a new message does not mark read again.
      await tester.drag(find.byKey(const ValueKey('chat-messages')), const Offset(0, -40));
      await _settle(tester);
      RealtimeService.instance.dispatchForTest('new_message', _msg(4, 2, 'delta four'));
      await _settle(tester);
      expect(_reads(api), readsBefore);
    });

    testWidgets('the room list badge follows the read_state event at once', (tester) async {
      final api = _api([_msg(1, 2, 'x')]);
      await _pump(tester, const ChatHomeScreen(), api);
      expect(find.byKey(const ValueKey('chat-unread-2')), findsNothing);
      RealtimeService.instance.emitLocal('read_state', {'room_id': 2, 'unread_count': 3});
      await _settle(tester);
      expect(find.descendant(of: find.byKey(const ValueKey('chat-unread-2')), matching: find.text('3')), findsOneWidget);
    });
  });

  group('G2 jump-to-unread pill', () {
    // Tall messages: even 3 unread push the "New" divider off screen.
    final tall = List.filled(30, 'บรรทัดยาว line').join('\n');

    testWidgets('shows for a few unread when the divider is off screen; tap jumps, then gone', (tester) async {
      final list = [for (var i = 1; i <= 10; i++) _msg(i, 2, 'm$i\n$tall')];
      await _pump(tester, const ChatRoomScreen(room: _room), _api(list, lastRead: 7));
      final pill = find.byKey(const ValueKey('chat-jump-unread'));
      expect(pill, findsOneWidget);
      expect(find.descendant(of: pill, matching: find.textContaining('3')), findsOneWidget);
      await tester.tap(find.descendant(of: pill, matching: find.textContaining('ข้อความใหม่')));
      await _settle(tester, 20);
      expect(pill, findsNothing);
      await tester.pump(const Duration(seconds: 2)); // highlight fades
      final y = tester.getTopLeft(find.byKey(const ValueKey('chat-new-divider'))).dy;
      expect(y, inInclusiveRange(0, 932));
    });

    testWidgets('hidden while the divider is on screen', (tester) async {
      final list = [for (var i = 1; i <= 4; i++) _msg(i, 2, 'short $i')];
      await _pump(tester, const ChatRoomScreen(room: _room), _api(list, lastRead: 2));
      expect(find.byKey(const ValueKey('chat-new-divider')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-jump-unread')), findsNothing);
    });

    testWidgets('can be dismissed without jumping', (tester) async {
      final list = [for (var i = 1; i <= 10; i++) _msg(i, 2, 'm$i\n$tall')];
      await _pump(tester, const ChatRoomScreen(room: _room), _api(list, lastRead: 8));
      expect(find.byKey(const ValueKey('chat-jump-unread')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-jump-unread-dismiss')));
      await _settle(tester);
      expect(find.byKey(const ValueKey('chat-jump-unread')), findsNothing);
    });
  });

  group('G3 Block Kit rich_text', () {
    final block = {
      'type': 'rich_text',
      'elements': [
        {
          'type': 'rich_text_section',
          'elements': [
            {'type': 'text', 'text': 'Hello '},
            {'type': 'text', 'text': 'bold', 'style': {'bold': true}},
            {'type': 'text', 'text': ' '},
            {'type': 'text', 'text': 'it', 'style': {'italic': true}},
            {'type': 'text', 'text': ' '},
            {'type': 'text', 'text': 'gone', 'style': {'strike': true}},
            {'type': 'text', 'text': ' '},
            {'type': 'text', 'text': 'x = 1', 'style': {'code': true}},
            {'type': 'text', 'text': ' '},
            {'type': 'link', 'url': 'https://ex.co', 'text': 'site'},
            {'type': 'text', 'text': ' '},
            {'type': 'user', 'user_id': 'U1'},
            {'type': 'text', 'text': ' '},
            {'type': 'channel', 'channel_id': 'C9'},
            {'type': 'text', 'text': ' '},
            {'type': 'emoji', 'name': 'fire'},
            {'type': 'emoji', 'name': 'smile', 'unicode': '1f604'},
            {'type': 'broadcast', 'range': 'here'},
          ],
        },
        {
          'type': 'rich_text_list',
          'style': 'bullet',
          'indent': 0,
          'elements': [
            {'type': 'rich_text_section', 'elements': [{'type': 'text', 'text': 'one'}]},
            {'type': 'rich_text_section', 'elements': [{'type': 'text', 'text': 'two'}]},
          ],
        },
        {
          'type': 'rich_text_list',
          'style': 'ordered',
          'indent': 1,
          'offset': 2,
          'elements': [
            {'type': 'rich_text_section', 'elements': [{'type': 'text', 'text': 'sub'}]},
          ],
        },
        {'type': 'rich_text_quote', 'elements': [{'type': 'text', 'text': 'quoted'}]},
        {'type': 'rich_text_preformatted', 'elements': [{'type': 'text', 'text': 'a < b\nc'}]},
      ],
    };

    test('section runs keep styles, links, mentions and emoji', () {
      chatRoomNameCache['C9'] = 'general';
      final p = chatRichTextParagraphs(block, userNames: const {'U1': 'Somchai'});
      expect(p.map((e) => e.kind), ['section', 'item', 'item', 'item', 'quote', 'pre']);
      final runs = p.first.runs;
      expect(runs.firstWhere((r) => r.text == 'bold').bold, isTrue);
      expect(runs.firstWhere((r) => r.text == 'it').italic, isTrue);
      expect(runs.firstWhere((r) => r.text == 'gone').strike, isTrue);
      expect(runs.firstWhere((r) => r.text == 'x = 1').code, isTrue);
      expect(runs.firstWhere((r) => r.text == 'site').url, 'https://ex.co');
      expect(runs.firstWhere((r) => r.text == '@Somchai').mention, isTrue);
      expect(runs.firstWhere((r) => r.text == '#general').mention, isTrue);
      expect(runs.any((r) => r.text == '🔥'), isTrue);
      expect(runs.any((r) => r.text == '😄'), isTrue);
      expect(runs.firstWhere((r) => r.text == '@here').mention, isTrue);
      expect([for (final x in p.where((e) => e.kind == 'item')) x.marker], ['•', '•', 'c.']);
      expect(p[3].indent, 1);
      expect(p.last.runs.single.code, isTrue);
      expect(p.last.text, 'a < b\nc');
    });

    test('list markers by level', () {
      expect(chatRichListMarker('bullet', 0, 1), '•');
      expect(chatRichListMarker('bullet', 1, 1), '◦');
      expect(chatRichListMarker('ordered', 0, 3), '3.');
      expect(chatRichListMarker('ordered', 1, 28), 'ab.');
      expect(chatRichListMarker('ordered', 2, 4), 'iv.');
    });

    test('parse keeps rich_text; body duplicate detection ignores mentions and markup', () {
      final blocks = chatParseBlocks([block], userNames: const {'U1': 'Somchai'});
      expect(blocks.single['type'], 'rich_text');
      expect(chatParseBlocks([{'type': 'rich_text'}]), isEmpty);
      final simple = chatParseBlocks([
        {
          'type': 'rich_text',
          'elements': [
            {
              'type': 'rich_text_section',
              'elements': [
                {'type': 'text', 'text': 'Deploy '},
                {'type': 'text', 'text': 'done', 'style': {'bold': true}},
                {'type': 'text', 'text': ' for '},
                {'type': 'user', 'user_id': 'U1'},
                {'type': 'emoji', 'name': 'tada'},
              ],
            },
          ],
        },
      ]);
      expect(chatBodyDuplicatesRichText('Deploy *done* for <@U1> :tada:', simple), isTrue);
      expect(chatBodyDuplicatesRichText('Deploy **done** for @[1:Somchai] 🎉', simple), isTrue);
      expect(chatBodyDuplicatesRichText('Something else entirely', simple), isFalse);
      expect(chatBodyDuplicatesRichText('Deploy done', const []), isFalse);
    });

    test('body with bare links / labelled links / dates still counts as a duplicate', () {
      List<Map<String, dynamic>> rt(List<Map<String, dynamic>> els) => chatParseBlocks([
            {
              'type': 'rich_text',
              'elements': [
                {'type': 'rich_text_section', 'elements': els},
              ],
            },
          ]);
      final bare = rt([
        {'type': 'text', 'text': 'see '},
        {'type': 'link', 'url': 'https://example.com'},
      ]);
      expect(chatBodyDuplicatesRichText('see <https://example.com>', bare), isTrue);
      final labelled = rt([
        {'type': 'text', 'text': 'open '},
        {'type': 'link', 'url': 'https://example.com', 'text': 'the doc'},
      ]);
      expect(chatBodyDuplicatesRichText('open <https://example.com|the doc>', labelled), isTrue);
      expect(chatBodyDuplicatesRichText('open [the doc](https://example.com)', labelled), isTrue);
      final date = rt([
        {'type': 'text', 'text': 'due '},
        {'type': 'date', 'timestamp': 1700000000, 'format': '{date_short}', 'fallback': 'Feb 18'},
      ]);
      expect(chatBodyDuplicatesRichText('due <!date^1700000000^{date_short}|Feb 18>', date), isTrue);
    });

    testWidgets('bubble draws the blocks once (no repeated body text) and links open', (tester) async {
      final opened = <String>[];
      SharedPreferences.setMockInitialValues({});
      final config = AppConfig();
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: config,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChatMessageBubble(
                message: {
                  'id': 1,
                  'user_id': 2,
                  'first_name': 'Slack',
                  'body': 'Hello *bold* _it_ ~gone~ `x = 1` <https://ex.co|site> <@U1> <#C9> :fire: :smile: <!here>\none\ntwo\nsub\nquoted\na < b\nc',
                  'created_at': _now.toIso8601String(),
                  'blocks': [block],
                },
                me: '3',
                showName: true,
                showAvatar: true,
                onLongPress: () {},
                userNames: const {'U1': 'Somchai'},
                onOpenUrl: (u) async => opened.add(u),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(find.byKey(const ValueKey('chat-rich-text')), findsOneWidget);
      expect(find.textContaining('Hello', findRichText: true), findsOneWidget);
      expect(find.textContaining('@Somchai', findRichText: true), findsOneWidget);
      expect(find.text('c.'), findsOneWidget);
      expect(find.text('a < b\nc'), findsOneWidget);
      await tester.tapOnText(find.textRange.ofSubstring('site'));
      expect(opened, ['https://ex.co']);
    });
  });
}
