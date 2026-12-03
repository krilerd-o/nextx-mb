import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/thai_time.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_cached_future.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import '../crm/deal_pipeline_screen.dart' show dealMoneyShort;
import '../dashboard/home_chart_data.dart';
import '../dashboard/home_charts.dart';
import 'report_specs.dart';

/// Period chips of every dashboard (the web computes the same presets).
enum DashPeriod { d7, d30, d90, month, year }

String dashPeriodLabel(DashPeriod p) => switch (p) {
      DashPeriod.d7 => '7 วัน',
      DashPeriod.d30 => '30 วัน',
      DashPeriod.d90 => '90 วัน',
      DashPeriod.month => 'เดือนนี้',
      DashPeriod.year => 'ปีนี้',
    };

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// `dateFrom` / `dateTo` (Bangkok dates) for [p], ending [today].
({String from, String to}) dashRange(DashPeriod p, DateTime today) {
  final t = DateTime(today.year, today.month, today.day);
  final from = switch (p) {
    DashPeriod.d7 => t.subtract(const Duration(days: 6)),
    DashPeriod.d30 => t.subtract(const Duration(days: 29)),
    DashPeriod.d90 => t.subtract(const Duration(days: 89)),
    DashPeriod.month => DateTime(t.year, t.month, 1),
    DashPeriod.year => DateTime(t.year, 1, 1),
  };
  return (from: _ymd(from), to: _ymd(t));
}

num? _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');

/// Value at a dotted [path] (`counts.done`) of [row].
Object? dashPick(Object? row, String path) {
  Object? cur = row;
  for (final p in path.split('.')) {
    if (cur is! Map) return null;
    cur = cur[p];
  }
  return cur;
}

/// The number a KPI shows (object KPIs pick [DashKpi.field], else count / amount / rate).
num? dashKpiValue(Map<String, dynamic> kpis, DashKpi k) {
  final v = kpis[k.key];
  if (v is Map) {
    for (final f in [?k.field, 'count', 'amount', 'rate']) {
      final n = _num(v[f]);
      if (n != null) return n;
    }
    return null;
  }
  return _num(v);
}

String dashFormat(num? v, DashFmt fmt) {
  if (v == null) return '–';
  switch (fmt) {
    case DashFmt.baht:
      return dealMoneyShort(v);
    case DashFmt.rate:
      // Rates come as 0..1 or as a percent.
      final pct = v.abs() <= 1 ? v * 100 : v;
      return '${pct.toStringAsFixed(pct >= 10 || pct == pct.roundToDouble() ? 0 : 1)}%';
    case DashFmt.days:
      return '${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1)} ${tr('วัน')}';
    case DashFmt.hours:
      return '${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1)} ${tr('ชม.')}';
    case DashFmt.count:
      final i = v.round();
      return i.abs() >= 10000 ? dealMoneyShort(i).substring(1) : '$i';
  }
}

/// Bucket keys from the server: `__none__` / `__other__` / snake_case → readable.
String dashKeyLabel(Object? key) {
  final k = '${key ?? ''}';
  if (k == '__none__' || k == 'none' || k.isEmpty) return 'ไม่ระบุ';
  if (k == '__other__') return 'อื่น ๆ';
  return k.replaceAll('_', ' ');
}

