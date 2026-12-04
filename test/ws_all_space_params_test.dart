import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/screens/workspace/ws_all_space_filter.dart';
import 'package:nextx_mobile/widgets/nx_list_toolbar.dart';

void main() {
  test('default: not done, newest first', () {
    final p = wsAllSpaceParams(const NxListQuery(), me: '5');
    expect(p['exclude_done'], '1');
    expect(p['sort_column'], 'updated_at');
    expect(p['sort_dir'], 'desc');
    expect(p.containsKey('assignee_ids'), isFalse);
  });

  test('filters map to the web params', () {
    final st = [WsStatusChoice('To do', const Color(0xFF000000))..ids.addAll({'11', '21'}), WsStatusChoice('Done', const Color(0xFF000000), done: true)..ids.add('22')];
    final q = NxListQuery(q: ' bug ', sort: 'due', filters: {
      WsF.done: {'only_done'},
      WsF.board: {'1', '2'},
      WsF.status: {'to do'},
      WsF.type: {'bug'},
      WsF.assignee: {'none'},
      WsF.scope: {'mine'},
      WsF.priority: {'high'},
      WsF.due: {'today'},
    });
    final p = wsAllSpaceParams(q, me: '5', statuses: st, today: DateTime(2026, 12, 5));
    expect(p['q'], 'bug');
    expect(p['progress'], 'done');
    expect(p.containsKey('exclude_done'), isFalse);
    expect(p['board_ids'], '1,2');
    expect(p['status_ids']!.split(',').toSet(), {'11', '21'});
    expect(p['type'], 'bug');
    expect(p['assignee_ids']!.split(',').toSet(), {'none', '5'});
    expect(p['priorities'], 'high');
    expect((p['due_from'], p['due_to']), ('2026-12-05', '2026-12-05'));
    expect((p['sort_column'], p['sort_dir']), ('due_date', 'asc'));
  });

  test('due choices and with_done', () {
    NxListQuery due(String v) => NxListQuery(filters: {WsF.due: {v}, WsF.done: {'with_done'}});
    expect(wsAllSpaceParams(due('overdue'), me: '')['overdue'], '1');
    expect(wsAllSpaceParams(due('week'), me: '')['due_soon'], '1');
    expect(wsAllSpaceParams(due('none'), me: '')['due_empty'], '1');
    expect(wsAllSpaceParams(due('none'), me: '').containsKey('exclude_done'), isFalse);
  });

  test('statuses merge by name across boards, open first', () {
    final m = WsAllSpaceFilterData.mergeStatuses({
      '1': [{'id': 1, 'label_th': 'เสร็จ', 'is_done': 1, 'sequence': 9}, {'id': 2, 'label_th': 'To do', 'sequence': 1}],
      '2': [{'id': 3, 'label_th': 'To Do', 'sequence': 1}],
    });
    expect(m.map((s) => s.label), ['To do', 'เสร็จ']);
    expect(m.first.ids, {'2', '3'});
  });
}
