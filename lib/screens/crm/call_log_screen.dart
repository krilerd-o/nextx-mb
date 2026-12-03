import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/nx_breakpoint.dart';
import '../../core/nx_launch.dart';
import '../../core/nx_page_route.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../widgets/fields/field_ui_type.dart';
import '../../widgets/fields/nx_form_field.dart';
import '../../widgets/fields/nx_pick_option.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_cached_future.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_split_view.dart';
import '../dashboard/home_chart_data.dart';
import '../dashboard/home_charts.dart';
import '../reports/dashboard_screen.dart' show DashBars;

/// Call results the server accepts (`/api/call-log/:id/result`).
const kCallOutcomes = <String, String>{
  'connected': 'ติดต่อได้',
  'no_answer': 'ไม่รับสาย',
  'busy': 'สายไม่ว่าง',
  'callback': 'ขอให้โทรกลับ',
  'wrong_number': 'เบอร์ผิด',
  'other': 'อื่น ๆ',
};

String callOutcomeLabel(Object? v) => kCallOutcomes['${v ?? ''}'] ?? (('${v ?? ''}').isEmpty ? 'ไม่ระบุ' : '$v');

/// Work-list date presets (server names → chip text).
const kCallPresets = <String, String>{
  'today': 'วันนี้',
  'thisweek': 'สัปดาห์นี้',
  'thismonth': 'เดือนนี้',
  'last30days': '30 วันล่าสุด',
  'nextweek': 'สัปดาห์หน้า',
};

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _dur(num? sec) {
  if (sec == null || sec <= 0) return '–';
  final s = sec.round();
  return s >= 60 ? '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')} ${tr('นาที')}' : '$s ${tr('วินาที')}';
}

num? _n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');

/// Call log: today's calls to make, my target, reports, and the team.
class CallLogScreen extends StatefulWidget {
  const CallLogScreen({super.key, this.initialTab = 0});
  final int initialTab;

  @override
  State<CallLogScreen> createState() => _CallLogScreenState();
}

class _CallLogScreenState extends State<CallLogScreen> {
  bool _team = false;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      initialIndex: widget.initialTab.clamp(0, 3),
      child: Scaffold(
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(112),
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              NxAppHeader(
                title: 'บันทึกการโทร',
                actions: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      key: const ValueKey('call-scope-team'),
                      label: Text(tr('ทีม')),
                      avatar: const Icon(NxI.users, size: 16),
                      selected: _team,
                      showCheckmark: false,
                      onSelected: (v) => setState(() => _team = v),
                    ),
                  ),
                ],
              ),
              TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  Tab(key: const ValueKey('call-tab-work'), text: tr('รายการโทร')),
                  Tab(key: const ValueKey('call-tab-target'), text: tr('เป้าหมาย')),
                  Tab(key: const ValueKey('call-tab-report'), text: tr('รายงาน')),
                  Tab(key: const ValueKey('call-tab-team'), text: tr('ทีม')),
                ],
              ),
            ]),
          ),
        ),
        body: TabBarView(children: [
          _WorkTab(key: ValueKey('work-$_team'), team: _team),
          _TargetTab(key: ValueKey('target-$_team'), team: _team),
          _ReportTab(key: ValueKey('report-$_team'), team: _team),
          const _TeamTab(),
        ]),
      ),
    );
  }
}

// ── รายการโทร ─────────────────────────────────────────────────────────────

class _WorkTab extends StatefulWidget {
  const _WorkTab({super.key, required this.team});
  final bool team;

  @override
  State<_WorkTab> createState() => _WorkTabState();
}

