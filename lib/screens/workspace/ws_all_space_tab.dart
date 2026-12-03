import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../core/workspace_models.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_list_toolbar.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_skeleton.dart';
import 'task_detail_screen.dart';
import 'ws_views.dart';

/// Views of the All Space tab (web `/workspace/all-space`).
const kWsAllSpaceViews = <WsViewDef>[
  WsViewDef('list', 'รายการ', NxI.listBullets),
  WsViewDef('kanban', 'ตามสถานะ', NxI.kanban),
  WsViewDef('calendar', 'ปฏิทิน', NxI.calendarBlank),
  WsViewDef('timeline', 'Timeline', NxI.chartGantt),
];

/// All Space: work items from every board in one place (`GET /api/workspace/items`),
/// as a list grouped by board, columns by status, a calendar or a timeline; filters by
/// board, person, status and due date.
class WsAllSpaceTab extends StatefulWidget {
  const WsAllSpaceTab({super.key, required this.boards, this.onChanged});

  /// Boards already loaded by the home screen (names, codes for the board filter).
  final List<Map<String, dynamic>> boards;

  /// Called after an item was opened (and maybe changed).
  final VoidCallback? onChanged;

  @override
  State<WsAllSpaceTab> createState() => _WsAllSpaceTabState();
}

class _WsAllSpaceTabState extends State<WsAllSpaceTab> {
  List<Map<String, dynamic>>? _items;
  Object? _error;
  String _view = 'list';
  NxListQuery _q = const NxListQuery();
  static const _kView = 'ws_allspace_view';

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final v = p.getString(_kView);
      if (v != null && kWsAllSpaceViews.any((d) => d.id == v) && mounted) setState(() => _view = v);
    }).catchError((_) {});
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _api.getWorkspaceItems(limit: 500);
      if (!mounted) return;
      setState(() {
        _items = r;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _setView(String v) {
    setState(() => _view = v);
    SharedPreferences.getInstance().then((p) => p.setString(_kView, v)).catchError((_) => false);
  }

  Future<void> _open(Map<String, dynamic> it) async {
    await nxOpenDetail<void>(context, TaskDetailScreen(task: {...it, if (it['item_type'] == 'epic') '_kind': 'epic'}));
    if (!mounted) return;
    widget.onChanged?.call();
    _load();
  }

  List<NxFilterGroup> get _groups {
    final items = _items ?? const [];
    final people = <String, String>{};
    for (final it in items) {
      final id = '${it['assignee_id'] ?? ''}';
      final name = '${it['assignee_name'] ?? ''}'.trim();
      if (id.isNotEmpty && id != 'null') people[id] = name.isEmpty ? '#$id' : name;
    }
    final boardIds = {for (final it in items) '${it['board_id']}'};
    return [
      const NxFilterGroup(key: 'scope', label: 'ขอบเขต', multi: false, options: [NxFilterOption('mine', 'ของฉัน')]),
      // Finished work is hidden unless asked for (not a "filter" the user has to clear).
      const NxFilterGroup(key: 'status', label: 'งานที่เสร็จแล้ว', multi: false, options: [
        NxFilterOption('with_done', 'แสดงรวมด้วย'),
        NxFilterOption('done', 'เฉพาะที่เสร็จ'),
      ]),
      NxFilterGroup(key: 'board', label: 'บอร์ด', options: [
        for (final b in widget.boards)
          if (boardIds.contains('${b['id']}')) NxFilterOption('${b['id']}', '${b['name'] ?? b['code'] ?? b['id']}'),
      ]),
      const NxFilterGroup(key: 'due', label: 'ครบกำหนด', multi: false, options: [
        NxFilterOption('overdue', 'เลยกำหนด'),
        NxFilterOption('today', 'วันนี้'),
        NxFilterOption('week', '7 วันข้างหน้า'),
        NxFilterOption('none', 'ไม่กำหนดส่ง'),
      ]),
      if (people.isNotEmpty)
        NxFilterGroup(key: 'assignee', label: 'ผู้รับผิดชอบ', options: [for (final e in people.entries) NxFilterOption(e.key, e.value)]),
      NxFilterGroup(key: 'priority', label: 'ความสำคัญ', options: [for (final p in kWsPriorities) NxFilterOption(p, wsPriorityStyle(p).label)]),
    ];
  }

  List<Map<String, dynamic>> get _shown {
    final me = context.read<AppConfig>().session.userId ?? '';
    final hideDone = _q.values('status').isEmpty;
    return nxApplyLocalQuery<Map<String, dynamic>>(
      [for (final t in _items ?? const <Map<String, dynamic>>[]) if (!hideDone || !wsIsDone(t, const {})) t],
      _q,
      text: (t) => '${wsKey(t)} ${t['title'] ?? ''} ${t['board_name'] ?? ''}',
      filters: {
        'scope': (t, v) => !v.contains('mine') || '${t['assignee_id']}' == me,
        'status': (t, v) => v.contains('done') ? wsIsDone(t, const {}) : true,
        'board': (t, v) => v.contains('${t['board_id']}'),
        'assignee': (t, v) => v.contains('${t['assignee_id']}'),
        'priority': (t, v) => v.contains('${t['priority'] ?? 'medium'}'),
        'due': (t, v) {
          final d = wsDueIn(t['due_date']);
          if (v.contains('none')) return d == null;
          if (d == null) return false;
          return (v.contains('overdue') && d < 0) || (v.contains('today') && d == 0) || (v.contains('week') && d >= 0 && d <= 7);
        },
      },
      sorts: {
        'due': (a, b) => '${a['due_date'] ?? '9999'}'.compareTo('${b['due_date'] ?? '9999'}'),
        'priority': (a, b) => kWsPriorities.indexOf('${a['priority'] ?? 'medium'}').compareTo(kWsPriorities.indexOf('${b['priority'] ?? 'medium'}')),
        'updated': (a, b) => '${b['updated_at'] ?? ''}'.compareTo('${a['updated_at'] ?? ''}'),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final shown = items == null ? const <Map<String, dynamic>>[] : _shown;
    final toolbar = NxListToolbar(
      key: const ValueKey('ws-allspace-toolbar'),
      query: _q,
      liveSearch: true,
      allowSavedViews: false,
      searchHint: 'ค้นหางานทุกบอร์ด',
      groups: _groups,
      resultCount: items == null || _q.isEmpty ? null : shown.length,
      sorts: const [
        NxSortOption('due', 'ครบกำหนดก่อน'),
        NxSortOption('priority', 'ความสำคัญสูงก่อน'),
        NxSortOption('updated', 'แก้ไขล่าสุด'),
      ],
      onChanged: (q) => setState(() => _q = q),
    );
    Widget body;
    if (items == null && _error == null) {
      body = const NxSkeletonList();
    } else if (items == null) {
      body = NxRefresh(
        onRefresh: _load,
        child: ListView(children: [Padding(padding: const EdgeInsets.all(32), child: Text(tr(formatApiError(_error!)), textAlign: TextAlign.center))]),
      );
    } else if (_view == 'calendar') {
      body = WsCalendarView(items: shown, onOpen: _open, showBoard: true, onRefresh: _load);
    } else if (_view == 'timeline') {
      body = WsTimelineView(items: shown, onOpen: _open, onRefresh: _load);
    } else if (_view == 'kanban') {
      body = _statusColumns(context, shown);
    } else {
      body = _byBoard(context, shown);
    }
    return Column(children: [
      toolbar,
      WsViewTabs(
        views: kWsAllSpaceViews,
        value: _view,
        onChanged: _setView,
        leading: [
          WsToggleChip(
            key: const ValueKey('ws-allspace-mine'),
            label: 'ของฉัน',
            icon: NxI.user,
            on: _q.has('scope', 'mine'),
            onTap: () => setState(() => _q = _q.toggle(_groups.firstWhere((g) => g.key == 'scope'), 'mine')),
          ),
        ],
      ),
      Expanded(child: body),
    ]);
  }

  /// List view: items grouped under their board.
  Widget _byBoard(BuildContext context, List<Map<String, dynamic>> shown) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final it in shown) {
      (groups['${it['board_id']}'] ??= []).add(it);
    }
    final order = groups.keys.toList()
      ..sort((a, b) => '${groups[a]!.first['board_name'] ?? ''}'.compareTo('${groups[b]!.first['board_name'] ?? ''}'));
    return NxRefresh(
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('ws-allspace-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
        children: [
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.all(40),
              child: Column(children: [
                Icon(NxI.checkCircle, size: 44, color: cs.onSurfaceVariant),
                const SizedBox(height: 8),
                Text(tr('ไม่พบงานตามตัวกรอง'), style: TextStyle(color: cs.onSurfaceVariant)),
              ]),
            ),
          for (final id in order) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
              child: Row(children: [
                Icon(NxI.kanban, size: 16, color: cs.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${groups[id]!.first['board_name'] ?? groups[id]!.first['board_code'] ?? ''}',
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                Text('${groups[id]!.length}', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
              ]),
            ),
            for (final it in groups[id]!) WsItemRow(item: it, onTap: () => _open(it)),
          ],
        ],
      ),
    );
  }

  /// Columns by status name across boards (read-only; drag & drop stays inside a board).
  Widget _statusColumns(BuildContext context, List<Map<String, dynamic>> shown) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final cols = <String, List<Map<String, dynamic>>>{};
    for (final it in shown) {
      final label = wsItemStatus(it, const {}).label;
      (cols[label.isEmpty ? tr('ไม่มีสถานะ') : label] ??= []).add(it);
    }
    final keys = cols.keys.toList()
      ..sort((a, b) {
        final da = wsIsDone(cols[a]!.first, const {}) ? 1 : 0;
        final db = wsIsDone(cols[b]!.first, const {}) ? 1 : 0;
        return da != db ? da.compareTo(db) : cols[b]!.length.compareTo(cols[a]!.length);
      });
    if (keys.isEmpty) {
      return Center(child: Text(tr('ไม่พบงานตามตัวกรอง'), style: TextStyle(color: cs.onSurfaceVariant)));
    }
    return ListView(
      key: const ValueKey('ws-allspace-columns'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        for (final k in keys)
          Container(
            width: 290,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Row(children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: wsItemStatus(cols[k]!.first, const {}).color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(k, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
                  Text('${cols[k]!.length}', style: theme.textTheme.labelMedium),
                ]),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                  children: [
                    for (final it in cols[k]!)
                      Card(
                        margin: const EdgeInsets.only(bottom: 6),
                        child: WsItemRow(item: it, showBoard: true, onTap: () => _open(it)),
                      ),
                  ],
                ),
              ),
            ]),
          ),
      ],
    );
  }
}
