import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/thai_time.dart';
import 'package:nextx_mobile/screens/calendar/activity_form_screen.dart';
import 'package:nextx_mobile/screens/calendar/cal/cal_model.dart';
import 'package:nextx_mobile/screens/calendar/cal/cal_people_columns.dart';
import 'package:nextx_mobile/screens/calendar/calendar_home_screen.dart';

import 'support/fake_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String iso(DateTime d) => '${calKey(d)}T${hm(d)}:00.000Z';
  CalEvent ev(Map<String, dynamic> r) => CalEvent.from({'subject': 'x', 'date_start': '2026-12-05T10:00:00.000Z', 'date_end': '2026-12-05T11:00:00.000Z', ...r})!;
  final users = [
    {'id': 1, 'first_name': 'Me', 'last_name': 'Self'},
    {'id': 2, 'first_name': 'Bee'},
    {'id': 3, 'first_name': 'Cee'},
  ];

  group('calPersonColumns', () {
    test('person ids: owner + invited users (list or JSON), no dupes', () {
      expect(calEventPersonIds(ev({'id': 1, 'smownerid': 2, 'attendees': '[{"user_id":3},{"user_id":2},{"email":"a@b.c"}]'})), ['2', '3']);
      expect(calEventPersonIds(ev({'id': 2, 'smownerid': '1', 'attendees': [{'user_id': '4'}]})), ['1', '4']);
      expect(calEventPersonIds(ev({'id': 3})), isEmpty);
    });

    test('fewer than two people → no split', () {
      expect(calPersonColumns(events: [ev({'id': 1, 'smownerid': 1})], me: '1', users: users), isEmpty);
      expect(calPersonColumns(events: [ev({'id': 1, 'smownerid': 1})], me: '1', people: ['2'], users: users), isEmpty);
    });

    test('chosen people: me first, invited event in both columns, unknown owner → first column', () {
      final cols = calPersonColumns(
        events: [
          ev({'id': 1, 'smownerid': 1}),
          ev({'id': 2, 'smownerid': 2, 'attendees': [{'user_id': 3}]}),
          ev({'id': 3, 'smownerid': 3}),
          ev({'id': 4}),
          ev({'id': 5, 'smownerid': 9}),
        ],
        me: '1',
        people: ['3', '2', '1'],
        users: users,
      );
      expect([for (final c in cols) c.id], ['1', '3', '2']);
      expect([for (final c in cols) c.name], ['Me Self', 'Cee', 'Bee']);
      List<String> ids(int i) => [for (final e in cols[i].events) e.id];
      expect(ids(0), ['1', '4', '5']);
      expect(ids(1), ['2', '3', '4']);
      expect(ids(2), ['2', '4']);
    });

    test('no chosen people → owners seen that day, me first', () {
      final cols = calPersonColumns(events: [ev({'id': 1, 'smownerid': 3}), ev({'id': 2, 'smownerid': 2})], me: '1', users: users);
      expect([for (final c in cols) c.id], ['1', '3', '2']);
      expect(cols.first.events, isEmpty);
      expect(calInitials('สมชาย ใจดี'), 'สใ');
      expect(calInitials(''), '?');
    });
  });

  Future<AppConfig> pumpDay(WidgetTester tester, List<Map<String, dynamic>> rows, {double width = 420}) async {
    SharedPreferences.setMockInitialValues({'flutter.nx_cal_view_': 'day'});
    final adapter = FakeNextxAdapter({
      'GET /api/entity/activity': {'list': rows, 'total': rows.length},
      'GET /api/users': {'list': [...users, {'id': 4, 'first_name': 'Dee'}]},
      'GET /api/activity-labels': {'list': []},
    });
    final config = AppConfig();
    config.debugOverrideSession(const SessionState(accessToken: 't', userId: '1', businessId: '1', menusLoaded: true, menuKeys: ['calendar']));
    // Saved filters without "ของฉัน" (every status) → everyone's appointments. An empty saved value is "ของฉัน" now.
    await (await SharedPreferences.getInstance())
        .setString('nx_cal_filter_${config.businessScope}', '{"status":["Planned","In Progress","Completed","Cancelled"]}');
    await (await SharedPreferences.getInstance()).setString('nx_cal_view_${config.prefsScope}', 'day');
    config.apiClient.debugSetHttpAdapter(adapter);
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: CalendarHomeScreen())));
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return config;
  }

  testWidgets('day view: one column per person, invited event in both, tap → owner preset, toggle merges', (tester) async {
    final day = calDay(thaiNow());
    await pumpDay(tester, [
      {'id': 41, 'subject': '[QA] ของฉัน', 'smownerid': 1, 'status': 'Planned', 'date_start': iso(day.add(const Duration(hours: 9))), 'date_end': iso(day.add(const Duration(hours: 10)))},
      {'id': 42, 'subject': '[QA] Bee เชิญ Cee', 'smownerid': 2, 'attendees': '[{"user_id":3}]', 'status': 'Planned', 'date_start': iso(day.add(const Duration(hours: 11))), 'date_end': iso(day.add(const Duration(hours: 12)))},
      {'id': 43, 'subject': '[QA] ของ Cee', 'smownerid': 3, 'status': 'Planned', 'date_start': iso(day.add(const Duration(hours: 13))), 'date_end': iso(day.add(const Duration(hours: 14)))},
    ]);
    expect(find.byKey(const ValueKey('cal-person-headers')), findsOneWidget);
    for (final id in ['1', '2', '3']) {
      expect(find.byKey(ValueKey('cal-person-head-$id')), findsOneWidget);
    }
    expect(find.text('Me Self'), findsOneWidget);
    // Owner column + invited column.
    expect(find.text('[QA] Bee เชิญ Cee'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('cal-person-hscroll')), findsNothing, reason: '3 people fit the screen');

    // Column order: me, Bee (2), Cee (3) — each a third of the grid.
    final me = tester.getCenter(find.byKey(const ValueKey('cal-person-head-1'))).dx;
    final bee = tester.getCenter(find.byKey(const ValueKey('cal-person-head-2'))).dx;
    final cee = tester.getCenter(find.byKey(const ValueKey('cal-person-head-3'))).dx;
    expect(me < bee && bee < cee, isTrue);

    // Tap an empty slot in Cee's column (early morning, nothing there).
    // The grid opens at the current hour: scroll to midnight first.
    final vScroll = tester
        .stateList<ScrollableState>(find.ancestor(of: find.byKey(const ValueKey('cal-grid-empty')), matching: find.byType(Scrollable)))
        .firstWhere((s) => s.position.axis == Axis.vertical);
    vScroll.position.jumpTo(0);
    await tester.pumpAndSettle();
    final headBottom = tester.getRect(find.byKey(const ValueKey('cal-person-headers'))).bottom;
    await tester.tapAt(Offset(cee, headBottom + 60));
    await tester.pumpAndSettle();
    final form = tester.widget<ActivityFormScreen>(find.byType(ActivityFormScreen));
    expect(form.initial['smownerid'], 3);
    expect(form.start, isNotNull);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Menu → "รวมเป็นคอลัมน์เดียว" → one column again (remembered).
    await tester.tap(find.byKey(const ValueKey('nx-header-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('รวมเป็นคอลัมน์เดียว'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cal-person-headers')), findsNothing);
    expect(find.text('[QA] Bee เชิญ Cee'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().where((k) => k.startsWith('nx_cal_day_split_')).map(prefs.getBool), [false]);
  });

  testWidgets('day view: more than 3 people scroll sideways', (tester) async {
    final day = calDay(thaiNow());
    await pumpDay(tester, [
      for (final o in [1, 2, 3, 4])
        {'id': 50 + o, 'subject': '[QA] owner $o', 'smownerid': o, 'status': 'Planned', 'date_start': iso(day.add(Duration(hours: 8 + o))), 'date_end': iso(day.add(Duration(hours: 9 + o)))},
    ]);
    expect(find.byKey(const ValueKey('cal-person-hscroll')), findsOneWidget);
    expect(find.byKey(const ValueKey('cal-person-head-4')), findsOneWidget);
    final w0 = tester.getSize(find.byKey(const ValueKey('cal-person-head-1'))).width;
    expect(w0, closeTo(110, 0.5));
  });
}
