import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import 'app_bottom_sheet.dart';
import 'nx_icons.dart';

Color? _hex(Object? v) {
  final s = '${v ?? ''}'.trim().replaceFirst('#', '');
  if (s.length != 6) return null;
  final n = int.tryParse(s, radix: 16);
  return n == null ? null : Color(0xFF000000 | n);
}

/// "แท็ก": every tag of the catalog as a coloured chip; a tap adds or removes
/// it at once (the sheet stays open), with search when the list is long.
/// [onToggle] returns false when the server refused the change.
/// Resolves to true when anything changed.
Future<bool> showRecordTagSheet(
  BuildContext context, {
  required List<Map<String, dynamic>> catalog,
  required Set<String> selected,
  required Future<bool> Function(Map<String, dynamic> tag, bool add) onToggle,
}) async {
  final changed = await showAppBottomSheet<bool>(
    context: context,
    title: tr('แท็ก'),
    child: _TagSheet(catalog: catalog, selected: selected, onToggle: onToggle),
  );
  return changed == true;
}

class _TagSheet extends StatefulWidget {
  const _TagSheet({required this.catalog, required this.selected, required this.onToggle});
  final List<Map<String, dynamic>> catalog;
  final Set<String> selected;
  final Future<bool> Function(Map<String, dynamic> tag, bool add) onToggle;

  @override
  State<_TagSheet> createState() => _TagSheetState();
}

class _TagSheetState extends State<_TagSheet> {
  late final Set<String> _on = {...widget.selected};
  final Set<String> _busy = {};
  String _q = '';
  bool _changed = false;

  Future<void> _toggle(Map<String, dynamic> t) async {
    final id = '${t['id']}';
    if (_busy.contains(id)) return;
    final add = !_on.contains(id);
    HapticFeedback.selectionClick();
    setState(() {
      _busy.add(id);
      add ? _on.add(id) : _on.remove(id);
    });
    final ok = await widget.onToggle(t, add);
    if (!mounted) return;
    setState(() {
      _busy.remove(id);
      if (ok) {
        _changed = true;
      } else {
        add ? _on.remove(id) : _on.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final q = _q.trim().toLowerCase();
    final list = [for (final t in widget.catalog) if (q.isEmpty || '${t['name'] ?? ''}'.toLowerCase().contains(q)) t];
    return Column(key: const ValueKey('tag-sheet'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
        _on.isEmpty ? tr('แตะแท็กเพื่อติดกับรายการนี้') : '${tr('ติดอยู่')} ${_on.length} · ${tr('แตะอีกครั้งเพื่อเอาออก')}',
        style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
      if (widget.catalog.length > 12) ...[
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('tag-search'),
          decoration: InputDecoration(prefixIcon: const Icon(NxI.magnifyingGlass, size: 18), hintText: tr('ค้นหาแท็ก'), isDense: true),
          onChanged: (v) => setState(() => _q = v),
        ),
      ],
      const SizedBox(height: 14),
      if (list.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(tr('ไม่พบแท็ก'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        )
      else
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final t in list)
            Builder(builder: (context) {
              final id = '${t['id']}';
              final on = _on.contains(id);
              final c = _hex(t['color']) ?? cs.primary;
              return FilterChip(
                key: ValueKey('tag-chip-$id'),
                selected: on,
                showCheckmark: false,
                avatar: _busy.contains(id)
                    ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: c))
                    : Icon(on ? NxI.checkCircle : NxI.tag, size: 16, color: c),
                label: Text(tr('${t['name'] ?? ''}')),
                labelStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: on ? FontWeight.w800 : FontWeight.w600, color: on ? c : cs.onSurface),
                selectedColor: c.withValues(alpha: 0.16),
                side: BorderSide(color: on ? c.withValues(alpha: 0.6) : cs.outlineVariant),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
                onSelected: (_) => _toggle(t),
              );
            }),
        ]),
      const SizedBox(height: 18),
      FilledButton(
        key: const ValueKey('tag-done'),
        onPressed: () => Navigator.of(context).pop(_changed),
        child: Text(tr('เสร็จ')),
      ),
    ]);
  }
}
