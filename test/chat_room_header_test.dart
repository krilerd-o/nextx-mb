import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/camp/camp_customer.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_call_hooks.dart';
import 'package:nextx_mobile/screens/chat/room/chat_room_info_screen.dart';

import 'support/fake_api.dart';

/// Camp room header: only search + ⋮ so the channel name shows; the rest is in the "more" sheet.
const _name = 'SQLMonitor';
final _room = <String, dynamic>{'id': 2, 'name': _name, 'room_type': 'channel', 'member_count': 2, 'unread_count': 0, 'crm_related_module': 'account', 'crm_related_id': 70, 'crm_related_label': 'บริษัท สมชาย จำกัด'};

Map<String, dynamic> _msg(int id, String body, {int user = 21, String name = 'Alice', List? atts}) => {
      'id': id,
      'room_id': 2,
      'user_id': user,
      'first_name': name,
      'body': body,
      'created_at': '2026-12-10T02:0$id:00Z',
      'attachments': ?atts,
    };

Map<String, Object?> _replies({Map<String, dynamic> room = const {}, List<Object?> pins = const []}) => {
      'GET /api/chat/rooms/2': {..._room, 'can_manage': true, ...room},
      'GET /api/chat/rooms/2/messages': {
        'list': [
          _msg(1, 'ลูกค้าแจ้ง *เครื่องเสีย* ที่สาขา 2'),
          _msg(2, 'ส่งรูปให้แล้ว', atts: [
            {'id': 31, 'file_name': 'ใบเสนอราคา.pdf', 'file_path': 'chat/q.pdf', 'mime_type': 'application/pdf', 'file_size': 2048},
          ]),
          _msg(3, 'รับทราบครับ', user: 3, name: 'Me'),
        ],
        'read_receipts': {},
      },
      'GET /api/chat/rooms/2/pins': {'list': pins},
      'PATCH /api/chat/rooms/2/me': {'ok': true},
      'GET /api/chat/rooms/2/files': {'list': []},
      'GET /api/chat/rooms/2/links': {'list': []},
      'GET /api/chat/rooms/2/saved': {'list': []},
      'GET /api/chat/rooms/2/members': {
        'list': [
          {'user_id': 3, 'first_name': 'Me', 'role': 'admin'},
          {'user_id': 21, 'first_name': 'Alice', 'role': 'member'},
        ],
      },
      'POST /api/chat/rooms/2/read': {'ok': true},
      'GET /api/chat/drafts': {'list': []},
      'GET /api/chat/unfurl': {},
      'GET /api/chat/rooms/2/cases': {
        'list': [
          {'id': 70, 'case_no': 'CS-0070', 'case_name': 'เครื่องเสีย', 'case_status': 'เปิดเคส', 'case_priority': 'สูง', 'message_ids': ['1'], 'created_by_name': 'Me'},
          {'id': 71, 'case_no': 'CS-0071', 'case_name': 'ติดตั้งเสร็จ', 'case_status': 'ปิดเคส', 'message_ids': []},
        ],
        'hidden_count': 1,
        'related': [
          {'id': 80, 'case_no': 'CS-0080', 'case_name': 'เคสเก่าของลูกค้า', 'case_status': 'เปิด'},
        ],
      },
      'PUT /api/chat/rooms/2/crm-link': {'crm_related_module': 'account', 'crm_related_id': 70, 'crm_related_label': 'บริษัท สมชาย จำกัด'},
      'GET /api/entity/account': {
        'list': [
          {'id': 70, 'account_name': 'บริษัท สมชาย จำกัด', 'account_no': 'AC-0070'},
        ],
        'meta': {'total': 1},
      },
      'GET /api/fields/case': {
        'list': [
          {'name': 'case_name', 'label_th': 'ชื่อเคส', 'uitype': 'Text', 'required': true, 'sequence': 1},
          {'name': 'case_description_open', 'label_th': 'รายละเอียดเปิดเคส', 'uitype': 'TextArea', 'sequence': 2},
        ],
        'picklists': {},
      },
      'POST /api/entity/case': {'id': 90},
      'GET /api/entity/case/90': {'id': 90, 'case_no': 'CS-0090'},
      'POST /api/chat/rooms/2/cases': {
        'ok': true,
        'media': {
          'attached': [
            {'key': 'c31'},
          ],
          'failed': [],
        },
      },
    };

Future<void> _pump(WidgetTester tester, Widget home, FakeNextxAdapter adapter, {Size size = const Size(360, 780)}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', isSuperadmin: true, menusLoaded: true));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: home)));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _openMore(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('chat-room-more')));
  await _settle(tester);
}

