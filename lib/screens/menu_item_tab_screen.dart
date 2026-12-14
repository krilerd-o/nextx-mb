import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/i18n.dart';
import '../core/shell_tabs.dart';
import '../widgets/nx_icons.dart';
import 'crm/entity_list_screen.dart';

/// A เมนู page item pinned to the bottom bar (`menu:<id>`, e.g. ใบสั่งงาน): the same screen
/// the เมนู page opens for it, shown inside the tab.
///
/// - CRM / FSM lists (`/crm/<module>`, `/fsm/<module>`) → the list screen with the item's title.
/// - Any other route → the app router's own builder for that route.
/// - A route the router can't build in place (redirect only) → a card that opens it.
class MenuItemTabScreen extends StatelessWidget {
  const MenuItemTabScreen({super.key, required this.def});
  final ShellTabDef def;

  static final _list = RegExp(r'^/(crm|fsm)/([a-z_]+)$');

  /// The router's screen for [route], or null when it has no plain builder.
  static Widget? routeScreen(BuildContext context, String route) {
    final router = GoRouter.maybeOf(context);
    if (router == null) return null;
    try {
      final matches = router.configuration.findMatch(Uri.parse(route));
      if (matches.isEmpty) return null;
      final leaf = matches.last;
      final r = leaf.route;
      if (r.builder == null || r.redirect != null) return null;
      return r.builder!(context, leaf.buildState(router.configuration, matches));
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final route = def.route ?? '';
    final m = _list.firstMatch(route);
    if (m != null) return EntityListScreen(module: m.group(2)!, title: def.label);
    final screen = routeScreen(context, route);
    if (screen != null) return KeyedSubtree(key: ValueKey('menu-tab-${def.id}'), child: screen);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(def.label))),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(def.icon, size: 44, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text(tr(def.description), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: ValueKey('menu-tab-open-${def.id}'),
              onPressed: route.isEmpty ? null : () => context.push(route),
              icon: const Icon(NxI.arrowSquareOut),
              label: Text('${tr('เปิด')} ${tr(def.label)}'),
            ),
          ]),
        ),
      ),
    );
  }
}
