import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/account_servers.dart';
import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/services/realtime_service.dart';
import 'package:nextx_mobile/widgets/nx_app_header.dart' show NxHubAvatar;
import 'package:nextx_mobile/widgets/profile_drawer/server_sheets.dart';

import 'support/fake_api.dart';
import 'support/profile_harness.dart';

const _here = 'https://moainext.moai-crm.com';
const _bafc = 'https://bafc.moai-crm.com';
const _babc = 'https://babc.moai-crm.com';

Map<String, Object?> _servers(List<Map<String, Object?>> list) => {'list': list, 'self': _here};

Map<String, Object?> _replies(List<Map<String, Object?>> list) => {
      'POST /api/me/servers/sync': _servers(list),
      'GET /api/me/sessions': {'current_sid': 'me', 'list': [{'sid': 'me'}]},
      'GET /api/me/businesses': [
        {'id': 1, 'business_name': 'QA Co', 'role': 'member', 'is_default': true},
      ],
    };

final _all = [
  {'id': 1, 'url': _here, 'sort_order': 0, 'updated_at': '2026-11-01T00:00:00Z'},
  {'id': 2, 'url': _bafc, 'label': 'BAFC', 'color': '#10b981', 'sort_order': 1, 'updated_at': '2026-11-02T00:00:00Z'},
  {'id': 3, 'url': _babc, 'sort_order': 2, 'updated_at': '2026-11-02T00:00:00Z'},
];

/// Login on other servers: [ok] hosts sign in, the rest answer 401.
HttpClientAdapter _otherServers(Set<String> ok) => FakeNextxAdapter({
      for (final h in ok)
        'POST /api/auth/login': {
          'token': 'tok-$h',
          'user': {'id': 70, 'email1': 'qa@example.com', 'first_name': 'QA'},
          'business': {'id': 5, 'business_name': 'Biz on $h'},
        },
      'POST /api/me/servers/sync': _servers(_all),
    });

/// Another server where this account's sign-in ended (401 everywhere but login).
HttpClientAdapter _expiredServer() => FakeNextxAdapter({
      'POST /api/auth/login': {
        'token': 'tok',
        'user': {'id': 70, 'email1': 'qa@example.com', 'first_name': 'QA'},
        'business': {'id': 5, 'business_name': 'Biz'},
      },
    }, statusFor: {'GET /api/notifications/summary': 401, 'POST /api/me/servers/sync': 401});

