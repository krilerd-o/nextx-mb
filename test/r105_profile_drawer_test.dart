import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/effects.dart';
import 'package:nextx_mobile/screens/doc_form/barcode_scan_sheet.dart' show DocFormHooks;
import 'package:nextx_mobile/services/realtime_service.dart';
import 'package:nextx_mobile/widgets/nx_app_header.dart' show NxHubAvatar;
import 'package:nextx_mobile/widgets/profile_drawer/drawer_sheets.dart';
import 'package:nextx_mobile/widgets/profile_drawer/profile_drawer.dart';

import 'support/fake_api.dart';
import 'support/profile_harness.dart';

const _home = Scaffold(body: Center(child: NxHubAvatar(key: ValueKey('avatar'))));

Map<String, Object?> _replies({String role = 'member', Map<String, Object?> extra = const {}}) => {
      'GET /api/me/businesses': [
        {'id': 1, 'business_name': 'QA Co', 'business_code': 'QA', 'role': role, 'is_default': true},
        {'id': 2, 'business_name': 'Second Shop', 'business_code': 'SS', 'role': 'member'},
      ],
      'GET /api/businesses/1/packages': [
        {'id': 11, 'code': 'next_x', 'name': 'NEXT X'},
        {'id': 12, 'code': 'next_s', 'name': 'NEXT S'},
      ],
      'GET /api/businesses/2/packages': [
        {'id': 21, 'code': 'next_t', 'name': 'NEXT T'},
      ],
      'GET /api/presence': {
        'presence': {
          '7': {'status': 'away', 'status_type': 'busy', 'status_message': 'ประชุม'},
        },
      },
      'GET /api/me/sessions': {'current_sid': 'me', 'list': [{'sid': 'me'}, {'sid': 'b'}]},
      ...extra,
    };

Future<(AppConfig, FakeNextxAdapter)> _open(WidgetTester tester, {String role = 'member', Map<String, Object?> extra = const {}, bool workspace = false}) async {
  final r = await pumpProfilePage(tester, _home, _replies(role: role, extra: extra), size: const Size(430, 1000));
  r.$1.debugOverrideSession(profileTestSession.copyWith(packageCode: 'next_x', businessRole: role == 'member' ? null : role));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('avatar')));
  await tester.pumpAndSettle();
  if (workspace) {
    // Business · package: one tap on the context card.
    await tester.tap(find.byKey(const ValueKey('drawer-context')));
    await tester.pumpAndSettle();
  }
  return r;
}

/// Lets the switch's retries / reconnect timers run out.
Future<void> _flush(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  RealtimeService.instance.disconnect();
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 10));
  }
}

