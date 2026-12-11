import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../nx_icons.dart';
import '../nx_surface_card.dart';
import 'nx_star_rating.dart';
import 'review_common.dart';

num _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;

/// One stat of a compact card: big value over a small label.
class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.color, this.statKey});
  final String label;
  final String value;
  final Color? color;
  final Key? statKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Expanded(
      key: statKey,
      child: Column(children: [
        Text(value, maxLines: 1, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: color ?? cs.onSurface)),
        const SizedBox(height: 2),
        Text(tr(label), textAlign: TextAlign.center, maxLines: 2, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    );
  }
}

/// "คะแนนของฉัน" — `GET /api/service-review/me`
/// (`{avg_score, submitted, csat_percent, low_count}`). [onTap] opens the
/// review queue when the user may.
class MyReviewScoreCard extends StatelessWidget {
  const MyReviewScoreCard({super.key, required this.stats, this.onTap, this.margin = EdgeInsets.zero});
  final Map<String, dynamic> stats;
  final VoidCallback? onTap;
  final EdgeInsets margin;

  /// Worth showing: at least one submitted review.
  static bool hasData(Map<String, dynamic>? stats) => stats != null && _num(stats['submitted']) > 0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final avg = _num(stats['avg_score']);
    final low = _num(stats['low_count']).toInt();
    return NxSurfaceCard(
      key: const ValueKey('review-my-stats'),
      margin: margin,
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ReviewCardHeader(
          title: tr('คะแนนของฉัน'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            NxStarRating(value: avg.round(), size: 16),
            if (onTap != null) ...[const SizedBox(width: 4), Icon(NxI.caretRight, size: 16, color: cs.onSurfaceVariant)],
          ]),
        ),
        const SizedBox(height: 10),
        Row(children: [
          _Stat(label: 'คะแนนเฉลี่ย', value: avg == 0 ? '-' : avg.toStringAsFixed(1)),
          _Stat(label: 'รีวิวทั้งหมด', value: '${_num(stats['submitted']).toInt()}'),
          _Stat(label: 'ความพึงพอใจ', value: '${_num(stats['csat_percent']).round()}%', color: kReviewGood),
          _Stat(label: 'คะแนนต่ำ', value: '$low', color: low > 0 ? kReviewBad : null),
        ]),
      ]),
    );
  }
}

/// Team overview for supervisors — `GET /api/service-review/summary`:
/// average, response rate, CSAT, NPS (only when a module asks it), low
/// scores and open / overdue follow-ups.
class ReviewTeamSummaryCard extends StatelessWidget {
  const ReviewTeamSummaryCard({super.key, required this.stats, this.onOverdue, this.margin = EdgeInsets.zero});
  final ReviewSummaryStats stats;

  /// Tap on the overdue count (e.g. open the overdue tab).
  final VoidCallback? onOverdue;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    String pct(num? v) => v == null ? '-' : '${v.round()}%';
    return NxSurfaceCard(
      key: const ValueKey('review-team-summary'),
      margin: margin,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ReviewCardHeader(
          icon: NxI.chartBar,
          title: tr('ภาพรวมรีวิวของทีม'),
          trailing: s.avgScore == null ? null : NxStarRating(value: s.avgScore!.round(), size: 16),
        ),
        const SizedBox(height: 10),
        Row(children: [
          _Stat(label: 'คะแนนเฉลี่ย', value: s.avgScore == null ? '-' : s.avgScore!.toStringAsFixed(1)),
          _Stat(label: 'อัตราตอบกลับ', value: pct(s.responseRate)),
          _Stat(label: 'ความพึงพอใจ', value: pct(s.csatPercent), color: kReviewGood),
          if (s.showNps) _Stat(statKey: const ValueKey('review-summary-nps'), label: 'NPS', value: s.nps == null ? '-' : '${s.nps!.round()}'),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          ReviewPill(label: '${tr('รีวิว')} ${s.submitted}/${s.requested}', filled: false),
          if (s.lowCount > 0) ReviewPill(icon: NxI.warningCircle, label: '${tr('คะแนนต่ำ')} ${s.lowCount}', color: kReviewBad),
          if (s.followUpOpen > 0) ReviewPill(icon: NxI.flag, label: '${tr('รอติดตาม')} ${s.followUpOpen}', color: kReviewWarn),
          if (s.followUpOverdue > 0)
            GestureDetector(
              key: const ValueKey('review-summary-overdue'),
              onTap: onOverdue,
              child: ReviewPill(icon: NxI.clockCountdown, label: '${tr('เกินกำหนด')} ${s.followUpOverdue}', color: kReviewBad),
            ),
        ]),
      ]),
    );
  }
}
