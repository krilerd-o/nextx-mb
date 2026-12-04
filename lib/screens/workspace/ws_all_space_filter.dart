import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/board_branding.dart';
import '../../core/i18n.dart';
import '../../core/nx_number.dart';
import '../../core/thai_time.dart';
import '../../core/workspace_models.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_list_toolbar.dart';

/// Filter keys of งานทุกบอร์ด (All Space) — the same fields as the web's UI 3.0
/// filter, sent to the server (`GET /api/workspace/items`), so they really filter
/// every board instead of the few hundred rows already on the phone.
abstract final class WsF {
  static const done = 'done'; // '' (default: not done) | with_done | only_done
  static const due = 'due'; // overdue | today | week | none
  static const board = 'board';
  static const status = 'wsstatus'; // status label (the same name on many boards)
  static const type = 'type';
  static const assignee = 'assignee'; // user ids, 'none' = unassigned
  static const priority = 'priority';
  static const scope = 'scope'; // mine
}

/// Sort choices (key → label); the first is the default.
const kWsAllSpaceSorts = <NxSortOption>[
  NxSortOption('updated', 'แก้ไขล่าสุด'),
  NxSortOption('due', 'ครบกำหนดก่อน'),
  NxSortOption('priority', 'ความสำคัญสูงก่อน'),
  NxSortOption('created', 'สร้างล่าสุด'),
];

/// Statuses of all boards merged by their shown name.
class WsStatusChoice {
  WsStatusChoice(this.label, this.color, {this.done = false});
  final String label;
  final Color color;
  final bool done;
  final Set<String> ids = {};
}

/// What the sheet offers: boards, statuses (by name), people.
class WsAllSpaceFilterData {
  const WsAllSpaceFilterData({this.boards = const [], this.statuses = const [], this.users = const [], this.me = '', this.resolve});
  final List<Map<String, dynamic>> boards;
  final List<WsStatusChoice> statuses;
  final List<Map<String, dynamic>> users;
  final String me;
  final String Function(String)? resolve;

  /// Merges `board-meta` statuses (board id → rows) by label, open ones first.
  static List<WsStatusChoice> mergeStatuses(Map<String, List<Map<String, dynamic>>> byBoard) {
    final out = <String, WsStatusChoice>{};
    final seq = <String, int>{};
    for (final rows in byBoard.values) {
      for (final r in rows) {
        final st = WsStatus(r);
        final label = st.label.trim();
        if (label.isEmpty) continue;
        final c = out.putIfAbsent(label.toLowerCase(), () => WsStatusChoice(label, st.color, done: st.isDone));
        c.ids.add('${r['id']}');
        final n = int.tryParse('${r['sequence'] ?? ''}') ?? 99;
        seq[label.toLowerCase()] = (seq[label.toLowerCase()] ?? n) < n ? seq[label.toLowerCase()]! : n;
      }
    }
    final list = out.entries.toList()
      ..sort((a, b) {
        if (a.value.done != b.value.done) return a.value.done ? 1 : -1;
        final s = (seq[a.key] ?? 99).compareTo(seq[b.key] ?? 99);
        return s != 0 ? s : a.value.label.compareTo(b.value.label);
      });
    return [for (final e in list) e.value];
  }

  String userName(String id) {
    if (id == 'none') return tr('ไม่มีผู้รับผิดชอบ');
    final u = users.where((u) => '${u['id']}' == id).firstOrNull;
    if (u == null) return id == me ? tr('ฉัน') : '#$id';
    return wsUserName(u);
  }
}

