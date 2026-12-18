/// Camp auto presence — the same rule as the server (`campChatRules.js`)
/// and the web (`campPresence.js`), so app and web always show the same dot.
///
/// * Auto mode (no live leave/busy status, not a hand-set "away"): online
///   while the person used Camp in the last 2 hours, then away.
/// * A hand-set away / busy / leave status is never changed automatically.
library;

const campAutoAway = Duration(hours: 2);
const campHeartbeatEvery = Duration(minutes: 5);
const campActivityThrottle = Duration(seconds: 60);

DateTime? _date(Object? v) => v == null ? null : DateTime.tryParse('$v');

/// The status to show now: `online`, `away` or `offline`.
String campPresenceNow(Map<String, dynamic>? p, [DateTime? now]) {
  if (p == null) return 'offline';
  final status = '${p['status'] ?? 'offline'}';
  if (p['auto'] != true) return status;
  final last = _date(p['last_active_at']);
  if (last == null) return status;
  return (now ?? DateTime.now()).difference(last) <= campAutoAway ? 'online' : 'away';
}

/// "Away" set by hand (no leave type): Camp offers "กลับมาออนไลน์".
bool campIsManualAway(Map<String, dynamic>? p) {
  if (p == null) return false;
  final type = '${p['status_type'] ?? ''}';
  return p['manual'] == true && p['status'] == 'away' && type.isEmpty;
}
