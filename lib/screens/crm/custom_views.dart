import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/fields/nx_field_chrome.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_shake.dart';
import '../../widgets/nx_unsaved_guard.dart';
import '../../widgets/nx_icon_button_style.dart';

/// Label of a NEXTX field/option map in the current UI language.
String nxLabel(Map m, {String fallback = ''}) {
  final en = m['label_en'] ?? m['labelEn'] ?? m['value_en'];
  final th = m['label_th'] ?? m['labelTh'] ?? m['value_th'];
  final v = (L10n.isEn ? (en ?? m['label'] ?? th) : (th ?? m['label'] ?? en)) ?? m['name'] ?? m['value'] ?? fallback;
  return v.toString();
}

/// A NEXTX Custom View (มุมมอง) as returned by `/api/customviews`.
class CustomView {
  CustomView(this.raw);
  final Map<String, dynamic> raw;

  String get id => raw['id'].toString();
  String get name => raw['name']?.toString() ?? '';
  bool get isSystem => raw['is_system'] == true;
  bool get isDefault => raw['is_default'] == true;
  bool get canEdit => raw['can_edit'] == true;
  bool get canDelete => raw['can_delete'] == true;
  bool get canDuplicate => raw['can_duplicate'] != false;
  String get visibility => raw['visibility']?.toString() ?? 'private';
  List get conditions => raw['conditions'] is List ? raw['conditions'] as List : const [];
  String get displayName => isSystem && name.toLowerCase() == 'all' ? tr('ทั้งหมด') : name;
}

/// Views visible to the user, grouped like the web picker.
class CustomViewList {
  CustomViewList(this.views, this.groups, this.defaultId);
  final List<CustomView> views;
  final List<({String label, List<CustomView> items})> groups;
  final String? defaultId;

  static CustomViewList from(Map<String, dynamic> data) {
    final views = [
      for (final v in (data['list'] as List? ?? const []))
        if (v is Map) CustomView(Map<String, dynamic>.from(v)),
    ];
    final byId = {for (final v in views) v.id: v};
    final groups = <({String label, List<CustomView> items})>[];
    for (final g in (data['groups'] as List? ?? const [])) {
      if (g is! Map) continue;
      final items = [
        for (final it in (g['items'] as List? ?? const []))
          if (it is Map && byId[it['id'].toString()] != null) byId[it['id'].toString()]!,
      ];
      if (items.isEmpty) continue;
      final label = (L10n.isEn ? g['labelEn'] : g['labelTh'])?.toString() ?? g['key'].toString();
      groups.add((label: label, items: items));
    }
    if (groups.isEmpty && views.isNotEmpty) groups.add((label: 'มุมมอง', items: views));
    return CustomViewList(views, groups, data['default_id']?.toString());
  }
}

/// Names the list screen already knows, so a view can be summed up in words
/// ("สถานะ: ใหม่, ติดต่อแล้ว · เดือนนี้") instead of "2 เงื่อนไข".
class CvLabels {
  const CvLabels({this.fields = const {}, this.values = const {}, this.presets = const {}, this.users = const {}});

  /// field name → label
  final Map<String, String> fields;

  /// field name → (option value → label)
  final Map<String, Map<String, String>> values;

  /// period preset → label
  final Map<String, String> presets;

  /// user id → name (owner conditions)
  final Map<String, String> users;

  static const empty = CvLabels();
}

/// One line about what a view shows, or '' when it shows everything.
String cvSummary(CustomView v, [CvLabels l = CvLabels.empty]) {
  final parts = <String>[];
  final conds = [for (final c in v.conditions) if (c is Map) c];
  if (conds.isNotEmpty) {
    final c = conds.first;
    final field = c['field']?.toString() ?? '';
    final op = c['operator']?.toString() ?? 'eq';
    final raw = c['value'];
    final vals = raw is List ? [for (final x in raw) x.toString()] : ['${raw ?? ''}'];
    final names = [
      for (final x in vals)
        if (x.isNotEmpty) l.values[field]?[x] ?? l.users[x] ?? x,
    ];
    final label = l.fields[field] ?? (field == 'smownerid' ? tr('เจ้าของ') : field);
    final sign = switch (op) {
      'neq' || 'not_in' => '≠',
      'contains' => '~',
      'gt' => '>',
      'lt' => '<',
      'gte' => '≥',
      'lte' => '≤',
      _ => '=',
    };
    if (op == 'is_empty') {
      parts.add('$label ${tr('ว่าง')}');
    } else if (op == 'is_not_empty') {
      parts.add('$label ${tr('ไม่ว่าง')}');
    } else if (names.isEmpty) {
      parts.add(label);
    } else {
      final shown = names.length > 2 ? '${names.take(2).join(', ')} +${names.length - 2}' : names.join(', ');
      parts.add(sign == '=' ? '$label: $shown' : '$label $sign $shown');
    }
    if (conds.length > 1) parts.add(tr('อีก ${conds.length - 1} เงื่อนไข'));
  }
  final p = v.raw['period'];
  if (p is Map && '${p['preset'] ?? ''}'.isNotEmpty) {
    final preset = p['preset'].toString();
    parts.add(l.presets[preset] ?? preset);
  }
  return parts.join(' · ');
}

/// Kind of a view: icon + tint (system / private / public / shared).
(IconData, Color) cvKind(CustomView v) {
  if (v.isSystem) return (NxI.squaresFour, const Color(0xFF64748B));
  return switch (v.visibility) {
    'public' => (NxI.globe, const Color(0xFF0EA5E9)),
    'share' => (NxI.users, const Color(0xFF8B5CF6)),
    _ => (NxI.lock, const Color(0xFFF59E0B)),
  };
}

