import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/i18n.dart';
import '../../core/thai_time.dart';
import '../../core/workspace_models.dart';
import '../../core/workspace_week.dart';
import '../../services/api_client.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_action_snack.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_chrome.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';
import 'ws_kanban.dart';
import 'ws_views.dart';

/// One week of work from the server (All Space): cards that start this week and the "ค้าง" ones.
class WsWeekPage {
  const WsWeekPage({this.week = const [], this.remain = const [], this.remainTotal = 0});
  final List<Map<String, dynamic>> week;
  final List<Map<String, dynamic>> remain;

  /// All Remain cards on the server (only the first ones are loaded).
  final int remainTotal;
}

/// Loads [monday]'s week. [assignee]: a person id, or null for everyone.
typedef WsWeekFetch = Future<WsWeekPage> Function(DateTime monday, {String? assignee, int remainOffset});

/// Saves a drop: the item and the fields to change (`start_date`, maybe `end_date`). true = saved.
typedef WsReschedule = Future<bool> Function(Map<String, dynamic> item, Map<String, dynamic> patch);

/// Weekly Follow as Kanban (web "รายสัปดาห์"): a column per day (Mon–Fri, weekend on demand)
/// after a "ค้าง" column; a card sits on its Start Date. Long-press and drag a card to another
/// day (or onto the "ย้ายไปที่" strip at the bottom) to move its Start Date; hold still to get
/// a menu with every day and a date picker. Shows "my work" first; any person or everyone on demand.
///
/// Two sources: [items] (a board: everything is loaded already, the board's filters apply) or
/// [fetch] (All Space: the week and the Remain cards are asked from the server, like the web).
class WsWeekBoard extends StatefulWidget {
  const WsWeekBoard({
    super.key,
    this.items,
    this.fetch,
    this.fetchKey = '',
    required this.onReschedule,
    required this.onOpen,
    required this.me,
    required this.prefsKey,
    this.statuses = const {},
    this.users = const {},
    this.boardCode,
    this.showBoard = false,
    this.onQuickAdd,
    this.onRefresh,
    this.today,
  }) : assert(items != null || fetch != null);

  final List<Map<String, dynamic>>? items;
  final WsWeekFetch? fetch;

  /// Changes when the server filters change (All Space) → loaded weeks are dropped.
  final String fetchKey;
  final WsReschedule onReschedule;
  final void Function(Map<String, dynamic> item) onOpen;

  /// Signed-in user id ("ของฉัน").
  final String me;

  /// Remembers the person and the weekend switch (per board / All Space).
  final String prefsKey;
  final Map<String, WsStatus> statuses;
  final Map<String, String> users;
  final String? boardCode;

  /// Cards show their own board code (All Space).
  final bool showBoard;

  /// "+ เพิ่มงาน" at the bottom of a day (a board): creates a task starting that day.
  final Future<void> Function(DateTime day, String title)? onQuickAdd;
  final Future<void> Function()? onRefresh;

  /// Test hook: "today".
  final DateTime? today;

  @override
  State<WsWeekBoard> createState() => WsWeekBoardState();
}

/// "ของฉัน" / "ทุกคน" / a person id.
const _kMine = 'mine';
const _kAll = 'all';

class WsWeekBoardState extends State<WsWeekBoard> with SingleTickerProviderStateMixin {
  late DateTime _monday = wsMondayOf(_today);
  bool _weekend = false;
  String _who = _kMine;
  bool _prefsLoaded = false;

  // Server mode.
  final Map<String, WsWeekPage> _cache = {};
  WsWeekPage? _page;
  bool _loading = false;
  bool _loadingMore = false;
  Object? _error;
  int _gen = 0;

  /// Moves shown before the data has them (key → item as moved).
  final Map<String, Map<String, dynamic>> _over = {};
  final Set<String> _updating = {};
  String? _flash;
  Timer? _flashTimer;

  // Drag.
  final _hScroll = ScrollController();
  final Map<String, GlobalKey> _colKeys = {};
  final Map<String, GlobalKey> _dockKeys = {};
  Map<String, dynamic>? _dragging;
  Offset? _pointer;
  Offset? _dragStart;
  String? _hover;
  bool _viaDock = false;
  late final Ticker _ticker = createTicker(_tick);
  String? _scrolledFor;