void main() {
  setUp(() => drawerHandOff = (context, {required color, required badge, required title, required subtitle, origin, required action, goHome = true}) => action());
  tearDown(DocFormHooks.reset);

  testWidgets('avatar opens the drawer: server rail, profile card, business · package card, two menu groups', (tester) async {
    await _open(tester);
    expect(find.byKey(const ValueKey('profile-drawer')), findsOneWidget);
    // Rail: one tile per server (here the signed-in one), + and manage.
    expect(find.byKey(const ValueKey('drawer-space-main')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-add-server')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-manage-servers')), findsOneWidget);
    // Businesses are no longer on the rail.
    expect(find.byKey(const ValueKey('drawer-biz-main-1')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('drawer-profile-card')), matching: find.text('QA User')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('drawer-status')), matching: find.text('ไม่ว่าง · ประชุม')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('drawer-context')), matching: find.text('QA Co')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('drawer-context')), matching: find.textContaining('NEXT_X')), findsOneWidget);
    for (final k in ['drawer-profile', 'drawer-signatures', 'drawer-notifications', 'drawer-devices', 'drawer-theme', 'drawer-settings', 'drawer-help', 'drawer-logout']) {
      await tester.scrollUntilVisible(find.byKey(ValueKey(k)), 200, scrollable: find.descendant(of: find.byKey(const ValueKey('profile-drawer')), matching: find.byType(Scrollable)).last);
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    expect(find.byKey(const ValueKey('drawer-admin')), findsNothing, reason: 'members see no admin tools');
    expect(find.descendant(of: find.byKey(const ValueKey('drawer-devices')), matching: find.text('2')), findsOneWidget);
    // Business · package sheet.
    await tester.tap(find.byKey(const ValueKey('drawer-context')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-biz-main-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-biz-main-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-pkg-next_x')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-pkg-next_s')), findsOneWidget);
    await tester.tapAt(const Offset(420, 10));
    await tester.pumpAndSettle();
    // Swipe left closes it.
    await tester.fling(find.byKey(const ValueKey('profile-drawer')), const Offset(-400, 0), 1500);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('profile-drawer')), findsNothing);
  });

  testWidgets('business sheet shows only businesses the user belongs to (server sent is_member: false rows)', (tester) async {
    await _open(tester, extra: {
      'GET /api/me/businesses': [
        {'id': 1, 'business_name': 'QA Co', 'business_code': 'QA', 'role': 'member', 'is_default': true, 'is_member': true},
        {'id': 2, 'business_name': 'Second Shop', 'business_code': 'SS', 'role': 'member', 'is_member': true},
        {'id': 3, 'business_name': 'Someone Else', 'business_code': 'SE', 'role': 'member', 'is_member': false},
      ],
    }, workspace: true);
    expect(find.byKey(const ValueKey('drawer-biz-main-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-biz-main-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-biz-main-3')), findsNothing);
  });

  testWidgets('package pill switches the package', (tester) async {
    final (config, _) = await _open(tester, workspace: true);
    await tester.tap(find.byKey(const ValueKey('drawer-pkg-next_s')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(config.session.packageCode, 'next_s');
    expect(find.byKey(const ValueKey('profile-drawer')), findsNothing);
    await _flush(tester);
  });

  testWidgets('tap another Business: enters it with its only package', (tester) async {
    final (config, _) = await _open(tester, workspace: true);
    await tester.tap(find.byKey(const ValueKey('drawer-biz-main-2')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(config.session.businessId, '2');
    expect(config.session.businessName, 'Second Shop');
    expect(config.session.packageCode, 'next_t');
    await _flush(tester);
  });

  testWidgets('＋ create a business → POST then enter it', (tester) async {
    final (config, api) = await _open(tester, extra: {
      'POST /api/businesses': {'id': 9, 'business_name': 'New Biz', 'business_code': 'NB'},
      'GET /api/businesses/9/packages': [
        {'id': 91, 'code': 'next_x', 'name': 'NEXT X'},
      ],
    }, workspace: true);
    await tester.tap(find.byKey(const ValueKey('drawer-add-biz')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-biz-create')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('add-biz-field')), 'New Biz');
    await tester.tap(find.byKey(const ValueKey('add-biz-submit')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(bodyOf(api, 'POST', '/api/businesses')['business_name'], 'New Biz');
    expect(config.session.businessId, '9');
    await _flush(tester);
  });

  testWidgets('＋ join with a code (scanned)', (tester) async {
    DocFormHooks.scanBarcode = (_) async => 'https://x.test/join?code=ABC123';
    final (_, api) = await _open(tester, extra: {
      'POST /api/me/join-business': {'joined': true, 'business_id': 2},
    }, workspace: true);
    await tester.tap(find.byKey(const ValueKey('drawer-add-biz')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-biz-join')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-biz-scan')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-biz-submit')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(bodyOf(api, 'POST', '/api/me/join-business')['serial_key'], 'ABC123');
    await _flush(tester);
  });

  testWidgets('⋯ on a business: leave after confirming; members cannot delete', (tester) async {
    final (_, api) = await _open(tester, extra: {'POST /api/me/leave-business': {'left': true}}, workspace: true);
    await tester.tap(find.byKey(const ValueKey('workspace-more-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('biz-act-delete')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('biz-act-leave')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('biz-confirm-ok')));
    await tester.pumpAndSettle();
    expect(bodyOf(api, 'POST', '/api/me/leave-business')['business_id'], 2);
  });

  testWidgets('owner deletes only after typing the name', (tester) async {
    final (_, api) = await _open(tester, role: 'owner', extra: {'DELETE /api/businesses/1': {'deleted': true}}, workspace: true);
    await tester.tap(find.byKey(const ValueKey('workspace-more-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('biz-act-delete')));
    await tester.pumpAndSettle();
    FilledButton ok() => tester.widget<FilledButton>(find.byKey(const ValueKey('biz-delete-ok')));
    expect(ok().onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('biz-delete-field')), 'QA');
    await tester.pump();
    expect(ok().onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('biz-delete-field')), 'QA Co');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('biz-delete-ok')));
    await tester.pumpAndSettle();
    expect(callCount(api, 'DELETE /api/businesses/1'), 1);
  });

  testWidgets('status: pick + message → PUT /api/presence', (tester) async {
    final (_, api) = await _open(tester, extra: {'PUT /api/presence': {'status': 'away'}});
    await tester.tap(find.byKey(const ValueKey('drawer-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('status-vacation')));
    await tester.enterText(find.byKey(const ValueKey('status-message')), 'กลับวันจันทร์');
    await tester.tap(find.byKey(const ValueKey('status-save')));
    await tester.pumpAndSettle();
    final b = bodyOf(api, 'PUT', '/api/presence');
    expect(b, {'status': 'away', 'status_type': 'vacation', 'status_message': 'กลับวันจันทร์'});
    expect(find.descendant(of: find.byKey(const ValueKey('drawer-status')), matching: find.text('ลาพักร้อน · กลับวันจันทร์')), findsOneWidget);
  });

  testWidgets('admin tools for admins: join code, online, packages', (tester) async {
    await _open(tester, role: 'admin', extra: {
      'GET /api/serial-keys': {
        'items': [
          {'id': 1, 'serial_key': 'TEAM-42', 'business_id': 1},
        ],
      },
      'GET /api/businesses/1/usage/online': {
        'sessions': [
          {'user_id': 7, 'user_name': 'QA User'},
          {'user_id': 8, 'user_name': 'Somchai'},
        ],
      },
    });
    await tester.tap(find.byKey(const ValueKey('drawer-admin')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('admin-join-code')), matching: find.text('TEAM-42')), findsOneWidget);
    expect(find.textContaining('2 คน'), findsOneWidget);
    expect(find.descendant(of: find.byType(Chip), matching: find.text('NEXT S')), findsOneWidget);
  });

  testWidgets('QR and help sheets', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const ValueKey('drawer-qr')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('my-qr')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    // Sign out is pinned under the list now: bring Help into view first.
    await tester.ensureVisible(find.byKey(const ValueKey('drawer-help')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drawer-help')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('help-report')), findsOneWidget);
  });

  test('status labels and contact QR', () {
    expect(statusOptionOf({'status': 'away', 'status_type': 'sick_leave'}).label, 'ลาป่วย');
    expect(statusOptionOf({'status': 'away'}).label, 'ไม่อยู่');
    expect(statusOptionOf(null).label, 'ออนไลน์');
    expect(myContactQr(name: 'A;B', email: 'a@b.c', org: 'Co'), r'MECARD:N:A\;B;EMAIL:a@b.c;ORG:Co;;');
    expect(DrawerBiz.from(null, {'id': 3, 'business_name': 'Moai Next'}).initials, 'MN');
  });

  testWidgets('quick settings in the drawer: language, light / dark, screen size, smooth mode', (tester) async {
    final (config, _) = await _open(tester);
    expect(find.byKey(const ValueKey('drawer-quick')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('drawer-theme-mode-dark')));
    await tester.pumpAndSettle();
    expect(config.themeMode, ThemeMode.dark);
    final before = config.uiScale;
    await tester.tap(find.byKey(const ValueKey('drawer-scale-up')));
    await tester.pumpAndSettle();
    expect(config.uiScale, greaterThan(before));
    await tester.tap(find.byKey(const ValueKey('drawer-effects-lite')));
    await tester.pumpAndSettle();
    final lite = Effects.preference.value;
    await tester.tap(find.byKey(const ValueKey('drawer-effects-lite')));
    await tester.pumpAndSettle();
    expect(Effects.preference.value, isNot(lite));
    await tester.tap(find.byKey(const ValueKey('drawer-lang-en')));
    await tester.pumpAndSettle();
    expect(config.uiLocaleCode, 'en');
    expect(find.text('Language'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('drawer-lang-th')));
    await tester.pumpAndSettle();
    expect(config.uiLocaleCode, 'th');
  });

  testWidgets('theme colours in one row with wheel and more; sign out visible without scrolling', (tester) async {
    final (config, _) = await _open(tester);
    // Sign out sits outside the scrolling list, on screen from the start.
    final logout = tester.getRect(find.byKey(const ValueKey('drawer-logout')));
    expect(logout.bottom, lessThanOrEqualTo(1000));
    expect(find.descendant(of: find.byType(ListView), matching: find.byKey(const ValueKey('drawer-logout'))), findsNothing);

    final row = find.byKey(const ValueKey('drawer-accent-row'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.byKey(const ValueKey('accent-custom'))), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('drawer-accent-${AppConfig.accentKeys[1]}')));
    await tester.pump();
    expect(config.accentIndex, 1);
    expect(config.accentIsCustom, isFalse);

    // "+N" opens the full palette.
    await tester.tap(find.byKey(const ValueKey('drawer-accent-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drawer-accent-sheet')), findsOneWidget);
    final last = AppConfig.accentKeys.length - 1;
    await tester.tap(find.byKey(ValueKey('accent-${AppConfig.accentKeys[last]}')));
    await tester.pump();
    expect(config.accentIndex, last);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    // The chosen colour is swapped into the row even if it wasn't one of the first.
    expect(find.byKey(ValueKey('drawer-accent-${AppConfig.accentKeys[last]}')), findsOneWidget);

    // The wheel opens the custom colour sheet.
    await tester.tap(find.descendant(of: row, matching: find.byKey(const ValueKey('accent-custom'))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nx-color-wheel-sheet')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('nx-color-hex')), '#0F766E');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('nx-color-apply')));
    await tester.tap(find.byKey(const ValueKey('nx-color-apply')));
    await tester.pumpAndSettle();
    expect(config.accentIsCustom, isTrue);
    expect(config.accentColor, const Color(0xFF0F766E));
  });
}
