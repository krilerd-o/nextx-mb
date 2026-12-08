// Manual tools (not part of `flutter test`); they use the same test-only hooks as test/.
// ignore_for_file: invalid_use_of_visible_for_testing_member

// Shots for the Workspace weekly board (a column per day): a board, a card being
// dragged (the "ย้ายไปที่" strip), and All Space.
// SHOTS_DIR=… flutter test test_live/week_board_shots_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/thai_time.dart';
import 'package:nextx_mobile/core/workspace_week.dart';
import 'package:nextx_mobile/screens/workspace/workspace_board_screen.dart';
import 'package:nextx_mobile/screens/workspace/workspace_home_screen.dart';

import 'shots_support.dart';

void main() {
  setUpAll(loadShotFonts);
  final monday = wsMondayOf(thaiNow());
  String day(int i) => wsYmd(DateTime(monday.year, monday.month, monday.day + i));

  final statuses = [
    {'id': 1, 'label_th': 'TO DO', 'sequence': 1, 'is_initial': 1, 'color': '#3B82F6'},
    {'id': 2, 'label_th': 'IN PROGRESS', 'sequence': 2, 'color': '#F97316'},
    {'id': 3, 'label_th': 'DONE', 'sequence': 3, 'is_done': 1, 'color': '#22C55E'},
  ];
  final tasks = [
    {'id': 1, 'item_no': 41, 'title': 'ตรวจรับงาน UAT รอบ 2 กับลูกค้า', 'type': 'task', 'status_id': 3, 'assignee_id': 3, 'start_date': day(0), 'due_date': day(0), 'original_estimate_minutes': 120, 'time_spent_minutes': 90},
    {'id': 2, 'item_no': 42, 'title': 'แก้รายงานยอดขายรายเดือนให้ตรงกับบัญชี', 'type': 'bug', 'status_id': 2, 'assignee_id': 3, 'start_date': day(1), 'due_date': day(2), 'labels': ['Support_Bug']},
    {'id': 3, 'item_no': 43, 'title': 'เตรียมสไลด์ประชุม Product Direction 2027', 'type': 'task', 'status_id': 1, 'assignee_id': 3, 'start_date': day(1), 'due_date': day(3), 'priority': 'high'},
    {'id': 4, 'item_no': 44, 'title': 'ปรับหน้ารายละเอียดเคสบนมือถือ', 'type': 'story', 'status_id': 1, 'assignee_id': 3, 'start_date': day(2), 'due_date': day(4), 'original_estimate_minutes': 240},
    {'id': 5, 'item_no': 45, 'title': 'ทดสอบวิดเจ็ตบน Android', 'type': 'task', 'status_id': 1, 'assignee_id': 3, 'start_date': day(3)},
    {'id': 6, 'item_no': 46, 'title': 'สรุปงานค้างไตรมาส 4', 'type': 'task', 'status_id': 1, 'assignee_id': 3, 'due_date': day(-2)},
    {'id': 7, 'item_no': 47, 'title': 'อัปเดตเอกสาร API สำหรับพาร์ทเนอร์', 'type': 'task', 'status_id': 2, 'assignee_id': 3, 'start_date': day(-6)},
  ];

  // The web's extras: labels, notes, a day mark, time logs.
  final extras = <String, Object?>{
    'GET /api/workspace/weekly': {
      'settings': {'show_weekend': false},
      'labels': [
        {'id': 1, 'name': 'OT', 'color': '#b45309'},
        {'id': 2, 'name': 'งานแทรก', 'color': '#6d28d9'},
      ],
      'notes': [
        {'user_id': 3, 'plan_date': day(1), 'note': 'ช่วงบ่ายประชุมลูกค้า ABC 14:00–15:30'},
      ],
      'item_labels': [
        {'board_id': 1, 'item_kind': 'task', 'item_id': 2, 'label_id': 2},
        {'board_id': 1, 'item_kind': 'task', 'item_id': 3, 'label_id': 1},
        {'board_id': 1, 'item_kind': 'task', 'item_id': 51, 'label_id': 2},
      ],
      'day_types': [
        {'id': 4, 'name': 'ลาป่วย', 'color': '#fdba74'},
        {'id': 5, 'name': 'ลาพักร้อน', 'color': '#fed7aa'},
      ],
      'day_marks': [
        {'user_id': 3, 'plan_date': day(4), 'day_type_id': 5},
      ],
      'item_ranks': [],
    },
    'GET /api/workspace/weekly/worklogs': {
      'logs': [
        {'id': 1, 'task_id': 2, 'board_id': 1, 'user_id': 3, 'time_spent_minutes': 90, 'work_date': day(1), 'item_no': 42, 'title': 'แก้รายงานยอดขายรายเดือนให้ตรงกับบัญชี', 'board_code': 'BABC'},
        {'id': 2, 'task_id': 3, 'board_id': 1, 'user_id': 3, 'time_spent_minutes': 45, 'work_date': day(1), 'item_no': 43, 'title': 'เตรียมสไลด์ประชุม Product Direction 2027', 'board_code': 'BABC'},
        {'id': 3, 'task_id': 1, 'board_id': 1, 'user_id': 3, 'time_spent_minutes': 120, 'work_date': day(0), 'item_no': 41, 'title': 'ตรวจรับงาน UAT รอบ 2 กับลูกค้า', 'board_code': 'BABC'},
      ],
    },
  };

  Map<String, Object?> boardRoutes() => {
        ...extras,
        'GET /api/boards/1/statuses': statuses,
        'GET /api/boards/1/tasks': {'list': tasks},
        'GET /api/boards/1/epics': {'list': []},
        'GET /api/boards/1': {'id': 1, 'code': 'BABC', 'name': 'BABC', 'icon': 'rocket', 'color': '#6366F1'},
        'GET /api/users': {'list': [{'id': 3, 'first_name': 'Krilerd', 'last_name': 'Oit'}]},
        'GET /api/boards/1/sprints': {'list': []},
        'GET /api/boards/1/list-preference': {'default_view': 'weekly'},
        'POST /api/me/recent-boards': {'ok': true},
        'PUT /api/boards/1/tasks/3': {'id': 3},
      };

  Future<void> frames(WidgetTester tester, [int n = 14]) async {
    for (var i = 0; i < n; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  testWidgets('board week', (tester) async {
    for (final dark in [false, true]) {
      final config = await shotConfig(tester, boardRoutes(), size: const Size(400, 860), menuKeys: ['workspace']);
      await tester.pumpWidget(shotApp(const WorkspaceBoardScreen(board: {'id': 1, 'name': 'BABC', 'code': 'BABC'}), config, dark: dark));
      await frames(tester);
      await shot(tester, 'week_board${dark ? '_dark' : ''}');

      // Dragging a card: the "ย้ายไปที่" strip.
      final from = tester.getCenter(find.byKey(const ValueKey('ws-week-card-task-3')));
      final g = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 400));
      await g.moveBy(const Offset(20, 60));
      await frames(tester, 6);
      final chip = find.descendant(of: find.byKey(const ValueKey('ws-week-dock')), matching: find.text('พฤ'));
      final to = tester.getCenter(chip);
      for (var i = 1; i <= 8; i++) {
        await g.moveTo(Offset.lerp(from + const Offset(20, 60), to, i / 8)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await frames(tester, 4);
      await shot(tester, 'week_board_drag${dark ? '_dark' : ''}');
      await g.up();
      await frames(tester, 6);
      await shot(tester, 'week_board_moved${dark ? '_dark' : ''}');

      // A day's note and day mark.
      await tester.tap(find.byKey(ValueKey('ws-week-day-${day(1)}')));
      await frames(tester, 10);
      await shot(tester, 'week_day_sheet${dark ? '_dark' : ''}');
      await tester.tapAt(const Offset(200, 60));
      await frames(tester, 10);

      // Labels of a card (hold still → ป้าย).
      final c = tester.getCenter(find.byKey(const ValueKey('ws-week-card-task-2')));
      final g2 = await tester.startGesture(c);
      await frames(tester, 6);
      await g2.up();
      await frames(tester, 8);
      await tester.tap(find.byKey(const ValueKey('ws-week-labels')));
      await frames(tester, 10);
      await shot(tester, 'week_labels_sheet${dark ? '_dark' : ''}');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 2));
    }
  });

  testWidgets('All Space week', (tester) async {
    final items = [
      {'id': 51, 'item_no': 12, 'board_id': 1, 'board_code': 'BABC', 'board_name': 'BABC', 'title': 'ประชุมสรุปขอบเขตงานเฟส 2', 'item_type': 'task', 'type': 'task', 'assignee_id': 3, 'status_label_th': 'IN PROGRESS', 'start_date': day(1), 'due_date': day(1)},
      {'id': 52, 'item_no': 7, 'board_id': 2, 'board_code': 'CRM', 'board_name': 'CRM', 'title': 'ปิดดีลลูกค้า ABC Trading', 'item_type': 'task', 'type': 'story', 'assignee_id': 3, 'status_label_th': 'TO DO', 'start_date': day(1), 'due_date': day(4)},
      {'id': 53, 'item_no': 9, 'board_id': 3, 'board_code': 'HR', 'board_name': 'HR', 'title': 'อนุมัติใบลาทีมขาย', 'item_type': 'task', 'type': 'task', 'assignee_id': 3, 'status_label_th': 'DONE', 'status_is_done': 1, 'start_date': day(1)},
      {'id': 54, 'item_no': 3, 'board_id': 2, 'board_code': 'CRM', 'board_name': 'CRM', 'title': 'ติดตามใบเสนอราคา Q-2612', 'item_type': 'task', 'type': 'task', 'assignee_id': 3, 'status_label_th': 'TO DO', 'start_date': day(2)},
      {'id': 55, 'item_no': 30, 'board_id': 1, 'board_code': 'BABC', 'board_name': 'BABC', 'title': 'รีวิวสเปก API เชื่อม ERP', 'item_type': 'task', 'type': 'task', 'assignee_id': 3, 'status_label_th': 'TO DO'},
    ];
    for (final dark in [false, true]) {
      final config = await shotConfig(tester, {
        'GET /api/boards': {'list': [{'id': 1, 'name': 'BABC', 'code': 'BABC'}, {'id': 2, 'name': 'CRM', 'code': 'CRM'}, {'id': 3, 'name': 'HR', 'code': 'HR'}]},
        'GET /api/workspace/items': {'list': items},
        'GET /api/me/recent-boards': {'items': []},
        'GET /api/users': {'list': [{'id': 3, 'first_name': 'Krilerd', 'last_name': 'Oit'}]},
        'GET /api/workspace/board-meta': {'statuses': {}},
        ...extras,
      }, size: const Size(400, 860), menuKeys: ['workspace']);
      SharedPreferences.setMockInitialValues({'ws_allspace_view': 'weekly'});
      shotAdapter.onRequest = (o) {
        if (o.path != '/api/workspace/items') return;
        final p = o.queryParameters.map((k, v) => MapEntry(k, '$v'));
        var list = [...items];
        if (p['weekly_part'] == 'week') list = list.where((t) => t['start_date'] != null && '${t['start_date']}'.compareTo(p['week_from']!) >= 0).toList();
        if (p['weekly_part'] == 'remain') list = list.where((t) => t['start_date'] == null).toList();
        shotAdapter.replies['GET /api/workspace/items'] = {'list': list, 'total': list.length};
      };
      await tester.pumpWidget(shotApp(const WorkspaceHomeScreen(), config, dark: dark));
      await frames(tester);
      await tester.tap(find.byKey(const ValueKey('ws-home-tab-items')));
      await frames(tester, 20);
      await shot(tester, 'week_allspace${dark ? '_dark' : ''}');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 2));
    }
  });
}
