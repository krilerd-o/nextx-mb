import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/activity_guests.dart' show activityStatusLabel, activityTypeLabel, kActivityTypes;
import '../../../core/i18n.dart';
import '../../../core/thai_time.dart';
import '../../../widgets/app_bottom_sheet.dart';
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_filter_parts.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_list_toolbar.dart';
import 'cal_model.dart';

/// Calendar filters like the web's UI 3.0 (`calendarQuickFilters.js` +
/// `CalendarFilterPanel.jsx`): quick filters that must all match, then field
/// rules (person / type / status / label / when) that can be "เป็น" or "ไม่ใช่".
abstract final class CalF {
  static const quick = 'quick';
  static const when = 'when';
  static const owner = 'owner';
  static const type = 'type';
  static const status = 'status';
  static const label = 'label';
  static const checkin = 'checkin';

  /// Fields whose rule is "ไม่ใช่" (values = field keys).
  static const not = 'not';

  static const fields = [owner, type, status, label];
}

const kCalQuick = <(String, String, IconData, Color)>[
  ('mine', 'ของฉัน', NxI.user, Color(0xFF4F46E5)),
  ('invited', 'ถูกเชิญ', NxI.users, Color(0xFF0EA5E9)),
  ('today', 'วันนี้', NxI.sun, Color(0xFFD97706)),
  ('overdue', 'เกินกำหนด', NxI.warningCircle, Color(0xFFDC2626)),
  ('open', 'ยังไม่เสร็จ', NxI.circle, Color(0xFF6366F1)),
  ('synced', 'ซิงก์มา', NxI.arrowsClockwise, Color(0xFF059669)),
  ('private', 'ส่วนตัว', NxI.lock, Color(0xFF64748B)),
];

const kCalWhen = <(String, String)>[
  ('overdue', 'ที่ผ่านมา'),
  ('today', 'วันนี้'),
  ('week', '7 วันข้างหน้า'),
  ('later', 'หลังจากนั้น'),
];

/// The web's four statuses; older values fold into them (Held = Completed …).
const kCalStatusValues = ['Planned', 'In Progress', 'Completed', 'Cancelled'];

String calStatusGroup(String s) => switch (s.trim().toLowerCase()) {
      'completed' || 'held' || 'done' => 'Completed',
      'planned' || 'not started' || '' => 'Planned',
      'in progress' => 'In Progress',
      'cancelled' || 'canceled' || 'not held' => 'Cancelled',
      _ => s.trim(),
    };

bool _closed(CalEvent e) {
  final g = calStatusGroup(e.status);
  return g == 'Completed' || g == 'Cancelled';
}

/// User ids in an attendees list (JSON string or list); [skipDeclined] drops
/// people who answered "declined" (they are not participants).
List<String> _attendeeIds(Object? raw, {bool skipDeclined = false}) {
  Object? v = raw;
  if (v is String && v.trim().startsWith('[')) {
    try {
      v = jsonDecode(v);
    } catch (_) {
      return const [];
    }
  }
  if (v is! List) return const [];
  final out = <String>[];
  for (final a in v) {
    if (a is Map) {
      if (skipDeclined && '${a['response'] ?? a['rsvp'] ?? ''}'.toLowerCase() == 'declined') continue;
      out.add('${a['user_id'] ?? ''}');
    } else {
      out.add('$a');
    }
  }
  return out;
}

/// ของฉัน = ฉันเป็นผู้รับผิดชอบ หรือ ผู้เข้าร่วม (ไม่นับที่ตอบปฏิเสธ) — same as the server's `mine=1`.
bool calIsMine(CalEvent e, String me) =>
    me.isNotEmpty && ('${e.raw['smownerid'] ?? ''}' == me || _attendeeIds(e.raw['attendees'], skipDeclined: true).contains(me));

/// The server can filter "ของฉัน" itself (`mine=1`, also counts guest rows).
bool calWantsServerMine(NxListQuery q) => q.has(CalF.quick, 'mine');

/// Realtime `calendar:activity_upsert`: reload only when it touches me (when
/// showing mine) or an activity on screen. Old servers send no `user_ids` → reload.
bool calLiveTouches(Map<String, dynamic> data, {required String me, required bool serverMine, required bool Function(String id) shown}) {
  final ids = data['user_ids'];
  if (ids is! List) return true;
  final id = '${data['activity_id'] ?? ''}';
  if (id.isNotEmpty && shown(id)) return true;
  if (!serverMine) return true;
  return ids.map((x) => '$x').contains(me);
}

