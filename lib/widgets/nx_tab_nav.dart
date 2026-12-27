import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/nx_motion.dart';
import 'nx_press_scale.dart';
import 'nx_glass.dart';
import '../core/i18n.dart';

class NxTabDestination {
  const NxTabDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.key,
  });

  /// Optional key on the item (tests, and bars that are not the shell's).
  final Key? key;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

class NxTabNav extends StatelessWidget {
  const NxTabNav({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelect,
    this.rail = false,
    this.docked = false,
    this.badges = const {},
    this.dots = const {},
    this.onLongPress,
  });

  /// Floating card height (icon circle + label) — matches the tab-setup preview.
  static const double barHeight = 76;
  static const double railWidth = 76;
  static const double inset = 8;
  static const double dot = 42;

  /// The floating card: nearly solid with a layered, accent-tinted shadow and a
  /// lit top edge, so it sits above the content instead of sinking into it.
  static Widget card(BuildContext context, {required EdgeInsetsGeometry padding, required Widget child}) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return NxGlass(
      radius: 28,
      sigma: 24,
      fillAlpha: dark ? 0.9 : 0.94,
      sheen: true,
      tint: dark ? cs.surfaceContainerHigh : cs.surface,
      shadows: dark
          ? [
              BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 30, spreadRadius: -2, offset: const Offset(0, 14)),
              BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 6, offset: const Offset(0, 2)),
            ]
          : [
              BoxShadow(color: cs.primary.withValues(alpha: 0.16), blurRadius: 32, spreadRadius: -4, offset: const Offset(0, 16)),
              BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 12, offset: const Offset(0, 4)),
              BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 1.5, offset: const Offset(0, 1)),
            ],
      padding: padding,
      child: child,
    );
  }

  final List<NxTabDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int>? onSelect;
  final bool rail;

  /// Tablet: only the glass card (rail column or compact bar) — the shell
  /// places it at the chosen dock position.
  final bool docked;

  /// Unread counts per destination index (0 / missing = no badge).
  final Map<int, int> badges;

  /// Destinations that show a small dot (something new, no count).
  final Set<int> dots;

  /// Long-press on a destination (quick actions).
  final ValueChanged<int>? onLongPress;

  @override
  Widget build(BuildContext context) {
    if (docked) {
      if (rail) return _RailCard(nav: this);
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: destinations.length * 84.0 + 12),
        child: NxTabBarCard(destinations: destinations, selectedIndex: selectedIndex, onSelect: onSelect, badges: badges, dots: dots, onLongPress: onLongPress),
      );
    }
    return rail ? _Rail(nav: this) : _Bar(nav: this);
  }
}

/// The bar body without the safe-area / floating padding — used live and in
/// the onboarding preview so both always look the same.
class NxTabBarCard extends StatelessWidget {
  const NxTabBarCard({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    this.onSelect,
    this.badges = const {},
    this.dots = const {},
    this.onLongPress,
  });

  final List<NxTabDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int>? onSelect;
  final Map<int, int> badges;
  final Set<int> dots;
  final ValueChanged<int>? onLongPress;

  @override
  Widget build(BuildContext context) {
    return NxTabNav.card(
      context,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: NxTabNav.inset),
      child: SizedBox(
        height: NxTabNav.barHeight - NxTabNav.inset * 2,
        child: Row(
          children: [
            for (var i = 0; i < destinations.length; i++)
              Expanded(
                child: _Item(
                  key: destinations[i].key,
                  dest: destinations[i],
                  selected: i == selectedIndex,
                  badge: badges[i] ?? 0,
                  dot: dots.contains(i),
                  onLongPress: onLongPress == null
                      ? null
                      : () {
                          HapticFeedback.mediumImpact();
                          onLongPress!(i);
                        },
                  onTap: onSelect == null
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          onSelect!(i);
                        },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.nav});
  final NxTabNav nav;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final wide = MediaQuery.sizeOf(context).width;
    return Padding(
      padding: EdgeInsets.fromLTRB(wide > 560 ? (wide - 528) / 2 : 16, 0, wide > 560 ? (wide - 528) / 2 : 16, 10 + pad.bottom),
      child: NxTabBarCard(
        destinations: nav.destinations,
        selectedIndex: nav.selectedIndex,
        onSelect: nav.onSelect,
        badges: nav.badges,
        dots: nav.dots,
        onLongPress: nav.onLongPress,
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({required this.nav});
  final NxTabNav nav;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 12, 6, 12),
        child: Align(
          alignment: Alignment.centerLeft,
          child: _RailCard(nav: nav),
        ),
      ),
    );
  }
}

class _RailCard extends StatelessWidget {
  const _RailCard({required this.nav});
  final NxTabNav nav;

