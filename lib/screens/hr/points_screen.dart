import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_breakpoint.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../services/realtime_service.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_surface_card.dart';
import 'points_widgets.dart';

/// คะแนนลงเวลา: balance, this week's bonus progress, how to earn, and the
/// history of points received (grouped by day, loads more on scroll).
class HrPointsScreen extends StatefulWidget {
  const HrPointsScreen({super.key});

  @override
  State<HrPointsScreen> createState() => _HrPointsScreenState();
}

class _HrPointsScreenState extends State<HrPointsScreen> {
  static const _page = 30;

  Map<String, dynamic>? _summary;
  List<Map<String, dynamic>> _items = [];
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  StreamSubscription<RealtimeEvent>? _rt;

  @override
  void initState() {
    super.initState();
    _reload();
    // Points arrive as a notification (notify_event hr_points) — refresh in place.
    _rt = RealtimeService.instance.on('notification').listen((e) {
      final d = e.data;
      if (d['notify_event'] == 'hr_points' || d['link_path'] == '/hr/points' || d['link_extra'] == 'hr_points') _reload();
    });
  }

  @override
  void dispose() {
    _rt?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() => _error = null);
    try {
      final api = context.read<AppConfig>().apiClient;
      final results = await Future.wait([api.getHrPointsSummary(), api.getHrPointsHistory(limit: _page)]);
      final page = results[1] as ({List<Map<String, dynamic>> items, bool hasMore});
      if (!mounted) return;
      setState(() {
        _summary = results[0] as Map<String, dynamic>?;
        _items = page.items;
        _hasMore = page.hasMore;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await context.read<AppConfig>().apiClient.getHrPointsHistory(limit: _page, offset: _items.length);
      if (mounted) {
        setState(() {
          _items = [..._items, ...page.items];
          _hasMore = page.hasMore;
        });
      }
    } catch (_) {
      // keep what we have; pull to refresh retries
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = _summary;
    final enabled = s?['enabled'] == true;
    final week = s?['week'] is Map ? Map<String, dynamic>.from(s!['week'] as Map) : null;
    final rules = s?['rules'] is Map ? Map<String, dynamic>.from(s!['rules'] as Map) : null;

    return NxScrollScaffold(
      header: const NxAppHeader(title: 'คะแนนลงเวลา'),
      body: _loading
          ? const _PointsSkeleton()
          : NxRefresh(
              color: cs.primary,
              onRefresh: _reload,
              child: NotificationListener<ScrollNotification>(
                onNotification: (n) {
                  if (n.metrics.pixels > n.metrics.maxScrollExtent - 300) _loadMore();
                  return false;
                },
                child: ListView(
                  key: const ValueKey('points-list'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: NxBreakpoint.of(context).scrollPadding(context),
                  children: [
                    _Hero(summary: s),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(tr(formatApiError(_error!)), style: TextStyle(color: cs.error)),
                      TextButton(onPressed: _reload, child: Text(tr('ลองใหม่'))),
                    ],
                    if (s != null && !enabled) ...[
                      const SizedBox(height: 12),
                      NxSurfaceCard(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Icon(NxI.medal, color: cs.onSurfaceVariant),
                            const SizedBox(width: 10),
                            Expanded(child: Text(tr('บริษัทยังไม่เปิดใช้คะแนนลงเวลา'), style: theme.textTheme.bodyMedium)),
                          ],
                        ),
                      ),
                    ],
                    if (enabled && week != null) ...[
                      const SizedBox(height: 20),
                      _SectionTitle(
                        tr('สัปดาห์นี้'),
                        trailing: '${thaiDate(week['week_start'], year: uiYear)} – ${thaiDate(week['week_end'], year: uiYear)}',
                      ),
                      NxSurfaceCard(
                        key: const ValueKey('points-week'),
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                        child: PointsWeekStrip(week: week),
                      ),
                    ],
                    if (rules != null && enabled) ...[
                      const SizedBox(height: 20),
                      _SectionTitle(tr('วิธีได้คะแนน')),
                      NxSurfaceCard(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                        child: Column(
                          children: [
                            for (final (icon, text) in pointsRuleLines(rules))
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 28,
                                      height: 28,
                                      decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(9)),
                                      child: Icon(icon, size: 15, color: cs.primary),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(text, style: theme.textTheme.bodyMedium),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    _SectionTitle(tr('ประวัติการได้รับคะแนน')),
                    if (_items.isEmpty)
                      NxSurfaceCard(
                        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                        child: Column(
                          children: [
                            Icon(NxI.star, size: 36, color: cs.primary.withValues(alpha: 0.5)),
                            const SizedBox(height: 8),
                            Text(tr('ยังไม่มีคะแนน — เช็คอินตรงเวลาเพื่อรับคะแนนแรก!'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
                          ],
                        ),
                      )
                    else
                      ..._historyGroups(context),
                    if (_loadingMore)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator.adaptive()),
                      ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
    );
  }

  /// History grouped by the work day the points belong to (a backdated fix shows under
  /// that day, not the day it was recalculated).
  List<Widget> _historyGroups(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final groups = {for (final g in groupPointsByWorkDay(_items)) g.date: g.items};
    final today = thaiNow();
    String label(String ymd) {
      final d = DateTime.tryParse(ymd);
      if (d == null) return ymd;
      final diff = DateTime(today.year, today.month, today.day).difference(d).inDays;
      if (diff == 0) return tr('วันนี้');
      if (diff == 1) return tr('เมื่อวาน');
      return thaiDate(ymd, year: uiYear);
    }

    return [
      for (final e in groups.entries) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
          child: Text(
            '${tr('ของวันที่')} ${label(e.key)}',
            style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700),
          ),
        ),
        NxSurfaceCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Column(
            children: [
              for (final (i, row) in e.value.indexed) ...[
                if (i > 0) Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
                _HistoryRow(row: row),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
      ],
    ];
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.trailing});
  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
          ),
          if (trailing != null) Text(trailing!, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.summary});
  final Map<String, dynamic>? summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = summary;
    // Same as the attendance "today" card: accent-tinted surface, radius 26.
    Widget stat(IconData icon, String label, int v, Color color) => Expanded(
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(color: cs.surface.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('+$v', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                  Text(label, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return Container(
      key: const ValueKey('points-hero'),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.alphaBlend(cs.primary.withValues(alpha: 0.12), cs.surfaceContainerHighest), cs.surfaceContainerHighest],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('คะแนนสะสม'),
                  style: theme.textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
                ),
              ),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Icon(NxI.medal, size: 20, color: cs.primary),
              ),
            ],
          ),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: pointsInt(s?['balance']).toDouble()),
            duration: const Duration(milliseconds: 900),
            curve: Curves.easeOutCubic,
            builder: (context, v, _) => Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  '${v.round()}',
                  key: const ValueKey('points-balance'),
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(width: 6),
                Text(tr('คะแนน'), style: theme.textTheme.titleSmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              stat(NxI.calendarCheck, tr('เดือนนี้'), pointsInt(s?['earned_this_month']), pointsSuccess),
              const SizedBox(width: 10),
              stat(NxI.star, tr('สัปดาห์นี้'), pointsInt(s?['earned_this_week']), cs.primary),
            ],
          ),
        ],
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.row});
  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final delta = pointsInt(row['delta']);
    final (icon, color) = pointsEntryStyle(row['entry_type']?.toString(), cs);
    final at = parseThai(row['created_at']);
    final time = at == null ? '' : '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    final recordedOn = at == null ? '' : '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
    final workDay = pointsEntryDate(row);
    final recalc = pointsIsRecalc(row);
    final note = L10n.isEn && (row['note_en']?.toString() ?? '').isNotEmpty ? row['note_en'].toString() : tr(row['note']?.toString() ?? '');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, size: 20, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  note.isNotEmpty ? note : pointsEntryLabel(row['entry_type']?.toString()),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                if (recalc)
                  Container(
                    key: const ValueKey('points-recalc-badge'),
                    margin: const EdgeInsets.only(top: 3, bottom: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: pointsWarning.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(20)),
                    child: Text(
                      '${tr('ปรับย้อนหลัง')}${row['recalc_run_id'] != null ? ' #${row['recalc_run_id']}' : ''}',
                      style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFF92400E), fontWeight: FontWeight.w800),
                    ),
                  ),
                Text(
                  [
                    if (recalc || (workDay != null && recordedOn.isNotEmpty && workDay != recordedOn))
                      tr('บันทึกเมื่อ ${recordedOn.isEmpty ? '' : thaiDate(recordedOn, year: uiYear)} $time')
                    else
                      time,
                  ].where((x) => x.trim().isNotEmpty).join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${delta > 0 ? '+' : ''}$delta',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: delta >= 0 ? pointsSuccess : cs.error),
              ),
              Text(tr('คงเหลือ ${pointsInt(row['balance_after'])}'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ],
          ),
        ],
      ),
    );
  }
}

class _PointsSkeleton extends StatelessWidget {
  const _PointsSkeleton();

  @override
  Widget build(BuildContext context) {
    return NxSkeleton(
      key: const ValueKey('points-skeleton'),
      child: NxSkeletonListView(
        padding: NxBreakpoint.of(context).scrollPadding(context),
        children: [
          const NxBone(height: 168, radius: 28),
          const SizedBox(height: 20),
          const NxBone(width: 90, height: 15),
          const SizedBox(height: 10),
          const NxBone(height: 110, radius: 20),
          const SizedBox(height: 20),
          const NxBone(width: 140, height: 15),
          const SizedBox(height: 10),
          for (var i = 0; i < 4; i++) ...[const NxBone(height: 56, radius: 14), const SizedBox(height: 8)],
        ],
      ),
    );
  }
}
