import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../nx_icons.dart';
import 'nx_star_rating.dart';

/// Bumped after any review write (request / score / QA / follow-up) so every
/// [ReviewSummarySection] on screen reloads.
final ValueNotifier<int> reviewChanges = ValueNotifier<int>(0);

void notifyReviewChanged() => reviewChanges.value++;

const kReviewGood = Color(0xFF16A34A);
const kReviewWarn = Color(0xFFD97706);
const kReviewBad = Color(0xFFE11D48);
const kReviewInfo = Color(0xFF2563EB);

String followUpStatusLabel(String? s) => tr(switch (s) {
      'open' => 'รอติดตาม',
      'in_progress' => 'กำลังติดตาม',
      'done' => 'ติดตามแล้ว',
      _ => 'ไม่ต้องติดตาม',
    });

Color followUpStatusColor(String? s, ColorScheme cs) => switch (s) {
      'open' => kReviewBad,
      'in_progress' => kReviewWarn,
      'done' => kReviewGood,
      _ => cs.onSurfaceVariant,
    };

String reviewChannelLabel(String c) => switch (c) {
      'email' => tr('อีเมล'),
      'line' => 'LINE',
      'omni' => tr('Omni แชต'),
      'onsite' => tr('หน้างาน'),
      'staff' => tr('พนักงานบันทึก'),
      'link' => tr('ลิงก์'),
      _ => c,
    };

String qaResultLabel(String? r) => r == 'pass' ? tr('ผ่าน') : (r == 'fix' ? tr('ต้องแก้ไข') : tr('รอตรวจ'));

Color qaResultColor(String? r, ColorScheme cs) => r == 'pass' ? kReviewGood : (r == 'fix' ? kReviewBad : kReviewWarn);

/// Colour of a 1–5 score: low (≤ [low]) red, 3 amber, else green.
Color reviewScoreColor(int? score, {int low = 2}) {
  if (score == null) return kReviewWarn;
  if (score <= low) return kReviewBad;
  if (score == 3) return kReviewWarn;
  return kReviewGood;
}

/// `3 ธ.ค. 2569 14:05` style date of a review.
String reviewDate(String? raw) {
  final d = parseThai(raw);
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.day}/${d.month}/${uiYear(d.year)} ${two(d.hour)}:${two(d.minute)}';
}

/// Small rounded label (status / tag / aspect).
class ReviewPill extends StatelessWidget {
  const ReviewPill({super.key, required this.label, this.color, this.icon, this.filled = true});
  final String label;
  final Color? color;
  final IconData? icon;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = color ?? cs.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: filled ? c.withValues(alpha: 0.13) : Colors.transparent,
        borderRadius: BorderRadius.circular(99),
        border: filled ? null : Border.all(color: cs.outlineVariant),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 13, color: c), const SizedBox(width: 4)],
        Flexible(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: filled ? c : cs.onSurface, fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }
}

/// "เกินกำหนด" — a follow-up still open after its due date.
class ReviewOverduePill extends StatelessWidget {
  const ReviewOverduePill({super.key});

  @override
  Widget build(BuildContext context) => ReviewPill(icon: NxI.clockCountdown, label: tr('เกินกำหนด'), color: kReviewBad);
}

/// List-card chip `★ 4` (red / orange tint at ≤ 2; a small "เกินกำหนด" dot
/// when the follow-up is overdue).
class ReviewScoreChip extends StatelessWidget {
  const ReviewScoreChip({super.key, required this.score, this.overdue = false});
  final int score;
  final bool overdue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final low = score <= 2;
    final c = low ? (score <= 1 ? kReviewBad : const Color(0xFFEA580C)) : cs.onSurface;
    final chip = Container(
      padding: const EdgeInsets.fromLTRB(7, 3, 8, 3),
      decoration: BoxDecoration(
        color: low ? c.withValues(alpha: 0.13) : cs.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(NxI.starFill, size: 12, color: low ? c : kNxStarColor),
        const SizedBox(width: 3),
        Text('$score', style: theme.textTheme.labelSmall?.copyWith(color: c, fontWeight: FontWeight.w800)),
      ]),
    );
    return Semantics(
      label: '${tr('คะแนนรีวิว')} $score/5${overdue ? ' · ${tr('เกินกำหนด')}' : ''}',
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        chip,
        if (overdue) ...[
          const SizedBox(width: 4),
          Tooltip(
            message: tr('ติดตามเกินกำหนด'),
            child: Container(
              key: const ValueKey('review-score-overdue'),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(color: kReviewBad, borderRadius: BorderRadius.circular(99)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(NxI.clockCountdown, size: 11, color: Colors.white),
                const SizedBox(width: 3),
                Text(tr('เกินกำหนด'), style: theme.textTheme.labelSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 10)),
              ]),
            ),
          ),
        ],
      ]),
    );
  }
}

/// Aspect score chip: `ความตรงเวลา ★4`.
class ReviewAspectChip extends StatelessWidget {
  const ReviewAspectChip({super.key, required this.label, required this.score});
  final String label;
  final int score;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 3, 8, 3),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(99)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurface)),
        const SizedBox(width: 5),
        const NxStarRating(value: 1, max: 1, size: 11),
        const SizedBox(width: 2),
        Text('$score', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w800)),
      ]),
    );
  }
}

/// Section header like the journey cards: icon + bold title + trailing.
class ReviewCardHeader extends StatelessWidget {
  const ReviewCardHeader({super.key, required this.title, this.icon = NxI.star, this.trailing});
  final String title;
  final IconData icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(children: [
      Icon(icon, size: 18, color: theme.colorScheme.primary),
      const SizedBox(width: 8),
      Expanded(child: Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
      ?trailing,
    ]);
  }
}

/// Server message of an error (403 / 409 come with a Thai message).
String reviewErrorText(Object e) => tr(formatApiError(e));
