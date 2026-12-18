import 'dart:async';

import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_refresh_bar.dart';
import '../../core/nx_swr_cache.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/menu_access.dart';
import '../../core/nx_page_route.dart';
import '../../core/thai_time.dart';
import '../../services/api_exceptions.dart';
import '../../services/realtime_service.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_avatar.dart' show nxRememberUserPhotos, nxUserPhotos;
import 'cal/cal_people_columns.dart';
import '../../widgets/nx_create_fab.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_list_toolbar.dart';
import '../../widgets/nx_overlay_panel.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../crm/entity_detail_parts.dart' show PendingEntityDeletes;
import 'activity_detail_screen.dart';
import 'activity_form_screen.dart';
import 'cal/cal_agenda_view.dart';
import 'cal/cal_birthday_actions.dart';
import 'cal/cal_birthdays.dart';
import 'cal/cal_filter.dart';
import 'calendar_sync_screen.dart';
import 'cal/cal_model.dart';
import 'cal/cal_month_view.dart';
import 'cal/cal_store.dart';
import 'cal/cal_time_grid.dart';
import 'cal/cal_widgets.dart';
import 'cal/cal_year_view.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_action_snack.dart';

export 'cal/cal_model.dart' show groupActivitiesByDay, activityTimeLabel, weekStart, CalView;

/// Activities calendar: year / month / week / 3 days / day / list.
///
/// - The header shows the period ("พ.ย. 2569 ▾"); tap it to jump between
///   year and month.
/// - Switching views zooms (coarser ⇄ finer); a month tapped in the year view
///   grows out of its tile.
/// - Month: scroll the list up and the month folds into the selected week.
/// - Week / 3 days / day: tap a slot to add, long-press to drag, drag the
///   bottom edge to lengthen, "+N" opens the day's card.
class CalendarHomeScreen extends StatefulWidget {
  const CalendarHomeScreen({super.key, this.initialView, this.due});

  /// `/calendar?view=list` — open on this view.
  final String? initialView;

  /// `/calendar?view=list&due=overdue|today|upcoming` (cards on Home): my
  /// activities in that bucket, from the server (same numbers as the card).
  final String? due;

  /// Due buckets the server understands (`activity_due`).
  static const dueBuckets = ['overdue', 'today', 'upcoming'];

  @override
  State<CalendarHomeScreen> createState() => _CalendarHomeScreenState();
}

enum _CalMode { calendar, incoming, pending, due }

const _kDueLabel = {'overdue': 'เลยกำหนด', 'today': 'วันนี้', 'upcoming': 'กำลังมา'};

class _CalendarHomeScreenState extends State<CalendarHomeScreen> with SingleTickerProviderStateMixin {
  late final CalStore _store = CalStore(context.read<AppConfig>().apiClient, scope: context.read<AppConfig>().prefsScope);
  late final TabController _tabs = TabController(length: CalView.values.length, vsync: this, initialIndex: CalView.month.index);
  CalView _view = CalView.month;
  CalView _prev = CalView.month;
  DateTime _date = calDay(thaiNow());
  _CalMode _mode = _CalMode.calendar;
  String _due = '';
  Future<List<CalEvent>>? _special;
  NxListQuery _lq = kCalDefaultFilter;
  Alignment _zoomAt = Alignment.center;
  bool _fromTile = false;
  int _jump = 0; // bumps page-based views back to [_date]
  final _bodyKey = GlobalKey();
  final _search = TextEditingController();
  StreamSubscription<RealtimeEvent>? _live;
  Timer? _debounce;

  String get _prefKey => 'nx_cal_view_${context.read<AppConfig>().prefsScope}';
  String get _bdayKey => 'nx_cal_birthdays_${context.read<AppConfig>().prefsScope}';
  String get _splitKey => 'nx_cal_day_split_${context.read<AppConfig>().prefsScope}';

