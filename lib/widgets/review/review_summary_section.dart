import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../nx_icons.dart';
import '../nx_surface_card.dart';
import 'follow_up_sheet.dart';
import 'internal_review_sheet.dart';
import 'nx_star_rating.dart';
import 'onsite_review_page.dart';
import 'request_review_sheet.dart';
import 'review_common.dart';

/// "รีวิวบริการ" card of a case / job page: the customer's stars, aspects,
/// tags and comment; the follow-up and QA state; a pending link; or an empty
/// state with "ขอรีวิว". Loads `GET /api/service-review/record/:m/:id` itself
/// and hides when the server has no review API (404) or reviews are off.
class ReviewSummarySection extends StatefulWidget {
  const ReviewSummarySection({super.key, required this.module, required this.id, this.data, this.reloadToken, this.canEdit = true, this.margin = EdgeInsets.zero});

  /// `case` | `job`.
  final String module;
  final String id;

  /// Preloaded data (tests / screenshots): shown without a first fetch.
  final ReviewRecordData? data;

  /// Changes (e.g. the record's modifiedtime) → reload.
  final Object? reloadToken;
  final bool canEdit;

  /// Space around the card, only while it shows.
  final EdgeInsetsGeometry margin;

  @override
  State<ReviewSummarySection> createState() => _ReviewSummarySectionState();
}

class _ReviewSummarySectionState extends State<ReviewSummarySection> {
  ReviewRecordData? _data;
  bool _failed = false;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _data = widget.data;
    if (_data == null) _load();
    reviewChanges.addListener(_load);
  }

  @override
  void didUpdateWidget(ReviewSummarySection old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id || old.module != widget.module || old.reloadToken != widget.reloadToken) _load();
  }

  @override
  void dispose() {
    reviewChanges.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final AppConfig config;
    try {
      config = context.read<AppConfig>();
    } catch (_) {
      return; // no app config (isolated widget test)
    }
    if (!config.isLoggedIn) return;
    final seq = ++_seq;
    try {
      final d = await config.apiClient.getRecordReview(widget.module, widget.id);
      if (!mounted || seq != _seq) return;
      setState(() {
        _data = d;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || seq != _seq) return;
      // Older servers (404) / no access: the card stays hidden.
      setState(() => _failed = _data == null);
    }
  }

  Future<void> _request() => showRequestReviewSheet(context, module: widget.module, id: widget.id, data: _data);

  Future<void> _score() async {
    final d = _data;
    if (d == null) return;
    await openOnsiteReview(context, module: widget.module, id: widget.id, data: d);
  }

  Future<void> _internal() => showInternalReviewSheet(context, module: widget.module, id: widget.id, data: _data);

  Future<void> _followUp(ServiceReview r) => showFollowUpSheet(context, review: r);

  Future<void> _copy(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    HapticFeedback.selectionClick();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('คัดลอกลิงก์แล้ว'))));
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d == null || _failed) return const SizedBox.shrink();
    if (!d.config.enabled && d.items.isEmpty && d.latestCustomer == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final cust = d.customerSubmitted ? d.latestCustomer : null;
    final pending = d.pendingRequest;
    final internal = d.latestInternal;
    final canQa = d.canQa && d.config.qaEnabled;

    final children = <Widget>[];
    if (cust != null) {
      children.add(_CustomerScore(review: cust, config: d.config));
    } else if (pending != null) {
      children.add(_PendingBox(review: pending, onCopy: (pending.url ?? '').isEmpty ? null : () => _copy(pending.url!)));
    } else {
      children.add(Padding(
        key: const ValueKey('review-empty'),
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(children: [
          Icon(NxI.smiley, size: 22, color: cs.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(child: Text(tr('ยังไม่มีรีวิวจากลูกค้า — ส่งลิงก์ให้ลูกค้าให้คะแนน หรือให้คะแนนที่หน้างาน'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
        ]),
      ));
    }

    // Follow-up / QA state.
    final chips = <Widget>[
      if (cust?.followUpStatus != null)
        ReviewPill(
          key: const ValueKey('review-followup-chip'),
          icon: NxI.flag,
          label: '${tr('ติดตามผล')}: ${followUpStatusLabel(cust!.followUpStatus)}',
          color: followUpStatusColor(cust.followUpStatus, cs),
        ),
      if (internal != null && internal.qaResult != null)
        ReviewPill(
          key: const ValueKey('review-qa-chip'),
          icon: NxI.shieldCheck,
          label: 'QA ${qaResultLabel(internal.qaResult)}${internal.qaScore != null ? ' ${internal.qaScore!.round()}%' : ''}',
          color: qaResultColor(internal.qaResult, cs),
        )
      else if (d.internalPending && d.config.qaEnabled)
        ReviewPill(key: const ValueKey('review-qa-chip'), icon: NxI.shieldCheck, label: tr('รอตรวจคุณภาพ'), color: kReviewWarn),
    ];
    if (chips.isNotEmpty) {
      children.add(const SizedBox(height: 10));
      children.add(Wrap(spacing: 6, runSpacing: 6, children: chips));
    }
    if (cust != null && cust.followUpNote.isNotEmpty) {
      children.add(const SizedBox(height: 6));
      children.add(Text(
        '${tr('บันทึกการติดตาม')}: ${cust.followUpNote}${cust.followUpByName.isNotEmpty ? ' — ${cust.followUpByName}' : ''}',
        style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ));
    }

    // Actions.
    final actions = <Widget>[
      if (cust == null && widget.canEdit)
        _Action(key: const ValueKey('review-request'), icon: NxI.paperPlaneTilt, label: pending == null ? 'ขอรีวิว' : 'ส่งอีกครั้ง', onTap: _request, primary: pending == null),
      if (cust == null && widget.canEdit) _Action(key: const ValueKey('review-score'), icon: NxI.star, label: 'บันทึกคะแนน', onTap: _score),
      if (cust != null && cust.needsFollowUp) _Action(key: const ValueKey('review-followup'), icon: NxI.flag, label: 'ติดตามผล', onTap: () => _followUp(cust), primary: true),
      if (canQa) _Action(key: const ValueKey('review-internal'), icon: NxI.shieldCheck, label: 'รีวิวภายใน', onTap: _internal),
    ];
    if (actions.isNotEmpty) {
      children.add(const SizedBox(height: 12));
      children.add(Wrap(spacing: 8, runSpacing: 8, children: actions));
    }

    final rounds = d.items.where((r) => !r.isInternal && r.isSubmitted).length;
    return Padding(
      padding: widget.margin,
      child: _card(theme, cs, children, rounds),
    );
  }

  Widget _card(ThemeData theme, ColorScheme cs, List<Widget> children, int rounds) {
    return NxSurfaceCard(
      key: const ValueKey('review-summary'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReviewCardHeader(
            title: tr('รีวิวบริการ'),
            trailing: rounds > 1 ? Text(tr('$rounds รอบ'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)) : null,
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

class _CustomerScore extends StatelessWidget {
  const _CustomerScore({required this.review, required this.config});
  final ServiceReview review;
  final ReviewConfig config;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final score = review.overallScore ?? 0;
    final color = reviewScoreColor(score, low: config.lowThreshold - 1);
    final who = [
      if (review.reviewerName.isNotEmpty) review.reviewerName,
      if (review.channel.isNotEmpty) reviewChannelLabel(review.channel),
      if (reviewDate(review.submittedAt).isNotEmpty) reviewDate(review.submittedAt),
    ].join(' · ');
    String aspectLabel(String key) => config.aspects.where((a) => a.key == key).firstOrNull?.label ?? key;
    return Column(
      key: const ValueKey('review-customer'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 6, children: [
          NxStarRating(value: score, size: 22),
          Text('$score/5', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurface)),
          ReviewPill(label: reviewScoreLabel(score), color: color),
          if (review.nps != null) ReviewPill(label: 'NPS ${review.nps}', filled: false),
        ]),
        if (who.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(who, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
        if (review.aspects.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final e in review.aspects.entries) ReviewAspectChip(label: aspectLabel(e.key), score: e.value),
          ]),
        ],
        if (review.tags.isNotEmpty || review.contactRequest) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final t in review.tags) ReviewPill(label: t, color: score >= 4 ? kReviewGood : kReviewBad),
            if (review.contactRequest) ReviewPill(key: const ValueKey('review-contact'), icon: NxI.phoneCall, label: tr('ขอให้ติดต่อกลับ'), color: kReviewInfo),
          ]),
        ],
        if (review.comment.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            key: const ValueKey('review-comment'),
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(14),
              border: Border(left: BorderSide(color: color, width: 3)),
            ),
            child: Text('“${review.comment}”', style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurface)),
          ),
        ],
      ],
    );
  }
}

