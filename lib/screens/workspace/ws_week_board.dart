import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';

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
    this.boardId,
    this.boardIds = const [],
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

  /// The board on screen (labels, notes and time logs of this board); null = All Space.
  final String? boardId;

  /// All Space: boards picked in the filter (time logs of these only); empty = every board.
  final List<String> boardIds;

  @override
  State<WsWeekBoard> createState() => WsWeekBoardState();
}

/// "ของฉัน" / "ทุกคน" / a person id.
const _kMine = 'mine';
const _kAll = 'all';

class WsWeekBoardState extends State<WsWeekBoard> with SingleTickerProviderStateMixin {
  late DateTime _monday = wsMondayOf(_today);
  bool _weekend = false;

  /// The weekend switch was set on this device (else the web's setting is used).
  bool _weekendSet = false;
  String _who = _kMine;
  bool _prefsLoaded = false;

  // Web extras: notes, labels, day marks, card order (bundle) and time logs, per week.
  WsWeekExtras? _extras;
  List<Map<String, dynamic>> _logs = const [];
  final Map<String, (WsWeekExtras?, List<Map<String, dynamic>>)> _xCache = {};
  int _xGen = 0;
  final Set<String> _logsOpen = {};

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

  /// Where the card would go in the column under the finger (index among the others).
  int? _dropIndex;
  final Map<String, GlobalKey> _cardKeys = {};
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

