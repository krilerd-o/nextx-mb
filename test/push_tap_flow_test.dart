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

import 'package:nextx_mobile/services/device_push_service.dart' show launchPush;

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

Future<AppConfig> _config(WidgetTester tester, [Map<String, Object?> replies = const {}]) async {
  SharedPreferences.setMockInitialValues({'getting_started_done': true});
  FlutterSecureStorage.setMockInitialValues({});
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
  config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({'GET /api/health': {'status': 'ok'}, ...replies}));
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

  // Camp only (no Team Chat permission): the users who landed on home.
  SessionState campOnly({String biz = '1'}) => SessionState(
        accessToken: 't',
        userId: '2',
        businessId: biz,
        businessName: '[QA] Biz',
        packageCode: 'crm',
        menusLoaded: true,
        menuKeys: const ['camp', 'lead'],
      );

  Future<(AppConfig, GoRouter)> campApp(WidgetTester tester, [Map<String, Object?> replies = const {}]) async {
    tester.view.physicalSize = const Size(412, 915) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final config = await _config(tester, replies);
    config.debugOverrideSession(campOnly());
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
    await _settle(tester);
    return (config, router);
  }

  Future<void> waitFor(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 60 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('camp links without a room open Camp / the canvas for a Camp-only user', (tester) async {
    final (_, router) = await campApp(tester);
    await _tap(tester, {'type': 'notification', 'url': '/camp', 'event': 'chat_room_update', 'business_id': '1'});
    expect(_top(router), '/camp');
    await _tap(tester, {'type': 'notification', 'url': '/camp?view=canvases&canvas=4&m=1', 'business_id': '1'});
    expect(_top(router), '/camp/canvas/4');
    await _tap(tester, {'type': 'notification', 'url': '/community-chat?room=6&mid=1', 'id': '6', 'business_id': '1'});
    expect(_top(router), '/camp/6');
    // Links saved outside the app (widgets, older notifications).
    router.push('/chat/9?mid=3');
    await _settle(tester);
    expect(_top(router), '/camp/9');
    router.push('/chat');
    await _settle(tester);
    expect(_top(router), '/camp');
    await _end(tester);
  });

  group('push of another business of this account', () {
    Map<String, Object?> biz(List<int> ids) => {
          'GET /api/me/businesses': [for (final id in ids) {'business_id': id, 'business_name': '[QA] Biz $id'}],
          'GET /api/businesses/2/packages': [{'id': 5, 'code': 'crm', 'enabled': true}],
          'GET /api/me': {'user': {'id': 2}},
          'GET /api/me/menus': {'menu_keys': ['camp', 'lead']},
        };
    const push = {'type': 'notification', 'url': '/camp?room=7&mid=5', 'id': '7', 'business_id': '2'};

    testWidgets('member: switches there, then opens the room', (tester) async {
      final (config, router) = await campApp(tester, biz([1, 2]));
      await _tap(tester, push);
      await waitFor(tester, () => _top(router) == '/camp/7');
      expect(config.session.businessId, '2');
      expect(_top(router), '/camp/7');
      expect(PushNavigation.instance.pending, isNull);
      await _end(tester);
    });

    testWidgets('a page is open: asks first; cancel stays where it was', (tester) async {
      final (config, router) = await campApp(tester, biz([1, 2]));
      router.push('/crm/lead/1');
      await _settle(tester);
      await _tap(tester, push);
      await waitFor(tester, () => find.byKey(const ValueKey('push-switch-confirm')).evaluate().isNotEmpty);
      expect(find.byKey(const ValueKey('push-switch-confirm')), findsOneWidget);
      await tester.tap(find.text('ยกเลิก'));
      await waitFor(tester, () => PushNavigation.instance.pending == null);
      expect(config.session.businessId, '1');
      expect(_top(router), '/crm/lead/1');

      await _tap(tester, push);
      await waitFor(tester, () => find.byKey(const ValueKey('push-switch-confirm')).evaluate().isNotEmpty);
      await tester.tap(find.text('สลับธุรกิจ'));
      await waitFor(tester, () => _top(router) == '/camp/7');
      expect(config.session.businessId, '2');
      expect([for (final m in router.routerDelegate.currentConfiguration.matches) m.matchedLocation], ['/main', '/camp/7'], reason: "the old business's page is closed");
      await _end(tester);
    });

    testWidgets('not a member, or the list cannot load: stays in this business, says why', (tester) async {
      final (config, router) = await campApp(tester, biz([1]));
      await _tap(tester, push);
      await waitFor(tester, () => _top(router) == '/notifications');
      await _settle(tester);
      expect(config.session.businessId, '1');
      expect(_top(router), '/notifications');
      expect(find.text('แจ้งเตือนนี้เป็นของธุรกิจที่คุณไม่มีสิทธิ์เข้า'), findsWidgets);
      await _end(tester);
    });

    testWidgets('server error: stays in this business, says why', (tester) async {
      final (config, router) = await campApp(tester);
      await _tap(tester, push);
      await waitFor(tester, () => _top(router) == '/notifications');
      await _settle(tester);
      expect(config.session.businessId, '1');
      expect(find.text('สลับไปธุรกิจของแจ้งเตือนนี้ไม่สำเร็จ ลองอีกครั้ง'), findsWidgets);
      await _end(tester);
    });
  });

  group('push that arrived without its link', () {
    Map<String, Object?> row(int id, String link, {String title = '**เอ** ใน ทีมขาย'}) =>
        {'id': id, 'type': 'chat', 'title': title, 'body': 'สวัสดี', 'link_path': link, 'created_at': '2026-12-28T03:00:00Z'};
    Future<GoRouter> tapNoLink(WidgetTester tester, List<Object?> rows) async {
      final (_, router) = await campApp(tester, {'GET /api/notifications': {'items': rows}});
      await tester.runAsync(() => handlePushTap({}, source: 'fcm', title: 'เอ ใน ทีมขาย', body: 'สวัสดี'));
      await waitFor(tester, () => _top(router).startsWith('/camp'));
      return router;
    }

    testWidgets('the bell row with the same text opens', (tester) async {
      expect(_top(await tapNoLink(tester, [row(1, '/camp?room=3', title: 'อื่น'), row(2, '/camp?room=7&mid=5')])), '/camp/7');
      await _end(tester);
    });

    testWidgets('no such row: the bell, no guess', (tester) async {
      expect(_top(await tapNoLink(tester, [row(1, '/camp?room=3', title: 'อื่น')])), '/notifications');
      await _end(tester);
    });

    testWidgets('two rows with the same text and different rooms: the bell', (tester) async {
      expect(_top(await tapNoLink(tester, [row(1, '/camp?room=3'), row(2, '/camp?room=7')])), '/notifications');
      await _end(tester);
    });
  });

  test('iOS launch push: asked again until the system hands it over', () async {
    var n = 0;
    Future<String?> read() async => ++n < 3 ? null : 'm';
    expect(await launchPush(read, retry: true, waitsMs: const [1, 1, 1]), 'm');
    n = 0;
    expect(await launchPush(read, retry: false), isNull);
  });

  test('last tap is kept over a restart without its text', () async {
    SharedPreferences.setMockInitialValues({});
    PushTapLog.instance.record('fcm', {'url': '/camp?room=7', 'title': 'ลับ'}, '/camp/7');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final saved = (await SharedPreferences.getInstance()).getString('push_last_tap_v1')!;
    expect(saved, isNot(contains('ลับ')));
    PushTapLog.instance.last = null;
    await PushTapLog.instance.restore();
    expect(PushTapLog.instance.last!.location, '/camp/7');
    expect(PushTapLog.instance.last!.data.keys, contains('url'));
  });
}
