import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/board_branding.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../core/workspace_models.dart';
import '../../services/api_client.dart';
import '../../services/realtime_service.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_create_fab.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_list_toolbar.dart';
import '../../widgets/nx_overlay_panel.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import 'board_camp_sheet.dart';
import 'task_detail_screen.dart';
import 'workspace_item_form.dart';
import 'ws_board_look_sheet.dart';
import 'ws_bulk_dock.dart';
import 'ws_kanban.dart';
import 'ws_views.dart';
import 'ws_week_board.dart';
import '../../widgets/nx_refresh.dart';

/// One board with the web's views — summary, list, tree, Kanban (drag & drop with edge
/// auto-scroll), backlog, timeline, calendar, weekly, epics — as a tab row the user can
/// reorder / hide (remembered per board); search/filters; quick add; multi-select.
class WorkspaceBoardScreen extends StatefulWidget {
  const WorkspaceBoardScreen({super.key, required this.board});
  final Map<String, dynamic> board;

  @override
  State<WorkspaceBoardScreen> createState() => _WorkspaceBoardScreenState();
}

/// In-memory last load per board — reopening shows it at once, then refreshes.
final Map<String, ({List<Map<String, dynamic>> statuses, List<Map<String, dynamic>> tasks, List<Map<String, dynamic>> epics})>
    _boardCache = {};


class _WorkspaceBoardScreenState extends State<WorkspaceBoardScreen> {
  Map<String, dynamic> _board = {};
  List<WsStatus> _statuses = [];
  List<Map<String, dynamic>> _tasks = [];
  List<Map<String, dynamic>> _epics = [];
  Map<String, String> _users = {};
  bool _loading = true;
  Object? _error;
  StreamSubscription<RealtimeEvent>? _live;
  Timer? _debounce;
  String? _businessId;
  String _view = 'kanban';
  WsViewPrefs _views = WsViewPrefs.initial();
  List<Map<String, dynamic>> _sprints = [];
  NxListQuery _q = const NxListQuery();
  late final NxListPrefs _prefs = NxListPrefs('ws_board_${_boardId}_${context.read<AppConfig>().prefsScope}');
  final Set<String> _selected = {};

  String get _boardId => widget.board['id']?.toString() ?? '';
  String get _code => '${_board['code'] ?? widget.board['code'] ?? ''}';