int _dayDiff(DateTime a, DateTime today) => calDay(a).difference(calDay(today)).inDays;

/// Does [e] pass every quick filter and field rule of [q] (and its search text)?
bool calMatches(CalEvent e, NxListQuery q, {required String me, DateTime? now, bool serverMine = false}) {
  final at = now ?? thaiNow();
  final text = q.q.trim().toLowerCase();
  if (text.isNotEmpty) {
    final r = e.raw;
    final hay = '${e.title} ${e.location} ${r['account_name'] ?? ''} ${r['contact_name'] ?? ''}'.toLowerCase();
    if (!hay.contains(text)) return false;
  }
  final owner = '${e.raw['smownerid'] ?? ''}';
  for (final id in q.values(CalF.quick)) {
    final ok = switch (id) {
      'mine' => serverMine || calIsMine(e, me),
      'invited' => owner != me && _attendeeIds(e.raw['attendees']).contains(me),
      'today' => e.on(calDay(at)),
      'overdue' => e.end.isBefore(at) && !_closed(e),
      'open' => !_closed(e),
      'synced' => '${e.raw['external_source'] ?? ''}'.trim().isNotEmpty && '${e.raw['external_source']}' != 'null',
      'private' => '${e.raw['is_private'] ?? ''}' == '1' || e.raw['is_private'] == true,
      _ => true,
    };
    if (!ok) return false;
  }
  final when = q.values(CalF.when);
  if (when.isNotEmpty) {
    final n = _dayDiff(e.start, at);
    final hit = (when.contains('overdue') && n < 0) || (when.contains('today') && n == 0) || (when.contains('week') && n >= 0 && n <= 7) || (when.contains('later') && n > 7);
    if (!hit) return false;
  }
  for (final f in CalF.fields) {
    final values = q.values(f);
    if (values.isEmpty) continue;
    final hit = switch (f) {
      CalF.owner => values.contains(owner),
      CalF.type => values.map((v) => v.toLowerCase()).contains(e.type.toLowerCase()),
      CalF.status => values.contains(calStatusGroup(e.status)),
      CalF.label => values.contains('${e.raw['label_id'] ?? ''}'),
      _ => true,
    };
    if (hit == q.has(CalF.not, f)) return false;
  }
  final ci = q.values(CalF.checkin);
  if (ci.isNotEmpty && !((ci.contains('done') && e.checkedIn) || (ci.contains('not') && !e.checkedIn))) return false;
  return true;
}

/// Number of chosen conditions (the header badge): "ไม่ใช่" markers do not count.
int calFilterCount(NxListQuery q) => q.activeFilterCount - q.values(CalF.not).length;

/// Filters as JSON for the device (remembered per business).
/// First open (nothing saved yet) → "ของฉัน", like the web calendar.
const kCalDefaultFilter = NxListQuery(filters: {CalF.quick: {'mine'}});

String calFilterToJson(NxListQuery q) => jsonEncode({for (final e in q.filters.entries) if (e.value.isNotEmpty) e.key: e.value.toList()});

NxListQuery calFilterFromJson(String? raw) {
  if (raw == null || raw.isEmpty) return const NxListQuery();
  try {
    final m = jsonDecode(raw);
    if (m is! Map) return const NxListQuery();
    return NxListQuery(filters: {
      for (final e in m.entries)
        if (e.value is List) '${e.key}': {for (final v in e.value as List) '$v'},
    });
  } catch (_) {
    return const NxListQuery();
  }
}

/// People and labels the sheet offers.
class CalFilterData {
  const CalFilterData({this.users = const [], this.labels = const [], this.types = const [], this.me = ''});
  final List<Map<String, dynamic>> users;
  final List<Map<String, dynamic>> labels;

  /// Types seen in the loaded appointments (added to the standard ones).
  final List<String> types;
  final String me;
}

String _userName(Map<String, dynamic> u) {
  final n = [u['first_name'], u['last_name']].where((e) => e != null && '$e'.trim().isNotEmpty).join(' ').trim();
  return n.isNotEmpty ? n : '${u['user_name'] ?? u['email1'] ?? u['email'] ?? '#${u['id']}'}';
}

