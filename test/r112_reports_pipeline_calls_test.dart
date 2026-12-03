import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/services/api_client.dart';
import 'package:nextx_mobile/screens/crm/call_log_screen.dart';
import 'package:nextx_mobile/screens/dashboard/home_widgets.dart';
import 'package:nextx_mobile/screens/dashboard/mobile_dashboard_screen.dart';
import 'package:nextx_mobile/screens/crm/deal_pipeline_screen.dart';
import 'package:nextx_mobile/screens/crm/entity_bulk_tools.dart';
import 'package:nextx_mobile/screens/reports/dashboard_screen.dart';
import 'package:nextx_mobile/screens/reports/report_specs.dart';
import 'package:nextx_mobile/screens/reports/reports_hub_screen.dart';
import 'package:nextx_mobile/screens/reports/saved_report_screen.dart';

import 'support/fake_api.dart';

const _me = SessionState(accessToken: 't', userId: '7', businessId: '3');

Future<FakeNextxAdapter> _pump(WidgetTester tester, Widget screen, Map<String, Object?> replies, {SessionState session = _me}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig()..debugOverrideSession(session);
  final adapter = FakeNextxAdapter(replies);
  config.apiClient.debugSetHttpAdapter(adapter);
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(home: screen)));
  await _settle(tester);
  return adapter;
}

