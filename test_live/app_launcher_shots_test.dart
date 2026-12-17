// Manual screenshots of the "ระบบอื่น" app launcher (not part of CI).
// SHOTS_DIR=/some/dir flutter test test_live/app_launcher_shots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/screens/app_launcher/app_launcher_form.dart';
import 'package:nextx_mobile/screens/app_launcher/app_launcher_model.dart';
import 'package:nextx_mobile/screens/app_launcher/app_launcher_screen.dart';
import 'package:nextx_mobile/widgets/nx_app_header.dart' show NxHubAvatar;

import '../test/app_launcher_test.dart' show launcherReplies;
import 'dart:convert';
import '../test/support/profile_harness.dart';
import 'shots_support.dart';

const favDir = '/tmp/claude-0/s/850005968285/scratchpad/fav';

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

  for (final dark in [false, true]) {
    final s = dark ? '_dark' : '';
    final b = dark ? Brightness.dark : Brightness.light;
    testWidgets('launcher $s', (tester) async {
      await pumpProfilePage(tester, const AppLauncherScreen(), launcherReplies(admin: true, hideSmartX: true), size: const Size(400, 860), brightness: b);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await _snap(tester, 'mb_launcher_1_grid$s');
      await tester.tap(find.byKey(const ValueKey('app-launcher-edit-toggle')));
      await _snap(tester, 'mb_launcher_2_manage$s');
      await tester.tap(find.byKey(const ValueKey('app-launcher-delete-1')));
      await _snap(tester, 'mb_launcher_2b_delete_company$s');
      await tester.tapAt(const Offset(200, 40));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('app-launcher-delete-4')));
      await _snap(tester, 'mb_launcher_2c_delete_personal$s');
    });

    testWidgets('form $s', (tester) async {
      final item = AppLauncherItem.fromJson((launcherReplies()['GET /api/app-launcher']! as Map)['items'][0])!;
      await pumpProfilePage(tester, AppLauncherFormScreen(item: item, canManageCompany: true), launcherReplies(admin: true), size: const Size(400, 1300), brightness: b);
      await _snap(tester, 'mb_launcher_3_form_edit$s');
      await pumpProfilePage(tester, const AppLauncherFormScreen(canManageCompany: true), launcherReplies(admin: true), size: const Size(400, 1300), brightness: b);
      await tester.enterText(find.byKey(const ValueKey('app-launcher-form-name')), 'ระบบบัญชี');
      await tester.enterText(find.byKey(const ValueKey('app-launcher-form-url')), 'erp.example.com');
      await _snap(tester, 'mb_launcher_4a_form_new_top$s');
      await tester.tap(find.text('อีโมจิ'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('💰'));
      await tester.ensureVisible(find.byKey(const ValueKey('app-launcher-color-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('app-launcher-color-3')));
      await _snap(tester, 'mb_launcher_4_form_new$s');
    });

    testWidgets('recent + favicon $s', (tester) async {
      String fav(String host) => 'data:image/png;base64,${base64Encode(File('$favDir/$host.png').readAsBytesSync())}';
      final base = launcherReplies(admin: true);
      final list = Map<String, dynamic>.from(base['GET /api/app-launcher']! as Map);
      final extra = [['GitHub', 'github.com'], ['Slack', 'slack.com'], ['Figma', 'figma.com'], ['Notion', 'notion.so'], ['LINE', 'line.me']];
      final img = {'type': 'image', 'bg': {'mode': 'solid', 'from': '#ffffff', 'to': '#ffffff'}};
      list['items'] = [
        for (final it in list['items'] as List) if ((it as Map)['id'] != 3) it,
        for (final (i, e) in extra.indexed)
          {'id': 10 + i, 'scope': 'personal', 'name': e[0], 'url': 'https://${e[1]}/', 'open_mode': 'new_tab', 'style': img, 'has_image': true, 'rev': '1', 'hidden': false},
      ];
      list['recent'] = [11, 10, 1, 12];
      final replies = <String, Object?>{
        ...base,
        'GET /api/app-launcher': list,
        for (final (i, e) in extra.indexed) 'GET /api/app-launcher/items/${10 + i}/image': {'id': 10 + i, 'image': fav(e[1]), 'rev': '1'},
        'GET /api/app-launcher/favicon': {'image': fav('wikipedia.org'), 'title': 'Wikipedia', 'source': 'https://www.wikipedia.org/static/apple-touch/wikipedia.png'},
      };
      await pumpProfilePage(tester, const AppLauncherScreen(), replies, size: const Size(400, 860), brightness: b);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await tester.pumpAndSettle();
      await _snap(tester, 'mb_launcher_6_recent$s');
      await pumpProfilePage(tester, const AppLauncherFormScreen(canManageCompany: false), replies, size: const Size(400, 1100), brightness: b);
      await tester.enterText(find.byKey(const ValueKey('app-launcher-form-url')), 'wikipedia.org');
      await tester.tap(find.byKey(const ValueKey('app-launcher-form-name')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await tester.pump();
      }
      await _snap(tester, 'mb_launcher_7_form_favicon$s');
    });

    testWidgets('drawer $s', (tester) async {
      final replies = {
        ...launcherReplies(hideSmartX: true),
        'GET /api/me/businesses': [
          {'id': 1, 'business_name': 'QA Co', 'business_code': 'QA', 'role': 'member', 'is_default': true},
        ],
        'GET /api/me/sessions': {'current_sid': 'me', 'list': [{'sid': 'me'}]},
      };
      await pumpProfilePage(tester, const Scaffold(body: Center(child: NxHubAvatar(key: ValueKey('avatar')))), replies, size: const Size(400, 860), brightness: b);
      await tester.tap(find.byKey(const ValueKey('avatar')));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      final section = find.byKey(const ValueKey('drawer-app-launcher'));
      await tester.scrollUntilVisible(section, 200, scrollable: find.descendant(of: find.byKey(const ValueKey('profile-drawer')), matching: find.byType(Scrollable)).last);
      await tester.drag(find.descendant(of: find.byKey(const ValueKey('profile-drawer')), matching: find.byType(Scrollable)).last, const Offset(0, -160));
      await _snap(tester, 'mb_launcher_5_drawer$s');
    });
  }
}
