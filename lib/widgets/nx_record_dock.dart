import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/i18n.dart';
import '../core/nx_breakpoint.dart';
import 'app_bottom_sheet.dart';
import 'nx_chrome.dart';
import 'nx_icons.dart';

/// One command on a record page's floating dock.
class NxDockItem {
  const NxDockItem(this.id, this.icon, this.label, this.onTap, {this.badge, this.primary = false, this.danger = false, this.moreOnly = false, this.warn = false});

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

  /// Delete and other destructive commands: red, and only under "เพิ่มเติม"
  /// (a primary + danger item is a red pill: "ลบ 3 รูป" in a selection dock).
  final bool danger;

  /// Only listed under "เพิ่มเติม".
  final bool moreOnly;

  /// Something needs attention (photos not uploaded yet): orange badge.
  final bool warn;

  NxDockItem copyWith({int? badge, bool? warn}) =>
      NxDockItem(id, icon, label, onTap, badge: badge ?? this.badge, primary: primary, danger: danger, moreOnly: moreOnly, warn: warn ?? this.warn);
}

/// Floating command dock for record pages (job, quotation, lead …): the most
/// used commands one tap away, everything else under "เพิ่มเติม".
///
/// A pill above the bottom edge in the opposite colour of the theme (like the
/// Workspace bulk dock). The number of slots follows the width it gets (a
/// 320px phone, the left pane of a tablet, a desktop): 3–6 commands plus the
/// primary step; the rest go to a grid sheet. Large text → fewer, wider
/// slots; a short screen (phone in landscape) → icons only.
///
/// With [prefsKey], a long-press on the dock lets the user pick which
/// commands sit on the bar (remembered per menu on this phone).
class NxRecordDock extends StatefulWidget {
  const NxRecordDock({super.key, required this.items, this.moreTitle = 'คำสั่งทั้งหมด', this.prefsKey});

  final List<NxDockItem> items;
  final String moreTitle;

  /// Where the user's own choice of bar commands is kept (e.g. `job`).
  final String? prefsKey;

  /// Space to leave under the page content so the dock never covers it.
  static const double reserve = 96;

  /// [reserve] for this screen (a short landscape screen has a slimmer dock).
  static double reserveOf(BuildContext context) => iconOnly(context) ? 72 : reserve;

  /// Icons without labels: a phone in landscape (little height left).
  static bool iconOnly(BuildContext context) => MediaQuery.sizeOf(context).height < 500;

  static bool _bigText(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) > 11.5;

  /// How many slots (commands + "เพิ่มเติม", without the primary pill) fit in [width].
  static int slotsFor(double width, {bool bigText = false, bool pill = false, bool pillIconOnly = false}) {
    final pillW = !pill ? 0.0 : (pillIconOnly ? 54.0 : 124.0);
    final min = bigText ? 80.0 : 56.0;
    final n = ((width - 12 - pillW) / min).floor();
    return n.clamp(3, bigText ? 4 : 6);
  }

  /// What sits on the bar: (bar items, primary, needs "เพิ่มเติม").
  /// [slots] counts the bar commands plus "เพิ่มเติม" and the primary pill.
  /// [pinned]: the user's own choice of bar commands (in order).
  static ({List<NxDockItem> bar, NxDockItem? primary, bool more}) layout(List<NxDockItem> items, {int slots = 5, List<String>? pinned}) {
    final primary = items.where((i) => i.primary).firstOrNull;
    var plain = [for (final i in items) if (!i.primary && !i.danger && !i.moreOnly) i];
    if (pinned != null && pinned.isNotEmpty) {
      final byId = {for (final i in items) if (!i.primary && !i.danger) i.id: i};
      final chosen = [for (final id in pinned) ?byId[id]];
      if (chosen.isNotEmpty) plain = chosen;
    }
    final hidden = items.any((i) => !i.primary && (i.danger || i.moreOnly)) || (pinned != null && pinned.isNotEmpty);
    final room = slots - (primary == null ? 0 : 1);
    if (!hidden && plain.length <= room) return (bar: plain, primary: primary, more: false);
    return (bar: plain.take(room - 1).toList(), primary: primary, more: true);
  }

  /// Test hook / sign-out: forget the remembered bar choices.
  @visibleForTesting
  static void debugResetPins() => _NxRecordDockState._pins.clear();

  @override
  State<NxRecordDock> createState() => _NxRecordDockState();
}

