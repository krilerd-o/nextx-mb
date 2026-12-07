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

  group('mobile cards (round 2)', () {
    final now = DateTime.utc(2026, 12, 7, 18); // 01:00 on 8 Dec in Bangkok
    final e = [
      {'id': 1, 'title': 'Epic A'},
      {'id': 2, 'title': 'Epic B'},
    ];
    final t = [
      {'id': 10, 'type': 'task', 'epic_id': 1, 'title': 'Late', 'due_date': '2026-12-07', 'assignee_id': 2, 'priority': 'low'},
      {'id': 11, 'type': 'task', 'epic_id': 1, 'title': 'Soon high', 'due_date': '2026-12-09', 'assignee_id': 5, 'priority': 'high'},
      {'id': 12, 'type': 'task', 'epic_id': 1, 'title': 'Soon low', 'due_date': '2026-12-09', 'assignee_id': 5, 'priority': 'low'},
      {'id': 13, 'type': 'task', 'epic_id': 2, 'title': 'No date', 'assignee_id': 5},
      {'id': 14, 'type': 'subtask', 'parent_id': 13, 'title': 'Mine under 13', 'assignee_id': 2, 'status_is_done': 1},
      {'id': 15, 'type': 'subtask', 'parent_id': 13, 'title': 'Open under 13', 'assignee_id': 5},
      {'id': 16, 'type': 'checklist', 'parent_id': 15, 'title': 'Check', 'is_completed': 0},
      {'id': 17, 'type': 'bug', 'title': 'Loose bug', 'status_is_done': 1},
    ];
    final rows = buildCaseWorkRows(e, t);

    test('Thai today and due chip states (late / today / tomorrow / none / done)', () {
      expect(caseWorkToday(now), DateTime.utc(2026, 12, 8));
      expect(caseWorkDue({'due_date': '2026-12-07'}, now: now).kind, 'overdue');
      expect(caseWorkDue({'due_date': '2026-12-07'}, now: now).days, 1);
      expect(caseWorkDue({'due_date': '2026-12-08 00:00:00'}, now: now).kind, 'today');
      expect(caseWorkDue({'end_date': '2026-12-09'}, now: now).kind, 'tomorrow', reason: 'end date when there is no due date');
      expect(caseWorkDue({}, now: now).kind, 'none');
      expect(caseWorkDue({'due_date': '2026-12-01', 'status_is_done': 1}, now: now).kind, 'done');
    });

    test('next tasks: open only, nearest due first, then priority, no date last; no epics / checklists', () {
      expect([for (final r in caseWorkNext(rows, count: 5)) r.id], ['10', '11', '12', '13', '15']);
      expect(caseWorkNext(rows).length, 3);
    });

    test('filters: mine / open / overdue', () {
      bool m(Map<String, dynamic> it, String f) => caseWorkMatches(it, f, me: '2', now: now);
      expect([for (final x in t) if (m(x, 'mine')) x['id']], [10, 14]);
      expect([for (final x in t) if (m(x, 'overdue')) x['id']], [10]);
      expect([for (final x in t) if (m(x, 'open')) x['id']], [10, 11, 12, 13, 15, 16]);
      expect(caseWorkMatches(t[0], 'mine', me: null), isFalse);
    });

    test('groups by epic, then งานอื่น; a filter keeps parents of matching children', () {
      final all = caseWorkGroups(rows);
      expect([for (final g in all) g.key], ['epic-1', 'epic-2', 'other']);
      expect([for (final r in all[0].tasks) r.id], ['10', '11', '12']);
      expect([for (final r in all.last.tasks) r.id], ['17']);
      final mine = caseWorkGroups(rows, filter: 'mine', me: '2', now: now);
      expect([for (final g in mine) g.key], ['epic-1', 'epic-2'], reason: 'task 13 stays for its subtask 14');
      expect([for (final r in mine[1].tasks) r.id], ['13']);
      expect(caseWorkGroups(rows, filter: 'overdue', now: now).single.tasks.single.id, '10');
      expect([for (final g in caseWorkGroups(rows, q: 'epic b')) g.key], ['epic-2'], reason: 'search finds the epic title');
    });

    test('child counts, card progress and open count', () {
      expect(caseWorkChildCount(rows, 'task-13'), (done: 1, total: 2));
      final g = caseWorkGroups(rows)[1];
      expect(caseWorkGroupProgress(rows, g), (done: 1, total: 3), reason: '13 + its 2 subtasks, checklists not counted');
      expect(caseWorkOpenCount(rows), 5);
      expect(caseWorkUrgent({'priority': 'highest'}), isTrue);
      expect(caseWorkUrgent({'priority': 'medium'}), isFalse);
    });
  });
}
