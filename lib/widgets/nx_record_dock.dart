import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import 'app_bottom_sheet.dart';
import 'nx_icons.dart';

/// One command on a record page's floating dock.
class NxDockItem {
  const NxDockItem(this.id, this.icon, this.label, this.onTap, {this.badge, this.primary = false, this.danger = false, this.moreOnly = false});

  final String id;
  final IconData icon;

  /// Thai text (translated when shown).
  final String label;
  final VoidCallback onTap;

  /// Small count on the icon (photos, files …).
  final int? badge;

  /// The record's next step (close the job, send for approval …): a filled
  /// pill at the end of the dock.
  final bool primary;

  /// Delete and other destructive commands: red, and only under "เพิ่มเติม".
  final bool danger;

  /// Only listed under "เพิ่มเติม".
  final bool moreOnly;
}

/// Floating command dock for record pages (job, quotation, lead …): the most
/// used commands one tap away, everything else under "เพิ่มเติม".
///
/// A pill above the bottom edge in the opposite colour of the theme (like the
/// Workspace bulk dock). Up to five slots: when there are more commands, the
/// first ones (and the primary step) stay and the rest go to a grid sheet.
class NxRecordDock extends StatelessWidget {
  const NxRecordDock({super.key, required this.items, this.moreTitle = 'คำสั่งทั้งหมด'});

  final List<NxDockItem> items;
  final String moreTitle;

  /// Space to leave under the page content so the dock never covers it.
  static const double reserve = 96;

  static const int _slots = 5;

  /// What sits on the bar: (bar items, primary, needs "เพิ่มเติม").
  static ({List<NxDockItem> bar, NxDockItem? primary, bool more}) layout(List<NxDockItem> items) {
    final primary = items.where((i) => i.primary).firstOrNull;
    final plain = [for (final i in items) if (!i.primary && !i.danger && !i.moreOnly) i];
    final hidden = items.any((i) => i.danger || i.moreOnly);
    final room = _slots - (primary == null ? 0 : 1);
    if (!hidden && plain.length <= room) return (bar: plain, primary: primary, more: false);
    return (bar: plain.take(room - 1).toList(), primary: primary, more: true);
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final fg = cs.onInverseSurface;
    final l = layout(items);
    return Material(
      key: const ValueKey('record-dock'),
      color: cs.inverseSurface,
      elevation: 10,
      shadowColor: Colors.black54,
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
        child: Row(
          children: [
            for (final i in l.bar) Expanded(child: _DockButton(item: i, color: fg)),
            if (l.more)
              Expanded(
                child: _DockButton(
                  item: NxDockItem('more', NxI.dotsThree, 'เพิ่มเติม', () => showRecordDockMore(context, items, title: moreTitle)),
                  color: fg,
                ),
              ),
            if (l.primary != null) ...[
              const SizedBox(width: 4),
              _PrimaryPill(item: l.primary!),
            ],
          ],
        ),
      ),
    );
  }
}

/// Every command of the page as a grid (the dock's "เพิ่มเติม").
Future<void> showRecordDockMore(BuildContext context, List<NxDockItem> items, {String title = 'คำสั่งทั้งหมด'}) async {
  final picked = await showAppBottomSheet<NxDockItem>(
    context: context,
    title: tr(title),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth / 4;
        return Wrap(
          children: [
            for (final i in [...items.where((i) => !i.danger), ...items.where((i) => i.danger)])
              SizedBox(width: w, child: _MoreTile(item: i)),
          ],
        );
      }),
    ),
  );
  if (picked != null) picked.onTap();
}

class _DockButton extends StatelessWidget {
  const _DockButton({required this.item, required this.color});
  final NxDockItem item;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = tr(item.label);
    return Semantics(
      button: true,
      label: item.badge == null ? label : '$label ${item.badge}',
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('dock-${item.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          HapticFeedback.selectionClick();
          item.onTap();
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(item.icon, size: 22, color: color),
                    if ((item.badge ?? 0) > 0)
                      Positioned(
                        right: -12,
                        top: -6,
                        child: Container(
                          key: ValueKey('dock-${item.id}-badge'),
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          constraints: const BoxConstraints(minWidth: 18),
                          decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(99), border: Border.all(color: cs.inverseSurface, width: 1.5)),
                          child: Text(
                            item.badge! > 999 ? '999+' : '${item.badge}',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 9.5, height: 1.2, fontWeight: FontWeight.w800, color: cs.onPrimary),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color.withValues(alpha: 0.92))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PrimaryPill extends StatelessWidget {
  const _PrimaryPill({required this.item});
  final NxDockItem item;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 150),
      child: Material(
        color: cs.primary,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: ValueKey('dock-${item.id}'),
          borderRadius: BorderRadius.circular(18),
          onTap: () {
            HapticFeedback.lightImpact();
            item.onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(item.icon, size: 19, color: cs.onPrimary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(tr(item.label), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, color: cs.onPrimary)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({required this.item});
  final NxDockItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tint = item.danger ? cs.error : (item.primary ? cs.primary : cs.onSurface);
    return InkWell(
      key: ValueKey('dock-more-${item.id}'),
      borderRadius: BorderRadius.circular(16),
      onTap: () => Navigator.of(context).pop(item),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Column(children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: item.danger ? cs.error.withValues(alpha: 0.1) : (item.primary ? cs.primary.withValues(alpha: 0.14) : cs.surfaceContainerHighest),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
              Icon(item.icon, size: 24, color: tint),
              if ((item.badge ?? 0) > 0)
                Positioned(
                  right: 4,
                  top: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(99)),
                    child: Text(item.badge! > 999 ? '999+' : '${item.badge}', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: cs.onPrimary)),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 6),
          Text(tr(item.label), maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(color: item.danger ? cs.error : null)),
        ]),
      ),
    );
  }
}

/// Places a [NxRecordDock] over a page: floats above the bottom edge, slides
/// away while scrolling down (back on scroll up) and while typing.
class NxRecordDockHost extends StatefulWidget {
  const NxRecordDockHost({super.key, required this.child, this.dock});
  final Widget child;

  /// Null = no dock (another tab is open).
  final Widget? dock;

  @override
  State<NxRecordDockHost> createState() => _NxRecordDockHostState();
}

class _NxRecordDockHostState extends State<NxRecordDockHost> {
  bool _shown = true;

  bool _onScroll(UserScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final show = switch (n.direction) {
      ScrollDirection.reverse => false,
      ScrollDirection.forward => true,
      ScrollDirection.idle => _shown,
    };
    if (show != _shown) setState(() => _shown = show);
    return false;
  }

  @override
  void didUpdateWidget(NxRecordDockHost old) {
    super.didUpdateWidget(old);
    if (old.dock == null && widget.dock != null) _shown = true;
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final typing = mq.viewInsets.bottom > 0;
    final visible = widget.dock != null && _shown && !typing;
    return NotificationListener<UserScrollNotification>(
      onNotification: _onScroll,
      child: Stack(children: [
        Positioned.fill(child: widget.child),
        if (widget.dock != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: mq.padding.bottom + 12,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: IgnorePointer(
                  ignoring: !visible,
                  child: AnimatedSlide(
                    offset: visible ? Offset.zero : const Offset(0, 1.6),
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: visible ? 1 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: widget.dock,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}
