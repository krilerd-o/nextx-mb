import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';

final _room = <String, dynamic>{'id': 2, 'name': 'ทีมขาย', 'room_type': 'channel', 'member_count': 2, 'unread_count': 0};

Map<String, dynamic> _msg(int id, String body, {int user = 21, String name = 'Alice', List? atts}) => {
      'id': id,
      'room_id': 2,
      'user_id': user,
      'first_name': name,
      'body': body,
      'created_at': '2026-12-10T02:0$id:00Z',
      if (atts != null) 'attachments': atts,
    };

Map<String, Object?> _replies({Map<String, dynamic> room = const {}}) => {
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
      'GET /api/chat/rooms/2/pins': {'list': []},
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

Future<void> _pump(WidgetTester tester, Widget home, FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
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

Future<void> _openMore(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('chat-room-more')));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _closeMore(WidgetTester tester) async {
  Navigator.of(tester.element(find.text('เพิ่มเติม').last)).pop();
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _settle(WidgetTester tester, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Map _json(FakeNextxAdapter a, String method, String path) {
  final c = a.calls.lastWhere((c) => c.method == method && c.path == path);
  return (c.data is String ? jsonDecode(c.data as String) : c.data) as Map;
}

void main() {
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  group('case from messages (same as the web)', () {
    final list = [_msg(1, 'ลูกค้าแจ้ง *เครื่องเสีย* ที่ <https://x.co|ร้าน> @[21:Alice]'), _msg(2, '', atts: [{'id': 31, 'file_name': 'pic.jpg'}, {'id': 32, 'file_name': 'b.pdf'}])];

    test('plain text, title, media keys', () {
      expect(campCasePlain(list.first), 'ลูกค้าแจ้ง เครื่องเสีย ที่ ร้าน (https://x.co) @Alice');
      expect(campCaseTitle(list), 'ลูกค้าแจ้ง เครื่องเสีย ที่ ร้าน (https://x.co) @Alice');
      expect(campCaseTitle([list.last]), 'เคสจากแชท');
      expect(campCaseMediaKeys(list), ['c31', 'c32']);
      expect(campCaseTime(list.first), '10 ธ.ค. 2569 09:01');
    });

    test('only saved messages can be chosen', () {
      expect(campSelectableMessage({'id': 5}), isTrue);
      expect(campSelectableMessage({'id': 'tmp-1', 'pending': true}), isFalse);
      expect(campSelectableMessage({'id': 5, 'deleted_at': 'x'}), isFalse);
      expect(campSelectableMessage({'id': 5, 'kind': 'system'}), isFalse);
    });

    test('transcript html: header, who/when, files, link back', () {
      final html = campCaseTranscriptHtml(list, roomName: 'ทีมขาย', customer: 'บริษัท ก', nameOf: (m) => '${m['first_name']}', fileUrl: (p) => 'https://f/$p', chatLink: 'https://app/camp?room=2&mid=1');
      expect(html, startsWith('<p><strong>ข้อความจากแชท Camp #ทีมขาย</strong> · บริษัท ก · 2 ข้อความ · 10 ธ.ค. 2569 09:01 – 10 ธ.ค. 2569 09:02</p>'));
      expect(html, contains('<strong>Alice</strong> <em>(สมาชิก)</em> · 10 ธ.ค. 2569 09:01'));
      expect(html, contains('📎 pic.jpg'));
      expect(html, contains('เปิดแชทต้นทาง'));
      expect(html, isNot(contains('*')));
    });
  });

  testWidgets('room: long-press → choose messages → case form → linked with files', (tester) async {
    final a = FakeNextxAdapter(_replies(room: {'crm_related_module': 'account', 'crm_related_id': 70, 'crm_related_label': 'บริษัท สมชาย จำกัด'}));
    await _pump(tester, ChatRoomScreen(room: {..._room, 'crm_related_module': 'account', 'crm_related_id': 70, 'crm_related_label': 'บริษัท สมชาย จำกัด'}, sourceUi: 'camp'), a);
    await _openMore(tester);
    expect(find.byKey(const ValueKey('chat-more-customer')), findsOneWidget);
    await _closeMore(tester);
    await tester.longPress(find.textContaining('ส่งรูปให้แล้ว'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-act-createCase')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('camp-select-bar')), findsOneWidget);
    expect(find.text('เลือก 1 ข้อความ'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('camp-sel-1')));
    await tester.pump();
    expect(find.text('เลือก 2 ข้อความ'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('camp-sel-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('camp-sel-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('camp-select-case')));
    await _settle(tester, 15);
    expect(find.text('สร้างเคสจาก 2 ข้อความ'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('entity-save')));
    await tester.tap(find.byKey(const ValueKey('entity-save')));
    await _settle(tester, 20);
    final c = _json(a, 'POST', '/api/entity/case');
    expect(c['source_system'], 'camp');
    expect(c['case_name'], 'ลูกค้าแจ้ง เครื่องเสีย ที่สาขา 2');
    expect('${c['case_description_open']}', contains('ข้อความจากแชท Camp #ทีมขาย'));
    final link = _json(a, 'POST', '/api/chat/rooms/2/cases');
    expect(link['case_id'], 90);
    expect(link['message_ids'], [1, 2]);
    expect(link['media_keys'], ['c31']);
    expect(find.text('สร้างเคส CS-0090 แล้ว · แนบไฟล์ 1 ไฟล์'), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-select-bar')), findsNothing);
    await _settle(tester, 60);
  });

  testWidgets('close the selection without a case', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomScreen(room: _room, sourceUi: 'camp'), a);
    await tester.longPress(find.textContaining('รับทราบครับ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-act-createCase')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('camp-select-close')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('camp-select-bar')), findsNothing);
    expect(a.calls.where((c) => c.path == '/api/chat/rooms/2/cases' && c.method == 'POST'), isEmpty);
  });

  testWidgets('copy the chosen messages as "name: text"', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomScreen(room: _room, sourceUi: 'camp'), a);
    await tester.longPress(find.textContaining('รับทราบครับ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-act-createCase')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('camp-sel-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('camp-select-copy')));
    await _settle(tester);
    expect(copied, 'Alice: ลูกค้าแจ้ง เครื่องเสีย ที่สาขา 2\nMe: รับทราบครับ');
    expect(find.text('คัดลอก 2 ข้อความแล้ว'), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-select-bar')), findsNothing);
    await _settle(tester, 60);
  });

  testWidgets('community chat (not Camp) has no case tools', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomScreen(room: _room, sourceUi: 'community-chat'), a);
    await _openMore(tester);
    expect(find.byKey(const ValueKey('chat-more-customer')), findsNothing);
    await _closeMore(tester);
    await tester.longPress(find.textContaining('รับทราบครับ'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-act-createCase')), findsNothing);
  });

  testWidgets('customer: bind an account, then unbind', (tester) async {
    final a = FakeNextxAdapter(_replies());
    Map<String, dynamic>? changed;
    await _pump(tester, CampCustomerScreen(room: _room, onChanged: (r) => changed = r), a);
    expect(find.byKey(const ValueKey('camp-customer-card')), findsNothing);
    expect(find.text('ห้องนี้ยังไม่ได้ผูกกับลูกค้า'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('camp-customer-bind')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('camp-bind-account')));
    await _settle(tester, 15);
    await tester.tap(find.text('บริษัท สมชาย จำกัด').last);
    await _settle(tester, 15);
    final put = _json(a, 'PUT', '/api/chat/rooms/2/crm-link');
    expect(put['module'], 'account');
    expect('${put['id']}', '70');
    expect(changed?['crm_related_label'], 'บริษัท สมชาย จำกัด');
    expect(find.byKey(const ValueKey('camp-customer-card')), findsOneWidget);
    a.replies['PUT /api/chat/rooms/2/crm-link'] = {'crm_related_module': null, 'crm_related_id': null, 'crm_related_label': null};
    await tester.tap(find.byKey(const ValueKey('camp-customer-unbind')));
    await _settle(tester, 15);
    expect(_json(a, 'PUT', '/api/chat/rooms/2/crm-link')['module'], isNull);
    expect(find.byKey(const ValueKey('camp-customer-card')), findsNothing);
  });

  testWidgets('cases tab: open, closed, hidden, related', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, CampCustomerScreen(room: _room, initialTab: 1), a);
    await _settle(tester, 10);
    expect(find.byKey(const ValueKey('camp-room-cases')), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-case-70')), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-case-71')), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-case-r80')), findsOneWidget);
    expect(find.textContaining('CS-0070'), findsWidgets);
    expect(find.textContaining('1'), findsWidgets);
  });
}