class _WorkTabState extends State<_WorkTab> with AutomaticKeepAliveClientMixin {
  static const _pageSize = 25;
  String _preset = 'thisweek';
  String _status = 'planned';
  List<Map<String, dynamic>> _rows = [];
  int _page = 1;
  int? _total;
  bool _loading = true;
  bool _more = false;
  Object? _error;
  Map<String, dynamic>? _selected;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool next = false}) async {
    if (next && (_more || _total == null || _rows.length >= _total!)) return;
    setState(() {
      if (next) {
        _more = true;
      } else {
        _loading = _rows.isEmpty;
        _error = null;
      }
    });
    try {
      final page = next ? _page + 1 : 1;
      final r = await context.read<AppConfig>().apiClient.getCallLogWorkPage(
            preset: _preset,
            status: _status,
            scope: widget.team ? 'team' : 'mine',
            page: page,
            limit: _pageSize,
          );
      if (!mounted) return;
      setState(() {
        _rows = next ? [..._rows, ...r.items] : r.items;
        _total = r.total;
        _page = page;
        _loading = false;
        _more = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _more = false;
        if (next) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
        } else {
          _error = e;
        }
      });
    }
  }

  void _filter(VoidCallback f) {
    setState(() {
      f();
      _rows = [];
    });
    _load();
  }

  Future<void> _open(Map<String, dynamic> row) async {
    if (NxBreakpoint.of(context).twoPane) {
      setState(() => _selected = row);
      return;
    }
    final saved = await nxPush<bool>(context, CallLogResultScreen(row: row));
    if (saved == true && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final chips = SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          for (final s in const {'planned': 'รอโทร', 'done': 'โทรแล้ว', 'all': 'ทั้งหมด'}.entries)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('call-status-${s.key}'),
                label: Text(tr(s.value)),
                selected: _status == s.key,
                showCheckmark: false,
                onSelected: (_) => _filter(() => _status = s.key),
              ),
            ),
          const VerticalDivider(width: 16, indent: 8, endIndent: 8),
          for (final p in kCallPresets.entries)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('call-preset-${p.key}'),
                label: Text(tr(p.value)),
                selected: _preset == p.key,
                showCheckmark: false,
                onSelected: (_) => _filter(() => _preset = p.key),
              ),
            ),
        ],
      ),
    );
    Widget body;
    if (_loading) {
      body = const NxSkeletonList();
    } else if (_error != null) {
      body = NxErrorRetry(key: const ValueKey('call-work-error'), error: _error!, onRetry: _load);
    } else if (_rows.isEmpty) {
      body = ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
        const SizedBox(height: 80),
        Icon(NxI.phone, size: 40, color: cs.onSurfaceVariant),
        const SizedBox(height: 8),
        Center(child: Text(tr(_status == 'planned' ? 'ไม่มีสายที่ต้องโทรในช่วงนี้' : 'ไม่มีรายการโทร'))),
      ]);
    } else {
      body = NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels > n.metrics.maxScrollExtent - 300) _load(next: true);
          return false;
        },
        child: ListView.builder(
          key: const ValueKey('call-work-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          itemCount: _rows.length + (_more ? 1 : 0),
          itemBuilder: (context, i) {
            if (i >= _rows.length) return const Padding(padding: EdgeInsets.all(16), child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))));
            return _CallRow(row: _rows[i], team: widget.team, selected: _selected?['id'] == _rows[i]['id'], onTap: () => _open(_rows[i]));
          },
        ),
      );
    }
    return Column(children: [
      chips,
      if (_total != null && !_loading)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Align(alignment: Alignment.centerLeft, child: Text(tr('$_total รายการ'), key: const ValueKey('call-work-total'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant))),
        ),
      Expanded(
        child: NxSplitView(
          onClose: () => setState(() => _selected = null),
          list: RefreshIndicator(onRefresh: _load, child: body),
          detail: _selected == null ? null : CallLogResultScreen(key: ValueKey(_selected!['id']), row: _selected!, embedded: true, onSaved: _load),
        ),
      ),
    ]);
  }
}

class _CallRow extends StatelessWidget {
  const _CallRow({required this.row, required this.team, required this.onTap, this.selected = false});
  final Map<String, dynamic> row;
  final bool team;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final done = '${row['call_status']}' == 'done';
    final who = '${row['related_name'] ?? ''}'.trim();
    final account = '${row['related_account_name'] ?? ''}'.trim();
    final when = '${row[done ? 'called_at' : 'planned_at'] ?? ''}';
    final whenText = when.length >= 16 ? formatThaiField(when, 'planned_at') : '';
    final overdue = !done && when.isNotEmpty && (DateTime.tryParse(when)?.isBefore(DateTime.now()) ?? false);
    return Card(
      key: ValueKey('call-row-${row['id']}'),
      margin: const EdgeInsets.only(bottom: 8),
      color: selected ? cs.secondaryContainer : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: (done ? const Color(0xFF16A34A) : (overdue ? cs.error : cs.primary)).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
              child: Icon(done ? NxI.phoneCall : NxI.phone, size: 20, color: done ? const Color(0xFF16A34A) : (overdue ? cs.error : cs.primary)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(entityTitle(row, module: 'call_log'), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                if (who.isNotEmpty || account.isNotEmpty)
                  Text([who, account].where((e) => e.isNotEmpty).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 2),
                Text(
                  [
                    if (whenText.isNotEmpty) whenText,
                    if (done) tr(callOutcomeLabel(row['outcome'])),
                    if (overdue) tr('เลยเวลา'),
                    if (team && '${row['owner_name'] ?? ''}'.isNotEmpty) '${row['owner_name']}',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(color: overdue ? cs.error : cs.onSurfaceVariant),
                ),
              ]),
            ),
            if ('${row['display_phone'] ?? row['contact_phone'] ?? ''}'.isNotEmpty && !done)
              IconButton(
                key: ValueKey('call-dial-${row['id']}'),
                tooltip: tr('โทร'),
                icon: Icon(NxI.phone, color: cs.primary),
                onPressed: () => nxLaunch(context, Uri(scheme: 'tel', path: '${row['display_phone'] ?? row['contact_phone']}'.trim())),
              ),
          ]),
        ),
      ),
    );
  }
}

