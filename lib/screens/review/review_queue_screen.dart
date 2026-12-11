import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_breakpoint.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_cached_future.dart' show NxErrorRetry;
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_surface_card.dart';
import '../../widgets/review/follow_up_sheet.dart';
import '../../widgets/review/nx_star_rating.dart';
import '../../widgets/review/review_common.dart';
import '../../widgets/review/review_stats_cards.dart';
import '../deep_link_loaders.dart';

/// Tabs of the review queue: (view, label).
const kReviewQueueViews = [('follow_up', 'รอติดตาม'), ('overdue', 'เกินกำหนด'), ('qa_pending', 'รอตรวจ'), ('qa_fix', 'ต้องแก้ไข')];

/// "รีวิวบริการ": low scores to follow up, jobs waiting for QA and jobs QA
/// sent back — tap a row to open the case / job. The team overview
/// (supervisors) and "คะแนนของฉัน" on top of the first tab.
class ReviewQueueScreen extends StatelessWidget {
  const ReviewQueueScreen({super.key, this.initialView});
  final String? initialView;

  @override
  Widget build(BuildContext context) {
    final start = kReviewQueueViews.indexWhere((v) => v.$1 == initialView);
    return DefaultTabController(
      length: kReviewQueueViews.length,
      initialIndex: start < 0 ? 0 : start,
      child: NxScrollScaffold(
        header: NxAppHeader(title: tr('รีวิวบริการ')),
        headerBottomHeight: 46,
        headerBottom: TabBar(
          key: const ValueKey('review-queue-tabs'),
          dividerColor: Colors.transparent,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [for (final v in kReviewQueueViews) Tab(text: tr(v.$2))],
        ),
        body: TabBarView(children: [
          for (final v in kReviewQueueViews) ReviewQueueList(key: PageStorageKey('review-queue-${v.$1}'), view: v.$1, showMine: v.$1 == 'follow_up'),
        ]),
      ),
    );
  }
}

class ReviewQueueList extends StatefulWidget {
  const ReviewQueueList({super.key, required this.view, this.showMine = false});
  final String view;
  final bool showMine;

  @override
  State<ReviewQueueList> createState() => _ReviewQueueListState();
}

class _ReviewQueueListState extends State<ReviewQueueList> {
  final List<ServiceReview> _items = [];
  int _total = 0;
  int _page = 1;
  bool _loading = true;
  bool _more = false;
  Object? _error;
  Map<String, dynamic>? _me;

  /// Team overview; null when hidden (no review menu → 403, or failed).
  ReviewSummaryStats? _summary;

  @override
  void initState() {
    super.initState();
    _load();
    reviewChanges.addListener(_reload);
  }

  @override
  void dispose() {
    reviewChanges.removeListener(_reload);
    super.dispose();
  }

  void _reload() => _load();

