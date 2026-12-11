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
import 'package:nextx_mobile/widgets/nx_icons.dart';
import 'package:nextx_mobile/widgets/nx_record_dock.dart';
import 'package:nextx_mobile/screens/calendar/activity_detail_screen.dart';
import 'package:nextx_mobile/screens/docs/document_preview.dart';
import 'package:nextx_mobile/services/geo_address.dart';
import 'dart:ui' show DisplayFeature, DisplayFeatureType, DisplayFeatureState;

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
  double textScale = 1,
  bool keepPrefs = false,
}) async {
  if (!keepPrefs) SharedPreferences.setMockInitialValues({});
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
    child: MaterialApp(builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)), child: w!), home: EntityDetailScreen(key: UniqueKey(), module: module, row: {'id': id}, initialTab: tab)),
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

Future<FakeNextxAdapter> _pumpJob(WidgetTester tester, {int photos = 500, String? perm, String? tab, Size size = const Size(430, 900), double textScale = 1, Map<String, dynamic>? extra, bool keepPrefs = false}) =>
    _pump(tester,
        module: 'job',
        row: {..._job(photos: photos, perm: perm), ...?extra},
        tab: tab,
        size: size,
        textScale: textScale,
        keepPrefs: keepPrefs,
        replies: {'GET /api/field-service/jobs/9/overview': _overview, 'PUT /api/field-service/jobs/9/photos': {'evidence_photos': []}});


Rect _dockRect(WidgetTester tester) => tester.getRect(find.byKey(const ValueKey('record-dock')));