class _PendingBox extends StatelessWidget {
  const _PendingBox({required this.review, this.onCopy});
  final ServiceReview review;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final via = review.channel.isEmpty ? '' : ' · ${reviewChannelLabel(review.channel)}';
    return Container(
      key: const ValueKey('review-pending'),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: kReviewWarn.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kReviewWarn.withValues(alpha: 0.3)),
      ),
      child: Row(children: [
        const Icon(NxI.clockCountdown, size: 20, color: kReviewWarn),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('ส่งคำขอรีวิวแล้ว · รอลูกค้าให้คะแนน'), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface)),
            if (reviewDate(review.createdAt).isNotEmpty || via.isNotEmpty)
              Text('${reviewDate(review.createdAt)}$via', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
        if (onCopy != null)
          TextButton.icon(
            key: const ValueKey('review-copy-link'),
            onPressed: onCopy,
            icon: const Icon(NxI.copySimple, size: 16),
            label: Text(tr('คัดลอกลิงก์')),
          ),
      ]),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({super.key, required this.icon, required this.label, required this.onTap, this.primary = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    const size = Size(0, 40);
    const pad = EdgeInsets.symmetric(horizontal: 14);
    final child = Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 16), const SizedBox(width: 6), Text(tr(label))]);
    return primary
        ? FilledButton(style: FilledButton.styleFrom(minimumSize: size, padding: pad, visualDensity: VisualDensity.compact), onPressed: onTap, child: child)
        : OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: size, padding: pad, visualDensity: VisualDensity.compact), onPressed: onTap, child: child);
  }
}
