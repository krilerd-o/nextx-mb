import 'dart:async';

import 'package:flutter/material.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/device_widgets/device_widget_sync.dart';
import '../../core/app_config.dart';
import '../../core/nx_breakpoint.dart';
import '../../services/api_client.dart';
import '../../services/location_service.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_place_panel.dart';
import '../calendar/visit_check_sheet.dart' show thaiDateTime, stayDuration;
import 'attendance_punch_sheet.dart';
import 'attendance_places.dart';
import 'points_widgets.dart';
import '../../core/navigation/app_routes.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_surface_card.dart';
import '../../core/error_reporting.dart';
import '../../core/thai_time.dart';
import '../../core/i18n.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_map_view.dart' show NxMapTiles;
import '../../services/checkout_reminder.dart';

class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key, this.quickPunch = false});

  /// Opened from the phone's ลงเวลา widget (iOS: `/hr/punch?quick=1`): clock in / out at once —
  /// no confirm tap; the ✓ closes by itself.
  final bool quickPunch;

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  final _location = LocationService();
  Map<String, dynamic>? _summary;
  Map<String, dynamic>? _points;
  List<Map<String, dynamic>> _history = [];
  bool _busy = false;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _reload().then((_) => _quickPunchOnce());
    _loadPending();
  }

  bool _quickDone = false;

  /// Widget quick punch: in when not clocked in yet, out when clocked in, nothing when the day is done.
  Future<void> _quickPunchOnce() async {
    if (!widget.quickPunch || _quickDone || !mounted || _summary == null && _error != null) return;
    _quickDone = true;
    final s = _summary;
    if (s?['clock_in_at'] == null) {
      await _clock(inn: true, autoConfirm: true);
    } else if (s?['clock_out_at'] == null) {
      await _clock(inn: false, autoConfirm: true);
    }
  }

  List<Map<String, dynamic>> _pending = const [];

  Future<void> _loadPending() async {
    final config = context.read<AppConfig>();
    await config.flushOfflineQueue();
    final list = await config.pendingPunches();
    if (mounted) setState(() => _pending = list);
  }

  static String _punchLabel(Map<String, dynamic> p) {
    final at = parseThai(p['at']?.toString() ?? '');
    final t = at == null ? '' : '${at.day}/${at.month} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    return '${p['dir'] == 'out' ? 'ออก' : 'เข้า'} $t';
  }

  Future<void> _reload() async {
    final had = _summary != null || _history.isNotEmpty;
    if (!had) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _error = null);
    }
    try {
      final api = context.read<AppConfig>().apiClient;
      final summary = await api.getAttendanceSummary();
      final now = thaiNow();
      final from = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
      final to = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      var history = <Map<String, dynamic>>[];
      try {
        history = await api.getAttendance(dateFrom: from, dateTo: to);
      } catch (e, s) {
        ErrorReporting.report(e, s);
      }
      // คะแนนลงเวลา — optional: older servers / points off just hide the card.
      Map<String, dynamic>? points;
      try {
        points = await api.getHrPointsSummary();
      } catch (_) {}
      // Map API Config (company tiles); older servers: keep the built-in OSM tiles.
      try {
        NxMapTiles.apply(await api.getMapConfig());
      } catch (_) {}
      _syncCheckoutReminder(summary, points);
      if (mounted) {
        setState(() {
          _summary = summary;
          _points = points;
          _history = history;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  /// Local "don't forget to check out" reminder: on while checked in with points pending, off otherwise.
  void _syncCheckoutReminder(Map<String, dynamic>? summary, Map<String, dynamic>? points) {
    final checkedIn = summary?['clock_in_at'] != null && summary?['clock_out_at'] == null;
    final today = points?['today'] is Map ? Map<String, dynamic>.from(points!['today'] as Map) : const <String, dynamic>{};
    final pending = today['pending'] is Map ? Map<String, dynamic>.from(today['pending'] as Map) : null;
    final rules = points?['rules'] is Map ? Map<String, dynamic>.from(points!['rules'] as Map) : const <String, dynamic>{};
    if (points?['enabled'] == true && checkedIn && pending?['needs'] == 'checkout' && pointsInt(pending?['potential']) > 0) {
      CheckoutReminder.instance.schedule(end: rules['end']?.toString(), potential: pointsInt(pending?['potential']));
    } else {
      CheckoutReminder.instance.cancel();
    }
  }

  /// Opens the clock in / out window (map, time, place, optional photos).
  Future<void> _clock({required bool inn, bool autoConfirm = false}) async {
    final r = await showAttendancePunchSheet(context, clockIn: inn, clockedInAt: parseThai(_summary?['clock_in_at']), location: _location, autoConfirm: autoConfirm);
    if (r == null || !mounted) return;
    // the phone's ลงเวลา widget flips to the new state
    unawaited(DeviceWidgetSync.instance.refresh());
    if (r.queued) {
      await _loadPending();
    } else {
      await _reload();
    }
  }

  /// Where a punch was made: small map + coordinates + address.
  void _showPlace(String title, DateTime? at, Object? lat, Object? lng, Object? address) {
    showNxPlacePanel(context, title: title, at: at, lat: lat, lng: lng, address: address);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = _summary;
    final inAt = parseThai(s?['clock_in_at']);
    final outAt = parseThai(s?['clock_out_at']);
    const green = Color(0xFF16A34A), orange = Color(0xFFEA580C);
    final state = inAt == null ? 0 : (outAt == null ? 1 : 2);
    final now = thaiNow();
    final stateColor = [cs.onSurfaceVariant, green, cs.primary][state];

    Widget punchRow(String label, DateTime at, Object? lat, Object? lng, Object? address, Color color, IconData icon, {bool offsite = false}) => InkWell(
      key: ValueKey('att-$label'),
      borderRadius: BorderRadius.circular(16),
      onTap: () => _showPlace(label, at, lat, lng, address),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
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
                  Row(
                    children: [
                      Text('${tr(label)}  ${_hm(at)}', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                      if (offsite) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                          child: Text(tr('นอกสถานที่'), style: theme.textTheme.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    (address?.toString() ?? '').isNotEmpty
                        ? address.toString()
                        : (lat != null ? '${double.tryParse('$lat')?.toStringAsFixed(5)}, ${double.tryParse('$lng')?.toStringAsFixed(5)}' : tr('ไม่มีพิกัด')),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Icon(NxI.mapPin, size: 18, color: cs.outline),
          ],
        ),
      ),
    );

    return NxScrollScaffold(
      header: const NxAppHeader(title: 'ลงเวลา'),
      body: _loading
          ? const _AttendanceSkeleton()
          : NxRefresh(
              color: cs.primary,
              onRefresh: _reload,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: NxBreakpoint.of(context).scrollPadding(context),
                children: [
                  // Today: state, both punches (tap for map), and the one action.
                  Container(
                    key: const ValueKey('att-today'),
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(26),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color.alphaBlend(stateColor.withValues(alpha: 0.12), cs.surfaceContainerHighest), cs.surfaceContainerHighest],
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(thaiDateTime(now).split(' · ').first, style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(color: stateColor.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(state == 0 ? NxI.clock : NxI.checkCircle, size: 14, color: stateColor),
                                  const SizedBox(width: 4),
                                  Text(
                                    tr(['ยังไม่ได้ลงเวลา', 'เข้างานแล้ว', 'ลงเวลาครบแล้ว'][state]),
                                    key: const ValueKey('att-state'),
                                    style: theme.textTheme.labelMedium?.copyWith(color: stateColor, fontWeight: FontWeight.w800),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          state == 0
                              ? tr('ยังไม่ได้ลงเวลาเข้า')
                              : state == 1
                              ? tr('ทำงานไปแล้ว ${stayDuration(inAt!, now)}')
                              : tr('รวมเวลาทำงาน ${stayDuration(inAt!, outAt!)}'),
                          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        if (inAt != null) ...[
                          const SizedBox(height: 8),
                          punchRow('เข้างาน', inAt, s?['clock_in_lat'], s?['clock_in_lng'], s?['clock_in_address'], green, NxI.signIn, offsite: s?['clock_in_mode'] == 'offsite'),
                        ],
                        if (outAt != null) punchRow('ออกงาน', outAt, s?['clock_out_lat'], s?['clock_out_lng'], s?['clock_out_address'], orange, NxI.signOut, offsite: s?['clock_out_mode'] == 'offsite'),
                        if (state == 1 && _points?['enabled'] == true)
                          Builder(builder: (_) {
                            final today = _points?['today'] is Map ? Map<String, dynamic>.from(_points!['today'] as Map) : const <String, dynamic>{};
                            final text = pointsPendingText(today['pending'], nowHm: hmOf(now));
                            return text == null ? const SizedBox.shrink() : PointsPendingHint(text: text);
                          }),
                        if (state == 2 && _points?['enabled'] == true)
                          Builder(builder: (_) {
                            final today = _points?['today'] is Map ? Map<String, dynamic>.from(_points!['today'] as Map) : const <String, dynamic>{};
                            final reasons = today['reasons'] as List? ?? const [];
                            if (pointsInt(today['earned']) > 0 || reasons.isEmpty) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Text(
                                '${tr('วันนี้ยังไม่ได้คะแนน')}: ${reasons.map(pointsReasonText).join(' · ')}',
                                key: const ValueKey('att-no-points'),
                                style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            );
                          }),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          key: const ValueKey('att-action'),
                          onPressed: _busy || state == 2 ? null : () => _clock(inn: state == 0),
                          style: FilledButton.styleFrom(
                            backgroundColor: state == 0 ? green : orange,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(54),
                            textStyle: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          icon: Icon(state == 0 ? NxI.signIn : (state == 1 ? NxI.signOut : NxI.checkCircle)),
                          label: Text(tr(['ลงเวลาเข้า', 'ลงเวลาออก', 'ลงเวลาครบวันนี้แล้ว'][state])),
                        ),
                      ],
                    ),
                  ),
                  if (_points?['enabled'] == true) ...[
                    const SizedBox(height: 12),
                    _PointsCard(points: _points!, onTap: () => context.push(AppRoutes.hrPoints)),
                  ],
                  if (_pending.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    NxSurfaceCard(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tr('รอส่ง (ลงเวลาตอนออฟไลน์)'), style: theme.textTheme.titleSmall),
                          const SizedBox(height: 4),
                          Text(tr(_pending.map(_punchLabel).join(' · ')), style: theme.textTheme.bodySmall),
                          Text(
                            tr('จะส่งด้วยเวลาตามที่กดในเครื่อง เมื่อมีอินเทอร์เน็ต'),
                            style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                          TextButton(onPressed: _loadPending, child: Text(tr('ส่งตอนนี้'))),
                        ],
                      ),
                    ),
                  ],
                  for (final f in context.select((AppConfig c) => c.failedPunches)) ...[
                    const SizedBox(height: 12),
                    NxSurfaceCard(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tr('ส่งการลงเวลาไม่สำเร็จ: ${_punchLabel(f)}'), style: theme.textTheme.titleSmall?.copyWith(color: cs.error)),
                          Text(tr(f['error']?.toString() ?? ''), style: theme.textTheme.bodySmall),
                          Text(tr('แจ้ง HR พร้อมเวลานี้เพื่อแก้ไขในระบบ'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(onPressed: () => context.read<AppConfig>().dismissFailedPunch(f), child: Text(tr('แจ้ง HR แล้ว'))),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(tr(formatApiError(_error!)), style: TextStyle(color: cs.error)),
                    const SizedBox(height: 8),
                    TextButton(onPressed: _reload, child: Text(tr('ลองใหม่'))),
                  ],
                  if (_history.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Text(tr('ประวัติเดือนนี้'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    NxSurfaceCard(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                      child: Column(
                        children: [
                          for (final (i, row) in _history.take(31).indexed) ...[
                            if (i > 0) Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
                            Builder(
                              builder: (context) {
                                final a = parseThai(row['clock_in_at']), b = parseThai(row['clock_out_at']);
                                final (offIn, offOut) = offlinePunchFlags(row);
                                return InkWell(
                                  onTap: a == null ? null : () => _showPlace('เข้างาน', a, row['clock_in_lat'], row['clock_in_lng'], row['clock_in_address']),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 10),
                                    child: Row(
                                      children: [
                                        SizedBox(
                                          width: 92,
                                          child: Text(
                                            thaiDate(row['work_date'], year: uiYear),
                                            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                                          ),
                                        ),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                [
                                                  if (a != null) '${tr('เข้า')} ${_hm(a)}${offIn ? '*' : ''}',
                                                  if (b != null) '${tr('ออก')} ${_hm(b)}${offOut ? '*' : ''}',
                                                ].join('  ·  '),
                                                style: theme.textTheme.bodyMedium,
                                              ),
                                              if (outsideDistance(row) case final d?)
                                                Text(
                                                  tr('นอกพื้นที่ · ${formatMeters(d)}'),
                                                  key: const ValueKey('att-row-outside'),
                                                  style: theme.textTheme.labelSmall?.copyWith(color: kAttendanceWarn, fontWeight: FontWeight.w700),
                                                ),
                                            ],
                                          ),
                                        ),
                                        if (a != null && b != null)
                                          Text(stayDuration(a, b), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (_history.any((r) => offlinePunchFlags(r).$1 || offlinePunchFlags(r).$2))
                      Padding(
                        padding: const EdgeInsets.only(top: 6, left: 4),
                        child: Text(tr('* ลงเวลาตอนออฟไลน์ ส่งภายหลัง'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                      ),
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }
}

/// Balance + this week's bonus progress; taps through to คะแนนลงเวลา.
class _PointsCard extends StatelessWidget {
  const _PointsCard({required this.points, required this.onTap});
  final Map<String, dynamic> points;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final week = points['week'] is Map ? Map<String, dynamic>.from(points['week'] as Map) : null;
    final today = points['today'] is Map ? Map<String, dynamic>.from(points['today'] as Map) : const <String, dynamic>{};
    final deadline = today['checkin_deadline']?.toString();
    return NxSurfaceCard(
      key: const ValueKey('att-points'),
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                child: Icon(NxI.medal, color: cs.primary, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('คะแนนสะสม'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                    Text(tr('${pointsInt(points['balance'])} คะแนน'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
              if (today['is_working_day'] == true && deadline != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
                  child: Text(
                    tr('เข้างานไม่เกิน $deadline'),
                    style: theme.textTheme.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w800),
                  ),
                ),
              const SizedBox(width: 4),
              Icon(NxI.caretRight, size: 18, color: cs.outline),
            ],
          ),
          if (week != null) ...[const SizedBox(height: 14), PointsWeekStrip(week: week, compact: true)],
        ],
      ),
    );
  }
}

/// Farthest distance of a punch flagged outside every office (server columns), or null.
num? outsideDistance(Map<String, dynamic> row) {
  bool on(Object? v) => v == true || v?.toString() == '1';
  num? d;
  for (final w in ['clock_in', 'clock_out']) {
    if (!on(row['${w}_outside'])) continue;
    final v = row['${w}_distance_m'];
    final n = v is num ? v : num.tryParse('$v');
    if (n != null && (d == null || n > d)) d = n;
  }
  return d;
}

/// (clock-in, clock-out) sent later from the app without network — the server
/// flags them (`clock_*_offline`, `source = app_offline`).
(bool, bool) offlinePunchFlags(Map<String, dynamic> row) {
  bool on(Object? v) => v == true || v?.toString() == '1';
  return (
    row['clock_in_at'] != null && (on(row['clock_in_offline']) || row['source'] == 'app_offline'),
    row['clock_out_at'] != null && on(row['clock_out_offline']),
  );
}

String _hm(dynamic raw) {
  final d = raw is DateTime ? raw : parseThai(raw);
  if (d == null) return '$raw';
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Attendance while loading: the gradient today card (date, state pill,
/// headline, the 54 px clock button) and this month's history rows.
class _AttendanceSkeleton extends StatelessWidget {
  const _AttendanceSkeleton();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return NxSkeleton(
      key: const ValueKey('att-skeleton'),
      child: NxSkeletonListView(
        padding: NxBreakpoint.of(context).scrollPadding(context),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.alphaBlend(cs.primary.withValues(alpha: 0.08), cs.surfaceContainerHighest), cs.surfaceContainerHighest],
              ),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [NxBone(width: 120, height: 13), Spacer(), NxBone(width: 104, height: 24, radius: 12)]),
                SizedBox(height: 14),
                NxBoneLine(0.62, height: 24, radius: 10),
                SizedBox(height: 18),
                NxBone(height: 54, radius: 27),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const NxBone(width: 110, height: 15),
          const SizedBox(height: 10),
          NxSkeletonCard(
            margin: EdgeInsets.zero,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              children: [
                for (var i = 0; i < 5; i++) ...[
                  if (i > 0) Divider(height: 0.5, thickness: 0.5, color: cs.outlineVariant.withValues(alpha: 0.5)),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        const NxBone(width: 64, height: 12),
                        const Spacer(),
                        NxBone(width: i.isEven ? 92 : 76, height: 12),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