Color _hex(Object? v, Color fallback) {
  final s = '${v ?? ''}'.replaceAll('#', '').trim();
  final n = int.tryParse(s.length == 6 ? 'FF$s' : s, radix: 16);
  return n == null ? fallback : Color(n);
}

Future<NxListQuery?> showCalFilterSheet(
  BuildContext context, {
  required NxListQuery query,
  required CalFilterData data,
  required int Function(NxListQuery q) count,
}) {
  return showNxSnapSheet<NxListQuery>(
    context: context,
    title: 'ตัวกรอง',
    snaps: const [0.72, 0.92],
    builder: (ctx, controller) => _CalFilterSheet(query: query, data: data, count: count, controller: controller),
  );
}

class _CalFilterSheet extends StatefulWidget {
  const _CalFilterSheet({required this.query, required this.data, required this.count, required this.controller});
  final NxListQuery query;
  final CalFilterData data;
  final int Function(NxListQuery q) count;
  final ScrollController controller;

  @override
  State<_CalFilterSheet> createState() => _CalFilterSheetState();
}

class _CalFilterSheetState extends State<_CalFilterSheet> {
  late NxListQuery _q = widget.query;

  NxListQuery _with(String key, Set<String> values, [NxListQuery? from]) {
    final next = {...(from ?? _q).filters};
    if (values.isEmpty) {
      next.remove(key);
    } else {
      next[key] = values;
    }
    return (from ?? _q).copyWith(filters: next);
  }

  void _toggle(String key, String v) {
    final s = {..._q.values(key)};
    s.contains(v) ? s.remove(v) : s.add(v);
    setState(() => _q = _with(key, s));
  }

  void _setField(String f, Set<String> values, bool negated) {
    var q = _with(f, values);
    final nots = {...q.values(CalF.not)};
    negated && values.isNotEmpty ? nots.add(f) : nots.remove(f);
    q = _with(CalF.not, nots, q);
    setState(() => _q = q);
  }

  List<NxPickOption> _options(String f) {
    final d = widget.data;
    switch (f) {
      case CalF.owner:
        final users = [...d.users]..sort((a, b) {
            if ('${a['id']}' == d.me) return -1;
            if ('${b['id']}' == d.me) return 1;
            return _userName(a).toLowerCase().compareTo(_userName(b).toLowerCase());
          });
        return [
          for (final u in users)
            NxPickOption(
              '${u['id']}',
              '${u['id']}' == d.me ? '${_userName(u)} (${tr('ฉัน')})' : _userName(u),
              raw: true,
              leading: NxAvatar(label: _userName(u), size: 30, imageUrl: nxUserPhotos['${u['id']}']),
            ),
        ];
      case CalF.type:
        final types = {...kActivityTypes, ...d.types.where((t) => t.trim().isNotEmpty)}.toList();
        return [for (final t in types) NxPickOption(t, activityTypeLabel(t), leading: Icon(_typeIcon(t), size: 20))];
      case CalF.status:
        return [
          for (final s in kCalStatusValues)
            NxPickOption(s, activityStatusLabel(s), leading: Container(width: 12, height: 12, decoration: BoxDecoration(color: calStatusColor(s), shape: BoxShape.circle))),
        ];
      case CalF.label:
        return [
          for (final l in d.labels)
            NxPickOption(
              '${l['id']}',
              '${l['name'] ?? ''}',
              raw: true,
              leading: Container(width: 12, height: 12, decoration: BoxDecoration(color: _hex(l['color'], Colors.grey), shape: BoxShape.circle)),
            ),
        ];
    }
    return const [];
  }

  static IconData _typeIcon(String t) => switch (t) {
        'Visit' => NxI.mapPin,
        'Call' => NxI.phone,
        'Meeting' => NxI.users,
        'Task' => NxI.checkSquare,
        'Education' => NxI.bookOpen,
        'Personal' => NxI.user,
        _ => NxI.calendarBlank,
      };

