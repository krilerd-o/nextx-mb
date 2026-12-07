import 'package:flutter/material.dart';

import '../journey/case_flows.dart';

/// Case SLA countdown, same rules as the web overview
/// (`caseSlaState.js` + `caseSlaRemaining.js` + `caseSlaMatrix.js`).
/// Case times are Thai wall-clock; "now" is compared in Thai wall time.
const _hour = 3600 * 1000;
const _day = 24 * _hour;
const _bkk = 7 * _hour;

const _ops = {'Urgent': {'hours': 4}, 'High': {'days': 1}, 'Medium': {'days': 3}, 'Low': {'days': 5}};
const kCaseSlaMatrix = <String, Map<String, Map<String, int>>>{
  'Bug': _ops,
  'Operation': _ops,
  'Job': _ops,
  'Issue': _ops,
  'Bug/Operation': _ops,
  'Request': {'Urgent': {'days': 3}, 'High': {'days': 5}, 'Medium': {'days': 10}, 'Low': {'days': 15}},
  'CR List': {'Urgent': {'days': 5}, 'High': {'days': 10}, 'Medium': {'days': 15}, 'Low': {'days': 30}},
};

// Data aliases, not UI text.
const _priAlias = <String, String>{'urgent': 'Urgent', 'high': 'High', 'medium': 'Medium', 'normal': 'Medium', 'low': 'Low', 'ด่วนมาก': 'Urgent', 'ด่วน': 'High', 'ปานกลาง': 'Medium', 'ต่ำ': 'Low', 'ปกติ': 'Medium'};
const _typeAlias = {'bug/operation': 'Bug', 'bug': 'Bug', 'operation': 'Operation', 'job': 'Job', 'issue': 'Issue', 'request': 'Request', 'cr list': 'CR List', 'cr': 'CR List'};

/// `{hours: n}` / `{days: n}` for a case type + priority (business matrix first).
Map<String, dynamic>? caseSlaDuration(Object? type, Object? priority, Object? matrix) {
  final t = '${type ?? ''}'.trim();
  final p = '${priority ?? ''}'.trim();
  final tk = _typeAlias[t.toLowerCase()] ?? t;
  final pk = _priAlias[p.toLowerCase()] ?? p;
  if (matrix is Map && matrix[tk] is Map && (matrix[tk] as Map)[pk] is Map) return Map<String, dynamic>.from((matrix[tk] as Map)[pk] as Map);
  final d = kCaseSlaMatrix[tk]?[pk];
  return d == null ? null : Map<String, dynamic>.from(d);
}

/// Date / ISO / naive "YYYY-MM-DD HH:mm" → wall ms (UTC fields = Thai time).
int? caseWallMs(Object? v) {
  if (v == null || '$v'.isEmpty) return null;
  final s = '$v'.trim();
  final naive = RegExp(r'^\d{4}-\d{2}-\d{2}[ T]\d{1,2}:\d{2}').hasMatch(s) && !RegExp(r'([zZ]|[+-]\d{2}:?\d{2})$').hasMatch(s);
  final d = DateTime.tryParse(naive ? '${s.replaceFirst(' ', 'T')}Z' : s);
  return d?.millisecondsSinceEpoch;
}

int nowWallMs([DateTime? now]) => (now ?? DateTime.now()).millisecondsSinceEpoch + _bkk;

int _hm(Object? v, int fb) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch('${v ?? ''}');
  return m == null ? fb : int.parse(m.group(1)!) * _hour + int.parse(m.group(2)!) * 60000;
}

