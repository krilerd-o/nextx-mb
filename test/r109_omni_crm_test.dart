// Omni Chat ↔ CRM (NEXTX #108 on mobile): AI case suggestions, customer & cases (Account link),
// assignee picker, member sheet (profile / tags / CRM / found in chat / only their messages),
// LINE @mentions, via-member chats, the header ⋯ menu.
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/core/omni/omni.dart';
import 'package:nextx_mobile/core/omni/omni_case.dart';
import 'package:nextx_mobile/core/omni/omni_case_from_messages.dart';
import 'package:nextx_mobile/screens/crm/entity_create_screen.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/services/api_client.dart' show extractMapList;
import 'package:nextx_mobile/services/device_push_service.dart' show foregroundNotificationSlot, isPushForOpenChat;
import 'package:nextx_mobile/screens/omni/omni_conversation_screen.dart';
import 'package:nextx_mobile/screens/omni/omni_record_chats_section.dart';

import 'support/fake_api.dart';

const _agent = SessionState(accessToken: 't', userId: '2', businessId: '1', displayName: 'คุณบี', menusLoaded: true, menuKeys: ['social-platform', 'lead', 'contact', 'account', 'case']);

const _u1 = 'U0123456789abcdef0123456789abcdef';
const _u2 = 'Uffffffffffffffffffffffffffffffff';

Map<String, dynamic> _json(RequestOptions o) => o.data is Map ? Map<String, dynamic>.from(o.data as Map) : (o.data is String ? jsonDecode(o.data as String) as Map<String, dynamic> : <String, dynamic>{});

String _iso(Duration ago) => DateTime.now().toUtc().subtract(ago).toIso8601String();

final _group = {
  'id': 14,
  'channel_id': 5,
  'platform': 'line',
  'channel_name': 'ร้าน OA',
  'customer_name': 'กลุ่มลูกค้า VIP',
  'customer_external_id': 'C9',
  'thread_type': 'group',
  'last_message_at': _iso(const Duration(minutes: 1)),
  'assigned_user_id': null,
};

final _single = {
  'id': 11,
  'channel_id': 5,
  'platform': 'line',
  'customer_name': 'สมชาย',
  'customer_external_id': _u1,
  'thread_type': 'user',
  'crm_related_module': 'account',
  'crm_related_id': 70,
  'crm_related_label': 'บริษัท สมชาย จำกัด',
  'assigned_user_id': 3,
  'assigned_user_name': 'คุณซี',
  'last_message_at': _iso(const Duration(minutes: 1)),
};

final _groupMessages = {
  'list': [
    {'id': 200, 'direction': 'in', 'content': 'สั่งของ 10 ชิ้นค่ะ', 'message_type': 'text', 'sender_external_id': _u1, 'sender_display_name': 'คุณแพร', 'sender_crm_links': [{'module': 'lead', 'id': 9, 'label': 'แพร ใจดี'}], 'sender_tags': ['ผู้ตัดสินใจ', 'VIP'], 'sent_at': _iso(const Duration(minutes: 5))},
    {'id': 201, 'direction': 'in', 'content': 'ผมฝ่ายบัญชีครับ', 'message_type': 'text', 'sender_external_id': _u2, 'sender_display_name': 'ต้น', 'sent_at': _iso(const Duration(minutes: 4))},
    {'id': 202, 'direction': 'in', 'content': 'เบอร์ 081-234-5678 นะคะ', 'message_type': 'text', 'sender_external_id': _u1, 'sender_display_name': 'คุณแพร', 'sent_at': _iso(const Duration(minutes: 3))},
    {'id': 203, 'direction': 'out', 'content': '@คุณแพร รับทราบค่ะ', 'message_type': 'text', 'metadata': {'mentions': [{'user_id': _u1, 'name': 'คุณแพร'}]}, 'sent_at': _iso(const Duration(minutes: 2))},
  ],
  'has_more': false,
};

