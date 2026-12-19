import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/thai_time.dart';
import 'package:nextx_mobile/screens/calendar/cal/cal_filter.dart';
import 'package:nextx_mobile/screens/calendar/cal/cal_model.dart';
import 'package:nextx_mobile/screens/calendar/calendar_home_screen.dart';
import 'package:nextx_mobile/services/unread_service.dart';
import 'package:nextx_mobile/widgets/nx_list_toolbar.dart';

import 'support/fake_api.dart';

/// "ของฉัน" = responsible + participant (not declined), the Home cards' due
/// route, per-business saved filters and realtime / push filtering.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  String iso(DateTime d) => '${calKey(d)}T${hm(d)}:00.000Z';
  CalEvent ev(Map<String, dynamic> r) => CalEvent.from({'id': r['id'] ?? 1, 'subject': 'x', 'date_start': iso(DateTime(2026, 12, 5, 10)), ...r})!;
  const mine = NxListQuery(filters: {CalF.quick: {'mine'}});

  test('mine = responsible or participant; declined is not mine', () {
    expect(calIsMine(ev({'smownerid': 1}), '1'), isTrue);
    expect(calIsMine(ev({'smownerid': 2, 'attendees': '[1]'}), '1'), isTrue);
    expect(calIsMine(ev({'smownerid': 2, 'attendees': '[{"user_id":1,"response":"accepted"}]'}), '1'), isTrue);
    expect(calIsMine(ev({'smownerid': 2, 'attendees': '[{"user_id":1,"response":"declined"}]'}), '1'), isFalse);
    expect(calIsMine(ev({'smownerid': 2, 'attendees': '[3]'}), '1'), isFalse);
    expect(calMatches(ev({'smownerid': 2}), mine, me: '1'), isFalse);
    // The server already filtered with mine=1 (also counts guest rows).
    expect(calMatches(ev({'smownerid': 2}), mine, me: '1', serverMine: true), isTrue);
    expect(calWantsServerMine(mine), isTrue);
    expect(calWantsServerMine(const NxListQuery(filters: {CalF.quick: {'open'}})), isFalse);
  });

  test('realtime: reload only for changes that touch me (or an event on screen)', () {
    bool none(String _) => false;
    expect(calLiveTouches({'activity_id': 5}, me: '1', serverMine: true, shown: none), isTrue, reason: 'old server: no user_ids');
    expect(calLiveTouches({'activity_id': 5, 'user_ids': [2, 3]}, me: '1', serverMine: true, shown: none), isFalse);
    expect(calLiveTouches({'activity_id': 5, 'user_ids': [2, 1]}, me: '1', serverMine: true, shown: none), isTrue);
    expect(calLiveTouches({'activity_id': 5, 'user_ids': [2]}, me: '1', serverMine: true, shown: (id) => id == '5'), isTrue, reason: 'on screen (removed me)');
    expect(calLiveTouches({'activity_id': 5, 'user_ids': [2]}, me: '1', serverMine: false, shown: none), isTrue, reason: 'viewing others too');
  });

  test('saved filters per business; empty / legacy-empty → "ของฉัน"', () async {
    SharedPreferences.setMockInitialValues({'nx_cal_filter_u': '{}'});
    final p = await SharedPreferences.getInstance();
    expect(calReadSavedFilter(p, 'nx_cal_filter_u|b1', 'nx_cal_filter_u'), isNull, reason: 'legacy "{}" is not migrated');
    await p.setString('nx_cal_filter_u', '{"quick":["open"]}');
    expect(calReadSavedFilter(p, 'nx_cal_filter_u|b2', 'nx_cal_filter_u')!.values(CalF.quick), {'open'});
    await p.setString('nx_cal_filter_u|b1', '{}');
    expect(calReadSavedFilter(p, 'nx_cal_filter_u|b1', 'nx_cal_filter_u')!.values(CalF.quick), {'mine'});
  });

  test("push of another account on this phone does not change my badge", () {
    final u = UnreadNotifications.instance;
    u.onPush({'badge': '4', 'recipient_user_id': '1'}, currentUserId: '1');
    expect(u.count, 4);
    u.onPush({'badge': '9', 'recipient_user_id': '2'}, currentUserId: '1');
    expect(u.count, 4);
    u.onPush({'badge': '6'}, currentUserId: '1');
    expect(u.count, 6, reason: 'old server: no recipient');
  });

  testWidgets('Home card route: /calendar?view=list&due=overdue → my overdue activities from the server', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final day = calDay(thaiNow());
    final adapter = FakeNextxAdapter({
      'GET /api/entity/activity': {
        'list': [
          {'id': 41, 'subject': '[QA] เลยกำหนดของฉัน', 'smownerid': 1, 'activitytype': 'Call', 'status': 'Planned', 'date_start': iso(day.subtract(const Duration(days: 1))), 'date_end': iso(day.subtract(const Duration(days: 1)))},
          {'id': 42, 'subject': '[QA] ฉันถูกเชิญ', 'smownerid': 2, 'attendees': '[1]', 'activitytype': 'Meeting', 'status': 'Planned', 'date_start': iso(day.subtract(const Duration(days: 2))), 'date_end': iso(day.subtract(const Duration(days: 2)))},
        ],
        'total': 2,
      },
      'GET /api/users': {'list': []},
      'GET /api/activity-labels': {'list': []},
    });
    final config = AppConfig();
    config.debugOverrideSession(const SessionState(accessToken: 't', userId: '1', businessId: '1', menusLoaded: true, menuKeys: ['calendar']));
    config.apiClient.debugSetHttpAdapter(adapter);
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: config,
      child: const MaterialApp(home: CalendarHomeScreen(initialView: 'list', due: 'overdue')),
    ));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('ของฉัน · เลยกำหนด'), findsOneWidget);
    expect(find.text('[QA] เลยกำหนดของฉัน'), findsOneWidget);
    expect(find.text('[QA] ฉันถูกเชิญ'), findsOneWidget);
    final due = adapter.calls.where((c) => c.path == '/api/entity/activity' && c.queryParameters['activity_due'] == 'overdue');
    expect(due, isNotEmpty);
    expect('${due.first.queryParameters['mine']}', '1');
    // Chip removed → back to the calendar.
    tester.widget<InputChip>(find.byKey(const ValueKey('cal-special-chip'))).onDeleted!();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('ของฉัน · เลยกำหนด'), findsNothing);
  });
}
