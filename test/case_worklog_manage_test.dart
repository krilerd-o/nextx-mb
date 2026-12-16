import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/fsm/case_overview_tab.dart';
import 'package:nextx_mobile/screens/fsm/case_work_tab.dart';

import 'support/fake_api.dart';

/// Case time logs: edit / delete (incl. the close-case log), manage gate,
/// close badge and the worklog history lines.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async => null);
  });

  const caseRow = {
    'id': 7,
    'case_no': 'CS-QA-7',
    'case_name': '[QA] แอร์เสีย',
    'case_status': 'กำลังดำเนินการ',
    'case_type': 'Bug',
    'case_priority': 'High',
    'smownerid': 2,
    'open_datetime': '2026-12-01 09:00',
    'due_datetime': '2026-12-01 18:00',
    'case_description_open': '<p>[QA] ลูกค้าแจ้งแอร์ไม่เย็น</p>',
  };

  final tree = {
    'epics': [
      {'id': 1, 'title': '[QA] Epic เคส', 'board_id': 3, 'item_no': 'SV-1'},
    ],
    'tasks': [
      {'id': 1, 'type': 'task', 'epic_id': 1, 'board_id': 3, 'title': '[QA] ตรวจหน้างาน', 'item_no': 'SV-2', 'assignee_id': 2, 'status_id': 11, 'description': 'd'},
      {'id': 2, 'type': 'subtask', 'parent_id': 1, 'epic_id': 1, 'board_id': 3, 'title': '[QA] เปลี่ยนคอมเพรสเซอร์', 'item_no': 'SV-3', 'status_is_done': 1},
    ],
    'board_ids': [3],
    'progress': {'total': 3, 'done': 1, 'percent': 33},
  };

  Future<FakeNextxAdapter> pumpApp(WidgetTester tester, Widget home, {Map<String, Object?> extra = const {}, Map<String, int> status = const {}, Size size = const Size(420, 1800), bool dark = false}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final adapter = FakeNextxAdapter({
      'GET /api/entity/case/7': caseRow,
      'GET /api/entity/case/7/comments': {'list': []},
      'GET /api/entity/case/7/tags': {'list': []},
      'GET /api/tags': {'list': []},
      'GET /api/fields/case': {'list': [], 'picklists': {}},
      'GET /api/entity/case/7/work-tree': tree,
      'GET /api/entity/case/7/worklogs': {'list': [
        {'id': 1, 'time_spent_minutes': 90, 'user_name': '[QA] ช่างเอ', 'work_description': '[QA] ตรวจเช็ค', 'started_at': '2026-12-02 10:00'},
      ]},
      'GET /api/entity/case/7/related': {'groups': [
        {'key': 'accounts', 'items': [{'id': 4, 'module': 'account', 'title': '[QA] บริษัท เอ', 'subtitle': 'AC-4'}]},
        {'key': 'activities', 'items': [{'id': 8, 'module': 'activity', 'title': '[QA] นัดตรวจ', 'activitytype': 'Meeting', 'status': 'Planned'}]},
      ]},
      'GET /api/entity/case/7/related-mails': {'list': []},
      'GET /api/field-service/case-sla/calendar': {'hours': {}, 'holidays': [], 'matrix': {}},
      'GET /api/users': {'list': [
        {'user_id': 2, 'display_name': '[QA] ช่างเอ'},
        {'user_id': 5, 'display_name': '[QA] ช่างบี'},
      ]},
      'POST /api/entity/case/7/ensure-work': {'board_id': 3, 'board_code': 'SV', 'board_name': 'Service', 'epic_id': 1, 'created_board': false, 'created_epic': false},
      'GET /api/boards/3/statuses': {'list': [{'id': 11, 'name': 'To do'}]},
      'GET /api/boards/3/tasks/1': {'id': 1, 'description': '<p>full</p>'},
      'POST /api/boards/3/tasks': {'id': 30},
      'POST /api/entity/case/7/work-unlink': {'removed': 2, 'trash_ids': [91, 92]},
      'GET /api/workspace/items': [
        {'id': 9, 'type': 'task', 'board_id': 3, 'title': '[QA] งานเดิม', 'item_no': 'SV-9'},
      ],
      'POST /api/boards/3/tasks/9/cases': {'ok': true},
      'GET /api/case-work-templates/categories': {'list': [{'code': 'onsite', 'name': 'ออนไซต์'}]},
      'GET /api/case-work-templates': {'list': [
        {
          'id': 5,
          'name': '[QA] ซ่อมแอร์',
          'category': 'onsite',
          'stats': {'epic': 1, 'task': 1},
          'tree': [
            {'key': 'e1', 'type': 'epic', 'title': '{{case_no}} ซ่อม', 'children': [
              {'key': 't1', 'type': 'task', 'title': 'ตรวจ', 'children': [
                {'key': 'c1', 'type': 'checklist', 'title': 'เช็คน้ำยา'},
              ]},
            ]},
          ],
        },
      ]},
      'GET /api/boards': {'list': [{'id': 3, 'name': 'Service', 'code': 'SV'}]},
      'POST /api/entity/case/7/generate-work': {'created_count': 2, 'board_name': 'Service'},
      'POST /api/entity/case/7/worklogs': {'id': 2},
      ...extra,
    }, statusFor: status);
    final config = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    config.debugOverrideSession(SessionState(accessToken: 't', userId: '2', businessId: '1', businessRole: 'admin', menusLoaded: true, menuKeys: const ['case', 'workspace']));
    config.apiClient.debugSetHttpAdapter(adapter);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: config,
      child: MaterialApp(theme: AppTheme.light, darkTheme: AppTheme.dark, themeMode: dark ? ThemeMode.dark : ThemeMode.light, home: home),
    ));
    await settle(tester, 20);
    return adapter;
  }

  Map<String, dynamic> body(FakeNextxAdapter a, String method, String path) {
    final c = a.calls.lastWhere((x) => x.method == method && x.path == path);
    final d = c.data;
    return d is String ? jsonDecode(d) as Map<String, dynamic> : Map<String, dynamic>.from(d as Map);
  }

  const logs = {'list': [
    {'id': 31, 'time_spent_minutes': 120, 'user_id': 2, 'user_name': '[QA] ช่างเอ', 'work_description': '[QA] ปิดงาน', 'started_at': '2026-12-02 15:00', 'source': 'close', 'can_manage': true},
    {'id': 30, 'time_spent_minutes': 30, 'user_id': 5, 'user_name': '[QA] ช่างบี', 'work_description': '[QA] ของคนอื่น', 'started_at': '2026-12-02 10:00', 'source': 'log', 'can_manage': false},
  ]};

  Widget card({bool canEdit = true, Map<String, dynamic> row = caseRow}) => Scaffold(
        body: ListView(children: [
          CaseTimeLogCard(caseId: '7', row: row, canEdit: canEdit, users: const {'2': '[QA] ช่างเอ'}, onChanged: () {}, statusHistory: true),
        ]),
      );

  Future<void> openLogs(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('case-worklogs-fold')));
    await settle(tester, 4);
  }

  testWidgets('menu only on can_manage rows; close badge; read-only hides all', (tester) async {
    await pumpApp(tester, card(), extra: {'GET /api/entity/case/7/worklogs': logs, 'GET /api/entity/case/7/status-events': {'list': []}});
    await openLogs(tester);
    expect(find.byKey(const ValueKey('case-worklog-menu-31')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-worklog-menu-30')), findsNothing);
    expect(find.byKey(const ValueKey('case-worklog-close-badge-31')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-worklog-close-badge-30')), findsNothing);
    expect(find.text('เวลาที่ลงตอนปิดเคส'), findsOneWidget);
    expect(find.byKey(const ValueKey('case-close-time-edit')), findsOneWidget);
  });

  testWidgets('read-only case: no menu, no close-time edit', (tester) async {
    await pumpApp(tester, card(canEdit: false), extra: {'GET /api/entity/case/7/worklogs': logs, 'GET /api/entity/case/7/status-events': {'list': []}});
    await openLogs(tester);
    expect(find.byKey(const ValueKey('case-worklog-menu-31')), findsNothing);
    expect(find.byKey(const ValueKey('case-close-time-edit')), findsNothing);
  });

  testWidgets('edit close-time log → sheet prefilled, no comment option → PUT, manday snackbar', (tester) async {
    final a = await pumpApp(tester, card(row: {...caseRow, 'case_status': 'ปิดเคส'}), extra: {
      'GET /api/entity/case/7/worklogs': logs,
      'GET /api/entity/case/7/status-events': {'list': []},
      'PUT /api/entity/case/7/worklogs/31': {'changed': true, 'time_spent_total': 210, 'manday_adjust': [{'status': 'adjusted', 'hours': -1}]},
    });
    await tester.tap(find.byKey(const ValueKey('case-close-time-edit')));
    await settle(tester, 8);
    expect(find.byKey(const ValueKey('ws-log-update-comment')), findsNothing);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('ws-log-spent'))).controller!.text, '2h');
    await tester.enterText(find.byKey(const ValueKey('ws-log-spent')), '3h');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('ws-log-save')));
    await tester.tap(find.byKey(const ValueKey('ws-log-save')));
    await settle(tester, 12);
    final b = body(a, 'PUT', '/api/entity/case/7/worklogs/31');
    expect(b['time_spent_minutes'], 180);
    expect(b['work_description'], '[QA] ปิดงาน');
    expect(find.textContaining('ปรับยอดคืน Manday −1h'), findsOneWidget);
    // Reloaded after save.
    expect(a.callKeys.where((k) => k == 'GET /api/entity/case/7/worklogs').length, greaterThanOrEqualTo(2));
  });

  testWidgets('delete from row menu → confirm dialog (manday hint on closed case) → DELETE', (tester) async {
    final a = await pumpApp(tester, card(row: {...caseRow, 'case_status': 'ปิดเคส'}), extra: {
      'GET /api/entity/case/7/worklogs': logs,
      'GET /api/entity/case/7/status-events': {'list': []},
      'DELETE /api/entity/case/7/worklogs/31': {'deleted': true, 'manday_adjust': []},
    });
    await openLogs(tester);
    await tester.tap(find.byKey(const ValueKey('case-worklog-menu-31')));
    await settle(tester, 4);
    await tester.tap(find.text('ลบ').last);
    await settle(tester, 4);
    expect(find.byKey(const ValueKey('case-worklog-delete-dialog')), findsOneWidget);
    expect(find.textContaining('ยอดคืน Manday'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-worklog-delete-confirm')));
    await settle(tester, 10);
    expect(a.callKeys, contains('DELETE /api/entity/case/7/worklogs/31'));
    expect(find.text('ลบเวลาแล้ว'), findsOneWidget);
  });

  testWidgets('cancel delete → no request', (tester) async {
    final a = await pumpApp(tester, card(), extra: {'GET /api/entity/case/7/worklogs': logs, 'GET /api/entity/case/7/status-events': {'list': []}});
    await openLogs(tester);
    await tester.tap(find.byKey(const ValueKey('case-worklog-menu-31')));
    await settle(tester, 4);
    await tester.tap(find.text('ลบ').last);
    await settle(tester, 4);
    await tester.tap(find.text('ยกเลิก').last);
    await settle(tester, 4);
    expect(a.callKeys.where((k) => k.startsWith('DELETE')), isEmpty);
  });

  testWidgets('status history: worklog events show detail line, not from → to', (tester) async {
    await pumpApp(tester, card(), extra: {
      'GET /api/entity/case/7/worklogs': logs,
      'GET /api/entity/case/7/status-events': {'list': [
        {'id': 1, 'action': 'worklog_update', 'from_status': 'ปิดเคส', 'to_status': 'ปิดเคส', 'created_at': '2026-12-03 10:00', 'details': {
          'worklog': {'id': 31, 'owner_name': '[QA] ช่างเอ', 'before': {'time_spent_minutes': 120}, 'after': {'time_spent_minutes': 180}},
          'time_spent_total': 210,
          'manday_adjust': [{'status': 'adjusted', 'hours': -1}],
        }},
        {'id': 2, 'action': 'worklog_delete', 'from_status': 'ปิดเคส', 'to_status': 'ปิดเคส', 'created_at': '2026-12-03 11:00', 'details': {
          'worklog': {'id': 30, 'owner_name': '[QA] ช่างบี', 'before': {'time_spent_minutes': 30}},
          'time_spent_total': 180,
        }},
        {'id': 3, 'action': 'reopen', 'from_status': 'ปิดเคส', 'to_status': 'กำลังดำเนินการ', 'created_at': '2026-12-03 12:00'},
      ]},
    });
    await tester.ensureVisible(find.byKey(const ValueKey('case-status-events-fold')));
    await tester.tap(find.byKey(const ValueKey('case-status-events-fold')));
    await settle(tester, 4);
    expect(find.textContaining('2h → 3h · ของ [QA] ช่างเอ · รวม 3h 30m · ปรับยอดคืน Manday −1h', findRichText: true), findsOneWidget);
    expect(find.textContaining('ลบ 30m · ของ [QA] ช่างบี · รวม 3h', findRichText: true), findsOneWidget);
    expect(find.textContaining('เปิดเคสกลับ', findRichText: true), findsOneWidget);
    expect(find.textContaining('ปิดเคส → ปิดเคส', findRichText: true), findsNothing);
  });
}

Future<void> settle(WidgetTester tester, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}