String wsUserName(Map<String, dynamic> u) {
  final n = [u['first_name'], u['last_name']].where((e) => e != null && '$e'.trim().isNotEmpty).join(' ').trim();
  return n.isNotEmpty ? n : '${u['user_name'] ?? u['email'] ?? '#${u['id']}'}';
}

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// The query as the web's `/api/workspace/items` params.
Map<String, String> wsAllSpaceParams(NxListQuery q, {required String me, List<WsStatusChoice> statuses = const [], int limit = 300, DateTime? today}) {
  final p = <String, String>{'limit': '$limit', 'fields': 'lite'};
  final text = q.q.trim();
  if (text.isNotEmpty) p['q'] = text;
  switch (q.single(WsF.done)) {
    case 'with_done':
      break;
    case 'only_done':
      p['progress'] = 'done';
    default:
      p['exclude_done'] = '1';
  }
  final boards = q.values(WsF.board);
  if (boards.isNotEmpty) p['board_ids'] = boards.join(',');
  final labels = q.values(WsF.status).map((e) => e.toLowerCase()).toSet();
  if (labels.isNotEmpty) {
    final ids = {for (final s in statuses) if (labels.contains(s.label.toLowerCase())) ...s.ids};
    // A status no board has any more → nothing can match.
    p['status_ids'] = ids.isEmpty ? '0' : ids.join(',');
  }
  final types = q.values(WsF.type);
  if (types.isNotEmpty) p['type'] = types.join(',');
  final people = {...q.values(WsF.assignee), if (q.has(WsF.scope, 'mine') && me.isNotEmpty) me};
  if (people.isNotEmpty) p['assignee_ids'] = people.join(',');
  final pr = q.values(WsF.priority);
  if (pr.isNotEmpty) p['priorities'] = pr.join(',');
  switch (q.single(WsF.due)) {
    case 'overdue':
      p['overdue'] = '1';
    case 'today':
      final t = _ymd(today ?? thaiNow());
      p['due_from'] = t;
      p['due_to'] = t;
    case 'week':
      p['due_soon'] = '1';
    case 'none':
      p['due_empty'] = '1';
  }
  switch (q.sort ?? kWsAllSpaceSorts.first.key) {
    case 'due':
      p['sort_column'] = 'due_date';
      p['sort_dir'] = 'asc';
    case 'created':
      p['sort_column'] = 'created_at';
      p['sort_dir'] = 'desc';
    default:
      // Priority is ordered on the phone (the server sorts it as text).
      p['sort_column'] = 'updated_at';
      p['sort_dir'] = 'desc';
  }
  return p;
}

/// Opens the filter sheet; returns the new query or null.
Future<NxListQuery?> showWsAllSpaceFilter(
  BuildContext context, {
  required NxListQuery query,
  required WsAllSpaceFilterData data,
  required Future<int?> Function(NxListQuery q) count,
}) {
  return showNxSnapSheet<NxListQuery>(
    context: context,
    title: 'ตัวกรอง',
    snaps: const [0.72, 0.92],
    builder: (ctx, controller) => _WsFilterSheet(query: query, data: data, count: count, controller: controller),
  );
}

class _WsFilterSheet extends StatefulWidget {
  const _WsFilterSheet({required this.query, required this.data, required this.count, required this.controller});
  final NxListQuery query;
  final WsAllSpaceFilterData data;
  final Future<int?> Function(NxListQuery q) count;
  final ScrollController controller;

  @override
  State<_WsFilterSheet> createState() => _WsFilterSheetState();
}

