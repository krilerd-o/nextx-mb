import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import '../core/nx_number.dart';
import 'app_bottom_sheet.dart';
import 'nx_icons.dart';

/// Building blocks of the UI 3.0 filter sheets (งานทุกบอร์ด, ปฏิทิน): a section
/// title, round pill choices, field rows that open a checkbox picker, and the
/// "ล้างทั้งหมด / แสดง N" footer.

/// One choice in a field picker.
class NxPickOption {
  const NxPickOption(this.value, this.label, {this.leading, this.raw = false});
  final String value;
  final String label;
  final Widget? leading;

  /// [label] is a name (not translated).
  final bool raw;
}

/// Labelled block of the sheet.
class NxFilterSection extends StatelessWidget {
  const NxFilterSection({super.key, required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Row(children: [
            Expanded(
              child: Text(tr(title), style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
            ),
            ?trailing,
          ]),
        ),
        child,
      ]),
    );
  }
}

/// Rounded pill: tinted with [color] when on.
class NxPillChoice extends StatelessWidget {
  const NxPillChoice({super.key, required this.label, required this.on, required this.onTap, this.icon, this.color});
  final String label;
  final bool on;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.primary;
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: on ? c.withValues(alpha: 0.14) : cs.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: on ? c : cs.outlineVariant.withValues(alpha: 0.5), width: on ? 1.5 : 1),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 16, color: on ? c : cs.onSurfaceVariant), const SizedBox(width: 6)],
            Text(tr(label), style: TextStyle(fontWeight: on ? FontWeight.w700 : FontWeight.w500, color: on ? c : cs.onSurface)),
          ]),
        ),
      ),
    );
  }
}

/// Card holding the field rows, separated by hairlines.
class NxFilterFieldCard extends StatelessWidget {
  const NxFilterFieldCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Column(children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(height: 1, indent: 60, color: cs.outlineVariant.withValues(alpha: 0.4)),
          children[i],
        ],
      ]),
    );
  }
}

/// One field row: icon, title, what is chosen (or "ทั้งหมด"), clear / chevron.
class NxFilterFieldRow extends StatelessWidget {
  const NxFilterFieldRow({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.active,
    required this.onTap,
    this.onClear,
    this.negated = false,
  });
  final IconData icon;
  final String title;
  final String summary;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  /// "ไม่ใช่ …" rule — the summary reads with a strike-through tint.
  final bool negated;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tone = negated ? cs.error : cs.primary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: (active ? tone : cs.onSurfaceVariant).withValues(alpha: active ? 0.14 : 0.08), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 18, color: active ? tone : cs.onSurfaceVariant),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr(title), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(color: active ? tone : cs.onSurfaceVariant, fontWeight: active ? FontWeight.w700 : null),
                ),
              ]),
            ),
            if (active && onClear != null)
              IconButton(
                tooltip: tr('ล้าง'),
                visualDensity: VisualDensity.compact,
                icon: Icon(NxI.x, size: 16, color: cs.onSurfaceVariant),
                onPressed: onClear,
              )
            else
              Icon(NxI.caretRight, size: 16, color: cs.onSurfaceVariant),
          ]),
        ),
      ),
    );
  }
}