Map<String, Object?> _base() => {
      'GET /api/social/conversations/14': _group,
      'GET /api/social/conversations/14/messages': _groupMessages,
      'GET /api/social/conversations/14/members': {
        'list': [
          {'line_user_id': _u1, 'line_display_name': 'คุณแพร', 'display_name_resolved': 'คุณแพร', 'tags': ['ผู้ตัดสินใจ'], 'crm_links': [{'module': 'lead', 'id': 9, 'label': 'แพร ใจดี'}]},
          {'line_user_id': _u2, 'line_display_name': 'ต้น', 'display_name_resolved': 'ต้น', 'tags': ['ฝ่ายบัญชี']},
          {'line_user_id': 'Ubad', 'line_display_name': 'ไม่ใช่ id จริง'},
          {'line_user_id': 'U11111111111111111111111111111111', 'line_display_name': 'ออกแล้ว', 'left_at': _iso(const Duration(days: 1))},
        ],
      },
      'GET /api/social/conversations/14/members/$_u1/profile': {
        'line_user_id': _u1,
        'line_display_name': 'แพร',
        'nickname': 'คุณแพร (จัดซื้อ)',
        'display_name_resolved': 'คุณแพร (จัดซื้อ)',
        'tags': ['ผู้ตัดสินใจ'],
        'crm_links': [{'module': 'lead', 'id': 9, 'label': 'แพร ใจดี'}],
        'note': 'ดูแลการสั่งซื้อ',
      },
      'PATCH /api/social/conversations/14/members/$_u1/profile': {
        'line_user_id': _u1,
        'line_display_name': 'แพร',
        'nickname': 'แพร',
        'display_name_resolved': 'แพร',
        'tags': ['ผู้ตัดสินใจ'],
        'crm_links': [{'module': 'lead', 'id': 9, 'label': 'แพร ใจดี'}],
      },
      'POST /api/ai/social-member-contact': {'phone': '0812345678', 'phone_display': '081-234-5678', 'email': 'prae@shop.co', 'company': 'ร้านแพร', 'source': 'pattern'},
      'POST /api/social/conversations/14/messages': {
        'message': {'id': 300, 'direction': 'out', 'content': '@ต้น ส่งใบกำกับให้แล้วค่ะ', 'message_type': 'text', 'sent_at': _iso(Duration.zero)},
        'delivered': true,
      },
      'PATCH /api/social/conversations/14': {},
      'PATCH /api/social/conversations/11': {},
      'GET /api/users': {
        'list': [
          {'id': 2, 'first_name': 'คุณบี'},
          {'id': 3, 'first_name': 'คุณซี'},
          {'id': 4, 'first_name': 'กานต์'},
        ],
      },
      'POST /api/ai/social-case-suggestions': {
        'suggestions': [
          {
            'key': 'a1b2c3',
            'title': 'สั่งสินค้า 10 ชิ้น',
            'reason': 'ลูกค้าแจ้งจำนวนและขอใบเสนอราคา',
            'urgency': 'high',
            'evidence': [200],
            'fields': {
              'case_name': {'value': 'สั่งสินค้า 10 ชิ้น', 'confidence': 'high', 'source': 'ai'},
              'case_type': {'value': 'สั่งซื้อ', 'label': 'สั่งซื้อ', 'confidence': 'high', 'source': 'ai'},
              'customer_phone': {'value': '0812345678', 'confidence': 'medium', 'source': 'ai'},
            },
            'missing_required': [],
          },
          {'key': 'd4e5f6', 'title': 'ขอเอกสารบัญชี', 'urgency': 'low', 'fields': {}},
        ],
        'analyzed_messages': 4,
        'source': 'llm',
        'window': {'range': '3d', 'first_at': _iso(const Duration(minutes: 5)), 'last_at': _iso(const Duration(minutes: 2)), 'truncated': false, 'excluded': 0},
      },
      'GET /api/social/conversations/11': _single,
      'GET /api/social/conversations/11/messages': {'list': [], 'has_more': false},
      'GET /api/entity/account/70': {'id': 70, 'account_name': 'บริษัท สมชาย จำกัด', 'account_no': 'AC-0070'},
      'GET /api/entity/case': {
        'list': [
          {'id': 501, 'case_no': 'CS-001', 'case_name': 'เครื่องเสีย', 'case_status': 'เปิดเคส', 'case_priority': 'สูง'},
          {'id': 502, 'case_no': 'CS-002', 'case_name': 'ขอคืนเงิน', 'case_status': 'กำลังดำเนินการ'},
          {'id': 503, 'case_no': 'CS-003', 'case_name': 'ติดตั้ง', 'case_status': 'ปิดเคส'},
        ],
        'meta': {'total': 3},
      },
    };

Future<(FakeNextxAdapter, AppConfig)> _pump(WidgetTester tester, Widget screen, {Map<String, Object?> extra = const {}, Map<String, int> status = const {}, Map<String, Map<String, Object?>>? errors, SessionState session = _agent}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig()..debugOverrideSession(session);
  final adapter = FakeNextxAdapter({..._base(), ...extra}, statusFor: status, errorsFor: errors);
  config.apiClient.debugSetHttpAdapter(adapter);
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(home: screen)));
  await _settle(tester);
  return (adapter, config);
}

