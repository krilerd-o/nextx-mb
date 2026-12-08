import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/workspace_models.dart';
import 'package:nextx_mobile/core/workspace_week.dart';

void main() {
  test('Monday of the week (across a month and a year)', () {
    expect(wsMondayOf(DateTime(2026, 12, 8)), DateTime(2026, 12, 7));
    expect(wsMondayOf(DateTime(2026, 12, 7)), DateTime(2026, 12, 7));
    expect(wsMondayOf(DateTime(2026, 12, 13)), DateTime(2026, 12, 7), reason: 'Sunday ends the week');
    expect(wsMondayOf(DateTime(2027, 1, 2)), DateTime(2026, 12, 28));
    expect(wsMondayOf(DateTime(2026, 3, 1)), DateTime(2026, 2, 23));
  });

  group('placement: a card sits on its Start Date only', () {
    const from = '2026-12-07';
    const to = '2026-12-13';
    String? at(Map<String, dynamic> it, {bool done = false}) => wsWeekPlacement(it, from: from, to: to, done: done);

    test('start in the week → that day (due / end do not move it)', () {
      expect(at({'start_date': '2026-12-09', 'due_date': '2026-12-20'}), '2026-12-09');
      expect(at({'start_date': '2026-12-09T00:00:00.000Z'}), '2026-12-09', reason: 'a stored date with a fake Z');
      expect(at({'start_date': '2026-12-13'}), '2026-12-13');
    });
    test('no start, or before the week, not done → Remain', () {
      expect(at({'due_date': '2026-12-09'}), kWsRemain);
      expect(at({'start_date': '2026-11-01'}), kWsRemain);
    });
    test('done in the past, or a future week → not on screen', () {
      expect(at({'start_date': '2026-11-01'}, done: true), isNull);
      expect(at({}, done: true), isNull);
      expect(at({'start_date': '2026-12-14'}), isNull);
      expect(at({'start_date': '2026-12-08'}, done: true), '2026-12-08', reason: 'done this week stays on its day');
    });
  });

  group('what a drop saves', () {
    test('a day: Start Date; End follows only when it would end before the start', () {
      expect(wsReschedulePatch({'start_date': '2026-12-08', 'end_date': '2026-12-20'}, '2026-12-10'), {'start_date': '2026-12-10'});
      expect(wsReschedulePatch({'start_date': '2026-12-08', 'end_date': '2026-12-09'}, '2026-12-11'), {'start_date': '2026-12-11', 'end_date': '2026-12-11'});
      expect(wsReschedulePatch({}, '2026-12-11'), {'start_date': '2026-12-11'});
    });
    test('same day, or Remain without a start → nothing', () {
      expect(wsReschedulePatch({'start_date': '2026-12-08'}, '2026-12-08'), isNull);
      expect(wsReschedulePatch({'due_date': '2026-12-08'}, null), isNull);
    });
    test('Remain clears the Start Date', () {
      expect(wsReschedulePatch({'start_date': '2026-12-08', 'end_date': '2026-12-09'}, null), {'start_date': null});
    });
  });

  test('checklist rows and cancelled work are hidden', () {
    final st = {
      '1': WsStatus({'id': 1, 'label_th': 'To do'}),
      '9': WsStatus({'id': 9, 'label_th': 'ยกเลิก'}),
    };
    expect(wsWeekHidden({'type': 'checklist', 'status_id': 1}, st), isTrue);
    expect(wsWeekHidden({'type': 'task', 'status_id': 9}, st), isTrue);
    expect(wsWeekHidden({'type': 'task', 'status_id': 1}, st), isFalse);
    expect(wsWeekHidden({'status_label_th': 'ยกเลิกแล้ว'}, const {}), isTrue, reason: 'cross-board rows');
  });

  group('web extras', () {
    test('bundle: notes, marks, labels, ranks, colours, weekend', () {
      final x = WsWeekExtras.fromJson({
        'settings': {'show_weekend': false, 'day_colors': {'mon': '#fef3c7', 'remain': 'bad'}},
        'labels': [{'id': 1, 'name': 'OT', 'color': '#b45309'}],
        'day_types': [{'id': 4, 'name': 'ลาป่วย', 'color': '#fdba74'}],
        'notes': [{'user_id': 5, 'plan_date': '2026-12-08T00:00:00.000Z', 'note': 'x'}, {'user_id': 5, 'plan_date': '2026-12-09', 'note': '  '}],
        'day_marks': [{'user_id': 5, 'plan_date': '2026-12-10', 'day_type_id': 4}],
        'item_labels': [{'board_id': 1, 'item_kind': 'task', 'item_id': 11, 'label_id': 1}],
        'item_ranks': [{'user_id': 5, 'bucket': 'remain', 'board_id': 1, 'item_kind': 'epic', 'item_id': 7, 'sort_order': 2}],
      });
      expect(x.showWeekend, false);
      expect(x.dayColors, {'mon': 0xFFFEF3C7});
      expect(x.label('1')!.color, 0xFFB45309);
      expect(x.dayType('4')!.name, 'ลาป่วย');
      expect(x.notes, {'5:2026-12-08': 'x'});
      expect(x.marks, {'5:2026-12-10': '4'});
      expect(x.itemLabels['1:task:11'], ['1']);
      expect(x.ranks['1:epic:7'], (user: '5', bucket: 'remain', order: 2));
      expect(WsWeekExtras.fromJson(const {}).showWeekend, isNull);
      expect(wsHexOf(0xFFB45309), '#b45309');
    });

    test('order: placed by hand (for the card\'s person and this day) first, then newest', () {
      Map<String, dynamic> t(int id, int no, {int? who, String? upd}) => {'id': id, 'item_no': no, 'board_id': 1, 'assignee_id': who, 'updated_at': upd};
      final items = [t(1, 1, who: 5), t(2, 2, who: 5), t(3, 3, who: 6), t(4, 4)];
      final ranks = <String, WsWeekRank>{
        '1:task:1': (user: '5', bucket: '2026-12-08', order: 0),
        '1:task:3': (user: '5', bucket: '2026-12-08', order: 1), // another person's place: ignored
        '1:task:4': (user: '0', bucket: '2026-12-09', order: 0), // another day: ignored
      };
      expect([for (final i in wsWeekOrder(items, '2026-12-08', ranks)) i['id']], [1, 4, 3, 2]);
      final remain = [t(1, 1, upd: '2026-12-01'), t(2, 2, upd: '2026-12-05'), t(3, 3, upd: '2026-12-01')];
      expect([for (final i in wsWeekOrder(remain, kWsRemain, const {})) i['id']], [2, 3, 1]);
      // Board items carry no board_id: the board on screen is used.
      expect(wsWeekItemKey({'id': 9, '_kind': 'epic'}, '3'), '3:epic:9');
      final groups = wsWeekRankGroups([t(1, 1, who: 5), t(4, 4), t(2, 2, who: 5)]);
      expect({for (final e in groups.entries) e.key: [for (final i in e.value) i['id']]}, {'5': [1, 2], '0': [4]});
    });
  });
}
