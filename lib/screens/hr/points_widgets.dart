import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_status_stepper.dart' show kNxStepPassedGreen;

/// คะแนนลงเวลา — shared pieces for the points screen, the attendance card and
/// the punch success screen. Data comes from NEXTX `/api/hr/points/*`.

// App standard: accent = the user's theme colour (cs.primary); green / amber only
// for success / warning, like the other HR screens.
const pointsSuccess = kNxStepPassedGreen;
const pointsWarning = Color(0xFFF59E0B);

int pointsInt(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

const _dayTh = ['อา', 'จ', 'อ', 'พ', 'พฤ', 'ศ', 'ส'];
const _dayEn = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/// 0 = Sunday … 6 = Saturday.
String weekdayShort(int wd) => (L10n.isEn ? _dayEn : _dayTh)[wd % 7];

/// "จ–ศ" for a run of days, else "จ, พ, ศ".
String formatWeekdays(List<int> days) {
  final ws = [...days]..sort();
  if (ws.isEmpty) return '';
  final contiguous = ws.length > 2 && [for (var i = 1; i < ws.length; i++) ws[i] == ws[i - 1] + 1].every((x) => x);
  if (contiguous) return '${weekdayShort(ws.first)}–${weekdayShort(ws.last)}';
  return ws.map(weekdayShort).join(', ');
}

/// "HH:mm" of a (Thai) time.
String hmOf(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String addMinutesHm(String hm, int mins) {
  final p = hm.split(':');
  final total = ((int.tryParse(p.first) ?? 9) * 60 + (int.tryParse(p.length > 1 ? p[1] : '0') ?? 0) + mins).clamp(0, 23 * 60 + 59);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(total ~/ 60)}:${two(total % 60)}';
}

/// Icon + colour per ledger `entry_type`.
(IconData, Color) pointsEntryStyle(String? type, ColorScheme cs) => switch (type) {
  'checkin' => (NxI.signIn, pointsSuccess),
  'checkout' => (NxI.signOut, cs.primary),
  'complete_day' => (NxI.calendarCheck, cs.tertiary),
  'weekly_bonus' => (NxI.medal, pointsWarning),
  'attendance_day' => (NxI.checkCircle, pointsSuccess),
  'recalc' => (NxI.clockCounterClockwise, pointsWarning),
  _ => (NxI.gear, cs.outline),
};

/// Ledger row label when it has no note.
String pointsEntryLabel(String? type) => tr(switch (type) {
  'checkin' => 'เช็คอิน',
  'checkout' => 'เช็คเอาท์',
  'complete_day' => 'ครบทั้งวัน',
  'weekly_bonus' => 'โบนัสสัปดาห์',
  'attendance_day' => 'ลงเวลาครบตามเงื่อนไข',
  'recalc' => 'คำนวณย้อนหลัง',
  _ => 'ปรับโดยผู้ดูแล',
});

/// Backdated correction (Re-Cal) row.
bool pointsIsRecalc(Map<String, dynamic> row) => row['recalc_run_id'] != null || row['entry_type'] == 'recalc';

/// Work day a ledger row belongs to (not the day it was recorded / recalculated).
String? pointsEntryDate(Map<String, dynamic> row) {
  for (final k in ['entry_date', 'work_date', 'week_start']) {
    final v = row[k]?.toString() ?? '';
    if (v.length >= 10) return v.substring(0, 10);
  }
  final c = row['created_at']?.toString() ?? '';
  return c.length >= 10 ? c.substring(0, 10) : null;
}

/// History grouped by work day, keeping the server order.
List<({String date, List<Map<String, dynamic>> items})> groupPointsByWorkDay(List<Map<String, dynamic>> items) {
  final order = <String>[];
  final by = <String, List<Map<String, dynamic>>>{};
  for (final it in items) {
    final d = pointsEntryDate(it) ?? '—';
    if (!by.containsKey(d)) order.add(d);
    (by[d] ??= []).add(it);
  }
  return [for (final d in order) (date: d, items: by[d]!)];
}

/// Server reason `{code, th, en}` in the app language.
String pointsReasonText(Object? r) {
  if (r is! Map) return '';
  final th = r['th']?.toString() ?? r['code']?.toString() ?? '';
  return L10n.isEn ? (r['en']?.toString() ?? th) : th;
}

/// Pending award after check-in (`{needs:'checkout', potential, checkout_from}`) → hint text, or null.
String? pointsPendingText(Object? pending, {String? nowHm}) {
  if (pending is! Map || pending['needs'] != 'checkout') return null;
  final n = pointsInt(pending['potential']);
  if (n <= 0) return null;
  final from = pending['checkout_from']?.toString();
  if (from != null && from.isNotEmpty && nowHm != null && nowHm.compareTo(from) < 0) {
    return tr('เช็คเอาท์ตั้งแต่ $from น. เพื่อรับ +$n คะแนน');
  }
  return tr('อย่าลืมเช็คเอาท์เพื่อรับ +$n คะแนน');
}

/// "อย่าลืมเช็คเอาท์…" banner with a soft pulse.
class PointsPendingHint extends StatefulWidget {
  const PointsPendingHint({super.key, required this.text});
  final String text;

  @override
  State<PointsPendingHint> createState() => _PointsPendingHintState();
}

class _PointsPendingHintState extends State<PointsPendingHint> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('points-pending'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: pointsWarning.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          FadeTransition(
            opacity: Tween<double>(begin: 0.45, end: 1).animate(_c),
            child: const Icon(NxI.bellRinging, color: pointsWarning, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(widget.text, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: const Color(0xFF92400E))),
          ),
        ],
      ),
    );
  }
}

