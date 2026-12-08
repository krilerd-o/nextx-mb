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
