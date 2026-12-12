import 'dart:convert';

import 'package:dio/dio.dart' show RequestOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/calendar_oauth_launcher.dart';
import 'package:nextx_mobile/core/calendar_sync_models.dart';
import 'package:nextx_mobile/core/navigation/app_router.dart';
import 'package:nextx_mobile/core/navigation/app_routes.dart';
import 'package:nextx_mobile/core/navigation/calendar_sync_link.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/core/push_navigation.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/shell_tabs.dart';
import 'package:nextx_mobile/screens/calendar/calendar_sync_admin_screen.dart';
import 'package:nextx_mobile/screens/calendar/calendar_sync_screen.dart';
import 'package:nextx_mobile/services/realtime_service.dart';

import 'support/fake_api.dart';

Map<String, dynamic> bodyOf(RequestOptions c) => Map<String, dynamic>.from(c.data is String ? jsonDecode(c.data as String) as Map : c.data as Map);

const _cfg = {
  'google': {'configured': true},
  'outlook': {'configured': true},
  'enabled': true,
  'is_admin': false,
};

Map<String, Object?> _conn({
  int id = 8,
  String status = 'active',
  String provider = 'google',
  String email = 'me@example.test',
  bool mine = true,
  Map<String, Object?>? owner,
  Map<String, Object?>? lastAdmin,
  String? lastError,
}) =>
    {
      'id': id,
      'provider': provider,
      'email': email,
      'status': status,
      'last_sync_at': null,
      'last_error': lastError,
      'is_mine': mine,
      'owner': ?owner,
      'last_admin_action': lastAdmin,
      'settings': {'direction': 'both', 'default_activity_type': 'Meeting', 'past_days': 30, 'future_days': 180, 'private_mode': 'busy', 'sync_interval': 15, 'type_rules': <Object>[]},
      'sources': [
        {'id': 3, 'name': 'Calendar', 'is_primary': true, 'enabled': true},
        {'id': 4, 'name': 'Holidays', 'is_primary': false, 'enabled': false},
      ],
      'sync_job': null,
    };

class _FakeLauncher extends CalendarOAuthLauncher {
  _FakeLauncher(this.answer);

  final Future<String> Function(String url) answer;
  final urls = <String>[];

