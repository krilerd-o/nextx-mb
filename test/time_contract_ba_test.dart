import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/service_journey.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/thai_time.dart';
import 'package:nextx_mobile/screens/calendar/activity_detail_screen.dart';
import 'package:nextx_mobile/screens/crm/entity_detail_screen.dart';
import 'package:nextx_mobile/screens/doc_form/barcode_scan_sheet.dart';
import 'package:nextx_mobile/screens/doc_form/doc_form_launcher.dart';
import 'package:nextx_mobile/screens/jobs/my_jobs_screen.dart';
import 'package:nextx_mobile/screens/journey/job_activity_gen.dart';

import 'support/doc_form_harness.dart';
import 'support/fake_api.dart';
import 'support/r89_job_fake.dart';

/// Rows read from a real NEXTX database (2026-12-29), as the API answers them:
/// the stored digits plus a `Z`. The field name, not the `Z`, says what they are.
///   - activity date_start / date_end, job plan_start / plan_end: Thai digits
///   - activity checkindate / checkoutdate: UTC, shown +7
String _api(String stored) => '${stored.replaceFirst(' ', 'T')}Z';

String _shown(String stored, String field, {String? module}) =>
    formatThaiField(_api(stored), field, module: module);

const _job588 = <String, dynamic>{
  'job_no': 'JOB6912-000061',
  'job_name': 'แก้ไข Electromagnetic Lock ประตู Main Entrance',
  'job_status': 'Completed',
  'job_type': 'service',
  'plan_start': '2026-12-28T10:30:00.000Z',
  'plan_end': '2026-12-28T18:30:00.000Z',
  'due_datetime': '2026-12-28T18:30:00.000Z',
  'actual_start': '2026-12-28T03:01:59.000Z',
  'actual_end': '2026-12-28T03:56:17.980Z',
  'smownerid': 3,
  'engineer_user_id': 3,
};

const _act14684 = <String, dynamic>{
  'id': 14684,
  'subject': 'JOB6912-000061 แก้ไข Electromagnetic Lock',
  'activitytype': 'Visit',
  'status': 'Completed',
  'date_start': '2026-12-28T09:00:00.000Z',
  'date_end': '2026-12-28T10:00:00.000Z',
  'all_day': false,
  'checkindate': '2026-12-28T03:01:59.000Z',
  'checkoutdate': null,
  'smownerid': 3,
};

Future<void> _frames(WidgetTester tester, [int n = 14]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pump(WidgetTester tester, Widget home, Map<String, Object?> replies) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  ServiceJourney.debugClear();
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '2', menusLoaded: true, menuKeys: ['job', 'activity', 'calendar']));
  config.apiClient.debugSetHttpAdapter(FakeNextxAdapter(replies));
  tester.view.physicalSize = const Size(430, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(home: Scaffold(body: home))));
  await _frames(tester);
}