  String _label(String f, String v) {
    final d = widget.data;
    return switch (f) {
      CalF.owner => (() {
          final u = d.users.where((u) => '${u['id']}' == v).firstOrNull;
          return u == null ? (v == d.me ? tr('ฉัน') : '#$v') : _userName(u);
        })(),
      CalF.type => tr(activityTypeLabel(v)),
      CalF.status => tr(activityStatusLabel(v)),
      CalF.label => '${d.labels.where((l) => '${l['id']}' == v).firstOrNull?['name'] ?? v}',
      _ => v,
    };
  }

  Future<void> _pick(String f, String title) async {
    final r = await showNxOptionPicker(context, title: title, options: _options(f), selected: _q.values(f), negatable: true, negated: _q.has(CalF.not, f));
    if (r != null) _setField(f, r.$1, r.$2);
  }

  @override
  Widget build(BuildContext context) {
    final fields = <(String, IconData, String)>[
      (CalF.owner, NxI.user, 'ผู้รับผิดชอบ'),
      (CalF.type, NxI.squaresFour, 'ประเภท'),
      (CalF.status, NxI.chartPie, 'สถานะ'),
      if (widget.data.labels.isNotEmpty) (CalF.label, NxI.tag, 'ป้ายกำกับ'),
    ];
    final n = calFilterCount(_q);
    return Column(children: [
      Expanded(
        child: ListView(
          controller: widget.controller,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          children: [
            NxFilterSection(
              title: 'ตัวกรองด่วน',
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (id, label, icon, color) in kCalQuick)
                  NxPillChoice(key: ValueKey('calf-quick-$id'), label: label, icon: icon, color: color, on: _q.has(CalF.quick, id), onTap: () => _toggle(CalF.quick, id)),
              ]),
            ),
            NxFilterSection(
              title: 'วันที่นัด',
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (id, label) in kCalWhen)
                  NxPillChoice(key: ValueKey('calf-when-$id'), label: label, on: _q.has(CalF.when, id), onTap: () => _toggle(CalF.when, id)),
              ]),
            ),
            NxFilterSection(
              title: 'กรองตาม',
              child: NxFilterFieldCard(children: [
                for (final (f, icon, title) in fields)
                  NxFilterFieldRow(
                    key: ValueKey('calf-field-$f'),
                    icon: icon,
                    title: title,
                    summary: nxFilterSummary(_q.values(f), (v) => _label(f, v), negated: _q.has(CalF.not, f)),
                    active: _q.values(f).isNotEmpty,
                    negated: _q.has(CalF.not, f),
                    onTap: () => _pick(f, title),
                    onClear: () => _setField(f, {}, false),
                  ),
              ]),
            ),
            NxFilterSection(
              title: 'เช็คอิน',
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                NxPillChoice(key: const ValueKey('calf-checkin-done'), label: 'เช็คอินแล้ว', icon: NxI.mapPin, on: _q.has(CalF.checkin, 'done'), onTap: () => setState(() => _q = _with(CalF.checkin, _q.has(CalF.checkin, 'done') ? {} : {'done'}))),
                NxPillChoice(key: const ValueKey('calf-checkin-not'), label: 'ยังไม่เช็คอิน', on: _q.has(CalF.checkin, 'not'), onTap: () => setState(() => _q = _with(CalF.checkin, _q.has(CalF.checkin, 'not') ? {} : {'not'}))),
              ]),
            ),
          ],
        ),
      ),
      NxFilterFooter(
        onClear: n == 0 ? null : () => setState(() => _q = NxListQuery(q: _q.q)),
        onApply: () => Navigator.of(context).pop(_q),
        count: widget.count(_q),
        unit: 'นัดหมาย',
      ),
    ]);
  }
}

/// Saved filters for this account + business; an older per-user value is used
/// once unless it was empty (that switched "ของฉัน" off everywhere). An empty
/// saved value falls back to the "ของฉัน" default. Null = nothing saved.
NxListQuery? calReadSavedFilter(dynamic prefs, String key, String legacyKey) {
  String? raw = prefs.getString(key) as String?;
  if (raw == null && legacyKey != key) {
    final old = prefs.getString(legacyKey) as String?;
    if (old != null && calFilterFromJson(old).activeFilterCount > 0) raw = old;
  }
  if (raw == null) return null;
  final q = calFilterFromJson(raw);
  return q.activeFilterCount > 0 ? q : kCalDefaultFilter;
}
