// Shared helpers for manual screenshot tools in test_live/ (not part of CI).
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/session_state.dart';

import '../test/support/fake_api.dart';

final shotsOut = Platform.environment['SHOTS_DIR'] ?? '/tmp';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await l.load();
}

/// Real app fonts + Lucide icons, so text and icons render instead of boxes.
Future<void> loadShotFonts() async {
  final pc = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/lucide_icons_flutter-4.0.1/assets/build_font';
  await _font('GoogleSans', ['assets/fonts/GoogleSans-Regular.ttf', 'assets/fonts/GoogleSans-Medium.ttf', 'assets/fonts/GoogleSans-SemiBold.ttf', 'assets/fonts/GoogleSans-Bold.ttf']);
  await _font('BaiJamjuree', ['assets/fonts/BaiJamjuree-Regular.ttf', 'assets/fonts/BaiJamjuree-Medium.ttf', 'assets/fonts/BaiJamjuree-SemiBold.ttf', 'assets/fonts/BaiJamjuree-Bold.ttf']);
  await _font('IBMPlexSansThai', ['assets/fonts/IBMPlexSansThai-Regular.ttf', 'assets/fonts/IBMPlexSansThai-Medium.ttf', 'assets/fonts/IBMPlexSansThai-SemiBold.ttf', 'assets/fonts/IBMPlexSansThai-Bold.ttf']);
  await _font('packages/lucide_icons_flutter/Lucide300', ['$pc/LucideVariable-w300.ttf']);
  await _font('packages/lucide_icons_flutter/Lucide500', ['$pc/LucideVariable-w500.ttf']);
  await _font('packages/lucide_icons_flutter/Lucide', ['$pc/../lucide.ttf']);
  if (File('/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Regular.ttf').existsSync()) {
    await _font('monospace', ['/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Regular.ttf', '/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Bold.ttf']);
  }
}

Future<void> shot(WidgetTester tester, String name, {double pixelRatio = 2}) async {
  final ro = tester.firstRenderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot')));
  await tester.runAsync(() async {
    final img = await ro.toImage(pixelRatio: pixelRatio);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$shotsOut/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Widget shotApp(Widget child, AppConfig config, {bool dark = false}) => ChangeNotifierProvider.value(
      value: config,
      child: RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(theme: dark ? AppTheme.dark : AppTheme.light, debugShowCheckedModeBanner: false, home: child),
      ),
    );

/// A page inside a tab-shell-like Scaffold (floating bar, body under it).
Widget shellLike(Widget page) => Scaffold(
      extendBody: true,
      bottomNavigationBar: Builder(
        builder: (context) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Container(
            height: 66,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(33),
            ),
          ),
        ),
      ),
      body: page,
    );

Future<AppConfig> shotConfig(WidgetTester tester, Map<String, Object?> replies,
    {Size size = const Size(400, 860), List<String>? menuKeys}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final c = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
  c.debugOverrideSession(SessionState(accessToken: 't', userId: '3', businessId: '1', menusLoaded: menuKeys != null, menuKeys: menuKeys));
  shotAdapter = FakeNextxAdapter(replies);
  c.apiClient.debugSetHttpAdapter(shotAdapter);
  return c;
}

/// The fake server of the last [shotConfig].
late FakeNextxAdapter shotAdapter;

/// Makes [route] (e.g. `POST /api/x`) fail as if the network dropped.
void shotAdapterOffline(WidgetTester tester, String route) => shotAdapter.offline.add(route);

Future<void> settleFrames(WidgetTester tester, [int n = 10, int ms = 80]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(Duration(milliseconds: ms));
  }
}

String agoIso(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();
