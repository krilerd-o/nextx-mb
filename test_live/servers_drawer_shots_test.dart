// Manual screenshots of the profile drawer + server sheets (not part of CI).
// SHOTS_DIR=/some/dir flutter test test_live/servers_drawer_shots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/services/realtime_service.dart';
import 'package:nextx_mobile/widgets/nx_app_header.dart' show NxHubAvatar;
import 'package:nextx_mobile/widgets/profile_drawer/server_sheets.dart';

import '../test/support/fake_api.dart';
import '../test/support/profile_harness.dart';
import 'shots_support.dart';

const _here = 'https://moainext.moai-crm.com';
const _bafc = 'https://bafc.moai-crm.com';
const _babc = 'https://babc.moai-crm.com';

final _all = [
  {'id': 1, 'url': _here, 'sort_order': 0, 'updated_at': '2026-11-01T00:00:00Z'},
  {'id': 2, 'url': _bafc, 'label': 'BAFC', 'color': '#10b981', 'sort_order': 1, 'updated_at': '2026-11-02T00:00:00Z'},
  {'id': 3, 'url': _babc, 'sort_order': 2, 'updated_at': '2026-11-02T00:00:00Z'},
];

Map<String, Object?> _replies() => {
      'POST /api/me/servers/sync': {'list': _all, 'self': _here},
      'GET /api/me/sessions': {'current_sid': 'me', 'list': [{'sid': 'me'}, {'sid': 'b'}]},
      'GET /api/me/businesses': [
        {'id': 1, 'business_name': 'QA Co', 'role': 'admin', 'is_default': true},
        {'id': 2, 'business_name': 'บริษัท เอ ไอ ซี', 'role': 'member'},
      ],
    };

HttpClientAdapter _other(Set<String> ok, {bool expired = false}) => FakeNextxAdapter(statusFor: expired ? {'GET /api/notifications/summary': 401} : const {}, {
      if (ok.isNotEmpty)
        'POST /api/auth/login': {
          'token': 'tok',
          'user': {'id': 70, 'email1': 'qa@example.com', 'first_name': 'QA'},
          'business': {'id': 5, 'business_name': 'BAFC Group'},
        },
      'POST /api/me/servers/sync': {'list': _all, 'self': _here},
    });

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
  return value;
}

Future<void> _snap(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  final rv = tester.binding.renderViews.first;
  final layer = rv.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final img = await layer.toImage(Offset.zero & rv.size, pixelRatio: 2);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$shotsOut/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => Directory.systemTemp.path,
    );
    await loadShotFonts();
  });
  tearDown(() => AppConfig.debugSpaceAdapter = null);

  for (final dark in [false, true]) {
    final s = dark ? '_dark' : '';
    final b = dark ? Brightness.dark : Brightness.light;

    testWidgets('drawer + workspace $s', (tester) async {
      final (config, _) = await pumpProfilePage(tester, const Scaffold(body: Center(child: NxHubAvatar(key: ValueKey('avatar')))), _replies(),
          size: const Size(400, 860), brightness: b);
      AppConfig.debugSpaceAdapter = (sp) => _other({'bafc'}, expired: sp.baseUrl == _babc);
      await _run(tester, config.syncAccountServers());
      final d = await _run(tester, config.loginOnServer(_bafc, email: 'qa@example.com', password: 'x'));
      await _run(tester, config.addSpaceInBackground(baseUrl: _bafc, data: d));
      final d2 = await _run(tester, config.loginOnServer(_babc, email: 'qa@example.com', password: 'x'));
      await _run(tester, config.addSpaceInBackground(baseUrl: _babc, data: d2));
      await tester.pump();
      // A long name and email: the card wraps them instead of cutting.
      config.debugOverrideSession(profileTestSession.copyWith(displayName: 'Krilerd Oitthanakorn', email: 'krilerd.o@aisystem.co.th', businessRole: 'admin'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('avatar')));
      await _snap(tester, 'app_1_drawer$s');
      await tester.tap(find.byKey(const ValueKey('drawer-context')));
      await _snap(tester, 'app_2_workspace$s');
      await tester.tapAt(const Offset(200, 40));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('avatar')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer-add-server')));
      await _snap(tester, 'app_5_add_server$s');
      RealtimeService.instance.disconnect();
    });

    testWidgets('offer $s', (tester) async {
      final (config, _) = await pumpProfilePage(tester, const Scaffold(), _replies(), size: const Size(400, 860), brightness: b);
      AppConfig.debugSpaceAdapter = (sp) => _other({if (sp.baseUrl == _bafc) 'bafc'});
      await _run(tester, config.syncAccountServers(offer: true));
      config.debugSetOfferCredentials('qa@example.com', 'secret');
      showServerOfferSheet(tester.element(find.byType(Scaffold)), config.takeServerOffer()!);
      await _snap(tester, 'app_3_offer$s');
      await tester.tap(find.byKey(const ValueKey('server-offer-add')));
      await _snap(tester, 'app_3b_offer_result$s');
    });

    testWidgets('login picker $s', (tester) async {
      final (config, _) = await pumpProfilePage(tester, const Scaffold(), _replies(), size: const Size(400, 860), brightness: b);
      await _run(tester, config.syncAccountServers());
      showLoginServerPicker(tester.element(find.byType(Scaffold)));
      await _snap(tester, 'app_4_login_picker$s');
    });
  }
}
