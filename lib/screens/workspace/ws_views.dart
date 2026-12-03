import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/i18n.dart';
import '../../core/thai_time.dart';
import '../../core/workspace_models.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';

// ─────────────────────────────────────────────────────────────── view catalogue

/// A board view (same ids as the web's space tabs, plus the app's Epic list).
class WsViewDef {
  const WsViewDef(this.id, this.label, this.icon);
  final String id;
  final String label;
  final IconData icon;
}

/// Board views, in the web's default order (`spaceNavCatalog.js`).
const kWsBoardViews = <WsViewDef>[
  WsViewDef('summary', 'สรุป', NxI.chartPie),
  WsViewDef('list', 'รายการ', NxI.listBullets),
  WsViewDef('tree', 'Tree', NxI.treeStructure),
  WsViewDef('kanban', 'บอร์ด', NxI.kanban),
  WsViewDef('backlog', 'Backlog', NxI.stack),
  WsViewDef('timeline', 'Timeline', NxI.chartGantt),
  WsViewDef('calendar', 'ปฏิทิน', NxI.calendarBlank),
  WsViewDef('weekly', 'รายสัปดาห์', NxI.calendarCheck),
  WsViewDef('epic', 'Epic', NxI.lightning),
];

/// Web view ids (`list-preference.default_view`, older tab names) → app ids.
String wsViewIdFromWeb(String? v) => switch (v) {
      'board' || 'kanban' => 'kanban',
      'gantt' => 'timeline',
      'list' || 'table' => 'list',
      null || '' => '',
      _ => kWsBoardViews.any((d) => d.id == v) ? v : '',
    };

WsViewDef wsViewDef(String id) => kWsBoardViews.firstWhere((d) => d.id == id, orElse: () => kWsBoardViews[3]);

/// Tab layout of one board (order, hidden tabs, last view), kept on the device per
/// business + user + board — like the web keeps it in the browser.
class WsViewPrefs {
  WsViewPrefs({required this.order, required this.hidden, required this.last});

  final List<String> order;
  final Set<String> hidden;
  final String? last;

  static String _key(String scope, String boardId) => 'ws_board_views_${scope}_$boardId';

  List<WsViewDef> get visible => [for (final id in order) if (!hidden.contains(id)) wsViewDef(id)];

  static WsViewPrefs initial() => WsViewPrefs(order: [for (final d in kWsBoardViews) d.id], hidden: {}, last: null);

  static Future<WsViewPrefs> load(String scope, String boardId) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key(scope, boardId));
      if (raw == null) return initial();
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final known = {for (final d in kWsBoardViews) d.id};
      final order = [for (final v in (m['order'] as List? ?? const [])) if (known.contains('$v')) '$v'];
      // Views added later go at the end.
      for (final d in kWsBoardViews) {
        if (!order.contains(d.id)) order.add(d.id);
      }
      return WsViewPrefs(
        order: order,
        hidden: {for (final v in (m['hidden'] as List? ?? const [])) if (known.contains('$v')) '$v'},
        last: known.contains('${m['last']}') ? '${m['last']}' : null,
      );
    } catch (_) {
      return initial();
    }
  }

  WsViewPrefs copyWith({List<String>? order, Set<String>? hidden, String? last}) =>
      WsViewPrefs(order: order ?? this.order, hidden: hidden ?? this.hidden, last: last ?? this.last);

  Future<void> save(String scope, String boardId) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key(scope, boardId), jsonEncode({'order': order, 'hidden': hidden.toList(), 'last': last}));
    } catch (_) {}
  }
}

/// Scrolling tab row of views (web `SpaceNavTabs`), with a button to show / hide /
/// reorder tabs at the end.
class WsViewTabs extends StatefulWidget {
  const WsViewTabs({super.key, required this.views, required this.value, required this.onChanged, this.onManage, this.leading = const []});

  final List<WsViewDef> views;
  final String value;
  final ValueChanged<String> onChanged;
  final VoidCallback? onManage;

  /// Small toggles before the tabs (e.g. "ของฉัน"), set off by a thin divider.
  final List<Widget> leading;

  @override
  State<WsViewTabs> createState() => _WsViewTabsState();
}

