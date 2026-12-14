// Business-wide AI switch (Settings → AI on the web, `/api/me` → `ai_enabled`):
// off hides every AI entry point in the app — superadmin included — and drops AI notifications.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/ai_fill.dart';
import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/isaac_menu.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/comm_ai/call_summary_bubble.dart';
import 'package:nextx_mobile/screens/dashboard/home_widgets.dart';
import 'package:nextx_mobile/services/device_push_service.dart';
import 'package:nextx_mobile/widgets/ai_fill_box.dart';
import 'package:nextx_mobile/widgets/nx_notification_view.dart';

import 'support/fake_api.dart';

const _on = SessionState(accessToken: 't', userId: '1', businessId: '1', isSuperadmin: true, menusLoaded: true);
const _off = SessionState(accessToken: 't', userId: '1', businessId: '1', isSuperadmin: true, menusLoaded: true, aiEnabled: false);

void main() {
  group('session', () {
    test('/api/me → ai_enabled (top level, business, missing = on)', () {
      expect(meAiEnabled({'ai_enabled': false}), isFalse);
      expect(meAiEnabled({'ai_enabled': 0}), isFalse);
      expect(meAiEnabled({'business': {'ai_enabled': false}}), isFalse);
      expect(meAiEnabled({'ai_enabled': true}), isTrue);
      expect(meAiEnabled({}), isTrue, reason: 'older servers do not send it');
    });

    test('AI off: every AI menu closed, even for superadmin; other menus stay', () {
      for (final k in SessionState.aiMenuKeys) {
        expect(_on.canAccess(k), isTrue, reason: k);
        expect(_off.canAccess(k), isFalse, reason: k);
      }
      expect(_off.canAccess('lead'), isTrue);
      expect(_off.canAccess('workspace'), isTrue);
      const member = SessionState(accessToken: 't', userId: '2', businessId: '1', menusLoaded: true, menuKeys: ['lead', 'ai-assistant'], aiEnabled: false);
      expect(member.canAccess('lead'), isTrue);
      expect(member.canAccess('ai-assistant'), isFalse);
    });

    test('copyWith keeps the switch; switching business resets it to on until /me answers', () {
      expect(_off.copyWith(displayName: 'x').aiEnabled, isFalse);
      expect(_off.copyWith(aiEnabled: true).aiEnabled, isTrue);
      expect(_off.copyWith(clearBusiness: true).aiEnabled, isTrue);
    });

    test('ISAAC menu and the home AI widget follow the switch', () {
      const access = IsaacAccess(aiChat: true, plugin: {'enabled': true, 'menus': {}}, pluginLoaded: true);
      expect(access.visibleItems(_on).map((i) => i.key), containsAll(['ai-assistant', 'isaac-notebook', 'ai-minute-meeting']));
      expect(access.visibleItems(_off), isEmpty);
      expect(homeWidgetAllowed(_on, 'ai'), isTrue);
      expect(homeWidgetAllowed(_off, 'ai'), isFalse);
    });
  });

  group('notifications', () {
    test('AI category = same rules as the backend (health alert, minutes, comm-ai, notebook)', () {
      expect(notifCategory({'type': 'ai', 'title': 'ISAAC AI การสื่อสาร: ใช้งานไม่ได้', 'link_path': '/settings/comm-ai'}), 'ai');
      expect(notifCategory({'type': 'notification', 'url': '/ai-minutes/1'}), 'ai');
      expect(notifCategory({'link_path': '/comm-ai/history'}), 'ai');
      expect(notifCategory({'link_path': '/notebook/3'}), 'ai');
      expect(notifCategory({'type': 'chat_message', 'link_path': '/camp?room=1'}), 'chat');
    });

    test('foreground push: AI pushes dropped while AI is off, others still shown', () async {
      var shown = 0;
      Future<void> show() async => shown++;
      await onForegroundPush({'url': '/settings/comm-ai', 'type': 'ai'}, hasNotification: false, ios: true, aiEnabled: false, show: show);
      expect(shown, 0);
      await onForegroundPush({'url': '/settings/comm-ai', 'type': 'ai'}, hasNotification: false, ios: true, show: show);
      expect(shown, 1);
      await onForegroundPush({'url': '/workspace/item/1'}, hasNotification: false, ios: true, aiEnabled: false, show: show);
      expect(shown, 2);
    });
  });

  group('widgets', () {
    Future<void> pump(WidgetTester tester, SessionState s, Widget child) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final config = AppConfig();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      config.debugOverrideSession(s);
      config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({}));
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: config,
        child: MaterialApp(theme: AppTheme.light, home: Scaffold(body: SingleChildScrollView(child: child))),
      ));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    final fill = AiFillBox(extract: (_) async => const AiFillResult(), onResult: (_) {});
    const bubble = CallSummaryBubble(message: {'kind': 'call_summary', 'body': 'สรุป', 'call': {'call_id': 'c1', 'headline': 'คุยเรื่องราคา'}});

    testWidgets('"ไอแซคกรอกให้" box: shown with AI on, gone with AI off', (tester) async {
      await pump(tester, _on, fill);
      expect(find.byKey(const ValueKey('ai-fill-box')), findsOneWidget);
      await pump(tester, _off, fill);
      expect(find.byKey(const ValueKey('ai-fill-box')), findsNothing);
    });

    testWidgets('ISAAC call summary in chat: gone with AI off', (tester) async {
      await pump(tester, _on, bubble);
      expect(find.textContaining('คุยเรื่องราคา'), findsWidgets);
      await pump(tester, _off, bubble);
      expect(find.textContaining('คุยเรื่องราคา'), findsNothing);
    });
  });
}