// ── เป้าหมาย ───────────────────────────────────────────────────────────────

class _TargetTab extends StatefulWidget {
  const _TargetTab({super.key, required this.team});
  final bool team;

  @override
  State<_TargetTab> createState() => _TargetTabState();
}

class _TargetTabState extends State<_TargetTab> with AutomaticKeepAliveClientMixin {
  String _period = 'day';
  int _rev = 0;

  @override
  bool get wantKeepAlive => true;

  String get _date => _ymd(thaiNow());

  Future<Map<String, dynamic>> _load() async {
    final api = context.read<AppConfig>().apiClient;
    final r = await Future.wait([
      api.getCallLogStats({'period_type': _period, 'period_date': _date, 'scope': widget.team ? 'team' : 'mine'}),
      api.getCallLogTargets(periodType: _period, periodDate: _date),
    ]);
    return {...r[0], 'my_target': r[1]['target']};
  }

  Future<void> _setTarget(Map<String, dynamic>? current) async {
    final picked = await showModalBottomSheet<(int, int)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _TargetSheet(title: tr('ตั้งเป้าการโทร (${_periodLabel(_period)})'), current: current),
    );
    if (picked == null || !mounted) return;
    final (c, cc) = picked;
    try {
      await context.read<AppConfig>().apiClient.saveCallLogTarget(periodType: _period, periodDate: _date, targetCount: c, targetConnected: cc);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('บันทึกเป้าแล้ว'))));
      setState(() => _rev++);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  String _periodLabel(String p) => switch (p) { 'week' => 'สัปดาห์นี้', 'month' => 'เดือนนี้', _ => 'วันนี้' };

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: SegmentedButton<String>(
          key: const ValueKey('call-target-period'),
          showSelectedIcon: false,
          segments: [for (final p in const ['day', 'week', 'month']) ButtonSegment(value: p, label: Text(tr(_periodLabel(p))))],
          selected: {_period},
          onSelectionChanged: (s) => setState(() {
            _period = s.first;
            _rev++;
          }),
        ),
      ),
      Expanded(
        child: NxCachedFuture<Map<String, dynamic>>(
          revision: _rev,
          load: _load,
          builder: (context, d) {
            final target = d['my_target'] is Map ? Map<String, dynamic>.from(d['my_target'] as Map) : null;
            final tc = _n(widget.team ? d['target_count'] : (target?['target_count'] ?? d['target_count'])) ?? 0;
            final tcc = _n(widget.team ? d['target_connected'] : (target?['target_connected'] ?? d['target_connected'])) ?? 0;
            final calls = _n(d['total_calls']) ?? 0;
            final connected = _n(d['connected_count']) ?? 0;
            final outcomes = [for (final o in (d['by_outcome'] as List? ?? const [])) if (o is Map) {'label': callOutcomeLabel(o['outcome']), 'count': o['count']}];
            return ListView(
              key: const ValueKey('call-target-body'),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Row(children: [
                  Expanded(child: _Progress(key: const ValueKey('call-progress-calls'), label: 'โทรแล้ว', value: calls, target: tc, icon: NxI.phone)),
                  const SizedBox(width: 10),
                  Expanded(child: _Progress(key: const ValueKey('call-progress-connected'), label: 'ติดต่อได้', value: connected, target: tcc, icon: NxI.phoneCall)),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: _Stat(label: 'รอโทร', value: '${_n(d['planned_count'])?.round() ?? 0}')),
                  const SizedBox(width: 10),
                  Expanded(child: _Stat(label: 'เวลาเฉลี่ย', value: _dur(_n(d['avg_duration_sec'])))),
                ]),
                if (!widget.team) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('call-target-edit'),
                    onPressed: () => _setTarget(target),
                    icon: const Icon(NxI.crosshair, size: 18),
                    label: Text(tr(target == null ? 'ตั้งเป้าการโทร' : 'แก้เป้าการโทร')),
                  ),
                ],
                if (outcomes.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(tr('ผลการโทร'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(12), child: DashBars(rows: outcomes, field: 'count'))),
                ],
              ],
            );
          },
        ),
      ),
    ]);
  }
}

