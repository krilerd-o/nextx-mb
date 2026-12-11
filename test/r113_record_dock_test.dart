import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/service_journey.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/crm/entity_detail_screen.dart';
import 'package:nextx_mobile/screens/journey/record_photos_screen.dart';
import 'package:nextx_mobile/widgets/nx_icons.dart';
import 'package:nextx_mobile/widgets/nx_record_dock.dart';

import 'support/fake_api.dart';

Future<void> _frames(WidgetTester tester, [int n = 14]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<FakeNextxAdapter> _pump(
  WidgetTester tester, {
  required String module,
  required Map<String, dynamic> row,
  Map<String, Object?> replies = const {},
  Size size = const Size(430, 900),
  String? tab,
}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  ServiceJourney.debugClear();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async => null);
  final id = row['id'];
  final adapter = FakeNextxAdapter({
    'GET /api/entity/$module/$id': row,
    'GET /api/entity/$module/$id/comments': {'list': []},
    'GET /api/entity/$module/$id/tags': {'list': []},
    'GET /api/entity/$module/$id/timeline': {'list': []},
    'GET /api/entity/$module/$id/related': {},
    'GET /api/tags': {'list': []},
    'GET /api/users': {'list': [{'user_id': 2, 'display_name': 'QA Me'}]},
    'GET /api/fields/$module': {'list': [], 'picklists': {}},
    'GET /api/settings/job': {'config': {}},
    'GET /api/links/$module/$id': {'quotations': [], 'jobs': [], 'activities': []},
    'GET /api/field-service/jobs/$id/signatures': {'slots': []},
    'GET /api/field-service/jobs/$id/sla': {'policy': null, 'response_due': null, 'resolve_due': null, 'breached_response': false, 'breached_resolve': false},
    'GET /api/entity/activity': {'list': []},
    ...replies,
  });
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
  config.debugOverrideSession(const SessionState(
    accessToken: 't',
    userId: '2',
    businessId: '1',
    displayName: 'QA Me',
    menusLoaded: true,
    menuKeys: ['job', 'quotation', 'activity', 'inspection', 'lead', 'deal', 'case', 'account', 'contact'],
  ));
  config.apiClient.debugSetHttpAdapter(adapter);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: MaterialApp(home: EntityDetailScreen(key: UniqueKey(), module: module, row: {'id': id}, initialTab: tab)),
  ));
  await _frames(tester);
  return adapter;
}

const _overview = {
  'job_id': 9,
  'job_status': 'In Progress',
  'has_owner': true,
  'can_accept': true,
  'can_close': true,
  'activities': {'total': 1, 'open': 0, 'done': 1},
  'signatures': {'total': 0, 'signed': 0},
  'parts': 0,
};

Map<String, dynamic> _job({int photos = 500, String status = 'In Progress', String? perm}) => {
      'id': 9,
      'job_no': 'JOB-9',
      'job_name': '[QA] งานล้างแอร์',
      'job_status': status,
      'smownerid': 2,
      'customer_name': 'บริษัท ลูกค้า QA',
      'technician_signature': 'sig/t.png',
      'customer_signature': 'sig/c.png',
      'evidence_photos': [for (var i = 0; i < photos; i++) {'id': 'p$i', 'path': 'jobs/9/p$i.jpg', 'name': 'p$i.jpg'}],
      '_shared_permission': ?perm,
    };