  @override
  Future<String> authenticate(String url) {
    urls.add(url);
    return answer(url);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> settle(WidgetTester t, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  Future<FakeNextxAdapter> pump(
    WidgetTester tester,
    Widget home,
    Map<String, Object?> replies, {
    Map<String, int> statusFor = const {},
    Map<String, Map<String, Object?>>? errorsFor,
    Size size = const Size(420, 1600),
    String role = 'member',
  }) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async => null);
    final adapter = FakeNextxAdapter(replies, statusFor: {...statusFor}, errorsFor: errorsFor);
    final config = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    config.debugOverrideSession(SessionState(accessToken: 't', userId: '1', businessId: '1', businessRole: role, menusLoaded: true, menuKeys: const ['calendar']));
    config.apiClient.debugSetHttpAdapter(adapter);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(home: home)));
    await settle(tester, 6);
    return adapter;
  }

  Future<void> drain(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  }

  tearDown(() => CalendarOAuthLauncher.instance = _FakeLauncher((_) async => throw StateError('reset')));

  group('links', () {
    test('notification / web links open the connected-calendars screen, activities stay activities', () {
      expect(notificationDeepLink('/calendar/calendar-sync?id=7'), '/calendar-sync?id=7');
      expect(notificationDeepLink('/settings/calendar-sync?setup=9&x=1'), '/calendar-sync?setup=9');
      expect(notificationDeepLink('/calendar/123'), AppRoutes.activity('123'));
      expect(calendarSyncAppLocation(const {'id': '7', 'business_id': '2'}, keepBusiness: true), '/calendar-sync?id=7&business_id=2');
      expect(calendarSyncAppLocation(const {'id': '7', 'business_id': '2'}), '/calendar-sync?id=7');
    });

    test('sign-in return with business_id: signed out / other business are remembered, same business opens', () {
      final link = Uri.parse('/calendar-sync?setup=12&business_id=2');
      final out = calendarSyncLinkStep(link, loggedIn: false, businessId: null)!;
      expect(out.remember, '/calendar-sync?setup=12');
      expect(out.rememberBusiness, '2');
      expect(out.go, isNull, reason: 'sign-in runs first');

      final other = calendarSyncLinkStep(link, loggedIn: true, businessId: '1')!;
      expect(other.remember, '/calendar-sync?setup=12');
      expect(other.rememberBusiness, '2');
      expect(other.go, AppRoutes.mainShell);

      final same = calendarSyncLinkStep(link, loggedIn: true, businessId: '2')!;
      expect(same.remember, isNull);
      expect(same.go, '/calendar-sync?setup=12');

      expect(calendarSyncLinkStep(Uri.parse('/calendar-sync?setup=12'), loggedIn: true, businessId: '1'), isNull);
      expect(calendarSyncLinkStep(Uri.parse('/calendar'), loggedIn: false), isNull);
    });

    test('in-app sign-in callback parsing', () {
      expect(parseCalOAuthCallback('moainext://calendar-oauth?setup=12&business_id=1').setup, '12');
      expect(parseCalOAuthCallback('moainext://calendar-oauth?calendar_oauth_error=access_denied').error, 'access_denied');
      expect(parseCalOAuthCallback('moainext://calendar-oauth').setup, isNull);
    });
  });

  group('models', () {
    test('setup body sends interval / private events / meeting link and per-calendar types', () {
      final c = CalConnection.fromJson(Map<String, dynamic>.from(_conn(provider: 'outlook')));
      final src = [c.sources[0].copyWith(activityType: 'Visit'), c.sources[1]];
      final body = calSetupBody(c, sources: src, direction: 'both', defaultType: 'Meeting', pastDays: 30, futureDays: 180, privateMode: 'skip', autoMeeting: 'teams', syncInterval: 'realtime');
      final s = body['settings'] as Map;
      expect(s['private_mode'], 'skip');
      expect(s['auto_meeting'], 'teams');
      expect(s['sync_interval'], 'realtime');
      expect(s['type_rules'], isEmpty, reason: 'web-only settings are kept');
      expect(((body['sources'] as List).first as Map)['activity_type'], 'Visit');
      expect(src[0].copyWith(activityType: '').activityType, isNull, reason: 'empty = back to the default type');
      expect(calMeetingFor('outlook').$1, 'teams');
      expect(calMeetingFor('google').$1, 'meet');
    });

    test('range: until-date wins, never shorter than 7 days, Thai date, sent as future_until', () {
      final now = DateTime.utc(2026, 12, 12, 3);
      expect(calYmd(calRangeEnd(futureDays: 90, now: now)), '2027-03-12');
      expect(calYmd(calRangeEnd(futureDays: 90, futureUntil: '2027-06-30', now: now)), '2027-06-30');
      expect(calYmd(calRangeEnd(futureDays: 0, futureUntil: '2026-12-01', now: now)), '2026-12-19');
      expect(calThaiDate(DateTime.utc(2027, 6, 30)), '30 มิ.ย. 2570');
      final c = CalConnection.fromJson(Map<String, dynamic>.from(_conn()));
      final body = calSetupBody(c, sources: c.sources, direction: 'both', defaultType: 'Meeting', pastDays: 30, futureDays: 180, futureUntil: '2027-06-30');
      expect((body['settings'] as Map)['future_until'], '2027-06-30');
      final days = calSetupBody(c, sources: c.sources, direction: 'both', defaultType: 'Meeting', pastDays: 30, futureDays: 365);
      expect((days['settings'] as Map).containsKey('future_until'), isTrue);
      expect((days['settings'] as Map)['future_until'], isNull, reason: 'back to days clears the date');
    });

    test('admin rows: owner, last admin action, KPIs, who can be reminded', () {
      final c = CalConnection.fromJson(Map<String, dynamic>.from(_conn(
        mine: false,
        status: 'error',
        owner: {'id': 5, 'name': 'Somchai', 'email': 's@example.test'},
        lastAdmin: {'action': 'pause', 'actor': {'id': 1, 'name': 'Admin A'}, 'at': '2026-12-12T09:00:00'},
      )));
      expect(c.owner!.display, 'Somchai');
      expect(calAdminActionText(c.lastAdminAction!), 'แอดมิน Admin A หยุดซิงก์');
      expect(calAdminActionText(const CalAdminAction(action: 'remind')), 'แอดมิน ขอให้เชื่อมต่อใหม่');
      expect(calCanRemind(c), isTrue);
      expect(calCanRemind(CalConnection.fromJson(Map<String, dynamic>.from(_conn(status: 'error')))), isFalse, reason: 'not your own account');
      expect(calCanRemind(CalConnection.fromJson(Map<String, dynamic>.from(_conn(mine: false)))), isFalse, reason: 'working account');
      final sum = CalSummary.fromJson(const {'total': 9, 'active': 5, 'error': 2, 'pending_setup': 1, 'paused': 1, 'syncing': 3});
      expect([for (final k in calAdminKpis) sum.of(k.$1)], [9, 5, 2, 1, 1, 3]);
    });
  });

  group('my accounts', () {
    testWidgets('events pulled beyond the range: notice with count, clean up calls the server', (tester) async {
      final a = await pump(tester, const CalendarSyncScreen(), {
        'GET /api/calendar-sync/config': _cfg,
        'GET /api/calendar-sync': {'list': [_conn()]},
        'GET /api/calendar-sync/8/out-of-range': {'count': 54, 'kept': 0, 'until': '2027-06-10'},
        'POST /api/calendar-sync/8/prune-out-of-range': {'removed': 52, 'kept': 2, 'until': '2027-06-10'},
      });
      await settle(tester, 4);
      expect(find.byKey(const ValueKey('calsync-out-of-range-8')), findsOneWidget);
      expect(find.textContaining('54'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('calsync-prune-8')));
      await settle(tester, 6);
      expect(a.calls.where((c) => c.method == 'POST' && c.path.endsWith('/prune-out-of-range')).length, 1);
      expect(find.byKey(const ValueKey('calsync-out-of-range-8')), findsNothing);
      expect(find.textContaining('52'), findsWidgets);
      expect(find.textContaining('เก็บไว้ 2'), findsWidgets);
      await drain(tester);
    });

    testWidgets('setup: ahead presets clear the date; "ถึงวันที่…" picks a date and sends future_until', (tester) async {
      final a = await pump(tester, const CalendarSyncScreen(setupId: '8'), {
        'GET /api/calendar-sync/config': _cfg,
        'GET /api/calendar-sync': {'list': [_conn()]},
        'GET /api/calendar-sync/8': _conn(),
        'PUT /api/calendar-sync/8/setup': _conn(),
      });
      await settle(tester, 4);
      expect(find.byKey(const ValueKey('calsync-save')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('calsync-future-date')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('calsync-future-date')));
      await settle(tester, 3);
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester, 3);
      expect(find.byKey(const ValueKey('calsync-range-end')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('calsync-save')));
      await settle(tester, 8);
      var s = bodyOf(a.calls.lastWhere((c) => c.method == 'PUT'))['settings'] as Map;
      expect(s['future_until'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
      await drain(tester);

      final b = await pump(tester, const CalendarSyncScreen(setupId: '8'), {
        'GET /api/calendar-sync/config': _cfg,
        'GET /api/calendar-sync': {'list': [_conn()]},
        'GET /api/calendar-sync/8': {..._conn(), 'settings': {...(_conn()['settings'] as Map), 'future_until': '2027-06-30'}},
        'PUT /api/calendar-sync/8/setup': _conn(),
      });
      await settle(tester, 4);
      expect(find.text('30 มิ.ย. 2570'), findsOneWidget, reason: 'saved date shown on the chip');
      await tester.ensureVisible(find.byKey(const ValueKey('calsync-future-365')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('calsync-future-365')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('calsync-save')));
      await settle(tester, 8);
      s = bodyOf(b.calls.lastWhere((c) => c.method == 'PUT'))['settings'] as Map;
      expect(s['future_days'], 365);
      expect(s['future_until'], isNull);
      await drain(tester);
    });

    testWidgets('a setup link for an account in another business shows a friendly message', (tester) async {
      await pump(tester, const CalendarSyncScreen(setupId: '99'), {
        'GET /api/calendar-sync/config': _cfg,
        'GET /api/calendar-sync': {'list': <Object>[]},
      }, statusFor: {'GET /api/calendar-sync/99': 404}, errorsFor: {
        'GET /api/calendar-sync/99': {'error_code': 'NOT_FOUND', 'message': 'not found'},
      });
      expect(find.text(calNotFoundText), findsOneWidget);
      expect(find.byKey(const ValueKey('calsync-save')), findsNothing);
      await drain(tester);
    });

    testWidgets('in-app sign-in: success opens setup; the sheet saves interval, private events, meeting and per-calendar type', (tester) async {
      final launcher = _FakeLauncher((_) async => 'moainext://calendar-oauth?setup=8&business_id=1');
      CalendarOAuthLauncher.instance = launcher;
      final a = await pump(tester, const CalendarSyncScreen(), {
        'GET /api/calendar-sync/config': _cfg,
        'GET /api/calendar-sync': {'list': <Object>[]},
        'POST /api/calendar-sync/google/auth-start': {'authUrl': 'https://accounts.example/o'},
        'GET /api/calendar-sync/8': _conn(status: 'pending_setup'),
        'PUT /api/calendar-sync/8/setup': _conn(),
      });
      await tester.tap(find.byKey(const ValueKey('calsync-connect')));
      await settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('calsync-pick-google')));
      await settle(tester, 10);
      expect(launcher.urls, ['https://accounts.example/o']);
      final start = a.calls.lastWhere((c) => c.path.endsWith('/auth-start'));
      expect(bodyOf(start)['app_callback'], 'session');
      expect(find.byKey(const ValueKey('calsync-save')), findsOneWidget, reason: 'setup opens right after sign-in');

      // per-calendar type
      await tester.tap(find.byKey(const ValueKey('calsync-src-type-3')));
      await settle(tester, 2);
      await tester.tap(find.text('เข้าพบ').last);
      await settle(tester, 2);
      for (final k in ['calsync-interval-60', 'calsync-private-skip', 'calsync-auto-meeting']) {
        await tester.ensureVisible(find.byKey(ValueKey(k)));
        await tester.pump(); // lay out the scrolled sheet before tapping
        await tester.tap(find.byKey(ValueKey(k)));
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('calsync-save')));
      await settle(tester, 10);
      final body = bodyOf(a.calls.lastWhere((c) => c.method == 'PUT'));
      final s = body['settings'] as Map;
      expect(s['sync_interval'], 60);
      expect(s['private_mode'], 'skip');
      expect(s['auto_meeting'], 'meet');
      expect(((body['sources'] as List).first as Map)['activity_type'], 'Visit');
      await drain(tester);
    });

    testWidgets('in-app sign-in: closing the window is quiet; no in-app support falls back to the browser', (tester) async {
      CalendarOAuthLauncher.instance = _FakeLauncher((_) async => throw const CalOAuthCancelled());
      var a = await pump(tester, const CalendarSyncScreen(), {
        'GET /api/calendar-sync/config': _cfg,
        'GET /api/calendar-sync': {'list': <Object>[]},
        'POST /api/calendar-sync/google/auth-start': {'authUrl': 'https://accounts.example/o'},
      });
      await tester.tap(find.byKey(const ValueKey('calsync-connect')));
      await settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('calsync-pick-google')));
      await settle(tester, 8);
      expect(find.byKey(const ValueKey('calsync-notice')), findsNothing);
      expect(a.callKeys.where((k) => k.endsWith('/auth-start')).length, 1);
      await drain(tester);

      CalendarOAuthLauncher.instance = _FakeLauncher((_) async => throw MissingPluginException('no plugin'));
      a = await pump(tester, const CalendarSyncScreen(), {
        'GET /api/calendar-sync/config': _cfg,
        'GET /api/calendar-sync': {'list': <Object>[]},
        'POST /api/calendar-sync/google/auth-start': {'authUrl': 'https://accounts.example/o'},
      });
      await tester.tap(find.byKey(const ValueKey('calsync-connect')));
      await settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('calsync-pick-google')));
      await settle(tester, 8);
      final starts = a.calls.where((c) => c.path.endsWith('/auth-start')).toList();
      expect(starts.length, 2, reason: 'second start for the browser');
      expect(bodyOf(starts.last).containsKey('app_callback'), isFalse);
      expect(find.textContaining('ในเบราว์เซอร์'), findsOneWidget);
      await drain(tester);
    });

    testWidgets('card shows what an admin did + history; re-sync asks refresh / rebuild', (tester) async {
      final a = await pump(tester, const CalendarSyncScreen(focusId: '8'), {
        'GET /api/calendar-sync/config': _cfg,
        'GET /api/calendar-sync': {
          'list': [
            _conn(lastAdmin: {'action': 'pause', 'actor': {'id': 1, 'name': 'Admin A'}, 'at': '2026-12-12T09:00:00'}),
          ],
        },
        'GET /api/calendar-sync/8/history': {
          'list': [
            {'id': 2, 'action': 'pause', 'actor': {'id': 1, 'name': 'Admin A'}, 'by_admin': true, 'at': '2026-12-12T09:00:00'},
            {'id': 1, 'action': 'connect', 'actor': {'id': 2, 'name': 'Me'}, 'by_admin': false, 'at': '2026-12-11T09:00:00'},
          ],
        },
        'POST /api/calendar-sync/8/resync': _conn(),
      });
      expect(find.textContaining('แอดมิน Admin A หยุดซิงก์'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('calsync-history-link')));
      await settle(tester, 6);
      expect(find.byKey(const ValueKey('calsync-history-row')), findsNWidgets(2));
      expect(find.text('Me เชื่อมต่อบัญชี'), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const ValueKey('calsync-history')))).pop();
      await settle(tester, 4);

      await tester.tap(find.byKey(const ValueKey('calsync-account-8')));
      await settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('calsync-act-resync')));
      await settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('calsync-resync-rebuild')));
      await settle(tester, 6);
      expect(bodyOf(a.calls.lastWhere((c) => c.path.endsWith('/resync')))['mode'], 'rebuild');
      await drain(tester);
    });

    testWidgets('admins get a way into everyone\'s accounts', (tester) async {
      await pump(tester, const CalendarSyncScreen(), {
        'GET /api/calendar-sync/config': {..._cfg, 'is_admin': true},
        'GET /api/calendar-sync': {'list': <Object>[]},
      });
      expect(find.byKey(const ValueKey('calsync-admin-entry')), findsOneWidget);
      await drain(tester);
      await pump(tester, const CalendarSyncScreen(), {
        'GET /api/calendar-sync/config': _cfg,
        'GET /api/calendar-sync': {'list': <Object>[]},
      });
      expect(find.byKey(const ValueKey('calsync-admin-entry')), findsNothing);
      await drain(tester);
    });
  });

  group('admin screen', () {
    final rows = [
      _conn(id: 8, status: 'error', mine: false, email: 'somchai@example.test', owner: {'id': 5, 'name': 'Somchai'}, lastError: 'token_invalid'),
      _conn(id: 9, owner: {'id': 1, 'name': 'Admin A'}),
    ];
    Map<String, Object?> replies({int total = 2}) => {
          'GET /api/calendar-sync/config': {..._cfg, 'is_admin': true},
          'GET /api/calendar-sync': {
            'list': rows,
            'total': total,
            'summary': {'total': 2, 'active': 1, 'error': 1, 'pending_setup': 0, 'paused': 0, 'syncing': 0},
          },
          'POST /api/calendar-sync/8/remind-reconnect': {'id': 8, 'notified': true},
          'PUT /api/calendar-sync/business-settings': {'enabled': false},
        };

    testWidgets('KPIs filter on the server; search; load more', (tester) async {
      final a = await pump(tester, const CalendarSyncAdminScreen(), replies(total: 40), role: 'admin');
      expect(find.byKey(const ValueKey('calsync-adm-row-8')), findsOneWidget);
      expect(find.text('Somchai'), findsOneWidget);
      final first = a.calls.lastWhere((c) => c.path == '/api/calendar-sync');
      expect(first.queryParameters['all'], '1');
      expect(first.queryParameters.containsKey('status'), isFalse);

      await tester.tap(find.byKey(const ValueKey('calsync-adm-kpi-error')));
      await settle(tester, 4);
      expect(a.calls.lastWhere((c) => c.path == '/api/calendar-sync').queryParameters['status'], 'error');

      await tester.enterText(find.byKey(const ValueKey('calsync-adm-search')), 'som');
      await settle(tester, 6);
      expect(a.calls.lastWhere((c) => c.path == '/api/calendar-sync').queryParameters['q'], 'som');

      await tester.ensureVisible(find.byKey(const ValueKey('calsync-adm-more')));
      await tester.tap(find.byKey(const ValueKey('calsync-adm-more')));
      await settle(tester, 4);
      expect(a.calls.lastWhere((c) => c.path == '/api/calendar-sync').queryParameters['offset'], '2');
      await drain(tester);
    });

    testWidgets('remind the owner (then "asked recently"), and turn sync off for the business', (tester) async {
      final a = await pump(tester, const CalendarSyncAdminScreen(), replies(), role: 'admin');
      await tester.tap(find.byKey(const ValueKey('calsync-adm-menu-8')));
      await settle(tester, 4);
      expect(find.byKey(const ValueKey('calsync-adm-act-remind')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('calsync-adm-act-remind')));
      await settle(tester, 6);
      expect(a.callKeys, contains('POST /api/calendar-sync/8/remind-reconnect'));
      expect(find.text('แจ้งเจ้าของบัญชีให้เชื่อมต่อใหม่แล้ว'), findsOneWidget);

      a.errorsFor['POST /api/calendar-sync/8/remind-reconnect'] = {'error_code': 'CALENDAR_REMIND_TOO_SOON', 'message': 'soon'};
      a.statusFor['POST /api/calendar-sync/8/remind-reconnect'] = 429;
      await tester.tap(find.byKey(const ValueKey('calsync-adm-menu-8')));
      await settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('calsync-adm-act-remind')));
      await settle(tester, 6);
      expect(find.textContaining('แจ้งเจ้าของบัญชีไปแล้วเมื่อไม่นานนี้'), findsOneWidget);

      // own account: no remind
      await tester.tap(find.byKey(const ValueKey('calsync-adm-menu-9')));
      await settle(tester, 4);
      expect(find.byKey(const ValueKey('calsync-adm-act-remind')), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await settle(tester, 4);

      await tester.tap(find.byKey(const ValueKey('calsync-adm-business-switch')));
      await settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('calsync-adm-off-confirm')));
      await settle(tester, 6);
      expect(bodyOf(a.calls.lastWhere((c) => c.path.endsWith('/business-settings')))['enabled'], isFalse);
      await drain(tester);
    });
  });

  testWidgets('router: sign-in return in this business drops business_id; another business is held for the Space switch', (tester) async {
    SharedPreferences.setMockInitialValues({'getting_started_done': true});
    FlutterSecureStorage.setMockInitialValues({});
    final config = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({
      'GET /api/health': {'status': 'ok'},
      'GET /api/calendar-sync/config': _cfg,
      'GET /api/calendar-sync': {'list': <Object>[]},
      'GET /api/calendar-sync/8': _conn(status: 'pending_setup'),
    }));
    config.debugOverrideSession(const SessionState(
      accessToken: 't',
      userId: '2',
      businessId: '1',
      businessName: '[QA] Biz',
      packageCode: 'crm',
      menusLoaded: true,
      menuKeys: ['calendar'],
    ));
    await tester.runAsync(() => config.saveShellConfig(const ShellTabsConfig(roles: ['sales'])));
    late GoRouter router;
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: config,
      child: Builder(builder: (context) {
        router = createAppRouter(config);
        return MaterialApp.router(routerConfig: router);
      }),
    ));
    String loc() => router.routerDelegate.currentConfiguration.uri.toString();
    router.go('/main');
    await tester.pump(const Duration(seconds: 1));

    router.go('/calendar-sync?setup=8&business_id=1');
    await tester.pump(const Duration(milliseconds: 500));
    expect(loc(), '/calendar-sync?setup=8');
    expect(PushNavigation.instance.pending, isNull);

    // web page link from a notification e-mail / App Link
    router.go('/calendar/calendar-sync?id=8&business_id=1');
    await tester.pump(const Duration(milliseconds: 500));
    expect(loc(), '/calendar-sync?id=8');

    // another business with no Space here: remembered, then opened in this one (screen explains if it is not found)
    router.go('/calendar-sync?setup=8&business_id=77');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(PushNavigation.instance.pending, isNull, reason: 'taken by the router');
    expect(router.routerDelegate.currentConfiguration.matches.last.matchedLocation, AppRoutes.calendarSync);
    final pushed = router.routerDelegate.currentConfiguration.matches.last;
    expect(pushed is ImperativeRouteMatch ? pushed.matches.uri.toString() : '', '/calendar-sync?setup=8');
    expect(router.routerDelegate.currentConfiguration.matches.first.matchedLocation, isNot(AppRoutes.calendarSync), reason: 'opened on top, back returns into the app');

    RealtimeService.instance.disconnect();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });
}
