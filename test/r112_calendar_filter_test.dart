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
import 'package:nextx_mobile/widgets/nx_list_toolbar.dart';

import 'support/fake_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 5, 12);
  String iso(DateTime d) => '${calKey(d)}T${hm(d)}:00.000Z';

  CalEvent ev(Map<String, dynamic> r) => CalEvent.from({'id': r['id'] ?? 1, 'subject': 'x', ...r})!;
  NxListQuery q(Map<String, Set<String>> f) => NxListQuery(filters: f);

  group('calMatches', () {
    final past = ev({'id': 1, 'smownerid': '1', 'status': 'Planned', 'activitytype': 'Call', 'date_start': iso(now.subtract(const Duration(days: 2))), 'date_end': iso(now.subtract(const Duration(days: 2, hours: -1)))});
    final held = ev({'id': 2, 'smownerid': '2', 'status': 'Held', 'activitytype': 'Meeting', 'attendees': '[{"user_id":1}]', 'date_start': iso(now.subtract(const Duration(days: 1))), 'date_end': iso(now.subtract(const Duration(days: 1, hours: -1)))});
    final today = ev({'id': 3, 'smownerid': '2', 'status': 'In Progress', 'activitytype': 'Visit', 'label_id': 7, 'external_source': 'google', 'date_start': iso(now.add(const Duration(hours: 2))), 'date_end': iso(now.add(const Duration(hours: 3)))});
    final later = ev({'id': 4, 'smownerid': '1', 'status': 'Planned', 'activitytype': 'Task', 'is_private': 1, 'date_start': iso(now.add(const Duration(days: 20))), 'date_end': iso(now.add(const Duration(days: 20, hours: 1)))});
    final all = [past, held, today, later];
    List<String> ids(NxListQuery query) => [for (final e in all) if (calMatches(e, query, me: '1', now: now)) e.id];

    test('quick filters (all must match)', () {
      // ของฉัน = responsible + participant (2: invited by user 2)
      expect(ids(q({CalF.quick: {'mine'}})), ['1', '2', '4']);
      expect(ids(q({CalF.quick: {'invited'}})), ['2']);
      expect(ids(q({CalF.quick: {'today'}})), ['3']);
      expect(ids(q({CalF.quick: {'overdue'}})), ['1'], reason: 'Held counts as done, so not overdue');
      expect(ids(q({CalF.quick: {'open'}})), ['1', '3', '4']);
      expect(ids(q({CalF.quick: {'synced'}})), ['3']);
      expect(ids(q({CalF.quick: {'private'}})), ['4']);
      expect(ids(q({CalF.quick: {'mine', 'open'}})), ['1', '4']);
    });

    test('field rules: is / is not', () {
      expect(ids(q({CalF.status: {'Completed'}})), ['2'], reason: 'Held folds into Completed');
      expect(ids(q({CalF.type: {'Call', 'Visit'}})), ['1', '3']);
      expect(ids(q({CalF.type: {'Call', 'Visit'}, CalF.not: {CalF.type}})), ['2', '4']);
      expect(ids(q({CalF.owner: {'2'}})), ['2', '3']);
      expect(ids(q({CalF.label: {'7'}})), ['3']);
      expect(ids(q({CalF.label: {'7'}, CalF.not: {CalF.label}})), ['1', '2', '4']);
    });

    test('when + search text', () {
      expect(ids(q({CalF.when: {'overdue'}})), ['1', '2']);
      expect(ids(q({CalF.when: {'today', 'later'}})), ['3', '4']);
      expect(ids(const NxListQuery(q: 'X')), ['1', '2', '3', '4']);
      expect(ids(const NxListQuery(q: 'nothing')), isEmpty);
    });

    test('count ignores "not" markers; JSON round trip', () {
      final query = q({CalF.type: {'Call'}, CalF.not: {CalF.type}, CalF.quick: {'mine', 'open'}});
      expect(calFilterCount(query), 3);
      final back = calFilterFromJson(calFilterToJson(query));
      expect(back.values(CalF.type), {'Call'});
      expect(back.has(CalF.not, CalF.type), isTrue);
      expect(back.values(CalF.quick), {'mine', 'open'});
      expect(calFilterFromJson('garbage').activeFilterCount, 0);
    });
  });

  testWidgets('calendar screen: quick filter + "ไม่เป็น" rule really filter, live count, remembered', (tester) async {
    SharedPreferences.setMockInitialValues({'flutter.nx_cal_view_': 'list'});
    final day = calDay(thaiNow());
    final adapter = FakeNextxAdapter({
      'GET /api/entity/activity': {
        'list': [
          {'id': 31, 'subject': '[QA] ของฉัน Call', 'smownerid': 1, 'activitytype': 'Call', 'status': 'Planned', 'date_start': iso(day.add(const Duration(hours: 10))), 'date_end': iso(day.add(const Duration(hours: 11)))},
          {'id': 32, 'subject': '[QA] ของฉัน Meeting', 'smownerid': 1, 'activitytype': 'Meeting', 'status': 'Planned', 'date_start': iso(day.add(const Duration(hours: 13))), 'date_end': iso(day.add(const Duration(hours: 14)))},
          {'id': 33, 'subject': '[QA] ของคนอื่น', 'smownerid': 2, 'activitytype': 'Call', 'status': 'Planned', 'date_start': iso(day.add(const Duration(hours: 15))), 'date_end': iso(day.add(const Duration(hours: 16)))},
        ],
        'total': 3,
      },
      'GET /api/users': {
        'list': [
          {'id': 1, 'first_name': 'Me'},
          {'id': 2, 'first_name': 'Other'},
        ],
      },
      'GET /api/activity-labels': {'list': []},
    });
    final config = AppConfig();
    config.debugOverrideSession(const SessionState(accessToken: 't', userId: '1', businessId: '1', menusLoaded: true, menuKeys: ['calendar']));
    // Saved "ยังไม่เสร็จ" only (no "ของฉัน") for this business → everyone's open events.
    await (await SharedPreferences.getInstance()).setString('nx_cal_filter_${config.businessScope}', '{"quick":["open"]}');
    // Like the server: mine=1 → only what user 1 is responsible for / takes part in.
    final everyone = List<Object?>.from((adapter.replies['GET /api/entity/activity'] as Map)['list'] as List);
    adapter.onRequest = (o) {
      if (o.path != '/api/entity/activity') return;
      final mine = '${o.queryParameters['mine'] ?? ''}' == '1';
      final list = mine ? everyone.where((r) => '${(r as Map)['smownerid']}' == '1').toList() : everyone;
      adapter.replies['GET /api/entity/activity'] = {'list': list, 'total': list.length};
    };
    config.apiClient.debugSetHttpAdapter(adapter);
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: CalendarHomeScreen())));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('[QA] ของคนอื่น'), findsOneWidget);

    await tester.tap(find.byTooltip('ตัวกรอง (1)'));
    await tester.pumpAndSettle();
    expect(find.text('แสดง 3 นัดหมาย'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('calf-quick-mine')));
    await tester.pumpAndSettle();
    expect(find.text('แสดง 2 นัดหมาย'), findsOneWidget);

    // ประเภท: ไม่เป็น Call
    await tester.ensureVisible(find.byKey(const ValueKey('calf-field-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('calf-field-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ไม่เป็น'));
    await tester.tap(find.byKey(const ValueKey('nxf-opt-Call')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nxf-pick-done')));
    await tester.pumpAndSettle();
    expect(find.text('แสดง 1 นัดหมาย'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nxf-apply')));
    await tester.pumpAndSettle();

    expect(find.text('[QA] ของฉัน Meeting'), findsOneWidget);
    expect(find.text('[QA] ของฉัน Call'), findsNothing);
    expect(find.text('[QA] ของคนอื่น'), findsNothing);
    expect(find.byTooltip('ตัวกรอง (3)'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    final saved = calFilterFromJson(prefs.getString(prefs.getKeys().firstWhere((k) => k.startsWith('nx_cal_filter_'))));
    expect(saved.values(CalF.quick), {'mine', 'open'});
    // "ของฉัน" on → the server filtered (mine=1)
    expect(adapter.calls.any((c) => c.path == '/api/entity/activity' && '${c.queryParameters['mine']}' == '1'), isTrue);
    expect(saved.has(CalF.not, CalF.type), isTrue);
  });
}
