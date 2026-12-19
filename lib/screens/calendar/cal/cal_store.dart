import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../../services/api_client.dart';
import 'cal_birthdays.dart';
import 'cal_model.dart';

/// Activities for the calendar, loaded a month at a time and cached, so
/// moving between views/periods only fetches what is missing.
class CalStore extends ChangeNotifier {
  CalStore(this._api, {String? scope}) : birthdays = CalBirthdays(_api, scope: scope) {
    birthdays.addListener(notifyListeners);
  }

  final ApiClient _api;

  /// Customer birthdays (Lead / Contact / Account) shown alongside activities.
  final CalBirthdays birthdays;

  /// Tapping a birthday anywhere in the calendar opens its card.
  void Function(CalBirthday b, DateTime day, Rect? anchor)? onBirthday;

  void openBirthday(BuildContext context, CalBirthday b, DateTime day) {
    final box = context.findRenderObject() as RenderBox?;
    onBirthday?.call(b, day, box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size);
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    birthdays.removeListener(notifyListeners);
    birthdays.dispose();
    busy.dispose();
    super.dispose();
  }

  /// Month loads can finish after the calendar is gone (business switched).
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }
  final Map<String, List<CalEvent>> _months = {};
  final Set<String> _loading = {};
  Object? error;

  /// Applied to every view (search / mine / type / status).
  bool Function(CalEvent e)? filter;

  /// Ask the server for "ของฉัน" only (`mine=1`: responsible + participant in
  /// this business). Change it, then [reload].
  bool mine = true;

  /// Bumped by [reload]: a month request from before it is dropped.
  int _gen = 0;

  bool hasEvent(String id) => _months.values.any((l) => l.any((e) => e.id == id));

  static const cols = 'id,subject,date_start,date_end,status,activitytype,location,checkindate,checkoutdate,'
      'smownerid,account_name,contact_name,related_module,related_id,all_day,due_date,attendees,external_source,is_private,label_id';

  static String _mk(DateTime d) => '${d.year}-${d.month}';

  bool get loading => _loading.isNotEmpty;

  /// Months are loading (for a thin progress line). Set after the frame: views
  /// ask for months while they build.
  final ValueNotifier<bool> busy = ValueNotifier(false);

  void _syncBusy() => SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) busy.value = loading;
      });
  bool hasMonth(DateTime d) => _months.containsKey(_mk(d));

  /// Loads every month touching [from]…[to] that is not cached yet.
  Future<void> ensure(DateTime from, DateTime to) async {
    final want = <DateTime>[];
    for (var m = DateTime(from.year, from.month); !m.isAfter(DateTime(to.year, to.month)); m = DateTime(m.year, m.month + 1)) {
      final k = _mk(m);
      if (!_months.containsKey(k) && !_loading.contains(k)) want.add(m);
    }
    if (birthdays.enabled && !birthdays.loaded) birthdays.load(); // once, in the background
    if (want.isEmpty) return;
    for (final m in want) {
      _loading.add(_mk(m));
    }
    _syncBusy();
    // Views call this while building: only notify once data has arrived.
    await Future.wait([for (final m in want) _loadMonth(m)]);
    _syncBusy();
    notifyListeners();
  }

  Future<List<CalEvent>> _fetchMonth(DateTime m) async {
    final page = await _api.getEntityList('activity', limit: 500, extra: {
      'cols': cols,
      'sort': 'date_start',
      'order': 'asc',
      'calendar_from': calKey(DateTime(m.year, m.month, 1)),
      'calendar_to': calKey(DateTime(m.year, m.month + 1, 0)),
      if (mine) 'mine': '1',
    });
    return [for (final r in page.items) ?CalEvent.from(r)];
  }

  Future<void> _loadMonth(DateTime m) async {
    final k = _mk(m);
    final gen = _gen;
    try {
      final list = await _fetchMonth(m);
      if (gen != _gen) return; // reloaded meanwhile (filter / business changed)
      _months[k] = list;
      error = null;
    } catch (e) {
      if (gen == _gen) error = e;
    } finally {
      if (gen == _gen) _loading.remove(k);
    }
  }

  /// Realtime change / pull to refresh / "ของฉัน" toggled: fetches [from]…[to]
  /// again and swaps the months in when they arrive — what is on screen stays
  /// until then (no empty flash), and a failed fetch keeps the old copy.
  Future<void> reload(DateTime from, DateTime to) async {
    final gen = ++_gen;
    _loading.clear();
    final months = <DateTime>[
      for (var m = DateTime(from.year, from.month); !m.isAfter(DateTime(to.year, to.month)); m = DateTime(m.year, m.month + 1)) m,
    ];
    for (final m in months) {
      _loading.add(_mk(m));
    }
    _syncBusy();
    final fresh = <String, List<CalEvent>>{};
    Object? failed;
    await Future.wait([
      for (final m in months)
        _fetchMonth(m).then((l) => fresh[_mk(m)] = l).catchError((Object e) {
          failed = e;
          return const <CalEvent>[];
        }),
      if (birthdays.enabled) birthdays.load(force: true),
    ]);
    if (gen != _gen || _disposed) return;
    _loading.clear();
    if (failed == null) {
      // Months outside the range belong to the old filter → fetched again when shown.
      _months
        ..clear()
        ..addAll(fresh);
    } else {
      _months.addAll(fresh);
    }
    error = failed;
    _syncBusy();
    notifyListeners();
  }

  Iterable<CalEvent> get _all sync* {
    final seen = <String>{};
    for (final l in _months.values) {
      for (final e in l) {
        if (e.id.isNotEmpty && !seen.add(e.id)) continue; // a multi-month event appears in each month
        if (filter == null || filter!(e)) yield e;
      }
    }
  }

  /// Loaded events in [from, to) before [filter] (the filter sheet counts with this).
  List<CalEvent> rawBetween(DateTime from, DateTime to) {
    final seen = <String>{};
    return [
      for (final l in _months.values)
        for (final e in l)
          if ((e.id.isEmpty || seen.add(e.id)) && e.start.isBefore(to) && e.end.isAfter(from)) e,
    ];
  }

  /// Events touching [day], all-day first then by start.
  List<CalEvent> on(DateTime day) {
    final l = [for (final e in _all) if (e.on(day)) e];
    l.sort((a, b) {
      if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
      return a.start.compareTo(b.start);
    });
    return l;
  }

  /// Events touching [from, to).
  List<CalEvent> between(DateTime from, DateTime to) {
    final l = [for (final e in _all) if (e.start.isBefore(to) && e.end.isAfter(from)) e];
    l.sort((a, b) => a.start.compareTo(b.start));
    return l;
  }

  /// Number of events per day key in [month].
  Map<String, int> countsIn(DateTime month) {
    final out = <String, int>{};
    final first = DateTime(month.year, month.month, 1);
    final last = DateTime(month.year, month.month + 1, 1);
    for (final e in _all) {
      if (!e.start.isBefore(last) || !e.end.isAfter(first)) continue;
      for (var d = calDay(e.start.isBefore(first) ? first : e.start); d.isBefore(last) && d.isBefore(e.end); d = d.add(const Duration(days: 1))) {
        out.update(calKey(d), (v) => v + 1, ifAbsent: () => 1);
      }
    }
    return out;
  }

  /// Optimistic local change (drag / resize) — replaces by id.
  void replace(CalEvent e) {
    for (final l in _months.values) {
      final i = l.indexWhere((x) => x.id == e.id);
      if (i >= 0) l[i] = e;
    }
    notifyListeners();
  }

  void refreshFilter() => notifyListeners();
}