class _Progress extends StatelessWidget {
  const _Progress({super.key, required this.label, required this.value, required this.target, required this.icon});
  final String label;
  final num value;
  final num target;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final pct = target > 0 ? (value / target).clamp(0, 1).toDouble() : null;
    final hit = target > 0 && value >= target;
    final color = hit ? const Color(0xFF16A34A) : cs.primary;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(16), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(tr(label), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        ]),
        const SizedBox(height: 6),
        Text.rich(TextSpan(children: [
          TextSpan(text: '${value.round()}', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          if (target > 0) TextSpan(text: ' / ${target.round()}', style: theme.textTheme.titleSmall?.copyWith(color: cs.onSurfaceVariant)),
        ])),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: pct ?? 0, minHeight: 8, color: color, backgroundColor: cs.surfaceContainerHighest),
        ),
        const SizedBox(height: 4),
        Text(target > 0 ? (hit ? tr('ถึงเป้าแล้ว') : '${(pct! * 100).round()}%') : tr('ยังไม่ได้ตั้งเป้า'), style: theme.textTheme.labelSmall?.copyWith(color: hit ? color : cs.onSurfaceVariant)),
      ]),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(14), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr(label), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 2),
        Text(value, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      ]),
    );
  }
}

// ── รายงาน ─────────────────────────────────────────────────────────────────

class _ReportTab extends StatefulWidget {
  const _ReportTab({super.key, required this.team});
  final bool team;

  @override
  State<_ReportTab> createState() => _ReportTabState();
}

class _ReportTabState extends State<_ReportTab> with AutomaticKeepAliveClientMixin {
  String _preset = 'last30days';
  int _rev = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    return Column(children: [
      SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          children: [
            for (final p in const {'thisweek': 'สัปดาห์นี้', 'thismonth': 'เดือนนี้', 'last7days': '7 วัน', 'last30days': '30 วัน'}.entries)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  key: ValueKey('call-report-${p.key}'),
                  label: Text(tr(p.value)),
                  selected: _preset == p.key,
                  showCheckmark: false,
                  onSelected: (_) => setState(() {
                    _preset = p.key;
                    _rev++;
                  }),
                ),
              ),
          ],
        ),
      ),
      Expanded(
        child: NxCachedFuture<Map<String, dynamic>>(
          revision: _rev,
          load: () => context.read<AppConfig>().apiClient.getCallLogReport({'view': 'overview', 'preset': _preset, 'scope': widget.team ? 'team' : 'mine'}),
          builder: (context, d) {
            final k = d['kpis'] is Map ? d['kpis'] as Map : const {};
            final trend = [for (final t in (d['trend'] as List? ?? const [])) if (t is Map) t];
            final rate = _n(k['connection_rate']);
            final outcomes = [for (final o in (d['by_outcome'] as List? ?? const [])) if (o is Map) {'label': callOutcomeLabel(o['outcome']), 'count': o['count']}];
            return ListView(
              key: const ValueKey('call-report-body'),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                Row(children: [
                  Expanded(child: _Stat(label: 'โทรทั้งหมด', value: '${_n(k['total_calls'])?.round() ?? 0}')),
                  const SizedBox(width: 10),
                  Expanded(child: _Stat(label: 'ติดต่อได้', value: '${_n(k['connected_count'])?.round() ?? 0}')),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: _Stat(label: 'อัตราติดต่อได้', value: rate == null ? '–' : dashFormatRate(rate))),
                  const SizedBox(width: 10),
                  Expanded(child: _Stat(label: 'เวลาเฉลี่ย (ติด)', value: _dur(_n(k['avg_duration_connected'])))),
                ]),
                if (trend.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(tr('รายวัน'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: SizedBox(
                        height: 200,
                        child: ColumnsChart(
                          SeriesData(
                            labels: [for (final t in trend) _shortDay('${t['date'] ?? ''}')],
                            series: {
                              tr('โทร'): [for (final t in trend) (_n(t['total']) ?? 0).toDouble()],
                              tr('ติดต่อได้'): [for (final t in trend) (_n(t['connected']) ?? 0).toDouble()],
                            },
                          ),
                          empty: tr('ยังไม่มีการโทรในช่วงนี้'),
                        ),
                      ),
                    ),
                  ),
                ],
                if (outcomes.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(tr('ผลการโทร'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(12), child: DashBars(rows: outcomes, field: 'count'))),
                ],
              ],
            );
          },
        ),
      ),
    ]);
  }

  String _shortDay(String d) {
    final m = RegExp(r'^\d{4}-(\d{2})-(\d{2})').firstMatch(d);
    return m == null ? d : '${int.parse(m[2]!)}/${int.parse(m[1]!)}';
  }
}

