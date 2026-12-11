// Manual tools (not part of `flutter test`); they use the same test-only hooks as test/.
// ignore_for_file: invalid_use_of_visible_for_testing_member

// Shots for mb_fixed_issue_1: home "today" card (next appointment time), task
// detail scrolled back up from the bottom, default font Bai Jamjuree.
// SHOTS_DIR=… flutter test test_live/fix_issue1_shots_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/home_layout.dart';
import 'package:nextx_mobile/core/thai_time.dart';
import 'package:nextx_mobile/screens/dashboard/mobile_dashboard_screen.dart';
import 'package:nextx_mobile/screens/workspace/task_detail_screen.dart';

import 'shots_support.dart';

void main() {
  setUpAll(loadShotFonts);

  testWidgets('home today card', (tester) async {
    final day = thaiNow();
    String two(int n) => n.toString().padLeft(2, '0');
    // A fake `Z`, as the server sends it: the wall clock is 23:00 (was shown as 06:00 next day / +7).
    final raw = '${day.year}-${two(day.month)}-${two(day.day)}T23:00:00.000Z';
    for (final dark in [false, true]) {
      final config = await shotConfig(tester, {
        'GET /api/dashboard/home-summary': {
          'stats': {},
          'upcoming': [
            {'id': 5, 'subject': 'Product Direction 2027', 'date_start': raw, 'date_end': raw},
          ],
        },
        'GET /api/hr/attendance/summary': {
          'summary': {'clock_in_at': '${day.year}-${two(day.month)}-${two(day.day)} 01:30:00'},
        },
      }, size: const Size(400, 1100), menuKeys: ['calendar', 'attendance', 'workspace']);
      await tester.runAsync(() => HomeLayout.instance.load(config.businessScope, legacyScope: config.prefsScope, force: true));
      await tester.pumpWidget(shotApp(const Scaffold(body: MobileDashboardScreen()), config, dark: dark));
      for (var i = 0; i < 14; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 80));
      }
      await shot(tester, 'fix1_home_today${dark ? '_dark' : ''}');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 2));
    }
  });

  testWidgets('task detail scrolled back up from the bottom', (tester) async {
    final para = '<p>--- ข้อมูลรับเรื่อง / Case intake --- หมายเลข: CASE69-120013 หัวข้อ: UAT &gt; รบกวนปรับสอบถาม/ปรับแก้ไข Issue ทั้ง 14 ข้อดังนี้</p>';
    final task = {
      'id': 1, 'board_id': 1, 'board_code': 'BABC', 'board_name': 'BABC', 'item_no': 63, 'type': 'task', 'status_id': 1,
      'title': 'CASE69-120013 UAT > รบกวนปรับสอบถาม/ปรับแก้ไข Issue ทั้ง 14 ข้อดังนี้',
      'description': List.filled(10, para).join(), 'priority': 'medium', 'assignee_id': 5, 'reporter_id': 5,
      'start_date': '2026-12-01', 'due_date': '2026-12-08', 'labels': ['Support_Bug'], 'original_estimate_minutes': 1,
    };
    for (final dark in [false, true]) {
      final config = await shotConfig(tester, {
        'GET /api/boards/1/tasks': {
          'list': [
            task,
            {'id': 64, 'item_no': 64, 'title': 'SP : CASE69-120013 UAT > รบกวนปรับสอบถาม/ปรับแก้ไข', 'type': 'subtask', 'parent_id': 1, 'status_id': 1, 'assignee_id': 5, 'due_date': '2026-12-08'},
            {'id': 65, 'item_no': 65, 'title': 'SA : CASE69-120013 UAT > รบกวนปรับสอบถาม/ปรับแก้ไข', 'type': 'subtask', 'parent_id': 1, 'status_id': 1, 'assignee_id': 5, 'due_date': '2026-12-04'},
          ],
        },
        'GET /api/boards/1/statuses': [
          {'id': 1, 'label_th': 'TO DO', 'sequence': 1, 'is_initial': 1, 'color': '#3B82F6'},
          {'id': 2, 'label_th': 'IN PROGRESS', 'sequence': 2, 'color': '#F97316'},
          {'id': 3, 'label_th': 'DONE', 'sequence': 3, 'is_done': 1, 'color': '#22C55E'},
        ],
        'GET /api/boards/1/epics': {'list': []},
        'GET /api/users': {
          'list': [
            {'id': 5, 'first_name': 'Krilerd', 'last_name': 'Oit'},
          ],
        },
        'GET /api/boards/1/items/task/1/watchers': {'list': []},
        'GET /api/boards/1/items/task/1/links': {'list': []},
        'GET /api/boards/1/items/task/1/smart-checklist': {'items': []},
        'GET /api/boards/1/tasks/1/comments': {'list': []},
        'GET /api/boards/1/tasks/1/worklogs': {'list': []},
        'GET /api/boards/1/activity': {'list': []},
      }, size: const Size(400, 860), menuKeys: ['workspace']);
      await tester.pumpWidget(shotApp(TaskDetailScreen(task: task), config, dark: dark));
      await settleFrames(tester, 14, 60);
      final list = find.byKey(const ValueKey('ws-task-scroll'));
      final pos = tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position;
      pos.jumpTo(pos.maxScrollExtent);
      await settleFrames(tester, 6, 60);
      // Back up by finger, as in the report.
      for (var i = 0; i < 5; i++) {
        await tester.drag(list, const Offset(0, 140));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settleFrames(tester, 12, 60);
      await shot(tester, 'fix1_task_up${dark ? '_dark' : ''}');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 2));
    }
  });
}
