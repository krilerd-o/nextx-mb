// A tapped notification must open its page through the real router (not only be remembered).
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/app_router.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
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
  menuKeys: ['lead', 'calendar', 'hr'],
);

void main() {
  testWidgets('tap while the app is open → the router pushes the notification page', (tester) async {
    SharedPreferences.setMockInitialValues({'getting_started_done': true});
    FlutterSecureStorage.setMockInitialValues({});
    final config = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({'GET /api/health': {'status': 'ok'}}));
    config.debugOverrideSession(_session);
    await tester.runAsync(() => config.saveShellConfig(const ShellTabsConfig(roles: ['sales'])));
    late GoRouter router;
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: config,
      child: Builder(builder: (context) {
        router = createAppRouter(config);
        return MaterialApp.router(routerConfig: router);
      }),
    ));
    router.go('/main');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);

    PushNavigation.instance.remember('/calendar');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull, reason: 'GoRouter.of(context) inside the redirect used to throw here');
    expect(router.routerDelegate.currentConfiguration.matches.last.matchedLocation, '/calendar', reason: 'opened on top of home');
    expect(PushNavigation.instance.pending, isNull);

    RealtimeService.instance.disconnect();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  test('deep links: shared calendar, activity approval result, user transfer, AI conversation', () {
    expect(notificationDeepLinkFromData({'url': '/calendar?show_person=55', 'id': '55'}), '/calendar');
    expect(notificationDeepLinkFromData({'url': '/modules/activity/view/901', 'id': '901'}), '/calendar/901');
    expect(notificationDeepLinkFromData({'url': '/business/12', 'type': 'notification'}), '/notifications');
    expect(notificationDeepLinkFromData({'url': '/hr/attendance', 'extra': 'hr_checkout_reminder'}), '/hr/attendance');
  });
}