/// Readable rules ("how to earn points") from the server config.
List<(IconData, String)> pointsRuleLines(Map<String, dynamic>? rules) {
  if (rules == null) return const [];
  Map<String, dynamic> m(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};
  final days = [for (final d in (rules['weekdays'] as List? ?? const [])) pointsInt(d)];
  final start = rules['start']?.toString() ?? '09:00';
  final end = rules['end']?.toString() ?? '18:00';
  final ci = m(rules['checkin']), co = m(rules['checkout']), cd = m(rules['complete_day']), wb = m(rules['weekly_bonus']);
  final out = <(IconData, String)>[(NxI.clock, tr('วันทำงาน ${formatWeekdays(days)} เวลา $start–$end น.'))];
  final mode = rules['rule_mode']?.toString() ?? 'custom';
  final deadline = addMinutesHm(start, pointsInt(ci['grace_minutes']));
  final day = pointsInt(rules['points_day'] ?? 10);
  if (mode == 'office_checkout') {
    out.add((NxI.checkCircle, tr('เช็คอินไม่เกิน $deadline น. ในรัศมีบริษัท แล้วเช็คเอาท์ (ที่ไหนก็ได้) รับ +$day')));
  } else if (mode == 'office_strict') {
    out.add((NxI.checkCircle, tr('เช็คอินไม่เกิน $deadline น. และเช็คเอาท์ตั้งแต่ $end น. ในรัศมีบริษัท รับ +$day')));
  }
  final custom = mode == 'custom';
  if (custom && ci['enabled'] == true && pointsInt(ci['points']) > 0) {
    final p = pointsInt(ci['points']);
    out.add((
      NxI.signIn,
      ci['on_time_only'] == true ? tr('เช็คอินไม่เกิน ${addMinutesHm(start, pointsInt(ci['grace_minutes']))} น. รับ +$p') : tr('เช็คอิน รับ +$p'),
    ));
  }
  if (custom && co['enabled'] == true && pointsInt(co['points']) > 0) {
    final p = pointsInt(co['points']);
    out.add((NxI.signOut, co['not_before_end'] == true ? tr('เช็คเอาท์ตั้งแต่ $end น. รับ +$p') : tr('เช็คเอาท์ รับ +$p')));
  }
  if (custom && cd['enabled'] == true && pointsInt(cd['points']) > 0) {
    out.add((NxI.calendarCheck, tr('เข้า-ออกตรงเวลาในวันเดียวกัน รับเพิ่ม +${pointsInt(cd['points'])}')));
  }
  if (wb['enabled'] == true && pointsInt(wb['points']) > 0) {
    final req = switch (wb['require']) {
      'checkin_on_time' => 'เช็คอินตรงเวลา',
      'checkin_and_checkout' => 'ลงเวลาเข้า-ออก',
      _ => 'เข้า-ออกตรงเวลา',
    };
    out.add((NxI.medal, tr('${tr(req)} ครบทุกวันทำงานในสัปดาห์ รับโบนัส +${pointsInt(wb['points'])}')));
    if ((rules['holidays'] as List? ?? const []).isNotEmpty) out.add((NxI.calendarCheck, tr('ไม่นับวันหยุดที่บริษัทกำหนด')));
  }
  final radius = !custom || ci['in_radius'] == true || co['in_radius'] == true;
  if (radius) out.add((NxI.mapPin, tr('เลือก "นอกสถานที่" ตอนลงเวลา → ไม่ตรวจรัศมี (ยังต้องตรงเวลา)')));
  return out;
}

/// The week (Mon–Sun) as 7 day bubbles + a progress bar to the weekly bonus.
class PointsWeekStrip extends StatelessWidget {
  const PointsWeekStrip({super.key, required this.week, this.compact = false});