class _NxRecordDockState extends State<NxRecordDock> {
  /// Remembered bar choices per [NxRecordDock.prefsKey] (loaded once).
  static final Map<String, List<String>> _pins = {};
  static String _pref(String k) => 'record_dock.$k';

  @override
  void initState() {
    super.initState();
    final k = widget.prefsKey;
    if (k != null && !_pins.containsKey(k)) _load(k);
  }

  Future<void> _load(String k) async {
    try {
      final p = await SharedPreferences.getInstance();
      _pins[k] = p.getStringList(_pref(k)) ?? const [];
    } catch (_) {
      _pins[k] = const [];
    }
    if (mounted) setState(() {});
  }

  Future<void> _customize() async {
    final k = widget.prefsKey;
    if (k == null) return;
    HapticFeedback.mediumImpact();
    final choices = [for (final i in widget.items) if (!i.primary && !i.danger) i];
    final current = _pins[k] ?? const [];
    final shown = NxRecordDock.layout(widget.items, pinned: current).bar.map((i) => i.id).toList();
    final picked = await showAppBottomSheet<List<String>>(
      context: context,
      title: tr('ปุ่มบนแถบคำสั่ง'),
      child: _DockCustomizer(items: choices, initial: shown, max: 4),
    );
    if (picked == null) return;
    _pins[k] = picked;
    try {
      final p = await SharedPreferences.getInstance();
      picked.isEmpty ? await p.remove(_pref(k)) : await p.setStringList(_pref(k), picked);
    } catch (_) {}
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final fg = cs.onInverseSurface;
    final iconOnly = NxRecordDock.iconOnly(context);
    final big = NxRecordDock._bigText(context);
    final pinned = widget.prefsKey == null ? null : _pins[widget.prefsKey];
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth.isFinite ? box.maxWidth : MediaQuery.sizeOf(context).width;
      final hasPrimary = items.any((i) => i.primary);
      // Narrow (a mini phone, a side pane) or large text: the pill keeps its icon only.
      final pillIconOnly = hasPrimary && (big || iconOnly || w < 360);
      final slots = NxRecordDock.slotsFor(w, bigText: big, pill: hasPrimary, pillIconOnly: pillIconOnly) + (hasPrimary ? 1 : 0);
      final l = NxRecordDock.layout(items, slots: slots, pinned: pinned);
      return GestureDetector(
        onLongPress: widget.prefsKey == null ? null : _customize,
        child: Material(
          key: const ValueKey('record-dock'),
          color: cs.inverseSurface,
          elevation: 10,
          shadowColor: Colors.black54,
          borderRadius: BorderRadius.circular(iconOnly ? 20 : 24),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              children: [
                for (final i in l.bar) Expanded(child: _DockButton(item: i, color: fg, iconOnly: iconOnly)),
                if (l.more)
                  Expanded(
                    child: _DockButton(
                      item: NxDockItem('more', NxI.dotsThree, 'เพิ่มเติม', () => showRecordDockMore(context, items, title: widget.moreTitle, onBar: [for (final i in l.bar) i.id])),
                      color: fg,
                      iconOnly: iconOnly,
                    ),
                  ),
                if (l.primary != null) ...[
                  const SizedBox(width: 4),
                  _PrimaryPill(item: l.primary!, iconOnly: pillIconOnly, short: iconOnly),
                ],
              ],
            ),
          ),
        ),
      );
    });
  }
}

/// Every command of the page as a grid (the dock's "เพิ่มเติม"): the ones
/// already on the bar first (dimmed), then the others, delete last.
Future<void> showRecordDockMore(BuildContext context, List<NxDockItem> items, {String title = 'คำสั่งทั้งหมด', List<String> onBar = const []}) async {
  final top = [for (final i in items) if (onBar.contains(i.id)) i];
  final rest = [
    ...items.where((i) => !onBar.contains(i.id) && !i.danger),
    ...items.where((i) => !onBar.contains(i.id) && i.danger),
  ];
  final picked = await showAppBottomSheet<NxDockItem>(
    context: context,
    title: tr(title),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          child: LayoutBuilder(builder: (context, box) {
            // ~96px per tile: 3 on a narrow pane, up to 6 on a wide sheet.
            final cols = (box.maxWidth / 96).floor().clamp(3, 6);
            final w = box.maxWidth / cols;
            Widget group(String label, List<NxDockItem> list, {bool dim = false}) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
                      child: Text(tr(label), style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    ),
                    Wrap(children: [for (final i in list) SizedBox(width: w, child: _MoreTile(item: i, dim: dim))]),
                  ],
                );
            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (top.isNotEmpty && rest.isNotEmpty) ...[
                group('คำสั่งอื่น', rest),
                const SizedBox(height: 6),
                group('บนแถบคำสั่ง', top, dim: true),
              ] else
                Wrap(children: [for (final i in [...top, ...rest]) SizedBox(width: w, child: _MoreTile(item: i))]),
            ]);
          }),
        ),
      ),
    ),
  );
  if (picked != null) picked.onTap();
}