  static const _edge = 64.0;
  static const _maxSpeed = 16.0;

  DateTime get _today {
    final t = widget.today ?? thaiNow();
    return DateTime(t.year, t.month, t.day);
  }

  bool get _server => widget.items == null;
  String get _prefs => 'ws_week_${widget.prefsKey}';
  String get _from => wsYmd(_monday);
  String get _to => wsYmd(DateTime(_monday.year, _monday.month, _monday.day + 6));
  String? get _assignee => _who == _kAll ? null : (_who == _kMine ? widget.me : _who);

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void didUpdateWidget(covariant WsWeekBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_server && oldWidget.fetchKey != widget.fetchKey) {
      _cache.clear();
      _load();
    }
    if (!_server && _over.isNotEmpty) {
      // The board caught up with a move (or the card is gone): stop overriding it.
      final now = {for (final it in widget.items!) _key(it): it};
      _over.removeWhere((k, moved) {
        final it = now[k];
        return it == null || (wsStartDay(it) == wsStartDay(moved) && wsDayOf(it['end_date']) == wsDayOf(moved['end_date']));
      });
    }
  }

  @override
  void dispose() {
    if (_dragging != null) NxChromeBus.dragging.value = false;
    _flashTimer?.cancel();
    _ticker.dispose();
    _hScroll.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_prefs);
      if (raw != null) {
        final m = jsonDecode(raw);
        if (m is Map) {
          _weekend = m['weekend'] == true;
          final w = '${m['who'] ?? ''}';
          if (w.isNotEmpty) _who = w;
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() => _prefsLoaded = true);
    if (_server) _load();
  }

  void _save() {
    SharedPreferences.getInstance().then((p) => p.setString(_prefs, jsonEncode({'weekend': _weekend, 'who': _who}))).catchError((_) => false);
  }

  // ── data

  String _cacheKey(DateTime monday) => '${widget.fetchKey}|${_assignee ?? '*'}|${wsYmd(monday)}';

  Future<void> _load({bool quiet = false}) async {
    final fetch = widget.fetch;
    if (fetch == null) return;
    final g = ++_gen;
    final key = _cacheKey(_monday);
    final hit = _cache[key];
    setState(() {
      _page = hit;
      _loading = !quiet;
      _error = null;
    });
    try {
      final p = await fetch(_monday, assignee: _assignee);
      if (!mounted || g != _gen) return;
      _cache[key] = p;
      setState(() {
        _page = p;
        _loading = false;
      });
      _prefetch();
    } catch (e) {
      if (!mounted || g != _gen) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// The weeks either side, so ‹ › show at once.
  void _prefetch() {
    final fetch = widget.fetch;
    if (fetch == null) return;
    for (final d in [-7, 7]) {
      final m = DateTime(_monday.year, _monday.month, _monday.day + d);
      final key = _cacheKey(m);
      if (_cache.containsKey(key)) continue;
      fetch(m, assignee: _assignee).then((p) => _cache[key] = p).catchError((_) => const WsWeekPage());
    }
  }

  Future<void> _more() async {
    final fetch = widget.fetch;
    final page = _page;
    if (fetch == null || page == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final p = await fetch(_monday, assignee: _assignee, remainOffset: page.remain.length);
      if (!mounted) return;
      final next = WsWeekPage(week: page.week, remain: [...page.remain, ...p.remain], remainTotal: p.remainTotal);
      _cache[_cacheKey(_monday)] = next;
      setState(() => _page = next);
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> refresh() async {
    if (_server) {
      _cache.clear();
      await _load(quiet: true);
    } else {
      await widget.onRefresh?.call();
    }
  }

  // ── grouping

  static String _kind(Map<String, dynamic> it) => it['_kind'] == 'epic' || it['item_type'] == 'epic' ? 'epic' : 'task';
  static String _key(Map<String, dynamic> it) => '${_kind(it)}-${it['id']}';

  List<String> get _days => [for (var i = 0; i < (_weekend ? 7 : 5); i++) wsYmd(DateTime(_monday.year, _monday.month, _monday.day + i))];
  List<String> get _columns => [kWsRemain, ..._days];

  List<Map<String, dynamic>> get _source {
    if (!_server) {
      final who = _assignee;
      return [
        for (final it in widget.items!)
          if (who == null || '${it['assignee_id']}' == who) it,
      ];
    }
    final p = _page;
    if (p == null) return const [];
    final seen = <String>{};
    return [
      for (final it in [...p.week, ...p.remain])
        if (seen.add(_key(it))) it,
    ];
  }

  Map<String, List<Map<String, dynamic>>> _group() {
    final out = {for (final c in _columns) c: <Map<String, dynamic>>[]};
    final from = _from;
    final to = _to;
    final keys = <String>{};
    void place(Map<String, dynamic> it) {
      if (wsWeekHidden(it, widget.statuses)) return;
      final col = wsWeekPlacement(it, from: from, to: to, done: wsIsDone(it, widget.statuses));
      if (col != null) out[col]?.add(it);
    }

    for (final raw in _source) {
      final k = _key(raw);
      keys.add(k);
      place(_over[k] ?? raw);
    }
    // Moved here from another week (date picker / undo) before the data has it.
    for (final e in _over.entries) {
      if (!keys.contains(e.key)) place(e.value);
    }
    for (final l in out.values) {
      l.sort((a, b) {
        final d = (wsIsDone(a, widget.statuses) ? 1 : 0).compareTo(wsIsDone(b, widget.statuses) ? 1 : 0);
        if (d != 0) return d;
        final due = '${a['due_date'] ?? '9999'}'.compareTo('${b['due_date'] ?? '9999'}');
        return due != 0 ? due : '${a['id']}'.compareTo('${b['id']}');
      });
    }
    return out;
  }

  // ── week / person / weekend

  void _goWeek(int days) {
    HapticFeedback.selectionClick();
    setState(() {
      _monday = days == 0 ? wsMondayOf(_today) : DateTime(_monday.year, _monday.month, _monday.day + days);
      _scrolledFor = null;
    });
    if (_server) _load();
  }

  void _toggleWeekend() {
    HapticFeedback.selectionClick();
    setState(() => _weekend = !_weekend);
    _save();
  }

  String _whoLabel() => switch (_who) {
        _kMine => tr('ของฉัน'),
        _kAll => tr('ทุกคน'),
        final id => widget.users[id] ?? '#$id',
      };

  Future<void> _pickWho() async {
    HapticFeedback.selectionClick();
    final ids = _server
        ? widget.users.keys.toList()
        : {for (final it in widget.items!) if (it['assignee_id'] != null && '${it['assignee_id']}'.isNotEmpty) '${it['assignee_id']}'}.toList();
    ids.removeWhere((id) => id == widget.me);
    ids.sort((a, b) => (widget.users[a] ?? a).compareTo(widget.users[b] ?? b));
    final cs = Theme.of(context).colorScheme;
    Widget tile(String id, String label, Widget lead) => ListTile(
          key: ValueKey('ws-week-who-$id'),
          leading: lead,
          title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: _who == id ? Icon(NxI.check, color: cs.primary) : null,
          onTap: () => Navigator.pop(context, id),
        );
    final picked = await showAppBottomSheet<String>(
      context: context,
      title: tr('งานของใคร'),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
        child: ListView(shrinkWrap: true, children: [
          tile(_kMine, tr('ของฉัน'), const Icon(NxI.user)),
          tile(_kAll, tr('ทุกคน'), const Icon(NxI.users)),
          for (final id in ids) tile(id, widget.users[id] ?? '#$id', NxAvatar(label: widget.users[id] ?? '#$id', size: 28, imageUrl: nxUserPhotos[id])),
        ]),
      ),
    );
    if (picked == null || picked == _who || !mounted) return;
    setState(() => _who = picked);
    _save();
    if (_server) _load();
  }

  // ── moving

  String _colLabel(String col, {bool short = false}) {
    if (col == kWsRemain) return tr('ค้าง');
    final d = DateTime.parse(col);
    final i = d.weekday - 1;
    return short ? '${tr(kWsThDays[i])} ${d.day}' : '${tr(kWsThDaysLong[i])} ${d.day} ${tr(kWsThMonthsShort[d.month - 1])}';
  }

  /// Moves [item] to [col] (a day `YYYY-MM-DD` or Remain): shown at once, saved, rolled back on refusal; undo.
  Future<void> moveTo(Map<String, dynamic> item, String col) async {
    final patch = wsReschedulePatch(item, col == kWsRemain ? null : col);
    if (patch == null) return;
    final from = wsWeekPlacement(item, from: _from, to: _to, done: wsIsDone(item, widget.statuses)) ?? wsStartDay(item);
    final undo = {for (final k in patch.keys) k: wsDayOf(item[k])};
    await _apply(item, patch, col);
    if (!mounted || !_saved) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    final inWeek = col == kWsRemain || _days.contains(col);
    messenger?.showSnackBar(nxActionSnackBar(
      key: const ValueKey('ws-week-snack'),
      text: tr('ย้ายไป ${inWeek ? _colLabel(col) : wsShortDate(col)} แล้ว'),
      subtitle: wsTitle(item),
      actionLabel: 'เลิกทำ',
      onAction: () {
        final moved = {...item, ...patch};
        _apply(moved, undo, from ?? kWsRemain);
      },
    ));
  }

  bool _saved = false;

  Future<void> _apply(Map<String, dynamic> item, Map<String, dynamic> patch, String col) async {
    final k = _key(item);
    final moved = {...item, ...patch};
    setState(() {
      _over[k] = moved;
      _updating.add(col);
      _flash = k;
    });
    HapticFeedback.lightImpact();
    final ok = await widget.onReschedule(item, patch);
    _saved = ok;
    if (!mounted) return;
    setState(() {
      _updating.remove(col);
      if (!ok) {
        _over.remove(k);
      } else if (_server && _page != null) {
        // The page now holds the moved card; other weeks are stale.
        final p = _page!;
        List<Map<String, dynamic>> swap(List<Map<String, dynamic>> l) => [for (final it in l) _key(it) == k ? moved : it];
        final has = [...p.week, ...p.remain].any((it) => _key(it) == k);
        _page = WsWeekPage(week: has ? swap(p.week) : [...p.week, moved], remain: swap(p.remain), remainTotal: p.remainTotal);
        _cache
          ..clear()
          ..[_cacheKey(_monday)] = _page!;
        _over.remove(k);
      }
    });
    if (!ok) HapticFeedback.heavyImpact();
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted && _flash == k) setState(() => _flash = null);
    });
  }

  /// Hold still on a card: move to any day of the week, another date, or open it.
  Future<void> _menu(Map<String, dynamic> item) async {
    HapticFeedback.mediumImpact();
    final current = wsWeekPlacement(item, from: _from, to: _to, done: wsIsDone(item, widget.statuses));
    final cs = Theme.of(context).colorScheme;
    final picked = await showAppBottomSheet<String>(
      context: context,
      title: wsTitle(item),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(tr('ย้ายไปวัน'), style: Theme.of(context).textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
          ),
          for (final c in [..._days, kWsRemain])
            ListTile(
              key: ValueKey('ws-week-move-$c'),
              dense: true,
              leading: Icon(c == kWsRemain ? NxI.clock : NxI.calendarBlank, color: c == current ? cs.primary : null),
              title: Text(_colLabel(c)),
              trailing: c == current ? Text(tr('ปัจจุบัน'), style: TextStyle(color: cs.primary)) : null,
              onTap: c == current ? null : () => Navigator.pop(context, c),
            ),
          ListTile(
            key: const ValueKey('ws-week-move-pick'),
            leading: const Icon(NxI.calendarPlus),
            title: Text(tr('เลือกวันที่อื่น…')),
            onTap: () => Navigator.pop(context, '_pick'),
          ),
          const Divider(height: 1),
          ListTile(
            key: const ValueKey('ws-week-open'),
            leading: const Icon(NxI.arrowSquareOut),
            title: Text(tr('เปิดงาน')),
            onTap: () => Navigator.pop(context, '_open'),
          ),
        ]),
      ),
    );
    if (picked == null || !mounted) return;
    if (picked == '_open') return widget.onOpen(item);
    if (picked == '_pick') {
      final start = parseThai(item['start_date']);
      final d = await showDatePicker(
        context: context,
        initialDate: start ?? _today,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
      );
      if (d == null || !mounted) return;
      return moveTo(item, wsYmd(d));
    }
    return moveTo(item, picked);
  }

  // ── drag

  Rect? _rectOf(GlobalKey? k) {
    final box = k?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _startDrag(Map<String, dynamic> item) {
    HapticFeedback.mediumImpact();
    NxChromeBus.dragging.value = true;
    setState(() {
      _dragging = item;
      _dragStart = _pointer;
      _hover = null;
      _viaDock = false;
    });
    if (!_ticker.isActive) _ticker.start();
  }

  void _updateDrag(Offset global) {
    _pointer = global;
    _dragStart ??= global;
    String? hover;
    var dock = false;
    // The strip at the bottom first: a day there wins over the column behind it.
    for (final e in _dockKeys.entries) {
      final r = _rectOf(e.value);
      if (r != null && r.inflate(4).contains(global)) {
        hover = e.key;
        dock = true;
        break;
      }
    }
    if (hover == null) {
      var best = 40.0;
      for (final c in _columns) {
        final r = _rectOf(_colKeys[c]);
        if (r == null) continue;
        if (r.contains(global)) {
          hover = c;
          break;
        }
        if (global.dy < r.top || global.dy > r.bottom) continue;
        final d = global.dx < r.left ? r.left - global.dx : global.dx - r.right;
        if (d < best) {
          best = d;
          hover = c;
        }
      }
    }
    if (hover != _hover || dock != _viaDock) {
      if (hover != null && hover != _hover) HapticFeedback.selectionClick();
      setState(() {
        _hover = hover;
        _viaDock = dock;
      });
    }
  }

  void _tick(Duration _) {
    final p = _pointer;
    if (p == null || _dragging == null || _viaDock || !_hScroll.hasClients) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final local = box.globalToLocal(p);
    // Over the strip: the columns hold still.
    if (local.dy > box.size.height - 90) return;
    final w = box.size.width;
    double dx = 0;
    if (local.dx < _edge) dx = -_maxSpeed * (1 - (local.dx / _edge).clamp(0, 1));
    if (local.dx > w - _edge) dx = _maxSpeed * (1 - ((w - local.dx) / _edge).clamp(0, 1));
    if (dx == 0) return;
    final pos = _hScroll.position;
    final to = (pos.pixels + dx).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if (to == pos.pixels) return;
    _hScroll.jumpTo(to);
    _updateDrag(p);
  }

  void _endDrag() {
    _ticker.stop();
    NxChromeBus.dragging.value = false;
    final item = _dragging;
    final start = _dragStart;
    final end = _pointer;
    final target = _hover;
    setState(() {
      _dragging = null;
      _hover = null;
      _viaDock = false;
      _dragStart = null;
    });
    if (item == null) return;
    // Long-press without moving: the menu.
    if (start != null && end != null && (end - start).distance < 12) {
      _menu(item);
      return;
    }
    if (target != null) moveTo(item, target);
  }

  void _scrollToToday(double colW) {
    final week = _from;
    if (_scrolledFor == week) return;
    _scrolledFor = week;
    final i = _columns.indexOf(wsYmd(_today));
    if (i <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_hScroll.hasClients) return;
      // Today first, the day before still peeking.
      final to = (i * (colW + 10) - 28).clamp(0.0, _hScroll.position.maxScrollExtent);
      _hScroll.jumpTo(to);
    });
  }

  // ── UI

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final cols = _group();
    final days = _days;
    final weekCount = [for (final d in days) ...cols[d]!].length;
    final weekDone = [for (final d in days) ...cols[d]!.where((it) => wsIsDone(it, widget.statuses))].length;
    final sunday = DateTime(_monday.year, _monday.month, _monday.day + 6);
    final thisWeek = _monday == wsMondayOf(_today);

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 8, 4),
      child: Row(children: [
        IconButton(key: const ValueKey('ws-week-prev'), tooltip: tr('สัปดาห์ก่อน'), icon: const Icon(NxI.caretLeft), onPressed: () => _goWeek(-7)),
        Expanded(
          child: Column(children: [
            Text(
              '${_monday.day} ${tr(kWsThMonthsShort[_monday.month - 1])} – ${sunday.day} ${tr(kWsThMonthsShort[sunday.month - 1])} ${uiYear(sunday.year)}',
              key: const ValueKey('ws-week-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            Text(
              [if (thisWeek) tr('สัปดาห์นี้'), tr('เสร็จ $weekDone/$weekCount งาน')].join(' · '),
              style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ]),
        ),
        IconButton(key: const ValueKey('ws-week-next'), tooltip: tr('สัปดาห์ถัดไป'), icon: const Icon(NxI.caretRight), onPressed: () => _goWeek(7)),
      ]),
    );

    final chips = SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          _Chip(
            key: const ValueKey('ws-week-who'),
            icon: _who == _kAll ? NxI.users : NxI.user,
            label: _whoLabel(),
            on: _who != _kAll,
            caret: true,
            onTap: _pickWho,
          ),
          const SizedBox(width: 6),
          _Chip(key: const ValueKey('ws-week-weekend'), icon: NxI.calendarBlank, label: tr('เสาร์–อาทิตย์'), on: _weekend, onTap: _toggleWeekend),
          if (!thisWeek) ...[
            const SizedBox(width: 6),
            _Chip(key: const ValueKey('ws-week-today'), icon: NxI.arrowCounterClockwise, label: tr('สัปดาห์นี้'), on: false, onTap: () => _goWeek(0)),
          ],
        ],
      ),
    );

    Widget board;
    if (_server && _page == null) {
      board = _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(tr(formatApiError(_error!)), textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  TextButton(onPressed: _load, child: Text(tr('ลองใหม่'))),
                ]),
              ),
            )
          : const Center(child: CircularProgressIndicator());
    } else {
      board = LayoutBuilder(builder: (context, box) {
        final colW = (box.maxWidth * 0.8).clamp(240.0, 300.0);
        if (_prefsLoaded) _scrollToToday(colW);
        return Listener(
          onPointerDown: (e) => _pointer = e.position,
          onPointerMove: (e) {
            if (_dragging != null) _updateDrag(e.position);
          },
          child: ListView.separated(
            key: const ValueKey('ws-week-columns'),
            controller: _hScroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            itemCount: _columns.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, i) => _column(context, _columns[i], cols[_columns[i]]!, colW),
          ),
        );
      });
    }

    return Stack(
      key: const ValueKey('ws-weekly'),
      children: [
        Column(children: [
          header,
          chips,
          SizedBox(height: 2, child: _loading && _page != null ? const LinearProgressIndicator(minHeight: 2) : null),
          Expanded(child: board),
        ]),
        Positioned(left: 0, right: 0, bottom: 0, child: IgnorePointer(ignoring: _dragging == null, child: _dock(context, cols))),
      ],
    );
  }

  /// "ย้ายไปที่": a strip of days at the bottom while dragging — drop on one, no long drag across.
  Widget _dock(BuildContext context, Map<String, List<Map<String, dynamic>>> cols) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dragging = _dragging != null;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final current = dragging ? wsWeekPlacement(_dragging!, from: _from, to: _to, done: wsIsDone(_dragging!, widget.statuses)) : null;
    return AnimatedSlide(
      offset: dragging ? Offset.zero : const Offset(0, 1.4),
      duration: Duration(milliseconds: reduced ? 0 : 260),
      curve: Curves.easeOutCubic,
      child: Container(
        key: const ValueKey('ws-week-dock'),
        margin: EdgeInsets.fromLTRB(10, 0, 10, MediaQuery.viewPaddingOf(context).bottom + 10),
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        decoration: BoxDecoration(
          color: cs.inverseSurface,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 20, offset: const Offset(0, 6))],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Icon(NxI.moveRight, size: 14, color: cs.onInverseSurface),
            const SizedBox(width: 6),
            Text(tr('ย้ายไปที่'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onInverseSurface, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            for (final c in _columns)
              Expanded(
                child: Builder(builder: (context) {
                  final on = _viaDock && _hover == c;
                  final here = c == current;
                  final ink = c == kWsRemain ? cs.error : Color(kWsWeekInk[DateTime.parse(c).weekday - 1]);
                  return AnimatedContainer(
                    key: _dockKeys.putIfAbsent(c, GlobalKey.new),
                    duration: const Duration(milliseconds: 120),
                    height: 46,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: on ? ink : cs.onInverseSurface.withValues(alpha: here ? 0.04 : 0.10),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Opacity(
                      opacity: here ? 0.4 : 1,
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(
                          c == kWsRemain ? tr('ค้าง') : tr(kWsThDays[DateTime.parse(c).weekday - 1]),
                          maxLines: 1,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: on ? Colors.white : cs.onInverseSurface),
                        ),
                        Text(
                          c == kWsRemain ? '${cols[c]!.length}' : '${DateTime.parse(c).day}',
                          style: TextStyle(fontSize: 11, color: (on ? Colors.white : cs.onInverseSurface).withValues(alpha: 0.8)),
                        ),
                      ]),
                    ),
                  );
                }),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget _column(BuildContext context, String col, List<Map<String, dynamic>> rows, double width) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final remain = col == kWsRemain;
    final day = remain ? null : DateTime.parse(col);
    final isToday = day != null && day == _today;
    final i = day == null ? 0 : day.weekday - 1;
    final ink = remain ? cs.error : Color(dark ? kWsWeekColors[i] : kWsWeekInk[i]);
    final fill = remain ? cs.errorContainer.withValues(alpha: dark ? 0.25 : 0.45) : (dark ? Color(kWsWeekInk[i]).withValues(alpha: 0.22) : Color(kWsWeekColors[i]));
    final hovering = _dragging != null && _hover == col;
    final draggingKey = _dragging == null ? null : _key(_dragging!);
    final visible = [for (final r in rows) if (_key(r) != draggingKey) r];
    final est = rows.fold<int>(0, (a, r) => a + (wsInt(r['original_estimate_minutes']) ?? 0));
    final more = remain && _server && _page != null ? _page!.remainTotal - _page!.remain.length : 0;
    final columnFill = dark ? cs.surfaceContainerHighest : Color.alphaBlend(cs.onSurface.withValues(alpha: 0.055), theme.scaffoldBackgroundColor);

    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
      children: [
        if (visible.isEmpty && !hovering)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(children: [
              Icon(remain ? NxI.checkCircle : NxI.calendarBlank, size: 26, color: cs.outline),
              const SizedBox(height: 6),
              Text(tr(remain ? 'ไม่มีงานค้าง' : 'ไม่มีงาน'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        for (final it in visible) _card(context, it, remain, width),
        if (hovering)
          Container(
            height: 60,
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: ink.withValues(alpha: 0.7), width: 1.4),
              color: ink.withValues(alpha: 0.08),
            ),
          ),
        if (more > 0)
          TextButton.icon(
            key: const ValueKey('ws-week-more'),
            onPressed: _loadingMore ? null : _more,
            icon: _loadingMore ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.caretDown, size: 16),
            label: Text(tr('โหลดเพิ่ม ($more)')),
          ),
        if (day != null && widget.onQuickAdd != null)
          WsQuickAdd(key: ValueKey('ws-week-add-$col'), onSubmit: (t) => widget.onQuickAdd!(day, t)),
      ],
    );

    return DragTarget<Map<String, dynamic>>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (_) => _endDrag(),
      builder: (context, _, _) => AnimatedContainer(
        key: _colKeys.putIfAbsent(col, GlobalKey.new),
        duration: const Duration(milliseconds: 160),
        width: width,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: hovering ? Color.alphaBlend(ink.withValues(alpha: 0.10), columnFill) : columnFill,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: hovering || isToday ? ink : cs.outlineVariant.withValues(alpha: 0.35),
            width: hovering ? 2 : (isToday ? 1.6 : 1),
          ),
        ),
        child: Column(
          key: ValueKey('ws-week-col-$col'),
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
              color: fill,
              child: Row(children: [
                if (remain) ...[Icon(NxI.warningCircle, size: 16, color: ink), const SizedBox(width: 6)],
                Flexible(
                  child: Text(
                    remain ? tr('ค้าง') : tr(kWsThDaysLong[i]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(color: ink, fontWeight: FontWeight.w800),
                  ),
                ),
                if (day != null) ...[
                  const SizedBox(width: 6),
                  Text('${day.day} ${tr(kWsThMonthsShort[day.month - 1])}', style: theme.textTheme.labelMedium?.copyWith(color: ink)),
                ],
                if (isToday) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(6)),
                    child: Text(tr('วันนี้'), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: dark ? Colors.black87 : Colors.white)),
                  ),
                ],
                const Spacer(),
                Text(
                  _updating.contains(col)
                      ? tr('กำลังบันทึก…')
                      : [
                          remain && more > 0 ? '${rows.length}+' : '${rows.length}',
                          if (est > 0) formatMinutes(est),
                        ].join(' · '),
                  key: ValueKey('ws-week-count-$col'),
                  style: theme.textTheme.labelMedium?.copyWith(color: ink, fontWeight: FontWeight.w700),
                ),
              ]),
            ),
            SizedBox(height: 2, child: _updating.contains(col) ? LinearProgressIndicator(minHeight: 2, color: ink, backgroundColor: Colors.transparent) : null),
            Expanded(child: NxRefresh(onRefresh: refresh, child: list)),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> it, bool remain, double width) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final k = _key(it);
    final done = wsIsDone(it, widget.statuses);
    final status = wsItemStatus(it, widget.statuses);
    final start = wsStartDay(it);
    final card = WsTaskCard(
      item: it,
      users: widget.users,
      boardCode: widget.showBoard ? '${it['board_code'] ?? ''}' : widget.boardCode,
      statusColor: status.color,
      onTap: () => widget.onOpen(it),
    );
    return Padding(
      key: ValueKey('ws-week-card-$k'),
      padding: const EdgeInsets.only(bottom: 8),
      child: LongPressDraggable<Map<String, dynamic>>(
        data: it,
        delay: const Duration(milliseconds: 260),
        hapticFeedbackOnStart: false,
        onDragStarted: () => _startDrag(it),
        onDragUpdate: (d) => _updateDrag(d.globalPosition),
        onDraggableCanceled: (_, _) => _endDrag(),
        onDragEnd: (d) {
          if (!d.wasAccepted && _dragging != null) _endDrag();
        },
        // Above the finger, so the day under it (column or strip) stays in sight.
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: FractionalTranslation(
          translation: const Offset(-0.5, -1.08),
          child: WsLiftedCard(width: width - 16, pointerDx: () => _pointer?.dx, child: card),
        ),
        childWhenDragging: const SizedBox.shrink(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 400),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: [if (_flash == k) BoxShadow(color: status.color.withValues(alpha: 0.55), blurRadius: 16, spreadRadius: 1)],
          ),
          child: Opacity(
            opacity: done ? 0.6 : 1,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              card,
              if (remain)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 3, 4, 0),
                  child: Text(
                    start == null ? tr('ไม่มีวันเริ่ม') : '${tr('เริ่ม')} ${wsShortDate(start)}',
                    style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({super.key, required this.icon, required this.label, required this.on, required this.onTap, this.caret = false});
  final IconData icon;
  final String label;
  final bool on;
  final bool caret;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = on ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    return Center(
      child: Material(
        color: on ? cs.primaryContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: fg)),
              ),
              if (caret) ...[const SizedBox(width: 2), Icon(NxI.caretDown, size: 13, color: fg)],
            ]),
          ),
        ),
      ),
    );
  }
}
