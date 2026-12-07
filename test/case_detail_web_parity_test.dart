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
import 'package:nextx_mobile/screens/crm/entity_detail_screen.dart';
import 'package:nextx_mobile/screens/fsm/case_overview_tab.dart';
import 'package:nextx_mobile/screens/fsm/case_relations_tab.dart';
import 'package:nextx_mobile/screens/fsm/case_work_generate_screen.dart';
import 'package:nextx_mobile/screens/fsm/case_work_tab.dart';
import 'package:nextx_mobile/screens/workspace/workspace_item_form.dart';

import 'support/fake_api.dart';

/// Case detail like the web (caseDetail/*): 7 tabs, KPI strip, work tree with
/// create / duplicate / unlink / link, template generate with overrides,
/// relation boxes and the time log.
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

  Widget workPanel() => Scaffold(body: ListView(children: const [CaseWorkPanel(caseId: '7', row: caseRow, canEdit: true)]));

  testWidgets('detail page: the 7 web tabs, overview first with KPI, profile and descriptions', (tester) async {
    await pumpApp(tester, const EntityDetailScreen(module: 'case', row: {'id': 7}));
    for (final t in ['ภาพรวม', 'รายละเอียด', 'งาน', 'เกี่ยวข้อง', 'รีวิว', 'ไทม์ไลน์', 'ความคิดเห็น']) {
      expect(find.text(t), findsWidgets, reason: t);
    }
    expect(find.byType(CaseOverviewTab), findsOneWidget);
    // Old body bars are gone (the dock keeps them).
    expect(find.text('สร้างใบสั่งงานจากเคส'), findsNothing);
    // KPI: actions for in-progress, SLA breached (due 1 Dec), board progress.
    expect(find.byKey(const ValueKey('case-btn-close')), findsOneWidget);
    expect(find.text('หลุด SLA'), findsOneWidget);
    // Counted like the epic cards (2 tasks, 1 done), not the server's 1/3.
    expect(find.textContaining('1/2'), findsWidgets);
    // Profile: the linked account; opening description as text.
    expect(find.byKey(const ValueKey('case-profile-account-4')), findsOneWidget);
    expect(find.text('[QA] ลูกค้าแจ้งแอร์ไม่เย็น'), findsOneWidget);
    // Activities box of the overview.
    expect(find.byKey(const ValueKey('case-rel-activities')), findsOneWidget);
  });

  testWidgets('work cards: an epic card with its tasks, subtasks folded into a chip, fold hides the tasks', (tester) async {
    await pumpApp(tester, workPanel());
    expect(find.byKey(const ValueKey('case-work-group-epic-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-work-row-task-1')), findsOneWidget);
    // Subtasks: "งานย่อย 1/1" chip, open on tap.
    expect(find.byKey(const ValueKey('case-work-row-subtask-2')), findsNothing);
    expect(find.text('งานย่อย 1/1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-work-sub-task-1')));
    await settle(tester, 4);
    expect(find.byKey(const ValueKey('case-work-row-subtask-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-work-progress')), findsOneWidget);
    expect(find.text('เสร็จ 1/2 · 50%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-work-fold-epic-1')));
    await settle(tester, 6);
    expect(find.byKey(const ValueKey('case-work-row-task-1')), findsNothing);
  });

  testWidgets('create task: + สร้าง sheet → ensure-work, then the form with the case epic', (tester) async {
    final a = await pumpApp(tester, workPanel());
    await tester.tap(find.byKey(const ValueKey('case-work-create')));
    await settle(tester, 6);
    expect(find.byKey(const ValueKey('case-work-template')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-work-link')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-work-create-task')));
    await settle(tester, 12);
    expect(a.callKeys, contains('POST /api/entity/case/7/ensure-work'));
    final form = tester.widget<WorkspaceItemFormScreen>(find.byType(WorkspaceItemFormScreen));
    expect(form.kind, 'task');
    expect(form.initial?['epic_id'], '1');
    expect(form.extraBody, {'case_id': 7});
  });

  testWidgets('long-press → duplicate: POST like the web — title (สำเนา), full description, case_id', (tester) async {
    final a = await pumpApp(tester, workPanel());
    await tester.longPress(find.byKey(const ValueKey('case-work-row-task-1')));
    await settle(tester, 6);
    expect(find.byKey(const ValueKey('case-work-actions')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-work-act-dup')));
    await settle(tester, 10);
    final b = body(a, 'POST', '/api/boards/3/tasks');
    expect(b['title'], '[QA] ตรวจหน้างาน (สำเนา)');
    expect(b['case_id'], 7);
    expect(b['epic_id'], 1);
    expect(b['type'], 'task');
  });

  testWidgets('long-press → unlink the whole set → work-unlink scope=set, then undo', (tester) async {
    final a = await pumpApp(tester, workPanel(), extra: {'POST /api/workspace/trash/restore': {'ok': true}});
    await tester.longPress(find.byKey(const ValueKey('case-work-row-task-1')));
    await settle(tester, 6);
    await tester.tap(find.byKey(const ValueKey('case-work-act-unlink-set')));
    await settle(tester, 6);
    await tester.tap(find.byKey(const ValueKey('case-work-unlink-ok')));
    await settle(tester, 10);
    expect(body(a, 'POST', '/api/entity/case/7/work-unlink'), {'item_kind': 'task', 'item_id': 1, 'scope': 'set'});
    expect(find.text('เลิกทำ'), findsOneWidget);
  });

  testWidgets('link existing work (from + สร้าง) → POST /boards/3/tasks/9/cases', (tester) async {
    final a = await pumpApp(tester, workPanel());
    await tester.tap(find.byKey(const ValueKey('case-work-create')));
    await settle(tester, 6);
    await tester.tap(find.byKey(const ValueKey('case-work-link')));
    await settle(tester, 12);
    await tester.tap(find.byKey(const ValueKey('case-work-link-item-task-9')));
    await settle(tester, 4);
    await tester.tap(find.byKey(const ValueKey('case-work-link-apply')));
    await settle(tester, 10);
    expect(body(a, 'POST', '/api/boards/3/tasks/9/cases'), {'case_id': 7});
  });

  testWidgets('template: pick → preview with case vars → edit a node → generate with overrides', (tester) async {
    final a = await pumpApp(tester, const CaseWorkGenerateScreen(caseId: '7', row: caseRow));
    expect(find.byKey(const ValueKey('case-work-cat-onsite')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-work-tpl-5')));
    await settle(tester, 8);
    expect(find.text('CS-QA-7 ซ่อม'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('case-work-node-t1')));
    await settle(tester, 8);
    await tester.tap(find.byKey(const ValueKey('case-work-ov-assignee_id')));
    await settle(tester, 8);
    await tester.tap(find.byKey(const ValueKey('case-work-user-5')));
    await settle(tester, 6);
    await tester.tap(find.byKey(const ValueKey('case-work-ov-save')));
    await settle(tester, 6);
    await tester.tap(find.byKey(const ValueKey('case-work-generate')));
    await settle(tester, 10);
    final b = body(a, 'POST', '/api/entity/case/7/generate-work');
    expect(b['template_id'], 5);
    expect(b['include_case_context'], true);
    final ov = Map<String, dynamic>.from(b['overrides'] as Map);
    expect(ov.keys.toSet(), {'e1', 't1'}); // checklists take no overrides
    expect(ov['t1']['assignee_id'], 5);
    expect(ov['e1']['assignee_id'], 2); // case owner
    expect(ov['t1']['due_date'], '2026-12-01');
  });

  testWidgets('relations: boxes with data, link a contract, unlink an account', (tester) async {
    final a = await pumpApp(
      tester,
      Scaffold(body: ListView(children: [CaseRelationsPanel(caseId: '7', row: caseRow, canEdit: true, onOpen: (_, _) {})])),
      extra: {
        'GET /api/entity/service_contract': {'list': [{'id': 12, 'contract_name': '[QA] สัญญา MA'}]},
        'POST /api/entity/case/7/relations/contract': {'ok': true},
        'DELETE /api/entity/case/7/relations/account/4': {'ok': true},
      },
    );
    expect(find.byKey(const ValueKey('case-rel-accounts')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-rel-contracts')), findsNothing); // only boxes with data
    await tester.tap(find.byKey(const ValueKey('case-rel-filter-all')));
    await settle(tester, 4);
    expect(find.byKey(const ValueKey('case-rel-contracts')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-rel-add-contracts')));
    await settle(tester, 12);
    await tester.tap(find.text('[QA] สัญญา MA'));
    await settle(tester, 10);
    expect(body(a, 'POST', '/api/entity/case/7/relations/contract'), {'id': '12'});
    await tester.tap(find.byKey(const ValueKey('case-rel-unlink-accounts-4')));
    await settle(tester, 6);
    await tester.tap(find.byKey(const ValueKey('case-rel-unlink-ok')));
    await settle(tester, 10);
    expect(a.callKeys, contains('DELETE /api/entity/case/7/relations/account/4'));
  });

  testWidgets('time log: meta, history and ลงเวลา → POST worklogs', (tester) async {
    final a = await pumpApp(
      tester,
      Scaffold(body: ListView(children: [CaseTimeLogCard(caseId: '7', row: caseRow, canEdit: true, users: const {'2': '[QA] ช่างเอ'}, onChanged: () {}, statusHistory: true)])),
      extra: {'GET /api/entity/case/7/status-events': {'list': []}},
    );
    expect(find.text('1h 30m'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('case-worklogs-fold')));
    await settle(tester, 4);
    expect(find.text('[QA] ตรวจเช็ค'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-log-time')));
    await settle(tester, 8);
    expect(a.callKeys.where((k) => k == 'POST /api/entity/case/7/worklogs'), isEmpty);
  });

  // ───────────────────────────── round 2: mobile cards, quick actions, header

  const statuses = {'list': [
    {'id': 11, 'name': 'To do', 'label_th': 'รอทำ', 'is_initial': 1, 'sequence': 1},
    {'id': 12, 'name': 'Doing', 'label_th': 'กำลังทำ', 'sequence': 2},
    {'id': 13, 'name': 'Done', 'label_th': 'เสร็จแล้ว', 'is_done': 1, 'sequence': 3, 'color': '#10B981'},
  ]};

  testWidgets('status circle → board statuses → confirm → PUT status_id, row done at once', (tester) async {
    final a = await pumpApp(tester, workPanel(), extra: {'GET /api/boards/3/statuses': statuses, 'PUT /api/boards/3/tasks/1': {'id': 1}});
    // What the server answers once it is saved.
    a.replies['GET /api/entity/case/7/work-tree'] = {
      ...tree,
      'tasks': [
        for (final t in tree['tasks'] as List) (t as Map)['id'] == 1 ? {...t, 'status_id': 13, 'status_is_done': 1} : t,
      ],
    };
    expect(find.text('1/2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-work-status-task-1')));
    await settle(tester, 8);
    expect(find.byKey(const ValueKey('case-work-status-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-work-status-opt-13')));
    await settle(tester, 6);
    await tester.tap(find.byKey(const ValueKey('status-confirm-ok')));
    await settle(tester, 10);
    expect(body(a, 'PUT', '/api/boards/3/tasks/1'), {'status_id': 13});
    expect(find.textContaining('เปลี่ยนสถานะแล้ว'), findsOneWidget);
    // The epic card counts it done now (task + subtask = 2/2).
    expect(find.text('2/2'), findsOneWidget);
  });

  testWidgets('status change refused by the server: the row goes back as it was', (tester) async {
    await pumpApp(tester, workPanel(), extra: {'GET /api/boards/3/statuses': statuses}); // no PUT mocked → 404
    await tester.tap(find.byKey(const ValueKey('case-work-status-task-1')));
    await settle(tester, 8);
    await tester.tap(find.byKey(const ValueKey('case-work-status-opt-13')));
    await settle(tester, 6);
    await tester.tap(find.byKey(const ValueKey('status-confirm-ok')));
    await settle(tester, 10);
    expect(find.textContaining('เปลี่ยนสถานะไม่สำเร็จ'), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);
  });

  testWidgets('swipe right marks done (first done status) with undo', (tester) async {
    final a = await pumpApp(tester, workPanel(), extra: {'GET /api/boards/3/statuses': statuses, 'PUT /api/boards/3/tasks/1': {'id': 1}});
    await tester.drag(find.byKey(const ValueKey('case-work-row-task-1')), const Offset(300, 0));
    await settle(tester, 8);
    await tester.tap(find.byKey(const ValueKey('status-confirm-ok')));
    await settle(tester, 10);
    expect(body(a, 'PUT', '/api/boards/3/tasks/1'), {'status_id': 13});
    expect(find.text('เลิกทำ'), findsOneWidget);
  });

  testWidgets('checklist line: tap ticks it (is_completed) at once', (tester) async {
    final withChecklist = {
      ...tree,
      'tasks': [
        ...(tree['tasks'] as List),
        {'id': 3, 'type': 'checklist', 'parent_id': 1, 'board_id': 3, 'title': '[QA] เช็คน้ำยา', 'is_completed': 0},
      ],
    };
    final a = await pumpApp(tester, workPanel(), extra: {'GET /api/entity/case/7/work-tree': withChecklist, 'PUT /api/boards/3/tasks/3': {'id': 3}});
    // Checklist lines are not counted in the progress.
    expect(find.text('เสร็จ 1/2 · 50%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-work-sub-task-1')));
    await settle(tester, 4);
    await tester.tap(find.byKey(const ValueKey('case-work-row-checklist-3')));
    await settle(tester, 8);
    expect(body(a, 'PUT', '/api/boards/3/tasks/3'), {'is_completed': 1});
    expect(find.text('เสร็จ 1/2 · 50%'), findsOneWidget);
  });

  testWidgets('+ เพิ่มงาน in the epic card → POST with epic_id and case_id', (tester) async {
    final a = await pumpApp(tester, workPanel(), extra: {'GET /api/boards/3/statuses': statuses});
    await tester.tap(find.byKey(const ValueKey('case-work-quick-epic-1')));
    await settle(tester, 4);
    await tester.enterText(find.byKey(const ValueKey('case-work-quick-input-epic-1')), '[QA] ล้างคอยล์');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester, 10);
    final b = body(a, 'POST', '/api/boards/3/tasks');
    expect(b['title'], '[QA] ล้างคอยล์');
    expect(b['epic_id'], 1);
    expect(b['case_id'], 7);
    expect(b['status_id'], 11);
    expect(b['assignee_id'], 2);
  });

  testWidgets('filters: mine / open / overdue (Thai date), empty filter offers ดูทั้งหมด', (tester) async {
    final dated = {
      'epics': tree['epics'],
      'tasks': [
        {'id': 1, 'type': 'task', 'epic_id': 1, 'board_id': 3, 'title': '[QA] เลยกำหนด', 'assignee_id': 2, 'due_date': '2026-12-01'},
        {'id': 4, 'type': 'task', 'epic_id': 1, 'board_id': 3, 'title': '[QA] พรุ่งนี้', 'assignee_id': 5, 'due_date': '2026-12-08', 'priority': 'high'},
        {'id': 5, 'type': 'task', 'epic_id': 1, 'board_id': 3, 'title': '[QA] เสร็จแล้ว', 'assignee_id': 5, 'status_is_done': 1},
      ],
      'progress': {'total': 3, 'done': 1, 'percent': 33},
    };
    await pumpApp(
      tester,
      Scaffold(body: ListView(children: [CaseWorkPanel(caseId: '7', row: caseRow, canEdit: true, now: DateTime.utc(2026, 12, 7, 3))])),
      extra: {'GET /api/entity/case/7/work-tree': dated},
    );
    expect(find.text('เลย 6 วัน'), findsOneWidget);
    expect(find.text('พรุ่งนี้'), findsOneWidget);
    expect(find.byKey(const ValueKey('case-work-urgent-task-4')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('case-work-filter-overdue')));
    await tester.tap(find.byKey(const ValueKey('case-work-filter-overdue')));
    await settle(tester, 4);
    expect(find.byKey(const ValueKey('case-work-row-task-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-work-row-task-4')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('case-work-filter-mine')));
    await tester.tap(find.byKey(const ValueKey('case-work-filter-mine')));
    await settle(tester, 4);
    expect(find.byKey(const ValueKey('case-work-row-task-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-work-row-task-5')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('case-work-filter-open')));
    await tester.tap(find.byKey(const ValueKey('case-work-filter-open')));
    await settle(tester, 4);
    expect(find.byKey(const ValueKey('case-work-row-task-5')), findsNothing);
    expect(find.byKey(const ValueKey('case-work-row-task-4')), findsOneWidget);
  });

  testWidgets('read-only: no create, no quick add, status circles do nothing', (tester) async {
    final a = await pumpApp(tester, Scaffold(body: ListView(children: const [CaseWorkPanel(caseId: '7', row: caseRow, canEdit: false)])), extra: {'GET /api/boards/3/statuses': statuses});
    expect(find.byKey(const ValueKey('case-work-row-task-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-work-create')), findsNothing);
    expect(find.byKey(const ValueKey('case-work-quick-epic-1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('case-work-status-task-1')));
    await settle(tester, 6);
    expect(find.byKey(const ValueKey('case-work-status-sheet')), findsNothing);
    await tester.longPress(find.byKey(const ValueKey('case-work-row-task-1')));
    await settle(tester, 6);
    expect(find.byKey(const ValueKey('case-work-actions')), findsNothing);
    expect(a.callKeys.where((k) => k.startsWith('PUT ')), isEmpty);
  });

  testWidgets('work fails to load: its own error with ลองใหม่, then the cards', (tester) async {
    final status = {'GET /api/entity/case/7/work-tree': 500};
    await pumpApp(tester, workPanel(), status: status);
    expect(find.byKey(const ValueKey('case-work-retry')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-work-create')), findsOneWidget, reason: 'the rest still works');
    status.clear();
    await tester.tap(find.byKey(const ValueKey('case-work-retry')));
    await settle(tester, 8);
    expect(find.byKey(const ValueKey('case-work-row-task-1')), findsOneWidget);
  });

  testWidgets('overview: next tasks, compact customer with เปลี่ยน, no manday card without a contract', (tester) async {
    final a = await pumpApp(
      tester,
      const EntityDetailScreen(module: 'case', row: {'id': 7}),
      extra: {
        'GET /api/entity/account': {'list': [{'id': 4, 'account_name': '[QA] บริษัท เอ'}]},
        'GET /api/entity/contact': {'list': []},
        'GET /api/entity/lead': {'list': []},
        'GET /api/entity/account/4': {'id': 4, 'account_name': '[QA] บริษัท เอ', 'mobile_1st': '0811111111', 'email_1st': 'qa@a.test'},
        'PUT /api/entity/case/7': {'id': 7},
        'POST /api/entity/case/7/relations/account': {'ok': true},
      },
    );
    await tester.scrollUntilVisible(find.byKey(const ValueKey('case-next-tasks')), 300, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const ValueKey('case-next-task-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-next-subtask-2')), findsNothing, reason: 'done work is not next');
    expect(find.byKey(const ValueKey('case-manday')), findsNothing);
    expect(find.byKey(const ValueKey('case-time-log')), findsNothing, reason: 'the full time log is in รายละเอียด');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('case-customer-change')), -300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('case-customer-change')));
    await settle(tester, 12);
    await tester.tap(find.byKey(const ValueKey('customer-hit-account-4')));
    await settle(tester, 14);
    final b = body(a, 'PUT', '/api/entity/case/7');
    expect(b['related_account_id'], 4);
    expect(b['related_lead_id'], isNull);
    expect(b['customer_mobile'], '0811111111');
    expect(body(a, 'POST', '/api/entity/case/7/relations/account'), {'id': 4});
  });

  testWidgets('header: call / e-mail, parent case and child cases; tab badges', (tester) async {
    await pumpApp(
      tester,
      const EntityDetailScreen(module: 'case', row: {'id': 7}),
      extra: {
        'GET /api/entity/case/7': {...caseRow, 'customer_mobile': '081-234-5678', 'customer_email': 'qa@case.test', 'parent_case_id': 3, 'source_system': 'mailbox'},
        'GET /api/entity/case': {'list': [
          {'id': 21, 'case_no': 'CS-21', 'case_name': '[QA] ลูก', 'parent_case_id': 7},
          {'id': 22, 'case_no': 'CS-22', 'case_name': '[QA] ไม่ใช่ลูก', 'parent_case_id': 9},
        ]},
      },
    );
    expect(find.byKey(const ValueKey('case-head-call')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-head-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-head-parent')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-head-mailbox')), findsOneWidget);
    expect(find.text('เคสลูก 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('case-head-children')));
    await settle(tester, 6);
    expect(find.byKey(const ValueKey('case-head-child-21')), findsOneWidget);
    expect(find.byKey(const ValueKey('case-head-child-22')), findsNothing);
  });

  testWidgets('KPI work card opens งาน filtered to ยังไม่เสร็จ', (tester) async {
    await pumpApp(tester, const EntityDetailScreen(module: 'case', row: {'id': 7}));
    await tester.scrollUntilVisible(find.byKey(const ValueKey('case-kpi-open-work')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('case-kpi-open-work')));
    await settle(tester, 10);
    final chip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('case-work-filter-open')));
    expect(chip.selected, isTrue);
  });

  group('no overflow on a phone (360 / 412 px, text ×1.3, light and dark)', () {
    for (final (w, scale, dark) in [(360.0, 1.3, false), (412.0, 1.3, true), (360.0, 1.0, true)]) {
      testWidgets('${w.toInt()} px · ×$scale · ${dark ? 'dark' : 'light'}: overview, work, related', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final dated = {
          ...tree,
          'tasks': [
            for (final t in tree['tasks'] as List) {...(t as Map), 'due_date': '2026-11-30', 'priority': 'highest', 'title': '${t['title']} ชื่องานยาวมากเพื่อทดสอบการตัดบรรทัดบนจอเล็ก'},
            {'id': 6, 'type': 'bug', 'board_id': 3, 'title': '[QA] บั๊กที่ไม่มี Epic และชื่อยาวพอสมควร', 'assignee_id': 5, 'due_date': '2099-01-01'},
          ],
        };
        await pumpApp(
          tester,
          const EntityDetailScreen(module: 'case', row: {'id': 7}),
          size: Size(w, 1400),
          dark: dark,
          extra: {
            'GET /api/entity/case/7': {...caseRow, 'customer_mobile': '0812345678', 'customer_email': 'qa.long.address@example.test', 'parent_case_id': 3, 'source_system': 'mailbox'},
            'GET /api/entity/case/7/work-tree': dated,
            'GET /api/entity/case': {'list': [{'id': 21, 'parent_case_id': 7, 'case_name': '[QA] ลูก'}]},
          },
        );
        expect(tester.takeException(), isNull, reason: 'overview');
        Future<void> goTab(int i) async {
          // Back to the top so the inline tab bar is on screen.
          final list = tester.widget<ListView>(find.byType(ListView).first);
          list.controller?.jumpTo(0);
          await settle(tester, 4);
          // Seven tabs: the bar scrolls sideways on a narrow phone.
          final tab = find.byKey(ValueKey('detail-tab-$i'));
          final bar = find.byType(TabBar).first;
          for (var n = 0; n < 6 && tab.hitTestable().evaluate().isEmpty; n++) {
            await tester.drag(bar, Offset(tester.getCenter(tab).dx > w / 2 ? -120 : 120, 0));
            await settle(tester, 2);
          }
          await tester.tap(tab.hitTestable().first);
          await settle(tester, 10);
        }

        for (final (i, name) in [(2, 'งาน'), (3, 'เกี่ยวข้อง'), (1, 'รายละเอียด')]) {
          await goTab(i);
          expect(tester.takeException(), isNull, reason: name);
        }
        await goTab(2);
        expect(find.byKey(const ValueKey('case-work')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('case-work-sub-task-1')));
        await settle(tester, 4);
        await tester.tap(find.byKey(const ValueKey('case-work-create')));
        await settle(tester, 6);
        expect(tester.takeException(), isNull, reason: 'create sheet');
      });
    }
  });

  group('case commands (เพิ่มเติม)', () {
    Map<String, dynamic> review({bool enabled = true, bool qa = true, bool canQa = true}) => {
          'record': {'module': 'case', 'id': 7, 'no': 'CS-QA-7', 'name': '[QA] แอร์เสีย'},
          'config': {'enabled': enabled, 'qa': {'enabled': qa, 'checklist': []}},
          'can_qa': canQa,
          'items': [],
        };
    final watchers = {
      'list': [
        {'id': 1, 'case_id': 7, 'user_id': 5, 'user_name': '[QA] ช่างบี'},
      ],
      'following': false,
    };

    Future<void> openMore(WidgetTester tester) async {
      await tester.tap(find.text('เพิ่มเติม').last);
      await settle(tester, 10);
    }

    testWidgets('review commands only when reviews are on (QA only for reviewers)', (tester) async {
      await pumpApp(tester, const EntityDetailScreen(module: 'case', row: {'id': 7}), extra: {
        'GET /api/service-review/record/case/7': review(enabled: false, qa: true, canQa: false),
        'GET /api/entity/case/7/watchers': watchers,
      });
      await openMore(tester);
      expect(find.byKey(const ValueKey('dock-more-review-request')), findsNothing);
      expect(find.byKey(const ValueKey('dock-more-review-internal')), findsNothing);
      expect(find.byKey(const ValueKey('dock-more-follow')), findsOneWidget);
      expect(find.byKey(const ValueKey('dock-more-manday')), findsOneWidget);
    });

    testWidgets('reviews on and I am a reviewer: both review commands', (tester) async {
      await pumpApp(tester, const EntityDetailScreen(module: 'case', row: {'id': 7}), extra: {
        'GET /api/service-review/record/case/7': review(),
      });
      await openMore(tester);
      expect(find.byKey(const ValueKey('dock-more-review-request')), findsOneWidget);
      expect(find.byKey(const ValueKey('dock-more-review-internal')), findsOneWidget);
    });

    testWidgets('ติดตามเคส opens a sheet with the followers; follow posts and refreshes', (tester) async {
      final a = await pumpApp(tester, const EntityDetailScreen(module: 'case', row: {'id': 7}), extra: {
        'GET /api/entity/case/7/watchers': watchers,
        'POST /api/entity/case/7/follow': {'ok': true},
      });
      await openMore(tester);
      await tester.tap(find.byKey(const ValueKey('dock-more-follow')));
      await settle(tester, 10);
      expect(find.byKey(const ValueKey('case-follow-sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('case-follow-user-5')), findsOneWidget);
      expect(find.text('ติดตามเคสนี้'), findsOneWidget);
      a.replies['GET /api/entity/case/7/watchers'] = {
        'list': [
          ...(watchers['list'] as List),
          {'id': 2, 'case_id': 7, 'user_id': 2, 'user_name': '[QA] ช่างเอ'},
        ],
        'following': true,
      };
      await tester.tap(find.byKey(const ValueKey('case-follow-toggle')));
      await settle(tester, 10);
      expect(a.calls.where((c) => c.method == 'POST' && c.path == '/api/entity/case/7/follow'), hasLength(1));
      expect(find.byKey(const ValueKey('case-follow-user-2')), findsOneWidget);
      expect(find.text('คุณ'), findsOneWidget);
      expect(find.text('เลิกติดตาม'), findsOneWidget);
    });

    testWidgets('แมนเดย์ opens the contract sheet, with its empty state', (tester) async {
      await pumpApp(tester, const EntityDetailScreen(module: 'case', row: {'id': 7}), extra: {
        'GET /api/entity/case/7/manday-summary': {'case_contracts': []},
        'GET /api/entity/case/7/manday-requests': {'list': []},
      });
      await openMore(tester);
      await tester.tap(find.byKey(const ValueKey('dock-more-manday')));
      await settle(tester, 10);
      expect(find.byKey(const ValueKey('case-manday-sheet')), findsOneWidget);
      expect(find.text('ยังไม่ผูกสัญญาบริการกับเคสนี้'), findsOneWidget);
    });

    testWidgets('แท็ก: chips toggle at once and the sheet stays open', (tester) async {
      final a = await pumpApp(tester, const EntityDetailScreen(module: 'case', row: {'id': 7}), extra: {
        'GET /api/tags': {'list': [
          {'id': 1, 'name': '[QA] ด่วน', 'color': '#E11D48'},
          {'id': 2, 'name': '[QA] VIP'},
        ]},
        'POST /api/entity/case/7/tags': {'ok': true},
      });
      await openMore(tester);
      await tester.tap(find.byKey(const ValueKey('dock-more-tags')));
      await settle(tester, 10);
      expect(find.byKey(const ValueKey('tag-sheet')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tag-chip-1')));
      await settle(tester, 8);
      expect(a.calls.where((c) => c.method == 'POST' && c.path == '/api/entity/case/7/tags'), hasLength(1));
      expect(find.byKey(const ValueKey('tag-sheet')), findsOneWidget);
      expect(tester.widget<FilterChip>(find.byKey(const ValueKey('tag-chip-1'))).selected, isTrue);
      await tester.tap(find.byKey(const ValueKey('tag-done')));
      await settle(tester, 8);
      expect(find.byKey(const ValueKey('tag-sheet')), findsNothing);
    });

    testWidgets('แชร์ลิงก์: a sheet with the link, copy and send', (tester) async {
      await pumpApp(tester, const EntityDetailScreen(module: 'case', row: {'id': 7}));
      await openMore(tester);
      await tester.tap(find.byKey(const ValueKey('dock-more-share')));
      await settle(tester, 8);
      expect(find.byKey(const ValueKey('share-sheet')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const ValueKey('share-url'))).data, endsWith('/modules/case/view/7'));
      await tester.tap(find.byKey(const ValueKey('share-copy')));
      await settle(tester, 4);
      expect(find.text('คัดลอกแล้ว'), findsOneWidget);
    });
  });

}

Future<void> settle(WidgetTester tester, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}