class _WsViewTabsState extends State<WsViewTabs> {
  final _selected = GlobalKey();
  String? _shown;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final views = widget.views;
    final value = widget.value;
    final onChanged = widget.onChanged;
    final onManage = widget.onManage;
    // Bring the chosen tab into view (opening on a remembered view far to the right).
    if (_shown != value) {
      _shown = value;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = _selected.currentContext;
        if (c != null && c.mounted) Scrollable.ensureVisible(c, alignment: 0.5, duration: const Duration(milliseconds: 250));
      });
    }
    return SizedBox(
      height: 44,
      child: SingleChildScrollView(
        key: const ValueKey('ws-view-tabs'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
        child: Row(children: [
          if (widget.leading.isNotEmpty) ...[
            ...widget.leading,
            Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 6), color: cs.outlineVariant),
          ],
          for (final v in views)
            Padding(
              key: v.id == value ? _selected : null,
              padding: const EdgeInsets.only(right: 2),
              child: Semantics(
                button: true,
                selected: v.id == value,
                label: tr(v.label),
                child: InkWell(
                  key: ValueKey('ws-view-${v.id}'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: () {
                    if (v.id == value) return;
                    HapticFeedback.selectionClick();
                    onChanged(v.id);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    height: 34,
                    padding: EdgeInsets.symmetric(horizontal: v.id == value ? 14 : 8),
                    decoration: BoxDecoration(
                      // Only the open view is filled; the rest stay quiet text.
                      color: v.id == value ? cs.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(17),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(v.icon, size: 16, color: v.id == value ? cs.onPrimary : cs.onSurfaceVariant),
                      const SizedBox(width: 5),
                      Text(
                        tr(v.label),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: v.id == value ? cs.onPrimary : cs.onSurface,
                          fontWeight: v.id == value ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          if (onManage != null)
            IconButton(
              key: const ValueKey('ws-view-manage'),
              tooltip: tr('จัดการแท็บ'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(NxI.slidersHorizontal, size: 18),
              onPressed: onManage,
            ),
        ]),
      ),
    );
  }
}

/// Compact on / off pill for the tab row (e.g. "ของฉัน").
class WsToggleChip extends StatelessWidget {
  const WsToggleChip({super.key, required this.label, required this.icon, required this.on, required this.onTap});

  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Semantics(
      button: true,
      toggled: on,
      child: InkWell(
        borderRadius: BorderRadius.circular(17),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: on ? cs.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: on ? cs.primary.withValues(alpha: 0.5) : cs.outlineVariant),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(on ? NxI.checkCircle : icon, size: 15, color: on ? cs.primary : cs.onSurfaceVariant),
            const SizedBox(width: 4),
            Text(tr(label), style: theme.textTheme.labelMedium?.copyWith(color: on ? cs.primary : cs.onSurface, fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
          ]),
        ),
      ),
    );
  }
}

/// Show / hide / reorder the board's view tabs. Returns the new layout, or null.
Future<WsViewPrefs?> showWsViewManager(BuildContext context, WsViewPrefs prefs) {
  return showAppBottomSheet<WsViewPrefs>(
    context: context,
    title: tr('จัดการแท็บมุมมอง'),
    child: _ViewManager(prefs: prefs),
  );
}

class _ViewManager extends StatefulWidget {
  const _ViewManager({required this.prefs});
  final WsViewPrefs prefs;

  @override
  State<_ViewManager> createState() => _ViewManagerState();
}

class _ViewManagerState extends State<_ViewManager> {
  late final List<String> _order = [...widget.prefs.order];
  late final Set<String> _hidden = {...widget.prefs.hidden};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
        child: Text(tr('ลากเพื่อจัดลำดับ · ปิดสวิตช์เพื่อซ่อนแท็บ'), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ),
      SizedBox(
        height: math.min(56.0 * _order.length, MediaQuery.sizeOf(context).height * 0.55),
        child: ReorderableListView(
          buildDefaultDragHandles: false,
          onReorderItem: (a, b) => setState(() => _order.insert(b, _order.removeAt(a))),
          children: [
            for (var i = 0; i < _order.length; i++)
              ListTile(
                key: ValueKey('ws-view-row-${_order[i]}'),
                dense: true,
                leading: ReorderableDragStartListener(index: i, child: const Icon(NxI.dotsSixVertical)),
                title: Row(children: [
                  Icon(wsViewDef(_order[i]).icon, size: 18),
                  const SizedBox(width: 8),
                  Text(tr(wsViewDef(_order[i]).label)),
                ]),
                trailing: Switch(
                  key: ValueKey('ws-view-show-${_order[i]}'),
                  value: !_hidden.contains(_order[i]),
                  // Keep at least one tab.
                  onChanged: (on) => setState(() {
                    if (on) {
                      _hidden.remove(_order[i]);
                    } else if (_order.length - _hidden.length > 1) {
                      _hidden.add(_order[i]);
                    }
                  }),
                ),
              ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Row(children: [
          TextButton(
            onPressed: () => setState(() {
              _order
                ..clear()
                ..addAll([for (final d in kWsBoardViews) d.id]);
              _hidden.clear();
            }),
            child: Text(tr('ค่าเริ่มต้น')),
          ),
          const Spacer(),
          FilledButton(
            key: const ValueKey('ws-view-manage-save'),
            onPressed: () => Navigator.pop(context, widget.prefs.copyWith(order: _order, hidden: _hidden)),
            child: Text(tr('บันทึก')),
          ),
        ]),
      ),
    ]);
  }
}

// ─────────────────────────────────────────────────────────────── shared helpers

/// Item start / end days (Thai calendar) for calendar, timeline and weekly views:
/// start = start_date (or the end), end = due_date ?? end_date (or the start).
({DateTime? start, DateTime? end}) wsItemSpan(Map<String, dynamic> it) {
  DateTime? day(dynamic v) {
    final d = parseThai(v);
    return d == null ? null : DateTime(d.year, d.month, d.day);
  }

  final s = day(it['start_date']);
  final e = day(it['due_date']) ?? day(it['end_date']);
  if (s == null && e == null) return (start: null, end: null);
  final a = s ?? e!;
  final b = e ?? s!;
  return b.isBefore(a) ? (start: b, end: a) : (start: a, end: b);
}

/// Done: status flagged done (board statuses or `status_is_done` on cross-board rows) or completed.
bool wsIsDone(Map<String, dynamic> it, Map<String, WsStatus> statuses) {
  if ('${it['is_completed']}' == '1' || it['is_completed'] == true) return true;
  if ('${it['status_is_done']}' == '1' || it['status_is_done'] == true) return true;
  return statuses['${it['status_id']}']?.isDone ?? false;
}

/// Status label and colour of an item (board statuses, else the row's own labels).
({String label, Color color}) wsItemStatus(Map<String, dynamic> it, Map<String, WsStatus> statuses) {
  final s = statuses['${it['status_id']}'];
  if (s != null) return (label: s.label, color: s.color);
  final label = '${(L10n.isEn ? it['status_label_en'] : it['status_label_th']) ?? it['status_label_th'] ?? it['status_name'] ?? ''}';
  final done = wsIsDone(it, const {});
  return (label: label, color: done ? const Color(0xFF10B981) : const Color(0xFF6366F1));
}

DateTime _today() {
  final n = thaiNow();
  return DateTime(n.year, n.month, n.day);
}

String _ymd(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

const _thMonths = ['มกราคม', 'กุมภาพันธ์', 'มีนาคม', 'เมษายน', 'พฤษภาคม', 'มิถุนายน', 'กรกฎาคม', 'สิงหาคม', 'กันยายน', 'ตุลาคม', 'พฤศจิกายน', 'ธันวาคม'];
const _thMonthsShort = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
const _thDays = ['จ', 'อ', 'พ', 'พฤ', 'ศ', 'ส', 'อา'];
const _thDaysLong = ['จันทร์', 'อังคาร', 'พุธ', 'พฤหัสบดี', 'ศุกร์', 'เสาร์', 'อาทิตย์'];

/// One compact item row used by the new views: type, key + title, status pill,
/// due chip and the assignee's photo.
class WsItemRow extends StatelessWidget {
  const WsItemRow({
    super.key,
    required this.item,
    this.statuses = const {},
    this.users = const {},
    this.boardCode,
    this.onTap,
    this.onLongPress,
    this.showBoard = false,
    this.indent = 0,
  });

  final Map<String, dynamic> item;
  final Map<String, WsStatus> statuses;
  final Map<String, String> users;
  final String? boardCode;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool showBoard;
  final double indent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final type = wsTypeStyle(item['item_type'] == 'epic' ? 'epic' : wsType(item));
    final st = wsItemStatus(item, statuses);
    final done = wsIsDone(item, statuses);
    final due = wsDueIn(item['due_date']);
    final aid = '${item['assignee_id'] ?? ''}';
    final assignee = users[aid] ?? '${item['assignee_name'] ?? ''}'.trim();
    final files = item['attachments'] is List ? (item['attachments'] as List).length : 0;
    return InkWell(
      key: ValueKey('ws-row-${item['_kind'] == 'epic' || item['item_type'] == 'epic' ? 'e' : 't'}${item['id']}'),
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: EdgeInsets.fromLTRB(8 + indent, 8, 8, 8),
        child: Row(children: [
          Icon(type.icon, size: 18, color: type.color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                wsTitle(item),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, decoration: done ? TextDecoration.lineThrough : null),
              ),
              const SizedBox(height: 2),
              Wrap(spacing: 6, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(wsKey(item, boardCode: boardCode), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                if (showBoard && '${item['board_name'] ?? ''}'.isNotEmpty)
                  Text('· ${item['board_name']}', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                if (st.label.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: st.color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(6)),
                    child: Text(st.label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: st.color)),
                  ),
                if (files > 0)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(NxI.paperclip, size: 12, color: cs.onSurfaceVariant),
                    Text('$files', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
              ]),
            ]),
          ),
          if (due != null) ...[
            const SizedBox(width: 6),
            Text(
              due < 0 && !done ? tr('เลย ${-due} วัน') : (due == 0 ? tr('วันนี้') : wsShortDate(item['due_date'])),
              style: theme.textTheme.labelSmall?.copyWith(
                color: due < 0 && !done ? cs.error : (due == 0 ? const Color(0xFFB45309) : cs.onSurfaceVariant),
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          if (assignee.isNotEmpty) ...[
            const SizedBox(width: 8),
            Tooltip(message: assignee, child: NxAvatar(label: assignee, size: 24, imageUrl: nxUserPhotos[aid])),
          ],
        ]),
      ),
    );
  }
}