class _WsFilterSheetState extends State<_WsFilterSheet> {
  late NxListQuery _q = widget.query;
  int? _count;
  bool _counting = false;
  Timer? _t;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _recount();
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  void _set(NxListQuery q) {
    HapticFeedback.selectionClick();
    setState(() => _q = q);
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 300), _recount);
  }

  Future<void> _recount() async {
    final g = ++_gen;
    setState(() => _counting = true);
    int? n;
    try {
      n = await widget.count(_q);
    } catch (_) {
      n = null;
    }
    if (!mounted || g != _gen) return;
    setState(() {
      _count = n;
      _counting = false;
    });
  }

  NxListQuery _with(String key, Set<String> values) {
    final next = {..._q.filters};
    if (values.isEmpty) {
      next.remove(key);
    } else {
      next[key] = values;
    }
    return _q.copyWith(filters: next);
  }

  void _single(String key, String? v) => _set(_with(key, v == null || _q.has(key, v) ? {} : {v}));

  // ── field pickers
  Future<void> _pick({
    required String key,
    required String title,
    required List<_Opt> options,
    bool search = true,
  }) async {
    final picked = await showNxSnapSheet<Set<String>>(
      context: context,
      title: title,
      snaps: const [0.7, 0.92],
      builder: (ctx, c) => _OptionPicker(options: options, selected: _q.values(key), controller: c, search: search && options.length > 7),
    );
    if (picked != null) _set(_with(key, picked));
  }

  List<_Opt> get _boardOpts => [
        for (final b in widget.data.boards)
          if (b['archived'] != true && b['archived'] != 1)
            _Opt(
              '${b['id']}',
              '${b['name'] ?? b['code'] ?? b['id']}',
              leading: widget.data.resolve == null
                  ? null
                  : ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 30, height: 30, child: WsBoardVisual(board: b, resolve: widget.data.resolve!))),
            ),
      ];

  List<_Opt> get _statusOpts => [
        for (final s in widget.data.statuses)
          _Opt(s.label, s.label, leading: Container(width: 12, height: 12, decoration: BoxDecoration(color: s.color, shape: BoxShape.circle))),
      ];

  List<_Opt> get _typeOpts => [
        for (final t in kWsTypes)
          if (t != 'checklist') _Opt(t, wsTypeStyle(t).label, leading: Icon(wsTypeStyle(t).icon, size: 20, color: wsTypeStyle(t).color)),
      ];

  List<_Opt> get _priorityOpts => [
        for (final p in kWsPriorities) _Opt(p, wsPriorityStyle(p).label, leading: Icon(wsPriorityStyle(p).icon, size: 20, color: wsPriorityStyle(p).color)),
      ];

  List<_Opt> get _peopleOpts {
    final me = widget.data.me;
    final users = [...widget.data.users]..sort((a, b) {
        if ('${a['id']}' == me) return -1;
        if ('${b['id']}' == me) return 1;
        return wsUserName(a).toLowerCase().compareTo(wsUserName(b).toLowerCase());
      });
    return [
      _Opt('none', 'ไม่มีผู้รับผิดชอบ', leading: const _Round(icon: NxI.userCircle)),
      for (final u in users)
        _Opt(
          '${u['id']}',
          '${u['id']}' == me ? '${wsUserName(u)} (${tr('ฉัน')})' : wsUserName(u),
          leading: NxAvatar(label: wsUserName(u), size: 30, imageUrl: nxUserPhotos['${u['id']}']),
          raw: true,
        ),
    ];
  }

  String _summary(String key, String Function(String v) label) {
    final v = _q.values(key);
    if (v.isEmpty) return tr('ทั้งหมด');
    final names = [for (final x in v.take(2)) label(x)];
    return v.length > 2 ? '${names.join(', ')} +${v.length - 2}' : names.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final d = widget.data;
    final boardName = {for (final b in d.boards) '${b['id']}': '${b['name'] ?? b['code'] ?? ''}'};
    final doneMode = _q.single(WsF.done) ?? '';
    final sort = _q.sort ?? kWsAllSpaceSorts.first.key;

    Widget section(String title, Widget child) => Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(tr(title), style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
            ),
            child,
          ]),
        );

    Widget field(String key, IconData icon, String title, List<_Opt> Function() opts, String Function(String) label) {
      final on = _q.values(key).isNotEmpty;
      return Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('wsf-field-$key'),
          onTap: () => _pick(key: key, title: title, options: opts()),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: (on ? cs.primary : cs.onSurfaceVariant).withValues(alpha: on ? 0.14 : 0.08), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 18, color: on ? cs.primary : cs.onSurfaceVariant),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr(title), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(
                    _summary(key, label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(color: on ? cs.primary : cs.onSurfaceVariant, fontWeight: on ? FontWeight.w700 : null),
                  ),
                ]),
              ),
              if (on)
                IconButton(
                  key: ValueKey('wsf-clear-$key'),
                  tooltip: tr('ล้าง'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(NxI.x, size: 16, color: cs.onSurfaceVariant),
                  onPressed: () => _set(_with(key, {})),
                )
              else
                Icon(NxI.caretRight, size: 16, color: cs.onSurfaceVariant),
            ]),
          ),
        ),
      );
    }

    final divider = Divider(height: 1, indent: 60, color: cs.outlineVariant.withValues(alpha: 0.4));
    const dueChoices = [
      ('overdue', 'เลยกำหนด', NxI.warningCircle, Color(0xFFDC2626)),
      ('today', 'วันนี้', NxI.sun, Color(0xFFD97706)),
      ('week', '7 วันข้างหน้า', NxI.calendarBlank, Color(0xFF2563EB)),
      ('none', 'ไม่กำหนดส่ง', NxI.circleMinus, Color(0xFF64748B)),
    ];
    final active = _q.activeFilterCount + (sort != kWsAllSpaceSorts.first.key ? 1 : 0);

    return Column(children: [
      Expanded(
        child: ListView(
          controller: widget.controller,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          children: [
            section(
              'แสดงงาน',
              SegmentedButton<String>(
                key: const ValueKey('wsf-done'),
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(visualDensity: VisualDensity.compact),
                segments: [
                  ButtonSegment(value: '', label: Text(tr('ยังไม่เสร็จ'))),
                  ButtonSegment(value: 'with_done', label: Text(tr('ทั้งหมด'))),
                  ButtonSegment(value: 'only_done', label: Text(tr('เสร็จแล้ว'))),
                ],
                selected: {doneMode},
                onSelectionChanged: (s) => _set(_with(WsF.done, s.first.isEmpty ? {} : {s.first})),
              ),
            ),
            section(
              'ครบกำหนด',
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (v, label, icon, color) in dueChoices)
                  _PillChoice(
                    key: ValueKey('wsf-due-$v'),
                    label: label,
                    icon: icon,
                    color: color,
                    on: _q.has(WsF.due, v),
                    onTap: () => _single(WsF.due, v),
                  ),
              ]),
            ),
            section(
              'กรองตาม',
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
                ),
                child: Column(children: [
                  field(WsF.assignee, NxI.user, 'ผู้รับผิดชอบ', () => _peopleOpts, d.userName),
                  divider,
                  field(WsF.board, NxI.kanban, 'บอร์ด', () => _boardOpts, (v) => boardName[v] ?? '#$v'),
                  divider,
                  field(WsF.status, NxI.chartPie, 'สถานะ', () => _statusOpts, (v) => v),
                  divider,
                  field(WsF.type, NxI.squaresFour, 'ประเภท', () => _typeOpts, (v) => tr(wsTypeStyle(v).label)),
                  divider,
                  field(WsF.priority, NxI.flag, 'ความสำคัญ', () => _priorityOpts, (v) => tr(wsPriorityStyle(v).label)),
                ]),
              ),
            ),
            section(
              'เรียงตาม',
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final s in kWsAllSpaceSorts)
                  _PillChoice(
                    key: ValueKey('wsf-sort-${s.key}'),
                    label: s.label,
                    on: sort == s.key,
                    onTap: () => _set(_q.copyWith(sort: s.key)),
                  ),
              ]),
            ),
          ],
        ),
      ),
      SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)))),
          child: Row(children: [
            TextButton(
              key: const ValueKey('wsf-clear'),
              onPressed: active == 0 ? null : () => _set(NxListQuery(q: _q.q)),
              child: Text(tr('ล้างทั้งหมด')),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                key: const ValueKey('wsf-apply'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: const StadiumBorder()),
                onPressed: () => Navigator.of(context).pop(_q),
                child: _counting && _count == null
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Text(_count == null ? tr('แสดงผล') : '${tr('แสดง')} ${nxInt(_count!)} ${tr('งาน')}'),
              ),
            ),
          ]),
        ),
      ),
    ]);
  }
}

