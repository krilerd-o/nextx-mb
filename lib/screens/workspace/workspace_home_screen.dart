import '../../core/nx_number.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:convert';

import '../../core/app_config.dart';
import '../../core/board_branding.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../core/workspace_models.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_overlay_panel.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_refresh_bar.dart';
import '../../core/nx_swr_cache.dart';
import 'board_camp_sheet.dart';
import 'task_detail_screen.dart';
import 'workspace_board_screen.dart';
import 'workspace_trash_screen.dart';
import 'ws_all_space_tab.dart';
import 'ws_board_look_sheet.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_list_toolbar.dart';

/// Which of my open items to show at the top.
enum WsMyScope { today, overdue, week, all }

/// Filters my open items by due date (Thai calendar days).
List<Map<String, dynamic>> wsMyWork(List<Map<String, dynamic>> items, WsMyScope scope) {
  final out = [
    for (final it in items)
      if (switch (scope) {
        WsMyScope.overdue => (wsDueIn(it['due_date']) ?? 1) < 0,
        WsMyScope.today => wsDueIn(it['due_date']) == 0,
        WsMyScope.week => (wsDueIn(it['due_date']) ?? 99) <= 7,
        WsMyScope.all => true,
      })
        it,
  ];
  out.sort((a, b) => (wsDueIn(a['due_date']) ?? 9999).compareTo(wsDueIn(b['due_date']) ?? 9999));
  return out;
}

/// Workspace home in three tabs:
/// ① ของฉัน — my open work (overdue / today / week), pinned and recently opened boards;
/// ② พื้นที่ทั้งหมด — every board with its cover / icon, progress and members, as cards or a
///   list; active / pinned / archived; sort; pin, archive, duplicate from the menu;
/// ③ All Space — work from every board together (list / by status / calendar / timeline).
class WorkspaceHomeScreen extends StatefulWidget {
  const WorkspaceHomeScreen({super.key});

  @override
  State<WorkspaceHomeScreen> createState() => _WorkspaceHomeScreenState();
}

/// Last load ([NxSwrCache], per server + user + Space), so coming back shows
/// it at once and refreshes underneath (never another Space's boards).
final _boardsKey = NxSwrCache.key('/api/boards');
final _mineKey = NxSwrCache.key('/api/workspace/items', query: const {'mine': 1});

class _WorkspaceHomeScreenState extends State<WorkspaceHomeScreen> {
  List<Map<String, dynamic>>? _boards = NxSwrCache.instance.peek<List<Map<String, dynamic>>>(_boardsKey);
  List<Map<String, dynamic>>? _mine = NxSwrCache.instance.peek<List<Map<String, dynamic>>>(_mineKey);

  /// Showing the last copy while it reloads.
  bool _refreshing = false;
  String? _error;
  WsMyScope _scope = WsMyScope.today;
  bool _expanded = false;
  NxListQuery _query = const NxListQuery();

  /// My-work box starts folded (remembered per device).
  bool _myOpen = false;
  static const _kMyOpen = 'ws_home_mywork_open';

  /// Selected tab: mine | all | items (remembered).
  String _tab = 'mine';
  static const _kTab = 'ws_home_tab';

  /// Board list: active | pinned | archived; sort recent | name | tasks; grid or list.
  String _boardFilter = 'active';
  String _sort = 'recent';
  bool _grid = true;
  static const _kSort = 'ws_home_sort';
  static const _kGrid = 'ws_home_grid';

  /// Pinned board ids — stored on the server (`/api/me/board-favorites`, shared with the web).
  /// The phone keeps a copy per server + user + business for instant display.
  List<String> _pins = [];
  String get _pinKey => 'ws_board_pins_${context.read<AppConfig>().businessScope}';
  /// Older app versions kept pins per server + user only (not per business) — moved to the server once.
  String get _legacyPinKey => 'ws_board_pins_${context.read<AppConfig>().prefsScope}';
  String get _pinMigratedKey => 'ws_board_pins_server_${context.read<AppConfig>().businessScope}';
  String? get _businessId => context.read<AppConfig>().session.businessId;

