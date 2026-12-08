import 'thai_time.dart';
import 'workspace_models.dart';

/// Weekly Follow rules, same as the web (`weeklyFollowRules.js`):
/// - a card sits on its Start Date only (End / Due never place it);
/// - "ค้าง" (Remain): not done, and no Start Date or one before the week on screen;
/// - a drop on a day sets Start Date (End moves with it only when it would end before
///   the new start); a drop on Remain clears Start Date.

/// The Monday of [d]'s week (a date with no time).
DateTime wsMondayOf(DateTime d) => DateTime(d.year, d.month, d.day - (d.weekday - 1));

/// `YYYY-MM-DD` of a day.
String wsYmd(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// A date / timestamp as its Thai calendar day (`YYYY-MM-DD`), or null.
String? wsDayOf(dynamic raw) {
  if (raw == null || '$raw'.trim().isEmpty) return null;
  final d = parseThai(raw);
  return d == null ? null : wsYmd(d);
}

/// Start Date as `YYYY-MM-DD` (or null).
String? wsStartDay(Map<String, dynamic> item) => wsDayOf(item['start_date']);

/// Column key of the Remain column.
const kWsRemain = 'remain';

/// [kWsRemain], a day of the week (`YYYY-MM-DD`), or null (not on this week).
String? wsWeekPlacement(Map<String, dynamic> item, {required String from, required String to, required bool done}) {
  final start = wsStartDay(item);
  if (start != null && start.compareTo(from) >= 0 && start.compareTo(to) <= 0) return start;
  if (done) return null;
  if (start == null || start.compareTo(from) < 0) return kWsRemain;
  return null;
}

/// Fields to save when [item] is dropped on [day] (`YYYY-MM-DD`; null = Remain), or null when nothing changes.
Map<String, dynamic>? wsReschedulePatch(Map<String, dynamic> item, String? day) {
  final start = wsStartDay(item);
  if (day == null) return start == null ? null : {'start_date': null};
  if (start == day) return null;
  final end = wsDayOf(item['end_date']);
  return {'start_date': day, if (end != null && end.compareTo(day) < 0) 'end_date': day};
}

/// Hidden in the week board (as on the web): checklist rows and cancelled work.
bool wsWeekHidden(Map<String, dynamic> item, Map<String, WsStatus> statuses) {
  if ('${item['type'] ?? ''}'.toLowerCase() == 'checklist') return true;
  final s = statuses['${item['status_id']}'];
  if (s != null) return s.isCancelled;
  final label = '${item['status_label_th'] ?? ''} ${item['status_label_en'] ?? ''} ${item['status_name'] ?? ''}'.toLowerCase();
  return label.contains('ยกเลิก') || label.contains('cancel');
}

/// Day colours Monday → Sunday (light fill / ink), as the web's weekly view.
const kWsWeekColors = [0xFFFEF3C7, 0xFFFCE7F3, 0xFFD1FAE5, 0xFFFFEDD5, 0xFFDBEAFE, 0xFFEDE9FE, 0xFFFEE2E2];
const kWsWeekInk = [0xFFB45309, 0xFFBE185D, 0xFF047857, 0xFFC2410C, 0xFF1D4ED8, 0xFF6D28D9, 0xFFB91C1C];

// ── Weekly Follow extras (same data as the web: GET /api/workspace/weekly + /worklogs)

/// `#rrggbb` → ARGB, or [fallback].
int wsHexColor(dynamic raw, int fallback) {
  final h = '${raw ?? ''}'.replaceAll('#', '');
  final v = h.length == 6 ? int.tryParse(h, radix: 16) : null;
  return v == null ? fallback : 0xFF000000 | v;
}

String wsHexOf(int argb) => '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// A weekly label (ป้ายงาน: OT, งานแทรก…) or a day type (ประกาศวัน: ลาป่วย…).
class WsWeekTag {
  const WsWeekTag({required this.id, required this.name, required this.color});
  final String id;
  final String name;
  final int color;

  factory WsWeekTag.fromJson(Map m, {int fallback = 0xFF64748B}) =>
      WsWeekTag(id: '${m['id']}', name: '${m['name'] ?? ''}', color: wsHexColor(m['color'], fallback));
}

/// Where a card was put by hand: its person, day (`YYYY-MM-DD` or `remain`) and place.
typedef WsWeekRank = ({String user, String bucket, int order});

/// Key of a card across boards: `board:kind:id` ([board] when the card has no `board_id`).
String wsWeekItemKey(Map<String, dynamic> it, [String? board]) =>
    '${it['board_id'] ?? board ?? ''}:${it['_kind'] == 'epic' || it['item_type'] == 'epic' ? 'epic' : 'task'}:${it['id']}';

/// The week's shared data from the web's Weekly Follow.
class WsWeekExtras {
  WsWeekExtras({
    this.showWeekend,
    this.dayColors = const {},
    this.settings = const {},
    this.labels = const [],
    this.dayTypes = const [],
    Map<String, String>? notes,
    Map<String, List<String>>? itemLabels,
    Map<String, String>? marks,
    Map<String, WsWeekRank>? ranks,
  })  : notes = notes ?? {},
        itemLabels = itemLabels ?? {},
        marks = marks ?? {},
        ranks = ranks ?? {};

  /// The user's (or team's) weekend switch on the web; null = unknown.
  final bool? showWeekend;

  /// `mon`…`sun`, `remain` → fill colour.
  final Map<String, int> dayColors;

  /// Raw settings (sent back whole when the weekend switch changes).
  final Map<String, dynamic> settings;
  List<WsWeekTag> labels;
  List<WsWeekTag> dayTypes;

  /// `user:YYYY-MM-DD` → note.
  final Map<String, String> notes;

  /// [wsWeekItemKey] → label ids.
  final Map<String, List<String>> itemLabels;

  /// `user:YYYY-MM-DD` → day type id.
  final Map<String, String> marks;

  /// [wsWeekItemKey] → rank.
  final Map<String, WsWeekRank> ranks;

  static const dayKeys = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

  factory WsWeekExtras.fromJson(Map<String, dynamic> d) {
    List<Map> rows(String k) => [for (final r in (d[k] is List ? d[k] as List : const [])) if (r is Map) r];
    final s = d['settings'] is Map ? Map<String, dynamic>.from(d['settings'] as Map) : <String, dynamic>{};
    final colors = s['day_colors'] is Map ? s['day_colors'] as Map : const {};
    final itemLabels = <String, List<String>>{};
    for (final r in rows('item_labels')) {
      (itemLabels['${r['board_id']}:${r['item_kind']}:${r['item_id']}'] ??= []).add('${r['label_id']}');
    }
    return WsWeekExtras(
      showWeekend: s.containsKey('show_weekend') ? s['show_weekend'] == true : null,
      dayColors: {
        for (final k in [...dayKeys, 'remain'])
          if (colors[k] != null && wsHexColor(colors[k], 0) != 0) k: wsHexColor(colors[k], 0),
      },
      settings: s,
      labels: [for (final r in rows('labels')) WsWeekTag.fromJson(r)],
      dayTypes: [for (final r in rows('day_types')) WsWeekTag.fromJson(r, fallback: 0xFFFDBA74)],
      notes: {
        for (final r in rows('notes'))
          if ('${r['note'] ?? ''}'.trim().isNotEmpty) '${r['user_id']}:${'${r['plan_date']}'.substring(0, 10)}': '${r['note']}',
      },
      itemLabels: itemLabels,
      marks: {for (final r in rows('day_marks')) '${r['user_id']}:${'${r['plan_date']}'.substring(0, 10)}': '${r['day_type_id']}'},
      ranks: {
        for (final r in rows('item_ranks'))
          '${r['board_id']}:${r['item_kind']}:${r['item_id']}': (user: '${r['user_id']}', bucket: '${r['bucket']}', order: wsInt(r['sort_order']) ?? 0),
      },
    );
  }

  WsWeekTag? dayType(String? id) => id == null ? null : dayTypes.where((t) => t.id == id).firstOrNull;
  WsWeekTag? label(String id) => labels.where((t) => t.id == id).firstOrNull;
}

/// Cards of one day (or Remain) in the web's order: placed by hand first (for the card's own
/// person and this day), then the rest — Remain newest first, days by item number, newest first.
List<Map<String, dynamic>> wsWeekOrder(List<Map<String, dynamic>> items, String bucket, Map<String, WsWeekRank> ranks, {String? board}) {
  final ranked = <(Map<String, dynamic>, int)>[];
  final rest = <Map<String, dynamic>>[];
  for (final it in items) {
    final r = ranks[wsWeekItemKey(it, board)];
    if (r != null && r.bucket == bucket && r.user == '${wsInt(it['assignee_id']) ?? 0}') {
      ranked.add((it, r.order));
    } else {
      rest.add(it);
    }
  }
  ranked.sort((a, b) => a.$2.compareTo(b.$2));
  int no(Map<String, dynamic> it) => wsInt(it['item_no']) ?? 0;
  rest.sort((a, b) {
    if (bucket == kWsRemain) {
      final d = '${b['updated_at'] ?? b['created_at'] ?? ''}'.compareTo('${a['updated_at'] ?? a['created_at'] ?? ''}');
      if (d != 0) return d;
    }
    return no(b).compareTo(no(a));
  });
  return [for (final r in ranked) r.$1, ...rest];
}

/// Owner of a card's place (the web's row): its assignee, or `0`.
String wsWeekOwner(Map<String, dynamic> it) => '${wsInt(it['assignee_id']) ?? 0}';

/// [ordered] (one day, as now shown) as the rank lists to save: owner → cards in order.
Map<String, List<Map<String, dynamic>>> wsWeekRankGroups(List<Map<String, dynamic>> ordered) {
  final out = <String, List<Map<String, dynamic>>>{};
  for (final it in ordered) {
    (out[wsWeekOwner(it)] ??= []).add(it);
  }
  return out;
}
