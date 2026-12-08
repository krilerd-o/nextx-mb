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
}