String cvVisibilityLabel(String v) => switch (v) { 'public' => 'สาธารณะ', 'share' => 'แชร์', _ => 'ส่วนตัว' };

/// Bottom sheet: pick a view; per-view actions (use / edit / duplicate /
/// make default / delete, by permission) and "create view". Returns the id to
/// apply ('' = back to the default), or null if unchanged.
Future<String?> showCustomViewPicker(
  BuildContext context, {
  required String module,
  required CustomViewList views,
  required String? currentId,
  required Future<void> Function() onChanged,
  CvLabels labels = CvLabels.empty,
}) {
  return showAppBottomSheet<String>(
    context: context,
    title: null,
    child: _CvPicker(module: module, views: views, currentId: currentId, onChanged: onChanged, labels: labels),
  );
}

/// Opens the editor (new, or a copy / edit of [v]); returns the saved view's id.
Future<String?> openCustomViewEditor(BuildContext context, {required String module, CustomView? v, bool copy = false, Map<String, dynamic>? prefill}) async {
  final api = context.read<AppConfig>().apiClient;
  Map<String, dynamic>? initial = prefill ?? v?.raw;
  if (copy && v != null) {
    try {
      initial = await api.duplicateCustomView(v.id);
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
      return null;
    }
  }
  if (!context.mounted) return null;
  final saved = await nxPush<Map<String, dynamic>>(
    context,
    CustomViewEditorScreen(module: module, initial: initial, selectName: copy),
    root: true,
  );
  // Deleted from the editor: '' (back to the default view).
  if (saved != null && saved['deleted'] != null) return '';
  final savedId = saved == null ? null : saved['id']?.toString();
  // A copy exists on the server even when its editor was closed unsaved.
  final copyId = copy && initial != null ? initial['id']?.toString() : null;
  return savedId ?? copyId;
}

/// "ลบมุมมอง …?" then DELETE. True when deleted.
Future<bool> deleteCustomViewConfirmed(BuildContext context, CustomView v) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('cv-delete-dialog'),
      title: Text(tr('ลบมุมมอง "${v.displayName}"?')),
      content: Text(tr('รายการข้อมูลไม่ถูกลบ ลบเฉพาะมุมมองนี้')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
        FilledButton(
          key: const ValueKey('cv-delete-ok'),
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error, foregroundColor: Theme.of(ctx).colorScheme.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('ลบ')),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await context.read<AppConfig>().apiClient.deleteCustomView(v.id);
    messenger.showSnackBar(SnackBar(content: Text(tr('ลบมุมมองแล้ว'))));
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    return false;
  }
}

class _CvPicker extends StatefulWidget {
  const _CvPicker({required this.module, required this.views, required this.currentId, required this.onChanged, required this.labels});
  final String module;
  final CustomViewList views;
  final String? currentId;
  final Future<void> Function() onChanged;
  final CvLabels labels;

  @override
  State<_CvPicker> createState() => _CvPickerState();
}

class _CvPickerState extends State<_CvPicker> {
  String _q = '';

  Future<void> _create() async {
    final nav = Navigator.of(context);
    final id = await openCustomViewEditor(context, module: widget.module);
    await widget.onChanged();
    if (id != null && nav.mounted) nav.pop(id);
  }

  Future<void> _actions(CustomView v) async {
    HapticFeedback.selectionClick();
    final nav = Navigator.of(context);
    final a = await showAppBottomSheet<String>(
      context: context,
      title: null,
      child: _CvActions(v: v, current: v.id == widget.currentId, summary: cvSummary(v, widget.labels)),
    );
    if (a == null || !mounted) return;
    switch (a) {
      case 'use':
        nav.pop(v.id);
      case 'edit' || 'copy':
        final id = await openCustomViewEditor(context, module: widget.module, v: v, copy: a == 'copy');
        await widget.onChanged();
        if (!nav.mounted) return;
        if (id == '') {
          nav.pop(v.id == widget.currentId ? '' : null);
        } else {
          nav.pop(id ?? (a == 'edit' ? v.id : null));
        }
      case 'default':
        final messenger = ScaffoldMessenger.of(context);
        try {
          await context.read<AppConfig>().apiClient.updateCustomView(v.id, {'is_default': true});
          await widget.onChanged();
          messenger.showSnackBar(SnackBar(content: Text(tr('ตั้ง "${v.displayName}" เป็นค่าเริ่มต้นแล้ว'))));
          if (nav.mounted) nav.pop(v.id);
        } catch (e) {
          messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
        }
      case 'delete':
        if (await deleteCustomViewConfirmed(context, v)) {
          await widget.onChanged();
          if (nav.mounted) nav.pop(v.id == widget.currentId ? '' : null);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final q = _q.trim().toLowerCase();
    bool match(CustomView v) => q.isEmpty || v.displayName.toLowerCase().contains(q) || cvSummary(v, widget.labels).toLowerCase().contains(q);
    final groups = [
      for (final g in widget.views.groups)
        if (g.items.where(match).isNotEmpty) (label: g.label, items: g.items.where(match).toList()),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(child: Text(tr('มุมมอง'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
          FilledButton.tonalIcon(
            key: const ValueKey('cv-create'),
            style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, shape: const StadiumBorder()),
            onPressed: _create,
            icon: const Icon(NxI.plus, size: 18),
            label: Text(tr('สร้าง')),
          ),
        ]),
        if (widget.views.views.length > 6) ...[
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('cv-search'),
            onChanged: (v) => setState(() => _q = v),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(NxI.magnifyingGlass, size: 18),
              hintText: tr('ค้นหามุมมอง'),
              filled: true,
              fillColor: cs.onSurface.withValues(alpha: 0.05),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
            ),
          ),
        ],
        if (groups.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(tr('ไม่พบมุมมอง'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ),
        for (final g in groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
            child: Text(
              '${_groupLabel(g.label)} · ${g.items.length}',
              style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700),
            ),
          ),
          for (final v in g.items)
            _CvRow(
              v: v,
              current: v.id == widget.currentId,
              summary: cvSummary(v, widget.labels),
              onTap: () => Navigator.pop(context, v.id),
              onMore: () => _actions(v),
            ),
        ],
        const SizedBox(height: 8),
      ],
    );
  }

  /// Server group keys in plain words ("ALL" → มุมมองระบบ).
  static String _groupLabel(String raw) => switch (raw.trim().toLowerCase()) {
        'all' || 'system' => tr('มุมมองระบบ'),
        'public' => tr('สาธารณะ'),
        'private' || 'mine' => tr('ส่วนตัว'),
        'share' || 'shared' => tr('แชร์กับฉัน'),
        _ => tr(raw),
      };
}

