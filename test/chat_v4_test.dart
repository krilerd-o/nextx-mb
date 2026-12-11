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
import 'package:nextx_mobile/services/unread_service.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

final _room = <String, dynamic>{
  'id': 2,
  'name': '[QA] ทีมขาย',
  'room_type': 'channel',
  'member_count': 4,
  'unread_count': 0,
  'my_last_read_message_id': 50,
};

Map<String, Object?> _replies({List<Map<String, dynamic>> scheduled = const [], List<Map<String, dynamic>> drafts = const []}) => {
      'GET /api/chat/rooms/2/messages': {
        'list': [
          {'id': 50, 'room_id': 2, 'user_id': 21, 'first_name': '[QA] Alice', 'body': 'ราคาใหม่ส่งลูกค้าแล้ว', 'created_at': _ago(const Duration(minutes: 3))},
        ],
        'read_receipts': {},
      },
      'GET /api/chat/rooms/2/pins': {'list': []},
      'GET /api/chat/rooms/2/members': {'list': []},
      'POST /api/chat/rooms/2/read': {'ok': true},
      'POST /api/chat/rooms/2/messages': {'id': 99, 'room_id': 2, 'user_id': 3, 'body': 'x', 'created_at': _ago(Duration.zero)},
      'GET /api/chat/scheduled': {'list': scheduled},
      'POST /api/chat/rooms/2/scheduled': {'id': 7, 'room_id': 2, 'status': 'pending'},
      'POST /api/chat/rooms/2/messages/50/remind': {'id': 4},
      'GET /api/chat/drafts': {'list': drafts},
      'PUT /api/chat/rooms/2/draft': {'ok': true},
      'DELETE /api/chat/rooms/2/draft': {'ok': true},
      'GET /api/chat/file-token': {'token': '3.999.sig', 'expires_at': DateTime.now().add(const Duration(hours: 12)).toUtc().toIso8601String()},
      'POST /api/entity/lead': {'id': 55, 'lead_firstname': 'สมชาย'},
      'GET /api/chat/unfurl': {},
    };

Future<AppConfig> _pump(WidgetTester tester, Widget screen, FakeNextxAdapter adapter, {bool v4 = true, Map<String, String> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', businessName: '[QA] บริษัททดสอบ'));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(MobileServerInfo(features: {'chat_v2', 'chat_v3', if (v4) 'chat_v4'}));
  if (prefs.isNotEmpty) {
    final p = await SharedPreferences.getInstance();
    for (final e in prefs.entries) {
      await p.setString(e.key.replaceAll('{scope}', config.businessScope), e.value);
    }
  }
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: screen)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  return config;
}