Widget _empty(BuildContext context, IconData icon, String text) {
  final cs = Theme.of(context).colorScheme;
  return ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
    const SizedBox(height: 80),
    Icon(icon, size: 44, color: cs.onSurfaceVariant),
    const SizedBox(height: 8),
    Center(child: Text(tr(text), style: TextStyle(color: cs.onSurfaceVariant))),
  ]);
}

// ─────────────────────────────────────────────────────────────── Tree

/// Epics → tasks → sub-tasks, foldable (web "Tree" list).
class WsTreeView extends StatefulWidget {
  const WsTreeView({
    super.key,
    required this.epics,
    required this.tasks,
    required this.statuses,
    required this.users,
    required this.onOpen,
    required this.onRefresh,
    this.boardCode,
  });

  final List<Map<String, dynamic>> epics;
  final List<Map<String, dynamic>> tasks;
  final Map<String, WsStatus> statuses;
  final Map<String, String> users;
  final void Function(Map<String, dynamic>) onOpen;
  final Future<void> Function() onRefresh;
  final String? boardCode;

  @override
  State<WsTreeView> createState() => _WsTreeViewState();
}

class _WsTreeViewState extends State<WsTreeView> {
  final Set<String> _closed = {};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final children = <String, List<Map<String, dynamic>>>{};
    final top = <Map<String, dynamic>>[];
    final ids = {for (final t in widget.tasks) '${t['id']}'};
    for (final t in widget.tasks) {
      final p = '${t['parent_id'] ?? ''}';
      if (p.isNotEmpty && p != 'null' && ids.contains(p)) {
        (children[p] ??= []).add(t);
      } else {
        top.add(t);
      }
    }
    Iterable<Widget> taskRows(Map<String, dynamic> t, double indent) sync* {
      final kids = children['${t['id']}'] ?? const [];
      final key = 't${t['id']}';
      yield Row(children: [
        SizedBox(
          width: 28,
          child: kids.isEmpty
              ? null
              : IconButton(tooltip: tr(_closed.contains(key) ? 'ขยาย' : 'ยุบ'), 
                  key: ValueKey('ws-tree-fold-$key'),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(_closed.contains(key) ? NxI.caretRight : NxI.caretDown, size: 16),
                  onPressed: () => setState(() => _closed.contains(key) ? _closed.remove(key) : _closed.add(key)),
                ),
        ),
        Expanded(
          child: WsItemRow(
            item: t,
            statuses: widget.statuses,
            users: widget.users,
            boardCode: widget.boardCode,
            indent: indent,
            onTap: () => widget.onOpen(t),
          ),
        ),
      ]);
      if (!_closed.contains(key)) {
        for (final k in kids) {
          yield* taskRows(k, indent + 18);
        }
      }
    }