String dashFormatRate(num v) {
  final pct = v.abs() <= 1 ? v * 100 : v;
  return '${pct.round()}%';
}

// ── ทีม ────────────────────────────────────────────────────────────────────

class _TeamTab extends StatefulWidget {
  const _TeamTab();

  @override
  State<_TeamTab> createState() => _TeamTabState();
}

class _TeamTabState extends State<_TeamTab> with AutomaticKeepAliveClientMixin {
  String _period = 'week';
  int _rev = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 'day', label: Text(tr('วันนี้'))),
            ButtonSegment(value: 'week', label: Text(tr('สัปดาห์นี้'))),
            ButtonSegment(value: 'month', label: Text(tr('เดือนนี้'))),
          ],
          selected: {_period},
          onSelectionChanged: (s) => setState(() {
            _period = s.first;
            _rev++;
          }),
        ),
      ),
      Expanded(
        child: NxCachedFuture<Map<String, dynamic>>(
          revision: _rev,
          load: () => context.read<AppConfig>().apiClient.getCallLogTeamMatrix(periodType: _period, periodDate: _ymd(thaiNow())),
          builder: (context, d) {
            final rows = [for (final r in (d['rows'] as List? ?? const [])) if (r is Map) Map<String, dynamic>.from(r)];
            if (rows.length <= 1) {
              return Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(tr('ยังไม่มีสมาชิกทีมที่คุณดูได้ — หัวหน้าทีมจะเห็นทุกคนในสายงาน'), textAlign: TextAlign.center)));
            }
            return ListView.builder(
              key: const ValueKey('call-team-list'),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final r = rows[i];
                final calls = _n(r['total_calls']) ?? 0;
                final target = _n(r['target_count']) ?? 0;
                final pct = target > 0 ? (calls / target).clamp(0, 1).toDouble() : null;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(
                          child: Text(
                            '${r['owner_name'] ?? r['owner_user_name'] ?? '-'}${r['is_self'] == true ? ' (${tr('ฉัน')})' : ''}',
                            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text('${calls.round()}${target > 0 ? ' / ${target.round()}' : ''}', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                      ]),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: pct ?? 0,
                          minHeight: 6,
                          backgroundColor: cs.surfaceContainerHighest,
                          color: (pct ?? 0) >= 1 ? const Color(0xFF16A34A) : cs.primary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${tr('ติดต่อได้')} ${_n(r['connected_count'])?.round() ?? 0} · ${tr('เฉลี่ย')} ${_dur(_n(r['avg_duration_sec']))}${target <= 0 ? ' · ${tr('ยังไม่ได้ตั้งเป้า')}' : ''}',
                        style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ]),
                  ),
                );
              },
            );
          },
        ),
      ),
    ]);
  }
}

// ── บันทึกผลการโทร ─────────────────────────────────────────────────────────

class CallLogResultScreen extends StatefulWidget {
  const CallLogResultScreen({super.key, required this.row, this.embedded = false, this.onSaved});
  final Map<String, dynamic> row;
  final bool embedded;
  final VoidCallback? onSaved;

  @override
  State<CallLogResultScreen> createState() => _CallLogResultScreenState();
}