Map<String, Object?> _activityReplies(Map<String, dynamic> row, Map<String, Object?> visit) => {
      'GET /api/entity/activity/${row['id']}': row,
      'GET /api/entity/activity/${row['id']}/comments': {'list': []},
      'GET /api/activity/${row['id']}/visit': {'photos': [], ...visit},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('field rules on the real rows', () {
    test('check-in / check-out are UTC: shown +7', () {
      const cases = [
        ('checkindate', '2026-12-28 03:01:59', '28/12/2026 10:01'), // 14684
        ('checkindate', '2026-12-23 06:48:52', '23/12/2026 13:48'), // 14642
        ('checkindate', '2026-12-24 04:06:28', '24/12/2026 11:06'), // 14659
        ('checkoutdate', '2026-12-24 11:09:11', '24/12/2026 18:09'),
        ('checkindate', '2026-12-23 06:54:35', '23/12/2026 13:54'), // 13838
        ('checkoutdate', '2026-12-23 06:54:50', '23/12/2026 13:54'),
        ('checkindate', '2026-12-22 03:51:27', '22/12/2026 10:51'), // 14639
        ('checkoutdate', '2026-12-22 06:03:18', '22/12/2026 13:03'),
        ('checkindate', '2026-12-18 06:18:09', '18/12/2026 13:18'), // 14627
        ('checkoutdate', '2026-12-18 09:07:11', '18/12/2026 16:07'),
      ];
      for (final (field, stored, shown) in cases) {
        expect(_shown(stored, field), shown, reason: '$field $stored');
        expect(_shown(stored, field, module: 'activity'), shown, reason: '$field $stored');
      }
    });

    test('appointment and job plan are Thai digits: never +7', () {
      const cases = [
        ('date_start', '2026-12-28 09:00:00', '28/12/2026 09:00'), // 14684
        ('date_end', '2026-12-28 10:00:00', '28/12/2026 10:00'),
        ('date_start', '2026-12-23 13:00:00', '23/12/2026 13:00'), // 14643
        ('date_end', '2026-12-23 15:00:00', '23/12/2026 15:00'),
        ('plan_start', '2026-12-28 10:30:00', '28/12/2026 10:30'), // 588
        ('plan_end', '2026-12-28 18:30:00', '28/12/2026 18:30'),
        ('plan_start', '2026-12-23 13:00:00', '23/12/2026 13:00'), // 583
        ('plan_end', '2026-12-23 14:00:00', '23/12/2026 14:00'),
      ];
      for (final (field, stored, shown) in cases) {
        expect(_shown(stored, field), shown, reason: '$field $stored');
      }
      // Hours of the other latest plans: 587, 586, 585, 584, 580.
      for (final hm in ['13:00', '15:00', '09:00', '11:00', '10:00', '14:00', '22:00']) {
        for (final f in ['plan_start', 'plan_end']) {
          expect(_shown('2026-12-24 $hm:00', f, module: 'job'), '24/12/2026 $hm');
        }
      }
    });

    test('actual_* and createdtime of job 588 stay UTC instants', () {
      expect(_shown('2026-12-28 03:01:59', 'actual_start', module: 'job'), '28/12/2026 10:01');
      expect(_shown('2026-12-28 03:56:17.980167', 'actual_end', module: 'job'), '28/12/2026 10:56');
      expect(_shown('2026-12-28 01:41:00', 'createdtime', module: 'job'), '28/12/2026 08:41');
    });

    test('due_datetime is read as before', () {
      expect(_shown('2026-12-28 18:30:00', 'due_datetime', module: 'job'), '28/12/2026 18:30');
    });

    test('a plan at 17:00 or later stays on its day', () {
      final row = {'job_status': 'Open', 'plan_start': '2026-12-28T18:30:00.000Z'};
      expect(formatThaiField(row['plan_start'], 'plan_start', dateOnly: true), '28/12/2026');
      expect(myJobDate(row), DateTime(2026, 12, 28, 18, 30));
      expect(myJobBucket(row, DateTime(2026, 12, 28, 8)), MyJobBucket.today);
      expect(jobGenBaseDate(row), DateTime(2026, 12, 28, 18, 30));
    });
  });

  group('activity detail', () {
    testWidgets('14684: header 09:00–10:00, check-in 10:01 (not 03:01)', (tester) async {
      await _pump(tester, const ActivityDetailScreen(row: _act14684),
          _activityReplies(_act14684, {'checked_in': true, 'checkindate': _act14684['checkindate'], 'checkin_lat': 13.721453, 'checkin_lng': 100.5584246}));
      expect(find.textContaining('09:00–10:00'), findsWidgets);
      expect(find.descendant(of: find.byKey(const ValueKey('visit-step-in')), matching: find.textContaining('10:01')), findsOneWidget);
      expect(find.textContaining('03:01'), findsNothing);
      // The place panel says the same time.
      await tester.tap(find.byKey(const ValueKey('visit-step-in')));
      await _frames(tester, 16);
      expect(find.textContaining('10:01'), findsNWidgets(2));
      expect(find.textContaining('03:01'), findsNothing);
    });

    testWidgets('14642: check-in 13:48 (not 06:48)', (tester) async {
      const row = {'id': 14642, 'subject': 'Visit', 'activitytype': 'Visit', 'date_start': '2026-12-23T09:00:00.000Z', 'date_end': '2026-12-23T10:00:00.000Z'};
      await _pump(tester, const ActivityDetailScreen(row: row), _activityReplies(row, {'checked_in': true, 'checkindate': '2026-12-23T06:48:52.000Z'}));
      expect(find.descendant(of: find.byKey(const ValueKey('visit-step-in')), matching: find.textContaining('13:48')), findsOneWidget);
      expect(find.textContaining('06:48'), findsNothing);
    });

    testWidgets('14643: header 13:00–15:00 (not 20:00–22:00)', (tester) async {
      const row = {'id': 14643, 'subject': 'Meeting', 'activitytype': 'Meeting', 'date_start': '2026-12-23T13:00:00.000Z', 'date_end': '2026-12-23T15:00:00.000Z'};
      await _pump(tester, const ActivityDetailScreen(row: row), _activityReplies(row, {'checked_in': false}));
      expect(find.textContaining('13:00–15:00'), findsWidgets);
      expect(find.textContaining('20:00'), findsNothing);
    });
  });

  group('job detail', () {
    Map<String, Object?> replies(Map<String, dynamic> job) => {
          'GET /api/entity/job/9': {'id': 9, ...job},
          'GET /api/entity/job/9/comments': {'list': []},
          'GET /api/entity/job/9/tags': {'list': []},
          'GET /api/tags': {'list': []},
          'GET /api/users': {'list': []},
          'GET /api/fields/job': {'list': [], 'picklists': {}},
          'GET /api/settings/job': {'config': {}},
          'GET /api/links/job/9': {'quotations': [], 'jobs': [], 'activities': [_act14684]},
          'GET /api/field-service/jobs/9/signatures': {'slots': []},
          'GET /api/field-service/jobs/9/sla': {'policy': null},
          'GET /api/field-service/jobs/9/overview': {
            'job_id': 9,
            'job_status': job['job_status'],
            'has_owner': true,
            // MIN(activity.date_start): Thai digits too.
            'activities': {'total': 1, 'open': 1, 'done': 0, 'next_at': '2026-12-29T09:15:00.000Z'},
            'signatures': {'total': 0, 'signed': 0},
            'parts': 0,
          },
          'GET /api/entity/activity': {'list': [_act14684]},
        };

    testWidgets('588: plan 10:30–18:30, next activity 09:15, visit in at 10:01', (tester) async {
      await _pump(tester, const EntityDetailScreen(module: 'job', row: {'id': 9}), replies(_job588));
      expect(find.descendant(of: find.byKey(const ValueKey('kpi-schedule')), matching: find.textContaining('28/12/2569 10:30')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('kpi-schedule')), matching: find.textContaining('29/12/2569 09:15')), findsOneWidget);
      expect(find.textContaining('10:30 – 18:30'), findsOneWidget);
      expect(find.textContaining('17:30'), findsNothing);
      expect(find.textContaining('01:30'), findsNothing);
      expect(find.textContaining('เข้า 10:01'), findsOneWidget);
      expect(find.textContaining('28/12/2569 09:00–10:00'), findsOneWidget);
    });

    testWidgets('583: plan 13:00–14:00 (not 20:00–21:00)', (tester) async {
      await _pump(tester, const EntityDetailScreen(module: 'job', row: {'id': 9}),
          replies({..._job588, 'plan_start': '2026-12-23T13:00:00.000Z', 'plan_end': '2026-12-23T14:00:00.000Z', 'due_datetime': '2026-12-23T14:00:00.000Z'}));
      expect(find.textContaining('13:00 – 14:00'), findsOneWidget);
      expect(find.textContaining('20:00'), findsNothing);
      expect(find.textContaining('21:00'), findsNothing);
    });
  });

  testWidgets('job form 588: open and save untouched keeps plan 10:30 / 18:30 and due 18:30', (tester) async {
    DocFormHooks.reset();
    final h = DocFormHarness(tester);
    await h.pump(
      Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            key: const ValueKey('open'),
            onPressed: () => openDocForm(context, module: 'job', mode: DocFormMode.edit, id: '1'),
            child: const Text('open'),
          ),
        ),
      ),
      jobFakeReplies(extra: {'GET /api/entity/job/1': {...fakeJob1, ..._job588, 'job_status': 'Open'}}),
      menus: const ['job', 'case', 'service_contract', 'account', 'contact', 'asset'],
    );
    installJobFakeServer(h.adapter);
    await h.tap(const ValueKey('open'));
    await h.settle();
    await h.tap(const ValueKey('docform-step-2'));
    expect(h.textOf(const ValueKey('job-when-summary')), endsWith('· 10:30–18:30'));
    await h.tap(const ValueKey('docform-step-3'));
    expect(h.textOf(const ValueKey('job-sum-due')), endsWith('18:30'));
    await h.tap(const ValueKey('docform-save'), settleFrames: 10);
    final b = h.body('PUT', '/api/entity/job/1');
    expect([b['plan_start'], b['plan_end'], b['due_datetime']], ['2026-12-28T10:30:00', '2026-12-28T18:30:00', '2026-12-28T18:30:00']);
  });
}