    final noEpic = [for (final t in top) if ('${t['epic_id'] ?? ''}'.isEmpty || '${t['epic_id']}' == 'null') t];
    final sections = <(Map<String, dynamic>?, List<Map<String, dynamic>>)>[
      for (final e in widget.epics) (e, [for (final t in top) if ('${t['epic_id']}' == '${e['id']}') t]),
      if (noEpic.isNotEmpty) (null, noEpic),
    ];
    if (sections.isEmpty) return NxRefresh(onRefresh: widget.onRefresh, child: _empty(context, NxI.treeStructure, 'ยังไม่มีงาน'));
    return NxRefresh(
      onRefresh: widget.onRefresh,
      child: ListView(
        key: const ValueKey('ws-tree'),
        padding: const EdgeInsets.fromLTRB(8, 4, 12, 96),
        children: [
          for (final (e, list) in sections) ...[
            () {
              final key = e == null ? 'none' : 'e${e['id']}';
              final done = list.where((t) => wsIsDone(t, widget.statuses)).length;
              return InkWell(
                key: ValueKey('ws-tree-epic-$key'),
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() => _closed.contains(key) ? _closed.remove(key) : _closed.add(key)),
                onLongPress: e == null ? null : () => widget.onOpen(e),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                  child: Row(children: [
                    Icon(_closed.contains(key) ? NxI.caretRight : NxI.caretDown, size: 18),
                    const SizedBox(width: 6),
                    Icon(e == null ? NxI.folderOpen : NxI.lightning, size: 18, color: e == null ? cs.onSurfaceVariant : const Color(0xFF8B5CF6)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        e == null ? tr('ไม่มี Epic') : '${wsKey(e, boardCode: widget.boardCode)}  ${wsTitle(e)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Text('$done/${list.length}', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                    if (e != null)
                      IconButton(
                        tooltip: tr('เปิด Epic'),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(NxI.arrowSquareOut, size: 16),
                        onPressed: () => widget.onOpen(e),
                      ),
                  ]),
                ),
              );
            }(),
            if (!_closed.contains(e == null ? 'none' : 'e${e['id']}'))
              for (final t in list) ...taskRows(t, 0),
            const Divider(height: 8),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────── Backlog

/// Sprints (active first, then planned) and the backlog below — move an item between
/// them from its long-press menu (web Backlog view).
class WsBacklogView extends StatelessWidget {
  const WsBacklogView({
    super.key,
    required this.tasks,
    required this.sprints,
    required this.statuses,
    required this.users,
    required this.onOpen,
    required this.onMoveToSprint,
    required this.onRefresh,
    this.boardCode,
  });

  final List<Map<String, dynamic>> tasks;
  final List<Map<String, dynamic>> sprints;
  final Map<String, WsStatus> statuses;
  final Map<String, String> users;
  final void Function(Map<String, dynamic>) onOpen;
  final Future<void> Function(Map<String, dynamic> item, String? sprintId) onMoveToSprint;
  final Future<void> Function() onRefresh;
  final String? boardCode;

  List<Map<String, dynamic>> get _openSprints {
    final list = [for (final s in sprints) if ('${s['state'] ?? ''}'.toLowerCase() != 'closed') s];
    int rank(Map<String, dynamic> s) => '${s['state']}'.toLowerCase() == 'active' ? 0 : 1;
    list.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : (wsInt(a['sort_order']) ?? 0).compareTo(wsInt(b['sort_order']) ?? 0);
    });
    return list;
  }

  Future<void> _menu(BuildContext context, Map<String, dynamic> item) async {
    HapticFeedback.mediumImpact();
    final cur = '${item['sprint_id'] ?? ''}';
    final picked = await showAppBottomSheet<String>(
      context: context,
      title: tr('ย้ายไป Sprint'),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final s in _openSprints)
          ListTile(
            key: ValueKey('ws-move-sprint-${s['id']}'),
            leading: Icon(NxI.flagBanner, color: '${s['state']}'.toLowerCase() == 'active' ? const Color(0xFF10B981) : null),
            title: Text('${s['name'] ?? ''}'),
            trailing: cur == '${s['id']}' ? const Icon(NxI.check) : null,
            onTap: () => Navigator.pop(context, '${s['id']}'),
          ),
        ListTile(
          key: const ValueKey('ws-move-sprint-backlog'),
          leading: const Icon(NxI.stack),
          title: Text(tr('Backlog (ไม่อยู่ใน Sprint)')),
          trailing: cur.isEmpty || cur == 'null' ? const Icon(NxI.check) : null,
          onTap: () => Navigator.pop(context, ''),
        ),
        const SizedBox(height: 12),
      ]),
    );
    if (picked == null) return;
    if (picked == cur || (picked.isEmpty && (cur.isEmpty || cur == 'null'))) return;
    await onMoveToSprint(item, picked.isEmpty ? null : picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final known = {for (final s in sprints) '${s['id']}'};
    final backlog = [
      for (final t in tasks)
        if (('${t['sprint_id'] ?? ''}'.isEmpty || '${t['sprint_id']}' == 'null' || !known.contains('${t['sprint_id']}')) && !wsIsDone(t, statuses)) t,
    ];
    Widget section(String key, String title, String? sub, Color color, List<Map<String, dynamic>> items, {String? badge}) {
      final est = items.fold<int>(0, (a, t) => a + (wsInt(t['original_estimate_minutes']) ?? 0));
      final done = items.where((t) => wsIsDone(t, statuses)).length;
      return Container(
        key: ValueKey('ws-backlog-$key'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
            child: Row(children: [
              Container(width: 4, height: 18, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
                    if (badge != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6)),
                        child: Text(tr(badge), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color)),
                      ),
                    ],
                  ]),
                  if (sub != null) Text(sub, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              Text(
                '$done/${items.length}${est > 0 ? ' · ${formatMinutes(est)}' : ''}',
                style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ]),
          ),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(child: Text(tr('ยังไม่มีงาน — กดค้างที่งานเพื่อย้ายมาที่นี่'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
            ),
          for (final t in items)
            WsItemRow(
              item: t,
              statuses: statuses,
              users: users,
              boardCode: boardCode,
              onTap: () => onOpen(t),
              onLongPress: () => _menu(context, t),
            ),
        ]),
      );
    }

    return NxRefresh(
      onRefresh: onRefresh,
      child: ListView(
        key: const ValueKey('ws-backlog'),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
        children: [
          for (final s in _openSprints)
            section(
              's${s['id']}',
              '${s['name'] ?? 'Sprint'}',
              [wsShortDate(s['start_date']), wsShortDate(s['end_date'])].where((x) => x.isNotEmpty).join(' – '),
              '${s['state']}'.toLowerCase() == 'active' ? const Color(0xFF10B981) : const Color(0xFF6366F1),
              [for (final t in tasks) if ('${t['sprint_id']}' == '${s['id']}') t],
              badge: '${s['state']}'.toLowerCase() == 'active' ? 'กำลังทำ' : 'วางแผน',
            ),
          section('backlog', tr('Backlog'), tr('งานที่ยังไม่อยู่ใน Sprint'), cs.onSurfaceVariant, backlog),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────── Calendar

/// Month grid with item dots; tap a day to list its items (web Calendar view).
class WsCalendarView extends StatefulWidget {
  const WsCalendarView({
    super.key,
    required this.items,
    required this.onOpen,
    this.statuses = const {},
    this.users = const {},
    this.boardCode,
    this.showBoard = false,
    this.onRefresh,
  });

  final List<Map<String, dynamic>> items;
  final void Function(Map<String, dynamic>) onOpen;
  final Map<String, WsStatus> statuses;
  final Map<String, String> users;
  final String? boardCode;
  final bool showBoard;
  final Future<void> Function()? onRefresh;

  @override
  State<WsCalendarView> createState() => _WsCalendarViewState();
}

class _WsCalendarViewState extends State<WsCalendarView> {
  late DateTime _month = DateTime(_today().year, _today().month);
  late DateTime _day = _today();

  Map<String, List<Map<String, dynamic>>> get _byDay {
    final out = <String, List<Map<String, dynamic>>>{};
    final first = DateTime(_month.year, _month.month - 1, 20);
    final last = DateTime(_month.year, _month.month + 1, 12);
    for (final it in widget.items) {
      final s = wsItemSpan(it);
      if (s.start == null) continue;
      // Long items: shown on each day, capped at 62 days so one bad row can't flood the grid.
      var d = s.start!.isBefore(first) ? first : s.start!;
      final end = s.end!.isAfter(last) ? last : s.end!;
      var guard = 0;
      while (!d.isAfter(end) && guard++ < 62) {
        (out[_ymd(d)] ??= []).add(it);
        d = DateTime(d.year, d.month, d.day + 1);
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final by = _byDay;
    final first = DateTime(_month.year, _month.month, 1);
    final lead = (first.weekday + 6) % 7; // Monday first
    final daysIn = DateTime(_month.year, _month.month + 1, 0).day;
    final cells = ((lead + daysIn + 6) ~/ 7) * 7;
    final today = _today();
    final dayItems = by[_ymd(_day)] ?? const [];
    final undated = widget.items.where((it) => wsItemSpan(it).start == null).length;

    final grid = Column(children: [
      Row(children: [
        IconButton(tooltip: tr('ก่อนหน้า'), 
          key: const ValueKey('ws-cal-prev'),
          icon: const Icon(NxI.caretLeft),
          onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1)),
        ),
        Expanded(
          child: Text(
            L10n.isEn ? '${_month.month}/${_month.year}' : '${_thMonths[_month.month - 1]} ${uiYear(_month.year)}',
            key: const ValueKey('ws-cal-title'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
        TextButton(
          onPressed: () => setState(() {
            _month = DateTime(today.year, today.month);
            _day = today;
          }),
          child: Text(tr('วันนี้')),
        ),
        IconButton(tooltip: tr('ถัดไป'), 
          key: const ValueKey('ws-cal-next'),
          icon: const Icon(NxI.caretRight),
          onPressed: () => setState(() => _month = DateTime(_month.year, _month.month + 1)),
        ),
      ]),
      Row(children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Center(
              child: Text(
                tr(_thDays[i]),
                style: theme.textTheme.labelSmall?.copyWith(color: i >= 5 ? cs.error.withValues(alpha: 0.8) : cs.onSurfaceVariant, fontWeight: FontWeight.w700),
              ),
            ),
          ),
      ]),
      const SizedBox(height: 4),
      for (var r = 0; r < cells ~/ 7; r++)
        Row(children: [
          for (var c = 0; c < 7; c++)
            Expanded(
              child: () {
                final n = r * 7 + c - lead + 1;
                if (n < 1 || n > daysIn) return const SizedBox(height: 50);
                final d = DateTime(_month.year, _month.month, n);
                final list = by[_ymd(d)] ?? const [];
                final sel = d == _day;
                final isToday = d == today;
                return InkWell(
                  key: ValueKey('ws-cal-day-${_ymd(d)}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _day = d);
                  },
                  child: Container(
                    height: 50,
                    margin: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: sel ? cs.primary : (isToday ? cs.primary.withValues(alpha: 0.10) : null),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text(
                        '$n',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: isToday || sel ? FontWeight.w800 : FontWeight.w500,
                          color: sel ? cs.onPrimary : (isToday ? cs.primary : null),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        for (final it in list.take(3))
                          Container(
                            width: 5,
                            height: 5,
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            decoration: BoxDecoration(
                              color: sel ? cs.onPrimary : wsItemStatus(it, widget.statuses).color,
                              shape: BoxShape.circle,
                            ),
                          ),
                        if (list.length > 3)
                          Text('+', style: TextStyle(fontSize: 9, height: 0.8, color: sel ? cs.onPrimary : cs.onSurfaceVariant)),
                      ]),
                    ]),
                  ),
                );
              }(),
            ),
        ]),
    ]);

    final list = ListView(
      key: const ValueKey('ws-calendar'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
      children: [
        grid,
        const Divider(height: 20),
        Row(children: [
          Expanded(
            child: Text(
              '${tr(_thDaysLong[(_day.weekday + 6) % 7])} ${_day.day} ${tr(_thMonthsShort[_day.month - 1])}',
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          Text('${dayItems.length} ${tr('งาน')}', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        ]),
        const SizedBox(height: 4),
        if (dayItems.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(child: Text(tr('ไม่มีงานในวันนี้'), style: TextStyle(color: cs.onSurfaceVariant))),
          ),
        for (final it in dayItems)
          WsItemRow(
            item: it,
            statuses: widget.statuses,
            users: widget.users,
            boardCode: widget.boardCode,
            showBoard: widget.showBoard,
            onTap: () => widget.onOpen(it),
          ),
        if (undated > 0)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(tr('มี $undated งานที่ยังไม่กำหนดวัน'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ),
      ],
    );
    return widget.onRefresh == null ? list : NxRefresh(onRefresh: widget.onRefresh!, child: list);
  }
}

// ─────────────────────────────────────────────────────────────── Timeline

/// Compact Gantt: one bar per item from start to due, a today line, zoom by week or
/// month; scrolls sideways and opens at today (web Timeline view).
class WsTimelineView extends StatefulWidget {
  const WsTimelineView({
    super.key,
    required this.items,
    required this.onOpen,
    this.statuses = const {},
    this.boardCode,
    this.onRefresh,
  });

  final List<Map<String, dynamic>> items;
  final void Function(Map<String, dynamic>) onOpen;
  final Map<String, WsStatus> statuses;
  final String? boardCode;
  final Future<void> Function()? onRefresh;

  @override
  State<WsTimelineView> createState() => _WsTimelineViewState();
}

class _WsTimelineViewState extends State<WsTimelineView> {
  bool _month = false;
  final _h = ScrollController();
  bool _jumped = false;

  @override
  void dispose() {
    _h.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final today = _today();
    final rows = [
      for (final it in widget.items)
        if (wsItemSpan(it).start != null) it,
    ]..sort((a, b) {
        final ea = wsItemSpan(a), eb = wsItemSpan(b);
        // Epics first within the same start, then by start.
        final c = ea.start!.compareTo(eb.start!);
        if (c != 0) return c;
        return (wsKind(b) == 'epic' ? 1 : 0).compareTo(wsKind(a) == 'epic' ? 1 : 0);
      });
    final undated = widget.items.length - rows.length;
    if (rows.isEmpty) {
      final e = _empty(context, NxI.chartGantt, 'ยังไม่มีงานที่กำหนดวันเริ่ม / ครบกำหนด');
      return widget.onRefresh == null ? e : NxRefresh(onRefresh: widget.onRefresh!, child: e);
    }
    var from = rows.map((r) => wsItemSpan(r).start!).reduce((a, b) => a.isBefore(b) ? a : b);
    var to = rows.map((r) => wsItemSpan(r).end!).reduce((a, b) => a.isAfter(b) ? a : b);
    if (today.isBefore(from)) from = today;
    if (today.isAfter(to)) to = today;
    from = DateTime(from.year, from.month, from.day - 3);
    to = DateTime(to.year, to.month, to.day + 7);
    // Never more than ~1.5 years of columns.
    if (to.difference(from).inDays > 540) to = DateTime(from.year, from.month, from.day + 540);
    final days = to.difference(from).inDays + 1;
    final dayW = _month ? 12.0 : 40.0;
    const rowH = 40.0;
    const headH = 40.0;
    final width = days * dayW;
    double x(DateTime d) => d.difference(from).inDays * dayW;

    if (!_jumped) {
      _jumped = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_h.hasClients) return;
        final target = (x(today) - 60).clamp(0.0, _h.position.maxScrollExtent);
        _h.jumpTo(target);
      });
    }

    final header = SizedBox(
      height: headH,
      width: width,
      child: Stack(children: [
        for (var i = 0; i < days; i++)
          () {
            final d = DateTime(from.year, from.month, from.day + i);
            final showLabel = _month ? d.day == 1 || i == 0 : true;
            final weekend = d.weekday >= 6;
            return Positioned(
              left: i * dayW,
              top: 0,
              bottom: 0,
              width: _month && showLabel ? 64 : dayW,
              child: !showLabel
                  ? const SizedBox()
                  : Column(crossAxisAlignment: _month ? CrossAxisAlignment.start : CrossAxisAlignment.center, mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text(
                        _month ? tr(_thMonthsShort[d.month - 1]) : '${d.day}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: d == today ? FontWeight.w800 : FontWeight.w600,
                          color: d == today ? cs.primary : (weekend && !_month ? cs.error.withValues(alpha: 0.7) : cs.onSurfaceVariant),
                        ),
                      ),
                      if (!_month)
                        Text(
                          d.day == 1 || i == 0 ? tr(_thMonthsShort[d.month - 1]) : tr(_thDays[(d.weekday + 6) % 7]),
                          style: TextStyle(fontSize: 9, color: cs.onSurfaceVariant),
                        ),
                    ]),
            );
          }(),
      ]),
    );

    final body = SizedBox(
      width: width,
      height: rows.length * rowH,
      child: Stack(children: [
        // Weekend shading (week zoom only).
        if (!_month)
          for (var i = 0; i < days; i++)
            if (DateTime(from.year, from.month, from.day + i).weekday >= 6)
              Positioned(left: i * dayW, top: 0, bottom: 0, width: dayW, child: ColoredBox(color: cs.surfaceContainerHighest.withValues(alpha: 0.35))),
        // Today line.
        Positioned(
          left: x(today) + dayW / 2 - 1,
          top: 0,
          bottom: 0,
          width: 2,
          child: ColoredBox(key: const ValueKey('ws-timeline-today'), color: cs.primary.withValues(alpha: 0.7)),
        ),
        for (var i = 0; i < rows.length; i++)
          () {
            final it = rows[i];
            final s = wsItemSpan(it);
            final left = x(s.start!);
            final w = math.max(dayW, (s.end!.difference(s.start!).inDays + 1) * dayW);
            final epic = wsKind(it) == 'epic';
            final st = wsItemStatus(it, widget.statuses);
            final color = epic ? const Color(0xFF8B5CF6) : st.color;
            final done = wsIsDone(it, widget.statuses);
            final late = !done && s.end!.isBefore(today);
            final label = '${wsKey(it, boardCode: widget.boardCode)} ${wsTitle(it)}';
            return Positioned(
              left: left,
              top: i * rowH + 6,
              height: rowH - 12,
              // The bar, then its label continues past it when the bar is short.
              width: math.max(w, 260),
              child: GestureDetector(
                key: ValueKey('ws-bar-${epic ? 'e' : 't'}${it['id']}'),
                onTap: () => widget.onOpen(it),
                child: Stack(clipBehavior: Clip.none, children: [
                  Container(
                    width: w,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: done ? 0.35 : 0.85),
                      borderRadius: BorderRadius.circular(8),
                      border: late ? Border.all(color: cs.error, width: 2) : null,
                    ),
                  ),
                  Positioned.fill(
                    left: 8,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: w > 120 ? Colors.white : cs.onSurface,
                          decoration: done ? TextDecoration.lineThrough : null,
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
            );
          }(),
      ]),
    );

    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
        child: Row(children: [
          SegmentedButton<bool>(
            key: const ValueKey('ws-timeline-zoom'),
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: [
              ButtonSegment(value: false, label: Text(tr('สัปดาห์'))),
              ButtonSegment(value: true, label: Text(tr('เดือน'))),
            ],
            selected: {_month},
            onSelectionChanged: (v) => setState(() {
              _month = v.first;
              _jumped = false;
            }),
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: () {
              if (_h.hasClients) _h.animateTo((x(today) - 60).clamp(0.0, _h.position.maxScrollExtent), duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
            },
            icon: const Icon(NxI.crosshair, size: 16),
            label: Text(tr('วันนี้')),
          ),
        ]),
      ),
      Expanded(
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 96),
          child: SingleChildScrollView(
            key: const ValueKey('ws-timeline'),
            controller: _h,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [header, const Divider(height: 1), body]),
          ),
        ),
      ),
      if (undated > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Text(tr('มี $undated งานที่ยังไม่กำหนดวัน'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ),
    ]);
    return content;
  }
}

