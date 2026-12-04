import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/board_branding.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/thai_time.dart';
import 'package:nextx_mobile/screens/workspace/task_detail_screen.dart';
import 'package:nextx_mobile/screens/workspace/workspace_board_screen.dart';
import 'package:nextx_mobile/screens/workspace/workspace_home_screen.dart';
import 'package:nextx_mobile/screens/workspace/ws_views.dart';
import 'package:nextx_mobile/screens/workspace/ws_detail_parts.dart' show WsReadMore;
import 'package:nextx_mobile/widgets/comments/nx_comment_composer.dart' show debugCommentFilePicker;
import 'dart:typed_data';

import 'support/fake_api.dart';

Map<String, dynamic> _json(RequestOptions o) =>
    o.data is String ? jsonDecode(o.data as String) as Map<String, dynamic> : Map<String, dynamic>.from(o.data as Map);

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

const _session = SessionState(accessToken: 't', userId: '5', businessId: '1', menusLoaded: true, menuKeys: ['workspace']);

Future<void> _settle(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final today = thaiNow();
  final statuses = [
    {'id': 1, 'label_th': 'To do', 'sequence': 1, 'is_initial': 1, 'color': '#64748B'},
    {'id': 2, 'label_th': 'กำลังทำ', 'sequence': 2, 'color': '#6366F1'},
    {'id': 3, 'label_th': 'เสร็จ', 'sequence': 3, 'is_done': 1, 'color': '#10B981'},
  ];
  final tasks = [
    {'id': 11, 'item_no': 1, 'title': '[QA] งานวันนี้', 'type': 'task', 'status_id': 1, 'epic_id': 7, 'assignee_id': 5, 'start_date': _ymd(today), 'due_date': _ymd(today), 'sprint_id': 21, 'original_estimate_minutes': 120},
    {'id': 12, 'item_no': 2, 'title': '[QA] งานใน backlog', 'type': 'bug', 'status_id': 2, 'due_date': _ymd(today.add(const Duration(days: 2))), 'attachments': [{'url': '/uploads/a.png', 'name': 'a.png'}]},
    {'id': 13, 'item_no': 3, 'title': '[QA] งานย่อย', 'type': 'subtask', 'status_id': 3, 'parent_id': 11, 'epic_id': 7},
    {'id': 14, 'item_no': 4, 'title': '[QA] ค้างเก่า', 'type': 'task', 'status_id': 1, 'due_date': _ymd(today.subtract(const Duration(days: 9)))},
  ];
  final epics = [
    {'id': 7, 'item_no': 5, 'title': '[QA] Epic หลัก', 'status_id': 2, 'start_date': _ymd(today.subtract(const Duration(days: 3))), 'end_date': _ymd(today.add(const Duration(days: 10)))},
  ];

  Map<String, Object?> boardRoutes({Map<String, Object?> extra = const {}}) => {
        'GET /api/boards/1/statuses': statuses,
        'GET /api/boards/1/tasks': {'list': tasks},
        'GET /api/boards/1/epics': {'list': epics},
        'GET /api/boards/1': {'id': 1, 'code': 'QAM', 'name': '[QA] Mobile board', 'icon': 'rocket', 'color': '#F59E0B'},
        'GET /api/users': {'list': [{'id': 5, 'first_name': 'QA', 'last_name': 'Tester', 'imagename': 'me.png'}]},
        'GET /api/boards/1/sprints': {
          'list': [
            {'id': 21, 'name': 'Sprint 1', 'state': 'active', 'start_date': _ymd(today), 'end_date': _ymd(today.add(const Duration(days: 13)))},
            {'id': 22, 'name': 'Sprint 2', 'state': 'future'},
          ],
        },
        'GET /api/boards/1/list-preference': {},
        'POST /api/me/recent-boards': {'ok': true},
        'PUT /api/boards/1/tasks/12': {'id': 12},
        ...extra,
      };

  Future<FakeNextxAdapter> pumpBoard(WidgetTester tester, {Map<String, Object?> extra = const {}, bool resetPrefs = true, Map<String, Object> prefs = const {}}) async {
    if (resetPrefs) SharedPreferences.setMockInitialValues(prefs);
    final adapter = FakeNextxAdapter(boardRoutes(extra: extra));
    final config = AppConfig()..debugOverrideSession(_session);
    config.apiClient.debugSetHttpAdapter(adapter);
    tester.view.physicalSize = const Size(430, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: config,
      child: const MaterialApp(home: WorkspaceBoardScreen(board: {'id': 1, 'name': '[QA] Mobile board', 'code': 'QAM'})),
    ));
    await _settle(tester);
    return adapter;
  }

  Future<void> tapView(WidgetTester tester, String id) async {
    final f = find.byKey(ValueKey('ws-view-$id'));
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await _settle(tester, 6);
  }

  group('board icons and covers', () {
    test('icon keys become the web symbols', () {
      expect(boardIconEmoji('rocket'), '🚀');
      expect(boardIconEmoji('chart'), '📊');
      expect(boardIconEmoji('ea:cat'), '🐾');
      expect(boardIconEmoji('🍜'), '🍜');
      expect(boardIconEmoji('custom'), isNull);
      expect(boardIconEmoji(null), isNull);
    });

    test('cover URL uses the API address for upload paths', () {
      String abs(String u) => u.startsWith('http') ? u : 'https://api.test$u';
      expect(boardImageUrl({'image_url': '/uploads/boards/1/c.png'}, abs), 'https://api.test/uploads/boards/1/c.png');
      expect(boardImageUrl({'image_url': ''}, abs), isNull);
    });

    test('web default view names map to app views', () {
      expect(wsViewIdFromWeb('board'), 'kanban');
      expect(wsViewIdFromWeb('gantt'), 'timeline');
      expect(wsViewIdFromWeb('calendar'), 'calendar');
      expect(wsViewIdFromWeb('nonsense'), '');
    });

    test('item span: start → due, falls back to one day', () {
      final s = wsItemSpan({'start_date': '2026-12-01', 'due_date': '2026-12-05'});
      expect((s.start!.day, s.end!.day), (1, 5));
      final one = wsItemSpan({'due_date': '2026-12-03'});
      expect(one.start, one.end);
      expect(wsItemSpan({}).start, isNull);
    });
  });

  group('board views', () {
    testWidgets('tabs switch views; the last one is remembered for the board', (tester) async {
      final a = await pumpBoard(tester);
      expect(a.callKeys, contains('POST /api/me/recent-boards'), reason: 'opening a board feeds "เปิดล่าสุด"');
      expect(find.text('🚀'), findsWidgets, reason: 'board icon key shown like the web');
      for (final v in ['summary', 'tree', 'backlog', 'timeline', 'calendar', 'weekly']) {
        await tapView(tester, v);
        expect(find.byKey(ValueKey('ws-${v == 'calendar' ? 'calendar' : v}')), findsOneWidget, reason: v);
      }
      // Reopen: weekly comes back.
      await tester.pumpWidget(const SizedBox());
      await pumpBoard(tester, resetPrefs: false);
      expect(find.byKey(const ValueKey('ws-weekly')), findsOneWidget);
    });

    testWidgets('no local choice → the web default view of the board', (tester) async {
      await pumpBoard(tester, extra: {'GET /api/boards/1/list-preference': {'default_view': 'calendar'}});
      expect(find.byKey(const ValueKey('ws-calendar')), findsOneWidget);
    });

    testWidgets('summary counts done, overdue and the progress', (tester) async {
      await pumpBoard(tester);
      await tapView(tester, 'summary');
      // 5 items (4 tasks + 1 epic), 1 done.
      expect(find.text('20%'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('ws-sum-overdue')), matching: find.text('1')), findsOneWidget);
    });

    testWidgets('tree: epic → task → sub-task', (tester) async {
      await pumpBoard(tester);
      await tapView(tester, 'tree');
      expect(find.byKey(const ValueKey('ws-tree-epic-e7')), findsOneWidget);
      expect(find.text('[QA] งานย่อย'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ws-tree-fold-t11')));
      await _settle(tester, 4);
      expect(find.text('[QA] งานย่อย'), findsNothing, reason: 'folded under its parent');
    });

    testWidgets('backlog: sprints first, move an item into a sprint', (tester) async {
      final a = await pumpBoard(tester);
      await tapView(tester, 'backlog');
      expect(find.byKey(const ValueKey('ws-backlog-s21')), findsOneWidget);
      expect(find.byKey(const ValueKey('ws-backlog-backlog')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('ws-backlog-s21')), matching: find.text('[QA] งานวันนี้')), findsOneWidget);
      await tester.longPress(find.byKey(const ValueKey('ws-row-t12')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('ws-move-sprint-22')));
      await _settle(tester, 8);
      final put = a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/boards/1/tasks/12');
      expect(_json(put)['sprint_id'], 22);
      expect(find.descendant(of: find.byKey(const ValueKey('ws-backlog-s22')), matching: find.text('[QA] งานใน backlog')), findsOneWidget);
    });

    testWidgets('calendar lists the picked day; weekly shows overdue work', (tester) async {
      await pumpBoard(tester);
      await tapView(tester, 'calendar');
      expect(find.text('[QA] งานวันนี้'), findsOneWidget, reason: 'today is selected');
      await tapView(tester, 'weekly');
      expect(find.byKey(const ValueKey('ws-week-remain')), findsOneWidget);
      expect(find.text('[QA] ค้างเก่า'), findsOneWidget);
    });

    testWidgets('timeline draws a bar per dated item and the today line', (tester) async {
      await pumpBoard(tester);
      await tapView(tester, 'timeline');
      expect(find.byKey(const ValueKey('ws-timeline-today')), findsOneWidget);
      expect(find.byKey(const ValueKey('ws-bar-e7')), findsOneWidget);
      expect(find.byKey(const ValueKey('ws-bar-t11')), findsOneWidget);
      await tester.tap(find.text('เดือน'));
      await _settle(tester, 4);
      expect(find.byKey(const ValueKey('ws-bar-e7')), findsOneWidget);
    });

    testWidgets('hide a tab from the manager', (tester) async {
      await pumpBoard(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('ws-view-manage')));
      await tester.tap(find.byKey(const ValueKey('ws-view-manage')));
      await _settle(tester, 10);
      await tester.tap(find.byKey(const ValueKey('ws-view-show-summary')));
      await _settle(tester, 2);
      await tester.tap(find.byKey(const ValueKey('ws-view-manage-save')));
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('ws-view-summary')), findsNothing);
      expect(find.byKey(const ValueKey('ws-view-tree')), findsOneWidget);
    });
  });

  group('workspace home', () {
    final boards = [
      {'id': 1, 'name': 'Alpha', 'code': 'ALP', 'icon': 'rocket', 'task_count': 4, 'done_count': 1, 'updated_at': '2026-11-01', 'members_preview': [{'id': 5, 'first_name': 'QA', 'imagename': 'me.png'}], 'member_count': 3},
      {'id': 2, 'name': 'Beta', 'code': 'BET', 'task_count': 9, 'done_count': 9, 'updated_at': '2026-11-20', 'image_url': '/uploads/boards/2/cover.png'},
      {'id': 3, 'name': 'Old', 'code': 'OLD', 'archived': true},
    ];
    final items = [
      {'id': 31, 'item_no': 1, 'board_id': 1, 'board_code': 'ALP', 'board_name': 'Alpha', 'title': '[QA] งาน Alpha', 'item_type': 'task', 'type': 'task', 'status_label_th': 'To do', 'due_date': _ymd(today), 'assignee_id': 5, 'assignee_name': 'QA Tester'},
      {'id': 32, 'item_no': 2, 'board_id': 2, 'board_code': 'BET', 'board_name': 'Beta', 'title': '[QA] งาน Beta เสร็จ', 'item_type': 'task', 'type': 'task', 'status_label_th': 'Done', 'status_is_done': 1},
      {'id': 33, 'item_no': 3, 'board_id': 2, 'board_code': 'BET', 'board_name': 'Beta', 'title': '[QA] งาน Beta', 'item_type': 'task', 'type': 'bug', 'status_label_th': 'กำลังทำ', 'start_date': _ymd(today), 'due_date': _ymd(today.add(const Duration(days: 1)))},
    ];

    Future<FakeNextxAdapter> pumpHome(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final adapter = FakeNextxAdapter({
        'GET /api/boards': {'list': boards},
        'GET /api/workspace/items': {'list': items},
        'GET /api/me/recent-boards': {'items': [{'board_id': 2, 'opened_at': '2026-11-20T10:00:00Z'}]},
        'PUT /api/boards/1': {'id': 1, 'archived': true},
        'GET /api/users': {'list': [{'id': 5, 'first_name': 'QA', 'last_name': 'Tester'}, {'id': 6, 'first_name': 'Nok'}]},
        'GET /api/workspace/board-meta': {
          'statuses': {
            '1': [{'id': 11, 'board_id': 1, 'label_th': 'To do', 'sequence': 1}],
            '2': [{'id': 21, 'board_id': 2, 'label_th': 'To do', 'sequence': 1}, {'id': 22, 'board_id': 2, 'label_th': 'Done', 'sequence': 3, 'is_done': 1}],
          },
        },
      });
      // Stand-in for the server's filters on /api/workspace/items.
      adapter.onRequest = (o) {
        if (o.path != '/api/workspace/items') return;
        final p = o.queryParameters.map((k, v) => MapEntry(k, '$v'));
        var list = [...items];
        if (p['exclude_done'] == '1') list = list.where((t) => t['status_is_done'] != 1).toList();
        if (p['progress'] == 'done') list = list.where((t) => t['status_is_done'] == 1).toList();
        if (p['assignee_ids'] != null) list = list.where((t) => p['assignee_ids']!.split(',').contains('${t['assignee_id']}')).toList();
        if (p['board_ids'] != null) list = list.where((t) => p['board_ids']!.split(',').contains('${t['board_id']}')).toList();
        adapter.replies['GET /api/workspace/items'] = {'list': p['count_only'] == '1' ? [] : list, 'total': list.length};
      };
      final config = AppConfig()..debugOverrideSession(_session);
      config.apiClient.debugSetHttpAdapter(adapter);
      tester.view.physicalSize = const Size(430, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: WorkspaceHomeScreen())));
      await _settle(tester);
      return adapter;
    }

    testWidgets('mine tab: recently opened boards; all-boards tab: active / archived, sort, pin', (tester) async {
      final a = await pumpHome(tester);
      expect(find.byKey(const ValueKey('ws-tab-mine')), findsOneWidget);
      expect(find.byKey(const ValueKey('ws-pins-empty')), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget, reason: 'recent board from /api/me/recent-boards');

      await tester.tap(find.byKey(const ValueKey('ws-home-tab-all')));
      await _settle(tester);
      expect(find.byKey(const ValueKey('ws-board-grid')), findsOneWidget);
      expect(find.text('Old'), findsNothing, reason: 'archived boards are in their own chip');
      expect(find.text('🚀'), findsWidgets);
      // Sort by updated: Beta (newer) before Alpha.
      expect(tester.getTopLeft(find.text('Beta')).dy <= tester.getTopLeft(find.text('Alpha')).dy, isTrue);
      expect(tester.getTopLeft(find.text('Beta')).dx < tester.getTopLeft(find.text('Alpha')).dx, isTrue);

      await tester.tap(find.byKey(const ValueKey('ws-boards-archived')));
      await _settle(tester, 4);
      expect(find.text('Old'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ws-boards-active')));
      await _settle(tester, 4);

      // Pin Alpha → it moves first and shows on the Mine tab.
      await tester.longPress(find.byKey(const ValueKey('ws-board-1')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('ws-board-pin')));
      await _settle(tester, 8);
      expect(tester.getTopLeft(find.text('Alpha')).dx < tester.getTopLeft(find.text('Beta')).dx, isTrue, reason: 'pinned first');
      await tester.longPress(find.byKey(const ValueKey('ws-board-1')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('ws-board-archive')));
      await _settle(tester, 8);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/boards/1')), {'archived': true});

      await tester.tap(find.byKey(const ValueKey('ws-home-tab-mine')));
      await _settle(tester);
      expect(find.byKey(const ValueKey('ws-pin-1')), findsOneWidget);
    });

    testWidgets('All Space: open work from every board, calendar view', (tester) async {
      final a = await pumpHome(tester);
      await tester.tap(find.byKey(const ValueKey('ws-home-tab-items')));
      await _settle(tester);
      expect(find.byKey(const ValueKey('ws-allspace-list')), findsOneWidget);
      expect(find.text('[QA] งาน Alpha'), findsOneWidget);
      expect(find.text('[QA] งาน Beta'), findsOneWidget);
      expect(find.text('[QA] งาน Beta เสร็จ'), findsNothing, reason: 'done work is hidden by default');
      final first = a.calls.lastWhere((c) => c.path == '/api/workspace/items').queryParameters;
      expect(first['exclude_done'], '1', reason: 'done work is left out by the server, not after loading 500 rows');
      expect(first['sort_column'], 'updated_at');
      await tester.ensureVisible(find.byKey(const ValueKey('ws-view-kanban')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ws-view-kanban')));
      await _settle(tester, 6);
      expect(find.byKey(const ValueKey('ws-allspace-columns')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('ws-view-calendar')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ws-view-calendar')));
      await _settle(tester, 6);
      expect(find.byKey(const ValueKey('ws-calendar')), findsOneWidget);
      expect(find.text('[QA] งาน Alpha'), findsOneWidget, reason: 'due today');
    });
    testWidgets('งานทุกบอร์ด filter sheet: people by name, live count, filters on the server', (tester) async {
      final a = await pumpHome(tester);
      expect(find.text('งานทุกบอร์ด'), findsOneWidget, reason: 'All Space has a Thai name');
      await tester.tap(find.byKey(const ValueKey('ws-home-tab-items')));
      await _settle(tester);
      await tester.tap(find.byTooltip('ตัวกรอง').first);
      await _settle(tester, 10);
      expect(find.byKey(const ValueKey('wsf-done')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('wsf-field-assignee')));
      await _settle(tester, 10);
      expect(find.text('QA Tester (ฉัน)'), findsOneWidget, reason: 'names, not #5');
      expect(find.text('#5'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('wsf-opt-6')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wsf-pick-done')));
      await _settle(tester, 10);
      expect(find.text('Nok'), findsOneWidget, reason: 'field summary');
      // Live count from the server (count_only).
      expect(a.calls.any((c) => c.path == '/api/workspace/items' && c.queryParameters['count_only'] == '1' && c.queryParameters['assignee_ids'] == '6'), isTrue);
      await tester.tap(find.byKey(const ValueKey('wsf-due-overdue')));
      await _settle(tester, 6);
      await tester.tap(find.byKey(const ValueKey('wsf-apply')));
      await _settle(tester, 10);
      final q = a.calls.lastWhere((c) => c.path == '/api/workspace/items' && c.queryParameters['count_only'] == null).queryParameters;
      expect(q['assignee_ids'], '6');
      expect(q['overdue'], '1');
      expect(q['exclude_done'], '1');
      expect(find.text('[QA] งาน Alpha'), findsNothing, reason: 'Alpha belongs to QA Tester, not Nok');
    });

    testWidgets('pinned boards: drag to reorder on the Mine tab', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpHome(tester);
      // Pin Alpha, then Beta (newest pin first → Beta, Alpha).
      await tester.tap(find.byKey(const ValueKey('ws-home-tab-all')));
      await _settle(tester);
      for (final id in [1, 2]) {
        await tester.longPress(find.byKey(ValueKey('ws-board-$id')));
        await _settle(tester, 8);
        await tester.tap(find.byKey(const ValueKey('ws-board-pin')));
        await _settle(tester, 8);
      }
      await tester.tap(find.byKey(const ValueKey('ws-home-tab-mine')));
      await _settle(tester);
      expect(tester.getTopLeft(find.byKey(const ValueKey('ws-pin-2'))).dx < tester.getTopLeft(find.byKey(const ValueKey('ws-pin-1'))).dx, isTrue);
      // Hold Beta and drag it past Alpha.
      final g = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('ws-pin-2'))));
      await tester.pump(const Duration(milliseconds: 700));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(25, 0));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await g.up();
      await _settle(tester, 20);
      expect(tester.getTopLeft(find.byKey(const ValueKey('ws-pin-1'))).dx < tester.getTopLeft(find.byKey(const ValueKey('ws-pin-2'))).dx, isTrue);
      final p = await SharedPreferences.getInstance();
      final key = p.getKeys().firstWhere((k) => k.startsWith('ws_board_pins_'));
      expect(p.getString(key), '["1","2"]');
    });
  });

  group('time log like the web', () {
    final task = {
      'id': 1,
      'board_id': 1,
      'board_code': 'QAM',
      'item_no': 1,
      'title': '[QA] Task A',
      'type': 'task',
      'status_id': 1,
      'assignee_id': 5,
      'original_estimate_minutes': 240,
      'time_spent_minutes': 60,
    };

    Future<FakeNextxAdapter> pumpTask(WidgetTester tester, {List<Map<String, dynamic>> worklogs = const []}) async {
      SharedPreferences.setMockInitialValues({});
      final adapter = FakeNextxAdapter({
        'GET /api/boards/1/tasks': {'list': [task]},
        'GET /api/boards/1/statuses': statuses,
        'GET /api/boards/1/epics': {'list': []},
        'GET /api/users': {'list': [{'id': 5, 'first_name': 'QA', 'last_name': 'Tester', 'imagename': 'me.png'}]},
        'GET /api/boards/1/items/task/1/watchers': {'list': []},
        'GET /api/boards/1/items/task/1/links': {'list': []},
        'GET /api/boards/1/items/task/1/smart-checklist': {'items': []},
        'GET /api/boards/1/tasks/1/comments': {'list': []},
        'GET /api/boards/1/tasks/1/worklogs': {'list': worklogs},
        'GET /api/boards/1/activity': {'list': []},
        'PUT /api/boards/1/tasks/1': {'id': 1, 'status_id': 2},
        'POST /api/boards/1/tasks/1/worklogs': {'list': [], 'time_spent_minutes': 150},
        'PUT /api/boards/1/tasks/1/worklogs/4': {'id': 4},
        'POST /api/boards/1/tasks/1/comments': {'id': '10'},
      });
      final config = AppConfig()..debugOverrideSession(_session);
      config.apiClient.debugSetHttpAdapter(adapter);
      tester.view.physicalSize = const Size(430, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(home: TaskDetailScreen(task: task))));
      await _settle(tester);
      return adapter;
    }

    testWidgets('status after logging + description comment, in the web order', (tester) async {
      final a = await pumpTask(tester);
      await tester.tap(find.byKey(const ValueKey('ws-log-time')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ws-log-summary')), findsOneWidget);
      expect(find.textContaining('เริ่ม: ตอนนี้ · คงเหลือ 3h'), findsOneWidget, reason: 'folded line: remaining = estimate 4h − logged 1h');
      await tester.enterText(find.byKey(const ValueKey('ws-log-spent')), '1h 30m');
      await tester.pump();
      expect(find.textContaining('เริ่ม: ตอนนี้ · คงเหลือ 1h 30m'), findsOneWidget, reason: 'worked out from the time spent');
      expect(find.text('รวมแล้ว 2h 30m / ประมาณ 4h'), findsOneWidget);
      // Status: tap a colour pill directly.
      await tester.ensureVisible(find.byKey(const ValueKey('ws-log-status-2')));
      await tester.tap(find.byKey(const ValueKey('ws-log-status-2')));
      await tester.pump();
      // Started / remaining are folded away until asked for.
      expect(find.byKey(const ValueKey('ws-log-now')), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('ws-log-more')));
      await tester.tap(find.byKey(const ValueKey('ws-log-more')));
      await tester.pumpAndSettle();
      expect(find.text('อัตโนมัติ'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ws-log-now')));
      await tester.enterText(find.byKey(const ValueKey('ws-log-comment-input')), 'แก้หน้า login เสร็จแล้ว');
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('ws-log-save')));
      await tester.tap(find.byKey(const ValueKey('ws-log-save')));
      await _settle(tester, 20);
      final keys = a.callKeys.where((k) => k.startsWith('POST') || k.startsWith('PUT')).toList();
      final iw = keys.indexOf('POST /api/boards/1/tasks/1/worklogs');
      final ip = keys.indexOf('PUT /api/boards/1/tasks/1');
      final ic = keys.indexOf('POST /api/boards/1/tasks/1/comments');
      expect(iw >= 0 && ip > iw && ic > ip, isTrue, reason: 'worklog → status → comment: $keys');
      final w = _json(a.calls.firstWhere((c) => c.method == 'POST' && c.path == '/api/boards/1/tasks/1/worklogs'));
      expect(w['time_spent_minutes'], 90);
      expect(w['time_remaining_minutes'], 90, reason: '3h − 1h30m');
      expect(w['work_description'], 'แก้หน้า login เสร็จแล้ว');
      expect(_json(a.calls.firstWhere((c) => c.method == 'PUT' && c.path == '/api/boards/1/tasks/1'))['status_id'], 2);
      expect('${_json(a.calls.firstWhere((c) => c.method == 'POST' && c.path == '/api/boards/1/tasks/1/comments'))['body']}', contains('แก้หน้า login'));
    });

    testWidgets('task page: big stopwatch + log-time bar at the bottom, long description folds', (tester) async {
      final long = List.generate(20, (i) => '<p>บรรทัดที่ ${i + 1} ของคำอธิบาย</p>').join() + '<p><img src="/uploads/boards/1/shot.png"></p>';
      SharedPreferences.setMockInitialValues({});
      final adapter = FakeNextxAdapter({
        'GET /api/boards/1/tasks': {'list': [{...task, 'description': long}]},
        'GET /api/boards/1/statuses': statuses,
        'GET /api/boards/1/epics': {'list': []},
        'GET /api/users': {'list': []},
        'GET /api/boards/1/items/task/1/watchers': {'list': []},
        'GET /api/boards/1/items/task/1/links': {'list': []},
        'GET /api/boards/1/items/task/1/smart-checklist': {'items': []},
        'GET /api/boards/1/tasks/1/comments': {'list': []},
        'GET /api/boards/1/tasks/1/worklogs': {'list': []},
        'GET /api/boards/1/activity': {'list': []},
      });
      final config = AppConfig()..debugOverrideSession(_session);
      config.apiClient.debugSetHttpAdapter(adapter);
      tester.view.physicalSize = const Size(430, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(home: TaskDetailScreen(task: task))));
      await _settle(tester, 20);
      // Bottom bar with two big buttons.
      expect(find.byKey(const ValueKey('ws-time-bar')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('ws-time-bar')), matching: find.text('เริ่มจับเวลา')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('ws-time-bar')), matching: find.byKey(const ValueKey('ws-log-time'))), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ws-timer')));
      await _settle(tester, 4);
      expect(find.textContaining('หยุด'), findsWidgets, reason: 'running stopwatch turns into a red stop button with the clock');
      // Description folded to ~6 lines; "แสดงเพิ่มเติม" opens it, "ย่อ" folds it again.
      expect(find.text('บรรทัดที่ 1 ของคำอธิบาย'), findsOneWidget);
      final rm = find.byKey(const ValueKey('ws-read-more'));
      expect(rm, findsOneWidget);
      expect(find.text('แสดงเพิ่มเติม'), findsOneWidget);
      final foldedH = tester.getSize(find.ancestor(of: find.text('บรรทัดที่ 1 ของคำอธิบาย'), matching: find.byType(WsReadMore))).height;
      await tester.ensureVisible(rm);
      await tester.tap(rm);
      await _settle(tester, 10);
      expect(find.text('ย่อ'), findsOneWidget);
      final openH = tester.getSize(find.byType(WsReadMore)).height;
      expect(openH > foldedH * 2, isTrue);
      expect(find.byKey(const ValueKey('html-img-https://moainext.moai-crm.com/uploads/boards/1/shot.png')), findsOneWidget, reason: 'picture in the description is drawn');
    });

    testWidgets('no status change and no text → only the worklog', (tester) async {
      final a = await pumpTask(tester);
      await tester.tap(find.byKey(const ValueKey('ws-log-time')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('ws-log-spent')), '30m');
      await tester.ensureVisible(find.byKey(const ValueKey('ws-log-save')));
      await tester.tap(find.byKey(const ValueKey('ws-log-save')));
      await _settle(tester, 20);
      expect(a.callKeys, contains('POST /api/boards/1/tasks/1/worklogs'));
      expect(a.callKeys, isNot(contains('PUT /api/boards/1/tasks/1')));
      expect(a.callKeys, isNot(contains('POST /api/boards/1/tasks/1/comments')));
    });

    testWidgets('edit a worklog and update its comment too', (tester) async {
      final a = await pumpTask(tester, worklogs: [
        {'id': 4, 'user_id': 5, 'time_spent_minutes': 60, 'work_description': 'เดิม', 'created_at': '2026-11-07T03:00:00Z', 'can_manage': true, 'comment_id': 77},
      ]);
      await tester.ensureVisible(find.text('ลงเวลา 1'));
      await tester.tap(find.text('ลงเวลา 1'));
      await _settle(tester, 8);
      await tester.ensureVisible(find.byKey(const ValueKey('ws-log-edit-4')));
      await tester.tap(find.byKey(const ValueKey('ws-log-edit-4')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ws-log-status-2')), findsNothing, reason: 'like the web, no status when editing');
      await tester.enterText(find.byKey(const ValueKey('ws-log-desc')), 'แก้ไขแล้ว');
      await tester.ensureVisible(find.byKey(const ValueKey('ws-log-update-comment')));
      expect(tester.widget<CheckboxListTile>(find.byKey(const ValueKey('ws-log-update-comment'))).value, isTrue);
      await tester.ensureVisible(find.byKey(const ValueKey('ws-log-save')));
      await tester.tap(find.byKey(const ValueKey('ws-log-save')));
      await _settle(tester, 20);
      final b = _json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/boards/1/tasks/1/worklogs/4'));
      expect(b['update_comment'], true);
      expect(b['work_description'], 'แก้ไขแล้ว');
    });
  });

  group('board look & polish', () {
    testWidgets('board page: no cover banner, status stripe on cards, cover & icon from the menu', (tester) async {
      final a = await pumpBoard(tester, extra: {
        'GET /api/boards/1': {'id': 1, 'code': 'QAM', 'name': '[QA] Mobile board', 'icon': 'rocket', 'color': '#F59E0B', 'image_url': '/uploads/boards/1/cover.png'},
        'POST /api/boards/upload-cover': {'url': '/uploads/boards/covers/new.png'},
        'PUT /api/boards/1': {'id': 1},
      });
      // No cover banner on the board page — the work starts right under the header.
      expect(find.byKey(const ValueKey('ws-board-cover-strip')), findsNothing);
      await tapView(tester, 'kanban');
      expect(find.byKey(const ValueKey('ws-card-stripe')), findsWidgets);

      debugCommentFilePicker = (_) async => [(name: 'cover.jpg', bytes: Uint8List.fromList(List.filled(64, 1)), mime: 'image/jpeg')];
      addTearDown(() => debugCommentFilePicker = null);
      await tester.tap(find.byTooltip('เพิ่มเติม').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('รูปปกและไอคอน'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ws-look-gallery')));
      await _settle(tester, 4);
      await tester.ensureVisible(find.byKey(const ValueKey('ws-look-icon-star')));
      await tester.tap(find.byKey(const ValueKey('ws-look-icon-star')));
      await tester.ensureVisible(find.byKey(const ValueKey('ws-look-color-#10B981')));
      await tester.tap(find.byKey(const ValueKey('ws-look-color-#10B981')));
      await tester.ensureVisible(find.byKey(const ValueKey('ws-look-save')));
      await tester.tap(find.byKey(const ValueKey('ws-look-save')));
      await _settle(tester, 20);
      final keys = a.callKeys;
      expect(keys.indexOf('POST /api/boards/upload-cover') < keys.indexOf('PUT /api/boards/1'), isTrue);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/boards/1')), {
        'image_url': '/uploads/boards/covers/new.png',
        'icon': 'star',
        'color': '#10B981',
      });
      expect(find.text('บันทึกรูปปกและไอคอนแล้ว'), findsOneWidget);
    });
  });
}
