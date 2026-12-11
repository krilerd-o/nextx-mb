import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/device_widgets/device_widget_sync.dart';
import 'package:nextx_mobile/core/recent_records.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/dashboard/device_widget_help_sheet.dart';

import 'support/fake_api.dart';

/// Native side of "nx/device_widgets" (Android NxWidgetChannel.kt / iOS AppDelegate) as a fake.
class _FakeNative {
  List<String> placed = const ['today', 'recent'];
  String? token;
  Map<String, Object?>? status;
  final calls = <MethodCall>[];

  Future<Object?> handle(MethodCall c) async {
    calls.add(c);
    final a = (c.arguments as Map?)?.cast<String, Object?>() ?? const {};
    switch (c.method) {
      case 'placed':
        return placed;
      case 'hasToken':
        return token != null;
      case 'configure':
        token = a['token'] as String?;
        return true;
      case 'clear':
        token = null;
        return true;
      case 'canPin':
        return true;
      case 'pin':
        return a['id'] == 'today';
      case 'status':
        return status;
      default:
        return true;
    }
  }

  List<String> get methods => [for (final c in calls) c.method];
  MethodCall? last(String m) => calls.lastWhere((c) => c.method == m, orElse: () => const MethodCall('none'));
}

const _channel = MethodChannel('nx/device_widgets');

/// Calls made by the widget code (AppConfig's own health check is not ours).
List<String> keys(FakeNextxAdapter a) => [for (final k in a.callKeys) if (k != 'GET /api/health') k];

