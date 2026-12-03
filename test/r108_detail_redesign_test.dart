import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/calendar/activity_detail_screen.dart';
import 'package:nextx_mobile/screens/crm/entity_detail_parts.dart';
import 'package:nextx_mobile/screens/crm/entity_detail_screen.dart';

import 'support/fake_api.dart';

/// Record detail redesign: compact head, 4 tabs, grouped fields with
/// tap-to-edit, folded system fields, compact comments with a files filter.

Map<String, dynamic> _f(String name, String label, {String uitype = '1', bool ro = false}) =>
    {'name': name, 'label_th': label, 'uitype': uitype, if (ro) 'readonly': 1};

final _fields = [
  _f('lead_firstname', 'ชื่อ'),
  _f('company', 'บริษัท'),
  _f('lead_status', 'สถานะลีด', uitype: '15'),
  _f('mobile_1st', 'มือถือ', uitype: '11'),
  _f('email_1st', 'อีเมล', uitype: '13'),
  _f('website', 'เว็บไซต์', uitype: '17'),
  _f('city', 'จังหวัด'),
  _f('createdtime', 'สร้างเมื่อ', uitype: '70', ro: true),
];

Map<String, dynamic> _lead({bool contact = true, String? perm}) => {
      'id': 41,
      'lead_no': 'LD-0041',
      'lead_firstname': 'สมศรี',
      'company': 'สยามเทค',
      'lead_status': 'Contacted',
      if (contact) 'mobile_1st': '0812345678',
      if (contact) 'email_1st': 'somsri@example.com',
      'city': 'กรุงเทพฯ',
      'createdtime': '2026-11-28 09:10:00',
      '_shared_permission': ?perm,
    };

final _picklists = {
  'lead_status': [
    {'value': 'New', 'label_th': 'ใหม่'},
    {'value': 'Contacted', 'label_th': 'ติดต่อแล้ว'},
    {'value': 'Converted', 'label_th': 'แปลงแล้ว'},
  ],
};

final _comments = [
  {'id': 1, 'body': 'โทรคุยแล้ว', 'user_id': 2, 'user_name': 'สมชาย', 'created_at': '2026-12-01T03:00:00Z'},
  {'id': 2, 'parent_id': 1, 'body': 'รับทราบ', 'user_id': 6, 'user_name': 'วิภา', 'created_at': '2026-12-01T04:00:00Z'},
  {
    'id': 3,
    'body': 'แนบไฟล์',
    'user_id': 2,
    'user_name': 'สมชาย',
    'created_at': '2026-12-01T05:00:00Z',
    'attachments': [
      {'id': 9, 'file_name': 'quote.pdf', 'mime_type': 'application/pdf', 'url': 'https://example.com/a.pdf'},
    ],
  },
];