/// One view: kind tile, name (+ ค่าเริ่มต้น), what it shows, ✓ when in use, ⋮.
class _CvRow extends StatelessWidget {
  const _CvRow({required this.v, required this.current, required this.summary, required this.onTap, required this.onMore});
  final CustomView v;
  final bool current;
  final String summary;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (icon, tint) = cvKind(v);
    final sub = [
      tr(cvVisibilityLabel(v.isSystem ? 'public' : v.visibility)),
      if (summary.isNotEmpty) summary else if (v.isSystem) tr('ทุกรายการ'),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: current ? cs.primary.withValues(alpha: 0.08) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: current ? cs.primary.withValues(alpha: 0.5) : Colors.transparent),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('cv-row-${v.id}'),
          onTap: onTap,
          onLongPress: onMore,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 2, 10),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: tint.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, size: 20, color: tint),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(
                      child: Text(
                        v.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: current ? cs.primary : null),
                      ),
                    ),
                    if (v.isDefault) ...[
                      const SizedBox(width: 6),
                      Container(
                        key: ValueKey('cv-default-${v.id}'),
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                        decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
                        child: Text(tr('ค่าเริ่มต้น'), style: theme.textTheme.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ]),
                  Text(
                    sub,
                    key: ValueKey('cv-sub-${v.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ]),
              ),
              if (current) Icon(NxI.checkCircleFill, size: 20, color: cs.primary),
              IconButton(
                key: ValueKey('cv-more-${v.id}'),
                tooltip: tr('ตัวเลือก'),
                visualDensity: VisualDensity.compact,
                onPressed: onMore,
                icon: Icon(NxI.dotsThreeVertical, color: cs.onSurfaceVariant),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// What can be done with one view; pops the action key.
class _CvActions extends StatelessWidget {
  const _CvActions({required this.v, required this.current, required this.summary});
  final CustomView v;
  final bool current;
  final String summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (icon, tint) = cvKind(v);
    Widget item(String key, IconData i, String label, {Color? color, String? sub}) => ListTile(
          key: ValueKey('cv-act-$key'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Icon(i, color: color ?? cs.onSurfaceVariant),
          title: Text(tr(label), style: TextStyle(color: color, fontWeight: FontWeight.w600)),
          subtitle: sub == null ? null : Text(tr(sub)),
          onTap: () => Navigator.pop(context, key),
        );
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: tint.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(14)),
          child: Icon(icon, color: tint),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(v.displayName, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            Text(
              [tr(cvVisibilityLabel(v.isSystem ? 'public' : v.visibility)), if (summary.isNotEmpty) summary].join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ]),
        ),
      ]),
      const SizedBox(height: 8),
      if (!current) item('use', NxI.checkCircle, 'ใช้มุมมองนี้'),
      if (v.canEdit) item('edit', NxI.pencilSimple, 'แก้ไข', sub: 'ชื่อ ผู้เห็น เงื่อนไข ช่วงเวลา'),
      if (v.canDuplicate) item('copy', NxI.copySimple, 'ทำซ้ำ', sub: 'สร้างสำเนาแล้วแก้ต่อ'),
      if (v.canEdit && !v.isDefault) item('default', NxI.star, 'ตั้งเป็นค่าเริ่มต้น', sub: 'เปิดเมนูนี้แล้วเห็นมุมมองนี้ก่อน'),
      if (v.canDelete) ...[
        const Divider(height: 12),
        item('delete', NxI.trash, 'ลบมุมมอง', color: cs.error),
      ],
    ]);
  }
}

/// Create / edit a Custom View: name, who sees it, conditions (field ·
/// operator · value), period, sort and default — mirrors the web editor.
class CustomViewEditorScreen extends StatefulWidget {
  const CustomViewEditorScreen({super.key, required this.module, this.initial, this.selectName = false});
  final String module;
  final Map<String, dynamic>? initial;

  /// A fresh copy: the name is selected, ready to be typed over.
  final bool selectName;

  @override
  State<CustomViewEditorScreen> createState() => _CustomViewEditorScreenState();
}

class _Cond {
  _Cond({this.field = '', this.op = 'eq', this.value = ''});
  String field;
  String op;
  String value;
}

class _CustomViewEditorScreenState extends State<CustomViewEditorScreen> {
  final _name = TextEditingController();
  final _nameShake = GlobalKey<NxShakeState>();
  final _nameFocus = FocusNode();
  bool _morePresets = false;
  Map<String, dynamic>? _meta;
  Map<String, List<Map<String, dynamic>>> _picklists = {};
  Object? _error;
  bool _saving = false;