class _CallLogResultScreenState extends State<CallLogResultScreen> {
  late String? _outcome = kCallOutcomes.containsKey('${widget.row['outcome']}') ? '${widget.row['outcome']}' : 'connected';
  late final _notes = TextEditingController(text: '${widget.row['notes'] ?? ''}');
  bool _saving = false;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await context.read<AppConfig>().apiClient.postCallLogResult(
            strId(widget.row['id']),
            outcome: _outcome,
            notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
          );
      if (!mounted) return;
      widget.onSaved?.call();
      if (widget.embedded) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('บันทึกแล้ว'))));
      } else {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final row = widget.row;
    final phone = '${row['display_phone'] ?? row['contact_phone'] ?? row['phone'] ?? row['mobile'] ?? ''}'.trim();
    final who = [row['related_name'], row['related_account_name']].where((e) => e != null && '$e'.trim().isNotEmpty).join(' · ');
    final planned = '${row['planned_at'] ?? ''}';
    final body = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (who.isNotEmpty || planned.length >= 16)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (who.isNotEmpty) Text(who, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (planned.length >= 16) Text('${tr('นัดโทร')} ${formatThaiField(planned, 'planned_at')}', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        if (phone.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  key: const ValueKey('call-result-dial'),
                  onPressed: () => nxLaunch(context, Uri(scheme: 'tel', path: phone)),
                  icon: const Icon(NxI.phone),
                  label: Text(tr('โทร $phone')),
                ),
              ),
              IconButton(
                tooltip: tr('คัดลอกเบอร์'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: phone));
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('คัดลอกเบอร์แล้ว'))));
                },
                icon: const Icon(NxI.clipboard),
              ),
            ]),
          ),
        NxFormField(
          uiType: FieldUiType.enumeration,
          label: 'ผลสาย',
          value: _outcome,
          options: [for (final e in kCallOutcomes.entries) NxPickOption(value: e.key, label: e.value)],
          onChanged: (v) => setState(() => _outcome = v?.toString()),
        ),
        const SizedBox(height: 16),
        NxFormField(
          uiType: FieldUiType.longText,
          label: 'บันทึก',
          value: _notes.text,
          onChanged: (v) => _notes.text = v?.toString() ?? '',
        ),
        const SizedBox(height: 20),
        FilledButton(key: const ValueKey('call-result-save'), onPressed: _saving ? null : _save, child: Text(tr('บันทึกผล'))),
      ],
    );
    if (widget.embedded) return Material(child: body);
    return Scaffold(
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(64),
        child: SafeArea(bottom: false, child: NxAppHeader(title: entityTitle(row, module: 'call_log'))),
      ),
      body: body,
    );
  }
}

/// Opens one call from a link (`/call-log?id=…`): loads it, then the result screen.
class CallLogByIdLoader extends StatefulWidget {
  const CallLogByIdLoader({super.key, required this.id});
  final String id;

  @override
  State<CallLogByIdLoader> createState() => _CallLogByIdLoaderState();
}

class _CallLogByIdLoaderState extends State<CallLogByIdLoader> {
  late Future<Map<String, dynamic>> _future = _fetch();

  Future<Map<String, dynamic>> _fetch() async {
    final r = await context.read<AppConfig>().apiClient.getCallLogWorkItem(widget.id);
    return r['call'] is Map ? Map<String, dynamic>.from(r['call'] as Map) : r;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(body: NxSkeletonList());
        }
        if (snap.hasError) {
          return Scaffold(
            appBar: AppBar(),
            body: NxErrorRetry(
              key: const ValueKey('call-link-error'),
              error: snap.error!,
              onRetry: () => setState(() {
                _future = _fetch();
              }),
            ),
          );
        }
        return CallLogResultScreen(row: {...?snap.data, 'id': snap.data?['id'] ?? widget.id});
      },
    );
  }
}

/// [ApiClient] page of the work list.
typedef CallWorkPage = ({List<Map<String, dynamic>> items, int? total});

/// Owns its text controllers, so they outlive the sheet's close animation.
class _TargetSheet extends StatefulWidget {
  const _TargetSheet({required this.title, this.current});
  final String title;
  final Map<String, dynamic>? current;

  @override
  State<_TargetSheet> createState() => _TargetSheetState();
}

class _TargetSheetState extends State<_TargetSheet> {
  late final _calls = TextEditingController(text: '${widget.current?['target_count'] ?? ''}');
  late final _connected = TextEditingController(text: '${widget.current?['target_connected'] ?? ''}');

  @override
  void dispose() {
    _calls.dispose();
    _connected.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('call-target-count'),
          controller: _calls,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: tr('จำนวนสายที่ต้องโทร'), border: const OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('call-target-connected'),
          controller: _connected,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: tr('จำนวนสายที่ติดต่อได้'), border: const OutlineInputBorder()),
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const ValueKey('call-target-save'),
          onPressed: () => Navigator.pop(context, (int.tryParse(_calls.text) ?? 0, int.tryParse(_connected.text) ?? 0)),
          child: Text(tr('บันทึกเป้า')),
        ),
      ]),
    );
  }
}