Future<void> _settle(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _tapIn(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.scrollUntilVisible(f, 150, scrollable: find.byType(Scrollable).last);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(f);
}

void main() {
  tearDown(() => OmniOpenConversation.id = null);

  group('rules', () {
    test('case status: "เปิดเคส" is open (not closed), tabs', () {
      expect(omniCaseStatusClass('เปิดเคส'), 'open');
      expect(omniCaseStatusClass('ปิดเคส'), 'closed');
      expect(omniCaseStatusClass('ยกเลิกแล้ว'), 'cancelled');
      expect(omniCaseStatusClass(''), 'open');
      expect(omniCaseTab('กำลังดำเนินการ'), 'active');
      expect(omniCaseTab('รอการตอบรับ'), 'active');
      expect(omniCaseTab('ปิดเคส'), 'done');
    });

    test('suggest scope: request body, custom dates, skip opened', () {
      const s = OmniSuggestScope(range: '7d', includeNotes: false, extra: '  ลูกค้า\nองค์กร  ');
      expect(s.body('14', excludeTitles: ['เรื่องเดิม']), {
        'conversation_id': 14,
        'range': '7d',
        'include_notes': false,
        'extra_context': 'ลูกค้า องค์กร',
        'exclude_titles': ['เรื่องเดิม'],
      });
      final c = OmniSuggestScope(range: 'custom', since: DateTime(2026, 11, 2)).body('14');
      expect(c['range'], 'custom');
      expect(c['since'], '2026-11-02');
      expect(c['until'], '2026-11-02');
      expect(const OmniSuggestScope(skipOpened: false).body('14', excludeTitles: ['x']).containsKey('exclude_titles'), isFalse);
      expect(OmniSuggestScope.fromJson({'range': 'custom', 'includeNotes': false}).range, '3d');
    });

    test('case prefill: AI fields, owner, received-on, linked Account', () {
      final s = OmniCaseSuggestion({
        'title': 'เครื่องเสีย',
        'fields': {
          'case_type': {'value': 'ซ่อม', 'source': 'ai'},
          'customer_name': {'value': 'สมชาย', 'source': 'context'},
        },
      });
      final r = omniCasePrefill(OmniConversation(_single), suggestion: s, receivedOnOptions: const [
        {'value': 'โทรศัพท์'},
        {'value': 'LINE OA', 'label': 'LINE OA'},
      ]);
      expect(r.values['case_name'], 'เครื่องเสีย');
      expect(r.values['case_type'], 'ซ่อม');
      // owner is not the chat's assignee: the form defaults it to whoever creates the case
      expect(r.values.containsKey('smownerid'), isFalse);
      expect(r.values['case_received_on'], 'LINE OA');
      expect(r.values['related_account_id'], {'id': '70', 'label': 'บริษัท สมชาย จำกัด'});
      expect(r.values['account_name'], 'บริษัท สมชาย จำกัด');
      expect(r.aiFilled, ['case_type']);
      expect(OmniCaseSuggestion({'fields': {'case_description_open': {'value': '<p>บรรทัด 1</p><p>บรรทัด 2</p>'}}}).description, 'บรรทัด 1\nบรรทัด 2');
    });

    test('CRM preset from a chat name and what the chat says', () {
      final contact = OmniMemberContact({'phone': '0812345678', 'email': 'a@b.co', 'company': 'ร้านแพร', 'position': 'จัดซื้อ'});
      expect(omniMemberCrmPreset('lead', 'คุณแพร (ผู้ประสานงาน) ใจดี', contact), {
        'lead_firstname': 'แพร',
        'lead_lastname': 'ใจดี',
        'mobile_1st': '0812345678',
        'email_1st': 'a@b.co',
        'company_name': 'ร้านแพร',
        'position': 'จัดซื้อ',
      });
      expect(omniMemberCrmPreset('account', 'คุณแพร', contact)['account_name'], 'ร้านแพร');
      expect(omniMemberCrmPreset('contact', 'Khun Tom')['contact_firstname'], 'Tom');
    });

    test('mentions: real LINE members only, names still in the text', () {
      final cands = omniMentionCandidates(extractMapList((_base()['GET /api/social/conversations/14/members'] as Map)['list']));
      expect([for (final c in cands) c['user_id']], [_u1, _u2]);
      expect(omniMentionsFor('@ต้น ช่วยดูหน่อย', {'ต้น': _u2, 'คุณแพร': _u1, 'x': 'bad'}), [
        {'user_id': _u2, 'name': 'ต้น'},
      ]);
      expect(omniIsLineGroup(OmniConversation(_group)), isTrue);
      expect(omniIsLineGroup(OmniConversation(_single)), isFalse);
      expect(omniMessageMentions(const {'metadata': {'mentions': [{'user_id': _u1, 'name': 'คุณแพร'}]}}), ['คุณแพร']);
    });

    test('"chat assigned to you" alert opens that chat', () {
      expect(notificationDeepLink('/social-platform?ch=5&cv=14', linkId: '14', extra: 'social_assigned'), omniConversationRoute('14'));
    });

    test('member tags: ≤10 unique, ≤24 characters', () {
      expect(omniNormalizeTags(['VIP', 'vip', ' ฝ่าย  บัญชี ', '', 'x' * 30]), ['VIP', 'ฝ่าย บัญชี', 'x' * 24]);
      expect(omniNormalizeTags([for (var i = 0; i < 15; i++) 't$i']).length, 10);
      final p = OmniMemberProfile({'crm_links': {'account': {'id': 1, 'label': 'A'}, 'lead': {'id': 2, 'label': 'L'}}});
      expect([for (final l in p.crmLinks) l.module], ['lead', 'account']);
    });
  });

  group('conversation', () {
    testWidgets('bubbles: sender CRM / tag chips and highlighted @mentions', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group));
      expect(find.text('Lead'), findsWidgets);
      expect(find.text('ผู้ตัดสินใจ +1'), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-mentions-203')), findsOneWidget);
      await _settle(tester, 50);
    });

    testWidgets('member sheet: found in chat, rename, tags, only their messages', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group));
      await tester.tap(find.byKey(const ValueKey('omni-avatar-200')));
      await _settle(tester, 12);
      expect(find.byKey(const ValueKey('omni-member-name')), findsOneWidget);
      expect(find.text('คุณแพร (จัดซื้อ)'), findsWidgets);
      expect(find.byKey(const ValueKey('omni-member-found-phone')), findsOneWidget);
      expect(find.text('081-234-5678'), findsOneWidget);
      final contact = _json(a.calls.lastWhere((c) => c.path == '/api/ai/social-member-contact'));
      expect(contact, {'conversation_id': 14, 'member_id': _u1});
      expect(find.byKey(const ValueKey('omni-member-crm-lead')), findsOneWidget);

      await _tapIn(tester, 'omni-member-rename');
      await _settle(tester, 6);
      await tester.enterText(find.byType(TextField).last, 'แพร');
      await tester.tap(find.text('บันทึก').last);
      await _settle(tester, 10);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PATCH' && c.path.endsWith('/profile'))), {'nickname': 'แพร'});

      await _tapIn(tester, 'omni-member-tags');
      await _settle(tester, 8);
      expect(find.byKey(const ValueKey('omni-tags-count')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-tag-VIP')));
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('omni-tags-save')));
      await _settle(tester, 10);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PATCH' && c.path.endsWith('/profile')))['tags'], ['ผู้ตัดสินใจ', 'VIP']);

      await _tapIn(tester, 'omni-member-filter');
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('omni-member-filter-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-msg-201')), findsNothing);
      expect(find.byKey(const ValueKey('omni-msg-202')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-member-filter-clear')));
      await _settle(tester, 6);
      expect(find.byKey(const ValueKey('omni-msg-201')), findsOneWidget);
      await _settle(tester, 50);
    });

    testWidgets('LINE group: @ lists members and sends a real mention', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group));
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '@ต');
      await _settle(tester, 4);
      expect(find.byKey(const ValueKey('chat-mention-list')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-mention-Ubad')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chat-mention-$_u2')));
      await _settle(tester, 3);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '@ต้น ส่งใบกำกับให้แล้วค่ะ');
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _settle(tester, 12);
      final body = _json(a.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/social/conversations/14/messages'));
      expect(body['content'], '@ต้น ส่งใบกำกับให้แล้วค่ะ');
      expect(body['mentions'], [
        {'user_id': _u2, 'name': 'ต้น'},
      ]);
      await _settle(tester, 50);
    });

    testWidgets('AI case suggestions: scope sent, cards, dismiss', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group));
      await tester.tap(find.byKey(const ValueKey('omni-conv-cases-ai')));
      await _settle(tester, 14);
      final body = _json(a.calls.lastWhere((c) => c.path == '/api/ai/social-case-suggestions'));
      expect(body['conversation_id'], 14);
      expect(body['range'], '3d');
      expect(body['include_notes'], true);
      expect(find.text('สั่งสินค้า 10 ชิ้น'), findsOneWidget);
      expect(find.text('ด่วน'), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-suggest-open-a1b2c3')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-suggest-dismiss-d4e5f6')));
      await _settle(tester, 4);
      expect(find.text('ขอเอกสารบัญชี'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('omni-suggest-range-7d')));
      await _settle(tester, 14);
      expect(_json(a.calls.lastWhere((c) => c.path == '/api/ai/social-case-suggestions'))['range'], '7d');
      await _settle(tester, 50);
    });

    testWidgets('AI case suggestions: turned off by the admin', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group), status: {'POST /api/ai/social-case-suggestions': 403}, errors: {
        'POST /api/ai/social-case-suggestions': {'error_code': 'AI_FEATURE_DISABLED', 'message': 'ฟีเจอร์ AI นี้ถูกปิดโดยแอดมิน'},
      });
      await tester.tap(find.byKey(const ValueKey('omni-conv-cases-ai')));
      await _settle(tester, 14);
      expect(find.byKey(const ValueKey('omni-suggest-error')), findsOneWidget);
      expect(find.textContaining('แอดมินปิดฟีเจอร์ AI'), findsOneWidget);
      await _settle(tester, 50);
    });

    testWidgets('assignee: chip opens the picker; pick a teammate', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _single));
      expect(find.text('คุณซี'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('omni-strip-assignee')));
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('omni-strip-assignee')));
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('omni-assign-me')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-assign-none')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-assign-4')));
      await _settle(tester, 10);
      final patch = _json(a.calls.lastWhere((c) => c.method == 'PATCH'));
      expect(patch['assigned_user_id'], 4);
      expect(find.text('กานต์'), findsOneWidget);
      await _settle(tester, 50);
    });

    testWidgets('customer & cases: Account card, cases by status, unlink', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _single), extra: {'PATCH /api/social/conversations/11': {}});
      await tester.ensureVisible(find.byKey(const ValueKey('omni-strip-cases')));
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('omni-strip-cases')));
      await _settle(tester, 12);
      final q = a.calls.lastWhere((c) => c.path == '/api/entity/case').queryParameters;
      expect(q['filter[related_account_id]'], '70');
      expect(q['sort'], 'createdtime');
      expect(find.text('AC-0070'), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-case-501')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('omni-cases-tab-done')));
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('omni-cases-tab-done')));
      await _settle(tester, 4);
      expect(find.byKey(const ValueKey('omni-case-501')), findsNothing);
      expect(find.byKey(const ValueKey('omni-case-503')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('omni-cases-account-menu')));
      await tester.tap(find.byKey(const ValueKey('omni-cases-account-menu')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('omni-cases-unlink')));
      await _settle(tester, 10);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PATCH')), {'crm_related_module': null, 'crm_related_id': null, 'crm_related_label': null});
      expect(find.byKey(const ValueKey('omni-cases-unlinked')), findsOneWidget);
      await _settle(tester, 50);
    });

    testWidgets('⋯ menu lists the chat actions', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group));
      await tester.tap(find.byKey(const ValueKey('omni-conv-more')));
      await _settle(tester, 8);
      for (final k in ['search', 'suggest', 'cases', 'person', 'assign', 'pin', 'mute', 'refresh']) {
        expect(find.byKey(ValueKey('omni-more-$k')), findsOneWidget, reason: k);
      }
      await tester.tap(find.byKey(const ValueKey('omni-more-assign')));
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('omni-assign-me')), findsOneWidget);
      await _settle(tester, 50);
    });
  });

  group('web parity (members, alerts, gallery, store)', () {
    test('assignment / note-mention alerts keep their own slot and show in the open chat', () {
      final msg = {'event': 'social_message', 'url': '/social-platform?ch=5&cv=14'};
      final assigned = {'event': 'social_assigned', 'link_extra': 'social_assigned', 'url': '/social-platform?ch=5&cv=14'};
      expect(omniPushIsAlert(assigned), isTrue);
      expect(omniPushIsAlert(msg), isFalse);
      expect(foregroundNotificationSlot(assigned, fallbackId: 1).tag, 'omni-alert-14');
      expect(foregroundNotificationSlot(msg, fallbackId: 1).tag, 'omni-14');
      expect(foregroundNotificationSlot(assigned, fallbackId: 1).id, isNot(foregroundNotificationSlot(msg, fallbackId: 1).id));
      OmniOpenConversation.id = '14';
      expect(isPushForOpenChat(msg), isTrue);
      expect(isPushForOpenChat(assigned), isFalse);
    });

    test('members: tag counts, search by name / tag / CRM label, roster notices', () {
      final list = extractMapList((_base()['GET /api/social/conversations/14/members'] as Map)['list']);
      expect(omniMemberTagCounts(list), [('ผู้ตัดสินใจ', 1), ('ฝ่ายบัญชี', 1)]);
      expect([for (final m in omniFilterMembers(list, query: 'แพร ใจดี')) m['line_user_id']], [_u1]);
      expect([for (final m in omniFilterMembers(list, tag: 'ฝ่ายบัญชี')) m['line_user_id']], [_u2]);
      expect(omniFilterMembers(list, query: 'ไม่มีใคร'), isEmpty);
      final roster = OmniMembersStatus({'list': list, 'sync': {'ok': true, 'mode': 'roster'}, 'sync_meta': {'roster_count': 4, 'sender_count': 2}});
      expect(roster.rosterComplete, isTrue);
      expect(roster.notice?.$1, 'ok');
      expect(OmniMembersStatus({'list': list, 'openchat_limited': true}).notice?.$1, 'warn');
      expect(OmniMembersStatus({'list': list, 'sync': {'ok': false, 'error': 'line_api'}}).notice?.$1, 'error');
      expect(OmniMembersStatus({'list': list, 'roster_capability': {'capability': 'unavailable'}}).activityMode, isTrue);
    });

    test('images of the chat, store link, channel picture / nickname / status', () {
      final ms = [
        OmniMessage({'id': 1, 'direction': 'in', 'attachments': [{'kind': 'image', 'url': '/uploads/a.png'}]}),
        OmniMessage({'id': 2, 'direction': 'note', 'attachments': [{'kind': 'image', 'url': '/uploads/n.png'}]}),
        OmniMessage({'id': 3, 'direction': 'out', 'attachments': [{'file_name': 'b.jpg', 'url': '/uploads/b.jpg'}, {'file_name': 'c.pdf', 'url': '/uploads/c.pdf'}]}),
      ];
      expect([for (final x in omniChatImages(ms)) x.image.path], ['/uploads/b.jpg', '/uploads/a.png']);
      expect(omniStoreLink('https://x.co', {'store_enabled': true, 'store_public_slug': 'Shop', 'store_public_token': 'tk'}, '14'), 'https://x.co/shop?token=tk&conversation=14');
      expect(omniStoreLink('https://x.co', {'store_enabled': false, 'store_public_slug': 'shop'}, '14'), isNull);
      final ch = OmniChannel({'id': 5, 'platform': 'facebook', 'name': 'Page', 'external_id': '123456789', 'status': 'error', 'settings': '{"nickname":"ร้านหลัก"}'});
      expect(ch.name, 'ร้านหลัก');
      expect(ch.pictureUrl(null), 'https://graph.facebook.com/123456789/picture?type=large');
      expect(ch.connection, 'error');
      final line = OmniChannel({'id': 6, 'platform': 'line', 'name': 'OA'});
      expect(line.displayName({'display_name': 'ร้าน OA จริง'}), 'ร้าน OA จริง');
      expect(line.connection, 'online');
      expect(omniAvatarLabel('คุณแพร (จัดซื้อ)'), 'แพร');
      expect(omniAvatarLabel('(x)'), '(x)');
    });

    testWidgets('info sheet members: stats, search, tag filter, left badge', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group), extra: {
        'GET /api/social/conversations/14/members': {
          'list': [
            {'line_user_id': _u1, 'line_display_name': 'คุณแพร', 'display_name_resolved': 'คุณแพร', 'tags': ['ผู้ตัดสินใจ'], 'has_sent_message': true, 'message_count': 12, 'presence': 'active', 'crm_links': [{'module': 'lead', 'id': 9, 'label': 'แพร ใจดี'}]},
            {'line_user_id': _u2, 'line_display_name': 'ต้น', 'display_name_resolved': 'ต้น', 'tags': ['ฝ่ายบัญชี'], 'has_sent_message': true, 'message_count': 3},
            {'line_user_id': 'U22222222222222222222222222222222', 'line_display_name': 'นุ่น', 'roster_only': true},
            {'line_user_id': 'U33333333333333333333333333333333', 'line_display_name': 'เก่า', 'left_at': _iso(const Duration(days: 2))},
            {'line_user_id': 'U44444444444444444444444444444444', 'line_display_name': 'บอล'},
          ],
          'sync': {'ok': true, 'mode': 'roster'},
          'sync_meta': {'roster_count': 5, 'sender_count': 2},
        },
      });
      await tester.tap(find.byKey(const ValueKey('omni-conv-header')));
      await _settle(tester, 14);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('omni-members-stats')), 200, scrollable: find.byType(Scrollable).last);
      await _settle(tester, 3);
      expect(find.textContaining('ทั้งกลุ่ม 5 · เคยส่งข้อความ 2'), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-members-notice-ok')), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('omni-member-left-U33333333333333333333333333333333')), 200, scrollable: find.byType(Scrollable).last);
      expect(find.byKey(const ValueKey('omni-member-activity-$_u1')), findsOneWidget);
      expect(find.text('12 ข้อความ'), findsOneWidget);

      await tester.scrollUntilVisible(find.byKey(const ValueKey('omni-members-search')), -200, scrollable: find.byType(Scrollable).last);
      await tester.enterText(find.byKey(const ValueKey('omni-members-search')), 'แพร ใจดี');
      await _settle(tester, 3);
      expect(find.byKey(const ValueKey('omni-member-row-$_u1')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-member-row-$_u2')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('omni-members-search')), '');
      await _settle(tester, 3);
      await tester.ensureVisible(find.byKey(const ValueKey('omni-members-tag-ฝ่ายบัญชี')));
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('omni-members-tag-ฝ่ายบัญชี')));
      await _settle(tester, 3);
      expect(find.byKey(const ValueKey('omni-member-row-$_u2')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-member-row-$_u1')), findsNothing);
      await _settle(tester, 50);
    });

    testWidgets('1:1 chat: the customer avatar opens the member sheet; AI out of credit is explained', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _single), extra: {
        'GET /api/social/conversations/11/messages': {
          'list': [
            {'id': 400, 'direction': 'in', 'content': 'สวัสดีครับ', 'message_type': 'text', 'sent_at': _iso(const Duration(minutes: 3))},
          ],
          'has_more': false,
        },
        'GET /api/social/conversations/11/members/$_u1/profile': {'line_user_id': _u1, 'line_display_name': 'สมชาย'},
      }, status: {'POST /api/ai/social-member-contact': 402}, errors: {
        'POST /api/ai/social-member-contact': {'error_code': 'AI_CREDIT', 'message': 'no credit'},
      });
      await tester.tap(find.byKey(const ValueKey('omni-avatar-400')));
      await _settle(tester, 12);
      expect(find.byKey(const ValueKey('omni-member-name')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-member-found-error')), findsOneWidget);
      expect(find.textContaining('เครดิต AI หมดแล้ว'), findsOneWidget);
      await _settle(tester, 50);
    });

    testWidgets('customer & cases: open-case badge, change Account (search starts from the name)', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _single), extra: {
        'GET /api/entity/account': {
          'list': [
            {'id': 71, 'account_name': 'บริษัท สมชาย ใหม่', 'account_no': 'AC-0071'},
          ],
          'meta': {'total': 1},
        },
      });
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('omni-strip-cases-badge')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('omni-strip-cases-badge')), matching: find.text('2')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('omni-strip-cases')));
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('omni-strip-cases')));
      await _settle(tester, 12);
      await tester.ensureVisible(find.byKey(const ValueKey('omni-cases-account-menu')));
      await tester.tap(find.byKey(const ValueKey('omni-cases-account-menu')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('omni-cases-change')));
      await _settle(tester, 14);
      expect(a.calls.lastWhere((c) => c.method == 'GET' && c.path == '/api/entity/account').queryParameters['q'], 'สมชาย');
      await tester.tap(find.text('บริษัท สมชาย ใหม่').last);
      await _settle(tester, 12);
      final patch = _json(a.calls.lastWhere((c) => c.method == 'PATCH'));
      expect(patch['crm_related_module'], 'account');
      expect(patch['crm_related_id'], 71);
      await _settle(tester, 50);
    });

    testWidgets('customer & cases without the Case menu: the Account still shows', (tester) async {
      await _pump(
        tester,
        OmniConversationScreen(conversationId: '11', initial: _single),
        session: const SessionState(accessToken: 't', userId: '2', businessId: '1', displayName: 'คุณบี', menusLoaded: true, menuKeys: ['social-platform', 'account']),
      );
      expect(find.byKey(const ValueKey('omni-strip-cases-badge')), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('omni-strip-cases')));
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('omni-strip-cases')));
      await _settle(tester, 12);
      expect(find.text('AC-0070'), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-cases-noaccess')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-cases-new')), findsNothing);
      await _settle(tester, 50);
    });

    testWidgets('⋯ menu: images in the chat, store link and orders when the business has a store', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group), extra: {
        'GET /api/social/conversations/14/messages': {
          'list': [
            ...(_groupMessages['list'] as List),
            {'id': 210, 'direction': 'in', 'message_type': 'image', 'sender_external_id': _u2, 'sender_display_name': 'ต้น', 'attachments': [{'kind': 'image', 'url': '/uploads/slip.png', 'file_name': 'slip.png'}], 'sent_at': _iso(const Duration(minutes: 1))},
          ],
          'has_more': false,
        },
        'GET /api/businesses/1': {'id': 1, 'store_enabled': true, 'store_public_slug': 'shop', 'store_public_token': 'tk'},
      });
      await tester.tap(find.byKey(const ValueKey('omni-conv-more')));
      await _settle(tester, 8);
      expect(find.byKey(const ValueKey('omni-more-store')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-more-orders')), findsOneWidget);
      expect(find.text('รูปภาพ 1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-more-images')));
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('omni-gallery')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-gallery-0')), findsOneWidget);
      await _settle(tester, 50);
    });
  });

  testWidgets('record chats keep group chats found via a linked member', (tester) async {
    await _pump(
      tester,
      const Scaffold(body: SingleChildScrollView(child: OmniRecordChatsSection(module: 'lead', recordId: '9'))),
      extra: {
        'GET /api/social/conversations': {
          'list': [
            {..._group, 'crm_via_member': true},
            {..._single, 'id': 15, 'crm_related_module': 'contact', 'crm_related_id': 1},
          ],
        },
      },
    );
    await _settle(tester, 10);
    expect(find.byKey(const ValueKey('omni-record-chat-14')), findsOneWidget);
    expect(find.byKey(const ValueKey('omni-record-via-14')), findsOneWidget);
    expect(find.byKey(const ValueKey('omni-record-chat-15')), findsNothing);
  });

  group('select messages → case (G4)', () {
    final msgs = [for (final m in _groupMessages['list'] as List) OmniMessage(Map<String, dynamic>.from(m as Map))];

    test('toggle, range from the anchor, notes/queued are not selectable', () {
      expect(omniToggleSelection(msgs, const [], '201'), ['201']);
      expect(omniToggleSelection(msgs, const ['201'], '201'), isEmpty);
      expect(omniToggleSelection(msgs, const ['200'], '203', anchorId: '200', range: true), ['200', '201', '202', '203']);
      expect(omniSelectableMessage(OmniMessage({'id': 9, 'direction': 'note', 'content': 'x'})), isFalse);
      expect(omniSelectableMessage(OmniMessage({'id': 'c-1', 'direction': 'out', 'content': 'x', '_state': 'queued'})), isFalse);
      expect([for (final m in omniPickSelected(msgs, ['203', '200'])) m.id], ['200', '203']);
    });

    test('case fields: title from the first customer message, full transcript with chat link', () {
      final picked = omniPickSelected(msgs, ['200', '202', '203']);
      final f = omniSelectionCaseFields(picked, OmniConversation(_group), origin: 'https://app.example', chatLink: 'https://app.example/social-platform?ch=5&cv=14');
      expect(f['case_name']!.value, 'สั่งของ 10 ชิ้นค่ะ');
      final html = '${f['case_description_open']!.value}';
      expect(html, contains('คุณแพร'));
      expect(html, contains('เบอร์ 081-234-5678 นะคะ'));
      expect(html, contains('@คุณแพร รับทราบค่ะ'));
      expect(html, contains('3 ข้อความ'));
      expect(html, contains('https://app.example/social-platform?ch=5&amp;cv=14'));
      expect(omniCaseTranscriptHtml([OmniMessage({'id': 1, 'direction': 'in', 'content': 'ราคา a < b & "c"'})], OmniConversation(_group)), contains('ราคา a &lt; b &amp; &quot;c&quot;'));
      final by = omniCasesByMessage([OmniLinkedCase({'id': 501, 'case_no': 'CS-001', 'message_ids': [200, 202]})]);
      expect(by['202']!.single.caseNo, 'CS-001');
    });

    testWidgets('long-press → เลือกหลายข้อความ → quick picks → สร้างเคส opens a prefilled case form', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group), extra: {
        'GET /api/social/conversations/14/cases': {
          'list': [
            {'id': 501, 'case_no': 'CS-001', 'case_name': 'เครื่องเสีย', 'message_ids': [201]},
          ],
        },
      });
      // Chip of the case already opened from message 201.
      expect(find.byKey(const ValueKey('omni-msg-case-201-501')), findsOneWidget);

      // Long-press the row beside the bubble (the text itself is selectable).
      await tester.longPressAt(tester.getCenter(find.byKey(const ValueKey('omni-msg-200'))).translate(150, 0));
      await _settle(tester, 6);
      await tester.tap(find.byKey(const ValueKey('omni-act-select')));
      await _settle(tester, 6);
      expect(find.byKey(const ValueKey('omni-select-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-input')), findsNothing);
      String count() => (tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('omni-select-count')), matching: find.byType(Text))).data)!;
      expect(count(), '1');

      await tester.tap(find.byKey(const ValueKey('omni-select-row-202')));
      await _settle(tester, 3);
      expect(count(), '2');
      expect(find.byKey(const ValueKey('omni-select-check-202-true')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-select-row-200')));
      await _settle(tester, 3);
      expect(count(), '1');
      await tester.tap(find.byKey(const ValueKey('omni-select-customer')));
      await _settle(tester, 3);
      expect(count(), '3');
      await tester.tap(find.byKey(const ValueKey('omni-select-all')));
      await _settle(tester, 3);
      expect(count(), '4');
      await tester.ensureVisible(find.byKey(const ValueKey('omni-select-clear')));
      await _settle(tester, 2);
      await tester.tap(find.byKey(const ValueKey('omni-select-clear')));
      await _settle(tester, 3);
      expect(count(), '0');
      // Long-press another message: the range from the last tapped one.
      await tester.tap(find.byKey(const ValueKey('omni-select-row-201')));
      await _settle(tester, 3);
      await tester.longPress(find.byKey(const ValueKey('omni-select-row-203')));
      await _settle(tester, 3);
      expect(count(), '3');

      await tester.tap(find.byKey(const ValueKey('omni-select-create-case')));
      await _settle(tester, 12);
      final form = tester.widget<EntityCreateScreen>(find.byType(EntityCreateScreen));
      expect(form.module, 'case');
      expect(form.title, contains('3'));
      expect(form.initialValues!['case_name'], 'ผมฝ่ายบัญชีครับ');
      final desc = '${form.initialValues!['case_description_open']}';
      expect(desc, contains('ผมฝ่ายบัญชีครับ'));
      expect(desc, contains('เบอร์ 081-234-5678 นะคะ'));
      expect(desc, contains('@คุณแพร รับทราบค่ะ'));
      expect(desc, isNot(contains('สั่งของ 10 ชิ้นค่ะ')));
      expect(form.extraPayload, {'source_system': 'omni_chat'});
      await _settle(tester, 50);
    });

    testWidgets('close / back leaves select mode; ⋯ menu starts it', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group));
      await tester.tap(find.byKey(const ValueKey('omni-conv-more')));
      await _settle(tester, 6);
      await _tapIn(tester, 'omni-more-select');
      await _settle(tester, 6);
      expect(find.byKey(const ValueKey('omni-select-bar')), findsOneWidget);
      expect(find.text('แตะข้อความเพื่อเลือก'), findsOneWidget);
      final create = tester.widget<FilledButton>(find.byKey(const ValueKey('omni-select-create-case')));
      expect(create.onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('omni-select-close')));
      await _settle(tester, 4);
      expect(find.byKey(const ValueKey('omni-select-bar')), findsNothing);
      expect(find.byKey(const ValueKey('chat-input')), findsOneWidget);
      await _settle(tester, 50);
    });

    testWidgets('AI suggestions: coverage + opened / similar / new status', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '14', initial: _group), extra: {
        'POST /api/ai/social-case-suggestions': {
          'suggestions': [
            {
              'key': 'k1',
              'title': 'สั่งสินค้า 10 ชิ้น',
              'urgency': 'high',
              'fields': {},
              'existing': {'status': 'opened', 'score': 1, 'via': 'key', 'from_this_chat': true, 'case': {'id': 501, 'case_no': 'CS-001', 'case_name': 'สั่งสินค้า 10 ชิ้น', 'case_status': 'เปิดเคส'}},
            },
            {
              'key': 'k2',
              'title': 'สินค้าชำรุด',
              'urgency': 'medium',
              'fields': {},
              'existing': {'status': 'similar', 'score': 0.46, 'via': 'related', 'case': {'id': 502, 'case_no': 'CS-002', 'case_name': 'สินค้าชำรุดเดิม'}},
            },
            {'key': 'k3', 'title': 'ขอเอกสารบัญชี', 'urgency': 'low', 'fields': {}, 'existing': {'status': 'new'}},
          ],
          'coverage': {'issues': 3, 'opened': 1, 'similar': 1, 'missing': 2, 'linked_cases': 1},
          'linked_cases': [
            {'id': 501, 'case_no': 'CS-001', 'case_name': 'สั่งสินค้า 10 ชิ้น', 'case_status': 'เปิดเคส', 'message_ids': [200]},
          ],
          'analyzed_messages': 4,
          'source': 'llm',
          'window': {'range': '3d', 'truncated': false, 'excluded': 0},
        },
      });
      await tester.tap(find.byKey(const ValueKey('omni-conv-cases-ai')));
      await _settle(tester, 14);
      expect(find.byKey(const ValueKey('omni-suggest-coverage')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-suggest-status-k2')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-suggest-status-k3')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-suggest-similar-k2')), findsOneWidget);
      expect(find.text('ยังเปิดเคสใหม่'), findsOneWidget);
      await _settle(tester, 50);
    });
  });
}
