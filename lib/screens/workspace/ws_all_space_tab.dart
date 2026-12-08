import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../core/workspace_models.dart';
import '../../services/api_client.dart';
import '../../core/nx_number.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_list_toolbar.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_refresh_bar.dart';
import '../../widgets/nx_skeleton.dart';
import 'task_detail_screen.dart';
import 'ws_all_space_filter.dart';
import 'ws_views.dart';
import 'ws_week_board.dart';
import '../../core/workspace_week.dart';

/// Views of the All Space tab (web `/workspace/all-space`).
const kWsAllSpaceViews = <WsViewDef>[
  WsViewDef('list', 'รายการ', NxI.listBullets),
  WsViewDef('kanban', 'ตามสถานะ', NxI.kanban),
  WsViewDef('calendar', 'ปฏิทิน', NxI.calendarBlank),
  WsViewDef('weekly', 'รายสัปดาห์', NxI.calendarCheck),
  WsViewDef('timeline', 'Timeline', NxI.chartGantt),
];

/// งานทุกบอร์ด (All Space): work items from every board in one place (`GET /api/workspace/items`),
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
  int? _total;
  Object? _error;
  bool _loading = false;
  String _view = 'list';
  NxListQuery _q = const NxListQuery();
  List<WsStatusChoice> _statuses = const [];
  List<Map<String, dynamic>> _users = const [];
  Timer? _debounce;
  int _gen = 0;
  static const _kView = 'ws_allspace_view';
  static const _scopeGroup = NxFilterGroup(key: WsF.scope, label: 'ขอบเขต', multi: false, options: [NxFilterOption('mine', 'ของฉัน')]);

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _me => context.read<AppConfig>().session.userId ?? '';

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final v = p.getString(_kView);
      if (v != null && kWsAllSpaceViews.any((d) => d.id == v) && mounted) setState(() => _view = v);
    }).catchError((_) {});
    _load();
    _loadLookups();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  /// Statuses (by name, for the status filter) and people (names + photos).
  Future<void> _loadLookups() async {
    try {
      final users = await _api.getUsersCached();
      nxRememberUserPhotos(users, _api.absoluteUrl);
      if (mounted) setState(() => _users = users);
    } catch (_) {}
    try {
      final st = WsAllSpaceFilterData.mergeStatuses(await _api.getWorkspaceBoardStatuses());
      if (mounted) setState(() => _statuses = st);
    } catch (_) {}
  }

  /// The filters run on the server (every board, done work excluded there), so a
  /// business with thousands of finished items still shows its open work.
  Future<void> _load() async {
    final g = ++_gen;
    if (mounted) setState(() => _loading = true);
    try {
      final r = await _api.queryWorkspaceItems(wsAllSpaceParams(_q, me: _me, statuses: _statuses));
      if (!mounted || g != _gen) return;
      final list = [...r.list];
      if (_q.sort == 'priority') {
        int rank(Map<String, dynamic> t) {
          final i = kWsPriorities.indexOf('${t['priority'] ?? 'medium'}'.toLowerCase());
          return i < 0 ? 2 : i;
        }

        list.sort((a, b) => rank(a).compareTo(rank(b)));
      }
      setState(() {
        _items = list;
        _total = r.total;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (mounted && g == _gen) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  void _setQuery(NxListQuery q) {
    final textOnly = q.q != _q.q && q.filters.toString() == _q.filters.toString() && q.sort == _q.sort;
    setState(() => _q = q);
    _debounce?.cancel();
    _debounce = Timer(Duration(milliseconds: textOnly ? 350 : 0), _load);
  }

  Future<int?> _count(NxListQuery q) async {
    final r = await _api.queryWorkspaceItems(wsAllSpaceParams(q, me: _me, statuses: _statuses), countOnly: true);
    return r.total;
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

  final _week = GlobalKey<WsWeekBoardState>();

  /// The web's Weekly Follow query: cards starting this week (done ones too) and the "ค้าง" ones.
  Map<String, String> get _weekBase {
    final p = wsAllSpaceParams(_q, me: _me, statuses: _statuses)
      ..remove('exclude_done')
      ..remove('progress')
      ..remove('limit')
      ..remove('sort_column')
      ..remove('sort_direction');
    return p;
  }

  Future<WsWeekPage> _fetchWeek(DateTime monday, {String? assignee, int remainOffset = 0}) async {
    final base = {
      ..._weekBase,
      'week_from': wsYmd(monday),
      'week_to': wsYmd(DateTime(monday.year, monday.month, monday.day + 6)),
      if (assignee != null) 'assignee_ids': assignee,
    };
    final remain = _api.queryWorkspaceItems({...base, 'weekly_part': 'remain', 'limit': '40', 'offset': '$remainOffset'});
    if (remainOffset > 0) {
      final r = await remain;
      return WsWeekPage(remain: r.list, remainTotal: r.total ?? r.list.length);
    }
    final week = _api.queryWorkspaceItems({...base, 'weekly_part': 'week', 'limit': '500', 'offset': '0'});
    final w = await week;
    final r = await remain;
    return WsWeekPage(week: w.list, remain: r.list, remainTotal: r.total ?? r.list.length);
  }

  /// A card dropped on another day: saved on its own board.
  Future<bool> _reschedule(Map<String, dynamic> it, Map<String, dynamic> patch) async {
    try {
      await _api.updateWorkspaceItem('${it['board_id']}', it['item_type'] == 'epic' ? 'epic' : 'task', '${it['id']}', patch);
      widget.onChanged?.call();
      return true;
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('ย้ายไม่สำเร็จ: ${formatApiError(e)}'))));
      return false;
    }
  }

  Future<void> _openFromWeek(Map<String, dynamic> it) async {
    await _open(it);
    await _week.currentState?.refresh();
  }

  Map<String, String> get _userNames => {for (final u in _users) '${u['id']}': wsUserName(u)};

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final shown = items ?? const <Map<String, dynamic>>[];
    final toolbar = NxListToolbar(
      key: const ValueKey('ws-allspace-toolbar'),
      query: _q,
      liveSearch: true,
      allowSavedViews: false,
      searchHint: 'ค้นหางานทุกบอร์ด',
      resultCount: items == null || _q.isEmpty ? null : (_total ?? shown.length),
      sorts: kWsAllSpaceSorts,
      openFilters: (ctx, q) => showWsAllSpaceFilter(
        ctx,
        query: q,
        count: _count,
        data: WsAllSpaceFilterData(boards: widget.boards, statuses: _statuses, users: _users, me: _me, resolve: _api.absoluteUrl),
      ),
      onChanged: _setQuery,
    );
    Widget body;
    if (_view == 'weekly') {
      // Asks the server for the week itself (the list above is capped and skips done work).
      body = WsWeekBoard(
        key: _week,
        fetch: _fetchWeek,
        fetchKey: jsonEncode(_weekBase),
        onReschedule: _reschedule,
        onOpen: _openFromWeek,
        me: _me,
        prefsKey: '${context.read<AppConfig>().prefsScope}_allspace',
        users: _userNames,
        showBoard: true,
        boardIds: [for (final b in (_weekBase['board_ids'] ?? '').split(',')) if (b.isNotEmpty) b],
      );
    } else if (items == null && _error == null) {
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
          // The weekly board has its own person picker.
          if (_view != 'weekly')
          WsToggleChip(
            key: const ValueKey('ws-allspace-mine'),
            label: 'ของฉัน',
            icon: NxI.user,
            on: _q.has(WsF.scope, 'mine'),
            onTap: () => _setQuery(_q.toggle(_scopeGroup, 'mine')),
          ),
        ],
      ),
      NxRefreshBar(visible: _loading && items != null),
      if (_view != 'weekly' && items != null && _total != null && _total! > shown.length)
        Padding(
          key: const ValueKey('ws-allspace-more'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(
            '${tr('แสดง')} ${nxInt(shown.length)} ${tr('จาก')} ${nxInt(_total)} ${tr('งาน')} · ${tr('ใช้ตัวกรองเพื่อหาเพิ่ม')}',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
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
            for (final it in groups[id]!) WsItemRow(item: it, users: _userNames, onTap: () => _open(it)),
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
                        child: WsItemRow(item: it, showBoard: true, users: _userNames, onTap: () => _open(it)),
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
