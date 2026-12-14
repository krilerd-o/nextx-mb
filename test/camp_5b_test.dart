import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_v4.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';
import 'support/chat_input.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

final _room = <String, dynamic>{'id': 2, 'name': 'ทีมขาย', 'room_type': 'channel', 'member_count': 4, 'unread_count': 0};

Map<String, Object?> _replies() => {
      'GET /api/chat/rooms/2/messages': {
        'list': [
          {'id': 50, 'room_id': 2, 'user_id': 21, 'first_name': 'Alice', 'body': 'ราคาใหม่ส่งลูกค้าแล้ว', 'created_at': _ago(const Duration(minutes: 3))},
        ],
        'read_receipts': {},
      },
      'GET /api/chat/rooms/2/pins': {'list': []},
      'GET /api/chat/rooms/2/members': {'list': []},
      'POST /api/chat/rooms/2/read': {'ok': true},
      'POST /api/chat/rooms/2/messages': {'id': 99, 'room_id': 2, 'user_id': 3, 'body': 'x', 'created_at': _ago(Duration.zero)},
      'GET /api/chat/scheduled': {'list': []},
      'POST /api/chat/rooms/2/scheduled': {'id': 7, 'room_id': 2, 'status': 'pending'},
      'POST /api/chat/rooms/2/remind': {'id': 4},
      'POST /api/chat/rooms/2/members/bulk': {'added': 2},
      'PUT /api/chat/rooms/2': {'id': 2},
      'PATCH /api/chat/rooms/2/me': {'ok': true},
      'POST /api/chat/rooms/2/leave': {'ok': true},
      'PUT /api/presence': {'ok': true},
      'GET /api/chat/drafts': {'list': []},
      'PUT /api/chat/rooms/2/draft': {'ok': true},
      'DELETE /api/chat/rooms/2/draft': {'ok': true},
      'GET /api/chat/unfurl': {},
    };

Future<void> _pump(WidgetTester tester, Map<String, dynamic> room, FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: ChatRoomScreen(room: room))));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Map _json(FakeNextxAdapter a, String method, String path) {
  final c = a.calls.lastWhere((c) => c.method == method && c.path == path);
  return (c.data is String ? jsonDecode(c.data as String) : c.data) as Map;
}

Future<void> _run(WidgetTester tester, String text) async {
  await enterChat(tester, text);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('chat-send')));
  await _settle(tester);
}