  ApiClient? get _api {
    try {
      return context.read<AppConfig>().apiClient;
    } catch (_) {
      return null;
    }
  }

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
      _xCache.clear();
      _loadExtras();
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
          if (m['weekend'] is bool) {
            _weekend = m['weekend'] == true;
            _weekendSet = true;
          }
          final w = '${m['who'] ?? ''}';
          if (w.isNotEmpty) _who = w;
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() => _prefsLoaded = true);
    if (_server) _load();
    _loadExtras();
  }

  void _save() {
    SharedPreferences.getInstance()
        .then((p) => p.setString(_prefs, jsonEncode({if (_weekendSet) 'weekend': _weekend, 'who': _who})))
        .catchError((_) => false);
  }

  // ── web extras

  /// The week's notes, labels, day marks, card order and time logs (shown as they come; the board works without them).
  Future<void> _loadExtras({bool fresh = false}) async {
    final api = _api;
    if (api == null) return;
    final g = ++_xGen;
    final from = _from;
    final to = _to;
    final hit = fresh ? null : _xCache[from];
    if (hit != null) {
      setState(() {
        _extras = hit.$1 ?? _extras;
        _logs = hit.$2;
      });
    }
    Future<WsWeekExtras?> bundle() async {
      try {
        return WsWeekExtras.fromJson(await api.getWeeklyBundle(from: from, to: to, boardId: widget.boardId));
      } catch (_) {
        return null;
      }
    }

    Future<List<Map<String, dynamic>>> logs() async {
      try {
        final d = await api.getWeeklyWorklogs(from: from, to: to, boardIds: widget.boardId != null ? [widget.boardId!] : widget.boardIds);
        return [for (final r in (d['logs'] is List ? d['logs'] as List : const [])) if (r is Map) Map<String, dynamic>.from(r)];
      } catch (_) {
        return const [];
      }
    }

    final b = bundle();
    final l = logs();
    final x = await b;
    final w = await l;
    if (!mounted || g != _xGen) return;
    _xCache[from] = (x, w);
    setState(() {
      if (x != null) _extras = x;
      _logs = w;
      if (!_weekendSet && x?.showWeekend != null) _weekend = x!.showWeekend!;
    });
  }

  void _toast(String text) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(tr(text))));
  }

  /// Runs a save of the extras; on failure says why and reloads them.
  Future<bool> _saveExtra(Future<void> Function(ApiClient api) run) async {
    final api = _api;
    if (api == null) return false;
    try {
      await run(api);
      _xCache.clear();
      return true;
    } catch (e) {
      if (!mounted) return false;
      final taken = e is ApiEnvelopeException && e.errorCode == 'WEEKLY_NAME_TAKEN';
      _toast(taken ? 'ชื่อนี้มีอยู่แล้ว' : 'บันทึกไม่สำเร็จ: ${formatApiError(e)}');
      _loadExtras(fresh: true);
      return false;
    }
  }

  String get _meOrWho => _assignee ?? widget.me;
  String _person(String id) => id == widget.me ? tr('ฉัน') : (widget.users[id] ?? '#$id');

  /// Notes / marks of [day] for the person on screen (everyone's in "ทุกคน").
  List<(String, String)> _perDay(Map<String, String> m, String day) => [
        for (final e in m.entries)
          if (e.key.endsWith(':$day') && (_assignee == null || e.key == '$_assignee:$day')) (e.key.substring(0, e.key.length - day.length - 1), e.value),
      ];

  /// The day is marked (ลา…) for the card's person: no drops there (as on the web).
  bool _blocked(Map<String, dynamic> item, String col) {
    final x = _extras;
    if (x == null || col == kWsRemain) return false;
    final owner = wsWeekOwner(item);
    return x.marks.containsKey('$owner:$col') || (owner == '0' && _assignee != null && x.marks.containsKey('$_assignee:$col'));
  }

  List<String> _labelsOf(Map<String, dynamic> it) => _extras?.itemLabels[wsWeekItemKey(it, widget.boardId)] ?? const [];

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
    _xCache.clear();
    unawaited(_loadExtras(fresh: true));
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
    // The web's order: placed by hand first, then the rest.
    final ranks = _extras?.ranks ?? const <String, WsWeekRank>{};
    return {for (final e in out.entries) e.key: wsWeekOrder(e.value, e.key, ranks, board: widget.boardId)};
  }

  // ── week / person / weekend

  void _goWeek(int days) {
    HapticFeedback.selectionClick();
    setState(() {
      _monday = days == 0 ? wsMondayOf(_today) : DateTime(_monday.year, _monday.month, _monday.day + days);
      _scrolledFor = null;
    });
    if (_server) _load();
    _loadExtras();
  }

  void _toggleWeekend() {
    HapticFeedback.selectionClick();
    setState(() {
      _weekend = !_weekend;
      _weekendSet = true;
    });
    _save();
    // Same switch as the web (the user's own setting); the other fields go back as they were.
    final x = _extras;
    if (x != null) {
      final s = {...x.settings}..remove('scope');
      _saveExtra((api) => api.saveWeeklySettings({...s, 'show_weekend': _weekend}));
    }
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
    // The team's order on the web first, then by name.
    final order = [for (final v in (_extras?.settings['member_order'] is List ? _extras!.settings['member_order'] as List : const [])) '$v'];
    int pos(String id) {
      final i = order.indexOf(id);
      return i < 0 ? 1 << 30 : i;
    }

    ids.sort((a, b) {
      final d = pos(a).compareTo(pos(b));
      return d != 0 ? d : (widget.users[a] ?? a).compareTo(widget.users[b] ?? b);
    });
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
  /// true = moved and saved.
  Future<bool> moveTo(Map<String, dynamic> item, String col) async {
    if (_blocked(item, col)) {
      HapticFeedback.heavyImpact();
      _toast('วันนี้มีประกาศแล้ว วางงานไม่ได้');
      return false;
    }
    final patch = wsReschedulePatch(item, col == kWsRemain ? null : col);
    if (patch == null) return false;
    final from = wsWeekPlacement(item, from: _from, to: _to, done: wsIsDone(item, widget.statuses)) ?? wsStartDay(item);
    final undo = {for (final k in patch.keys) k: wsDayOf(item[k])};
    await _apply(item, patch, col);
    if (!mounted || !_saved) return false;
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
    return true;
  }

  /// Puts [item] at [index] of [col] (among the other cards there) and saves the order, per person, like the web.
  void _reorder(String col, Map<String, dynamic> item, int index) {
    final shown = _group()[col] ?? const <Map<String, dynamic>>[];
    final k = _key(item);
    final it = shown.where((r) => _key(r) == k).firstOrNull ?? item;
    final rest = [for (final r in shown) if (_key(r) != k) r];
    final ordered = [...rest]..insert(index.clamp(0, rest.length), it);
    if (shown.length == ordered.length && [for (var i = 0; i < ordered.length; i++) _key(ordered[i]) == _key(shown[i])].every((e) => e)) return;
    final x = _extras ??= WsWeekExtras();
    final groups = wsWeekRankGroups(ordered);
    HapticFeedback.lightImpact();
    setState(() {
      for (final g in groups.entries) {
        for (var j = 0; j < g.value.length; j++) {
          x.ranks[wsWeekItemKey(g.value[j], widget.boardId)] = (user: g.key, bucket: col, order: j);
        }
      }
    });
    _saveExtra((api) async {
      for (final g in groups.entries) {
        await api.saveWeeklyItemRank(
          userId: g.key,
          bucket: col,
          items: [for (final r in g.value) ('${r['board_id'] ?? widget.boardId ?? ''}', _kind(r), '${r['id']}')],
        );
      }
    });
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
          if (_api != null)
            ListTile(
              key: const ValueKey('ws-week-labels'),
              leading: const Icon(NxI.tag),
              title: Text(tr('ป้าย')),
              subtitle: _labelsOf(item).isEmpty
                  ? null
                  : Text([for (final id in _labelsOf(item)) _extras?.label(id)?.name ?? ''].where((n) => n.isNotEmpty).join(', '), maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.pop(context, '_labels'),
            ),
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
    if (picked == '_labels') return _pickLabels(item);
    if (picked == '_pick') {
      final start = parseThai(item['start_date']);
      final d = await showDatePicker(
        context: context,
        initialDate: start ?? _today,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
      );
      if (d == null || !mounted) return;
      await moveTo(item, wsYmd(d));
      return;
    }
    await moveTo(item, picked);
  }

  // ── labels / day types / notes / day marks

  static const _labelPalette = [0xFFB45309, 0xFF6D28D9, 0xFFB91C1C, 0xFF047857, 0xFF1D4ED8, 0xFFBE185D, 0xFF0F766E, 0xFF475569];
  static const _dayPalette = [0xFFFDBA74, 0xFFFED7AA, 0xFFFCA5A5, 0xFFBBF7D0, 0xFFBFDBFE, 0xFFDDD6FE, 0xFFFDE68A, 0xFFE2E8F0];

  Widget _dot(int color, {double size = 12}) => Container(width: size, height: size, decoration: BoxDecoration(color: Color(color), shape: BoxShape.circle));

  /// Labels of one card (ป้าย: OT, งานแทรก…): tick any, manage the list.
  Future<void> _pickLabels(Map<String, dynamic> item) async {
    final x = _extras ??= WsWeekExtras();
    final sel = {..._labelsOf(item)};
    final ok = await showAppBottomSheet<bool>(
      context: context,
      title: tr('ป้าย'),
      child: StatefulBuilder(builder: (ctx, set) {
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(wsTitle(item), maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(ctx).textTheme.bodySmall),
          if (x.labels.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(tr('ยังไม่มีป้าย'), textAlign: TextAlign.center)),
          for (final t in x.labels)
            CheckboxListTile(
              key: ValueKey('ws-week-label-${t.id}'),
              value: sel.contains(t.id),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) => set(() => v == true ? sel.add(t.id) : sel.remove(t.id)),
              title: Row(children: [_dot(t.color), const SizedBox(width: 8), Flexible(child: Text(t.name))]),
            ),
          ListTile(
            key: const ValueKey('ws-week-labels-manage'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(NxI.pencilSimple),
            title: Text(tr('จัดการป้าย')),
            onTap: () async {
              await _manageTags('labels');
              sel.removeWhere((id) => x.label(id) == null);
              set(() {});
            },
          ),
          const SizedBox(height: 8),
          FilledButton(key: const ValueKey('ws-week-labels-save'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('บันทึก'))),
        ]);
      }),
    );
    if (ok != true || !mounted) return;
    final key = wsWeekItemKey(item, widget.boardId);
    final before = x.itemLabels[key];
    final ids = [for (final t in x.labels) if (sel.contains(t.id)) t.id];
    setState(() => x.itemLabels[key] = ids);
    final saved = await _saveExtra((api) => api.saveWeeklyItemLabels(
          boardId: '${item['board_id'] ?? widget.boardId ?? ''}',
          kind: _kind(item),
          id: '${item['id']}',
          labelIds: ids,
        ));
    if (!saved && mounted) setState(() => before == null ? x.itemLabels.remove(key) : x.itemLabels[key] = before);
  }

  /// The list of labels (`labels`) or day types (`day-types`): add, rename / recolour, delete — shared with the web.
  Future<void> _manageTags(String kind) async {
    final x = _extras ??= WsWeekExtras();
    final labels = kind == 'labels';
    List<WsWeekTag> list() => labels ? x.labels : x.dayTypes;
    void put(List<WsWeekTag> l) => labels ? x.labels = l : x.dayTypes = l;
    await showAppBottomSheet<void>(
      context: context,
      title: tr(labels ? 'จัดการป้าย' : 'จัดการประกาศวัน'),
      child: StatefulBuilder(builder: (ctx, set) {
        Future<void> edit([WsWeekTag? t]) async {
          final r = await _editTag(ctx, t, labels ? _labelPalette : _dayPalette);
          if (r == null) return;
          await _saveExtra((api) async {
            if (t == null) {
              final m = await api.createWeeklyTag(kind, name: r.$1, color: wsHexOf(r.$2));
              put([...list(), m.isEmpty ? WsWeekTag(id: '${m['id']}', name: r.$1, color: r.$2) : WsWeekTag.fromJson(m)]);
            } else {
              await api.updateWeeklyTag(kind, t.id, name: r.$1, color: wsHexOf(r.$2));
              put([for (final o in list()) o.id == t.id ? WsWeekTag(id: t.id, name: r.$1, color: r.$2) : o]);
            }
          });
          set(() {});
          if (mounted) setState(() {});
        }

        Future<void> remove(WsWeekTag t) async {
          final yes = await showDialog<bool>(
            context: ctx,
            builder: (d) => AlertDialog(
              title: Text(tr('ลบ "${t.name}"?')),
              content: Text(tr(labels ? 'ป้ายนี้จะถูกเอาออกจากทุกงาน' : 'ประกาศนี้จะถูกเอาออกจากทุกวัน')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('ยกเลิก'))),
                TextButton(key: const ValueKey('ws-week-tag-del-ok'), onPressed: () => Navigator.pop(d, true), child: Text(tr('ลบ'))),
              ],
            ),
          );
          if (yes != true) return;
          final ok = await _saveExtra((api) => api.deleteWeeklyTag(kind, t.id));
          if (!ok) return;
          put([for (final o in list()) if (o.id != t.id) o]);
          if (labels) {
            for (final l in x.itemLabels.values) {
              l.remove(t.id);
            }
          } else {
            x.marks.removeWhere((_, v) => v == t.id);
          }
          set(() {});
          if (mounted) setState(() {});
        }

        return Column(mainAxisSize: MainAxisSize.min, children: [
          if (list().isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(tr(labels ? 'ยังไม่มีป้าย' : 'ยังไม่มีประกาศวัน'))),
          for (final t in list())
            ListTile(
              key: ValueKey('ws-week-tag-${t.id}'),
              contentPadding: EdgeInsets.zero,
              leading: _dot(t.color, size: 16),
              title: Text(t.name),
              onTap: () => edit(t),
              trailing: IconButton(key: ValueKey('ws-week-tag-del-${t.id}'), tooltip: tr('ลบ'), icon: const Icon(NxI.trash, size: 20), onPressed: () => remove(t)),
            ),
          ListTile(
            key: const ValueKey('ws-week-tag-add'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(NxI.plus),
            title: Text(tr(labels ? 'เพิ่มป้าย' : 'เพิ่มประกาศวัน')),
            onTap: () => edit(),
          ),
        ]);
      }),
    );
  }

  /// Name + colour of a label / day type; null = cancelled.
  Future<(String, int)?> _editTag(BuildContext context, WsWeekTag? t, List<int> palette) {
    var name = t?.name ?? '';
    var color = t?.color ?? palette.first;
    return showDialog<(String, int)>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(tr(t == null ? 'เพิ่ม' : 'แก้ไข')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextFormField(key: const ValueKey('ws-week-tag-name'), initialValue: name, onChanged: (v) => name = v, autofocus: true, maxLength: 60, decoration: InputDecoration(labelText: tr('ชื่อ'))),
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (var i = 0; i < palette.length; i++)
                GestureDetector(
                  key: ValueKey('ws-week-tag-color-$i'),
                  onTap: () => set(() => color = palette[i]),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Color(palette[i]),
                      shape: BoxShape.circle,
                      border: Border.all(color: color == palette[i] ? Theme.of(d).colorScheme.onSurface : Colors.transparent, width: 2.5),
                    ),
                  ),
                ),
            ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('ยกเลิก'))),
            FilledButton(
              key: const ValueKey('ws-week-tag-save'),
              onPressed: () {
                final n = name.trim();
                if (n.isNotEmpty) Navigator.pop(d, (n, color));
              },
              child: Text(tr('บันทึก'))),
          ],
        ),
      ),
    );
  }

  /// A day of one person: the day mark (ลาป่วย…: no work can be put there) and the note.
  Future<void> _daySheet(String day, {String? user}) async {
    final x = _extras ??= WsWeekExtras();
    final who = user ?? _meOrWho;
    final k = '$who:$day';
    final before = x.notes[k] ?? '';
    var typed = before;
    Future<void> mark(String? id, void Function(void Function()) set) async {
      final old = x.marks[k];
      if (old == id) return;
      HapticFeedback.selectionClick();
      void to(String? v) => v == null ? x.marks.remove(k) : x.marks[k] = v;
      setState(() => to(id));
      set(() {});
      final ok = await _saveExtra((api) => api.saveWeeklyDayMark(userId: who, day: day, dayTypeId: id));
      if (!ok && mounted) {
        setState(() => to(old));
        set(() {});
      }
    }

    final save = await showAppBottomSheet<bool>(
      context: context,
      title: '${_colLabel(day)} · ${_person(who)}',
      child: StatefulBuilder(builder: (ctx, set) {
        final theme = Theme.of(ctx);
        final label = theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant);
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('ประกาศวัน'), style: label),
          const SizedBox(height: 2),
          Text(tr('วันที่มีประกาศจะวางงานเพิ่มไม่ได้'), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            ChoiceChip(key: const ValueKey('ws-week-mark-none'), label: Text(tr('ไม่มี')), selected: x.marks[k] == null, onSelected: (_) => mark(null, set)),
            for (final t in x.dayTypes)
              ChoiceChip(
                key: ValueKey('ws-week-mark-pick-${t.id}'),
                avatar: _dot(t.color),
                label: Text(t.name),
                selected: x.marks[k] == t.id,
                onSelected: (_) => mark(t.id, set),
              ),
            ActionChip(
              key: const ValueKey('ws-week-daytypes-manage'),
              avatar: const Icon(NxI.pencilSimple, size: 16),
              label: Text(tr('จัดการ')),
              onPressed: () async {
                await _manageTags('day-types');
                set(() {});
              },
            ),
          ]),
          const SizedBox(height: 18),
          Text(tr('โน้ต'), style: label),
          const SizedBox(height: 6),
          TextFormField(
            key: const ValueKey('ws-week-note-field'),
            initialValue: before,
            onChanged: (v) => typed = v,
            minLines: 2,
            maxLines: 6,
            maxLength: 2000,
            decoration: InputDecoration(hintText: tr('โน้ตของวันนี้ (เห็นทั้งทีม)'), border: const OutlineInputBorder()),
          ),
          FilledButton(key: const ValueKey('ws-week-note-save'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('บันทึกโน้ต'))),
        ]);
      }),
    );
    final text = typed.trim();
    if (save != true || !mounted || text == before.trim()) return;
    setState(() => text.isEmpty ? x.notes.remove(k) : x.notes[k] = text);
    final ok = await _saveExtra((api) => api.saveWeeklyNote(userId: who, day: day, note: text));
    if (!ok && mounted) setState(() => before.isEmpty ? x.notes.remove(k) : x.notes[k] = before);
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
    // Place in that column: after every card whose middle is above the finger.
    int? index;
    if (hover != null && !dock) {
      index = 0;
      for (final k in _shownKeys[hover] ?? const <String>[]) {
        final r = _rectOf(_cardKeys[k]);
        if (r != null && r.center.dy < global.dy) index = index! + 1;
      }
    }
    if (hover != _hover || dock != _viaDock || index != _dropIndex) {
      if (hover != null && hover != _hover) HapticFeedback.selectionClick();
      setState(() {
        _hover = hover;
        _viaDock = dock;
        _dropIndex = index;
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
    final index = _viaDock ? null : _dropIndex;
    setState(() {
      _dragging = null;
      _hover = null;
      _viaDock = false;
      _dropIndex = null;
      _dragStart = null;
    });
    if (item == null) return;
    // Long-press without moving: the menu.
    if (start != null && end != null && (end - start).distance < 12) {
      _menu(item);
      return;
    }
    if (target == null) return;
    final current = wsWeekPlacement(item, from: _from, to: _to, done: wsIsDone(item, widget.statuses));
    if (target == current) {
      // Same day: a new place among its cards.
      if (index != null) _reorder(target, item, index);
      return;
    }
    moveTo(item, target).then((ok) {
      if (ok && index != null && mounted) _reorder(target, {...item, ...?_over[_key(item)]}, index);
    });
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

  /// Cards shown in each column (for the place under the finger while dragging).
  final Map<String, List<String>> _shownKeys = {};

  Color _onColor(Color c) => c.computeLuminance() > 0.5 ? const Color(0xFF1F2937) : Colors.white;

  /// Day marks (ลาป่วย…) and notes at the top of a day.
  List<Widget> _dayTop(BuildContext context, String day) {
    final x = _extras;
    if (x == null) return const [];
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final all = _assignee == null;
    return [
      for (final (u, id) in _perDay(x.marks, day))
        if (x.dayType(id) case final t?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: dark ? Color(t.color).withValues(alpha: 0.28) : Color(t.color),
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                key: ValueKey('ws-week-mark-$u-$day'),
                borderRadius: BorderRadius.circular(12),
                onTap: () => _daySheet(day, user: u),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(children: [
                    Icon(NxI.megaphone, size: 15, color: dark ? theme.colorScheme.onSurface : _onColor(Color(t.color))),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        all ? '${t.name} · ${_person(u)}' : t.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800, color: dark ? theme.colorScheme.onSurface : _onColor(Color(t.color))),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
      for (final (u, text) in _perDay(x.notes, day))
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: dark ? const Color(0xFFFDE68A).withValues(alpha: 0.14) : const Color(0xFFFEF9C3),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              key: ValueKey('ws-week-note-$u-$day'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => _daySheet(day, user: u),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(padding: const EdgeInsets.only(top: 2), child: Icon(NxI.note, size: 14, color: dark ? const Color(0xFFFDE68A) : const Color(0xFF92400E))),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      all ? '${_person(u)}: $text' : text,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: dark ? const Color(0xFFFEF3C7) : const Color(0xFF713F12)),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
    ];
  }

  /// Time logged on [day] (the person on screen, or everyone): a few rows, the rest on demand.
  Widget? _dayLogs(BuildContext context, String day, Color ink) {
    final rows = [
      for (final l in _logs)
        if ('${l['work_date'] ?? ''}'.startsWith(day) && (_assignee == null || '${l['user_id']}' == _assignee)) l,
    ];
    if (rows.isEmpty) return null;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final total = rows.fold<int>(0, (a, l) => a + (wsInt(l['time_spent_minutes']) ?? 0));
    final open = _logsOpen.contains(day);
    final shown = open ? rows : rows.take(3).toList();
    return Container(
      key: ValueKey('ws-week-logs-$day'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(NxI.timer, size: 14, color: ink),
          const SizedBox(width: 6),
          Expanded(child: Text(tr('เวลาที่บันทึก'), style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700))),
          Text(formatMinutes(total), key: ValueKey('ws-week-logs-total-$day'), style: theme.textTheme.labelMedium?.copyWith(color: ink, fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: 4),
        for (final l in shown)
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => widget.onOpen({
              'id': l['task_id'],
              'board_id': l['board_id'],
              'board_code': l['board_code'],
              'board_name': l['board_name'],
              'item_no': l['item_no'],
              'title': l['title'],
              'type': l['task_type'],
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                if (_assignee == null) ...[
                  NxAvatar(label: widget.users['${l['user_id']}'] ?? '#${l['user_id']}', size: 16, imageUrl: nxUserPhotos['${l['user_id']}']),
                  const SizedBox(width: 6),
                ],
                if (l['item_no'] != null)
                  Text('${l['board_code'] ?? widget.boardCode ?? ''}-${l['item_no']} ', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                Expanded(child: Text('${l['title'] ?? l['work_description'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall)),
                const SizedBox(width: 6),
                Text(formatMinutes(wsInt(l['time_spent_minutes']) ?? 0), style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        if (rows.length > 3)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: ValueKey('ws-week-logs-more-$day'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
              onPressed: () => setState(() => open ? _logsOpen.remove(day) : _logsOpen.add(day)),
              child: Text(tr(open ? 'ย่อ' : 'อีก ${rows.length - 3} รายการ')),
            ),
          ),
      ]),
    );
  }

  Widget _labelChips(BuildContext context, Map<String, dynamic> it) {
    final x = _extras;
    final tags = [for (final id in _labelsOf(it)) ?x?.label(id)];
    if (tags.isEmpty) return const SizedBox.shrink();
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      key: ValueKey('ws-week-labels-${_key(it)}'),
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
      child: Wrap(spacing: 4, runSpacing: 4, children: [
        for (final t in tags)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: Color(t.color).withValues(alpha: dark ? 0.28 : 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Color(t.color).withValues(alpha: 0.6)),
            ),
            child: Text(
              t.name,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: dark ? Color.lerp(Color(t.color), Colors.white, 0.5) : Color(t.color)),
            ),
          ),
      ]),
    );
  }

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
    final server = _extras?.dayColors[remain ? 'remain' : WsWeekExtras.dayKeys[i]];
    final fill = remain
        ? (server != null && !dark ? Color(server) : cs.errorContainer.withValues(alpha: dark ? 0.25 : 0.45))
        : (dark ? Color(kWsWeekInk[i]).withValues(alpha: 0.22) : Color(server ?? kWsWeekColors[i]));
    final hovering = _dragging != null && _hover == col;
    final draggingKey = _dragging == null ? null : _key(_dragging!);
    final visible = [for (final r in rows) if (_key(r) != draggingKey) r];
    _shownKeys[col] = [for (final r in visible) _key(r)];
    final blocked = hovering && _blocked(_dragging!, col);
    final at = (_viaDock || _dropIndex == null ? visible.length : _dropIndex!).clamp(0, visible.length);
    final placeholder = Container(
      height: blocked ? null : 60,
      margin: const EdgeInsets.only(bottom: 8),
      padding: blocked ? const EdgeInsets.all(12) : null,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: (blocked ? cs.error : ink).withValues(alpha: 0.7), width: 1.4),
        color: (blocked ? cs.error : ink).withValues(alpha: 0.08),
      ),
      child: blocked
          ? Text(tr('วันนี้มีประกาศแล้ว วางงานไม่ได้'), key: const ValueKey('ws-week-blocked'), textAlign: TextAlign.center, style: TextStyle(color: cs.error, fontWeight: FontWeight.w700))
          : null,
    );
    final logs = day == null ? null : _dayLogs(context, col, ink);
    final est = rows.fold<int>(0, (a, r) => a + (wsInt(r['original_estimate_minutes']) ?? 0));
    final more = remain && _server && _page != null ? _page!.remainTotal - _page!.remain.length : 0;
    final columnFill = dark ? cs.surfaceContainerHighest : Color.alphaBlend(cs.onSurface.withValues(alpha: 0.055), theme.scaffoldBackgroundColor);

    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
      children: [
        if (day != null) ..._dayTop(context, col),
        if (visible.isEmpty && !hovering)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(children: [
              Icon(remain ? NxI.checkCircle : NxI.calendarBlank, size: 26, color: cs.outline),
              const SizedBox(height: 6),
              Text(tr(remain ? 'ไม่มีงานค้าง' : 'ไม่มีงาน'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        for (var j = 0; j < visible.length; j++) ...[
          if (hovering && j == at) placeholder,
          _card(context, visible[j], remain, width),
        ],
        if (hovering && at >= visible.length) placeholder,
        ?logs,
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
                  // Narrow columns (today's chip + count + note button): the date shrinks too, never overflows.
                  Flexible(
                    child: Text(
                      '${day.day} ${tr(kWsThMonthsShort[day.month - 1])}',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(color: ink),
                    ),
                  ),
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
                if (day != null && _api != null) ...[
                  const SizedBox(width: 2),
                  SizedBox(
                    width: 28,
                    height: 24,
                    child: IconButton(
                      key: ValueKey('ws-week-day-$col'),
                      tooltip: tr('โน้ตและประกาศวัน'),
                      padding: EdgeInsets.zero,
                      iconSize: 17,
                      color: ink,
                      icon: const Icon(NxI.notePencil),
                      onPressed: () => _daySheet(col),
                    ),
                  ),
                ],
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
          key: _cardKeys.putIfAbsent(k, GlobalKey.new),
          duration: const Duration(milliseconds: 400),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: [if (_flash == k) BoxShadow(color: status.color.withValues(alpha: 0.55), blurRadius: 16, spreadRadius: 1)],
          ),
          child: Opacity(
            opacity: done ? 0.6 : 1,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              card,
              _labelChips(context, it),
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
