import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_format.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/camp/camp_lists.dart';
import 'package:nextx_mobile/screens/camp/camp_sheets.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_saved_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_rich.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Future<AppConfig> _pump(WidgetTester tester, Widget home, FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3'}));
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: home)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  return config;
}

Map _json(FakeNextxAdapter a, String method, String path) {
  final c = a.calls.lastWhere((c) => c.method == method && c.path == path);
  return (c.data is String ? jsonDecode(c.data as String) : c.data) as Map;
}

Widget _opener(Future<void> Function(BuildContext) open) => Builder(builder: (ctx) => Scaffold(body: TextButton(onPressed: () => open(ctx), child: const Text('open'))));

final _rooms = [
  {'id': 2, 'name': 'ทีมขาย', 'room_type': 'channel'},
  {'id': 4, 'name': 'ประกาศ', 'room_type': 'channel'},
];

void main() {
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
    ChatLinkCard.debugImage = null;
  });

  group('status + pause notifications', () {
    test('clear-after and pause times match the web', () {
      final now = DateTime(2026, 12, 16, 10, 15); // Wednesday
      expect(campStatusExpiry('never', now), isNull);
      expect(campStatusExpiry('30m', now), DateTime(2026, 12, 16, 10, 45));
      expect(campStatusExpiry('4h', now), DateTime(2026, 12, 16, 14, 15));
      expect(campStatusExpiry('today', now), DateTime(2026, 12, 16, 23, 59, 59));
      expect(campStatusExpiry('week', now), DateTime(2026, 12, 20, 23, 59, 59), reason: 'to Sunday');
      expect(campPauseUntil('60', now), DateTime(2026, 12, 16, 11, 15));
      expect(campPauseUntil('tomorrow', now), DateTime(2026, 12, 17, 9));
      expect(chatDndTime(DateTime(2026, 12, 17, 9), now), 'พรุ่งนี้ 09:00');
      expect(chatDndTime(DateTime(2026, 12, 16, 11, 15), now), '11:15');
    });

    test('expired status and old DND are ignored', () {
      final past = DateTime.now().toUtc().subtract(const Duration(minutes: 1)).toIso8601String();
      final later = DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String();
      ChatPresence.instance.debugSet({
        '1': {'status': 'online', 'status_emoji': '📅', 'status_message': 'ประชุม', 'status_expires_at': past, 'dnd_until': past},
        '2': {'status': 'online', 'status_emoji': '🌴', 'status_message': 'ลาพักร้อน', 'dnd_until': later},
      });
      expect(ChatPresence.instance.label('1'), isNull);
      expect(ChatPresence.instance.dndUntil('1'), isNull);
      expect(ChatPresence.instance.label('2'), '🌴 ลาพักร้อน');
      expect(ChatPresence.instance.dndUntil('2'), isNotNull);
    });

    testWidgets('preset → emoji, text and expiry; keeps away state', (tester) async {
      final a = FakeNextxAdapter({'PUT /api/presence': {'ok': true}});
      ChatPresence.instance.debugSet({'3': {'status': 'away'}});
      await _pump(tester, _opener(showCampStatusSheet), a);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('camp-status-preset-📅')));
      await tester.pump();
      expect(find.byKey(const ValueKey('camp-status-clear-1h')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-status-save')));
      await tester.pumpAndSettle();
      final body = _json(a, 'PUT', '/api/presence');
      expect(body['status'], 'away');
      expect(body['status_emoji'], '📅');
      expect(body['status_message'], 'ประชุม');
      final exp = DateTime.parse(body['status_expires_at'] as String);
      expect(exp.difference(DateTime.now()).inMinutes, inInclusiveRange(58, 60));
      expect(ChatPresence.instance.label('3'), '📅 ประชุม');
    });

    testWidgets('pause notifications for 1 hour, then resume', (tester) async {
      final a = FakeNextxAdapter({'PUT /api/presence': {'ok': true}});
      ChatPresence.instance.debugSet({'3': {'status': 'online', 'status_message': 'งาน'}});
      await _pump(tester, _opener(showCampStatusSheet), a);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('camp-dnd-60')));
      await tester.tap(find.byKey(const ValueKey('camp-dnd-60')));
      await tester.pumpAndSettle();
      var body = _json(a, 'PUT', '/api/presence');
      expect(body['status_message'], 'งาน', reason: 'other fields kept');
      expect(DateTime.parse(body['dnd_until'] as String).difference(DateTime.now()).inMinutes, inInclusiveRange(58, 60));
      expect(body.containsKey('status_emoji'), isFalse);
      expect(find.byKey(const ValueKey('camp-dnd-resume')), findsOneWidget);
      expect(find.textContaining('หยุดการแจ้งเตือนถึง'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-dnd-resume')));
      await tester.pumpAndSettle();
      body = _json(a, 'PUT', '/api/presence');
      expect(body.containsKey('dnd_until'), isTrue);
      expect(body['dnd_until'], isNull);
      expect(find.byKey(const ValueKey('camp-dnd-30')), findsOneWidget);
    });

    testWidgets('typing own status → clear after chips; clear status', (tester) async {
      final a = FakeNextxAdapter({'PUT /api/presence': {'ok': true}});
      ChatPresence.instance.debugSet({'3': {'status': 'online', 'status_emoji': '🏡', 'status_message': 'ทำงานจากที่บ้าน'}});
      await _pump(tester, _opener(showCampStatusSheet), a);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('camp-status-clear-never')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-status-clear')));
      await tester.pumpAndSettle();
      final body = _json(a, 'PUT', '/api/presence');
      expect(body['status_emoji'], isNull);
      expect(body['status_message'], isNull);
      expect(ChatPresence.instance.label('3'), isNull);
    });
  });

  test('mrkdwn plain text for lists', () {
    expect(chatMrkdwnPlain('*ประชุม* บ่ายนี้ _ด่วน_ ~ยกเลิก~ `x=1`'), 'ประชุม บ่ายนี้ ด่วน ยกเลิก x=1');
    expect(chatMrkdwnPlain('<!channel> ดู <https://a.com/x|แดชบอร์ด> :tada:'), '@channel ดู แดชบอร์ด 🎉');
    expect(chatMrkdwnPlain('@[21:Alice] snake_case_name 2*3*4'), '@Alice snake_case_name 2*3*4');
  });

  group('later + sent', () {
    testWidgets('later: in progress → mark done; completed tab reads state=completed', (tester) async {
      final a = FakeNextxAdapter({
        'GET /api/chat/saved': {
          'list': [
            {'message_id': 41, 'saved_at': _ago(const Duration(hours: 1)), 'message': {'id': 41, 'room_id': 2, 'body': '[QA] ส่งใบเสนอราคา', 'created_at': _ago(const Duration(hours: 2))}},
          ],
          'state': 'open',
        },
        'PATCH /api/chat/saved/41': {'message_id': 41, 'completed_at': _ago(Duration.zero)},
      });
      await _pump(tester, ChatSavedScreen(rooms: _rooms), a);
      await tester.pumpAndSettle();
      expect(find.text('[QA] ส่งใบเสนอราคา'), findsOneWidget);
      expect(a.calls.last.queryParameters['state'], 'open');
      await tester.tap(find.byKey(const ValueKey('chat-saved-done-41')));
      await tester.pumpAndSettle();
      expect(_json(a, 'PATCH', '/api/chat/saved/41')['completed'], true);
      expect(find.text('[QA] ส่งใบเสนอราคา'), findsNothing);
      expect(find.text('ย้ายไป “เสร็จแล้ว”'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-saved-tab-done')));
      await tester.pumpAndSettle();
      expect(a.calls.lastWhere((c) => c.path == '/api/chat/saved').queryParameters['state'], 'completed');
    });

    testWidgets('drafts & sent: sent tab lists my messages with room names', (tester) async {
      final a = FakeNextxAdapter({
        'GET /api/chat/sent': {
          'list': [
            {'id': 91, 'room_id': 4, 'thread_root_id': null, 'body': '*ประชุม* บ่ายนี้', 'created_at': _ago(const Duration(minutes: 3)), 'attachments': []},
            {'id': 92, 'room_id': 2, 'thread_root_id': 7, 'body': '', 'created_at': _ago(const Duration(hours: 3)), 'attachments': [{'file_name': 'a.pdf'}]},
          ],
        },
      });
      await _pump(tester, CampDraftsScreen(rooms: _rooms), a);
      await tester.pumpAndSettle();
      expect(find.text('ฉบับร่างและที่ส่งแล้ว'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-sent-tab')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('camp-sent-91')), findsOneWidget);
      expect(find.text('ประชุม บ่ายนี้'), findsOneWidget);
      expect(find.text('ไฟล์แนบ 1 ไฟล์'), findsOneWidget);
      expect(find.textContaining('ในเธรด'), findsOneWidget);
    });
  });

  group('room', () {
    final room = <String, dynamic>{'id': 2, 'name': 'ทีมขาย', 'room_type': 'channel', 'member_count': 3, 'unread_count': 0};
    Map<String, Object?> replies() => {
          'GET /api/chat/rooms/2/messages': {
            'list': [
              {'id': 10, 'room_id': 2, 'user_id': 3, 'first_name': 'ฉัน', 'body': 'ดูนี่ https://example.com/a', 'created_at': _ago(const Duration(minutes: 9))},
              {'id': 11, 'room_id': 2, 'user_id': 21, 'first_name': 'Alice', 'body': 'โอเค', 'created_at': _ago(const Duration(minutes: 8))},
              {'id': 12, 'room_id': 2, 'user_id': 3, 'first_name': 'ฉัน', 'body': 'ล่าสุด', 'created_at': _ago(const Duration(minutes: 2))},
            ],
            'read_receipts': {
              '10': [{'user_id': 21}],
            },
          },
          'GET /api/chat/rooms/2/pins': {'list': []},
          'GET /api/chat/rooms/2/members': {
            'list': [
              {'user_id': 3, 'first_name': 'ฉัน'},
              {'user_id': 21, 'first_name': 'Alice'},
              {'user_id': 22, 'first_name': 'Bob'},
            ],
          },
          'POST /api/chat/rooms/2/read': {'ok': true},
          'GET /api/chat/unfurl': {'title': 'Example', 'siteName': 'Example'},
          'POST /api/chat/rooms/2/messages/10/unfurl-hide': {'id': 10, 'unfurl_hidden': true},
        };

    testWidgets('my link preview has ✕ → hidden and saved', (tester) async {
      final a = FakeNextxAdapter(replies());
      await _pump(tester, ChatRoomScreen(room: room, sourceUi: 'camp'), a);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ChatLinkCard), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-unfurl-hide-10')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ChatLinkCard), findsNothing);
      expect(a.callKeys, contains('POST /api/chat/rooms/2/messages/10/unfurl-hide'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('long-press my message → who read it (readers of later messages count)', (tester) async {
      final a = FakeNextxAdapter(replies());
      await _pump(tester, ChatRoomScreen(room: room, sourceUi: 'camp'), a);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.longPress(find.text('ล่าสุด'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-act-hideUnfurl')), findsNothing, reason: 'no link');
      await tester.tap(find.byKey(const ValueKey('chat-act-readers')));
      await tester.pumpAndSettle();
      expect(find.text('อ่านแล้ว 0 คน'), findsOneWidget);
      expect(find.text('ยังไม่อ่าน 2 คน'), findsOneWidget);
      await tester.tapAt(const Offset(200, 40));
      await tester.pumpAndSettle();
      // Press the words, not the link (a long press on a link opens the link menu).
      await tester.longPressAt(tester.getTopLeft(find.textContaining('ดูนี่').first) + const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-act-hideUnfurl')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-act-readers')));
      await tester.pumpAndSettle();
      expect(find.text('อ่านแล้ว 1 คน'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-reader-21')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