  String _visibility = 'private';
  bool _isDefault = false;
  String _logic = 'and';
  final List<_Cond> _conds = [];
  String? _periodField;
  String _periodPreset = '';
  String? _sortField;
  String _sortOrder = 'desc';
  final Set<String> _shareUsers = {};
  final Set<String> _shareRoles = {};


  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    if (i != null) {
      _name.text = i['name']?.toString() ?? '';
      _visibility = i['visibility']?.toString() ?? 'private';
      _isDefault = i['is_default'] == true;
      _logic = i['conditions_logic']?.toString() == 'or' ? 'or' : 'and';
      for (final c in (i['conditions'] as List? ?? const [])) {
        if (c is Map) {
          final v = c['value'];
          _conds.add(_Cond(
            field: c['field']?.toString() ?? '',
            op: c['operator']?.toString() ?? 'eq',
            value: v is List ? v.join(',') : (v?.toString() ?? ''),
          ));
        }
      }
      final p = i['period'];
      if (p is Map) {
        _periodField = p['field']?.toString();
        _periodPreset = p['preset']?.toString() ?? '';
      }
      _sortField = i['sort_field']?.toString();
      _sortOrder = i['sort_order']?.toString() == 'asc' ? 'asc' : 'desc';
      for (final s in (i['shares'] as List? ?? const [])) {
        if (s is Map && s['share_to_type'] == 'user') _shareUsers.add(s['share_to_id'].toString());
        if (s is Map && s['share_to_type'] == 'role') _shareRoles.add(s['share_to_id'].toString());
      }
    }
    _morePresets = _periodPreset.isNotEmpty && !_commonPresets.contains(_periodPreset);
    if (widget.selectName) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _name.selection = TextSelection(baseOffset: 0, extentOffset: _name.text.length);
        _nameFocus.requestFocus();
      });
    }
    _load();
  }

  /// Everything the user can change, as text (the unsaved-changes guard).
  String _snapshot() => jsonEncode([
        _name.text,
        _visibility,
        _isDefault,
        _logic,
        [for (final c in _conds) [c.field, c.op, c.value]],
        _periodField,
        _periodPreset,
        _sortField,
        _sortOrder,
        [..._shareUsers]..sort(),
        [..._shareRoles]..sort(),
      ]);

  @override
  void dispose() {
    _nameFocus.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = context.read<AppConfig>().apiClient;
    try {
      final meta = await api.getCustomViewMeta(widget.module);
      Map<String, List<Map<String, dynamic>>> pick = {};
      try {
        pick = (await api.getFieldSchema(widget.module)).picklists;
      } catch (_) {}
      if (mounted) {
        setState(() {
          _meta = meta;
          _picklists = pick;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<Map<String, dynamic>> _list(String key) => [
        for (final f in (_meta?[key] as List? ?? const []))
          if (f is Map) Map<String, dynamic>.from(f),
      ];

  Map<String, dynamic>? _field(String name) => _list('fields').where((f) => f['name'] == name).firstOrNull;

  String _opLabel(String op) {
    final o = _list('operators').where((e) => e['value'] == op).firstOrNull;
    if (o == null) return op;
    return (L10n.isEn ? o['label_en'] : o['label_th'])?.toString() ?? op;
  }

  bool _noValue(String op) => op == 'is_empty' || op == 'is_not_empty';

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      nxShakeField(_nameShake);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('กรุณาตั้งชื่อมุมมอง'))));
      return;
    }
    final body = <String, dynamic>{
      ...?widget.initial,
      'module': widget.module,
      'name': name,
      'visibility': _visibility,
      'is_default': _isDefault,
      'conditions_logic': _logic,
      'conditions': [
        for (final c in _conds)
          if (c.field.isNotEmpty && (_noValue(c.op) || c.value.trim().isNotEmpty))
            {
              'field': c.field,
              'operator': c.op,
              'value': (c.op == 'in' || c.op == 'not_in')
                  ? c.value.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
                  : c.value.trim(),
            },
      ],
      'period': _periodField != null && _periodPreset.isNotEmpty ? {'field': _periodField, 'preset': _periodPreset} : null,
      'sort_field': _sortField,
      'sort_order': _sortOrder,
      'shares': [
        for (final u in _shareUsers) {'share_to_type': 'user', 'share_to_id': int.tryParse(u) ?? u},
        for (final r in _shareRoles) {'share_to_type': 'role', 'share_to_id': int.tryParse(r) ?? r},
      ],
    };
    for (final k in ['can_edit', 'can_delete', 'can_duplicate', 'created_at', 'updated_at']) {
      body.remove(k);
    }
    setState(() => _saving = true);
    final api = context.read<AppConfig>().apiClient;
    try {
      final id = widget.initial?['id']?.toString();
      final saved = id == null ? await api.createCustomView(body) : await api.updateCustomView(id, body);
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  Widget _valueInput(_Cond c) {
    final f = _field(c.field);
    final uitype = int.tryParse('${f?['uitype'] ?? ''}') ?? 0;
    final multi = c.op == 'in' || c.op == 'not_in';
    final pick = _picklists[c.field] ?? const [];
    List<(String, String)>? options;
    if (pick.isNotEmpty) {
      options = [for (final o in pick) ((o['value'] ?? o['value_th'] ?? '').toString(), nxLabel(o))];
    } else if (uitype == 53) {
      options = [for (final u in _list('users')) (u['id'].toString(), u['name']?.toString() ?? '')];
    }
    if (options != null) {
      final selected = c.value.split(',').where((e) => e.isNotEmpty).toSet();
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final o in options)
            FilterChip(
              label: Text(o.$2),
              selected: selected.contains(o.$1),
              onSelected: (on) => setState(() {
                if (multi) {
                  on ? selected.add(o.$1) : selected.remove(o.$1);
                  c.value = selected.join(',');
                } else {
                  c.value = on ? o.$1 : '';
                }
              }),
            ),
        ],
      );
    }
    final isDate = [5, 6, 23, 70].contains(uitype);
    return TextFormField(
      key: ValueKey('${c.field}_${c.op}'),
      initialValue: c.value,
      readOnly: isDate,
      decoration: InputDecoration(
        labelText: tr(multi ? 'ค่า (คั่นด้วย ,)' : 'ค่า'),
        isDense: true,
        suffixIcon: isDate ? const Icon(NxI.calendarBlank, size: 18) : null,
      ),
      keyboardType: [7, 71, 72].contains(uitype) ? TextInputType.number : TextInputType.text,
      onTap: isDate
          ? () async {
              final d = await showDatePicker(
        switchToInputEntryModeIcon: const Icon(NxI.pencilSimple),
        switchToCalendarEntryModeIcon: const Icon(NxI.calendarBlank),
                context: context,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
                initialDate: DateTime.tryParse(c.value) ?? DateTime.now(),
              );
              if (d != null) {
                setState(() => c.value =
                    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}');
              }
            }
          : null,
      onChanged: (v) => c.value = v,
    );
  }

  /// One part of the form: a soft card with an icon heading.
  Widget _section(String title, List<Widget> children, {IconData? icon, Widget? trailing, Key? key}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      key: key,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            if (icon != null) ...[Icon(icon, size: 18, color: cs.primary), const SizedBox(width: 8)],
            Expanded(child: Text(tr(title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
            ?trailing,
          ]),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  /// A rounded tappable "value ▾" pill (field, operator, date field).
  Widget _pill(String text, {required VoidCallback? onTap, Key? key, bool strong = false, IconData? icon}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      color: strong ? cs.primary.withValues(alpha: 0.10) : cs.onSurface.withValues(alpha: 0.05),
      shape: const StadiumBorder(),
      child: InkWell(
        key: key,
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 15, color: strong ? cs.primary : cs.onSurfaceVariant), const SizedBox(width: 6)],
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: strong ? cs.primary : cs.onSurface),
              ),
            ),
            const SizedBox(width: 2),
            Icon(NxI.caretDown, size: 15, color: strong ? cs.primary : cs.onSurfaceVariant),
          ]),
        ),
      ),
    );
  }

  /// Fields to filter on, common ones first; a search box for long lists.
  Future<String?> _pickField({String title = 'เลือกฟิลด์', List<Map<String, dynamic>>? from}) {
    final all = from ?? _list('fields');
    final common = [
      for (final f in all)
        if (_commonField(f['name'].toString())) f,
    ];
    var q = '';
    return showAppBottomSheet<String>(
      context: context,
      title: tr(title),
      child: StatefulBuilder(
        builder: (ctx, set) {
          final theme = Theme.of(ctx);
          final cs = theme.colorScheme;
          final s = q.trim().toLowerCase();
          final shown = [
            for (final f in all)
              if (s.isEmpty || nxLabel(f).toLowerCase().contains(s) || f['name'].toString().toLowerCase().contains(s)) f,
          ];
          Widget row(Map<String, dynamic> f, {bool commonRow = false}) => ListTile(
                key: ValueKey(commonRow ? 'cv-field-common-${f['name']}' : 'cv-field-${f['name']}'),
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(nxLabel(f), style: theme.textTheme.bodyLarge),
                onTap: () => Navigator.pop(ctx, f['name'].toString()),
              );
          Widget head(String t) => Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 2),
                child: Text(tr(t), style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
              );
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (all.length > 8)
              TextField(
                key: const ValueKey('cv-field-search'),
                autofocus: false,
                onChanged: (v) => set(() => q = v),
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(NxI.magnifyingGlass, size: 18),
                  hintText: tr('ค้นหาฟิลด์…'),
                  filled: true,
                  fillColor: cs.onSurface.withValues(alpha: 0.05),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
                ),
              ),
            if (s.isEmpty && common.isNotEmpty) ...[
              head('ใช้บ่อย'),
              for (final f in common) row(f, commonRow: true),
              head('ทุกฟิลด์'),
            ],
            for (final f in shown) row(f),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(tr('ไม่พบฟิลด์'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
              ),
          ]);
        },
      ),
    );
  }

  bool _commonField(String name) =>
      name == 'smownerid' || name.contains('status') || name.contains('stage') || name.contains('source') || name == 'createdtime';

  /// A picklist status/stage field of the module (first condition shortcut).
  Map<String, dynamic>? get _statusField => _list('fields')
      .where((f) => (_picklists[f['name']] ?? const []).isNotEmpty && (f['name'].toString().contains('status') || f['name'].toString().contains('stage')))
      .firstOrNull;

  Future<void> _addCondition([String? field, String? value]) async {
    final f = field ?? await _pickField();
    if (f == null || !mounted) return;
    final ops = (_field(f)?['operators'] as List?)?.map((e) => '$e').toList() ?? const [];
    final multi = (_picklists[f] ?? const []).isNotEmpty && ops.contains('in');
    setState(() => _conds.add(_Cond(field: f, op: multi ? 'in' : (ops.isNotEmpty ? ops.first : 'eq'), value: value ?? '')));
  }

  Future<void> _changeField(int i) async {
    final f = await _pickField();
    if (f == null || !mounted) return;
    setState(() {
      _conds[i].field = f;
      final ops = (_field(f)?['operators'] as List?)?.map((e) => '$e').toList();
      final multi = (_picklists[f] ?? const []).isNotEmpty && (ops?.contains('in') ?? false);
      if (multi) {
        _conds[i].op = 'in';
      } else if (ops != null && ops.isNotEmpty && !ops.contains(_conds[i].op)) {
        _conds[i].op = ops.first;
      }
      _conds[i].value = '';
    });
  }

  /// Users / roles to share with: a searchable checklist.
  Future<void> _pickShare() async {
    var q = '';
    final users = _list('users'), roles = _list('roles');
    await showAppBottomSheet<void>(
      context: context,
      title: tr('แชร์กับ'),
      child: StatefulBuilder(builder: (ctx, set) {
        final theme = Theme.of(ctx);
        final cs = theme.colorScheme;
        final s = q.trim().toLowerCase();
        bool m(Map x) => s.isEmpty || '${x['name'] ?? ''}'.toLowerCase().contains(s);
        Widget tile(Map x, Set<String> sel, String prefix, IconData icon) {
          final id = x['id'].toString();
          return CheckboxListTile(
            key: ValueKey('cv-share-$prefix-$id'),
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            secondary: Icon(icon, size: 18, color: cs.onSurfaceVariant),
            title: Text(x['name']?.toString() ?? id),
            value: sel.contains(id),
            onChanged: (on) {
              set(() {});
              setState(() => on == true ? sel.add(id) : sel.remove(id));
            },
          );
        }

        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            onChanged: (v) => set(() => q = v),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(NxI.magnifyingGlass, size: 18),
              hintText: tr('ค้นหาชื่อหรือบทบาท'),
              filled: true,
              fillColor: cs.onSurface.withValues(alpha: 0.05),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
            ),
          ),
          if (roles.any(m)) ...[
            Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 0), child: Text(tr('บทบาท'), style: theme.textTheme.labelLarge)),
            for (final r in roles.where(m)) tile(r, _shareRoles, 'role', NxI.users),
          ],
          if (users.any(m)) ...[
            Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 0), child: Text(tr('ผู้ใช้'), style: theme.textTheme.labelLarge)),
            for (final u in users.where(m)) tile(u, _shareUsers, 'user', NxI.userCircle),
          ],
          const SizedBox(height: 8),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('เสร็จ'))),
        ]);
      }),
    );
  }

  Widget _visibilityTiles() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget tile(String value, IconData icon, String label, String sub) {
      final on = _visibility == value;
      return Expanded(
        child: Material(
          color: on ? cs.primary.withValues(alpha: 0.10) : cs.onSurface.withValues(alpha: 0.04),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: on ? cs.primary : cs.outlineVariant.withValues(alpha: 0.5), width: on ? 1.5 : 1),
          ),
          child: InkWell(
            key: ValueKey('cv-vis-$value'),
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _visibility = value);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
              child: Column(children: [
                Icon(icon, size: 20, color: on ? cs.primary : cs.onSurfaceVariant),
                const SizedBox(height: 4),
                Text(tr(label), maxLines: 1, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800, color: on ? cs.primary : cs.onSurface)),
                Text(tr(sub), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              ]),
            ),
          ),
        ),
      );
    }

    return Row(children: [
      tile('private', NxI.lock, 'ส่วนตัว', 'เฉพาะฉัน'),
      const SizedBox(width: 8),
      tile('public', NxI.globe, 'สาธารณะ', 'ทุกคน'),
      const SizedBox(width: 8),
      tile('share', NxI.users, 'แชร์', 'เลือกคน/บทบาท'),
    ]);
  }

  Widget _condCard(int i) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = _conds[i];
    final f = _field(c.field);
    final ops = ((f?['operators'] as List?) ?? _list('operators').map((e) => e['value']).toList()).map((e) => e.toString()).toList();
    return Container(
      key: ValueKey('cv-cond-$i'),
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 10),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              _pill(
                f == null ? tr('เลือกฟิลด์') : nxLabel(f),
                key: ValueKey('cv-cond-field-$i'),
                strong: true,
                onTap: () => _changeField(i),
              ),
              PopupMenuButton<String>(
                key: ValueKey('cv-cond-op-$i'),
                tooltip: tr('เงื่อนไข'),
                position: PopupMenuPosition.under,
                onSelected: (v) => setState(() {
                  c.op = v;
                  if (_noValue(v)) c.value = '';
                }),
                itemBuilder: (_) => [for (final o in ops) PopupMenuItem(value: o, child: Text(_opLabel(o)))],
                child: IgnorePointer(child: _pill(_opLabel(c.op), onTap: () {})),
              ),
            ]),
          ),
          IconButton(
            key: ValueKey('cv-cond-del-$i'),
            tooltip: tr('ลบเงื่อนไข'),
            visualDensity: VisualDensity.compact,
            icon: Icon(NxI.x, size: 18, color: cs.onSurfaceVariant),
            onPressed: () => setState(() => _conds.removeAt(i)),
          ),
        ]),
        if (c.field.isNotEmpty && !_noValue(c.op)) ...[
          const SizedBox(height: 8),
          Padding(padding: const EdgeInsets.only(right: 6), child: _valueInput(c)),
        ],
      ]),
    );
  }

  /// "และ" / "หรือ" between two conditions; tap to switch for all of them.
  Widget _logicPill() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Material(
          color: cs.primary.withValues(alpha: 0.10),
          shape: const StadiumBorder(),
          child: InkWell(
            key: const ValueKey('cv-logic'),
            customBorder: const StadiumBorder(),
            onTap: () => setState(() => _logic = _logic == 'and' ? 'or' : 'and'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(tr(_logic == 'and' ? 'และ' : 'หรือ'), style: theme.textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w800)),
                const SizedBox(width: 4),
                Icon(NxI.sortAscending, size: 13, color: cs.primary),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  static const _commonPresets = ['today', 'last7days', 'thisweek', 'thismonth', 'lastmonth', 'thisquarter'];

  Future<void> _delete() async {
    final nav = Navigator.of(context);
    if (await deleteCustomViewConfirmed(context, CustomView(widget.initial!))) {
      nav.pop(<String, dynamic>{'deleted': widget.initial!['id']});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fields = _list('fields');
    final dateFields = _list('date_fields');
    final presets = _list('period_presets').where((p) => p['value'] != 'custom').toList();
    final common = [for (final p in presets) if (_commonPresets.contains(p['value'])) p];
    final more = [for (final p in presets) if (!_commonPresets.contains(p['value'])) p];
    final shownPresets = _morePresets || common.isEmpty
        ? presets
        : [...common, ...more.where((p) => p['value'] == _periodPreset)];
    final editing = widget.initial?['id'] != null;
    final canDelete = editing && widget.initial?['can_delete'] == true;
    final periodField = _periodField ??
        (dateFields.any((f) => f['name'] == 'createdtime') ? 'createdtime' : (dateFields.isNotEmpty ? dateFields.first['name'].toString() : null));
    final status = _statusField;
    final uid = context.read<AppConfig>().session.userId?.toString();
    final hasOwner = fields.any((f) => f['name'] == 'smownerid');

    Widget choice(String key, String label, bool on, VoidCallback onTap) => ChoiceChip(
          key: ValueKey(key),
          label: Text(label),
          selected: on,
          showCheckmark: false,
          shape: const StadiumBorder(),
          selectedColor: cs.primary,
          labelStyle: TextStyle(color: on ? cs.onPrimary : cs.onSurface, fontWeight: on ? FontWeight.w700 : FontWeight.w500),
          side: BorderSide(color: on ? cs.primary : cs.outlineVariant.withValues(alpha: 0.7)),
          visualDensity: VisualDensity.compact,
          onSelected: (_) {
            HapticFeedback.selectionClick();
            onTap();
          },
        );

    return NxUnsavedGuard(
      snapshot: _snapshot,
      enabled: _meta != null && !_saving,
      child: NxScrollScaffold(
        header: NxAppHeader(
          title: editing ? 'แก้ไขมุมมอง' : 'สร้างมุมมอง',
          actions: [
            _saving
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : IconButton.filled(
                    style: nxFilledIconStyle(context, tonal: false),
                    tooltip: tr('บันทึก'),
                    onPressed: _meta == null ? null : _save,
                    icon: const Icon(NxI.check),
                  ),
          ],
        ),
        bottomNavigationBar: _meta == null
            ? null
            : Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.paddingOf(context).bottom),
                decoration: BoxDecoration(
                  color: theme.scaffoldBackgroundColor,
                  border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5), width: 0.5)),
                ),
                child: FilledButton.icon(
                  key: const ValueKey('cv-save'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: const StadiumBorder()),
                  onPressed: _saving ? null : _save,
                  icon: const Icon(NxI.check, size: 20),
                  label: Text(tr(editing ? 'บันทึกมุมมอง' : 'สร้างมุมมอง')),
                ),
              ),
        body: _meta == null
            ? Center(
                child: _error != null ? Text(tr(formatApiError(_error!))) : const CircularProgressIndicator(),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _section('ชื่อและผู้เห็น', icon: NxI.pencilSimple, key: const ValueKey('cv-sec-name'), [
                    NxShake(
                      key: _nameShake,
                      child: TextField(
                        key: const ValueKey('cv-name'),
                        controller: _name,
                        focusNode: _nameFocus,
                        readOnly: widget.initial?['is_system'] == true,
                        textInputAction: TextInputAction.done,
                        decoration: NxFieldStyle.input(context, label: 'ชื่อมุมมอง', required: true),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (widget.initial?['is_system'] != true) _visibilityTiles(),
                    if (_visibility == 'share') ...[
                      const SizedBox(height: 10),
                      Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                        for (final r in _list('roles'))
                          if (_shareRoles.contains(r['id'].toString()))
                            InputChip(
                              avatar: const Icon(NxI.users, size: 15),
                              label: Text(r['name']?.toString() ?? ''),
                              shape: const StadiumBorder(),
                              onDeleted: () => setState(() => _shareRoles.remove(r['id'].toString())),
                            ),
                        for (final u in _list('users'))
                          if (_shareUsers.contains(u['id'].toString()))
                            InputChip(
                              avatar: const Icon(NxI.userCircle, size: 15),
                              label: Text(u['name']?.toString() ?? ''),
                              shape: const StadiumBorder(),
                              onDeleted: () => setState(() => _shareUsers.remove(u['id'].toString())),
                            ),
                        ActionChip(
                          key: const ValueKey('cv-share-pick'),
                          avatar: Icon(NxI.plus, size: 16, color: cs.primary),
                          label: Text(tr(_shareUsers.isEmpty && _shareRoles.isEmpty ? 'เลือกคนหรือบทบาท' : 'เพิ่ม')),
                          shape: const StadiumBorder(),
                          onPressed: _pickShare,
                        ),
                      ]),
                    ],
                    const SizedBox(height: 6),
                    Row(children: [
                      Icon(NxI.star, size: 18, color: cs.onSurfaceVariant),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(tr('ใช้เป็นมุมมองเริ่มต้น'), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                          Text(tr('เปิดเมนูนี้แล้วเห็นมุมมองนี้ก่อน'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                        ]),
                      ),
                      Switch(key: const ValueKey('cv-default'), value: _isDefault, onChanged: (v) => setState(() => _isDefault = v)),
                    ]),
                  ]),
                  _section('เงื่อนไข', icon: NxI.funnel, key: const ValueKey('cv-sec-cond'),
                      trailing: _conds.isEmpty
                          ? null
                          : Text('${_conds.length}', style: theme.textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w800)),
                      [
                        if (_conds.isEmpty) ...[
                          Text(tr('ยังไม่มีเงื่อนไข — แสดงทุกรายการ'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                          const SizedBox(height: 10),
                          Wrap(spacing: 8, runSpacing: 8, children: [
                            if (status != null)
                              ActionChip(
                                key: const ValueKey('cv-quick-status'),
                                avatar: Icon(NxI.plus, size: 16, color: cs.primary),
                                label: Text(nxLabel(status)),
                                shape: const StadiumBorder(),
                                onPressed: () => _addCondition(status['name'].toString()),
                              ),
                            if (hasOwner && uid != null)
                              ActionChip(
                                key: const ValueKey('cv-quick-mine'),
                                avatar: Icon(NxI.userCircle, size: 16, color: cs.primary),
                                label: Text(tr('เจ้าของ = ฉัน')),
                                shape: const StadiumBorder(),
                                onPressed: () => setState(() => _conds.add(_Cond(field: 'smownerid', op: 'eq', value: uid))),
                              ),
                            ActionChip(
                              key: const ValueKey('cv-quick-other'),
                              avatar: Icon(NxI.plus, size: 16, color: cs.primary),
                              label: Text(tr('เงื่อนไขอื่น')),
                              shape: const StadiumBorder(),
                              onPressed: _addCondition,
                            ),
                          ]),
                        ] else ...[
                          for (var i = 0; i < _conds.length; i++) ...[
                            if (i > 0) _logicPill(),
                            _condCard(i),
                          ],
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              key: const ValueKey('cv-add-cond'),
                              onPressed: _addCondition,
                              icon: const Icon(NxI.plus, size: 18),
                              label: Text(tr('เพิ่มเงื่อนไข')),
                            ),
                          ),
                        ],
                      ]),
                  _section('ช่วงเวลา', icon: NxI.calendarBlank, key: const ValueKey('cv-sec-period'), [
                    if (dateFields.isNotEmpty)
                      Row(children: [
                        Text(tr('ฟิลด์วันที่'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                        const SizedBox(width: 8),
                        Flexible(
                          child: _pill(
                            nxLabel(dateFields.firstWhere((f) => f['name'] == periodField, orElse: () => dateFields.first)),
                            key: const ValueKey('cv-period-field'),
                            onTap: () async {
                              final f = await _pickField(title: 'ฟิลด์วันที่', from: dateFields);
                              if (f != null) setState(() => _periodField = f);
                            },
                          ),
                        ),
                      ]),
                    const SizedBox(height: 10),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      choice('cv-period-none', tr('ไม่กำหนด'), _periodPreset.isEmpty, () => setState(() => _periodPreset = '')),
                      for (final p in shownPresets)
                        choice('cv-period-${p['value']}', nxLabel(p), _periodPreset == p['value'], () => setState(() {
                              _periodPreset = p['value'].toString();
                              _periodField ??= periodField;
                            })),
                      if (!_morePresets && more.isNotEmpty && common.isNotEmpty)
                        ActionChip(
                          key: const ValueKey('cv-period-more'),
                          label: Text(tr('เพิ่มเติม (${more.length})')),
                          avatar: Icon(NxI.caretDown, size: 15, color: cs.primary),
                          shape: const StadiumBorder(),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => _morePresets = true),
                        ),
                    ]),
                  ]),
                  _section('เรียงลำดับ', icon: NxI.sortAscending, key: const ValueKey('cv-sec-sort'), [
                    Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      _pill(
                        _sortField == null ? tr('ค่าเริ่มต้นของระบบ') : nxLabel(_field(_sortField!) ?? {'name': _sortField}),
                        key: const ValueKey('cv-sort-field'),
                        onTap: () async {
                          final f = await _pickField(title: 'เรียงตาม');
                          if (f != null) setState(() => _sortField = f);
                        },
                      ),
                      ActionChip(
                        key: const ValueKey('cv-sort-order'),
                        avatar: Icon(_sortOrder == 'desc' ? NxI.arrowDown : NxI.sortAscending, size: 16, color: cs.primary),
                        label: Text(tr(_sortOrder == 'desc' ? 'มาก→น้อย · ใหม่→เก่า' : 'น้อย→มาก · เก่า→ใหม่')),
                        shape: const StadiumBorder(),
                        onPressed: () => setState(() => _sortOrder = _sortOrder == 'desc' ? 'asc' : 'desc'),
                      ),
                    ]),
                  ]),
                  if (canDelete) ...[
                    const SizedBox(height: 16),
                    TextButton.icon(
                      key: const ValueKey('cv-delete'),
                      style: TextButton.styleFrom(foregroundColor: cs.error, minimumSize: const Size.fromHeight(46)),
                      onPressed: _saving ? null : _delete,
                      icon: const Icon(NxI.trash, size: 18),
                      label: Text(tr('ลบมุมมองนี้')),
                    ),
                  ],
                ]),
              ),
      ),
    );
  }
}
