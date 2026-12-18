// "เริ่มต้น" (getting started) — the account checklist, same API as the web.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/app_routes.dart';
import 'package:nextx_mobile/core/navigation/onboarding_redirect.dart';
import 'package:nextx_mobile/screens/onboarding/getting_started_screen.dart';
import 'package:nextx_mobile/screens/profile/profile_hub_screen.dart';

import 'support/fake_api.dart';
import 'support/profile_harness.dart';

const _defs = [
  ('profile_updated', 'ข้อมูลโปรไฟล์', true, false),
  ('avatar_uploaded', 'รูปโปรไฟล์', true, false),
  ('theme_changed', 'ธีมและสีหลัก', true, false),
  ('notifications_enabled', 'เปิดรับการแจ้งเตือน', true, false),
  ('password_set', 'ตั้งรหัสผ่านเข้าสู่ระบบ', true, false),
  ('mobile_app', 'ติดตั้งแอปมือถือ', false, true),
  ('preferences_set', 'ภาษา เขตเวลา และหน้าแรก', false, true),
];

/// A tiny in-memory copy of `/api/onboarding`: complete / skip change the
/// status and the summary is recomputed like the server does.
class FakeOnboarding {
  FakeOnboarding([Map<String, String>? initial]) : status = {...?initial};
  final Map<String, String> status;
  late final Map<String, Object?> replies = {
    'GET /api/me/profile': {'profile': {'tz': ''}},
    'PUT /api/me/profile': {'ok': true},
    'PUT /api/me/language': {'ok': true},
    'POST /api/me/device-tokens': {'ok': true},
  };

  Map<String, Object?> get data {
    final steps = [
      for (final d in _defs)
        {
          'key': d.$1,
          'title': d.$2,
          'title_en': d.$1,
          'description': 'คำอธิบาย ${d.$2}',
          'description_en': 'About ${d.$1}',
          'required': d.$3,
          'supports_skip': d.$4,
          'status': status[d.$1] ?? 'pending',
        },
    ];
    final req = _defs.where((d) => d.$3).toList();
    final opt = _defs.where((d) => !d.$3).toList();
    final reqDone = req.where((d) => status[d.$1] == 'completed').length;
    final optDone = opt.where((d) => status[d.$1] == 'completed' || status[d.$1] == 'skipped').length;
    final next = _defs.where((d) => status[d.$1] == null).map((d) => d.$1).firstOrNull;
    return {
      'steps': steps,
      'summary': {
        'required_total': req.length,
        'required_completed': reqDone,
        'optional_total': opt.length,
        'optional_done': optDone,
        'completion_percent': ((reqDone + optDone) * 100 / _defs.length).round(),
        'all_completed': reqDone == req.length,
        'next_step_key': next,
      },
    };
  }

  void attach(FakeNextxAdapter a) {
    a.onRequest = (o) {
      final m = RegExp(r'^/api/onboarding/(\w+)/(complete|skip)$').firstMatch(o.path);
      if (o.method.toUpperCase() == 'POST' && m != null) {
        status[m.group(1)!] = m.group(2) == 'complete' ? 'completed' : 'skipped';
        a.replies['POST ${o.path}'] = {'step_key': m.group(1), 'status': status[m.group(1)!]};
      }
      a.replies['GET /api/onboarding'] = data;
    };
    a.replies['GET /api/onboarding'] = data;
  }
}

Future<(AppConfig, FakeNextxAdapter, FakeOnboarding)> _pump(
  WidgetTester tester, {
  Map<String, String>? status,
  Brightness brightness = Brightness.light,
  Size size = const Size(430, 2400),
  double textScale = 1,
  GsPermissionRequest? permission,
  GsDeviceRegister? register,
  bool isPhoneApp = false,
}) async {
  final fake = FakeOnboarding(status);
  final replies = fake.replies..['GET /api/onboarding'] = fake.data;
  final (config, adapter) = await pumpProfilePage(
    tester,
    GettingStartedScreen(
      requestPermission: permission ?? () async => true,
      registerDevice: register ?? (_) async {},
      isPhoneApp: isPhoneApp,
    ),
    replies,
    brightness: brightness,
    size: size,
    textScale: textScale,
    settle: false,
  );
  fake.attach(adapter);
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  return (config, adapter, fake);
}

const _profileDone = {'profile_updated': 'completed', 'avatar_uploaded': 'completed'};

