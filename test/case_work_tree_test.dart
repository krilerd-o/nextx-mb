import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/screens/fsm/case_relations_tab.dart';
import 'package:nextx_mobile/screens/fsm/case_sla.dart';
import 'package:nextx_mobile/screens/fsm/case_work_generate_screen.dart';
import 'package:nextx_mobile/screens/fsm/case_work_tree.dart';

void main() {
  final epics = [
    {'id': 1, 'title': '[QA] Epic'},
  ];
  final tasks = [
    {'id': 1, 'type': 'task', 'epic_id': 1, 'title': 'T1'}, // same id as the epic
    {'id': 2, 'type': 'subtask', 'parent_id': 1, 'epic_id': 1, 'title': 'S2'},
    {'id': 3, 'type': 'checklist', 'parent_id': 2, 'title': 'C3'},
    {'id': 4, 'type': 'bug', 'title': 'Root bug'},
    {'id': 5, 'type': 'subtask', 'parent_id': 99, 'title': 'Orphan'},
  ];

  test('four levels, web order and depth; epic and task with the same id stay apart', () {
    final rows = buildCaseWorkRows(epics, tasks);
    expect([for (final r in rows) '${r.key}@${r.depth}'], ['epic-1@0', 'task-1@1', 'subtask-2@2', 'checklist-3@3', 'bug-4@0', 'subtask-5@0']);
    expect(rows.firstWhere((r) => r.key == 'subtask-2').parentKey, 'task-1');
    expect([for (final r in rows) if (r.hasChildren) r.key], ['epic-1', 'task-1', 'subtask-2']);
  });

  test('default fold: subtask / checklist folded, epic / task open', () {
    final rows = buildCaseWorkRows(epics, tasks);
    final open = caseWorkDefaultExpanded(rows);
    expect(open, {'epic-1', 'task-1'});
    expect([for (final r in visibleCaseWorkRows(rows, open)) r.key], ['epic-1', 'task-1', 'subtask-2', 'bug-4', 'subtask-5']);
  });

  test('folding an epic hides every descendant (not only its direct children)', () {
    final rows = buildCaseWorkRows(epics, tasks);
    final visible = visibleCaseWorkRows(rows, {'task-1', 'subtask-2'});
    expect([for (final r in visible) r.key], ['epic-1', 'bug-4', 'subtask-5']);
  });

  test('child type of the "+" button and done state', () {
    expect([caseWorkChildType('epic'), caseWorkChildType('task'), caseWorkChildType('bug'), caseWorkChildType('subtask'), caseWorkChildType('checklist')], ['task', 'subtask', 'subtask', 'checklist', null]);
    expect(caseWorkDone({'type': 'task', 'status_is_done': 1}), isTrue);
    expect(caseWorkDone({'type': 'checklist', 'is_completed': true}), isTrue);
    expect(caseWorkDone({'type': 'task'}), isFalse);
  });

  test('template variables like the web', () {
    final row = {'case_no': 'CS-9', 'case_name': '[QA] แอร์เสีย', 'customer_name': 'คุณเอ'};
    expect(interpolateCaseVars('{{case_no}} · {{case_name}} · {{customer_name}}', row), 'CS-9 · [QA] แอร์เสีย · คุณเอ');
  });

  test('SLA: breached / due soon / on track / closed', () {
    final now = DateTime.utc(2026, 12, 7, 3); // 10:00 Bangkok, Monday
    expect(resolveCaseSla({'case_status': 'กำลังดำเนินการ', 'open_datetime': '2026-12-01 09:00', 'due_datetime': '2026-12-07 09:00'}, now: now).state, 'breached');
    expect(resolveCaseSla({'case_status': 'กำลังดำเนินการ', 'open_datetime': '2026-12-07 09:00', 'due_datetime': '2026-12-07 13:00'}, now: now).state, 'due_soon');
    expect(resolveCaseSla({'case_status': 'เปิดเคส', 'open_datetime': '2026-12-07 09:00', 'due_datetime': '2026-12-14 18:00'}, now: now).state, 'on_track');
    expect(resolveCaseSla({'case_status': 'ปิดเคส', 'due_datetime': '2026-12-01 09:00'}, now: now).state, 'closed');
    expect(resolveCaseSla({'case_status': 'เปิดเคส'}, now: now).state, 'none');
  });

  test('create preset for a related record (buildRelatedCreatePreset)', () {
    final row = {'customer_name': 'สมชาย ใจดี', 'customer_mobile': '0812345678', 'related_account_id': 4, 'case_no': 'CS-1'};
    expect(caseRelatedCreatePreset('contact', row, '7'), {'contact_firstname': 'สมชาย', 'contact_lastname': 'ใจดี', 'mobile_1st': '0812345678', 'account_id': '4'});
    expect(caseRelatedCreatePreset('activity', row, '7')['related_module'], 'case');
    expect(caseRelatedCreatePreset('contract', row, '7')['related_case_id'], '7');
  });
}