class _Opt {
  const _Opt(this.value, this.label, {this.leading, this.raw = false});
  final String value;
  final String label;
  final Widget? leading;

  /// [label] is a name (not translated).
  final bool raw;
}

class _Round extends StatelessWidget {
  const _Round({required this.icon});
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

class _PillChoice extends StatelessWidget {
  const _PillChoice({super.key, required this.label, required this.on, required this.onTap, this.icon, this.color});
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
        onTap: onTap,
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

/// Checkbox list with a search box; returns the chosen values on "เสร็จ".
class _OptionPicker extends StatefulWidget {
  const _OptionPicker({required this.options, required this.selected, required this.controller, required this.search});
  final List<_Opt> options;
  final Set<String> selected;
  final ScrollController controller;
  final bool search;

  @override
  State<_OptionPicker> createState() => _OptionPickerState();
}

class _OptionPickerState extends State<_OptionPicker> {
  late final Set<String> _on = {...widget.selected};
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
      if (widget.search)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const ValueKey('wsf-pick-search'),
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
                key: ValueKey('wsf-opt-${o.value}'),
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
                key: const ValueKey('wsf-pick-done'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46), shape: const StadiumBorder()),
                onPressed: () => Navigator.of(context).pop(Set<String>.of(_on)),
                child: Text(_on.isEmpty ? tr('เสร็จ') : '${tr('เลือก')} ${_on.length}'),
              ),
            ),
          ]),
        ),
      ),
    ]);
  }
}