  @override
  void initState() {
    super.initState();
    _board = Map<String, dynamic>.from(widget.board);
    wsRememberBoard(_board);
    final hit = _boardCache[_boardId];
    if (hit != null) _apply(hit.statuses, hit.tasks, hit.epics);
    _prefs.loadQuery().then((q) {
      if (q != null && mounted) setState(() => _q = q);
    });
    _loadViews();
    _load();
    _businessId = context.read<AppConfig>().session.businessId;
    // "เปิดล่าสุด" on the web and the app's workspace home.
    if (int.tryParse(_boardId) != null) {
      context.read<AppConfig>().apiClient.touchRecentBoard(_boardId, businessId: _businessId).catchError((_) {});
    }
    if (_boardId.isNotEmpty) RealtimeService.instance.joinWorkspaceBoard(_boardId, businessId: _businessId);
    // Someone edits the board on the web → reload (debounced for bursts).
    _live = RealtimeService.instance.events.where((e) => e.type.startsWith('workspace:item_')).listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 700), () {
        if (mounted) _load();
      });
    });
  }

  @override
  void dispose() {
    _live?.cancel();
    _debounce?.cancel();
    if (_boardId.isNotEmpty) RealtimeService.instance.leaveWorkspaceBoard(_boardId, businessId: _businessId);
    super.dispose();
  }

  String get _viewScope => context.read<AppConfig>().prefsScope;

  /// Tab layout + last view on this device; else the web's default view for this board.
  Future<void> _loadViews() async {
    final scope = _viewScope;
    final p = await WsViewPrefs.load(scope, _boardId);
    if (!mounted) return;
    setState(() {
      _views = p;
      if (p.last != null && !p.hidden.contains(p.last)) _view = p.last!;
    });
    if (p.last != null || int.tryParse(_boardId) == null) return;
    try {
      final pref = await context.read<AppConfig>().apiClient.getBoardListPreference(_boardId);
      final v = wsViewIdFromWeb('${pref['default_view'] ?? ''}');
      if (v.isNotEmpty && mounted && _views.last == null && !_views.hidden.contains(v)) setState(() => _view = v);
    } catch (_) {}
  }

  void _setView(String v) {
    setState(() {
      _view = v;
      _views = _views.copyWith(last: v);
    });
    _views.save(_viewScope, _boardId);
  }

  Future<void> _manageViews() async {
    final next = await showWsViewManager(context, _views);
    if (next == null || !mounted) return;
    setState(() {
      _views = next;
      if (next.hidden.contains(_view)) _view = next.visible.first.id;
    });
    _views = _views.copyWith(last: _view);
    _views.save(_viewScope, _boardId);
  }

  Future<void> _editLook() async {
    final next = await showWsBoardLookSheet(context, api: context.read<AppConfig>().apiClient, board: _board);
    if (next == null || !mounted) return;
    setState(() => _board = {..._board, ...next});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('บันทึกรูปปกและไอคอนแล้ว'))));
  }

  Future<void> _moveToSprint(Map<String, dynamic> item, String? sprintId) async {
    final api = context.read<AppConfig>().apiClient;
    try {
      await api.updateWorkspaceItem(_boardId, 'task', '${item['id']}', {'sprint_id': sprintId == null ? null : (int.tryParse(sprintId) ?? sprintId)});
      HapticFeedback.lightImpact();
      final i = _tasks.indexWhere((t) => '${t['id']}' == '${item['id']}');
      if (i >= 0 && mounted) setState(() => _tasks[i] = {..._tasks[i], 'sprint_id': sprintId == null ? null : (int.tryParse(sprintId) ?? sprintId)});
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  void _apply(List<Map<String, dynamic>> st, List<Map<String, dynamic>> tasks, List<Map<String, dynamic>> epics) {
    _statuses = WsStatus.list(st);
    _tasks = [for (final t in tasks) {...t, 'board_id': t['board_id'] ?? _boardId, 'board_code': _code}];
    _epics = [for (final e in epics) {...e, '_kind': 'epic', 'board_id': e['board_id'] ?? _boardId, 'board_code': _code}];
    _loading = false;
  }

  Future<void> _load() async {
    if (int.tryParse(_boardId) == null) {
      setState(() {
        _error = 'ไม่พบบอร์ดนี้';
        _loading = false;
      });
      return;
    }
    final api = context.read<AppConfig>().apiClient;
    try {
      final r = await Future.wait([
        api.getBoardStatuses(_boardId),
        api.getBoardTasks(_boardId),
        api.getBoardEpics(_boardId),
        api.getBoard(_boardId).then<Object>((b) => b).catchError((_) => <String, dynamic>{}),
        api.getUsersCached().then<Object>((u) => u).catchError((_) => <Map<String, dynamic>>[]),
        api.getBoardSprints(_boardId).then<Object>((s) => s).catchError((_) => <Map<String, dynamic>>[]),
      ]);
      if (!mounted) return;
      final st = r[0] as List<Map<String, dynamic>>;
      final tasks = r[1] as List<Map<String, dynamic>>;
      final epics = r[2] as List<Map<String, dynamic>>;
      _boardCache[_boardId] = (statuses: st, tasks: tasks, epics: epics);
      setState(() {
        final b = r[3] as Map<String, dynamic>;
        if (b.isNotEmpty) _board = {..._board, ...b};
        wsRememberBoard(_board);
        nxRememberUserPhotos(r[4] as List<Map<String, dynamic>>, context.read<AppConfig>().apiClient.absoluteUrl);
        _users = {
          for (final u in r[4] as List<Map<String, dynamic>>)
            '${u['id']}': [u['first_name'], u['last_name']].where((e) => e != null && '$e'.isNotEmpty).join(' ').trim().isNotEmpty
                ? [u['first_name'], u['last_name']].where((e) => e != null && '$e'.isNotEmpty).join(' ').trim()
                : '${u['user_name'] ?? u['email1'] ?? u['id']}',
        };
        _sprints = r[5] as List<Map<String, dynamic>>;
        _apply(st, tasks, epics);
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  // ── filters
  List<NxFilterGroup> get _groups {
    final labels = <String>{
      for (final t in _tasks)
        for (final l in (t['labels'] is List ? t['labels'] as List : const [])) '$l',
    }.toList()
      ..sort();
    return [
      const NxFilterGroup(key: 'scope', label: 'ขอบเขต', multi: false, options: [NxFilterOption('mine', 'ของฉัน')]),
      NxFilterGroup(key: 'type', label: 'ประเภท', options: [
        for (final t in ['task', 'bug', 'story', 'subtask', if (_tasks.any((x) => x['type'] == 'checklist')) 'checklist']) NxFilterOption(t, wsTypeStyle(t).label),
      ]),
      NxFilterGroup(key: 'priority', label: 'ความสำคัญ', options: [
        for (final p in kWsPriorities) NxFilterOption(p, wsPriorityStyle(p).label),
      ]),
      NxFilterGroup(key: 'due', label: 'ครบกำหนด', multi: false, options: const [
        NxFilterOption('overdue', 'เลยกำหนด'),
        NxFilterOption('today', 'วันนี้'),
        NxFilterOption('week', '7 วันข้างหน้า'),
        NxFilterOption('none', 'ไม่กำหนดส่ง'),
      ]),
      if (_epics.isNotEmpty)
        NxFilterGroup(key: 'epic', label: 'Epic', options: [for (final e in _epics) NxFilterOption('${e['id']}', wsTitle(e))]),
      if (_users.isNotEmpty)
        NxFilterGroup(key: 'assignee', label: 'ผู้รับผิดชอบ', options: [
          for (final e in _users.entries)
            if (_tasks.any((t) => '${t['assignee_id']}' == e.key)) NxFilterOption(e.key, e.value),
        ]),
      if (labels.isNotEmpty) NxFilterGroup(key: 'label', label: 'ป้ายกำกับ', options: [for (final l in labels) NxFilterOption(l, l)]),
      const NxFilterGroup(key: 'show', label: 'แสดง', options: [NxFilterOption('children', 'แสดงงานย่อย')]),
    ];
  }

  List<Map<String, dynamic>> get _visibleTasks => _filtered();

  /// [children]: keep sub-tasks / checklist items (the Tree view nests them under their parent).
  /// [anyone]: ignore "ของฉัน" (the weekly board picks the person itself).
  List<Map<String, dynamic>> _filtered({bool children = false, bool anyone = false}) {
    final me = context.read<AppConfig>().session.userId ?? '';
    final showChildren = children || _q.has('show', 'children') || _q.values('type').any((t) => t == 'subtask' || t == 'checklist');
    return nxApplyLocalQuery<Map<String, dynamic>>(
      [
        for (final t in _tasks)
          if (showChildren || (t['type'] != 'subtask' && t['type'] != 'checklist')) t,
      ],
      _q,
      text: (t) => '${wsKey(t)} ${t['title'] ?? ''} ${t['description_preview'] ?? ''}',
      filters: {
        'scope': (t, v) => anyone || !v.contains('mine') || '${t['assignee_id']}' == me,
        'type': (t, v) => v.contains('${t['type'] ?? 'task'}'),
        'priority': (t, v) => v.contains('${t['priority'] ?? 'medium'}'),
        'epic': (t, v) => v.contains('${t['epic_id']}'),
        'assignee': (t, v) => v.contains('${t['assignee_id']}'),
        'label': (t, v) => (t['labels'] is List ? t['labels'] as List : const []).any((l) => v.contains('$l')),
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

  // ── actions
  Future<bool> _move(Map<String, dynamic> item, String statusId, List<String> order) async {
    final api = context.read<AppConfig>().apiClient;
    try {
      if ('${item['status_id']}' != statusId) {
        await api.updateWorkspaceItem(_boardId, 'task', '${item['id']}', {'status_id': int.tryParse(statusId) ?? statusId});
      }
      try {
        await api.reorderBoardTasks(_boardId, order);
      } catch (_) {
        // Order is a nicety (mixed types in a column can be refused); the status stuck.
      }
      final idx = _tasks.indexWhere((t) => '${t['id']}' == '${item['id']}');
      if (idx >= 0) {
        _tasks[idx] = {..._tasks[idx], 'status_id': int.tryParse(statusId) ?? statusId};
        for (var i = 0; i < order.length; i++) {
          final j = _tasks.indexWhere((t) => '${t['id']}' == order[i]);
          if (j >= 0) _tasks[j] = {..._tasks[j], 'sort_order': i};
        }
      }
      return true;
    } catch (e) {
      if (mounted) {
        HapticFeedback.heavyImpact();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('ย้ายไม่สำเร็จ: ${formatApiError(e)}'))));
      }
      return false;
    }
  }

  Future<void> _quickAdd(String statusId, String title) async {
    final config = context.read<AppConfig>();
    try {
      await config.apiClient.createWorkspaceItem(_boardId, 'task', wsQuickAddBody(title: title, statusId: statusId, me: config.session.userId));
      HapticFeedback.lightImpact();
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  /// Weekly board: a card dropped on another day (Start Date, maybe End Date).
  Future<bool> _reschedule(Map<String, dynamic> item, Map<String, dynamic> patch) async {
    final epic = item['_kind'] == 'epic';
    try {
      await context.read<AppConfig>().apiClient.updateWorkspaceItem(_boardId, epic ? 'epic' : 'task', '${item['id']}', patch);
      if (!mounted) return true;
      setState(() {
        final list = epic ? _epics : _tasks;
        final i = list.indexWhere((t) => '${t['id']}' == '${item['id']}');
        if (i >= 0) list[i] = {...list[i], ...patch};
      });
      return true;
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('ย้ายไม่สำเร็จ: ${formatApiError(e)}'))));
      return false;
    }
  }

  /// Weekly board: "+ เพิ่มงาน" under a day → a task starting (and due) that day.
  Future<void> _quickAddOn(DateTime day, String title) async {
    final config = context.read<AppConfig>();
    final status = _statuses.isEmpty ? '' : _statuses.first.id;
    try {
      await config.apiClient.createWorkspaceItem(_boardId, 'task', wsQuickAddBody(title: title, statusId: status, me: config.session.userId, now: day));
      HapticFeedback.lightImpact();
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  Future<void> _open(Map<String, dynamic> item) async {
    await nxOpenDetail<void>(
      context,
      TaskDetailScreen(task: {...item, 'board_id': _boardId, 'board_code': _code, 'board_name': _board['name']}),
    );
    if (mounted) _load();
  }

  Future<void> _create({String kind = 'task'}) async {
    final saved = await nxPush<Map<String, dynamic>>(
      context,
      WorkspaceItemFormScreen(board: _board, statuses: _statuses, epics: _epics, tasks: _tasks, kind: kind, users: _users),
      root: true,
    );
    if (saved != null && mounted) _load();
  }

  /// Long-press on +: choose Task or Epic.
  Future<void> _createChoice() async {
    HapticFeedback.mediumImpact();
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            key: const ValueKey('ws-create-task'),
            leading: const Icon(NxI.checkSquare),
            title: Text(tr('สร้าง Task')),
            onTap: () => Navigator.pop(ctx, 'task'),
          ),
          ListTile(
            key: const ValueKey('ws-create-epic'),
            leading: const Icon(NxI.lightning),
            title: Text(tr('สร้าง Epic')),
            onTap: () => Navigator.pop(ctx, 'epic'),
          ),
        ]),
      ),
    );
    if (kind != null && mounted) _create(kind: kind);
  }

  void _toggle(Map<String, dynamic> item) {
    HapticFeedback.selectionClick();
    final id = '${item['id']}';
    setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));
  }

  /// View menu behind the folded header icon.
  void _pickView() {
    HapticFeedback.selectionClick();
    final cs = Theme.of(context).colorScheme;
    showNxBlurPanel<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final d in _views.visible)
              ListTile(
                leading: Icon(d.icon, color: _view == d.id ? cs.primary : null),
                title: Text(tr(d.label)),
                trailing: _view == d.id ? Icon(NxI.check, color: cs.primary) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  _setView(d.id);
                },
              ),
            ListTile(
              leading: const Icon(NxI.slidersHorizontal),
              title: Text(tr('จัดการแท็บ')),
              onTap: () {
                Navigator.pop(ctx);
                _manageViews();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = '${_board['name'] ?? 'บอร์ด'}';
    final theme = Theme.of(context);
    final tasks = _loading ? const <Map<String, dynamic>>[] : _visibleTasks;
    // Automatic deal codes (D26…) mean nothing to people.
    final showCode = !(_code.isEmpty || RegExp(r'^D\d{8,}$').hasMatch(_code) || _code.toUpperCase() == name.toUpperCase());
    final PreferredSizeWidget header = NxAppHeader(
            title: name,
            // Board picture (cover / icon) like the web's breadcrumb mark.
            subtitleWidget: Row(mainAxisSize: MainAxisSize.min, children: [
              WsBoardMark(key: const ValueKey('ws-board-mark'), board: _board, resolve: context.read<AppConfig>().apiClient.absoluteUrl, size: 16, radius: 4),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  showCode ? _code : tr(wsViewDef(_view).label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ]),
            actions: [
            ],
            menu: [
              NxHeaderMenuItem(label: 'สร้าง Task', icon: NxI.checkSquare, onTap: () => _create()),
              NxHeaderMenuItem(label: 'สร้าง Epic', icon: NxI.lightning, onTap: () => _create(kind: 'epic')),
              NxHeaderMenuItem(label: 'รูปปกและไอคอน', icon: NxI.image, onTap: _editLook),
              NxHeaderMenuItem(label: 'ห้อง Camp ของบอร์ด', icon: NxI.chatsCircle, onTap: () => showBoardCampSheet(context, {..._board, 'code': _code})),
            ],
          );
    final toolbar = NxListToolbar(
      query: _q,
      prefs: _prefs,
      liveSearch: true,
      searchHint: 'ค้นหารหัส / ชื่องาน',
      groups: _groups,
      // Count only while searching / filtering — otherwise it is just noise.
      resultCount: _loading || _q.isEmpty ? null : tasks.length,
      // Folded: the view switch becomes one header icon showing the current view.
      extraActions: [
        NxChromeAction(
          id: 'view',
          icon: wsViewDef(_view).icon,
          tooltip: 'มุมมอง',
          onTap: _pickView,
        ),
      ],
      sorts: const [
        NxSortOption('board', 'ตามลำดับบนบอร์ด'),
        NxSortOption('due', 'ครบกำหนดก่อน'),
        NxSortOption('priority', 'ความสำคัญสูงก่อน'),
        NxSortOption('updated', 'แก้ไขล่าสุด'),
      ],
      onChanged: (q) {
        setState(() => _q = q);
        _prefs.saveQuery(q.copyWith(q: ''));
      },
    );

    final smap = {for (final s in _statuses) s.id: s};
    final epicsShown = [
      for (final e in _epics)
        if (_q.q.isEmpty || '${wsKey(e, boardCode: _code)} ${e['title'] ?? ''}'.toLowerCase().contains(_q.q.toLowerCase())) e,
    ];
    Widget body;
    if (_loading) {
      body = _view == 'kanban' ? const NxSkeletonBoard() : const NxSkeletonList();
    } else if (_error != null && _tasks.isEmpty) {
      body = Center(child: Text(tr(formatApiError(_error!))));
    } else if (_view == 'epic') {
      body = _epicList(theme);
    } else if (_view == 'list') {
      body = _groupedList(theme, tasks);
    } else if (_view == 'summary') {
      body = WsSummaryView(tasks: _tasks, epics: _epics, statuses: _statuses, users: _users, onRefresh: _load, onOpen: _open, boardCode: _code);
    } else if (_view == 'tree') {
      body = WsTreeView(epics: epicsShown, tasks: _filtered(children: true), statuses: smap, users: _users, onOpen: _open, onRefresh: _load, boardCode: _code);
    } else if (_view == 'backlog') {
      body = WsBacklogView(
        tasks: tasks,
        sprints: _sprints,
        statuses: smap,
        users: _users,
        onOpen: _open,
        onMoveToSprint: _moveToSprint,
        onRefresh: _load,
        boardCode: _code,
      );
    } else if (_view == 'calendar') {
      body = WsCalendarView(items: [...epicsShown, ...tasks], statuses: smap, users: _users, onOpen: _open, boardCode: _code, onRefresh: _load);
    } else if (_view == 'timeline') {
      body = WsTimelineView(items: [...epicsShown, ...tasks], statuses: smap, onOpen: _open, boardCode: _code, onRefresh: _load);
    } else if (_view == 'weekly') {
      body = WsWeekBoard(
        items: [...epicsShown, ..._filtered(children: true, anyone: true)],
        onReschedule: _reschedule,
        onOpen: _open,
        me: context.read<AppConfig>().session.userId ?? '',
        prefsKey: '${_viewScope}_board_$_boardId',
        statuses: smap,
        users: _users,
        boardCode: _code,
        onQuickAdd: _quickAddOn,
        onRefresh: _load,
        boardId: _boardId,
      );
    } else {
      body = WsKanban(
        statuses: _statuses,
        items: tasks,
        users: _users,
        epics: {for (final e in _epics) '${e['id']}': e},
        boardCode: _code,
        onOpen: _open,
        onMove: _move,
        onQuickAdd: _quickAdd,
        selected: _selected,
        onToggleSelect: _toggle,
      );
    }

    final scaffold = NxScrollScaffold(
      header: header,
      floatingActionButton: _selected.isEmpty ? NxCreateFab(onPressed: () => _create(), onLongPress: _createChoice) : null,
      body: Column(
        children: [
          toolbar,
          WsViewTabs(
            views: _views.visible,
            value: _view,
            onChanged: _setView,
            onManage: _manageViews,
            leading: [
              // The weekly board has its own person picker.
              if (_view != 'weekly')
              WsToggleChip(
                key: const ValueKey('ws-mine-toggle'),
                label: 'ของฉัน',
                icon: NxI.user,
                on: _q.has('scope', 'mine'),
                onTap: () {
                  final g = _groups.firstWhere((g) => g.key == 'scope');
                  final q = _q.toggle(g, 'mine');
                  setState(() => _q = q);
                  _prefs.saveQuery(q.copyWith(q: ''));
                },
              ),
            ],
          ),
          Expanded(child: body),
        ],
      ),
    );
    if (_selected.isEmpty) return scaffold;
    final picked = [for (final t in _tasks) if (_selected.contains('${t['id']}')) {...t, 'board_code': _code}];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_selected.clear);
      },
      child: Stack(
        children: [
          scaffold,
          Positioned(
            left: 12,
            right: 12,
            bottom: MediaQuery.paddingOf(context).bottom + 12,
            child: WsBulkDock(
              items: picked,
              api: context.read<AppConfig>().apiClient,
              boardId: _boardId,
              boardCode: _code,
              totalCount: tasks.length,
              onSelectAll: () => setState(() => _selected.addAll([for (final t in tasks) '${t['id']}'])),
              onClear: () => setState(_selected.clear),
              onChanged: () async {
                await _load();
                if (mounted) setState(() => _selected.removeWhere((id) => !_tasks.any((t) => '${t['id']}' == id)));
              },
              statuses: _statuses,
              users: _users,
              epics: _epics,
              parentOptions: [for (final t in _tasks) if (!['subtask', 'checklist'].contains(wsType(t))) {...t, 'board_code': _code}],
            ),
          ),
        ],
      ),
    );
  }

  Widget _groupedList(ThemeData theme, List<Map<String, dynamic>> tasks) {
    return NxRefresh(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
        children: [
          for (final s in _statuses)
            _StatusSection(
              status: s,
              items: [for (final t in tasks) if ('${t['status_id']}' == s.id) t],
              builder: (t) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: GestureDetector(
                  onLongPress: () => _toggle(t),
                  child: WsTaskCard(
                    item: t,
                    statusColor: s.color,
                    users: _users,
                    epic: _epics.where((e) => '${e['id']}' == '${t['epic_id']}').firstOrNull,
                    boardCode: _code,
                    selected: _selected.contains('${t['id']}'),
                    onTap: () => _selected.isNotEmpty ? _toggle(t) : _open(t),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _epicList(ThemeData theme) {
    final cs = theme.colorScheme;
    final doneIds = {for (final s in _statuses) if (s.isDone) s.id};
    if (_epics.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(NxI.lightning, size: 44, color: cs.onSurfaceVariant),
            const SizedBox(height: 8),
            Text(tr('ยังไม่มี Epic')),
            TextButton.icon(onPressed: () => _create(kind: 'epic'), icon: const Icon(NxI.plus), label: Text(tr('สร้าง Epic'))),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: [
        for (final e in _epics)
          () {
            final children = [for (final t in _tasks) if ('${t['epic_id']}' == '${e['id']}') t];
            final done = children.where((t) => doneIds.contains('${t['status_id']}') || '${t['is_completed']}' == '1').length;
            final spent = children.fold<int>(0, (a, t) => a + (wsInt(t['time_spent_minutes']) ?? 0));
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => _open(e),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        const Icon(NxI.lightning, size: 16, color: Color(0xFF8B5CF6)),
                        const SizedBox(width: 6),
                        Text(wsKey(e, boardCode: _code), style: theme.textTheme.labelSmall),
                        const Spacer(),
                        Text(tr('$done/${children.length} งาน'), style: theme.textTheme.labelMedium),
                      ]),
                      const SizedBox(height: 4),
                      Text(wsTitle(e), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: children.isEmpty ? 0 : done / children.length,
                          minHeight: 6,
                          color: const Color(0xFF8B5CF6),
                          backgroundColor: cs.surfaceContainerHighest,
                        ),
                      ),
                      if (spent > 0) ...[
                        const SizedBox(height: 6),
                        Text(tr('ลงเวลาแล้ว ${formatMinutes(spent)}'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }(),
      ],
    );
  }
}

class _StatusSection extends StatefulWidget {
  const _StatusSection({required this.status, required this.items, required this.builder});
  final WsStatus status;
  final List<Map<String, dynamic>> items;
  final Widget Function(Map<String, dynamic>) builder;

  @override
  State<_StatusSection> createState() => _StatusSectionState();
}

class _StatusSectionState extends State<_StatusSection> {
  bool _open = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = widget.status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              AnimatedRotation(
                turns: _open ? 0 : -0.25,
                duration: const Duration(milliseconds: 180),
                child: const Icon(NxI.caretDown, size: 18),
              ),
              const SizedBox(width: 6),
              Container(width: 10, height: 10, decoration: BoxDecoration(color: s.color, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Text(s.label, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(width: 6),
              Text('${widget.items.length}', style: theme.textTheme.labelMedium?.copyWith(color: s.color)),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: _open ? Column(children: [for (final t in widget.items) widget.builder(t)]) : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