  Future<void> _load({bool next = false}) async {
    final api = context.read<AppConfig>().apiClient;
    if (next) {
      setState(() => _more = true);
    } else if (_items.isEmpty) {
      setState(() => _loading = true);
    }
    try {
      final page = next ? _page + 1 : 1;
      final r = await api.getReviewQueue(view: widget.view, page: page);
      if (widget.showMine && !next) {
        Future<T?> quiet<T>(Future<T> f) => f.then<T?>((v) => v).catchError((Object _) => null);
        final me = quiet(api.getMyReviewStats());
        final summary = quiet(api.getReviewSummary());
        _me = await me;
        _summary = await summary;
      }
      if (!mounted) return;
      setState(() {
        if (!next) _items.clear();
        _items.addAll(r.items);
        _total = r.total;
        _page = page;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _more = false;
        });
      }
    }
  }

  void _open(ServiceReview r) {
    if (r.module.isEmpty || r.recordId.isEmpty) return;
    nxPush<void>(context, EntityByIdLoader(module: r.module, id: r.recordId));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (_loading && _items.isEmpty) {
      return const NxSkeletonRows(count: 5, style: NxSkelRowStyle.flat, leading: NxSkelLeading.icon, leadingSize: 36, lines: 2, trailing: NxSkelTrailing.none, top: 8);
    }
    if (_error != null && _items.isEmpty) {
      return NxErrorRetry(error: _error!, onRetry: _load);
    }
    final children = <Widget>[
      if (widget.showMine && _summary != null) ...[
        ReviewTeamSummaryCard(stats: _summary!, onOverdue: () => DefaultTabController.maybeOf(context)?.animateTo(kReviewQueueViews.indexWhere((v) => v.$1 == 'overdue'))),
        const SizedBox(height: 12),
      ],
      if (widget.showMine && MyReviewScoreCard.hasData(_me)) ...[MyReviewScoreCard(stats: _me!), const SizedBox(height: 12)],
      if (_items.isEmpty)
        Padding(
          key: const ValueKey('review-queue-empty'),
          padding: const EdgeInsets.only(top: 60),
          child: Column(children: [
            Icon(NxI.checkCircle, size: 40, color: cs.onSurfaceVariant),
            const SizedBox(height: 10),
            Text(tr(switch (widget.view) {
              'qa_pending' => 'ไม่มีงานรอตรวจ',
              'qa_fix' => 'ไม่มีงานที่ต้องแก้ไข',
              'overdue' => 'ไม่มีการติดตามที่เกินกำหนด',
              _ => 'ไม่มีรีวิวที่ต้องติดตาม',
            }), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
      for (final r in _items) ...[
        ReviewQueueTile(review: r, view: widget.view, onTap: () => _open(r), onFollowUp: r.needsFollowUp ? () => showFollowUpSheet(context, review: r) : null),
        const SizedBox(height: 10),
      ],
      if (_items.length < _total)
        Center(
          child: TextButton(
            key: const ValueKey('review-queue-more'),
            onPressed: _more ? null : () => _load(next: true),
            child: _more ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('โหลดเพิ่ม')),
          ),
        ),
    ];
    return NxRefresh(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: NxBreakpoint.of(context).scrollPadding(context),
        children: children,
      ),
    );
  }
}

/// One row of the queue: record, stars, comment, follow-up / QA state.
class ReviewQueueTile extends StatelessWidget {
  const ReviewQueueTile({super.key, required this.review, required this.view, required this.onTap, this.onFollowUp});
  final ServiceReview review;
  final String view;
  final VoidCallback onTap;
  final VoidCallback? onFollowUp;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final r = review;
    final title = [r.recordNo, r.recordName].where((s) => s.isNotEmpty).join(' · ');
    final when = reviewDate(r.submittedAt ?? r.createdAt);
    final qa = view.startsWith('qa');
    return NxSurfaceCard(
      key: ValueKey('review-queue-${r.id}'),
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(r.module == 'case' ? NxI.headset : NxI.wrench, size: 16, color: cs.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(title.isEmpty ? '#${r.recordId}' : title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurface)),
          ),
          if (when.isNotEmpty) Text(when, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
        ]),
        const SizedBox(height: 6),
        if (!qa || r.overallScore != null)
          Row(children: [
            NxStarRating(value: r.overallScore ?? 0, size: 16),
            const SizedBox(width: 6),
            Text(reviewScoreLabel(r.overallScore), style: theme.textTheme.labelMedium?.copyWith(color: reviewScoreColor(r.overallScore), fontWeight: FontWeight.w700)),
            if (r.reviewerName.isNotEmpty) ...[
              const SizedBox(width: 6),
              Expanded(child: Text('· ${r.reviewerName}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant))),
            ],
          ]),
        if (r.comment.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('“${r.comment}”', maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurface)),
        ],
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              if (!qa && r.followUpStatus != null) ReviewPill(label: followUpStatusLabel(r.followUpStatus), color: followUpStatusColor(r.followUpStatus, cs)),
              if (!qa && r.followUpOverdue) ReviewOverduePill(key: ValueKey('review-queue-overdue-${r.id}')),
              if (r.contactRequest) ReviewPill(icon: NxI.phoneCall, label: tr('ขอให้ติดต่อกลับ'), color: kReviewInfo),
              if (qa)
                ReviewPill(
                  icon: NxI.shieldCheck,
                  label: '${qaResultLabel(r.qaResult)}${r.qaScore != null ? ' ${r.qaScore!.round()}%' : ''}',
                  color: qaResultColor(r.qaResult, cs),
                ),
              if (qa && r.reviewedByName.isNotEmpty) ReviewPill(label: r.reviewedByName, filled: false),
            ]),
          ),
          if (onFollowUp != null)
            FilledButton.tonal(
              key: ValueKey('review-queue-follow-${r.id}'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 12), visualDensity: VisualDensity.compact),
              onPressed: onFollowUp,
              child: Text(tr('ติดตาม')),
            ),
        ]),
      ]),
    );
  }
}