Future<void> _settle(WidgetTester tester, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Map<String, dynamic> _body(FakeNextxAdapter a, String key) {
  final c = a.calls.lastWhere((c) => '${c.method.toUpperCase()} ${c.path}' == key);
  final d = c.data;
  return d is String ? jsonDecode(d) as Map<String, dynamic> : Map<String, dynamic>.from(d as Map);
}

/// R112 — Reports hub, deal pipeline board, call log tabs.
void main() {
  group('formatting', () {
    test('money, rates and periods', () {
      expect(dealMoneyShort(950), '฿950');
      expect(dealMoneyShort(12500), '฿12.5K');
      expect(dealMoneyShort(3200000), '฿3.2M');
      expect(dashFormat(0.425, DashFmt.rate), '43%');
      expect(dashFormat(87, DashFmt.rate), '87%');
      expect(dashFormat(null, DashFmt.count), '–');
      final r = dashRange(DashPeriod.d7, DateTime(2026, 12, 3));
      expect((r.from, r.to), ('2026-11-27', '2026-12-03'));
      expect(dashRange(DashPeriod.month, DateTime(2026, 12, 3)).from, '2026-12-01');
    });

    test('object KPIs pick the right field', () {
      final k = {'open_now': {'count': 4, 'amount': 120000}, 'expected': 5000};
      expect(dashKpiValue(k, const DashKpi('open_now', '', field: 'amount')), 120000);
      expect(dashKpiValue(k, const DashKpi('open_now', '')), 4);
      expect(dashKpiValue(k, const DashKpi('expected', '')), 5000);
    });

    test('report links open the Reports hub', () {
      expect(notificationDeepLink('/analytics-reports'), '/reports?tab=saved');
      expect(notificationDeepLink('/analytics-reports/12'), '/reports/saved/12');
      expect(notificationDeepLink('/customize-reports/x'), '/reports?tab=saved');
    });
  });

  group('deal pipeline', () {
    final deals = {
      'list': [
        {'id': 1, 'deal_name': 'แอร์ตึก A', 'deal_stage': 'Qualification', 'amount': 100000, 'account_name': 'บ.เอ'},
        {'id': 2, 'deal_name': 'ระบบไฟ', 'deal_stage': 'Qualification', 'amount': 50000},
        {'id': 3, 'deal_name': 'สัญญาบำรุง', 'deal_stage': 'Negotiation', 'amount': 2000000},
      ],
      'meta': {'total': 3},
    };

    testWidgets('columns per stage with their count and value', (tester) async {
      await _pump(tester, const DealPipelineScreen(), {'GET /api/entity/deal': deals});
      expect(find.byKey(const ValueKey('pipeline-board')), findsOneWidget);
      expect(find.text('฿150K'), findsOneWidget); // Qualification: 100K + 50K
      expect(find.byKey(const ValueKey('pipeline-card-1')), findsOneWidget);
      expect(find.text('บ.เอ'), findsOneWidget);
    });

    testWidgets('move a deal: probability follows the stage, saved with PUT', (tester) async {
      final a = await _pump(tester, const DealPipelineScreen(), {'GET /api/entity/deal': deals, 'PUT /api/entity/deal/2': {'id': 2}});
      await tester.tap(find.byKey(const ValueKey('pipeline-move-2')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('status-opt-Proposal Sent')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('status-confirm-ok')));
      await _settle(tester);
      final body = _body(a, 'PUT /api/entity/deal/2');
      expect(body['deal_stage'], 'Proposal Sent');
      expect(body['probability'], 60);
    });

    testWidgets('a failed load shows retry', (tester) async {
      await _pump(tester, const DealPipelineScreen(), {});
      expect(find.byKey(const ValueKey('pipeline-error')), findsOneWidget);
    });
  });

  group('dashboards', () {
    testWidgets('KPIs, sections and the period / mine filters reach the server', (tester) async {
      final spec = salesDashboards.firstWhere((d) => d.id == 'pipeline');
      final a = await _pump(tester, DashboardScreen(spec: spec), {
        'GET /api/sales-dashboard/pipeline': {
          'kpis': {'open_now': {'count': 4, 'amount': 1250000}, 'expected': 300000, 'opened': {'count': 9}, 'won': {'amount': 0}, 'lost': {'count': 2}, 'overdue': {'count': 1}},
          'trend': [
            {'key': '2026-11-01', 'opened': 3, 'lost': 1},
            {'key': '2026-11-02', 'opened': 6, 'lost': 1},
          ],
          'by_owner': [
            {'key': '7', 'label': 'สมชาย', 'count': 2, 'amount': 900000},
            {'key': '__none__', 'count': 1, 'amount': 0},
          ],
        },
      });
      expect(find.text('฿1.3M'), findsOneWidget);
      expect(find.byKey(const ValueKey('dash-section-by_owner')), findsOneWidget);
      expect(find.text('สมชาย'), findsOneWidget);
      var q = a.calls.last.queryParameters;
      expect(q['dateFrom'], isNotNull);
      expect(q.containsKey('owners'), isFalse);

      await tester.tap(find.byKey(const ValueKey('dash-mine')));
      await _settle(tester);
      q = a.calls.last.queryParameters;
      expect(q['owners'], '7');
    });

    testWidgets('hub lists only the dashboards this person may open', (tester) async {
      const s = SessionState(accessToken: 't', userId: '7', businessId: '3', menusLoaded: true, menuKeys: ['sales-dash-forecast', 'svc-dash-job']);
      await _pump(tester, const ReportsHubScreen(), {}, session: s);
      expect(find.byKey(const ValueKey('reports-open-forecast')), findsOneWidget);
      expect(find.byKey(const ValueKey('reports-open-job')), findsOneWidget);
      expect(find.byKey(const ValueKey('reports-open-pipeline')), findsNothing);
      expect(find.byKey(const ValueKey('reports-tab-saved')), findsNothing);
    });
  });

  group('saved reports', () {
    testWidgets('list → favourite toggles on the server', (tester) async {
      const s = SessionState(accessToken: 't', userId: '7', businessId: '3', menusLoaded: true, menuKeys: ['analytics-report']);
      final a = await _pump(tester, const Scaffold(body: SavedReportsList()), {
        'GET /api/analytics-reports': {
          'list': [
            {'id': 5, 'name': 'ยอดขายรายเดือน', 'report_type': 'summary', 'folder_name': 'ฝ่ายขาย'},
          ],
        },
        'GET /api/analytics-reports/favorites': {'list': [], 'ids': []},
        'POST /api/analytics-reports/5/favorite': {'added': true},
      }, session: s);
      expect(find.text('ยอดขายรายเดือน'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('report-fav-5')));
      await _settle(tester);
      expect(a.callKeys, contains('POST /api/analytics-reports/5/favorite'));
    });

    testWidgets('run → table, then load more', (tester) async {
      final a = await _pump(tester, const SavedReportScreen(id: '5'), {
        'GET /api/analytics-reports/5/run': {
          'list': [
            {'ชื่อดีล': 'แอร์ตึก A', 'มูลค่า': 100000},
          ],
          'columns': [
            {'field': 'deal_name', 'label': 'ชื่อดีล'},
            {'field': 'amount', 'label': 'มูลค่า'},
          ],
          'meta': {'page': 1, 'limit': 100, 'total': 150},
          'report': {'id': 5, 'name': 'ดีลทั้งหมด'},
        },
      });
      expect(find.byKey(const ValueKey('report-table')), findsOneWidget);
      expect(find.text('100,000'), findsOneWidget);
      expect(find.text('ดีลทั้งหมด'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('report-more')));
      await _settle(tester);
      expect(a.calls.last.queryParameters['page'], '2');
    });
  });

  group('call log', () {
    testWidgets('work list: calls to make, then filters go to the server', (tester) async {
      final a = await _pump(tester, const CallLogScreen(), {
        'GET /api/call-log/work': {
          'list': [
            {'id': 11, 'subject': 'โทรติดตามใบเสนอราคา', 'call_status': 'planned', 'related_name': 'คุณสมศรี', 'display_phone': '0812345678', 'planned_at': '2026-12-03T03:00:00Z'},
          ],
          'meta': {'total': 1},
        },
      });
      expect(find.byKey(const ValueKey('call-row-11')), findsOneWidget);
      expect(find.byKey(const ValueKey('call-dial-11')), findsOneWidget);
      expect(a.calls.last.queryParameters['status'], 'planned');
      await tester.tap(find.byKey(const ValueKey('call-status-done')));
      await _settle(tester);
      expect(a.calls.last.queryParameters['status'], 'done');
    });

    testWidgets('target tab: progress vs target, set a new target', (tester) async {
      final a = await _pump(tester, const CallLogScreen(initialTab: 1), {
        'GET /api/call-log/work': {'list': [], 'meta': {'total': 0}},
        'GET /api/call-log/stats': {'total_calls': 6, 'connected_count': 3, 'planned_count': 2, 'avg_duration_sec': 95, 'by_outcome': [{'outcome': 'connected', 'count': 3}]},
        'GET /api/call-log/targets': {'target': {'target_count': 20, 'target_connected': 10}},
        'POST /api/call-log/targets': {'id': 1},
      });
      expect(find.byKey(const ValueKey('call-progress-calls')), findsOneWidget);
      expect(find.textContaining('/ 20', findRichText: true), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('call-target-edit')));
      await _settle(tester);
      await tester.enterText(find.byKey(const ValueKey('call-target-count')), '30');
      await tester.tap(find.byKey(const ValueKey('call-target-save')));
      await _settle(tester);
      final body = _body(a, 'POST /api/call-log/targets');
      expect(body['target_count'], 30);
      expect(body['target_connected'], 10);
      expect(body['period_type'], 'day');
    });

    testWidgets('result form offers only outcomes the server accepts', (tester) async {
      expect(kCallOutcomes.keys, ['connected', 'no_answer', 'busy', 'callback', 'wrong_number', 'other']);
    });
  });

  group('CRM export + bulk edit', () {
    final schema = ModuleFieldSchema(fields: [
      {'name': 'id', 'label': 'ID', 'type': 'Integer'},
      {'name': 'lead_no', 'label': 'เลขที่', 'type': 'Text'},
      {'name': 'company', 'label': 'บริษัท', 'type': 'Text'},
      {'name': 'lead_source', 'label': 'แหล่งที่มา', 'type': 'Picklist'},
      {'name': 'lead_status', 'label': 'สถานะ', 'type': 'Picklist'},
      {'name': 'budget', 'label': 'งบ', 'type': 'Currency'},
      {'name': 'secret', 'label': 'ลับ', 'type': 'Text', 'access': 'hidden'},
      {'name': 'locked', 'label': 'ล็อก', 'type': 'Text', 'masseditable': false},
      {'name': 'photo', 'label': 'รูป', 'type': 'Image'},
    ], picklists: {
      'lead_source': [{'value': 'web', 'label': 'เว็บไซต์'}, {'value': 'fair', 'label': 'งานแสดงสินค้า'}],
      'lead_status': [{'value': 'new', 'label': 'ใหม่'}],
    });

    test('only fields the server lets you bulk-edit, status keeps its own action', () {
      final f = bulkEditableFields(schema, exclude: {'lead_status'});
      expect(f.map((e) => e.name), ['company', 'lead_source', 'budget']);
      expect(f[1].kind, BulkFieldKind.picklist);
      expect(f[1].options.first.label, 'เว็บไซต์');
      expect(f[2].kind, BulkFieldKind.number);
    });

    test('CSV: labels as headers, picklist labels, quoting, BOM for Excel', () {
      final rows = [
        {'id': 1, 'lead_no': 'L-1', 'company': 'บ.เอ, จำกัด', 'lead_source': 'web', 'budget': 5000},
        {'id': 2, 'lead_no': 'L-2', 'company': 'He said "hi"', 'lead_source': 'fair', 'budget': null},
      ];
      final cols = exportColumns(schema, rows);
      expect(cols.map((c) => c.name), ['id', 'lead_no', 'company', 'lead_source', 'budget']);
      final bytes = entityRowsToCsv(rows, cols, schema.picklists);
      expect(bytes.take(3), [0xEF, 0xBB, 0xBF]);
      final lines = utf8.decode(bytes.skip(3).toList()).trim().split('\n');
      expect(lines[0], 'ID,เลขที่,บริษัท,แหล่งที่มา,งบ');
      expect(lines[1], '1,L-1,"บ.เอ, จำกัด",เว็บไซต์,5000');
      expect(lines[2], '2,L-2,"He said ""hi""",งานแสดงสินค้า,');
    });

    testWidgets('bulk edit: pick a field, pick a value, one bulk-update call', (tester) async {
      final fields = bulkEditableFields(schema);
      int? result;
      final a = await _pump(tester, Builder(builder: (context) {
        return Scaffold(
          body: Center(
            child: TextButton(
              key: const ValueKey('go'),
              onPressed: () async => result = await showBulkFieldEdit(context, module: 'lead', fields: fields, ids: ['4', '5']),
              child: const Text('go'),
            ),
          ),
        );
      }), {'POST /api/entity/lead/bulk-update': {'updated': 2}});
      await tester.tap(find.byKey(const ValueKey('go')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('bulk-field-lead_source')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('bulk-opt-fair')));
      await _settle(tester);
      final body = _body(a, 'POST /api/entity/lead/bulk-update');
      expect(body['ids'], [4, 5]);
      expect(body['lead_source'], 'fair');
      expect(result, 2);

      // A number field: typed value goes as a number.
      await tester.tap(find.byKey(const ValueKey('go')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('bulk-field-budget')));
      await _settle(tester);
      await tester.enterText(find.byKey(const ValueKey('bulk-text')), '12,500');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('bulk-apply')));
      await _settle(tester);
      expect(_body(a, 'POST /api/entity/lead/bulk-update')['budget'], 12500);
    });
  });

  group('design follow-ups', () {
    testWidgets('pipeline without a stage picklist shows stage names in Thai', (tester) async {
      await _pump(tester, const DealPipelineScreen(), {
        'GET /api/entity/deal': {
          'list': [
            {'id': 1, 'deal_name': 'แอร์ตึก A', 'deal_stage': 'Qualification', 'amount': 1000},
          ],
          'meta': {'total': 1},
        },
      });
      expect(find.text('คัดกรอง'), findsOneWidget);
      expect(find.text('Qualification'), findsNothing);
    });

    test('the ทางลัด widget is offered to people who only have report menus', () {
      const s = SessionState(accessToken: 't', userId: '7', businessId: '3', menusLoaded: true, menuKeys: ['sales-dash-forecast']);
      expect(homeWidgetAllowed(s, 'quick'), isTrue);
    });

    for (final (keys, shown) in [(['sales-dash-forecast'], true), (['lead'], false)]) {
      testWidgets('Home รายงาน shortcut with menus $keys', (tester) async {
        tester.view.physicalSize = const Size(430, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final config = AppConfig();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        config.debugOverrideSession(SessionState(accessToken: 't', userId: '7', businessId: '3', menusLoaded: true, menuKeys: ['attendance', ...keys]));
        config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({}));
        await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: Scaffold(body: MobileDashboardScreen()))));
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 60));
        }
        expect(find.text('ลงเวลา'), findsWidgets);
        expect(find.text('รายงาน'), shown ? findsOneWidget : findsNothing);
      });
    }
  });
}
