// Business AI switch on vs off: menu hub (ISAAC group), Lead create (card scan) — manual, not CI.
// SHOTS_DIR=/some/dir flutter test test_live/ai_switch_shots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/isaac_menu.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/crm/entity_create_screen.dart';
import 'package:nextx_mobile/screens/module/module_hub_screen.dart';

import '../test/support/fake_api.dart';
import 'shots_support.dart';

const _keys = ['lead', 'contact', 'account', 'deal', 'case', 'workspace', 'calendar', 'ai-assistant', 'ai-minute-meeting', 'isaac-notebook'];

Map<String, Object?> _replies() => {
      'GET /api/fields/lead': {
        'list': [
          {'name': 'lead_firstname', 'label_th': 'ชื่อ', 'uitype': 'Text'},
          {'name': 'lead_lastname', 'label_th': 'นามสกุล', 'uitype': 'Text'},
          {'name': 'company_name', 'label_th': 'ชื่อบริษัท', 'uitype': 'Text'},
          {'name': 'mobile_1st', 'label_th': 'เบอร์ติดต่อ (หลัก)', 'uitype': 'Phone'},
          {'name': 'email_1st', 'label_th': 'อีเมล (หลัก)', 'uitype': 'Email'},
        ],
        'picklists': {},
      },
      'GET /api/modules': [],
      'GET /api/users': {'list': []},
    };

void main() {
  setUpAll(loadShotFonts);

  Future<void> run(WidgetTester tester, Widget screen, String name, {required bool ai, bool router = false}) async {
    SharedPreferences.setMockInitialValues({'nx_crm_row_actions_hint_v1': true});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    final c = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    c.debugOverrideSession(SessionState(
      accessToken: 't', userId: '3', businessId: '1', businessRole: 'admin', businessName: 'NEXTX Kit DEV', displayName: 'Admin',
      menusLoaded: true, menuKeys: _keys, aiEnabled: ai,
    ));
    IsaacAccessCache.debugPut('1', const IsaacAccess(aiChat: true, plugin: {'enabled': true, 'menus': {}}, pluginLoaded: true));
    c.apiClient.debugSetHttpAdapter(FakeNextxAdapter(_replies()));
    final Widget app = router
        ? MaterialApp.router(
            theme: AppTheme.light,
            debugShowCheckedModeBanner: false,
            routerConfig: GoRouter(routes: [GoRoute(path: '/', builder: (_, _) => Scaffold(body: screen))]),
          )
        : MaterialApp(theme: AppTheme.light, debugShowCheckedModeBanner: false, home: screen);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: c, child: RepaintBoundary(key: const ValueKey('shot'), child: app)));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await shot(tester, name);
    await tester.pumpWidget(const SizedBox());
    await settleFrames(tester, 40, 100);
  }

  testWidgets('ai switch shots', (tester) async {
    for (final ai in [true, false]) {
      final tag = ai ? 'on' : 'off';
      await run(tester, const ModuleHubScreen(), 'ai_${tag}_1_menu', ai: ai, router: true);
      await run(tester, const EntityCreateScreen(module: 'lead', title: 'สร้างผู้มุ่งหวัง'), 'ai_${tag}_2_lead_create', ai: ai);
    }
  });
}