// ─────────────────────────────────────────────────────────────── Weekly

/// Day colours of the Thai week, same as the web's weekly plan.
const _weekColors = [Color(0xFFFEF3C7), Color(0xFFFCE7F3), Color(0xFFD1FAE5), Color(0xFFFFEDD5), Color(0xFFDBEAFE), Color(0xFFEDE9FE), Color(0xFFFEE2E2)];
const _weekInk = [Color(0xFFB45309), Color(0xFFBE185D), Color(0xFF047857), Color(0xFFC2410C), Color(0xFF1D4ED8), Color(0xFF6D28D9), Color(0xFFB91C1C)];

/// This week Monday–Sunday with each day's items (by due / end date) and the
/// still-open work from before ("ค้าง") — web weekly plan, read on a phone.
class WsWeeklyView extends StatefulWidget {
  const WsWeeklyView({
    super.key,
    required this.items,
    required this.onOpen,
    this.statuses = const {},
    this.users = const {},
    this.boardCode,
    this.onRefresh,
  });

  final List<Map<String, dynamic>> items;
  final void Function(Map<String, dynamic>) onOpen;
  final Map<String, WsStatus> statuses;
  final Map<String, String> users;
  final String? boardCode;
  final Future<void> Function()? onRefresh;

  @override
  State<WsWeeklyView> createState() => _WsWeeklyViewState();
}