  @override
  Widget build(BuildContext context) {
    final n = nav.destinations.length;
    return SizedBox(
      width: NxTabNav.railWidth,
      child: NxTabNav.card(
        context,
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < n; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _Item(
                  key: nav.destinations[i].key,
                  dest: nav.destinations[i],
                  selected: i == nav.selectedIndex,
                  badge: nav.badges[i] ?? 0,
                  dot: nav.dots.contains(i),
                  onLongPress: nav.onLongPress == null ? null : () => nav.onLongPress!(i),
                  onTap: nav.onSelect == null
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          nav.onSelect!(i);
                        },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({
    super.key,
    required this.dest,
    required this.selected,
    required this.onTap,
    this.badge = 0,
    this.dot = false,
    this.onLongPress,
  });

  final NxTabDestination dest;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final int badge;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final d = NxMotion.duration(context, 360);
    final lit = Color.lerp(cs.primary, Colors.white, 0.18)!;
    final circle = AnimatedContainer(
      duration: d,
      curve: NxMotion.settleCurve,
      width: NxTabNav.dot,
      height: NxTabNav.dot,
      transform: Matrix4.translationValues(0, selected ? -2 : 0, 0),
      transformAlignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: selected ? [lit, cs.primary] : [lit.withValues(alpha: 0), cs.primary.withValues(alpha: 0)],
        ),
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: cs.primary.withValues(alpha: selected ? 0.45 : 0),
            blurRadius: 16,
            spreadRadius: -2,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: AnimatedSwitcher(
        duration: d,
        child: Icon(
          selected ? dest.selectedIcon : dest.icon,
          key: ValueKey(selected),
          size: 20,
          color: selected ? cs.onPrimary : cs.onSurface.withValues(alpha: 0.62),
        ),
      ),
    );
    final withBadge = badge <= 0
        ? (!dot
            ? circle
            : Stack(
                clipBehavior: Clip.none,
                children: [
                  circle,
                  Positioned(
                    right: 2,
                    top: 2,
                    child: Container(
                      key: const ValueKey('nx-tab-dot'),
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: cs.error, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 1.5)),
                    ),
                  ),
                ],
              ))
        : Stack(
            clipBehavior: Clip.none,
            children: [
              circle,
              Positioned(
                right: -2,
                top: -2,
                // The count pops a little when it changes.
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(badge),
                  tween: Tween(begin: 0.6, end: 1),
                  duration: d,
                  curve: Curves.easeOutBack,
                  builder: (context, s, child) => Transform.scale(scale: s, child: child),
                  child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  constraints: const BoxConstraints(minWidth: 18),
                  decoration: BoxDecoration(
                    color: cs.error,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: cs.surface, width: 1.5),
                  ),
                  child: Text(
                    tr(badge > 99 ? '99+' : '$badge'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.onError, fontSize: 10, fontWeight: FontWeight.w700, height: 1.3),
                  ),
                ),
                ),
              ),
            ],
          );
    final body = Semantics(
      button: true,
      selected: selected,
      label: tr(dest.label),
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          withBadge,
          const SizedBox(height: 2),
          Text(
            tr(dest.label),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontSize: 11,
              height: 1.42,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? cs.onSurface : cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return body;
    return NxPressScale(onTap: onTap!, onLongPress: onLongPress, child: body);
  }
}
