import 'dart:convert';

import 'cal_model.dart';

/// Day view, one column per person (as in Google Calendar).
class CalPersonColumn {
  CalPersonColumn({required this.id, required this.name, this.photo, List<CalEvent>? events}) : events = events ?? [];
  final String id;
  final String name;
  final String? photo;
  final List<CalEvent> events;
}

String _id(Object? v) {
  final n = num.tryParse('${v ?? ''}'.trim())?.toInt();
  return n != null && n > 0 ? '$n' : '';
}

/// User ids invited to [e] (attendees: list or JSON string).
List<String> calAttendeeUserIds(CalEvent e) {
  Object? v = e.raw['attendees'];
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
    final id = a is Map ? _id(a['user_id']) : '';
    if (id.isNotEmpty && !out.contains(id)) out.add(id);
  }
  return out;
}

/// Owner first, then invited users (no duplicates).
List<String> calEventPersonIds(CalEvent e) {
  final out = <String>[];
  final owner = _id(e.raw['smownerid']);
  if (owner.isNotEmpty) out.add(owner);
  for (final id in calAttendeeUserIds(e)) {
    if (!out.contains(id)) out.add(id);
  }
  return out;
}

String calPersonName(Map<String, dynamic>? u, String id) {
  if (u == null) return '#$id';
  final n = [u['first_name'], u['last_name']].where((e) => e != null && '$e'.trim().isNotEmpty).join(' ').trim();
  if (n.isNotEmpty) return n;
  final alt = '${u['user_name'] ?? u['email1'] ?? u['email'] ?? ''}'.trim();
  return alt.isNotEmpty ? alt : '#$id';
}

/// Columns for one day, or `[]` when fewer than 2 people (no split).
///
/// [people]: chosen people (the "ผู้รับผิดชอบ เป็น" filter). Empty → the
/// owners that really have something that day. [me] is always first.
List<CalPersonColumn> calPersonColumns({
  required List<CalEvent> events,
  required String me,
  List<String> people = const [],
  List<Map<String, dynamic>> users = const [],
  String? Function(Map<String, dynamic> u)? photoOf,
}) {
  final ids = <String>[];
  void add(String id) {
    if (id.isNotEmpty && !ids.contains(id)) ids.add(id);
  }

  if (people.isNotEmpty) {
    if (people.contains(me)) add(me);
    for (final p in people) {
      add(_id(p));
    }
  } else {
    add(_id(me));
    for (final e in events) {
      add(_id(e.raw['smownerid']));
    }
  }
  if (ids.length < 2) return const [];
  final byUser = {for (final u in users) _id(u['id']): u};
  final cols = [
    for (final id in ids)
      CalPersonColumn(
        id: id,
        name: calPersonName(byUser[id], id),
        photo: byUser[id] == null ? null : photoOf?.call(byUser[id]!),
      ),
  ];
  final byId = {for (final c in cols) c.id: c};
  for (final e in events) {
    final pids = calEventPersonIds(e).where(byId.containsKey).toList();
    if (pids.isEmpty) {
      // No owner (e.g. holiday) → every column; owner not shown → first
      // column so nothing disappears from the day.
      if (_id(e.raw['smownerid']).isEmpty) {
        for (final c in cols) {
          c.events.add(e);
        }
      } else {
        cols.first.events.add(e);
      }
      continue;
    }
    for (final id in pids) {
      byId[id]!.events.add(e);
    }
  }
  return cols;
}

/// "สมชาย ใจดี" → "สใ".
String calInitials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  final a = parts[0].characters1;
  final b = parts.length > 1 ? parts[1].characters1 : '';
  return (a + b).toUpperCase();
}

extension on String {
  String get characters1 => isEmpty ? '' : String.fromCharCode(runes.first);
}
