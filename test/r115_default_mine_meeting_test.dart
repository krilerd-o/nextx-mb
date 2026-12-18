import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/thai_time.dart';
import 'package:nextx_mobile/screens/calendar/activity_detail_screen.dart';
import 'package:nextx_mobile/screens/calendar/cal/cal_model.dart';
import 'package:nextx_mobile/screens/calendar/calendar_home_screen.dart';
import 'package:nextx_mobile/screens/crm/entity_list_screen.dart';
import 'package:nextx_mobile/widgets/meeting_join_card.dart';

import 'support/fake_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String iso(DateTime d) => '${calKey(d)}T${hm(d)}:00.000Z';
  const session = SessionState(accessToken: 't', userId: '1', businessId: '1', menusLoaded: true, menuKeys: ['calendar', 'activity']);

  Future<FakeNextxAdapter> pumpCalendar(WidgetTester tester, {String? savedFilter}) async {
    SharedPreferences.setMockInitialValues({});
    final day = calDay(thaiNow());
    final adapter = FakeNextxAdapter({
      'GET /api/entity/activity': {
        'list': [
          {'id': 31, 'subject': '[QA] นัดของฉัน', 'smownerid': 1, 'activitytype': 'Call', 'status': 'Planned', 'date_start': iso(day.add(const Duration(hours: 10))), 'date_end': iso(day.add(const Duration(hours: 11)))},
          {'id': 33, 'subject': '[QA] นัดของคนอื่น', 'smownerid': 2, 'activitytype': 'Call', 'status': 'Planned', 'date_start': iso(day.add(const Duration(hours: 15))), 'date_end': iso(day.add(const Duration(hours: 16)))},
        ],
        'total': 2,
      },
      'GET /api/users': {'list': [{'id': 1, 'first_name': 'Me'}, {'id': 2, 'first_name': 'Other'}]},
      'GET /api/activity-labels': {'list': []},
    });
    // Like the server: `mine=1` returns only my activities (owner or participant).
    final all = (adapter.replies['GET /api/entity/activity']! as Map)['list'] as List;
    adapter.onRequest = (o) {
      if (o.path != '/api/entity/activity') return;
      final mine = '${o.queryParameters['mine'] ?? ''}' == '1';
      final list = mine ? all.where((e) => '${(e as Map)['smownerid']}' == '1').toList() : all;
      adapter.replies['GET /api/entity/activity'] = {'list': list, 'total': list.length};
    };
    final config = AppConfig();
    config.debugOverrideSession(session);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('nx_cal_view_${config.prefsScope}', 'list');
    if (savedFilter != null) await prefs.setString('nx_cal_filter_${config.prefsScope}', savedFilter);
    config.apiClient.debugSetHttpAdapter(adapter);
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: CalendarHomeScreen())));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return adapter;
  }

  testWidgets('calendar opens on "ของฉัน" when nothing was saved', (tester) async {
    final adapter = await pumpCalendar(tester);
    expect(adapter.calls.where((c) => c.path == '/api/entity/activity').every((c) => '${c.queryParameters['mine']}' == '1'), isTrue);
    expect(find.text('[QA] นัดของฉัน'), findsOneWidget);
    expect(find.text('[QA] นัดของคนอื่น'), findsNothing);
    expect(find.byTooltip('ตัวกรอง (1)'), findsOneWidget);
  });

  testWidgets('a saved "no filters" falls back to "ของฉัน" (never silently shows everyone)', (tester) async {
    await pumpCalendar(tester, savedFilter: '{}');
    expect(find.text('[QA] นัดของฉัน'), findsOneWidget);
    expect(find.text('[QA] นัดของคนอื่น'), findsNothing);
  });

  testWidgets('activity list asks for "ของฉัน" (involved=1) on first open only', (tester) async {
    for (final saved in [false, true]) {
      SharedPreferences.setMockInitialValues({});
      final adapter = FakeNextxAdapter({
        'GET /api/entity/activity': {'list': [], 'total': 0},
      });
      final config = AppConfig();
      config.debugOverrideSession(session);
      if (saved) {
        // Saved list query with no filters (the user cleared it before).
        await (await SharedPreferences.getInstance()).setString('nx_list_q_crm_activity_${config.businessScope}', '{"q":"","filters":{}}');
      }
      config.apiClient.debugSetHttpAdapter(adapter);
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: config,
        child: MaterialApp(key: ValueKey(saved), home: const EntityListScreen(module: 'activity', title: 'กิจกรรม')),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final lists = adapter.calls.where((c) => c.method == 'GET' && c.path == '/api/entity/activity').toList();
      expect(lists, isNotEmpty, reason: 'saved=$saved');
      expect(lists.first.queryParameters['involved'], saved ? isNull : '1', reason: 'saved=$saved');
    }
  });

  group('meeting helpers (same as web calendarSyncUi.js)', () {
    test('provider from URL and short link', () {
      expect(meetingProviderFromUrl('https://meet.google.com/abc-defg-hij'), 'meet');
      expect(meetingProviderFromUrl('https://teams.microsoft.com/l/meetup-join/x'), 'teams');
      expect(meetingProviderFromUrl('https://us02web.zoom.us/j/123'), 'zoom');
      expect(meetingProviderFromUrl('https://acme.webex.com/meet/x'), 'webex');
      expect(meetingProviderFromUrl('https://example.com/x'), 'other');
      expect(meetingProviderOf('other', 'https://meet.google.com/x'), 'meet');
      expect(meetingProviderOf('teams', 'https://example.com'), 'teams');
      expect(shortMeetingUrl('https://meet.google.com/abc-defg-hij?authuser=0'), 'meet.google.com/abc-defg-hij');
    });

    test('timing in Thai wall time', () {
      final now = DateTime(2026, 12, 12, 10, 0);
      expect(meetingTiming('2026-12-12 10:10:00', '2026-12-12 11:00:00', now: now), (state: MeetingState.soon, minutes: 10));
      expect(meetingTiming('2026-12-12T09:30:00.000Z', '2026-12-12T10:30:00.000Z', now: now).state, MeetingState.live);
      expect(meetingTiming('2026-12-12 08:00:00', '2026-12-12 09:00:00', now: now).state, MeetingState.ended);
      expect(meetingTiming('2026-12-12 13:00:00', null, now: now).state, MeetingState.later);
      expect(meetingTiming(null, null, now: now).state, MeetingState.later);
    });
  });

  testWidgets('activity detail shows the meeting card; link copies', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add('${(call.arguments as Map)['text']}');
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final now = thaiNow();
    String wall(DateTime d) => '${calKey(d)} ${hm(d)}:00';
    final adapter = FakeNextxAdapter({
      'GET /api/entity/activity/5': {
        'id': 5,
        'subject': '[QA] ประชุมออนไลน์',
        'status': 'Planned',
        'date_start': wall(now.add(const Duration(minutes: 30))),
        'date_end': wall(now.add(const Duration(minutes: 90))),
        'video_conference_url': 'https://meet.google.com/abc-defg-hij',
        'meeting_provider': 'meet',
      },
      'GET /api/entity/activity/5/comments': {'list': []},
      'GET /api/activity/5/visit': {'checked_in': false},
    });
    final config = AppConfig();
    config.debugOverrideSession(session);
    config.apiClient.debugSetHttpAdapter(adapter);
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: ActivityDetailScreen(row: {'id': 5}))));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const ValueKey('meeting-join-card')), findsOneWidget);
    expect(find.text('Google Meet'), findsOneWidget);
    expect(find.text('meet.google.com/abc-defg-hij'), findsOneWidget);
    expect(find.byKey(const ValueKey('meeting-join')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meeting-copy')));
    await tester.pump();
    expect(copied, ['https://meet.google.com/abc-defg-hij']);
    expect(find.text('คัดลอกลิงก์แล้ว'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('no meeting card without a link', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final adapter = FakeNextxAdapter({
      'GET /api/entity/activity/6': {'id': 6, 'subject': '[QA] ไม่มีลิงก์', 'status': 'Planned'},
      'GET /api/entity/activity/6/comments': {'list': []},
      'GET /api/activity/6/visit': {'checked_in': false},
    });
    final config = AppConfig();
    config.debugOverrideSession(session);
    config.apiClient.debugSetHttpAdapter(adapter);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: ActivityDetailScreen(row: {'id': 6}))));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const ValueKey('meeting-join-card')), findsNothing);
  });
}