Map _json(FakeNextxAdapter a, String method, String path) {
  final c = a.calls.lastWhere((c) => c.method == method && c.path == path);
  return (c.data is String ? jsonDecode(c.data as String) : c.data) as Map;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  group('helpers', () {
    test('quick times are in the future; labels are Thai time', () {
      final now = DateTime.utc(2026, 12, 4, 3); // Fri 10:00 in Thailand
      final q = chatQuickTimes(now: now, reminder: true);
      expect(q.map((e) => e.key), ['20m', '1h', '3h', 'today17', 'tomorrow9', 'monday9']);
      for (final e in q) {
        expect(e.at.isAfter(now), isTrue, reason: e.key);
      }
      expect(q.firstWhere((e) => e.key == 'tomorrow9').at, DateTime.utc(2026, 12, 5, 2));
      expect(q.firstWhere((e) => e.key == 'monday9').at, DateTime.utc(2026, 12, 7, 2));
      expect(chatWhenLabel(DateTime.utc(2026, 12, 4, 7, 5), now: now), 'วันนี้ 14:05');
      expect(chatWhenLabel(DateTime.utc(2026, 12, 5, 2), now: now), 'พรุ่งนี้ 09:00');
      expect(chatWhenLabel(DateTime.utc(2026, 12, 7, 2), now: now), 'จ. 07/12 09:00');
      // After 17:00 there is no "today 17:00".
      expect(chatQuickTimes(now: DateTime.utc(2026, 12, 4, 11)).any((e) => e.key == 'today17'), isFalse);
    });

    test('slash matches, payloads and message match the web', () {
      expect(chatSlashMatches('/').length, chatSlashCommands.length);
      expect(chatSlashMatches('/le').map((c) => c.key), ['lead']);
      expect(chatSlashMatches('/lead x'), isEmpty);
      expect(chatSlashMatches('hello /le'), isEmpty);
      final task = chatSlashCommands.firstWhere((c) => c.key == 'task');
      final p = chatSlashPayload(task, {'subject': 'โทรหาลูกค้า', 'activitytype': 'Meeting'}, ownerId: '3', start: DateTime.utc(2026, 12, 4, 3));
      expect(p, {'subject': 'โทรหาลูกค้า', 'activitytype': 'Task', 'date_start': '2026-12-04 10:00:00', 'owner': 3});
      final lead = chatSlashCommands.firstWhere((c) => c.key == 'lead');
      expect(chatSlashPayload(lead, {'first': 'สมชาย', 'last': ''}), {'lead_firstname': 'สมชาย', 'lead_lastname': null});
      expect(chatSlashMessage(task, 'โทรหาลูกค้า', '12'), '✅ มีงานใหม่: โทรหาลูกค้า. กดดูรายละเอียด: [activity:12]');
      expect(chatSlashMessage(lead, 'สมชาย', '55'), '🎯 มีผู้มุ่งหวังใหม่: สมชาย. กดดูรายละเอียด: [lead:55]');
    });

    test('record tokens become links', () {
      final html = chatRecordLinksToHtml('ดู [lead:55] และ [task:3]');
      expect(html, contains('href="nextx-record:lead/55"'));
      expect(html, contains('href="nextx-record:activity/3"'));
      expect(chatRecordLinkTarget('nextx-record:lead/55'), ('lead', '55'));
      expect(chatRecordLinkTarget('https://x.com'), isNull);
    });

    test('file token puts the checked route first', () async {
      final config = AppConfig();
      final api = config.apiClient;
      expect(api.chatFileUrls('chat/a b.png').first, endsWith('/uploads/chat/a%20b.png'));
      api.debugSetChatFileToken('3.99.s+g');
      final urls = api.chatFileUrls('chat/a b.png');
      expect(urls.first, endsWith('/api/chat/upload/chat/a%20b.png?ft=3.99.s%2Bg'));
      expect(urls.last, endsWith('/uploads/chat/a%20b.png'));
      // Expired tokens are ignored; non-chat paths are untouched.
      api.debugSetChatFileToken('t', DateTime.now().subtract(const Duration(minutes: 1)));
      expect(api.chatFileUrls('chat/x.png').first, contains('/uploads/'));
      api.debugSetChatFileToken('t');
      expect(api.chatFileUrls('docs/x.pdf').first, contains('/uploads/docs/'));
    });

    test('chat and camp menu rows count team-chat unread', () async {
      final a = FakeNextxAdapter({
        'GET /api/menu-counts': {'counts': {'community-chat': 4, 'camp': 4, 'social-platform': 2}},
      });
      final config = AppConfig();
      config.apiClient.debugSetHttpAdapter(a);
      ChatUnread.instance.reset();
      await ChatUnread.instance.refresh(config.apiClient);
      expect(ChatUnread.instance.count, 4);
      expect(menuItemCounter('chat')!.count(), 4);
      expect(menuItemCounter('camp')!.count(), 4);
      ChatUnread.instance.reset();
    });
  });

  group('room', () {
    testWidgets('hold send → pick a time → scheduled; strip shows; input clears', (tester) async {
      final r = _replies();
      final a = FakeNextxAdapter(r);
      await _pump(tester, ChatRoomScreen(room: _room), a);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'ส่งตอนเช้านะ');
      await tester.pumpAndSettle();
      r['GET /api/chat/scheduled'] = {
        'list': [
          {'id': 7, 'room_id': 2, 'body': 'ส่งตอนเช้านะ', 'send_at': DateTime.now().add(const Duration(hours: 1)).toUtc().toIso8601String(), 'status': 'pending'},
        ],
      };
      await tester.longPress(find.byKey(const ValueKey('chat-send')));
      await tester.pumpAndSettle();
      expect(find.text('ตั้งเวลาส่ง'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('chat-when-1h')));
      await _settle(tester);
      final body = _json(a, 'POST', '/api/chat/rooms/2/scheduled');
      expect(body['body'], 'ส่งตอนเช้านะ');
      expect(body['source_ui'], 'community-chat');
      final at = DateTime.parse(body['send_at'] as String);
      expect(at.difference(DateTime.now()).inMinutes, inInclusiveRange(58, 60));
      expect(a.callKeys, isNot(contains('POST /api/chat/rooms/2/messages')));
      expect(tester.widget<TextField>(find.byKey(const ValueKey('chat-input'))).controller!.text, isEmpty);
      expect(find.byKey(const ValueKey('chat-scheduled-strip')), findsOneWidget);
      expect(find.text('ตั้งเวลาส่งไว้ 1 ข้อความ'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('remind me later on a message', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, ChatRoomScreen(room: _room), a);
      await tester.longPress(find.text('ราคาใหม่ส่งลูกค้าแล้ว'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-act-remind')));
      await tester.pumpAndSettle();
      expect(find.text('เตือนฉันเกี่ยวกับข้อความนี้'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('chat-when-note')), 'ตามลูกค้า');
      await tester.tap(find.byKey(const ValueKey('chat-when-tomorrow9')));
      await _settle(tester);
      final body = _json(a, 'POST', '/api/chat/rooms/2/messages/50/remind');
      expect(body['note'], 'ตามลูกค้า');
      expect(DateTime.parse(body['remind_at'] as String).toUtc().hour, 2, reason: '09:00 Thai time');
      expect(find.textContaining('จะเตือนคุณ พรุ่งนี้ 09:00'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('/ lists commands; /lead creates the record and posts its link', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, ChatRoomScreen(room: _room), a);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '/');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-slash-list')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '/le');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-slash-lead')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-slash-case')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chat-slash-lead')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('slash-first')), 'สมชาย');
      await tester.enterText(find.byKey(const ValueKey('slash-last')), 'ใจดี');
      await tester.tap(find.byKey(const ValueKey('slash-save')));
      await _settle(tester);
      expect(_json(a, 'POST', '/api/entity/lead'), {'lead_firstname': 'สมชาย', 'lead_lastname': 'ใจดี'});
      expect(_json(a, 'POST', '/api/chat/rooms/2/messages')['body'], '🎯 มีผู้มุ่งหวังใหม่: สมชาย ใจดี. กดดูรายละเอียด: [lead:55]');
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('drafts sync to the server; the server draft fills an empty input', (tester) async {
      final a = FakeNextxAdapter(_replies(drafts: [
        {'room_id': 2, 'thread_root_id': null, 'body': 'ร่างจากคอม'},
      ]));
      await _pump(tester, ChatRoomScreen(room: _room), a);
      await _settle(tester);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('chat-input'))).controller!.text, 'ร่างจากคอม');
      expect(a.callKeys, isNot(contains('PUT /api/chat/rooms/2/draft')), reason: 'loading the draft does not echo it back');
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'ร่างใหม่');
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 1000));
      expect(_json(a, 'PUT', '/api/chat/rooms/2/draft')['body'], 'ร่างใหม่');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _settle(tester);
      expect(a.callKeys, contains('DELETE /api/chat/rooms/2/draft'));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('older servers: no schedule, slash or remind', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, ChatRoomScreen(room: _room), a, v4: false);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '/');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-slash-list')), findsNothing);
      await tester.longPress(find.text('ราคาใหม่ส่งลูกค้าแล้ว'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-act-remind')), findsNothing);
      expect(a.callKeys.where((k) => k.contains('/scheduled') || k.contains('/drafts') || k.contains('file-token')), isEmpty);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('record link renders in the bubble', (tester) async {
      final r = _replies();
      (r['GET /api/chat/rooms/2/messages'] as Map)['list'] = [
        {'id': 51, 'room_id': 2, 'user_id': 21, 'first_name': '[QA] Alice', 'body': '🎯 มีผู้มุ่งหวังใหม่: สมชาย. กดดูรายละเอียด: [lead:55]', 'created_at': _ago(const Duration(minutes: 1))},
      ];
      await _pump(tester, ChatRoomScreen(room: _room), FakeNextxAdapter(r));
      expect(find.byKey(const ValueKey('chat-record-lead-55')), findsOneWidget);
      expect(find.text('เปิดผู้มุ่งหวัง'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('lists', () {
    testWidgets('scheduled: change time, cancel', (tester) async {
      final a = FakeNextxAdapter({
        'GET /api/chat/scheduled': {
          'list': [
            {'id': 7, 'room_id': 2, 'body': 'สรุปยอดเช้านี้', 'send_at': DateTime.now().add(const Duration(hours: 2)).toUtc().toIso8601String(), 'status': 'pending'},
            {'id': 8, 'room_id': 2, 'body': 'ส่งไม่ได้', 'send_at': _ago(const Duration(minutes: 5)), 'status': 'failed'},
          ],
        },
        'PATCH /api/chat/scheduled/7': {'id': 7},
        'DELETE /api/chat/scheduled/7': {'ok': true},
      });
      await _pump(tester, const ChatScheduledScreen(roomNames: {'2': '#ทีมขาย'}), a);
      expect(find.text('สรุปยอดเช้านี้'), findsOneWidget);
      expect(find.textContaining('ส่งไม่สำเร็จ'), findsOneWidget);
      expect(find.textContaining('#ทีมขาย'), findsNWidgets(2));
      await tester.tap(find.byKey(const ValueKey('chat-sched-menu-7')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-sched-time')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-when-3h')));
      await _settle(tester);
      expect(_json(a, 'PATCH', '/api/chat/scheduled/7')['send_at'], isNotNull);
      await tester.tap(find.byKey(const ValueKey('chat-sched-menu-7')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-sched-cancel')));
      await _settle(tester);
      expect(a.callKeys, contains('DELETE /api/chat/scheduled/7'));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('reminders: list and cancel', (tester) async {
      final a = FakeNextxAdapter({
        'GET /api/chat/reminders': {
          'list': [
            {'id': 4, 'room_id': 2, 'message_id': 50, 'preview': 'ราคาใหม่ส่งลูกค้าแล้ว', 'note': 'ตามลูกค้า', 'remind_at': DateTime.now().add(const Duration(hours: 3)).toUtc().toIso8601String()},
          ],
        },
        'DELETE /api/chat/reminders/4': {'ok': true},
      });
      await _pump(tester, const ChatRemindersScreen(), a);
      expect(find.text('ราคาใหม่ส่งลูกค้าแล้ว'), findsOneWidget);
      expect(find.textContaining('ตามลูกค้า'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-rem-cancel-4')));
      await _settle(tester);
      expect(a.callKeys, contains('DELETE /api/chat/reminders/4'));
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