int caseSlaCountableMs(int from, int to, {bool excludeHolidays = true, String kind = 'days', Map? hours, List? holidays}) {
  if (to <= from) return 0;
  if (!excludeHolidays) return to - from;
  final wd = hours?['weekdays'] is List && (hours!['weekdays'] as List).isNotEmpty ? [for (final d in hours['weekdays'] as List) int.tryParse('$d') ?? -1] : [1, 2, 3, 4, 5];
  final start = _hm(hours?['start'], 9 * _hour), end = _hm(hours?['end'], 18 * _hour);
  final hol = <(int, int)>[
    for (final h in holidays ?? const [])
      if (h is Map)
        if (DateTime.tryParse('${h['start_at'] ?? h['startAt']}') case final a?)
          if (DateTime.tryParse('${h['end_at'] ?? h['endAt']}') case final b?) (a.millisecondsSinceEpoch + _bkk, b.millisecondsSinceEpoch + _bkk),
  ];
  bool working(int day) {
    // JS getUTCDay: 0 = Sunday; Dart weekday: 7 = Sunday.
    final w = DateTime.fromMillisecondsSinceEpoch(day, isUtc: true).weekday % 7;
    if (!wd.contains(w)) return false;
    return !hol.any((x) => x.$1 <= day && x.$2 >= day + _day);
  }

  int overlap(int a1, int b1, int a2, int b2) {
    final v = (b1 < b2 ? b1 : b2) - (a1 > a2 ? a1 : a2);
    return v > 0 ? v : 0;
  }

  var total = 0;
  var i = 0;
  for (var d = (from ~/ _day) * _day; d < to && i < 800; d += _day, i++) {
    if (!working(d)) continue;
    total += kind == 'hours' ? overlap(from, to, d + start, d + end) : overlap(from, to, d, d + _day);
  }
  return total;
}

class CaseSla {
  const CaseSla({required this.state, required this.status, this.countdown = '', this.hoursOpen, this.rule, this.progress});

  /// none | on_track | due_soon | breached | closed
  final String state;
  final String status;
  final String countdown;
  final double? hoursOpen;
  final String? rule;

  /// 0–100 from open → due, null when unknown.
  final double? progress;

  Color tone(ColorScheme cs) => switch (state) {
        'breached' => const Color(0xFFE11D48),
        'due_soon' => const Color(0xFFD97706),
        'on_track' => const Color(0xFF059669),
        _ => cs.onSurfaceVariant,
      };
}

/// 45m · 6h · 2d · 2d 5h
String caseSlaDurationText(double h) {
  if (h < 1) return '${(h * 60).round().clamp(1, 59)}m';
  if (h < 24) return '${h.round()}h';
  final days = h ~/ 24;
  final rem = (h % 24).round();
  if (rem == 0 || (days >= 7 && rem < 3)) return '${days}d';
  return '${days}d ${rem}h';
}

CaseSla resolveCaseSla(Map<String, dynamic> row, {DateTime? now, Map<String, dynamic>? calendar}) {
  final kind = classifyCaseStatus(row['case_status']);
  if (kind == 'closed' || kind == 'cancelled') {
    return CaseSla(state: 'closed', status: kind == 'cancelled' ? 'ยกเลิกแล้ว' : 'ปิดแล้ว');
  }
  final openW = caseWallMs(row['open_datetime'] ?? row['createdtime']);
  final dueW = caseWallMs(row['due_datetime']);
  final nowW = nowWallMs(now);
  final v = row['sla_exclude_holidays'];
  final exclude = !(v == false || v == 0 || '$v' == '0');
  final dur = caseSlaDuration(row['case_type'], row['case_priority'], calendar?['matrix']);
  final slaKind = dur?['hours'] != null ? 'hours' : 'days';
  final hoursOpen = openW == null ? null : ((nowW - openW) / _hour).clamp(0, double.infinity).toDouble();
  final rule = exclude ? 'ไม่นับวันหยุด' : 'นับรวมวันหยุด';
  if (dueW == null) {
    return CaseSla(state: 'none', status: 'ไม่มีกำหนด SLA', countdown: hoursOpen == null ? '' : 'เปิดมา ${caseSlaDurationText(hoursOpen)}', hoursOpen: hoursOpen);
  }
  int count(int a, int b) => caseSlaCountableMs(a, b, excludeHolidays: exclude, kind: slaKind, hours: calendar?['hours'] as Map?, holidays: calendar?['holidays'] as List?);
  if (nowW >= dueW) {
    final over = caseSlaDurationText((nowW - dueW) / _hour);
    return CaseSla(state: 'breached', status: 'หลุด SLA', countdown: 'เลยมา $over', hoursOpen: hoursOpen, rule: rule, progress: 100);
  }
  final remaining = count(nowW, dueW);
  final total = openW == null ? null : count(openW, dueW);
  final progress = total == null || total <= 0 ? null : ((total - remaining) / total * 100).clamp(0, 100).toDouble();
  final h = remaining / _hour;
  return CaseSla(
    state: h <= 24 ? 'due_soon' : 'on_track',
    status: h <= 24 ? 'ใกล้หลุด SLA' : 'ภายใน SLA',
    countdown: 'อีก ${caseSlaDurationText(h)}',
    hoursOpen: hoursOpen,
    rule: rule,
    progress: progress,
  );
}