/// One sales / service dashboard: period chips, "mine" toggle, KPI tiles, then charts.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, required this.spec});
  final DashSpec spec;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  DashPeriod _period = DashPeriod.d30;
  bool _mine = false;
  int _rev = 0;

  Future<Map<String, dynamic>> _load() {
    final config = context.read<AppConfig>();
    final r = dashRange(_period, thaiNow());
    final uid = config.session.userId;
    final mine = widget.spec.mineParam;
    return config.apiClient.getDashboard(widget.spec.path, {
      'dateFrom': r.from,
      'dateTo': r.to,
      if (_mine && mine != null && uid != null && uid.isNotEmpty) mine: uid,
    });
  }

  void _set(VoidCallback f) => setState(() {
        f();
        _rev++;
      });

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    return Scaffold(
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(64),
        child: SafeArea(bottom: false, child: NxAppHeader(title: spec.title)),
      ),
      body: Column(
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                if (spec.mineParam != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      key: const ValueKey('dash-mine'),
                      label: Text(tr('ของฉัน')),
                      selected: _mine,
                      showCheckmark: false,
                      avatar: const Icon(NxI.user, size: 16),
                      onSelected: (v) => _set(() => _mine = v),
                    ),
                  ),
                for (final p in DashPeriod.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: ValueKey('dash-period-${p.name}'),
                      label: Text(tr(dashPeriodLabel(p))),
                      selected: _period == p,
                      showCheckmark: false,
                      onSelected: (_) => _set(() => _period = p),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: NxCachedFuture<Map<String, dynamic>>(
              revision: _rev,
              load: _load,
              skeleton: const NxSkeletonList(),
              builder: (context, data) => _body(context, data),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, Map<String, dynamic> data) {
    final theme = Theme.of(context);
    final kpis = data['kpis'] is Map ? Map<String, dynamic>.from(data['kpis'] as Map) : <String, dynamic>{};
    final prev = data['kpis_prev'] is Map ? Map<String, dynamic>.from(data['kpis_prev'] as Map) : null;
    return ListView(
      key: const ValueKey('dash-body'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        if (data['partial'] == true)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(tr('บางส่วนโหลดไม่สำเร็จ — ตัวเลขอาจไม่ครบ'), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
          ),
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 600 ? 3 : 2;
            final w = (c.maxWidth - (cols - 1) * 10) / cols;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final k in widget.spec.kpis)
                  SizedBox(width: w, child: _KpiTile(kpi: k, value: dashKpiValue(kpis, k), prev: prev == null ? null : dashKpiValue(prev, k))),
              ],
            );
          },
        ),
        for (final s in widget.spec.sections) ..._section(context, s, data[s.key]),
      ],
    );
  }

  List<Widget> _section(BuildContext context, DashSection s, Object? raw) {
    if (raw is! List || raw.isEmpty) return const [];
    final rows = [for (final r in raw) if (r is Map) Map<String, dynamic>.from(r)];
    final Widget child;
    switch (s.kind) {
      case DashKind.trend:
        final d = SeriesData(
          labels: [for (final r in rows) _shortKey('${r['key'] ?? ''}')],
          series: {for (final e in s.series.entries) tr(e.value): [for (final r in rows) (_num(dashPick(r, e.key)) ?? 0).toDouble()]},
        );
        child = SizedBox(height: 200, child: ColumnsChart(d, baht: s.baht, empty: tr('ยังไม่มีข้อมูลในช่วงนี้')));
      case DashKind.bars:
        child = DashBars(rows: rows, field: s.field, baht: s.baht);
      case DashKind.people:
        child = DashPeople(rows: rows, field: s.field, baht: s.baht);
    }
    return [
      const SizedBox(height: 20),
      Text(tr(s.title), style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      Card(
        key: ValueKey('dash-section-${s.key}'),
        margin: EdgeInsets.zero,
        child: Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 8), child: child),
      ),
    ];
  }

  /// `2026-11-30` → `30/11`, `2026-11` → `11/26`.
  String _shortKey(String k) {
    final d = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(k);
    if (d != null) return '${int.parse(d[3]!)}/${int.parse(d[2]!)}';
    final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(k);
    if (m != null) return '${int.parse(m[2]!)}/${m[1]!.substring(2)}';
    return k;
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({required this.kpi, required this.value, this.prev});
  final DashKpi kpi;
  final num? value;
  final num? prev;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final p = prev;
    final v = value;
    final delta = (p != null && v != null && p != 0) ? (v - p) / p.abs() * 100 : null;
    return Container(
      key: ValueKey('dash-kpi-${kpi.key}'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(14), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr(kpi.label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 4),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Flexible(child: Text(dashFormat(v, kpi.fmt), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
          if (delta != null && delta.abs() >= 1) ...[
            const SizedBox(width: 6),
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                '${delta > 0 ? '▲' : '▼'}${delta.abs().round()}%',
                style: theme.textTheme.labelSmall?.copyWith(color: delta > 0 ? const Color(0xFF16A34A) : cs.error, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ]),
      ]),
    );
  }
}

/// Ranked horizontal bars (top 8).
class DashBars extends StatelessWidget {
  const DashBars({super.key, required this.rows, required this.field, this.baht = false});
  final List<Map<String, dynamic>> rows;
  final String field;
  final bool baht;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final list = [for (final r in rows) (label: '${r['label'] ?? r['label_th'] ?? dashKeyLabel(r['key'])}', v: _num(dashPick(r, field)) ?? 0)]
        .where((e) => e.v != 0)
        .take(8)
        .toList();
    if (list.isEmpty) {
      return Padding(padding: const EdgeInsets.all(12), child: Text(tr('ยังไม่มีข้อมูลในช่วงนี้'), style: theme.textTheme.bodySmall));
    }
    final max = list.map((e) => e.v.abs()).reduce((a, b) => a > b ? a : b);
    return Column(children: [
      for (final e in list)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(tr(e.label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall)),
              Text(baht ? dealMoneyShort(e.v) : dashFormat(e.v, DashFmt.count), style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: max == 0 ? 0 : (e.v.abs() / max).toDouble(), minHeight: 8, backgroundColor: cs.surfaceContainerHighest, color: cs.primary),
            ),
          ]),
        ),
    ]);
  }
}

/// A ranked people list: medal for the top 3, value on the right.
class DashPeople extends StatelessWidget {
  const DashPeople({super.key, required this.rows, required this.field, this.baht = false});
  final List<Map<String, dynamic>> rows;
  final String field;
  final bool baht;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final list = [...rows]..sort((a, b) => (_num(dashPick(b, field)) ?? 0).compareTo(_num(dashPick(a, field)) ?? 0));
    const medals = ['🥇', '🥈', '🥉'];
    return Column(children: [
      for (var i = 0; i < list.length && i < 10; i++)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: SizedBox(
            width: 32,
            child: Center(child: i < 3 ? Text(medals[i], style: const TextStyle(fontSize: 20)) : Text('${i + 1}', style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant))),
          ),
          title: Text('${list[i]['name'] ?? list[i]['label'] ?? list[i]['owner_name'] ?? '-'}', maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Text(
            baht ? dealMoneyShort(_num(dashPick(list[i], field)) ?? 0) : dashFormat(_num(dashPick(list[i], field)), DashFmt.count),
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
    ]);
  }
}