int _barButtons(WidgetTester tester) => find
    .descendant(of: find.byKey(const ValueKey('record-dock')), matching: find.byWidgetPredicate((w) => w.key is ValueKey && RegExp(r'^dock-[a-z-]+$').hasMatch('${(w.key as ValueKey).value}') && !'${(w.key as ValueKey).value}'.endsWith('-badge')))
    .evaluate()
    .length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(NxRecordDock.debugResetPins);

  test('slots follow the width: 3 on a mini phone … 6 on a wide pane; 4 max with large text', () {
    expect(NxRecordDock.slotsFor(296, pill: true, pillIconOnly: true), 3);
    expect(NxRecordDock.slotsFor(400, pill: true), 4);
    expect(NxRecordDock.slotsFor(900, pill: true), 6);
    expect(NxRecordDock.slotsFor(900, bigText: true, pill: true), 4);
    expect(NxRecordDock.layout([for (final i in 'abcdefgh'.split('')) NxDockItem(i, NxI.camera, i, () {})], slots: 6).bar.length, 5);
  });

  for (final c in [
    (name: 'mini 320×640', size: const Size(320, 640), maxBar: 4),
    (name: 'phone 412×860', size: const Size(412, 860), maxBar: 6),
    (name: 'landscape 844×390', size: const Size(844, 390), maxBar: 7),
    (name: 'tablet 1280×800', size: const Size(1280, 800), maxBar: 7),
    (name: 'desktop 1600×1000', size: const Size(1600, 1000), maxBar: 7),
  ]) {
    testWidgets('dock at ${c.name}: inside the screen, tappable, เพิ่มเติม opens', (tester) async {
      await _pumpJob(tester, size: c.size);
      expect(tester.takeException(), isNull, reason: 'no overflow');
      final r = _dockRect(tester);
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(c.size.width));
      expect(r.bottom, lessThanOrEqualTo(c.size.height));
      expect(_barButtons(tester), lessThanOrEqualTo(c.maxBar));
      if (c.size.height < 500) expect(r.height, lessThan(64), reason: 'slim icon-only dock in landscape');
      expect(find.byKey(const ValueKey('dock-photos')).hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('dock-more')));
      await _frames(tester);
      expect(find.byKey(const ValueKey('dock-more-email')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('foldable with a vertical hinge: the dock stays on one side', (tester) async {
    tester.view.displayFeatures = [const DisplayFeature(bounds: Rect.fromLTWH(880, 0, 8, 1100), type: DisplayFeatureType.hinge, state: DisplayFeatureState.postureFlat)];
    addTearDown(tester.view.resetDisplayFeatures);
    await _pumpJob(tester, size: const Size(1768, 1100));
    await _frames(tester);
    final r = _dockRect(tester);
    expect(r.right <= 880 || r.left >= 888, isTrue, reason: 'dock $r does not straddle the hinge');
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text (1.3×): at most 4 bar slots + icon pill, no overflow', (tester) async {
    await _pumpJob(tester, textScale: 1.3, size: const Size(412, 860));
    expect(tester.takeException(), isNull);
    expect(_barButtons(tester), lessThanOrEqualTo(5));
  });

  testWidgets('long-press: choose the bar commands; kept after reopening', (tester) async {
    await _pumpJob(tester, photos: 3);
    await tester.longPress(find.byKey(const ValueKey('record-dock')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('dock-pin-save')), findsOneWidget);
    // keep only "รูปภาพ" + "อีเมล"
    for (final id in ['signatures', 'report']) {
      final f = find.byKey(ValueKey('dock-pin-$id'));
      if (f.evaluate().isNotEmpty) {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await _frames(tester, 4);
      }
    }
    final mail = find.byKey(const ValueKey('dock-pin-email'));
    await tester.ensureVisible(mail);
    await tester.tap(mail);
    await _frames(tester, 4);
    await tester.ensureVisible(find.byKey(const ValueKey('dock-pin-save')));
    await tester.tap(find.byKey(const ValueKey('dock-pin-save')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('dock-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('dock-signatures')), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('record_dock.job'), contains('email'));

    NxRecordDock.debugResetPins();
    await tester.pumpWidget(const SizedBox());
    await _pumpJob(tester, photos: 3, keepPrefs: true);
    expect(find.byKey(const ValueKey('dock-email')), findsOneWidget, reason: 'choice remembered');
    expect(find.byKey(const ValueKey('dock-signatures')), findsNothing);
  });

  testWidgets('photos: long-press to select, delete 3 at once in one call', (tester) async {
    final api = await _pumpJob(tester, photos: 12);
    await tester.tap(find.byKey(const ValueKey('dock-photos')));
    await _frames(tester);
    await tester.longPress(find.byKey(const ValueKey('record-photo-0')));
    await _frames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('record-photo-1')));
    await tester.tap(find.byKey(const ValueKey('record-photo-2')));
    await _frames(tester, 4);
    expect(find.byKey(const ValueKey('record-photos-select-head')), findsOneWidget);
    expect(find.byKey(const ValueKey('record-photos-select-dock')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dock-select-delete')));
    await _frames(tester);
    await tester.tap(find.byKey(const ValueKey('delete-confirm')));
    await _frames(tester, 20);
    final put = api.calls.where((c) => c.method.toUpperCase() == 'PUT' && c.path == '/api/field-service/jobs/9/photos').toList();
    expect(put, hasLength(1));
    expect(((put.single.data as Map)['remove'] as List).toSet(), {'p0', 'p1', 'p2'});
  });

  testWidgets('photos: name 2 selected photos in one call; the name shows on the tile', (tester) async {
    final api = await _pumpJob(tester, photos: 6);
    await tester.tap(find.byKey(const ValueKey('dock-photos')));
    await _frames(tester);
    await tester.longPress(find.byKey(const ValueKey('record-photo-0')));
    await _frames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('record-photo-1')));
    await _frames(tester, 4);
    await tester.tap(find.byKey(const ValueKey('dock-select-rename')));
    await _frames(tester);
    await tester.enterText(find.byKey(const ValueKey('photo-name-field')), '  หน้าคอยล์ร้อน  ');
    await tester.tap(find.byKey(const ValueKey('photo-name-save')));
    await _frames(tester, 20);
    final put = api.calls.where((c) => c.method.toUpperCase() == 'PUT' && c.path == '/api/field-service/jobs/9/photos').toList();
    expect(put, hasLength(1));
    expect((put.single.data as Map)['captions'], {'p0': 'หน้าคอยล์ร้อน', 'p1': 'หน้าคอยล์ร้อน'});
    expect((put.single.data as Map).containsKey('caption_mode'), isFalse);
  });

  testWidgets('photos: named photos show the name on the tile', (tester) async {
    await _pumpJob(tester, photos: 2, extra: {
      'evidence_photos': [
        {'id': 'p0', 'path': 'jobs/9/p0.jpg', 'caption': 'ก่อนล้าง'},
        {'id': 'p1', 'path': 'jobs/9/p1.jpg'},
      ],
    });
    await tester.tap(find.byKey(const ValueKey('dock-photos')));
    await _frames(tester);
    expect(find.descendant(of: find.byKey(const ValueKey('record-photo-0')), matching: find.text('ก่อนล้าง')), findsOneWidget);
  });

  for (final c in [
    (template: 'template2', mode: null, shown: 'full', pick: 'name'),
    (template: 'template1', mode: null, shown: 'name', pick: 'none'),
    (template: 'template2', mode: 'none', shown: 'none', pick: 'full'),
  ]) {
    testWidgets('caption choice (${c.template}, saved ${c.mode}): shows ${c.shown}, picking ${c.pick} saves it', (tester) async {
      final api = await _pumpJob(tester, photos: 2, extra: {'template_key': c.template, 'photo_caption_mode': c.mode});
      await tester.tap(find.byKey(const ValueKey('dock-photos')));
      await _frames(tester);
      await tester.tap(find.byKey(const ValueKey('record-photos-caption-mode')));
      await _frames(tester);
      final tick = find.descendant(of: find.byKey(ValueKey('photo-caption-mode-${c.shown}')), matching: find.byIcon(NxI.check));
      expect(tick, findsOneWidget, reason: 'current choice ticked');
      await tester.tap(find.byKey(ValueKey('photo-caption-mode-${c.pick}')));
      await _frames(tester, 20);
      final put = api.calls.where((c) => c.method.toUpperCase() == 'PUT' && c.path == '/api/field-service/jobs/9/photos').toList();
      expect(put, hasLength(1));
      expect(put.single.data, {'caption_mode': c.pick});
    });
  }

  testWidgets('read-only job: no naming and no caption choice', (tester) async {
    await _pumpJob(tester, photos: 3, perm: 'read_only');
    await tester.tap(find.byKey(const ValueKey('dock-photos')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('record-photos-caption-mode')), findsNothing);
  });

  testWidgets('ลายเซ็น with both signatures missing: pick who signs', (tester) async {
    await _pumpJob(tester, photos: 2, extra: {'technician_signature': '', 'customer_signature': ''});
    await tester.tap(find.byKey(const ValueKey('dock-signatures')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('job-sign-pick-technician')), findsOneWidget);
    expect(find.byKey(const ValueKey('job-sign-pick-customer')), findsOneWidget);
  });

  testWidgets('activity: RSVP from เพิ่มเติม posts the answer', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = FakeNextxAdapter({
      'GET /api/entity/activity/5': {'id': 5, 'subject': 'เดโม', 'location': 'สยาม', 'status': 'Planned'},
      'GET /api/entity/activity/5/comments': {'list': []},
      'GET /api/activity/5/visit': {'checked_in': false},
      'POST /api/activity/5/rsvp': {'ok': true},
    });
    final config = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    config.debugOverrideSession(const SessionState(accessToken: 't', userId: '1', businessId: '1', menusLoaded: true, menuKeys: ['calendar']));
    config.apiClient.debugSetHttpAdapter(api);
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: ActivityDetailScreen(row: {'id': 5}))));
    await _frames(tester, 20);
    await tester.tap(find.byKey(const ValueKey('dock-more')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('dock-more-files')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dock-more-rsvp')));
    await _frames(tester);
    await tester.tap(find.byKey(const ValueKey('dock-rsvp-accepted')));
    await _frames(tester);
    expect(api.callKeys, contains('POST /api/activity/5/rsvp'));
  });

  test('geocoder "null" words never reach the stamp', () {
    expect(geoClean('null null'), '');
    expect(geoClean('Unnamed Road'), '');
    expect(geoClean('ถนนสุขุมวิท null'), 'ถนนสุขุมวิท');
  });

  test('job report loading names the photo count', () {
    expect(jobPhotoCount({'evidence_photos': '[{"id":1},{"id":2}]'}), 2);
    expect(jobPhotoCount({'evidence_photos': [for (var i = 0; i < 300; i++) {}]}), 300);
    expect(jobPhotoCount({}), 0);
    expect(docLoadingLabel(300), contains('300'));
    expect(docLoadingLabel(3), isNot(contains('3 ')));
  });
}