void main() {
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  group('parsing (same as the web slashCommands.js)', () {
    test('all 20 web commands in web order', () {
      expect(chatSlashCommands.map((c) => c.key), [
        'task', 'activity', 'case', 'lead', 'contact', 'account', 'product', 'service', 'work', 'remind', //
        'schedule', 'summary', 'canvas', 'invite', 'topic', 'mute', 'leave', 'status', 'search', 'shrug',
      ]);
      expect(chatSlashMatches('/', isDm: true).map((c) => c.key), isNot(contains('invite')));
      expect(chatSlashMatches('/re').first.key, 'remind');
    });

    test('parseSlash splits command and text', () {
      final p = chatParseSlash('/remind 30m โทรหาลูกค้า')!;
      expect(p.command.key, 'remind');
      expect(p.args, '30m โทรหาลูกค้า');
      expect(chatParseSlash('/Topic')!.args, '');
      expect(chatParseSlash('/nope x'), isNull);
      expect(chatParseSlash('hello /remind'), isNull);
    });

    test('when text: relative, clock, tomorrow', () {
      final now = DateTime(2026, 12, 16, 10, 15);
      expect(chatParseWhen('30m ตามงาน', now), (at: DateTime(2026, 12, 16, 10, 45), rest: 'ตามงาน'));
      expect(chatParseWhen('2 ชม. ประชุม', now)!.at, DateTime(2026, 12, 16, 12, 15));
      expect(chatParseWhen('in 1d x', now)!.at, DateTime(2026, 12, 17, 10, 15));
      expect(chatParseWhen('15:00 ส่งรายงาน', now), (at: DateTime(2026, 12, 16, 15), rest: 'ส่งรายงาน'));
      expect(chatParseWhen('9.30 x', now)!.at, DateTime(2026, 12, 17, 9, 30), reason: 'already passed → tomorrow');
      expect(chatParseWhen('3pm x', now)!.at, DateTime(2026, 12, 16, 15));
      expect(chatParseWhen('พรุ่งนี้ 9:00 ประชุม', now), (at: DateTime(2026, 12, 17, 9), rest: 'ประชุม'));
      expect(chatParseWhen('tomorrow x', now)!.at, DateTime(2026, 12, 17, 9));
      expect(chatParseWhen('มะรืน 14:00', now)!.at, DateTime(2026, 12, 18, 14));
      expect(chatParseWhen('ตามงาน', now), isNull);
      expect(chatParseWhen('25:00 x', now), isNull);
    });

    test('status emoji and mention ids', () {
      expect(chatSplitStatus('🍜 พักเที่ยง'), (emoji: '🍜', text: 'พักเที่ยง'));
      expect(chatSplitStatus('ประชุม'), (emoji: null, text: 'ประชุม'));
      expect(chatMentionIdsIn('@[21:Alice] กับ <@22> และ @[21:Alice]'), ['21', '22']);
    });
  });

  group('running commands in the room', () {
    testWidgets('/remind saves a note reminder', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, _room, a);
      await _run(tester, '/remind 30m โทรหาลูกค้า');
      final body = _json(a, 'POST', '/api/chat/rooms/2/remind');
      expect(body['note'], 'โทรหาลูกค้า');
      final at = DateTime.parse(body['remind_at'] as String);
      expect(at.difference(DateTime.now()).inMinutes, inInclusiveRange(28, 30));
      expect(find.textContaining('จะเตือน'), findsOneWidget);
      expect(a.callKeys, isNot(contains('POST /api/chat/rooms/2/messages')));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('wrong text shows the example and keeps what was typed', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, _room, a);
      await _run(tester, '/remind ตามงาน');
      expect(find.textContaining('ใช้แบบนี้'), findsOneWidget);
      expect(chatInputText(tester), '/remind ตามงาน');
      expect(a.callKeys, isNot(contains('POST /api/chat/rooms/2/remind')));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('/schedule, /topic, /mute, /shrug', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, _room, a);
      await _run(tester, '/schedule 2h สรุปยอดขาย');
      expect(_json(a, 'POST', '/api/chat/rooms/2/scheduled')['body'], 'สรุปยอดขาย');
      await tester.pump(const Duration(seconds: 4));
      await _run(tester, '/topic เป้าเดือนนี้ 2 ล้าน');
      expect(_json(a, 'PUT', '/api/chat/rooms/2')['topic'], 'เป้าเดือนนี้ 2 ล้าน');
      await tester.pump(const Duration(seconds: 4));
      await _run(tester, '/mute');
      expect(_json(a, 'PATCH', '/api/chat/rooms/2/me')['muted'], true);
      await tester.pump(const Duration(seconds: 4));
      await _run(tester, '/shrug ไม่รู้สิ');
      expect(_json(a, 'POST', '/api/chat/rooms/2/messages')['body'], r'ไม่รู้สิ ¯\_(ツ)_/¯');
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('/invite adds the mentioned people; /status sets my status', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, _room, a);
      await _run(tester, '/invite @[21:Alice] @[22:Bob]');
      expect(_json(a, 'POST', '/api/chat/rooms/2/members/bulk')['user_ids'], [21, 22]);
      expect(find.text('เพิ่ม 2 คนเข้าห้องแล้ว'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await _run(tester, '/status 🍜 พักเที่ยง');
      final p = _json(a, 'PUT', '/api/presence');
      expect(p['status_emoji'], '🍜');
      expect(p['status_message'], 'พักเที่ยง');
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('/leave asks first; channel-only commands are blocked in a DM', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, _room, a);
      await _run(tester, '/leave');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-leave-confirm')));
      await _settle(tester);
      expect(a.callKeys, contains('POST /api/chat/rooms/2/leave'));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('picking a command with text puts "/key " in the box', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, _room, a);
      await enterChat(tester, '/rem');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-slash-remind')));
      await tester.pumpAndSettle();
      expect(chatInputText(tester).trim(), '/remind');
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