Future<FakeNextxAdapter> _open(WidgetTester tester, {Map<String, dynamic>? row, String tab = 'info', List<Map<String, dynamic>>? comments}) async {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async => null);
  SharedPreferences.setMockInitialValues({
    'flutter.session_user_id': '2',
    'flutter.session_business_id': '1',
    'flutter.api_base_url': 'https://a.example.com',
    'flutter.server_confirmed': true,
  });
  FlutterSecureStorage.setMockInitialValues({'access_token': 't'});
  final r = row ?? _lead();
  final api = FakeNextxAdapter({
    'GET /api/fields/lead': {'list': _fields, 'picklists': _picklists},
    'GET /api/entity/lead/41': r,
    'PUT /api/entity/lead/41': {'ok': true},
    'GET /api/entity/lead/41/comments': {'list': comments ?? _comments},
    'GET /api/entity/lead/41/tags': {'list': []},
    'GET /api/tags': {'list': [{'id': 1, 'name': 'VIP'}]},
    'GET /api/entity/lead/41/timeline': {'list': []},
    'GET /api/entity/lead/41/related': {},
    'GET /api/users': {'list': [{'id': 2, 'first_name': 'สมชาย'}]},
  });
  final config = AppConfig();
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '2', businessId: '1', menusLoaded: true, menuKeys: ['lead', 'activity']));
  config.apiClient.debugSetHttpAdapter(api);
  tester.view.physicalSize = const Size(412, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: MaterialApp(theme: AppTheme.themed(brightness: Brightness.light), home: EntityDetailScreen(module: 'lead', row: r, initialTab: tab)),
  ));
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  return api;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  testWidgets('compact head: module + number, contact pills, one convert button, 4 tabs', (tester) async {
    await _open(tester);
    expect(find.byKey(const ValueKey('detail-head')), findsOneWidget);
    expect(find.text('ผู้มุ่งหวัง · LD-0041'), findsOneWidget);
    // Phone: call / mail sit on the floating record dock, not under the head.
    expect(find.byKey(const ValueKey('detail-quick')), findsNothing);
    expect(find.byKey(const ValueKey('dock-call')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-mail')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-map')), findsNothing, reason: 'no street / map pin on the record');
    expect(find.byKey(const ValueKey('dock-more')), findsOneWidget);
    expect(find.text('ทำซ้ำ'), findsNothing, reason: 'duplicate lives in the menu only');
    expect(find.byKey(const ValueKey('lead-convert-cta')), findsOneWidget);
    expect(find.text('แปลงลีด'), findsNothing, reason: 'no second convert button in the info tab');
    for (final (i, label) in ['ข้อมูล', 'คอมเม้นท์', 'กิจกรรม', 'ประวัติ'].indexed) {
      expect(find.descendant(of: find.byKey(ValueKey('detail-tab-$i')), matching: find.text(label)), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('detail-tab-4')), findsNothing);
    expect(find.text('ไฟล์'), findsNothing);
  });

  testWidgets('no contact data: no greyed shortcuts — share / ask Isaac under เพิ่มเติม', (tester) async {
    await _open(tester, row: {..._lead(contact: false), 'city': ''});
    expect(find.byKey(const ValueKey('dock-call')), findsNothing);
    expect(find.byKey(const ValueKey('dock-mail')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('dock-more')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('dock-more-share')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-more-ask')), findsOneWidget);
  });

  testWidgets('description sits in the head card, not again in the fields', (tester) async {
    await _open(tester, row: {..._lead(), 'description': 'ต้องการเดโมสัปดาห์หน้า'});
    expect(find.byKey(const ValueKey('detail-about')), findsOneWidget);
    expect(find.byKey(const ValueKey('field-description')), findsNothing);
  });

  testWidgets('fields: one compact card, status + system folded, empty behind a link', (tester) async {
    await _open(tester);
    expect(find.byKey(const ValueKey('detail-fields')), findsOneWidget);
    expect(find.text('ข้อมูลทั่วไป'), findsNothing, reason: 'no section headers: label · value rows as before');
    expect(find.byKey(const ValueKey('field-company')), findsOneWidget);
    expect(find.byKey(const ValueKey('field-lead_status')), findsNothing, reason: 'the stepper shows the status');
    expect(find.byKey(const ValueKey('field-createdtime')), findsNothing);
    expect(find.byKey(const ValueKey('field-website')), findsNothing, reason: 'empty');
    expect(find.text('แสดงช่องที่ว่าง (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('detail-system-toggle')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('field-createdtime')), findsOneWidget);
    expect(find.byKey(const ValueKey('field-edit-createdtime')), findsNothing, reason: 'read-only: not tappable');

    await tester.tap(find.byKey(const ValueKey('detail-show-empty')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('field-website')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('detail-show-empty')));
    await _settle(tester);
  });

  testWidgets('tap a field → sheet → saves only that field, undo puts it back', (tester) async {
    final api = await _open(tester);
    await tester.tap(find.byKey(const ValueKey('field-edit-company')));
    await _settle(tester);
    final form = find.byKey(const ValueKey('field-edit-form'));
    expect(form, findsOneWidget);
    await tester.enterText(find.descendant(of: form, matching: find.byType(TextField)).first, 'สยามเทคโนโลยี');
    await tester.tap(find.byKey(const ValueKey('field-edit-save')));
    await _settle(tester);
    final puts = api.calls.where((c) => c.method == 'PUT' && c.path == '/api/entity/lead/41').toList();
    expect(puts, hasLength(1));
    expect(puts.single.data, {'company': 'สยามเทคโนโลยี'});
    expect(find.text('สยามเทคโนโลยี'), findsWidgets);

    await tester.tap(find.text('เลิกทำ'));
    await _settle(tester);
    final again = api.calls.where((c) => c.method == 'PUT' && c.path == '/api/entity/lead/41').toList();
    expect(again, hasLength(2));
    expect(again.last.data, {'company': 'สยามเทค'});
  });

  testWidgets('read-only record: no tap-to-edit, but the menu still shares / asks Isaac', (tester) async {
    await _open(tester, row: _lead(perm: 'read_only'));
    expect(find.byKey(const ValueKey('field-edit-company')), findsNothing);
    expect(find.byKey(const ValueKey('field-company')), findsOneWidget);
    await tester.tap(find.byTooltip('เพิ่มเติม'));
    await _settle(tester);
    expect(find.text('แชร์ลิงก์'), findsOneWidget);
    expect(find.text('ถามไอแซค'), findsOneWidget, reason: 'menu (the dock has it under เพิ่มเติม)');
    expect(find.text('ลบ'), findsNothing);
    expect(find.text('ทำซ้ำ'), findsNothing);
  });

  testWidgets('comments: actions in ⋯, files filter replaces the ไฟล์ tab', (tester) async {
    await _open(tester, tab: 'comments');
    expect(find.byKey(const ValueKey('comment-reply-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('comment-edit-1')), findsNothing, reason: 'edit sits in the ⋯ menu');
    await tester.tap(find.byKey(const ValueKey('comment-more-1')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('comment-edit-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('comment-delete-1')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await _settle(tester);

    expect(find.text('ไฟล์ (1)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('comments-filter-files')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('comments-files-grid')), findsOneWidget);
    expect(find.byKey(const ValueKey('comment-reply-1')), findsNothing);
    expect(find.byKey(const ValueKey('comments-add-file')), findsOneWidget);
  });

  testWidgets('no comments: one-line empty state, no filter chips', (tester) async {
    await _open(tester, tab: 'comments', comments: const []);
    expect(find.byKey(const ValueKey('comments-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('comments-filter-files')), findsNothing);
  });

  test('record photo: known keys, image fields, JSON lists; not documents', () {
    expect(entityPhotoPath({'imagename': 'uploads/c/1.jpg'}), 'uploads/c/1.jpg');
    expect(entityPhotoPath({'logo_url': 'https://x.com/logo.png'}), 'https://x.com/logo.png');
    expect(entityPhotoPath({'pic': '[{"url":"/uploads/p.webp"}]'}, fields: [{'name': 'pic', 'uitype': 'image'}]), '/uploads/p.webp');
    expect(entityPhotoPath({'image': 'uploads/a.pdf'}), isNull);
    expect(entityPhotoPath({'name': 'x'}), isNull);
    expect(entityPhotoUrl('uploads/c/1.jpg', (p) => 'https://a$p'), 'https://a/uploads/c/1.jpg');
    expect(entityPhotoUrl('c/1.jpg', (p) => 'https://a$p'), 'https://a/uploads/c/1.jpg');
  });

  testWidgets('activity: profile head, 3 tabs (no ไฟล์), share tile', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = FakeNextxAdapter({
      'GET /api/entity/activity/5': {'id': 5, 'subject': 'เดโม', 'location': 'สยาม', 'status': 'Planned'},
      'GET /api/entity/activity/5/comments': {'list': []},
      'GET /api/activity/5/visit': {'checked_in': false},
    });
    final config = AppConfig();
    config.debugOverrideSession(const SessionState(accessToken: 't', userId: '1', businessId: '1', menusLoaded: true, menuKeys: ['calendar']));
    config.apiClient.debugSetHttpAdapter(api);
    tester.view.physicalSize = const Size(412, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: ActivityDetailScreen(row: {'id': 5}))));
    await _settle(tester);
    expect(find.byKey(const ValueKey('detail-head')), findsOneWidget);
    expect(find.byType(EntityIconAvatar), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-map')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-share')), findsOneWidget);
    for (final (i, label) in ['ภาพรวม', 'คอมเม้นท์', 'ประวัติ'].indexed) {
      expect(find.descendant(of: find.byKey(ValueKey('detail-tab-$i')), matching: find.text(label)), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('detail-tab-3')), findsNothing);
  });
}