  /// Day view: one column per person when 2+ people are shown (saved on the device).
  bool _daySplit = true;
  bool _usersRequested = false;

  @override
  void initState() {
    super.initState();
    final due = CalendarHomeScreen.dueBuckets.contains(widget.due) ? widget.due! : '';
    final startView = CalView.values.where((v) => v.name == widget.initialView).firstOrNull;
    if (due.isNotEmpty || startView != null) {
      _view = _prev = due.isNotEmpty ? CalView.list : startView!;
      _tabs.index = _view.index;
    }
    if (due.isNotEmpty) {
      _due = due;
      _mode = _CalMode.due;
      _special = _fetchSpecial(_CalMode.due);
    }
    final bool openedByLink = due.isNotEmpty || startView != null;
    _store.filter = _passes;
    _store.mine = calWantsServerMine(_lq);
    _store.onBirthday = _openBirthday;
    PendingEntityDeletes.instance.addListener(_store.refreshFilter);
    final key = _prefKey;
    final bdayKey = _bdayKey;
    final filterKey = _filterKey;
    final legacyKey = _legacyFilterKey;
    final splitKey = _splitKey;
    SharedPreferences.getInstance().then((p) {
      if (p.getBool(bdayKey) == false) _store.birthdays.setEnabled(false);
      if (p.getBool(splitKey) == false && mounted) setState(() => _daySplit = false);
      // Saved for this account + business → respect it (empty → "ของฉัน" default).
      final rawFilter = calReadSavedFilter(p, filterKey, legacyKey);
      if (mounted && rawFilter != null) _applyFilter(rawFilter.copyWith(q: _lq.q), save: false);
      final saved = CalView.values.where((v) => v.name == p.getString(key)).firstOrNull;
      if (saved != null && mounted && saved != _view && !openedByLink) {
        setState(() {
          _view = _prev = saved;
          _tabs.index = saved.index;
        });
      }
    }).catchError((_) {});
    // Changed anywhere in the business (web, other phones) → reload.
    _live = RealtimeService.instance.on('calendar:activity_upsert').listen((ev) {
      // Only changes that touch the people I look at (or an activity on screen) → no flicker from others' work.
      if (!calLiveTouches(ev.data, me: _me, serverMine: _store.mine, shown: (id) => _store.hasEvent(id))) return;
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 800), _reload);
    });
  }

  @override
  void dispose() {
    PendingEntityDeletes.instance.removeListener(_store.refreshFilter);
    _live?.cancel();
    _debounce?.cancel();
    _tabs.dispose();
    _search.dispose();
    _store.dispose();
    super.dispose();
  }

  // ── filtering (web UI 3.0: quick filters + field rules "เป็น / ไม่ใช่")
  String get _me => context.read<AppConfig>().session.userId ?? '';
  /// Per server + user + business: another business keeps its own filters.
  String get _filterKey => 'nx_cal_filter_${context.read<AppConfig>().businessScope}';
  String get _legacyFilterKey => 'nx_cal_filter_${context.read<AppConfig>().prefsScope}';
  CalFilterData _filterData = const CalFilterData();

  bool _passes(CalEvent e) {
    if (PendingEntityDeletes.instance.isPending('activity', e.id)) return false;
    return calMatches(e, _lq, me: _me, serverMine: _store.mine || _mode == _CalMode.due);
  }

  void _applyFilter(NxListQuery next, {bool save = true}) {
    setState(() => _lq = next);
    final mine = calWantsServerMine(next);
    if (mine != _store.mine) {
      _store.mine = mine;
      _reload();
    }
    _store.refreshFilter();
    if (!save) return;
    final key = _filterKey;
    final raw = calFilterToJson(next.copyWith(q: ''));
    SharedPreferences.getInstance().then((p) => p.setString(key, raw)).catchError((_) => false);
  }

  Future<void> _loadFilterData() async {
    final api = context.read<AppConfig>().apiClient;
    final me = _me;
    final res = await Future.wait<List<Map<String, dynamic>>>([
      api.getUsersCached().catchError((_) => <Map<String, dynamic>>[]),
      api.getActivityLabels().catchError((_) => <Map<String, dynamic>>[]),
    ]);
    nxRememberUserPhotos(res[0], api.absoluteUrl);
    if (!mounted) return;
    _filterData = CalFilterData(users: res[0], labels: res[1], me: me, types: _filterData.types);
  }

  Future<void> _openFilter() async {
    final lookups = _filterData.users.isEmpty ? _loadFilterData() : Future<void>.value();
    final (a, b) = _range;
    final loaded = _store.rawBetween(a, b);
    final types = {for (final e in loaded) if (e.type.isNotEmpty) e.type}.toList()..sort();
    await lookups.timeout(const Duration(seconds: 4), onTimeout: () {});
    if (!mounted) return;
    final data = CalFilterData(users: _filterData.users, labels: _filterData.labels, me: _me, types: types);
    final me = _me;
    final next = await showCalFilterSheet(
      context,
      query: _lq,
      data: data,
      count: (q) => loaded.where((e) => !PendingEntityDeletes.instance.isPending('activity', e.id) && calMatches(e, q, me: me)).length,
    );
    if (next == null || !mounted) return;
    _applyFilter(next.copyWith(q: _lq.q));
  }

  // ── navigation between views
  void _setView(CalView v, {Rect? from}) {
    if (v == _view && _mode == _CalMode.calendar) return;
    HapticFeedback.selectionClick();
    var at = Alignment.center;
    final box = _bodyKey.currentContext?.findRenderObject() as RenderBox?;
    if (from != null && box != null && box.hasSize) {
      final c = box.globalToLocal(from.center);
      at = Alignment((c.dx / box.size.width) * 2 - 1, (c.dy / box.size.height) * 2 - 1);
    }
    setState(() {
      _prev = _view;
      _view = v;
      _zoomAt = at;
      _fromTile = from != null;
      _mode = _CalMode.calendar;
    });
    if (_tabs.index != v.index) _tabs.animateTo(v.index);
    final key = _prefKey;
    SharedPreferences.getInstance().then((p) => p.setString(key, v.name)).catchError((_) => false);
  }

  void _goToday() {
    HapticFeedback.selectionClick();
    setState(() {
      _date = calDay(thaiNow());
      _jump++;
    });
  }

  bool get _showsToday {
    final t = calDay(thaiNow());
    switch (_view) {
      case CalView.year:
        return _date.year == t.year;
      case CalView.week:
        return sameDay(weekStart(_date), weekStart(t));
      case CalView.threeDay:
        return !t.isBefore(_date) && t.isBefore(_date.add(const Duration(days: 3)));
      case CalView.month:
      case CalView.day:
      case CalView.list:
        return sameDay(_date, t);
    }
  }

  (DateTime, DateTime) get _range {
    final d = _date;
    return switch (_view) {
      CalView.year => (DateTime(d.year, 1, 1), DateTime(d.year, 12, 31)),
      _ => (DateTime(d.year, d.month - 1, 20), DateTime(d.year, d.month + 2, 10)),
    };
  }

  Future<void> _reload() async {
    if (!mounted) return;
    final (a, b) = _range;
    await _store.reload(a, b);
    if (mounted && _mode != _CalMode.calendar) setState(() => _special = _fetchSpecial(_mode));
  }

  /// [NxSwrCache] key of the upcoming / overdue list: switching back shows the last copy.
  String _specialKey(_CalMode m) => NxSwrCache.key('/api/entity/activity', query: {
        'cal': m.name,
        if (m == _CalMode.due) 'due': _due,
        'scope': context.read<AppConfig>().businessScope,
      });

  // ── upcoming / overdue (same API flags as before)
  Future<List<CalEvent>> _fetchSpecial(_CalMode m) => NxSwrCache.instance.fetch(_specialKey(m), () => _fetchSpecialFresh(m));

  Future<List<CalEvent>> _fetchSpecialFresh(_CalMode m) async {
    final page = await context.read<AppConfig>().apiClient.getEntityList('activity', limit: 200, extra: {
      'cols': CalStore.cols,
      'sort': 'date_start',
      'order': m == _CalMode.pending || (m == _CalMode.due && _due == 'overdue') ? 'desc' : 'asc',
      'mine': '1',
      if (m == _CalMode.incoming) 'involved': '1',
      if (m == _CalMode.pending) 'overdue': '1',
      if (m == _CalMode.due) 'activity_due': _due,
    });
    return [for (final r in page.items) ?CalEvent.from(r)];
  }

  void _setMode(_CalMode m) {
    setState(() {
      _mode = m;
      _special = m == _CalMode.calendar ? null : _fetchSpecial(m);
      if (m != _CalMode.calendar) {
        _prev = _view;
        _view = CalView.list;
        _tabs.animateTo(CalView.list.index);
      }
    });
  }

  // ── actions on appointments
  DateTime _defaultStart(DateTime day) {
    final now = thaiNow();
    if (sameDay(day, now)) return DateTime(now.year, now.month, now.day, (now.hour + 1).clamp(0, 23));
    return DateTime(day.year, day.month, day.day, 9);
  }

  /// Birthday card → call / email / open the customer / plan a greeting.
  void _openBirthday(CalBirthday b, DateTime day, Rect? anchor) {
    openCalBirthday(context, b, day, anchor: anchor, onChanged: () {
      if (mounted) _reload();
    });
  }

  Future<void> _toggleBirthdays() async {
    final on = !_store.birthdays.enabled;
    _store.birthdays.setEnabled(on);
    if (on) _store.birthdays.load();
    final key = _bdayKey;
    try {
      (await SharedPreferences.getInstance()).setBool(key, on);
    } catch (_) {}
  }

  Future<void> _create(DateTime at, {CalPersonColumn? owner}) async {
    await nxPush<void>(
      context,
      // Tapped in a person's column (day view) → that person is the owner.
      owner == null
          ? ActivityFormScreen(start: at)
          : ActivityFormScreen(start: at, initial: {
              'smownerid': int.tryParse(owner.id) ?? owner.id,
              'attendees': [
                {'user_id': int.tryParse(owner.id) ?? owner.id, 'name': owner.name.startsWith('#') ? '' : owner.name},
              ],
            }),
    );
    if (mounted) _reload();
  }

  /// Who gets a column in the day view: the "ผู้รับผิดชอบ เป็น" filter with 2+
  /// people, or (no owner filter, not "ของฉัน") the owners seen that day.
  List<CalPersonColumn> _dayPeople(DateTime day, List<CalEvent> events) {
    if (!_daySplit) return const [];
    final owners = _lq.values(CalF.owner);
    if (_lq.has(CalF.quick, 'mine') || (owners.isNotEmpty && _lq.has(CalF.not, CalF.owner))) return const [];
    if (owners.length == 1) return const [];
    if (_filterData.users.isEmpty && !_usersRequested) {
      _usersRequested = true;
      Future<void>(() async {
        try {
          await _loadFilterData();
        } catch (_) {}
        if (mounted) setState(() {});
      });
    }
    return calPersonColumns(
      events: events,
      me: _me,
      people: owners.toList(),
      users: _filterData.users,
      photoOf: (u) => nxUserPhotos['${u['id']}'],
    );
  }

  Future<void> _toggleDaySplit() async {
    final on = !_daySplit;
    setState(() => _daySplit = on);
    final key = _splitKey;
    try {
      (await SharedPreferences.getInstance()).setBool(key, on);
    } catch (_) {}
  }

  Future<void> _open(CalEvent e) async {
    await nxOpenDetail<void>(context, ActivityDetailScreen(row: e.raw));
    if (mounted) _reload();
  }

  /// Drag / resize in the time grid: shown at once, saved, undo for 5 s.
  Future<void> _reschedule(CalEvent e, DateTime start, DateTime end) async {
    final api = context.read<AppConfig>().apiClient;
    final messenger = ScaffoldMessenger.of(context);
    _store.replace(e.copyWith(start: start, end: end));
    try {
      await api.putEntity('activity', e.id, {'date_start': ymdhm(start), 'date_end': ymdhm(end)});
      HapticFeedback.lightImpact();
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(nxActionSnackBar(
        key: const ValueKey('cal-moved-snack'),
        text: tr('${e.title}: ${start.day} ${monthShort(start.month)} ${hm(start)}–${hm(end)}'),
        actionLabel: 'เลิกทำ',
          onAction: () async {
            _store.replace(e);
            try {
              await api.putEntity('activity', e.id, {'date_start': ymdhm(e.start), 'date_end': ymdhm(e.end)});
            } catch (err) {
              messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(err)))));
            }
          },
      ));
    } catch (err) {
      _store.replace(e);
      HapticFeedback.heavyImpact();
      messenger.showSnackBar(SnackBar(content: Text(tr('ย้ายไม่สำเร็จ: ${formatApiError(err)}'))));
    }
  }

  /// Long-press: duplicate or delete (with undo).
  Future<void> _eventMenu(CalEvent e) async {
    final row = e.raw;
    final id = e.id;
    if (id.isEmpty) return;
    final api = context.read<AppConfig>().apiClient;
    final messenger = ScaffoldMessenger.of(context);
    final title = entityTitle(row, module: 'activity');
    final pick = await showNxBlurPanel<String>(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            dense: true,
            title: Text(tr(title), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            subtitle: Text(e.allDay ? tr('ทั้งวัน') : '${hm(e.start)}–${hm(e.end)}'),
          ),
          ListTile(leading: const Icon(NxI.copySimple), title: Text(tr('ทำซ้ำ')), onTap: () => Navigator.pop(context, 'dup')),
          ListTile(leading: const Icon(NxI.trash), title: Text(tr('ลบ')), onTap: () => Navigator.pop(context, 'del')),
        ],
      ),
    );
    if (!mounted) return;
    if (pick == 'dup') {
      try {
        final newId = await api.duplicateEntity('activity', id);
        if (!mounted) return;
        _reload();
        if (newId.isNotEmpty) nxOpenDetail<void>(context, ActivityDetailScreen(row: {'id': newId}));
      } catch (err) {
        messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(err)))));
      }
    } else if (pick == 'del') {
      PendingEntityDeletes.instance.schedule(
        messenger: messenger,
        module: 'activity',
        ids: [id],
        label: title,
        commit: () async {
          await api.deleteEntity('activity', id);
          if (mounted) _reload();
        },
      );
    }
  }

  // ── build
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final session = context.select((AppConfig c) => c.session);
    final showIncoming = MenuAccess.allow(session, MenuAccess.incoming);
    final showPending = MenuAccess.allow(session, MenuAccess.pending);
    final filterCount = calFilterCount(_lq);
    final title = switch (_mode) {
      _CalMode.incoming => 'งานใกล้ถึง',
      _CalMode.pending => 'งานค้าง',
      _CalMode.due => _kDueLabel[_due] ?? 'กิจกรรมของฉัน',
      _CalMode.calendar => periodLabel(_view, _date),
    };
    return NxScrollScaffold(
      header: NxAppHeader(
        title: title,
        largeTitle: true,
        onTitleTap: _mode != _CalMode.calendar ? null : () => _setView(_view == CalView.year ? CalView.month : CalView.year),
        actions: [
          IconButton(
            tooltip: tr('ค้นหา'),
            icon: const Icon(NxI.magnifyingGlass),
            onPressed: () => _setView(CalView.list),
          ),
          IconButton(
            tooltip: filterCount > 0 ? tr('ตัวกรอง ($filterCount)') : tr('ตัวกรอง'),
            icon: const Icon(NxI.funnel),
            onPressed: _openFilter,
          ),
        ],
        menu: [
          if (_mode != _CalMode.calendar) NxHeaderMenuItem(label: 'ปฏิทิน', icon: NxI.calendarBlank, onTap: () => _setMode(_CalMode.calendar)),
          if (showIncoming && _mode != _CalMode.incoming) NxHeaderMenuItem(label: 'งานใกล้ถึง', icon: NxI.clockCountdown, onTap: () => _setMode(_CalMode.incoming)),
          if (showPending && _mode != _CalMode.pending) NxHeaderMenuItem(label: 'งานค้าง', icon: NxI.warningCircle, onTap: () => _setMode(_CalMode.pending)),
          NxHeaderMenuItem(
            label: 'เชื่อมต่อปฏิทิน (Google / Outlook)',
            icon: NxI.arrowsClockwise,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CalendarSyncScreen())),
          ),
          if (_mode == _CalMode.calendar && _view == CalView.day)
            NxHeaderMenuItem(
              label: _daySplit ? 'รวมเป็นคอลัมน์เดียว' : 'แยกคอลัมน์ตามคน',
              icon: NxI.users,
              onTap: _toggleDaySplit,
            ),
          NxHeaderMenuItem(
            label: _store.birthdays.enabled ? 'ซ่อนวันเกิดลูกค้า' : 'แสดงวันเกิดลูกค้า',
            icon: NxI.cake,
            onTap: () {
              _toggleBirthdays();
              setState(() {});
            },
          ),
        ],
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
            child: _showsToday || _mode != _CalMode.calendar
                ? const SizedBox.shrink()
                : Padding(padding: const EdgeInsets.only(bottom: 12, right: 6), child: CalTodayButton(onTap: _goToday)),
          ),
          NxCreateFab(onPressed: () => _create(_defaultStart(_date))),
        ],
      ),
      body: Column(
        children: [
          // View tabs with a sliding underline (ปี เดือน สัปดาห์ 3 วัน วัน รายการ).
          SizedBox(
            height: 42,
            // Slides left / right when the views don't fit (each tab keeps a comfortable size).
            child: TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.center,
              labelPadding: const EdgeInsets.symmetric(horizontal: 16),
              dividerColor: Colors.transparent,
              indicatorSize: TabBarIndicatorSize.label,
              labelStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
              unselectedLabelStyle: theme.textTheme.labelLarge,
              labelColor: cs.primary,
              unselectedLabelColor: cs.onSurfaceVariant,
              onTap: (i) => _setView(CalView.values[i]),
              tabs: [for (final v in CalView.values) Tab(key: ValueKey('cal-tab-${v.name}'), text: tr(v.label))],
            ),
          ),
          // Months loading under a view that already shows (grids stay; only a thin line).
          ValueListenableBuilder<bool>(
            valueListenable: _store.busy,
            builder: (context, busy, _) => NxRefreshBar(visible: busy && _view != CalView.list),
          ),
          Expanded(
            key: _bodyKey,
            child: ClipRect(
              // Pull down at the top of any view to reload (no refresh button).
              child: NxRefresh(
                notificationPredicate: (n) => n.depth <= 2,
                onRefresh: _reload,
                child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 340),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (current, previous) => Stack(children: [...previous, ?current]),
                transitionBuilder: (child, anim) {
                  final incoming = child.key == ValueKey(_viewKey);
                  final finer = _view.index > _prev.index;
                  final begin = incoming ? (_fromTile ? 0.35 : (finer ? 0.92 : 1.08)) : (finer ? 1.08 : 0.92);
                  return FadeTransition(
                    opacity: anim,
                    child: ScaleTransition(
                      alignment: incoming ? _zoomAt : Alignment.center,
                      scale: Tween<double>(begin: begin, end: 1).animate(anim),
                      child: child,
                    ),
                  );
                },
                child: KeyedSubtree(key: ValueKey(_viewKey), child: _buildView()),
              ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String get _viewKey => '${_view.name}-${_mode.name}-$_jump';

  Widget _buildView() {
    switch (_view) {
      case CalView.year:
        return CalYearView(
          store: _store,
          anchor: _date,
          onAnchor: (d) => setState(() => _date = d),
          onOpenMonth: (m, r) {
            final t = thaiNow();
            _date = m.year == t.year && m.month == t.month ? calDay(t) : m;
            _setView(CalView.month, from: r);
          },
        );
      case CalView.month:
        return CalMonthView(
          store: _store,
          selected: _date,
          onSelect: (d) => setState(() => _date = calDay(d)),
          onOpen: _open,
          onEventMenu: _eventMenu,
          onCreate: (d) => _create(_defaultStart(d)),
        );
      case CalView.week:
      case CalView.threeDay:
      case CalView.day:
        return CalTimeGrid(
          store: _store,
          view: _view,
          anchor: _date,
          onAnchor: (d) => setState(() => _date = calDay(d)),
          onOpen: _open,
          onCreateAt: (at, {bool allDay = false}) => _create(at),
          onReschedule: _reschedule,
          personColumns: _view == CalView.day ? _dayPeople : null,
          onCreateFor: (at, person) => _create(at, owner: person),
          onOpenDay: (d) {
            _date = d;
            _setView(CalView.day);
          },
        );
      case CalView.list:
        final searchBox = Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: TextField(
            key: const ValueKey('cal-search'),
            controller: _search,
            textInputAction: TextInputAction.search,
            onChanged: (v) {
              setState(() => _lq = _lq.copyWith(q: v.trim()));
              _store.refreshFilter();
            },
            decoration: InputDecoration(
              hintText: tr('ค้นหาชื่อนัด / สถานที่ / ลูกค้า'),
              prefixIcon: const Icon(NxI.magnifyingGlass, size: 20),
              isDense: true,
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(tooltip: tr('ล้าง'), 
                      icon: const Icon(NxI.x, size: 18),
                      onPressed: () {
                        _search.clear();
                        setState(() => _lq = _lq.copyWith(q: ''));
                        _store.refreshFilter();
                      },
                    ),
            ),
          ),
        );
        if (_mode == _CalMode.calendar) {
          return CalAgendaView(store: _store, anchor: _date, onOpen: _open, onEventMenu: _eventMenu, header: searchBox);
        }
        return FutureBuilder<List<CalEvent>>(
          future: _special,
          builder: (context, snap) {
            // Last copy of this list (switching modes) while the fresh one loads.
            final data = snap.data ?? NxSwrCache.instance.peek<List<CalEvent>>(_specialKey(_mode));
            if (snap.hasError && data == null) return Center(child: Text(tr(formatApiError(snap.error!))));
            if (data == null) return const NxSkeletonAgenda(key: ValueKey('cal-special-skeleton'));
            return NxRefreshOverlay(
              refreshing: !snap.hasData && !snap.hasError,
              child: CalAgendaView(
              store: _store,
              anchor: _date,
              events: [for (final e in data) if (_passes(e)) e],
              onOpen: _open,
              onEventMenu: _eventMenu,
              header: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: InputChip(
                    key: const ValueKey('cal-special-chip'),
                    avatar: Icon(_mode == _CalMode.incoming ? NxI.clockCountdown : NxI.warningCircle, size: 16),
                    label: Text(tr(switch (_mode) {
                      _CalMode.incoming => 'งานใกล้ถึง',
                      _CalMode.due => 'ของฉัน · ${_kDueLabel[_due] ?? ''}',
                      _ => 'งานค้าง',
                    })),
                    onDeleted: () => _setMode(_CalMode.calendar),
                  ),
                ),
              ),
            ),
            );
          },
        );
    }
  }
}