  /// Recently opened board ids, newest first (`/api/me/recent-boards`, shared with the web).
  List<String> _recent = [];

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    try {
      final p = await SharedPreferences.getInstance();
      final v = p.getBool(_kMyOpen);
      final pins = p.getString(_pinKey) ?? p.getString(_legacyPinKey);
      if (!mounted) return;
      setState(() {
        if (v != null) _myOpen = v;
        final t = p.getString(_kTab);
        if (t == 'mine' || t == 'all' || t == 'items') _tab = t!;
        final so = p.getString(_kSort);
        if (so == 'recent' || so == 'name' || so == 'tasks') _sort = so!;
        _grid = p.getBool(_kGrid) ?? true;
        if (pins != null) _pins = [for (final x in (jsonDecode(pins) as List)) '$x'];
      });
    } catch (_) {}
  }

  void _toggleMy() {
    HapticFeedback.selectionClick();
    setState(() => _myOpen = !_myOpen);
    SharedPreferences.getInstance().then((p) => p.setBool(_kMyOpen, _myOpen)).catchError((_) => false);
  }


  ApiClient get _api => context.read<AppConfig>().apiClient;

  void _savePref(void Function(SharedPreferences p) f) {
    SharedPreferences.getInstance().then(f).catchError((_) {});
  }

  void _setTab(String t) {
    if (t == _tab) return;
    HapticFeedback.selectionClick();
    setState(() => _tab = t);
    _savePref((p) => p.setString(_kTab, t));
  }

  /// New order of the visible pins → saved pin list (pins of boards not loaded keep their place at the end).
  void _reorderPins(List<Map<String, dynamic>> shown, int from, int to) {
    HapticFeedback.selectionClick();
    final ids = [for (final b in shown) '${b['id']}'];
    ids.insert(to, ids.removeAt(from));
    final rest = [for (final id in _pins) if (!ids.contains(id)) id];
    setState(() => _pins = [...ids, ...rest]);
    _savePinsLocal();
    _api
        .reorderBoardFavorites([..._pins], businessId: _businessId)
        .then(_applyServerPins)
        .catchError((_) => _syncPins());
  }

  void _savePinsLocal() {
    final key = _pinKey;
    final pins = [..._pins];
    _savePref((p) => p.setString(key, jsonEncode(pins)));
  }

  void _applyServerPins(List<String> ids) {
    if (!mounted) return;
    setState(() => _pins = ids);
    _savePinsLocal();
  }

  /// Load pins from the server; the first time, move the pins saved on this phone up (union).
  Future<void> _syncPins() async {
    final businessId = _businessId;
    final migratedKey = _pinMigratedKey;
    try {
      final p = await SharedPreferences.getInstance();
      final migrated = p.getBool(migratedKey) ?? false;
      final local = [..._pins];
      final ids = !migrated && local.isNotEmpty
          ? await _api.mergeBoardFavorites(local, businessId: businessId)
          : await _api.getBoardFavorites(businessId: businessId);
      await p.setBool(migratedKey, true);
      _applyServerPins(ids);
    } catch (_) {
      // Older server or offline: keep the pins on screen.
    }
  }

  void _togglePin(Map<String, dynamic> b) {
    final id = '${b['id']}';
    HapticFeedback.selectionClick();
    final pinning = !_pins.contains(id);
    setState(() => pinning ? _pins.insert(0, id) : _pins.remove(id));
    _savePinsLocal();
    (pinning ? _api.addBoardFavorite(id, businessId: _businessId) : _api.removeBoardFavorite(id, businessId: _businessId))
        .then(_applyServerPins)
        .catchError((_) => _syncPins());
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(pinning ? 'ปักหมุดบอร์ดแล้ว' : 'เลิกปักหมุดแล้ว')), duration: const Duration(seconds: 2)));
  }

  Future<void> _setArchived(Map<String, dynamic> b, bool archived) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _api.setBoardArchived('${b['id']}', archived);
      HapticFeedback.mediumImpact();
      messenger.showSnackBar(SnackBar(content: Text(tr(archived ? 'เก็บบอร์ดถาวรแล้ว' : 'นำบอร์ดกลับมาใช้งานแล้ว'))));
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  Future<void> _editLook(Map<String, dynamic> b) async {
    final next = await showWsBoardLookSheet(context, api: _api, board: b);
    if (next == null || !mounted) return;
    // Show the new look at once, then reload.
    setState(() => _boards = [for (final x in _boards ?? const <Map<String, dynamic>>[]) '${x['id']}' == '${b['id']}' ? {...x, ...next} : x]);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('บันทึกรูปปกและไอคอนแล้ว'))));
    _load();
  }

  static bool _isArchived(Map<String, dynamic> b) => b['archived'] == true || '${b['archived']}' == '1' || '${b['archived']}' == 'true';

  @override
  void initState() {
    super.initState();
    _loadPrefs().then((_) {
      if (mounted) _syncPins();
    });
    _load();
  }

  Future<void> _load() async {
    final me = context.read<AppConfig>().session.userId;
    if (_boards != null) setState(() => _refreshing = true);
    if (_boards != null) _syncPins();
    // Recently opened boards (optional; older servers have no such route).
    _api
        .getRecentBoards(businessId: context.read<AppConfig>().session.businessId)
        .then((r) {
          if (mounted) setState(() => _recent = [for (final x in r) '${x['board_id']}']);
        })
        .catchError((_) {});
    try {
      final r = await Future.wait([
        _api.getBoards(),
        if (me != null)
          _api.getWorkspaceItems(assigneeId: me, excludeDone: true, limit: 200).catchError((_) => <Map<String, dynamic>>[]),
      ]);

      if (!mounted) return;
      setState(() {
        _boards = r[0];
        for (final b in r[0]) {
          wsRememberBoard(b);
        }
        _mine = r.length > 1 ? r[1] : const [];
        _error = null;
        _refreshing = false;
      });
      NxSwrCache.instance.put(_boardsKey, _boards);
      NxSwrCache.instance.put(_mineKey, _mine);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = formatApiError(e);
          _refreshing = false;
        });
      }
    }
  }

  Future<void> _openBoard(Map<String, dynamic> b) async {
    await nxPush<void>(context, WorkspaceBoardScreen(board: b));
    if (mounted) _load();
  }

  Future<void> _openItem(Map<String, dynamic> it) async {
    await nxOpenDetail<void>(
      context,
      TaskDetailScreen(task: {...it, if (it['item_type'] == 'epic') '_kind': 'epic'}),
    );
    if (mounted) _load();
  }

  Future<void> _duplicateBoard(Map<String, dynamic> b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ทำซ้ำบอร์ด?')),
        content: Text(tr('สร้างบอร์ดใหม่จาก "${b['name']}" พร้อมสถานะและงานทั้งหมด')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ทำซ้ำ'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final nb = await _api.duplicateBoard('${b['id']}');
      HapticFeedback.mediumImpact();
      messenger.showSnackBar(SnackBar(content: Text(tr('ทำซ้ำบอร์ดแล้ว'))));
      await _load();
      final id = '${nb['id'] ?? nb['board_id'] ?? ''}';
      final row = _boards?.where((x) => '${x['id']}' == id).firstOrNull;
      if (row != null && mounted) _openBoard(row);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  void _boardMenu(Map<String, dynamic> b) {
    HapticFeedback.selectionClick();
    showNxBlurPanel<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(NxI.kanban),
              title: Text(tr('เปิดบอร์ด')),
              onTap: () {
                Navigator.pop(ctx);
                _openBoard(b);
              },
            ),
            ListTile(
              key: const ValueKey('ws-board-pin'),
              leading: Icon(_pins.contains('${b['id']}') ? NxI.pushPinSlash : NxI.pushPin),
              title: Text(tr(_pins.contains('${b['id']}') ? 'เลิกปักหมุด' : 'ปักหมุด')),
              onTap: () {
                Navigator.pop(ctx);
                _togglePin(b);
              },
            ),
            ListTile(
              key: const ValueKey('ws-board-look'),
              leading: const Icon(NxI.image),
              title: Text(tr('รูปปกและไอคอน')),
              onTap: () {
                Navigator.pop(ctx);
                _editLook(b);
              },
            ),
            ListTile(
              key: const ValueKey('ws-board-archive'),
              leading: Icon(_isArchived(b) ? NxI.arrowCounterClockwise : NxI.archive),
              title: Text(tr(_isArchived(b) ? 'นำกลับมาใช้งาน' : 'เก็บถาวร')),
              onTap: () {
                Navigator.pop(ctx);
                _setArchived(b, !_isArchived(b));
              },
            ),
            ListTile(
              key: const ValueKey('ws-board-camp'),
              leading: const Icon(NxI.chatsCircle),
              title: Text(tr('ห้อง Camp ของบอร์ด')),
              subtitle: Text(tr('สร้างหรือเปิดห้องตามรหัสบอร์ด')),
              onTap: () {
                Navigator.pop(ctx);
                showBoardCampSheet(context, b);
              },
            ),
            ListTile(
              leading: const Icon(NxI.copySimple),
              title: Text(tr('ทำซ้ำบอร์ด')),
              onTap: () {
                Navigator.pop(ctx);
                _duplicateBoard(b);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _buildPage(context);


  Widget _buildPage(BuildContext context) {
    final boards = _boards;
    Widget body;
    if (_tab == 'items') {
      body = WsAllSpaceTab(key: const ValueKey('ws-tab-items-body'), boards: boards ?? const [], onChanged: _load);
    } else {
      body = Column(children: [
        if (_tab == 'all')
          NxListToolbar(
            key: const ValueKey('ws-board-toolbar'),
            query: _query,
            liveSearch: true,
            allowSavedViews: false,
            searchHint: 'ค้นหาบอร์ด',
            onChanged: (q) => setState(() => _query = q),
          ),
        NxRefreshBar(visible: _refreshing),
        Expanded(
          child: NxRefresh(
            onRefresh: _load,
            child: boards == null && _error == null
                ? const _WsHomeSkeleton()
                : _tab == 'all'
                    ? _allBoards(context)
                    : _mineTab(context),
          ),
        ),
      ]);
    }
    return NxScrollScaffold(
      header: NxAppHeader(
        title: 'Workspace',
        // Rarely used — behind ⋯ so the header stays calm.
        menu: [
          NxHeaderMenuItem(
            label: 'ถังขยะ',
            icon: NxI.trash,
            onTap: () async {
              await nxPush<void>(context, const WorkspaceTrashScreen());
              if (mounted) _load();
            },
          ),
        ],
      ),
      body: Column(children: [
        _tabs(context),
        Expanded(child: body),
      ]),
    );
  }

  /// Top tabs: ของฉัน / บอร์ด / งานทุกบอร์ด (All Space) — short labels, no counts, so they
  /// never squeeze (counts live inside each tab).
  Widget _tabs(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const tabs = [
      ('mine', 'ของฉัน', NxI.user),
      ('all', 'บอร์ด', NxI.squaresFour),
      ('items', 'งานทุกบอร์ด', NxI.rows),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Container(
        height: 44,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: cs.onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(children: [
          for (final (id, label, icon) in tabs)
            Expanded(
              child: Semantics(
                button: true,
                selected: _tab == id,
                child: GestureDetector(
                  key: ValueKey('ws-home-tab-$id'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _setTab(id),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: _tab == id ? cs.surface : Colors.transparent,
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: _tab == id ? [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 8, offset: const Offset(0, 2))] : null,
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(icon, size: 16, color: _tab == id ? cs.primary : cs.onSurfaceVariant),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          tr(label),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.1),
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: _tab == id ? FontWeight.w800 : FontWeight.w600,
                            color: _tab == id ? cs.onSurface : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Map<String, Map<String, dynamic>> get _boardById => {for (final b in _boards ?? const <Map<String, dynamic>>[]) '${b['id']}': b};

  /// Tab ①: my work, then pinned boards and recently opened ones.
  Widget _mineTab(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final byId = _boardById;
    final pinned = [for (final id in _pins) if (byId[id] != null) byId[id]!];
    final recent = [for (final id in _recent) if (byId[id] != null && !_pins.contains(id)) byId[id]!].take(6).toList();
    Widget heading(String text, IconData icon, {String? trailing}) => Padding(
          padding: const EdgeInsets.fromLTRB(2, 18, 2, 8),
          child: Row(children: [
            Icon(icon, size: 18, color: cs.primary),
            const SizedBox(width: 6),
            Expanded(child: Text(tr(text), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
            if (trailing != null) Text(trailing, style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        );
    return ListView(
      key: const ValueKey('ws-tab-mine'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        if (_error != null && _boards == null)
          Padding(padding: const EdgeInsets.all(24), child: Text(tr(_error!), textAlign: TextAlign.center)),
        if (_mine != null) _myWork(context),
        heading('ปักหมุด', NxI.pushPin, trailing: pinned.length > 1 ? tr('กดค้างเพื่อเรียง') : null),
        if (pinned.isEmpty)
          Container(
            key: const ValueKey('ws-pins-empty'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)),
            ),
            child: Row(children: [
              Icon(NxI.pushPin, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(child: Text(tr('กดค้างที่บอร์ดในแท็บ "พื้นที่ทั้งหมด" แล้วเลือกปักหมุด เพื่อให้เปิดได้เร็วจากตรงนี้'), style: theme.textTheme.bodySmall)),
            ]),
          )
        else
          SizedBox(
            // Picture + name + count; the text part grows with the user's text size.
            height: _pinSide + 14 + 44 * MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6).scale(1),
            // Hold and drag to reorder (like the web's pin handle); the order is remembered.
            child: ReorderableListView(
              key: const ValueKey('ws-pins'),
              scrollDirection: Axis.horizontal,
              buildDefaultDragHandles: true,
              proxyDecorator: (child, _, anim) => AnimatedBuilder(
                animation: anim,
                builder: (_, c) => Transform.scale(scale: 1 + 0.05 * Curves.easeOut.transform(anim.value), child: Material(type: MaterialType.transparency, child: c)),
                child: child,
              ),
              onReorderItem: (from, to) => _reorderPins(pinned, from, to),
              children: [for (final b in pinned) KeyedSubtree(key: ValueKey('ws-pin-slot-${b['id']}'), child: _pinCard(context, b))],
            ),
          ),
        if (recent.isNotEmpty) ...[
          heading('เปิดล่าสุด', NxI.clock),
          for (final b in recent) _boardCard(context, b),
        ],
        if (pinned.isEmpty && recent.isEmpty && (_boards?.isNotEmpty ?? false)) ...[
          heading('บอร์ด', NxI.kanban, trailing: '${_boards!.where((b) => !_isArchived(b)).length}'),
          for (final b in _boards!.where((b) => !_isArchived(b)).take(5)) _boardCard(context, b),
          TextButton(onPressed: () => _setTab('all'), child: Text(tr('ดูบอร์ดทั้งหมด'))),
        ],
      ],
    );
  }

  static const double _pinSide = 104;

  /// Pinned board: a square picture, the name and done/total under it.
  Widget _pinCard(BuildContext context, Map<String, dynamic> b) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final total = wsInt(b['task_count']) ?? 0;
    final done = wsInt(b['done_count']) ?? 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 2, 12, 4),
      child: WsPressScale(
        child: SizedBox(
          width: _pinSide,
          child: GestureDetector(
            key: ValueKey('ws-pin-${b['id']}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _openBoard(b),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: _pinSide,
                height: _pinSide,
                decoration: _cardDeco(cs, dark, 22),
                clipBehavior: Clip.antiAlias,
                child: WsBoardVisual(board: b, resolve: _api.absoluteUrl),
              ),
              const SizedBox(height: 6),
              Text('${b['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800)),
              Text('${nxInt(done)}/${nxInt(total)} ${tr('งาน')}', maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        ),
      ),
    );
  }

  static const _sortLabels = {'recent': 'แก้ไขล่าสุด', 'name': 'ชื่อ', 'tasks': 'จำนวนงาน'};

  void _pickSort() {
    HapticFeedback.selectionClick();
    final cs = Theme.of(context).colorScheme;
    showNxBlurPanel<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final e in _sortLabels.entries)
            ListTile(
              key: ValueKey('ws-sort-${e.key}'),
              title: Text(tr(e.value)),
              trailing: _sort == e.key ? Icon(NxI.check, color: cs.primary) : null,
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _sort = e.key);
                _savePref((p) => p.setString(_kSort, e.key));
              },
            ),
        ]),
      ),
    );
  }

  /// Tab ②: every board — active / pinned / archived, sorted, as cards or a list.
  Widget _allBoards(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final boards = _boards ?? const <Map<String, dynamic>>[];
    // Search board name, code and description (case-insensitive, any word order).
    final words = _query.q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    bool match(Map<String, dynamic> b) => words.isEmpty || words.every('${b['name'] ?? ''} ${b['code'] ?? ''} ${b['description'] ?? ''}'.toLowerCase().contains);
    final counts = {
      'active': boards.where((b) => !_isArchived(b)).length,
      'archived': boards.where(_isArchived).length,
    };
    final shown = [
      for (final b in boards)
        if (match(b) &&
            switch (_boardFilter) {
              'archived' => _isArchived(b),
              _ => !_isArchived(b),
            })
          b,
    ];
    int pinRank(Map<String, dynamic> b) {
      final i = _pins.indexOf('${b['id']}');
      return i < 0 ? 1 << 20 : i;
    }

    shown.sort((a, b) {
      // Pinned first (in pin order), then the chosen sort — like the web's board hub.
      final p = pinRank(a).compareTo(pinRank(b));
      if (p != 0) return p;
      return switch (_sort) {
        'name' => '${a['name'] ?? ''}'.toLowerCase().compareTo('${b['name'] ?? ''}'.toLowerCase()),
        'tasks' => (wsInt(b['task_count']) ?? 0).compareTo(wsInt(a['task_count']) ?? 0),
        _ => '${b['updated_at'] ?? ''}'.compareTo('${a['updated_at'] ?? ''}'),
      };
    });
    const filterLabels = {'active': 'ใช้งาน', 'archived': 'เก็บถาวร'};
    const sortLabels = _sortLabels;
    return ListView(
      key: const ValueKey('ws-tab-all'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        // One quiet row: status pills on the left, sort + cards/list on the right.
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
            for (final f in const ['active', 'archived'])
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: InkWell(
                  key: ValueKey('ws-boards-$f'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _boardFilter = f);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: _boardFilter == f ? cs.onSurface : Colors.transparent,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      counts[f]! > 0 || f == 'active' ? '${tr(filterLabels[f]!)} ${counts[f]}' : tr(filterLabels[f]!),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: _boardFilter == f ? cs.surface : cs.onSurfaceVariant,
                        fontWeight: _boardFilter == f ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
                ]),
              ),
            ),
            IconButton(
              key: const ValueKey('ws-boards-sort'),
              tooltip: '${tr('เรียงตาม')}: ${tr(sortLabels[_sort]!)}',
              visualDensity: VisualDensity.compact,
              icon: Icon(NxI.sortAscending, size: 20, color: _sort == 'recent' ? cs.onSurfaceVariant : cs.primary),
              onPressed: _pickSort,
            ),
            IconButton(
              key: const ValueKey('ws-boards-layout'),
              tooltip: tr(_grid ? 'แสดงเป็นรายการ' : 'แสดงเป็นการ์ด'),
              visualDensity: VisualDensity.compact,
              icon: Icon(_grid ? NxI.rows : NxI.squaresFour, size: 20, color: cs.onSurfaceVariant),
              onPressed: () {
                HapticFeedback.selectionClick();
                setState(() => _grid = !_grid);
                _savePref((p) => p.setBool(_kGrid, _grid));
              },
            ),
          ]),
        ),
        if (_error != null && _boards == null)
          Padding(padding: const EdgeInsets.all(24), child: Text(tr(_error!), textAlign: TextAlign.center)),
        if (_boards != null && boards.isEmpty)
          Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(tr('ยังไม่มีบอร์ด')))),
        if (boards.isNotEmpty && shown.isEmpty)
          Padding(
            key: const ValueKey('ws-board-none'),
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                words.isEmpty ? tr('ไม่มีบอร์ดในหมวดนี้') : '${tr('ไม่พบบอร์ดที่ตรงกับ')} "${_query.q}"',
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          ),
        if (_grid && shown.isNotEmpty)
          LayoutBuilder(builder: (context, c) {
            final cols = c.maxWidth >= 720 ? 4 : c.maxWidth >= 520 ? 3 : 2;
            const gap = 12.0;
            final side = (c.maxWidth - gap * (cols - 1)) / cols;
            // Square picture + a fixed info block (name, counts, progress).
            final info = 70 * MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3).scale(1);
            return GridView(
              key: const ValueKey('ws-board-grid'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: gap, crossAxisSpacing: gap, mainAxisExtent: side + info),
              children: [for (final b in shown) _gridCard(context, b)],
            );
          })
        else
          for (final b in shown) _boardCard(context, b),
      ],
    );
  }

  /// Member photos of a board (`members_preview` up to 4) as overlapping avatars.
  Widget _members(BuildContext context, Map<String, dynamic> b, {double size = 22, int max = 4}) {
    final cs = Theme.of(context).colorScheme;
    final list = b['members_preview'] is List ? [for (final m in b['members_preview'] as List) if (m is Map) Map<String, dynamic>.from(m)] : const <Map<String, dynamic>>[];
    if (list.isEmpty) return const SizedBox.shrink();
    nxRememberUserPhotos(list, _api.absoluteUrl);
    final total = wsInt(b['member_count']) ?? list.length;
    final shown = list.take(max).toList();
    return SizedBox(
      height: size,
      width: size + (shown.length - 1) * size * 0.62 + (total > shown.length ? size * 0.9 : 0),
      child: Stack(children: [
        for (var i = 0; i < shown.length; i++)
          Positioned(
            left: i * size * 0.62,
            child: Container(
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 1.5)),
              child: NxAvatar(
                label: [shown[i]['first_name'], shown[i]['last_name']].where((e) => e != null && '$e'.isNotEmpty).join(' ').trim().isEmpty
                    ? '${shown[i]['user_name'] ?? '?'}'
                    : [shown[i]['first_name'], shown[i]['last_name']].where((e) => e != null && '$e'.isNotEmpty).join(' '),
                size: size - 3,
                imageUrl: nxUserPhotos['${shown[i]['id']}'],
              ),
            ),
          ),
        if (total > shown.length)
          Positioned(
            left: shown.length * size * 0.62 + 2,
            top: 0,
            bottom: 0,
            child: Center(child: Text('+${total - shown.length}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant))),
          ),
      ]),
    );
  }

  /// Card shadow: soft in light mode, a hairline border in dark mode.
  BoxDecoration _cardDeco(ColorScheme cs, bool dark, double r) => BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(r),
        border: dark ? Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)) : null,
        boxShadow: dark
            ? null
            : [
                BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 14, offset: const Offset(0, 4)),
                BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 2, offset: const Offset(0, 1)),
              ],
      );

  /// Grid card: ONE square picture (cover → icon → letter), then the name with ⋯,
  /// done/total + members, and a thin progress line. Only a small pin mark sits on the picture.
  Widget _gridCard(BuildContext context, Map<String, dynamic> b) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final total = wsInt(b['task_count']) ?? 0;
    final done = wsInt(b['done_count']) ?? 0;
    final color = boardColor(b['color'], cs.primary);
    final pinned = _pins.contains('${b['id']}');
    return WsPressScale(
      child: Container(
        decoration: _cardDeco(cs, dark, 22),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey('ws-board-${b['id']}'),
            onTap: () => _openBoard(b),
            onLongPress: () => _boardMenu(b),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              AspectRatio(
                aspectRatio: 1,
                child: Stack(fit: StackFit.expand, children: [
                  WsBoardVisual(board: b, resolve: _api.absoluteUrl),
                  if (pinned)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        key: ValueKey('ws-board-pinned-${b['id']}'),
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFBBF24),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: const Icon(NxI.pushPin, size: 11, color: Color(0xFF451A03)),
                      ),
                    ),
                ]),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 2, 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Row(children: [
                      Expanded(
                        child: Text(
                          '${b['name'] ?? tr('บอร์ด')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.1),
                        ),
                      ),
                      Builder(
                        builder: (bc) => SizedBox(
                          width: 32,
                          height: 28,
                          child: IconButton(
                            key: ValueKey('ws-board-more-${b['id']}'),
                            tooltip: tr('เพิ่มเติม'),
                            padding: EdgeInsets.zero,
                            iconSize: 18,
                            icon: Icon(NxI.dotsThreeVertical, color: cs.onSurfaceVariant),
                            onPressed: NxTapTracker.from(bc, () => _boardMenu(b)),
                          ),
                        ),
                      ),
                    ]),
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Row(children: [
                        Expanded(
                          child: Text(
                            '${nxInt(done)}/${nxInt(total)} ${tr('งาน')}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                        _members(context, b, size: 18, max: 3),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(value: total == 0 ? 0 : done / total, minHeight: 4, color: color, backgroundColor: color.withValues(alpha: 0.12)),
                      ),
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _myWork(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final all = _mine!;
    final counts = {for (final s in WsMyScope.values) s: wsMyWork(all, s).length};
    final list = wsMyWork(all, _scope);
    final shown = _expanded ? list : list.take(6).toList();
    const labels = {WsMyScope.overdue: 'เลยกำหนด', WsMyScope.today: 'วันนี้', WsMyScope.week: 'สัปดาห์นี้', WsMyScope.all: 'ทั้งหมด'};
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [cs.primary.withValues(alpha: 0.12), cs.tertiary.withValues(alpha: 0.06)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const ValueKey('ws-my-toggle'),
            borderRadius: BorderRadius.circular(12),
            onTap: _toggleMy,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Icon(NxI.user, size: 18, color: cs.primary),
                const SizedBox(width: 6),
                Expanded(child: Text(tr('งานของฉัน'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
                Text('${tr('วันนี้')} ${nxInt(counts[WsMyScope.today])} · ${tr('ค้าง')} ${nxInt(all.length)}', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(width: 4),
                AnimatedRotation(
                  turns: _myOpen ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(NxI.caretDown, size: 18, color: cs.onSurfaceVariant),
                ),
              ]),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !_myOpen
                ? const SizedBox(width: double.infinity)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final s in WsMyScope.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('${tr(labels[s]!)} ${counts[s]}'),
                    selected: _scope == s,
                    selectedColor: s == WsMyScope.overdue && counts[s]! > 0 ? cs.errorContainer : null,
                    onSelected: (_) => setState(() {
                      _scope = s;
                      _expanded = false;
                    }),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 6),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(child: Text(tr('ไม่มีงานในช่วงนี้ 🎉'), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant))),
            ),
          for (final it in shown) _myRow(context, it),
          if (list.length > shown.length)
            TextButton(onPressed: () => setState(() => _expanded = true), child: Text('${tr('ดูทั้งหมด')} ${nxInt(list.length)} ${tr('งาน')}')),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _myRow(BuildContext context, Map<String, dynamic> it) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final type = wsTypeStyle(it['item_type'] == 'epic' ? 'epic' : '${it['type'] ?? 'task'}');
    final due = wsDueIn(it['due_date']);
    final p = wsPriorityStyle('${it['priority'] ?? 'medium'}');
    final status = '${(L10n.isEn ? it['status_label_en'] : it['status_label_th']) ?? it['status_name'] ?? ''}';
    return InkWell(
      onTap: () => _openItem(it),
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(type.icon, size: 18, color: type.color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(wsTitle(it), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  Text(
                    [wsKey(it), if (it['board_name'] != null) '${it['board_name']}', if (status.isNotEmpty) status].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Icon(p.icon, size: 16, color: p.color),
            if (due != null) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: (due < 0 ? cs.error : due == 0 ? const Color(0xFFF59E0B) : cs.primary).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  due < 0 ? tr('เลย ${-due} วัน') : due == 0 ? tr('วันนี้') : wsShortDate(it['due_date']),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: due < 0 ? cs.error : due == 0 ? const Color(0xFFB45309) : cs.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// List row: one square picture, name, code · tasks · members, progress line.
  Widget _boardCard(BuildContext context, Map<String, dynamic> b) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final total = wsInt(b['task_count']) ?? 0;
    final done = wsInt(b['done_count']) ?? 0;
    final color = boardColor(b['color'], cs.primary);
    final members = wsInt(b['member_count']) ?? 0;
    final pinned = _pins.contains('${b['id']}');
    final code = '${b['code'] ?? ''}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: WsPressScale(
        child: Container(
          decoration: _cardDeco(cs, dark, 20),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey('ws-board-${b['id']}'),
              onTap: () => _openBoard(b),
              onLongPress: () => _boardMenu(b), // long-press: anchored at the finger
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(width: 56, height: 56, child: WsBoardVisual(board: b, resolve: _api.absoluteUrl)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Flexible(
                          child: Text('${b['name'] ?? tr('บอร์ด')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                        ),
                        if (pinned) ...[const SizedBox(width: 4), const Icon(NxI.pushPin, size: 14, color: Color(0xFFF59E0B))],
                      ]),
                      const SizedBox(height: 2),
                      Text(
                        [
                          // Automatic deal codes (D26…) say nothing to people — hide them.
                          if (code.isNotEmpty && !RegExp(r'^D\d{8,}$').hasMatch(code) && code.toUpperCase() != '${b['name'] ?? ''}'.toUpperCase()) code,
                          '${nxInt(done)}/${nxInt(total)} ${tr('งาน')}',
                          if (members > 0) '${nxInt(members)} ${tr('สมาชิก')}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(value: total == 0 ? 0 : done / total, minHeight: 4, color: color, backgroundColor: color.withValues(alpha: 0.12)),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 6),
                  _members(context, b),
                  Builder(
                    builder: (bc) => IconButton(
                      tooltip: tr('เพิ่มเติม'),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(NxI.dotsThreeVertical, size: 18, color: cs.onSurfaceVariant),
                      onPressed: NxTapTracker.from(bc, () => _boardMenu(b)),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Workspace home while loading: the folded "งานของฉัน" gradient card, the
/// boards heading, and board cards (icon tile, name, counts, progress bar).
class _WsHomeSkeleton extends StatelessWidget {
  const _WsHomeSkeleton();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return NxSkeleton(
      key: const ValueKey('ws-home-skeleton'),
      child: NxSkeletonListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [cs.primary.withValues(alpha: 0.12), cs.tertiary.withValues(alpha: 0.06)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: const Row(children: [NxBone(width: 18, height: 18, radius: 5), SizedBox(width: 8), NxBone(width: 90, height: 15), Spacer(), NxBone(width: 96, height: 11)]),
          ),
          const SizedBox(height: 18),
          const Row(children: [NxBone(width: 56, height: 16), Spacer(), NxBone(width: 20, height: 12)]),
          const SizedBox(height: 12),
          for (var i = 0; i < 5; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  const NxBone(width: 40, height: 40, radius: 12),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      NxBoneLine(i.isEven ? 0.6 : 0.42, height: 14),
                      const SizedBox(height: 7),
                      const NxBoneLine(0.36, height: 10),
                    ]),
                  ),
                  const NxBone(width: 20, height: 6, radius: 3),
                ]),
                if (i % 3 != 2) ...[
                  const SizedBox(height: 12),
                  const Row(children: [Expanded(child: NxBone(height: 6, radius: 3)), SizedBox(width: 8), NxBone(width: 56, height: 10)]),
                ],
              ]),
            ),
        ],
      ),
    );
  }
}