Future<FakeNextxAdapter> _pumpJob(WidgetTester tester, {int photos = 500, String? perm, String? tab}) =>
    _pump(tester, module: 'job', row: _job(photos: photos, perm: perm), tab: tab, replies: {'GET /api/field-service/jobs/9/overview': _overview});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NxRecordDock.layout', () {
    void noop() {}
    NxDockItem item(String id, {bool primary = false, bool danger = false, bool more = false}) =>
        NxDockItem(id, NxI.camera, id, noop, primary: primary, danger: danger, moreOnly: more);

    test('five plain commands fit: no เพิ่มเติม', () {
      final l = NxRecordDock.layout([for (final i in 'abcde'.split('')) item(i)]);
      expect(l.bar.map((i) => i.id), ['a', 'b', 'c', 'd', 'e']);
      expect(l.more, isFalse);
    });

    test('too many / primary / danger: first ones + เพิ่มเติม + primary pill', () {
      final l = NxRecordDock.layout([item('a'), item('b'), item('c'), item('d'), item('go', primary: true), item('x', more: true), item('del', danger: true)]);
      expect(l.bar.map((i) => i.id), ['a', 'b', 'c']);
      expect(l.primary?.id, 'go');
      expect(l.more, isTrue);
    });
  });

  testWidgets('job with 500 photos: dock shows the count, opens a lazy all-photos page', (tester) async {
    await _pumpJob(tester);
    expect(find.byKey(const ValueKey('record-dock')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('dock-photos-badge')), matching: find.text('500')), findsOneWidget);
    for (final k in ['dock-signatures', 'dock-report', 'dock-next-close', 'dock-more']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }

    await tester.tap(find.byKey(const ValueKey('dock-photos')));
    await _frames(tester);
    expect(find.byType(RecordPhotosScreen), findsOneWidget);
    expect(find.text('500 รูป'), findsOneWidget);
    final built = find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('record-photo-') && '${(w.key as ValueKey).value}'.substring(13).contains(RegExp(r'^\d+$')));
    expect(built.evaluate().length, lessThan(120), reason: 'only the visible thumbnails are built');
    expect(find.byKey(const ValueKey('record-photos-camera')), findsOneWidget);
    expect(find.byKey(const ValueKey('record-photos-gallery')), findsOneWidget);
  });

  testWidgets('ลายเซ็น scrolls to the signatures; ปิดงาน runs the close step', (tester) async {
    final api = await _pumpJob(tester, photos: 30);
    final section = find.byKey(const ValueKey('job-signatures-section'), skipOffstage: false);
    expect(tester.getTopLeft(section).dy, greaterThan(900), reason: 'below the fold at first');
    await tester.tap(find.byKey(const ValueKey('dock-signatures')));
    await _frames(tester, 20);
    expect(tester.getTopLeft(section).dy, lessThan(300));

    await tester.tap(find.byKey(const ValueKey('dock-next-close')));
    await _frames(tester);
    expect(api.callKeys.any((k) => k.startsWith('POST') || k.startsWith('PUT')) || find.byType(AlertDialog).evaluate().isNotEmpty || find.byType(BottomSheet).evaluate().isNotEmpty, isTrue,
        reason: 'the close step starts (confirm / workflow call)');
  });

  testWidgets('dock only on the main tab: gone on comments, back on สรุป', (tester) async {
    await _pumpJob(tester, photos: 2, tab: 'comments');
    expect(find.byKey(const ValueKey('record-dock')), findsNothing, reason: 'comments keep their composer');
    final summary = find.byKey(const ValueKey('detail-tab-0')).first;
    await tester.ensureVisible(summary);
    await tester.tap(summary);
    await _frames(tester);
    expect(find.byKey(const ValueKey('record-dock')), findsOneWidget);
  });

  testWidgets('เพิ่มเติม: every other command; no delete without the right', (tester) async {
    await _pumpJob(tester, photos: 2);
    await tester.tap(find.byKey(const ValueKey('dock-more')));
    await _frames(tester);
    for (final k in ['email', 'activities', 'gen-activity', 'ops', 'inspection', 'files', 'duplicate', 'share', 'ask', 'delete']) {
      expect(find.byKey(ValueKey('dock-more-$k')), findsOneWidget, reason: k);
    }
    await tester.tapAt(const Offset(10, 10));
    await _frames(tester);

    await _pumpJob(tester, photos: 2, perm: 'edit');
    await tester.tap(find.byKey(const ValueKey('dock-more')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('dock-more-delete')), findsNothing);
    expect(find.byKey(const ValueKey('dock-more-duplicate')), findsOneWidget);
  });

  testWidgets('read-only job: no edit / next step, photos still open', (tester) async {
    await _pumpJob(tester, photos: 3, perm: 'read_only');
    expect(find.byKey(const ValueKey('dock-photos')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-next-close')), findsNothing);
    expect(find.byKey(const ValueKey('dock-edit')), findsNothing);
  });

  testWidgets('lead: call / mail / activity + convert pill', (tester) async {
    await _pump(tester, module: 'lead', row: {'id': 41, 'lead_firstname': 'สมศรี', 'lead_status': 'Contacted', 'mobile_1st': '0812345678', 'email_1st': 'a@b.co'});
    for (final k in ['dock-call', 'dock-mail', 'dock-activity', 'dock-convert', 'dock-more']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    expect(find.byKey(const ValueKey('detail-quick')), findsNothing, reason: 'no second row of shortcuts under the head');
  });

  testWidgets('deal: quotation / lines / activity + next stage; lost under เพิ่มเติม', (tester) async {
    await _pump(tester, module: 'deal', row: {'id': 7, 'deal_name': 'ดีลแอร์', 'deal_stage': 'Prospecting'});
    for (final k in ['dock-quote', 'dock-lines', 'dock-activity', 'dock-next-stage']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const ValueKey('dock-more')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('dock-more-close-lost')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-more-pipeline')), findsOneWidget);
  });

  testWidgets('case: create job / activity / photos + status step', (tester) async {
    await _pump(tester, module: 'case', row: {'id': 5, 'case_title': 'แอร์เสีย', 'case_status': 'Open'});
    for (final k in ['dock-create-job', 'dock-activity', 'dock-photos']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    expect(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('dock-case-')), findsWidgets);
  });

  testWidgets('quotation (classic page): document / email / lines', (tester) async {
    await _pump(tester, module: 'quotation', row: {'id': 3, 'quotation_no': 'QT-3', 'subject': 'ใบเสนอราคา'});
    for (final k in ['dock-document', 'dock-email', 'dock-lines']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
  });
}