  final Map<String, dynamic> week;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final days = [
      for (final d in (week['days'] as List? ?? const []))
        if (d is Map) Map<String, dynamic>.from(d),
    ];
    final working = pointsInt(week['working_days']);
    final done = pointsInt(week['done_days']);
    final bonus = pointsInt(week['bonus_points']);
    final achieved = week['achieved'] == true;
    final possible = week['still_possible'] != false;
    final size = compact ? 32.0 : 40.0;

    String? caption;
    if (bonus > 0 && working > 0) {
      caption = achieved
          ? tr('ครบสัปดาห์! ได้โบนัส +$bonus แล้ว')
          : possible
          ? tr('ตรงเวลาอีก ${working - done} วัน รับโบนัส +$bonus')
          : tr('สัปดาห์นี้พลาดโบนัสแล้ว — สัปดาห์หน้าสู้ใหม่');
    }

    Widget bubble(Map<String, dynamic> d) {
      final status = d['status']?.toString() ?? 'pending';
      final date = d['date']?.toString() ?? '';
      final dayNum = date.length >= 10 ? int.tryParse(date.substring(8, 10)) ?? 0 : 0;
      final (Color bg, Color fg, Color border, Widget child) = switch (status) {
        'ok' => (pointsSuccess, Colors.white, pointsSuccess, Icon(NxI.check, size: size * 0.5, color: Colors.white)),
        'miss' => (cs.errorContainer, cs.onErrorContainer, cs.errorContainer, Icon(NxI.x, size: size * 0.45, color: cs.onErrorContainer)),
        'today' => (cs.surface, cs.primary, cs.primary, Text('$dayNum')),
        'holiday' => (cs.tertiary.withValues(alpha: 0.14), cs.tertiary, Colors.transparent, Icon(NxI.star, size: size * 0.45, color: cs.tertiary)),
        'off' => (Colors.transparent, cs.outline, Colors.transparent, Text('$dayNum')),
        _ => (cs.surfaceContainerHighest, cs.onSurfaceVariant, cs.surfaceContainerHighest, Text('$dayNum')),
      };
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(weekdayShort(pointsInt(d['weekday'])), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 4),
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              shape: BoxShape.circle,
              border: Border.all(color: border, width: 2),
            ),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: compact ? 12 : 14),
              child: child,
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [for (final d in days) bubble(d)]),
        if (caption != null) ...[
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: working == 0 ? 0 : done / working),
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
              builder: (context, v, _) => LinearProgressIndicator(
                value: v,
                minHeight: 8,
                backgroundColor: cs.surfaceContainerHighest,
                color: achieved ? cs.primary : (possible ? pointsSuccess : cs.outline),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(achieved ? NxI.sparkle : NxI.medal, size: 16, color: achieved ? cs.primary : cs.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  caption,
                  key: const ValueKey('points-week-caption'),
                  style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700, color: achieved ? cs.primary : cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// "+5 คะแนน" pop-in badge on the punch success screen.
class PointsEarnedBadge extends StatelessWidget {
  const PointsEarnedBadge({super.key, required this.points});

  /// `{total, balance, awarded:[{entry_type, delta, note, note_en}]}` from clock-in / out.
  final Map<String, dynamic> points;

  @override
  Widget build(BuildContext context) {
    final total = pointsInt(points['total']);
    if (total <= 0) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final awarded = [
      for (final a in (points['awarded'] as List? ?? const []))
        if (a is Map) Map<String, dynamic>.from(a),
    ];
    final bonus = awarded.any((a) => a['entry_type'] == 'weekly_bonus');
    final lines = [for (final a in awarded) '${L10n.isEn && a['note_en'] != null ? a['note_en'] : tr('${a['note'] ?? ''}')} +${pointsInt(a['delta'])}'];
    return TweenAnimationBuilder<double>(
      key: const ValueKey('punch-points'),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 900),
      curve: Curves.elasticOut,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.scale(scale: 0.6 + 0.4 * t, child: child),
      ),
      child: Container(
        margin: const EdgeInsets.only(top: 16),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: Color.alphaBlend(cs.primary.withValues(alpha: 0.12), cs.surfaceContainerHighest),
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(bonus ? NxI.medal : NxI.starFill, color: cs.primary, size: 24),
                const SizedBox(width: 8),
                Text(
                  tr('+$total คะแนน'),
                  style: theme.textTheme.headlineSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w800),
                ),
              ],
            ),
            if (bonus)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  tr('🎉 ได้โบนัสตรงเวลาครบสัปดาห์!'),
                  style: theme.textTheme.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
                ),
              ),
            const SizedBox(height: 4),
            Text(
              lines.join(' · '),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (points['balance'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(tr('คะแนนสะสม ${pointsInt(points['balance'])}'), style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
              ),
          ],
        ),
      ),
    );
  }
}
