// Real tap scenarios: a record page is open, a second tap, a tap at cold start
// (remembered before the session is ready), a tap whose data only has link_path.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/app_router.dart';
import 'package:nextx_mobile/core/navigation/push_tap.dart';
import 'package:nextx_mobile/core/push_navigation.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/shell_tabs.dart';
import 'package:nextx_mobile/services/realtime_service.dart';

import 'support/fake_api.dart';

const _session = SessionState(
  accessToken: 't',
  userId: '2',
  businessId: '1',
  businessName: '[QA] Biz',
  packageCode: 'crm',
  menusLoaded: true,
  menuKeys: ['lead', 'case', 'job', 'quotation', 'calendar', 'hr', 'camp', 'chat'],
);

String _top(GoRouter r) => r.routerDelegate.currentConfiguration.matches.last.matchedLocation;

Future<GoRouter> _app(WidgetTester tester, AppConfig config) async {
  late GoRouter router;
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: Builder(builder: (context) {
      router = createAppRouter(config);
      return MaterialApp.router(routerConfig: router);
    }),
  ));
  return router;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _tap(WidgetTester tester, Map<String, dynamic> data) async {
  await tester.runAsync(() => handlePushTap(data, source: 'test'));
  await _settle(tester);
}

Future<void> _end(WidgetTester tester) async {
  RealtimeService.instance.disconnect();
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 2));
}

Future<AppConfig> _config(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({'getting_started_done': true});
  FlutterSecureStorage.setMockInitialValues({});
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
  config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({'GET /api/health': {'status': 'ok'}}));
  return config;
}

void main() {
  testWidgets('record page open → tap another notification → it opens on top; a second tap too', (tester) async {
    final config = await _config(tester);
    config.debugOverrideSession(_session);
    await tester.runAsync(() => config.saveShellConfig(const ShellTabsConfig(roles: ['sales'])));
    final router = await _app(tester, config);
    router.go('/main');
    await _settle(tester);
    router.push('/crm/lead/1');
    await _settle(tester);
    expect(_top(router), '/crm/lead/1');

    await _tap(tester, {'type': 'notification', 'url': '/modules/case?open=30', 'id': '30', 'business_id': '1'});
    expect(_top(router), '/crm/case/30');
    expect(PushNavigation.instance.pending, isNull);

    await _tap(tester, {'type': 'notification', 'url': '/modules/job/view/7', 'id': '7', 'extra': 'job_forward', 'business_id': '1'});
    expect(_top(router), '/fsm/job/7');

    // Old transport keys only (link_path / link_id).
    await _tap(tester, {'link_path': '/modules/quotation/view/9', 'link_id': '9'});
    expect(_top(router), '/crm/quotation/9');

    await _tap(tester, {'type': 'notification', 'url': '/camp?room=7&mid=56&panel=thread&thread=55', 'id': '7'});
    expect(_top(router), '/camp/7');
    expect(tester.takeException(), isNull);
    await _end(tester);
  });

  testWidgets('cold start: tap remembered before the session is ready → opens once signed in', (tester) async {
    final config = await _config(tester);
    // The launch tap arrives before the session / router are ready.
    await tester.runAsync(() => handlePushTap({'type': 'notification', 'url': '/modules/case/view/95', 'id': '95', 'business_id': '1'}, source: 'fcm-launch'));
    final router = await _app(tester, config);
    await _settle(tester);
    expect(PushNavigation.instance.pending, '/crm/case/95', reason: 'kept until signed in');
    config.debugOverrideSession(_session);
    await tester.runAsync(() => config.saveShellConfig(const ShellTabsConfig(roles: ['sales'])));
    await _settle(tester);
    await _settle(tester);
    expect(_top(router), '/crm/case/95');
    expect(PushNavigation.instance.pending, isNull);
    await _end(tester);
  });
}