List<String> _actionKeys(WidgetTester tester) {
  final bar = tester.widget<AppBar>(find.byType(AppBar).first);
  return [for (final w in bar.actions ?? const <Widget>[]) (w.key as ValueKey).value.toString()];
}

void main() {
  setUp(() => ChatCallHooks.start = (ctx, room, {required video, userIds}) async {});
  tearDown(() => ChatCallHooks.start = null);

  testWidgets('header: only search + more, channel name shown in full on a 360px phone', (tester) async {
    await _pump(tester, ChatRoomScreen(room: _room, sourceUi: 'camp'), FakeNextxAdapter(_replies()));
    expect(_actionKeys(tester), ['chat-room-search', 'chat-room-more']);
    for (final k in ['chat-customer', 'chat-ai-summary', 'chat-call-voice', 'chat-call-video']) {
      expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
    }
    final title = tester.renderObject<RenderParagraph>(find.descendant(of: find.byKey(const ValueKey('chat-room-title')), matching: find.text(_name)));
    expect(title.didExceedMaxLines, isFalse, reason: 'channel name is not cut to "S…"');
    final more = tester.widget<IconButton>(find.byKey(const ValueKey('chat-room-more')));
    expect(more.tooltip, 'เพิ่มเติม');
  });

  testWidgets('more sheet lists calls, ISAAC, customer, pins, mute and info', (tester) async {
    final pins = [
      {'message_id': 1, 'message': {'id': 1, 'body': 'ลูกค้าแจ้ง', 'user_id': 21, 'first_name': 'Alice'}},
    ];
    await _pump(tester, ChatRoomScreen(room: _room, sourceUi: 'camp'), FakeNextxAdapter(_replies(pins: pins)));
    await _openMore(tester);
    for (final k in ['voiceCall', 'videoCall', 'aiSummary', 'customer', 'pins', 'mute', 'info']) {
      expect(find.byKey(ValueKey('chat-more-$k')), findsOneWidget, reason: k);
    }
    expect(find.text('ข้อมูลช่องและสมาชิก'), findsOneWidget);
    expect(find.text('1 ข้อความ'), findsOneWidget);
  });

  testWidgets('more → voice call starts a voice call for this room', (tester) async {
    var called = '';
    ChatCallHooks.start = (ctx, room, {required video, userIds}) async => called = 'video=$video room=${room['id']}';
    await _pump(tester, ChatRoomScreen(room: _room, sourceUi: 'camp'), FakeNextxAdapter(_replies()));
    await _openMore(tester);
    await tester.tap(find.byKey(const ValueKey('chat-more-voiceCall')));
    await _settle(tester);
    expect(called, 'video=false room=2');
  });

  testWidgets('more → mute calls the API and shows the muted bell in the title', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomScreen(room: _room, sourceUi: 'camp'), a);
    await _openMore(tester);
    expect(find.text('ปิดเสียงแจ้งเตือน'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-more-mute')));
    await _settle(tester);
    final patch = a.calls.lastWhere((c) => c.method == 'PATCH');
    expect(patch.path, '/api/chat/rooms/2/me');
    expect(patch.data, {'muted': true});
    expect(find.descendant(of: find.byKey(const ValueKey('chat-room-title')), matching: find.byType(Icon)), findsWidgets);
    await _openMore(tester);
    expect(find.text('เปิดเสียงแจ้งเตือน'), findsOneWidget, reason: 'sheet reflects the new state');
    await _settle(tester, 40);
  });

  testWidgets('more → customer opens customer & cases; more → info opens room info', (tester) async {
    await _pump(tester, ChatRoomScreen(room: _room, sourceUi: 'camp'), FakeNextxAdapter(_replies()));
    await _openMore(tester);
    await tester.tap(find.byKey(const ValueKey('chat-more-customer')));
    await _settle(tester, 20);
    expect(find.byType(CampCustomerScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(CampCustomerScreen))).pop();
    await _settle(tester, 20);
    await _openMore(tester);
    await tester.tap(find.byKey(const ValueKey('chat-more-info')));
    await _settle(tester, 20);
    expect(find.byType(ChatRoomInfoScreen), findsOneWidget);
  });

  testWidgets('community chat (no case access): sheet has no customer row', (tester) async {
    final room = {'id': 2, 'name': _name, 'room_type': 'channel', 'member_count': 2};
    await _pump(tester, ChatRoomScreen(room: room, sourceUi: 'community-chat'), FakeNextxAdapter(_replies()));
    await _openMore(tester);
    expect(find.byKey(const ValueKey('chat-more-customer')), findsNothing);
    expect(find.byKey(const ValueKey('chat-more-info')), findsOneWidget);
  });
}