const _session = SessionState(accessToken: 't', userId: '1', businessId: '7', displayName: 'QA', menusLoaded: true, menuKeys: ['attendance', 'calendar']);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeNative native;
  late DeviceWidgetSync sync;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    native = _FakeNative();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, native.handle);
    sync = DeviceWidgetSync.forTest(_channel);
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));

  AppConfig config(FakeNextxAdapter adapter) {
    final c = AppConfig();
    c.debugOverrideSession(_session);
    c.apiClient.debugSetHttpAdapter(adapter);
    return c;
  }

  /// A config whose own start-up load has finished (it would replace the session afterwards).
  Future<AppConfig> readyConfig(FakeNextxAdapter adapter) async {
    final c = AppConfig();
    for (var i = 0; i < 100 && !c.isReady; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    c.debugOverrideSession(_session);
    c.apiClient.debugSetHttpAdapter(adapter);
    return c;
  }

  Map<String, Object?> replies() => {
        'POST /api/me/widget-token': {'token': 'nxw_abc', 'business_id': 7},
        'GET /api/widgets/data': {
          'list': [
            {'id': 'today', 'template': 'stat', 'title': 'วันนี้', 'updated_at': '2026-12-05T01:00:00Z', 'deeplink': '/hr/attendance', 'stat': {'value': 'ยังไม่ลงเวลาเข้า'}, 'punch': {'state': 'in', 'label': 'เข้างาน'}},
          ],
        },
        'DELETE /api/me/widget-token': {'revoked': 1},
        'PUT /api/widgets/ai-summary': {'saved': true},
      };

  test('no widget on the phone → no token, no request (zero cost)', () async {
    native.placed = const [];
    final adapter = FakeNextxAdapter(replies());
    final c = config(adapter);
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's');
    expect(keys(adapter), isEmpty);
    expect(native.methods, ['placed']);
  });

  test('first sync: mints a token once, configures native, pushes data for placed ids; next time no token call', () async {
    final adapter = FakeNextxAdapter(replies());
    final c = config(adapter);
    await RecentRecords.instance.add('s', module: 'account', id: '5', title: 'ACME');
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's');
    expect(keys(adapter), ['POST /api/me/widget-token', 'GET /api/widgets/data']);
    final tokenCall = adapter.calls.firstWhere((c) => c.path == '/api/me/widget-token');
    expect((tokenCall.data as Map)['platform'], isNotEmpty);
    expect(((tokenCall.data as Map)['device_id'] as String).length, 32);
    expect(adapter.calls.firstWhere((c) => c.path == '/api/widgets/data').queryParameters['ids'], 'today,recent');
    expect(native.token, 'nxw_abc');
    expect((native.last('configure')!.arguments as Map)['baseUrl'], 'https://x.test');
    final saved = jsonDecode((native.last('saveData')!.arguments as Map)['list'] as String) as List;
    expect(saved.single['id'], 'today');
    final recent = jsonDecode((native.last('saveRecent')!.arguments as Map)['rows'] as String) as List;
    expect(recent.first, containsPair('title', 'ACME'));
    expect(recent.first, containsPair('sub', 'บัญชี'));
    expect(recent.first, containsPair('deeplink', '/crm/account/5'));
    // Drawn like the Home "เปิดล่าสุด" card: module icon, colour, label, time and link.
    expect(recent.first, containsPair('icon', isNotEmpty));
    expect(recent.first, containsPair('color', startsWith('#')));
    expect(recent.first, containsPair('link', '/crm/account/5'));
    expect(recent.first.keys, containsAll(['label', 'time']));

    // within a minute: nothing; forced (pull to refresh): data only, same token
    adapter.calls.clear();
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's');
    expect(keys(adapter), isEmpty, reason: 'debounced');
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's', force: true);
    expect(keys(adapter), ['GET /api/widgets/data']);
  });

  test('charts: the allowed list goes to the phone picker even before a widget is placed; chart keys are fetched like sections', () async {
    native.placed = const [];
    final adapter = FakeNextxAdapter(replies());
    final c = config(adapter);
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's', allowedCharts: const ['chart_activity']);
    expect((native.last('setCharts')!.arguments as Map)['allowed'], ['chart_activity']);
    expect(keys(adapter), isEmpty);
    native.placed = const ['today', 'chart_activity:week'];
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's', force: true);
    expect(adapter.calls.firstWhere((c) => c.path == '/api/widgets/data').queryParameters['ids'], 'today,chart_activity:week');
  });

  test('another business → a new token for it', () async {
    final adapter = FakeNextxAdapter(replies());
    final c = config(adapter);
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's');
    adapter.calls.clear();
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '8', recentScope: 's', force: true);
    expect(keys(adapter).first, 'POST /api/me/widget-token');
  });

  test('logout revokes the token and empties the widgets; AI summary only when that widget is placed', () async {
    final adapter = FakeNextxAdapter(replies());
    final c = config(adapter);
    await sync.saveAiSummary(c.apiClient, '- a');
    expect(keys(adapter), isEmpty, reason: 'ai widget not placed');
    native.placed = const ['ai'];
    await sync.saveAiSummary(c.apiClient, '- a\n- b');
    expect(keys(adapter), ['PUT /api/widgets/ai-summary']);
    expect((adapter.calls.lastWhere((c) => c.path == '/api/widgets/ai-summary').data as Map)['text'], '- a\n- b');

    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's');
    adapter.calls.clear();
    await sync.signOut(c.apiClient);
    expect(keys(adapter), ['DELETE /api/me/widget-token']);
    expect(native.token, isNull);
    expect(native.methods, contains('clear'));
  });

  test('deep links for records opened from the widget', () {
    expect(DeviceWidgetSync.recordDeepLink('lead', '3'), '/crm/lead/3');
    expect(DeviceWidgetSync.recordDeepLink('job', '9'), '/jobs/9');
    expect(DeviceWidgetSync.recordDeepLink('activity', '4'), '/calendar/4');
  });

  testWidgets('help sheet lists the allowed widgets and pins one (Android)', (tester) async {
    final adapter = FakeNextxAdapter(replies());
    final c = config(adapter);
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: c,
      child: MaterialApp(
        home: Builder(builder: (ctx) => Scaffold(body: TextButton(onPressed: () => showDeviceWidgetHelp(ctx, sync: sync, isIos: false), child: const Text('open')))),
      ),
    ));
    await tester.pump();
    c.debugOverrideSession(_session); // the secure-storage load ran after the first override
    await tester.pump();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('device-widget-help')), findsOneWidget);
    expect(find.byKey(const ValueKey('device-widget-today')), findsOneWidget, reason: 'attendance menu');
    expect(find.byKey(const ValueKey('device-widget-upcoming')), findsOneWidget, reason: 'calendar menu');
    expect(find.byKey(const ValueKey('device-widget-sales')), findsNothing, reason: 'no deal / quotation menu');
    await tester.tap(find.byKey(const ValueKey('device-widget-pin-today')));
    await tester.pumpAndSettle();
    expect((native.last('pin')!.arguments as Map)['id'], 'today');
    // charts: only the allowed ones, pinned with their default period
    expect(find.byKey(const ValueKey('device-widget-chart_activity')), findsOneWidget, reason: 'calendar menu');
    expect(find.byKey(const ValueKey('device-widget-chart_won')), findsNothing, reason: 'no deal menu');
    await tester.ensureVisible(find.byKey(const ValueKey('device-widget-pin-chart_activity')));
    await tester.tap(find.byKey(const ValueKey('device-widget-pin-chart_activity')));
    await tester.pumpAndSettle();
    expect((native.last('pin')!.arguments as Map)['id'], 'chart_activity:week');
    await tester.pump(const Duration(seconds: 20)); // the after-pin wait for the chart (never placed here)
  });

  test('a failed data request is kept with its code and message (was only printed)', () async {
    final adapter = FakeNextxAdapter(replies(), statusFor: {'GET /api/widgets/data': 503}, errorsFor: {
      'GET /api/widgets/data': {'error_code': 'WIDGET_503_BUSY', 'message': 'ระบบไม่ว่าง'},
    });
    final c = config(adapter);
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's');
    final r = sync.lastResult.value!;
    expect(r.ok, isFalse);
    expect(r.code, 503);
    expect(r.message, contains('ระบบไม่ว่าง'));
    expect(native.methods, isNot(contains('saveData')));

    // the server answers; widgets that failed on its side are reported too
    adapter.errorsFor.clear();
    adapter.statusFor.remove('GET /api/widgets/data');
    adapter.replies['GET /api/widgets/data'] = {
      'list': [
        {'id': 'today', 'view': {}},
        {'id': 'recent', 'error': true, 'empty_text': 'x'},
      ],
    };
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's', force: true);
    expect(sync.lastResult.value!.ok, isFalse);
    expect(sync.lastResult.value!.message, contains('1/2'));
    adapter.replies['GET /api/widgets/data'] = replies()['GET /api/widgets/data'];
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's', force: true);
    expect(sync.lastResult.value!.ok, isTrue);
  });

  test('back in the app: syncs, skipping the one-minute wait when a widget is stuck; app start too', () async {
    final adapter = FakeNextxAdapter(replies());
    final c = await readyConfig(adapter);
    native.status = {'signedIn': false, 'fetchedAt': 0};
    await sync.onResume(c);
    expect(keys(adapter), ['POST /api/me/widget-token', 'GET /api/widgets/data'], reason: 'placed but never loaded');

    adapter.calls.clear();
    native.status = {'signedIn': true, 'fetchedAt': DateTime.now().millisecondsSinceEpoch};
    await sync.onResume(c);
    expect(keys(adapter), isEmpty, reason: 'healthy and synced a moment ago');

    native.status = {'signedIn': true, 'fetchedAt': DateTime.now().millisecondsSinceEpoch, 'errorCode': 500, 'errorAt': DateTime.now().millisecondsSinceEpoch};
    await sync.onResume(c);
    expect(keys(adapter), ['GET /api/widgets/data'], reason: 'the phone\'s last refresh failed');

    // Home's own sync right after (throttled) still hands the chart list to the phone picker
    native.calls.clear();
    await sync.afterHomeLoaded(api: c.apiClient, baseUrl: 'https://x.test', userId: '1', businessId: '7', recentScope: 's', allowedCharts: const ['chart_activity']);
    expect(native.methods, ['setCharts']);
  });

  test('after "add to home screen": waits until the launcher placed it, then syncs', () async {
    final adapter = FakeNextxAdapter(replies());
    final c = await readyConfig(adapter);
    native.placed = const [];
    final done = sync.afterPin(c, 'today', every: const Duration(milliseconds: 5), tries: 50);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(keys(adapter), isEmpty, reason: 'not on the home screen yet');
    native.placed = const ['today'];
    await done;
    expect(keys(adapter), ['POST /api/me/widget-token', 'GET /api/widgets/data']);
    expect(native.methods, contains('saveData'));
  });

  testWidgets('help sheet: status line (failure with its code, then connected) and "sync now"', (tester) async {
    final adapter = FakeNextxAdapter(replies());
    final c = config(adapter);
    native.status = {'signedIn': true, 'fetchedAt': 0, 'errorCode': 403, 'errorAt': DateTime.now().millisecondsSinceEpoch};
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: c,
      child: MaterialApp(home: Scaffold(body: DeviceWidgetStatusBar(sync: sync))),
    ));
    await tester.pump();
    c.debugOverrideSession(_session);
    await tester.pumpAndSettle();
    final text = find.byKey(const ValueKey('device-widget-status-text'));
    expect(tester.widget<Text>(text).data, contains('403'));

    native.status = {'signedIn': true, 'fetchedAt': DateTime(2026, 12, 8, 10, 5).millisecondsSinceEpoch};
    await tester.tap(find.byKey(const ValueKey('device-widget-sync-now')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(keys(adapter), contains('GET /api/widgets/data'));
    expect(tester.widget<Text>(text).data, contains('เชื่อมต่อแล้ว'));
    expect(tester.widget<Text>(text).data, contains('10:05'));

    native.placed = const [];
    sync.resetForTest();
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(text).data, contains('ยังไม่มีวิดเจ็ต'));
    expect(find.byKey(const ValueKey('device-widget-sync-now')), findsNothing);
  });
}
