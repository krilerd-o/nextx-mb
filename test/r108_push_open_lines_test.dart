// Push taps reach their screen (HMS intent link, id-only data, no access) and
// notifications keep their line breaks like the web.
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/html_display.dart';
import 'package:nextx_mobile/core/navigation/app_router.dart';
import 'package:nextx_mobile/core/navigation/push_tap.dart';
import 'package:nextx_mobile/core/push_navigation.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/shell_tabs.dart';
import 'package:nextx_mobile/services/device_push_service.dart';
import 'package:nextx_mobile/services/hms_push.dart';
import 'package:nextx_mobile/services/realtime_service.dart';
import 'package:nextx_mobile/widgets/nx_notification_view.dart';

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

const _grafana = '🔥 *[FIRING:1] Server down*\n'
    '`api-01` ไม่ตอบสนอง\n\n'
    '*Severity:* critical\n'
    '<https://grafana.moai-crm.com/d/x|🔗 ดูใน Grafana>';

Future<GoRouter> _app(WidgetTester tester) async {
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
      return MaterialApp.router(routerConfig: router, scaffoldMessengerKey: appMessengerKey);
    }),
  ));
  router.go('/main');
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  return router;
}

Future<void> _dispose(WidgetTester tester) async {
  RealtimeService.instance.disconnect();
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 2));
}

String _top(GoRouter r) => r.routerDelegate.currentConfiguration.matches.last.matchedLocation;

void main() {
  test('HMS intent link moainext://app/push-open → push data', () {
    final d = pushOpenLinkData(Uri.parse('moainext://app/push-open?url=%2Fcamp%3Froom%3Dr1&id=r1&notification_id=77'));
    expect(d, {'url': '/camp?room=r1', 'id': 'r1', 'notification_id': '77'});
    expect(pushOpenLinkData(Uri.parse('moainext://app/qr-login?x=1')), isNull);
    expect(pushOpenLinkData(Uri.parse('moainext://app/push-open')), isNull);
    // HMS hands the intent back: its keys count as push data.
    final tap = hmsTapData({'uri': 'moainext://app/push-open?url=%2Fcalendar&notification_id=5'});
    expect(tap?['url'], '/calendar');
    expect(tap?['notification_id'], '5');
  });

  test('tap with only notification_id → that notification (list fetches it), tap is logged', () async {
    PushNavigation.instance.take();
    await handlePushTap({'notification_id': '77', 'title': 'x'}, source: 'fcm');
    expect(PushNavigation.instance.take(), '/notifications?id=77');
    final last = PushTapLog.instance.last!;
    expect(last.source, 'fcm');
    expect(last.location, '/notifications?id=77');
    expect(last.data.keys, containsAll(['notification_id', 'title']));
  });

  testWidgets('HMS push-open link opens its page on top of home', (tester) async {
    final router = await _app(tester);
    router.go('/push-open?url=%2Fcalendar&notification_id=9');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(_top(router), '/calendar');
    await _dispose(tester);
  });

  testWidgets('push for a menu the role cannot open → says so (not silent)', (tester) async {
    final router = await _app(tester);
    PushNavigation.instance.remember('/omni-chat');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('ไม่มีสิทธิ์เปิดเมนูนี้'), findsOneWidget);
    expect(_top(router), isNot('/omni-chat'));
    await _dispose(tester);
  });

  test('list text keeps line breaks; chat rows lose mrkdwn marks', () {
    expect(stripHtmlPreview('a<br>b<br><p>c</p><p>d</p>', keepLines: true), 'a\nb\nc\nd');
    expect(stripHtmlPreview('a<br>b'), isNot(contains('\n')));
    final body = notifBodyText({'type': 'chat', 'category': 'chat', 'body': _grafana});
    expect(body, '🔥 [FIRING:1] Server down\napi-01 ไม่ตอบสนอง\n\nSeverity: critical\n🔗 ดูใน Grafana');
    expect(notifBodyText({'type': 'task', 'body': '*x*'}), '*x*');
  });

  test('phone banner expands to every line (BigText)', () {
    final d = foregroundNotificationDetails(body: 'a\nb\nc');
    expect(d.android?.styleInformation, isA<BigTextStyleInformation>());
    expect(foregroundNotificationDetails().android?.styleInformation, isNull);
  });
}