/// Runs [f] while pumping the test clock (network calls use timers).
Future<T> _run<T>(WidgetTester tester, Future<T> f) async {
  var done = false;
  late T value;
  Object? error;
  f.then((v) {
    value = v;
    done = true;
  }, onError: (Object e) {
    error = e;
    done = true;
  });
  for (var i = 0; i < 400 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  if (error != null) throw error!;
  if (!done) throw StateError('timed out');
  return value;
}

void main() {
  tearDown(() => AppConfig.debugSpaceAdapter = null);

  group('rules', () {
    test('server initials', () {
      expect(serverInitials('moainext'), 'MN');
      expect(serverInitials('bafc'), 'BF');
      expect(serverInitials('babc'), 'BB');
      expect(serverInitials('BA FC'), 'BF');
      expect(serverInitials('QA'), 'QA');
    });

    test('merge: newer wins per url, tombstones kept, ties keep what we had', () {
      final a = [
        AccountServer(url: _bafc, label: 'A', updatedAt: DateTime.utc(2026, 1, 2)),
        AccountServer(url: _babc, updatedAt: DateTime.utc(2026, 1, 2)),
      ];
      final b = [
        AccountServer(url: _bafc, label: 'old', updatedAt: DateTime.utc(2026, 1, 1)),
        AccountServer(url: _babc, removed: true, updatedAt: DateTime.utc(2026, 1, 3)),
        AccountServer(url: _here, updatedAt: DateTime.utc(2026, 1, 1)),
      ];
      final m = mergeAccountServers(a, b);
      expect(m.firstWhere((s) => s.url == _bafc).label, 'A');
      expect(m.firstWhere((s) => s.url == _babc).removed, true);
      expect(m.length, 3);
    });

    test('json: url normalised, bad colour dropped, title from host', () {
      final s = AccountServer.fromJson({'url': 'BAFC.moai-crm.com/api/', 'color': 'red', 'removed': true})!;
      expect(s.url, _bafc);
      expect(s.color, isNull);
      expect(s.title, 'bafc');
      expect(AccountServer.fromJson({'url': ''}), isNull);
    });
  });

  testWidgets('sync: merged list goes to the server; servers not on this phone are offered once', (tester) async {
    final (config, api) = await pumpProfilePage(tester, const Scaffold(), _replies(_all));
    await _run(tester, config.syncAccountServers(offer: true));
    final sent = bodyOf(api, 'POST', '/api/me/servers/sync')['items'] as List;
    expect(sent.map((e) => (e as Map)['url']), contains(_here));
    expect(config.accountServers.map((s) => s.url), [_here, _bafc, _babc]);
    expect(config.accountServersNotOnDevice.map((s) => s.url), [_bafc, _babc]);
    expect(config.hasServerOffer, true);
    expect(config.takeServerOffer()!.length, 2);
    expect(config.hasServerOffer, false);
    // Skipped ones are not offered again.
    await _run(tester, config.skipServerOffer([_bafc, _babc]));
    await _run(tester, config.syncAccountServers(offer: true));
    expect(config.hasServerOffer, false);
    // Known on this phone for the login screen.
    expect(config.knownServers.map((s) => s.url), containsAll([_bafc, _babc]));
  });

  testWidgets('sync: a server removed on another phone (tombstone) is not offered', (tester) async {
    final (config, _) = await pumpProfilePage(tester, const Scaffold(), _replies([
      _all[0],
      {..._all[1], 'removed': true},
    ]));
    await _run(tester, config.syncAccountServers(offer: true));
    expect(config.accountServers.map((s) => s.url), [_here]);
    expect(config.hasServerOffer, false);
  });

  testWidgets('offer sheet: same password works on BAFC → added; BABC refuses → sign in there', (tester) async {
    final (config, _) = await pumpProfilePage(tester, const Scaffold(), _replies(_all), size: const Size(430, 900));
    AppConfig.debugSpaceAdapter = (sp) => _otherServers({if (sp.baseUrl == _bafc) 'bafc'});
    await _run(tester, config.syncAccountServers(offer: true));
    config.debugSetOfferCredentials('qa@example.com', 'secret');
    final ctx = tester.element(find.byType(Scaffold));
    showServerOfferSheet(ctx, config.takeServerOffer()!);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('server-offer')), findsOneWidget);
    expect(find.byKey(const ValueKey('server-offer-bafc.moai-crm.com')), findsOneWidget);
    expect(find.byKey(const ValueKey('server-offer-babc.moai-crm.com')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('server-offer-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('server-offer-added-bafc.moai-crm.com')), findsOneWidget);
    expect(find.byKey(const ValueKey('server-offer-login-babc.moai-crm.com')), findsOneWidget);
    // BAFC is a Space now; the current server is still the active one.
    expect(config.spaces.any((s) => s.baseUrl == _bafc && s.email == 'qa@example.com'), true);
    expect(config.apiBaseUrl, _here);
    expect(config.session.accessToken, 'main-token');
    await tester.tap(find.byKey(const ValueKey('server-offer-close')));
    await tester.pumpAndSettle();
    // The password is gone once the sheet closes.
    expect(config.offerCredentials, isNull);
  });

  testWidgets('offer sheet: unticked servers are skipped next time', (tester) async {
    final (config, _) = await pumpProfilePage(tester, const Scaffold(), _replies(_all), size: const Size(430, 900));
    AppConfig.debugSpaceAdapter = (sp) => _otherServers({'bafc', 'babc'});
    await _run(tester, config.syncAccountServers(offer: true));
    config.debugSetOfferCredentials('qa@example.com', 'secret');
    showServerOfferSheet(tester.element(find.byType(Scaffold)), config.takeServerOffer()!);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('server-offer-check-babc.moai-crm.com')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('server-offer-add')));
    await tester.pumpAndSettle();
    expect(config.spaces.where((s) => s.baseUrl == _babc), isEmpty);
    await _run(tester, config.syncAccountServers(offer: true));
    expect(config.hasServerOffer, false);
  });

  testWidgets('drawer rail: a tile per server; long-press → actions; + lists the account\'s other servers', (tester) async {
    final (config, _) = await pumpProfilePage(
      tester,
      const Scaffold(body: Center(child: NxHubAvatar(key: ValueKey('avatar')))),
      _replies(_all),
      size: const Size(430, 1000),
    );
    AppConfig.debugSpaceAdapter = (sp) => _otherServers({'bafc'});
    await _run(tester, config.syncAccountServers());
    await _run(tester, config.loginOnServer(_bafc, email: 'qa@example.com', password: 'x').then((d) => config.addSpaceInBackground(baseUrl: _bafc, data: d)));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('avatar')));
    await tester.pumpAndSettle();
    final bafc = config.spaces.firstWhere((s) => s.baseUrl == _bafc);
    expect(find.byKey(ValueKey('drawer-space-${bafc.id}')), findsOneWidget);
    expect(find.descendant(of: find.byKey(ValueKey('drawer-space-${bafc.id}')), matching: find.text('BAFC')), findsOneWidget);
    expect(find.byKey(ValueKey('drawer-space-${config.activeSpace!.id}')), findsOneWidget);
    await tester.longPress(find.byKey(ValueKey('drawer-space-${bafc.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('server-actions')), findsOneWidget);
    expect(find.byKey(const ValueKey('server-open')), findsOneWidget);
    expect(find.byKey(const ValueKey('server-forget')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('avatar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drawer-add-server')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('add-server-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('add-server-known-babc.moai-crm.com')), findsOneWidget);
    expect(find.byKey(const ValueKey('add-server-known-bafc.moai-crm.com')), findsNothing, reason: 'already on this phone');
    expect(find.byKey(const ValueKey('add-server-new')), findsOneWidget);
    RealtimeService.instance.disconnect();
  });

  testWidgets('remove from the account: tombstone synced, its Space signed out here', (tester) async {
    final (config, api) = await pumpProfilePage(tester, const Scaffold(), _replies(_all));
    AppConfig.debugSpaceAdapter = (sp) => _otherServers({'bafc'});
    await _run(tester, config.syncAccountServers());
    final data = await _run(tester, config.loginOnServer(_bafc, email: 'qa@example.com', password: 'x'));
    await _run(tester, config.addSpaceInBackground(baseUrl: _bafc, data: data));
    api.replies['POST /api/me/servers/sync'] = _servers([_all[0], {..._all[1], 'removed': true, 'updated_at': '2026-12-01T00:00:00Z'}, _all[2]]);
    await _run(tester, config.removeAccountServer(_bafc));
    final sent = (bodyOf(api, 'POST', '/api/me/servers/sync')['items'] as List).cast<Map>();
    expect(sent.firstWhere((e) => e['url'] == _bafc)['removed'], true);
    expect(config.spaces.where((s) => s.baseUrl == _bafc), isEmpty);
    expect(config.accountServers.map((s) => s.url), isNot(contains(_bafc)));
  });

  testWidgets('logout with two servers asks: this one or all', (tester) async {
    final (config, _) = await pumpProfilePage(
      tester,
      const Scaffold(body: Center(child: NxHubAvatar(key: ValueKey('avatar')))),
      _replies(_all),
      size: const Size(430, 1000),
    );
    AppConfig.debugSpaceAdapter = (sp) => _otherServers({'bafc'});
    final data = await _run(tester, config.loginOnServer(_bafc, email: 'qa@example.com', password: 'x'));
    await _run(tester, config.addSpaceInBackground(baseUrl: _bafc, data: data));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('avatar')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const ValueKey('drawer-logout')), 200, scrollable: find.descendant(of: find.byKey(const ValueKey('profile-drawer')), matching: find.byType(Scrollable)).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drawer-logout')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('logout-choice')), findsOneWidget);
    expect(find.byKey(const ValueKey('logout-this')), findsOneWidget);
    expect(find.byKey(const ValueKey('logout-all')), findsOneWidget);
  });

  testWidgets('login screen pill: pick one of the servers this phone knows', (tester) async {
    final (config, _) = await pumpProfilePage(tester, const Scaffold(), _replies(_all));
    await _run(tester, config.syncAccountServers());
    showLoginServerPicker(tester.element(find.byType(Scaffold)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('login-server-picker')), findsOneWidget);
    expect(find.byKey(const ValueKey('login-server-bafc.moai-crm.com')), findsOneWidget);
    expect(find.byKey(const ValueKey('login-server-moainext.moai-crm.com')), findsOneWidget);
    expect(find.byKey(const ValueKey('login-server-other')), findsOneWidget);
  });

  testWidgets('reorder on this phone becomes the account order (synced)', (tester) async {
    final (config, api) = await pumpProfilePage(tester, const Scaffold(), _replies(_all));
    AppConfig.debugSpaceAdapter = (sp) => _otherServers({'bafc'});
    await _run(tester, config.syncAccountServers());
    final data = await _run(tester, config.loginOnServer(_bafc, email: 'qa@example.com', password: 'x'));
    await _run(tester, config.addSpaceInBackground(baseUrl: _bafc, data: data));
    final from = config.spaces.indexWhere((s) => s.baseUrl == _bafc);
    expect(from, greaterThan(0));
    api.calls.clear();
    await _run(tester, config.reorderSpaces(from, 0));
    await _run(tester, Future<void>.delayed(const Duration(milliseconds: 300)));
    expect(config.accountServers.firstWhere((s) => s.url == _bafc).sortOrder, 0);
    final sent = (bodyOf(api, 'POST', '/api/me/servers/sync')['items'] as List).cast<Map>();
    expect(sent.firstWhere((e) => e['url'] == _bafc)['sort_order'], 0);
    expect(sent.firstWhere((e) => e['url'] == _here)['sort_order'], greaterThan(0));
  });

  testWidgets('server without account_servers (feature list / 404) is not asked', (tester) async {
    final (config, api) = await pumpProfilePage(tester, const Scaffold(), _replies(_all), status: {'POST /api/me/servers/sync': 404});
    await _run(tester, config.syncAccountServers());
    expect(callCount(api, 'POST /api/me/servers/sync'), 1);
    await _run(tester, config.syncAccountServers());
    expect(callCount(api, 'POST /api/me/servers/sync'), 1, reason: '404 remembered');

    final (config2, api2) = await pumpProfilePage(tester, const Scaffold(), _replies(_all));
    config2.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2'}));
    await _run(tester, config2.syncAccountServers());
    expect(callCount(api2, 'POST /api/me/servers/sync'), 0);
    config2.debugSetServerInfo(const MobileServerInfo(features: {'account_servers'}));
    await _run(tester, config2.syncAccountServers());
    expect(callCount(api2, 'POST /api/me/servers/sync'), 1);
  });

  testWidgets('drawer rail: a server whose sign-in ended shows a lock and "sign in"', (tester) async {
    final (config, _) = await pumpProfilePage(
      tester,
      const Scaffold(body: Center(child: NxHubAvatar(key: ValueKey('avatar')))),
      _replies(_all),
      size: const Size(430, 1000),
    );
    AppConfig.debugSpaceAdapter = (sp) => _expiredServer();
    final data = await _run(tester, config.loginOnServer(_bafc, email: 'qa@example.com', password: 'x'));
    final bafc = await _run(tester, config.addSpaceInBackground(baseUrl: _bafc, data: data));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('avatar')));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(ValueKey('drawer-space-expired-${bafc.id}')), findsOneWidget);
    expect(find.descendant(of: find.byKey(ValueKey('drawer-space-${bafc.id}')), matching: find.text('เข้าสู่ระบบ')), findsOneWidget);
    // Tap → sign in there again (server and email filled in), not a switch.
    await tester.tap(find.byKey(ValueKey('drawer-space-${bafc.id}')));
    await tester.pumpAndSettle();
    expect(config.activeSpace?.baseUrl, isNot(_bafc));
    expect(find.text('qa@example.com'), findsWidgets);
    RealtimeService.instance.disconnect();
  });
}
