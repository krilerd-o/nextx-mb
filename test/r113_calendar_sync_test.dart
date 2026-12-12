import 'dart:convert';

import 'package:dio/dio.dart' show RequestOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/calendar_sync_models.dart';
import 'package:nextx_mobile/core/navigation/route_access.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/calendar/calendar_sync_screen.dart';

import 'support/fake_api.dart';

Map<String, dynamic> bodyOf(RequestOptions c) => Map<String, dynamic>.from(c.data is String ? jsonDecode(c.data as String) as Map : c.data as Map);

const _cfg = {
  'google': {'configured': true},
  'outlook': {'configured': true},
  'enabled': true,
  'is_admin': false,
};

Map<String, Object?> _conn({int id = 8, String status = 'pending_setup', Map<String, Object?>? job}) => {
      'id': id,
      'provider': 'outlook',
      'email': 'me@outlook.example',
      'status': status,
      'last_sync_at': null,
      'settings': {'direction': 'both', 'default_activity_type': 'Meeting', 'past_days': 30, 'future_days': 180, 'private_mode': 'busy'},
      'sources': [
        {'id': 3, 'name': 'Calendar', 'is_primary': true, 'enabled': false},
        {'id': 4, 'name': 'Holidays', 'is_primary': false, 'enabled': false},
      ],
      'sync_job': job,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> settle(WidgetTester t, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  Future<FakeNextxAdapter> pump(WidgetTester tester, Widget home, Map<String, Object?> replies, {Size size = const Size(420, 1400)}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async => null);
    final adapter = FakeNextxAdapter(replies);
    final config = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    config.debugOverrideSession(SessionState(accessToken: 't', userId: '1', businessId: '1', businessRole: 'member', menusLoaded: true, menuKeys: const ['calendar']));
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

  test('setup body keeps settings the app does not show, and sends the chosen calendars', () {
    final c = CalConnection.fromJson(Map<String, dynamic>.from(_conn()));
    final body = calSetupBody(c, sources: [c.sources[0].copyWith(enabled: true), c.sources[1]], direction: 'pull', defaultType: 'Visit', pastDays: 7, futureDays: 90);
    final s = body['settings'] as Map;
    expect(s['private_mode'], 'busy');
    expect(s['direction'], 'pull');
    expect(s['default_activity_type'], 'Visit');
    expect((body['sources'] as List).map((e) => (e as Map)['enabled']).toList(), [true, false]);
    expect(calStatusLook(c).$1, 'รอตั้งค่า');
    expect(calStatusLook(CalConnection.fromJson(Map<String, dynamic>.from(_conn(status: 'active', job: {'status': 'running', 'done': 4})))).$1, 'กำลังซิงก์…');
  });

  test('the sign-in return link is a calendar route (needs the calendar menu)', () {
    expect(requiredMenusFor('/calendar-sync'), isNotNull);
    expect(requiredMenusFor('/calendar-sync')!.contains('calendar'), isTrue);
  });

  testWidgets('back from sign-in with ?setup= opens the setup sheet; saving shows "back to calendar"', (tester) async {
    var popped = false;
    final a = await pump(
      tester,
      Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            onPressed: () async {
              await Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const CalendarSyncScreen(setupId: '8')));
              popped = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
      {
        'GET /api/calendar-sync/config': _cfg,
        'GET /api/calendar-sync': {'list': [_conn()]},
        'GET /api/calendar-sync/8': _conn(),
        'PUT /api/calendar-sync/8/setup': _conn(status: 'active'),
      },
    );
    await tester.tap(find.text('open'));
    await settle(tester, 12);
    expect(find.byKey(const ValueKey('calsync-save')), findsOneWidget, reason: 'setup sheet opens by itself');
    // primary calendar is on by default; pick "Visit" and import only
    expect(tester.widget<SwitchListTile>(find.byKey(const ValueKey('calsync-src-3'))).value, isTrue);
    await tester.tap(find.byKey(const ValueKey('calsync-type-Visit')));
    await tester.tap(find.byKey(const ValueKey('calsync-dir-pull')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('calsync-save')));
    await settle(tester, 12);
    final put = a.calls.lastWhere((c) => c.method == 'PUT');
    final body = bodyOf(put);
    expect((body['settings'] as Map)['default_activity_type'], 'Visit');
    expect((body['settings'] as Map)['direction'], 'pull');
    expect(((body['sources'] as List).first as Map)['enabled'], isTrue);
    expect(find.byKey(const ValueKey('calsync-notice-calendar')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('calsync-notice-calendar')));
    await settle(tester, 4);
    expect(popped, isTrue, reason: 'back to the calendar screen below');
    await drain(tester);
  });

  testWidgets('connect asks the server for an app return; sync off hides connect', (tester) async {
    final a = await pump(tester, const CalendarSyncScreen(), {
      'GET /api/calendar-sync/config': _cfg,
      'GET /api/calendar-sync': {'list': <Object>[]},
      'POST /api/calendar-sync/google/auth-start': {'authUrl': 'https://accounts.example/o'},
    });
    expect(find.byKey(const ValueKey('calsync-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('calsync-back-to-calendar')), findsOneWidget);
    expect(find.byKey(const ValueKey('calsync-back-bottom')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('calsync-connect')));
    await settle(tester, 4);
    await tester.tap(find.byKey(const ValueKey('calsync-pick-google')));
    await settle(tester, 6);
    final start = a.calls.lastWhere((c) => c.path.endsWith('/auth-start'));
    expect(bodyOf(start)['app'], isTrue);
    await drain(tester);

    await pump(tester, const CalendarSyncScreen(), {
      'GET /api/calendar-sync/config': {..._cfg, 'enabled': false},
      'GET /api/calendar-sync': {'list': [_conn(status: 'active')]},
    });
    expect(find.byKey(const ValueKey('calsync-disabled')), findsOneWidget);
    expect(find.byKey(const ValueKey('calsync-connect')), findsNothing);
    expect(find.byKey(const ValueKey('calsync-account-8')), findsOneWidget);
    await drain(tester);
  });

  testWidgets('sign-in error from the server is shown; account actions pause and disconnect', (tester) async {
    final a = await pump(tester, const CalendarSyncScreen(oauthError: 'access_denied'), {
      'GET /api/calendar-sync/config': _cfg,
      'GET /api/calendar-sync': {'list': [_conn(status: 'active')]},
      'POST /api/calendar-sync/8/pause': _conn(status: 'paused'),
      'POST /api/calendar-sync/8/disconnect': {'id': 8, 'status': 'disconnected'},
    });
    expect(find.textContaining('ยกเลิกการให้สิทธิ์'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('calsync-account-8')));
    await settle(tester, 4);
    await tester.tap(find.byKey(const ValueKey('calsync-act-pause')));
    await settle(tester, 6);
    expect(a.callKeys, contains('POST /api/calendar-sync/8/pause'));
    await tester.tap(find.byKey(const ValueKey('calsync-account-8')));
    await settle(tester, 4);
    await tester.tap(find.byKey(const ValueKey('calsync-act-disconnect')));
    await settle(tester, 4);
    await tester.tap(find.byKey(const ValueKey('calsync-disc-keep')));
    await settle(tester, 6);
    final d = a.calls.lastWhere((c) => c.path.endsWith('/disconnect'));
    expect(bodyOf(d)['delete_activities'], isFalse);
    await drain(tester);
  });
}
