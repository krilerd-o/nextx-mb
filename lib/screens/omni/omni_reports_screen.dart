import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/omni/omni.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';
import 'omni_widgets.dart';

/// Omni Chat help desk report (NEXTX `GET /api/social/reports`): new / closed / open / overdue chats,
/// first-reply time, within-SLA share, satisfaction, per day, per person, per channel, close reasons.
class OmniReportsScreen extends StatefulWidget {
  const OmniReportsScreen({super.key});

  @override
  State<OmniReportsScreen> createState() => _OmniReportsScreenState();
}

class _OmniReportsScreenState extends State<OmniReportsScreen> {
  int _days = 7;
  Map<String, dynamic>? _r;
  Object? _error;
  bool _loading = true;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await _api.getOmniReport(days: _days);
      if (mounted) {
        setState(() {
          _r = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String minutes(dynamic v) {
    final n = v is num ? v.round() : int.tryParse('${v ?? ''}');
    if (n == null) return '—';
    if (n < 60) return '$n ${tr('นาที')}';
    final h = n ~/ 60, m = n % 60;
    return m == 0 ? '$h ${tr('ชม.')}' : '$h ${tr('ชม.')} $m ${tr('นาที')}';
  }

  Widget _kpi(String label, String value, IconData icon, Color color, {String? key}) {
    final theme = Theme.of(context);
    return Container(
      key: key == null ? null : ValueKey(key),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(height: 8),
        Text(value, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: color)),
        Text(tr(label), maxLines: 2, style: theme.textTheme.bodySmall),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final r = _r;
    final t = r?['totals'] is Map ? Map<String, dynamic>.from(r!['totals'] as Map) : const <String, dynamic>{};
    final perDay = extractMapList(r?['per_day']);
    final agents = extractMapList(r?['agents']);
    final channels = extractMapList(r?['channels']);
    final reasons = extractMapList(r?['close_reasons']);
    final maxDay = perDay.fold<int>(1, (m, d) => [m, (d['new'] as num?)?.toInt() ?? 0, (d['closed'] as num?)?.toInt() ?? 0].reduce((a, b) => a > b ? a : b));
    Widget section(String s) => Padding(padding: const EdgeInsets.fromLTRB(16, 22, 16, 8), child: Text(tr(s), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)));

    return Scaffold(
      appBar: AppBar(title: Text(tr('รายงาน Omni Chat'))),
      body: _error != null && r == null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(formatApiError(_error!), textAlign: TextAlign.center)))
          : NxRefresh(
              onRefresh: _load,
              child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.only(bottom: 32), children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: SegmentedButton<int>(
                    key: const ValueKey('omni-report-days'),
                    segments: [
                      for (final d in const [7, 30, 90]) ButtonSegment(value: d, label: Text('$d ${tr('วัน')}')),
                    ],
                    selected: {_days},
                    onSelectionChanged: (v) {
                      setState(() => _days = v.first);
                      _load();
                    },
                  ),
                ),
                if (_loading) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator(minHeight: 2)),
                if (r != null) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 1.25,
                      children: [
                        _kpi('แชทใหม่', '${t['new'] ?? 0}', NxI.chatsCircle, cs.primary, key: 'omni-kpi-new'),
                        _kpi('ปิดเรื่องแล้ว', '${t['closed'] ?? 0}', NxI.archive, const Color(0xFF16A34A), key: 'omni-kpi-closed'),
                        _kpi('ตอบครั้งแรกเฉลี่ย', minutes(t['avg_first_reply_minutes']), NxI.clock, const Color(0xFF0EA5E9), key: 'omni-kpi-first'),
                        _kpi(
                          r['sla_minutes'] == null ? 'ตอบทันเวลา (ยังไม่ตั้ง SLA)' : 'ตอบทันใน ${r['sla_minutes']} นาที',
                          t['within_sla_pct'] == null ? '—' : '${t['within_sla_pct']}%',
                          NxI.checkCircle,
                          const Color(0xFF8B5CF6),
                        ),
                        _kpi('ยังเปิดอยู่ / เกินเวลา', '${t['open_now'] ?? 0} / ${t['overdue_now'] ?? 0}', NxI.warningCircle, (t['overdue_now'] ?? 0) == 0 ? const Color(0xFF64748B) : cs.error),
                        _kpi('ความพึงพอใจ', t['csat_avg'] == null ? '—' : '★ ${t['csat_avg']} (${t['csat_count']})', NxI.star, const Color(0xFFF59E0B), key: 'omni-kpi-csat'),
                      ],
                    ),
                  ),
                  section('แชทใหม่ / ปิดเรื่อง รายวัน'),
                  SizedBox(
                    height: 150,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        for (final d in perDay.length > 31 ? perDay.sublist(perDay.length - 31) : perDay)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 1.5),
                              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                Expanded(child: Container(height: 4 + 120 * ((d['new'] as num?)?.toDouble() ?? 0) / maxDay, decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(3)))),
                                const SizedBox(width: 1),
                                Expanded(child: Container(height: 4 + 120 * ((d['closed'] as num?)?.toDouble() ?? 0) / maxDay, decoration: BoxDecoration(color: const Color(0xFF16A34A), borderRadius: BorderRadius.circular(3)))),
                              ]),
                            ),
                          ),
                      ]),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                    child: Row(children: [
                      Container(width: 10, height: 10, decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(3))),
                      const SizedBox(width: 4),
                      Text(tr('แชทใหม่'), style: theme.textTheme.labelSmall),
                      const SizedBox(width: 12),
                      Container(width: 10, height: 10, decoration: BoxDecoration(color: const Color(0xFF16A34A), borderRadius: BorderRadius.circular(3))),
                      const SizedBox(width: 4),
                      Text(tr('ปิดเรื่อง'), style: theme.textTheme.labelSmall),
                    ]),
                  ),
                  section('รายคน'),
                  for (final a in agents)
                    ListTile(
                      dense: true,
                      leading: CircleAvatar(radius: 16, backgroundColor: cs.primary.withValues(alpha: 0.12), child: Icon(a['user_id'] == null ? NxI.users : NxI.user, size: 16, color: cs.primary)),
                      title: Text(a['user_id'] == null ? tr('ยังไม่มีผู้รับ') : '${a['name'] ?? '#${a['user_id']}'}'),
                      subtitle: Text('${tr('ใหม่')} ${a['new']} · ${tr('ปิด')} ${a['closed']} · ${tr('เปิดอยู่')} ${a['open']}${a['csat_avg'] == null ? '' : ' · ★ ${a['csat_avg']}'}'),
                      trailing: Text(minutes(a['avg_first_reply_minutes']), style: theme.textTheme.labelMedium),
                    ),
                  if (channels.isNotEmpty) section('รายช่องทาง'),
                  for (final c in channels)
                    ListTile(
                      dense: true,
                      leading: OmniPlatformBadge(platform: OmniPlatform.of('${c['platform']}'), size: 28),
                      title: Text('${c['name'] ?? ''}'),
                      trailing: Text('${c['new']} ${tr('แชท')}'),
                    ),
                  if (reasons.isNotEmpty) section('เหตุผลการปิดเรื่อง'),
                  for (final x in reasons)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      child: Row(children: [
                        Expanded(flex: 3, child: Text(tr('${x['reason']}'))),
                        Expanded(
                          flex: 5,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: (x['count'] as num).toDouble() / ((reasons.first['count'] as num).toDouble()),
                              minHeight: 8,
                              backgroundColor: cs.surfaceContainerHighest,
                            ),
                          ),
                        ),
                        SizedBox(width: 36, child: Text('${x['count']}', textAlign: TextAlign.end)),
                      ]),
                    ),
                ],
              ]),
            ),
    );
  }
}