class _Badge extends StatelessWidget {
  const _Badge({required this.item, required this.border});
  final NxDockItem item;
  final Color border;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = item.badge ?? 0;
    final bg = item.warn ? const Color(0xFFF59E0B) : cs.primary;
    final fg = item.warn ? Colors.black : cs.onPrimary;
    return Container(
      key: ValueKey('dock-${item.id}-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      constraints: const BoxConstraints(minWidth: 18),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99), border: Border.all(color: border, width: 1.5)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (item.warn) ...[Icon(NxI.warning, key: ValueKey('dock-${item.id}-warn'), size: 9, color: fg), if (n > 0) const SizedBox(width: 2)],
        if (n > 0)
          Text(
            n > 999 ? '999+' : '$n',
            textAlign: TextAlign.center,
            textScaler: TextScaler.noScaling,
            style: TextStyle(fontSize: 9.5, height: 1.2, fontWeight: FontWeight.w800, color: fg),
          ),
      ]),
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({required this.item, required this.color, this.iconOnly = false});
  final NxDockItem item;
  final Color color;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = tr(item.label);
    final hasBadge = (item.badge ?? 0) > 0 || item.warn;
    Widget body = InkWell(
      key: ValueKey('dock-${item.id}'),
      borderRadius: BorderRadius.circular(16),
      onTap: () {
        HapticFeedback.selectionClick();
        item.onTap();
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: iconOnly ? 42 : 50),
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
                  if (hasBadge) Positioned(right: -12, top: -6, child: _Badge(item: item, border: cs.inverseSurface)),
                ],
              ),
              if (!iconOnly) ...[
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // Large text: capped so the label still fits its slot.
                  textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15),
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color.withValues(alpha: 0.92)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (iconOnly) body = Tooltip(message: label, child: body);
    return Semantics(
      button: true,
      label: item.badge == null ? label : '$label ${item.badge}',
      excludeSemantics: true,
      child: body,
    );
  }
}

class _PrimaryPill extends StatelessWidget {
  const _PrimaryPill({required this.item, this.iconOnly = false, this.short = false});
  final NxDockItem item;

  /// A round icon button (narrow dock / large text), label in the tooltip.
  final bool iconOnly;

  /// Slimmer (landscape dock).
  final bool short;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = item.danger ? cs.error : cs.primary;
    final fg = item.danger ? cs.onError : cs.onPrimary;
    final label = tr(item.label);
    void tap() {
      HapticFeedback.lightImpact();
      item.onTap();
    }

    if (iconOnly) {
      return Tooltip(
        message: label,
        child: Semantics(
          button: true,
          label: label,
          excludeSemantics: true,
          child: Material(
            color: bg,
            shape: const CircleBorder(),
            child: InkWell(
              key: ValueKey('dock-${item.id}'),
              customBorder: const CircleBorder(),
              onTap: tap,
              child: SizedBox(width: short ? 42 : 50, height: short ? 42 : 50, child: Icon(item.icon, size: 21, color: fg)),
            ),
          ),
        ),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 150),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: ValueKey('dock-${item.id}'),
          borderRadius: BorderRadius.circular(18),
          onTap: tap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: short ? 10 : 13),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(item.icon, size: 19, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15),
                  style: TextStyle(fontWeight: FontWeight.w800, color: fg),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({required this.item, this.dim = false});
  final NxDockItem item;

  /// Already on the bar: shown fainter.
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tint = item.danger ? cs.error : (item.primary ? cs.primary : cs.onSurface);
    return Opacity(
      opacity: dim ? 0.6 : 1,
      child: InkWell(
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
                if ((item.badge ?? 0) > 0 || item.warn) Positioned(right: -4, top: -4, child: _Badge(item: item, border: cs.surface)),
              ]),
            ),
            const SizedBox(height: 6),
            Text(tr(item.label), maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(color: item.danger ? cs.error : null)),
          ]),
        ),
      ),
    );
  }
}