/// "ล้างทั้งหมด" + "แสดง N {unit}" footer.
class NxFilterFooter extends StatelessWidget {
  const NxFilterFooter({super.key, required this.onClear, required this.onApply, this.count, this.counting = false, this.unit = 'รายการ'});
  final VoidCallback? onClear;
  final VoidCallback onApply;
  final int? count;
  final bool counting;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)))),
        child: Row(children: [
          TextButton(key: const ValueKey('nxf-clear'), onPressed: onClear, child: Text(tr('ล้างทั้งหมด'))),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton(
              key: const ValueKey('nxf-apply'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: const StadiumBorder()),
              onPressed: onApply,
              child: counting && count == null
                  ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                  : Text(count == null ? tr('แสดงผล') : '${tr('แสดง')} ${nxInt(count!)} ${tr(unit)}'),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Checkbox picker with a search box (and an optional "เป็น / ไม่ใช่" switch).
/// Returns (values, negated) or null when dismissed.
Future<(Set<String>, bool)?> showNxOptionPicker(
  BuildContext context, {
  required String title,
  required List<NxPickOption> options,
  required Set<String> selected,
  bool negatable = false,
  bool negated = false,
}) {
  return showNxSnapSheet<(Set<String>, bool)>(
    context: context,
    title: title,
    snaps: const [0.7, 0.92],
    builder: (ctx, c) => _OptionPicker(options: options, selected: selected, controller: c, search: options.length > 7, negatable: negatable, negated: negated),
  );
}

class _OptionPicker extends StatefulWidget {
  const _OptionPicker({required this.options, required this.selected, required this.controller, required this.search, required this.negatable, required this.negated});
  final List<NxPickOption> options;
  final Set<String> selected;
  final ScrollController controller;
  final bool search;
  final bool negatable;
  final bool negated;

  @override
  State<_OptionPicker> createState() => _OptionPickerState();
}

class _OptionPickerState extends State<_OptionPicker> {
  late final Set<String> _on = {...widget.selected};
  late bool _not = widget.negated;
  String _find = '';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final f = _find.toLowerCase();
    final shown = [
      for (final o in widget.options)
        if (f.isEmpty || o.label.toLowerCase().contains(f) || tr(o.label).toLowerCase().contains(f)) o,
    ];
    return Column(children: [
      if (widget.negatable)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: SegmentedButton<bool>(
            key: const ValueKey('nxf-pick-op'),
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(visualDensity: VisualDensity.compact),
            segments: [
              ButtonSegment(value: false, label: Text(tr('เป็น'))),
              ButtonSegment(value: true, label: Text(tr('ไม่เป็น'))),
            ],
            selected: {_not},
            onSelectionChanged: (s) => setState(() => _not = s.first),
          ),
        ),
      if (widget.search)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const ValueKey('nxf-pick-search'),
            onChanged: (v) => setState(() => _find = v.trim()),
            decoration: InputDecoration(hintText: tr('ค้นหา'), prefixIcon: const Icon(NxI.magnifyingGlass, size: 18), isDense: true),
          ),
        ),
      Expanded(
        child: ListView(
          controller: widget.controller,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          children: [
            for (final o in shown)
              CheckboxListTile(
                key: ValueKey('nxf-opt-${o.value}'),
                value: _on.contains(o.value),
                controlAffinity: ListTileControlAffinity.trailing,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                secondary: o.leading,
                title: Text(o.raw ? o.label : tr(o.label), maxLines: 1, overflow: TextOverflow.ellipsis),
                onChanged: (v) => setState(() => v == true ? _on.add(o.value) : _on.remove(o.value)),
              ),
            if (shown.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(tr('ไม่พบรายการ'), style: TextStyle(color: cs.onSurfaceVariant)))),
          ],
        ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
          child: Row(children: [
            TextButton(onPressed: _on.isEmpty ? null : () => setState(_on.clear), child: Text(tr('ล้าง'))),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                key: const ValueKey('nxf-pick-done'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46), shape: const StadiumBorder()),
                onPressed: () => Navigator.of(context).pop((Set<String>.of(_on), _not && _on.isNotEmpty)),
                child: Text(_on.isEmpty ? tr('เสร็จ') : '${tr('เลือก')} ${_on.length}'),
              ),
            ),
          ]),
        ),
      ),
    ]);
  }
}

/// "A, B +3" or "ทั้งหมด".
String nxFilterSummary(Set<String> values, String Function(String v) label, {bool negated = false}) {
  if (values.isEmpty) return tr('ทั้งหมด');
  final names = [for (final x in values.take(2)) label(x)];
  final s = values.length > 2 ? '${names.join(', ')} +${values.length - 2}' : names.join(', ');
  return negated ? '${tr('ไม่เป็น')} $s' : s;
}

/// Grey round icon (e.g. "ไม่มีผู้รับผิดชอบ" in a people list).
class NxRoundIcon extends StatelessWidget {
  const NxRoundIcon({super.key, required this.icon});
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(color: cs.onSurfaceVariant.withValues(alpha: 0.1), shape: BoxShape.circle),
      child: Icon(icon, size: 18, color: cs.onSurfaceVariant),
    );
  }
}