class _WsWeeklyViewState extends State<WsWeeklyView> {
  late DateTime _monday = () {
    final t = _today();
    return DateTime(t.year, t.month, t.day - (t.weekday - 1));
  }();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final sunday = DateTime(_monday.year, _monday.month, _monday.day + 6);
    final today = _today();
    final byDay = List.generate(7, (_) => <Map<String, dynamic>>[]);
    final remain = <Map<String, dynamic>>[];
    for (final it in widget.items) {
      final s = wsItemSpan(it);
      if (s.end == null) continue;
      final end = s.end!;
      if (end.isBefore(_monday)) {
        if (!wsIsDone(it, widget.statuses)) remain.add(it);
      } else if (!end.isAfter(sunday)) {
        byDay[end.difference(_monday).inDays].add(it);
      }
    }
    final week = byDay.fold<int>(0, (a, l) => a + l.length);
    final doneWeek = byDay.fold<int>(0, (a, l) => a + l.where((t) => wsIsDone(t, widget.statuses)).length);

    Widget dayCard(int i) {
      final d = DateTime(_monday.year, _monday.month, _monday.day + i);
      final list = byDay[i];
      final bg = dark ? _weekInk[i].withValues(alpha: 0.18) : _weekColors[i];
      final ink = dark ? _weekColors[i] : _weekInk[i];
      final est = list.fold<int>(0, (a, t) => a + (wsInt(t['original_estimate_minutes']) ?? 0));
      final spent = list.fold<int>(0, (a, t) => a + (wsInt(t['time_spent_minutes']) ?? 0));
      return Container(
        key: ValueKey('ws-week-day-${_ymd(d)}'),
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: d == today ? ink : cs.outlineVariant.withValues(alpha: 0.6), width: d == today ? 1.6 : 1),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            decoration: BoxDecoration(color: bg, borderRadius: const BorderRadius.vertical(top: Radius.circular(17))),
            child: Row(children: [
              Text(tr(_thDaysLong[i]), style: theme.textTheme.titleSmall?.copyWith(color: ink, fontWeight: FontWeight.w800)),
              const SizedBox(width: 6),
              Text('${d.day} ${tr(_thMonthsShort[d.month - 1])}', style: theme.textTheme.labelMedium?.copyWith(color: ink)),
              if (d == today) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(6)),
                  child: Text(tr('วันนี้'), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: dark ? Colors.black87 : Colors.white)),
                ),
              ],
              const SizedBox(width: 8),
              // Long day names + "วันนี้" + totals must fit a narrow phone.
              Expanded(
                child: Text(
                  [
                    '${list.length} ${tr('งาน')}',
                    if (spent > 0 || est > 0) est > 0 ? '${formatMinutes(spent)}/${formatMinutes(est)}' : formatMinutes(spent),
                  ].join(' · '),
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(color: ink, fontWeight: FontWeight.w700),
                ),
              ),
            ]),
          ),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Center(child: Text('—', style: TextStyle(color: cs.onSurfaceVariant))),
            ),
          for (final t in list)
            WsItemRow(item: t, statuses: widget.statuses, users: widget.users, boardCode: widget.boardCode, onTap: () => widget.onOpen(t)),
        ]),
      );
    }

    final listView = ListView(
      key: const ValueKey('ws-weekly'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
      children: [
        Row(children: [
          IconButton(tooltip: tr('ก่อนหน้า'), 
            key: const ValueKey('ws-week-prev'),
            icon: const Icon(NxI.caretLeft),
            onPressed: () => setState(() => _monday = DateTime(_monday.year, _monday.month, _monday.day - 7)),
          ),
          Expanded(
            child: Column(children: [
              Text(
                '${_monday.day} ${tr(_thMonthsShort[_monday.month - 1])} – ${sunday.day} ${tr(_thMonthsShort[sunday.month - 1])} ${uiYear(sunday.year)}',
                key: const ValueKey('ws-week-title'),
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              Text(tr('เสร็จ $doneWeek/$week งาน'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          IconButton(tooltip: tr('ถัดไป'), 
            key: const ValueKey('ws-week-next'),
            icon: const Icon(NxI.caretRight),
            onPressed: () => setState(() => _monday = DateTime(_monday.year, _monday.month, _monday.day + 7)),
          ),
        ]),
        if (remain.isNotEmpty)
          Container(
            key: const ValueKey('ws-week-remain'),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: cs.errorContainer.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                child: Row(children: [
                  Icon(NxI.warningCircle, size: 16, color: cs.error),
                  const SizedBox(width: 6),
                  Text(tr('ค้างจากก่อนหน้า'), style: theme.textTheme.titleSmall?.copyWith(color: cs.error, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  Text('${remain.length}', style: theme.textTheme.labelMedium?.copyWith(color: cs.error, fontWeight: FontWeight.w800)),
                ]),
              ),
              for (final t in remain.take(20))
                WsItemRow(item: t, statuses: widget.statuses, users: widget.users, boardCode: widget.boardCode, onTap: () => widget.onOpen(t)),
            ]),
          ),
        for (var i = 0; i < 7; i++) dayCard(i),
      ],
    );
    return widget.onRefresh == null ? listView : NxRefresh(onRefresh: widget.onRefresh!, child: listView);
  }
}

// ─────────────────────────────────────────────────────────────── Summary

/// Board summary (web "สรุป"): KPI cards, progress, by status / person / priority /
/// type, and epic progress — counted from the loaded items.
class WsSummaryView extends StatelessWidget {
  const WsSummaryView({
    super.key,
    required this.tasks,
    required this.epics,
    required this.statuses,
    required this.users,
    required this.onRefresh,
    this.onOpen,
    this.boardCode,
  });

  final List<Map<String, dynamic>> tasks;
  final List<Map<String, dynamic>> epics;
  final List<WsStatus> statuses;
  final Map<String, String> users;
  final Future<void> Function() onRefresh;
  final void Function(Map<String, dynamic>)? onOpen;
  final String? boardCode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final smap = {for (final s in statuses) s.id: s};
    final all = [...tasks, ...epics];
    final total = all.length;
    final done = all.where((t) => wsIsDone(t, smap)).length;
    final overdue = all.where((t) => !wsIsDone(t, smap) && (wsDueIn(t['due_date']) ?? 1) < 0).length;
    final soon = all.where((t) {
      final d = wsDueIn(t['due_date']);
      return !wsIsDone(t, smap) && d != null && d >= 0 && d <= 7;
    }).length;
    final weekAgo = _today().subtract(const Duration(days: 7));
    final created7 = all.where((t) => (parseThai(t['created_at'])?.isAfter(weekAgo) ?? false)).length;
    final spent = tasks.fold<int>(0, (a, t) => a + (wsInt(t['time_spent_minutes']) ?? 0));
    final est = tasks.fold<int>(0, (a, t) => a + (wsInt(t['original_estimate_minutes']) ?? 0));
    final pct = total == 0 ? 0.0 : done / total;

    Widget kpi(String key, String label, String value, IconData icon, Color color) => Container(
          key: ValueKey('ws-sum-$key'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(16)),
          child: Row(children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(value, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: color, height: 1.1)),
                Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall),
              ]),
            ),
          ]),
        );

    Widget card(String title, List<Widget> children) => Container(
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr(title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            ...children,
          ]),
        );

    Widget bar(String label, int n, int max, Color color, {Widget? leading}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            if (leading != null) ...[leading, const SizedBox(width: 8)],
            SizedBox(width: leading == null ? 96 : 84, child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall)),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: max == 0 ? 0 : n / max, minHeight: 8, color: color, backgroundColor: cs.surfaceContainerHighest),
              ),
            ),
            SizedBox(width: 34, child: Text('$n', textAlign: TextAlign.end, style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700))),
          ]),
        );

    final byStatus = [for (final s in statuses) (s, all.where((t) => '${t['status_id']}' == s.id).length)];
    final maxStatus = byStatus.fold<int>(0, (a, e) => math.max(a, e.$2));
    final assigneeCounts = <String, int>{};
    for (final t in all) {
      if (wsIsDone(t, smap)) continue;
      final k = '${t['assignee_id'] ?? ''}';
      assigneeCounts[k.isEmpty || k == 'null' ? '' : k] = (assigneeCounts[k.isEmpty || k == 'null' ? '' : k] ?? 0) + 1;
    }
    final byAssignee = assigneeCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final maxAssignee = byAssignee.fold<int>(0, (a, e) => math.max(a, e.value));
    final byPriority = [for (final p in kWsPriorities) (p, tasks.where((t) => '${t['priority'] ?? 'medium'}' == p).length)];
    final maxPriority = byPriority.fold<int>(0, (a, e) => math.max(a, e.$2));
    final typeKeys = {for (final t in tasks) wsType(t)}.toList();
    final byType = [for (final k in typeKeys) (k, tasks.where((t) => wsType(t) == k).length)]..sort((a, b) => b.$2.compareTo(a.$2));
    final maxType = byType.fold<int>(0, (a, e) => math.max(a, e.$2));

    return NxRefresh(
      onRefresh: onRefresh,
      child: ListView(
        key: const ValueKey('ws-summary'),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [cs.primary.withValues(alpha: 0.14), cs.tertiary.withValues(alpha: 0.06)]),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Row(children: [
              SizedBox(
                width: 74,
                height: 74,
                child: Stack(alignment: Alignment.center, children: [
                  SizedBox.expand(
                    child: CircularProgressIndicator(value: pct, strokeWidth: 8, backgroundColor: cs.surfaceContainerHighest, strokeCap: StrokeCap.round),
                  ),
                  Text('${(pct * 100).round()}%', key: const ValueKey('ws-sum-pct'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                ]),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('ความคืบหน้า'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                  Text(tr('เสร็จ $done จาก $total งาน'), style: theme.textTheme.bodySmall),
                  if (spent > 0 || est > 0)
                    Text(
                      est > 0 ? tr('ลงเวลาแล้ว ${formatMinutes(spent)} / ประมาณ ${formatMinutes(est)}') : tr('ลงเวลาแล้ว ${formatMinutes(spent)}'),
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.3,
            children: [
              kpi('done', 'เสร็จแล้ว', '$done', NxI.checkCircle, const Color(0xFF10B981)),
              kpi('overdue', 'เลยกำหนด', '$overdue', NxI.warningCircle, overdue == 0 ? const Color(0xFF64748B) : cs.error),
              kpi('soon', 'ครบใน 7 วัน', '$soon', NxI.clock, const Color(0xFFF59E0B)),
              kpi('created', 'สร้างใน 7 วัน', '$created7', NxI.plusCircle, cs.primary),
            ],
          ),
          card('ตามสถานะ', [for (final (s, n) in byStatus) bar(s.label, n, maxStatus, s.color)]),
          card('งานค้างตามผู้รับผิดชอบ', [
            if (byAssignee.isEmpty) Text(tr('ไม่มีงานค้าง 🎉'), style: theme.textTheme.bodySmall),
            for (final e in byAssignee.take(10))
              bar(
                e.key.isEmpty ? tr('ยังไม่มอบหมาย') : (users[e.key] ?? '#${e.key}'),
                e.value,
                maxAssignee,
                cs.primary,
                leading: NxAvatar(label: e.key.isEmpty ? '?' : (users[e.key] ?? '#${e.key}'), size: 22, imageUrl: e.key.isEmpty ? null : nxUserPhotos[e.key]),
              ),
          ]),
          card('ตามความสำคัญ', [for (final (p, n) in byPriority) bar(tr(wsPriorityStyle(p).label), n, maxPriority, wsPriorityStyle(p).color)]),
          if (byType.isNotEmpty) card('ตามประเภท', [for (final (k, n) in byType) bar(tr(wsTypeStyle(k).label), n, maxType, wsTypeStyle(k).color)]),
          if (epics.isNotEmpty)
            card('ความคืบหน้า Epic', [
              for (final e in epics.take(12))
                () {
                  final kids = [for (final t in tasks) if ('${t['epic_id']}' == '${e['id']}') t];
                  final d = kids.where((t) => wsIsDone(t, smap)).length;
                  return InkWell(
                    onTap: onOpen == null ? null : () => onOpen!(e),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          const Icon(NxI.lightning, size: 14, color: Color(0xFF8B5CF6)),
                          const SizedBox(width: 6),
                          Expanded(child: Text(wsTitle(e), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600))),
                          Text('$d/${kids.length}', style: theme.textTheme.labelSmall),
                        ]),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: kids.isEmpty ? 0 : d / kids.length,
                            minHeight: 6,
                            color: const Color(0xFF8B5CF6),
                            backgroundColor: cs.surfaceContainerHighest,
                          ),
                        ),
                      ]),
                    ),
                  );
                }(),
            ]),
        ],
      ),
    );
  }
}