/// Long-press on the dock: pick up to [max] commands for the bar (in tap
/// order), or go back to the default set.
class _DockCustomizer extends StatefulWidget {
  const _DockCustomizer({required this.items, required this.initial, required this.max});
  final List<NxDockItem> items;
  final List<String> initial;
  final int max;

  @override
  State<_DockCustomizer> createState() => _DockCustomizerState();
}

class _DockCustomizerState extends State<_DockCustomizer> {
  late final List<String> _on = widget.initial.take(widget.max).toList();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('เลือกได้สูงสุด ${widget.max} ปุ่ม ตามลำดับที่แตะ คำสั่งอื่นยังอยู่ใน "เพิ่มเติม"'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final i in widget.items)
            FilterChip(
              key: ValueKey('dock-pin-${i.id}'),
              avatar: Icon(i.icon, size: 18),
              label: Text(_on.contains(i.id) ? '${_on.indexOf(i.id) + 1}. ${tr(i.label)}' : tr(i.label)),
              selected: _on.contains(i.id),
              showCheckmark: false,
              onSelected: (v) => setState(() {
                if (!v) {
                  _on.remove(i.id);
                } else if (_on.length < widget.max) {
                  _on.add(i.id);
                }
              }),
            ),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          TextButton(key: const ValueKey('dock-pin-reset'), onPressed: () => Navigator.of(context).pop(const <String>[]), child: Text(tr('คืนค่าเริ่มต้น'))),
          const Spacer(),
          FilledButton(
            key: const ValueKey('dock-pin-save'),
            onPressed: _on.isEmpty ? null : () => Navigator.of(context).pop(List<String>.of(_on)),
            child: Text(tr('บันทึก')),
          ),
        ]),
      ]),
    );
  }
}

/// Places a [NxRecordDock] over a page: floats above the bottom edge, slides
/// away while scrolling down (back on scroll up) and while typing.
///
/// - On an opened foldable it never sits across the fold: it moves to the
///   side of the fold that holds most of the page.
/// - Under the app's floating tab bar (phone layout) it takes the bar's place
///   when the bar slides away.
class NxRecordDockHost extends StatefulWidget {
  const NxRecordDockHost({super.key, required this.child, this.dock, this.recordKey});
  final Widget child;

  /// Null = no dock (another tab is open).
  final Widget? dock;

  /// A new record (split view picked another row) shows the dock again.
  final Object? recordKey;

  @override
  State<NxRecordDockHost> createState() => _NxRecordDockHostState();
}

class _NxRecordDockHostState extends State<NxRecordDockHost> {
  bool _shown = true;
  double _left = 0;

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
    if ((old.dock == null && widget.dock != null) || old.recordKey != widget.recordKey) _shown = true;
  }

  /// Where the host starts on screen (for the fold), checked after layout.
  void _measure() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final x = box.localToGlobal(Offset.zero).dx;
    if ((x - _left).abs() > 0.5) setState(() => _left = x);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final typing = mq.viewInsets.bottom > 0;
    final visible = widget.dock != null && _shown && !typing;
    final hinge = NxBreakpoint.verticalHinge(context);
    if (hinge != null) WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return NotificationListener<UserScrollNotification>(
      onNotification: _onScroll,
      child: LayoutBuilder(builder: (context, box) {
        var left = 12.0, right = 12.0;
        if (hinge != null) {
          // The fold in this host's own coordinates.
          final a = hinge.left - _left, b = hinge.right - _left;
          if (a > 0 && b < box.maxWidth) {
            // Keep to the wider side of the fold.
            if (a >= box.maxWidth - b) {
              right = box.maxWidth - a + 12;
            } else {
              left = b + 12;
            }
          }
        }
        // Inside the phone shell the bottom padding holds the floating tab
        // bar; when the bar slides away the dock takes its place.
        final barSpace = mq.padding.bottom - mq.viewPadding.bottom;
        return Stack(children: [
          Positioned.fill(child: widget.child),
          if (widget.dock != null)
            ValueListenableBuilder<bool>(
              valueListenable: NxChromeBus.hidden,
              builder: (context, barAway, dock) => AnimatedPositioned(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                left: left,
                right: right,
                bottom: (barAway && barSpace > 40 ? mq.viewPadding.bottom : mq.padding.bottom) + 12,
                child: dock!,
              ),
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
        ]);
      }),
    );
  }
}