void main() {
  testWidgets('shows required and optional groups, % and next step open', (tester) async {
    await _pump(tester, status: {'profile_updated': 'completed', 'avatar_uploaded': 'completed'});
    expect(find.text('จำเป็น'.toUpperCase()), findsWidgets);
    expect(find.text('เพิ่มเติม'.toUpperCase()), findsOneWidget);
    for (final d in _defs) {
      expect(find.byKey(ValueKey('gs-step-${d.$1}')), findsOneWidget);
    }
    expect(find.text('29%'), findsOneWidget);
    // Next step (theme) is open, the done ones are not.
    expect(find.byKey(const ValueKey('gs-body-theme_changed')), findsOneWidget);
    expect(find.byKey(const ValueKey('gs-body-profile_updated')), findsNothing);
    expect(find.byKey(const ValueKey('gs-all-done')), findsNothing);
  });

  testWidgets('picking an accent changes the app theme and ticks the step', (tester) async {
    final (config, adapter, fake) = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('gs-toggle-theme_changed')));
    await tester.pumpAndSettle();
    expect(config.accentIndex, 0);
    await tester.tap(find.byKey(const ValueKey('gs-accent-green')));
    await tester.pumpAndSettle();
    expect(AppConfig.accentKeys[config.accentIndex], 'green');
    expect(adapter.callKeys, contains('POST /api/onboarding/theme_changed/complete'));
    expect(fake.status['theme_changed'], 'completed');
  });

  testWidgets('accent "show more" reveals all colours and collapses back', (tester) async {
    await _pump(tester, status: _profileDone);
    final total = AppConfig.accentOptions.length;
    expect(find.byKey(ValueKey('gs-accent-${AppConfig.accentKeys[kGsAccentCompactCount]}')), findsNothing);
    expect(find.text('ดูเพิ่มเติม (${total - kGsAccentCompactCount})'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('gs-accent-more')));
    await tester.pumpAndSettle();
    for (final k in AppConfig.accentKeys) {
      expect(find.byKey(ValueKey('gs-accent-$k')), findsOneWidget);
    }
    expect(find.text('ย่อ'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('gs-accent-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('gs-accent-${AppConfig.accentKeys.last}')), findsNothing);
  });

  testWidgets('a selected colour beyond the first 11 stays visible when collapsed', (tester) async {
    final (config, _, _) = await _pump(tester, status: _profileDone);
    await config.setAccentIndex(AppConfig.accentKeys.length - 1);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('gs-accent-${AppConfig.accentKeys.last}')), findsOneWidget);
  });

  testWidgets('"ใช้แบบนี้" confirms the current theme', (tester) async {
    final (_, adapter, _) = await _pump(tester, status: _profileDone);
    await tester.tap(find.byKey(const ValueKey('gs-theme-confirm')));
    await tester.pumpAndSettle();
    expect(adapter.callKeys, contains('POST /api/onboarding/theme_changed/complete'));
    expect(find.byKey(const ValueKey('gs-theme-confirm')), findsNothing);
  });

  testWidgets('turn on notifications asks permission and registers the device', (tester) async {
    var asked = 0, registered = 0;
    late FakeOnboarding fakeRef;
    final (_, adapter, fake) = await _pump(
      tester,
      status: {'theme_changed': 'completed', 'profile_updated': 'completed', 'avatar_uploaded': 'completed'},
      permission: () async {
        asked++;
        return true;
      },
      register: (_) async {
        registered++;
        // The server sees the device token → auto-ticks the step.
        fakeRef.status['notifications_enabled'] = 'completed';
      },
    );
    fakeRef = fake;
    expect(find.byKey(const ValueKey('gs-body-notifications_enabled')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('gs-notify-enable')));
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(registered, 1);
    expect(fake.status['notifications_enabled'], 'completed');
    // Ticked → the next step (password) opens by itself.
    expect(find.byKey(const ValueKey('gs-body-password_set')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('gs-toggle-notifications_enabled')));
    await tester.pumpAndSettle();
    expect(find.text('เปิดรับการแจ้งเตือนแล้ว'), findsOneWidget);
    expect(adapter.callKeys.where((k) => k == 'GET /api/onboarding').length, greaterThan(1));
  });

  testWidgets('denied permission shows the device-settings button', (tester) async {
    await _pump(
      tester,
      status: {'theme_changed': 'completed', 'profile_updated': 'completed', 'avatar_uploaded': 'completed'},
      permission: () async => false,
    );
    await tester.tap(find.byKey(const ValueKey('gs-notify-enable')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gs-notify-os-settings')), findsOneWidget);
  });

  testWidgets('optional step can be skipped', (tester) async {
    final (_, adapter, fake) = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('gs-toggle-preferences_set')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('gs-skip-preferences_set')));
    await tester.tap(find.byKey(const ValueKey('gs-skip-preferences_set')));
    await tester.pumpAndSettle();
    expect(adapter.callKeys, contains('POST /api/onboarding/preferences_set/skip'));
    expect(fake.status['preferences_set'], 'skipped');
    expect(find.text('ข้ามแล้ว'), findsOneWidget);
    // Required steps cannot be skipped.
    await tester.tap(find.byKey(const ValueKey('gs-toggle-password_set')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gs-skip-password_set')), findsNothing);
  });

  testWidgets('time zone is locked to Thailand; language + save tick the step', (tester) async {
    final (config, adapter, fake) = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('gs-toggle-preferences_set')));
    await tester.pumpAndSettle();
    final tz = find.byKey(const ValueKey('gs-pref-tz'));
    expect(find.descendant(of: tz, matching: find.text('ประเทศไทย · Asia/Bangkok (GMT+7)')), findsOneWidget);
    // Not a picker: tapping opens nothing, no other zones anywhere.
    await tester.tap(tz);
    await tester.pumpAndSettle();
    expect(find.text('Asia/Tokyo (GMT+9)'), findsNothing);
    expect(find.text('ล็อกเป็นเวลาประเทศไทย เปลี่ยนไม่ได้'), findsOneWidget);
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(config.uiLocaleCode, 'en');
    expect(find.text('Thailand · Asia/Bangkok (GMT+7)'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('gs-pref-save')));
    await tester.tap(find.byKey(const ValueKey('gs-pref-save')));
    await tester.pumpAndSettle();
    // The time zone is never sent.
    expect(adapter.callKeys, isNot(contains('PUT /api/me/profile')));
    expect(fake.status['preferences_set'], 'completed');
    await config.setUiLocaleCode('th');
    await tester.pumpAndSettle();
  });

  testWidgets('in the phone app the mobile_app step ticks itself', (tester) async {
    var registered = 0;
    final (_, adapter, fake) = await _pump(tester, isPhoneApp: true, register: (_) async => registered++);
    // No push registration (= no OS prompt) just for opening the page.
    expect(registered, 0);
    expect(adapter.callKeys, contains('POST /api/onboarding/mobile_app/complete'));
    expect(fake.status['mobile_app'], 'completed');
  });

  testWidgets('all required done → done card', (tester) async {
    await _pump(tester, status: {
      for (final d in _defs)
        if (d.$3) d.$1: 'completed',
    });
    expect(find.byKey(const ValueKey('gs-all-done')), findsOneWidget);
    expect(find.text('ขั้นที่จำเป็นครบแล้ว'), findsOneWidget);
  });

  testWidgets('older server (404) shows a clear message', (tester) async {
    await pumpProfilePage(tester, const GettingStartedScreen(isPhoneApp: false), {}, size: const Size(430, 1200));
    await tester.pumpAndSettle();
    expect(find.text('เซิร์ฟเวอร์นี้ยังไม่รองรับหน้าเริ่มต้น'), findsOneWidget);
  });

  testWidgets('dark theme, 360px and large text render without overflow', (tester) async {
    await _pump(tester, brightness: Brightness.dark, size: const Size(360, 2600), textScale: 1.3);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('gs-step-theme_changed')), findsOneWidget);
  });

  testWidgets('profile hub has "เริ่มต้น" with % badge and opens the page', (tester) async {
    final fake = FakeOnboarding({'profile_updated': 'completed', 'avatar_uploaded': 'completed', 'theme_changed': 'completed'});
    final replies = fake.replies..['GET /api/onboarding'] = fake.data;
    final (_, adapter) = await pumpProfilePage(tester, const ProfileHubScreen(), replies, size: const Size(430, 2600));
    fake.attach(adapter);
    final row = find.byKey(const ValueKey('profile-getting-started'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('เริ่มต้น')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('43%')), findsOneWidget);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(GettingStartedScreen), findsOneWidget);
  });

  test('/getting-started is no longer bounced to the main shell', () {
    final r = onboardingRedirect(
      loc: AppRoutes.gettingStarted,
      ready: true,
      loggedIn: true,
      serverConfirmed: true,
      hasBusiness: true,
      hasPackage: true,
      roleSetupDone: true,
    );
    expect(r, isNull);
  });
}
