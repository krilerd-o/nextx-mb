import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/menu_groups.dart';
import 'package:nextx_mobile/core/navigation/app_router.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/shell_tabs.dart';
import 'package:nextx_mobile/screens/crm/entity_list_screen.dart';
import 'package:nextx_mobile/screens/menu_item_tab_screen.dart';
import 'package:nextx_mobile/screens/onboarding/tab_setup_screen.dart';

import 'support/fake_api.dart';

SessionState _s(List<String> keys) => SessionState(accessToken: 't', userId: '7', businessId: '1', menusLoaded: true, menuKeys: keys);

Set<String> _keysWithPrefix(String prefix) => {
      for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith(prefix)).evaluate())
        (e.widget.key! as ValueKey<String>).value.substring(prefix.length),
    };

void main() {
  group('catalog', () {
    test('every เมนู page item can be a tab (ใบสั่งงาน included), none twice', () {
      final job = shellTabById('menu:job')!;
      expect(job.label, 'ใบสั่งงาน');
      expect(job.route, '/fsm/job');
      expect(shellTabGroup(job), 'งานบริการ');
      expect(job.anyMenu, ['job']);

      // Every item of every (non-AI) group is offered: as a built-in tab or as menu:<id>.
      final builtIn = {'workspace', 'approvals', 'calendar', 'lead', 'quotation', 'case', 'my-jobs', 'mail', 'omni-chat', 'camp', 'chat', 'hr', 'files', 'store'};
      for (final g in kMenuGroups.where((g) => !g.isaac)) {
        for (final sec in g.sections) {
          for (final it in sec.items) {
            if (builtIn.contains(it.id)) {
              expect(shellTabById('menu:${it.id}'), isNull, reason: '${it.id} already has a built-in tab');
            } else {
              expect(shellTabById('menu:${it.id}'), isNotNull, reason: it.id);
            }
          }
        }
      }
      final ids = [for (final t in allShellTabs) t.id];
      expect(ids.toSet().length, ids.length, reason: 'ids are unique');
      // Every tab sits in one of the "เพิ่มแท็บ" groups.
      final groups = shellTabGroupOrder();
      for (final t in allShellTabs) {
        expect(groups, contains(shellTabGroup(t)), reason: t.id);
      }
    });

    test('a saved เมนู tab follows permissions like the built-in ones', () {
      bool has(List<String> keys, List<String> mine) => keys.any(mine.contains);
      final withJob = resolveShellTabs(roles: const [], custom: ['menu:job', 'dashboard'], allowed: (k) => has(k, ['job']), session: _s(['job']));
      expect(withJob, ['menu:job', 'dashboard']);
      final without = resolveShellTabs(roles: const [], custom: ['menu:job', 'dashboard'], allowed: (k) => has(k, ['lead']), session: _s(['lead']));
      expect(without, isNot(contains('menu:job')));
    });

    test('ISAAC AI items need the business AI settings (hidden when unknown)', () {
      final t = shellTabById('menu:isaac-notebook')!;
      expect(shellTabGroup(t), 'ไอแซคเอไอ');
      expect(shellTabAllowed(t, _s(const []), (_) => true), isFalse);
      expect(shellTabAllowed(t, null, (_) => true), isFalse);
    });
  });

  group('ปรับแต่งเมนูล่าง', () {
    Future<AppConfig> pump(WidgetTester tester, List<String> keys) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(430, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final config = AppConfig();
      config.debugOverrideSession(_s(keys));
      config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({}));
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: config,
        child: const MaterialApp(home: TabSetupScreen(initial: ShellTabsConfig(roles: ['field'], tabs: ['dashboard']), fromSettings: true)),
      ));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      return config;
    }

    testWidgets('"เพิ่มแท็บ" is grouped like the เมนู page; ใบสั่งงาน can be added and saved', (tester) async {
      final config = await pump(tester, ['job', 'inspection', 'case', 'account', 'lead', 'calendar']);
      // Groups in the เมนู page order, only the ones with something to add.
      final groups = _keysWithPrefix('tab-group-');
      expect(groups, containsAll(['ทั่วไป', 'งานของฉัน', 'ลูกค้า', 'งานบริการ']));
      expect(groups, isNot(contains('งานขาย')), reason: 'no sales menus for this user');
      double y(String k) => tester.getTopLeft(find.byKey(ValueKey(k))).dy;
      expect(y('tab-group-ทั่วไป'), lessThan(y('tab-group-งานของฉัน')));
      expect(y('tab-group-ลูกค้า'), lessThan(y('tab-group-งานบริการ')));
      // ใบสั่งงาน sits in งานบริการ, below its heading.
      expect(find.byKey(const ValueKey('tab-option-menu:job')), findsOneWidget);
      expect(y('tab-option-menu:job'), greaterThan(y('tab-group-งานบริการ')));
      expect(find.byKey(const ValueKey('tab-option-menu:deal')), findsNothing, reason: 'no permission');

      await tester.tap(find.byKey(const ValueKey('tab-toggle-menu:job')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tab-chosen-menu:job')), findsOneWidget);
      await tester.tap(find.text('บันทึก'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(config.shellTabs, ['dashboard', 'menu:job']);
      await tester.pump(const Duration(seconds: 2));
    });
  });

  testWidgets('every เมนู tab route is in the real app router with a screen builder (no dead ends)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final config = AppConfig();
    config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({}));
    final router = createAppRouter(config);
    final missing = <String>[];
    for (final t in menuItemTabs) {
      final route = t.route!;
      if (RegExp(r'^/(crm|fsm)/[a-z_]+$').hasMatch(route)) continue;
      final m = router.configuration.findMatch(Uri.parse(route));
      if (m.isEmpty || m.last.route.builder == null) missing.add('${t.id} → $route');
    }
    expect(missing, isEmpty);
  });

  group('the tab screen', () {
    testWidgets('a CRM / FSM list item opens its list with the item title', (tester) async {
      final w = MenuItemTabScreen(def: shellTabById('menu:job')!);
      final built = w.build(_FakeContext());
      expect(built, isA<EntityListScreen>());
      expect((built as EntityListScreen).module, 'job');
      expect(built.title, 'ใบสั่งงาน');
    });

    testWidgets('any other item shows the router\'s own screen for its route', (tester) async {
      final def = shellTabById('menu:deal-pipeline')!;
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => Scaffold(body: MenuItemTabScreen(def: def))),
        GoRoute(path: def.route!, builder: (_, _) => const Text('PIPELINE SCREEN')),
      ]);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();
      expect(find.text('PIPELINE SCREEN'), findsOneWidget);
    });

    testWidgets('a route the router can\'t build in place → a card that opens it', (tester) async {
      final def = shellTabById('menu:deal-pipeline')!;
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => MenuItemTabScreen(def: def)),
        GoRoute(path: def.route!, redirect: (_, _) => '/done'),
        GoRoute(path: '/done', builder: (_, _) => const Text('OPENED')),
      ]);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('menu-tab-open-menu:deal-pipeline')));
      await tester.pumpAndSettle();
      expect(find.text('OPENED'), findsOneWidget);
    });
  });
}

class _FakeContext extends Fake implements BuildContext {}
