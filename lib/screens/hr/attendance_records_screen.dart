import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../services/file_open.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import 'attendance_report_screen.dart' show punchTime;

String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Status → label + colour (same set as the web HR page).
const attendanceStatusLooks = <String, (String, Color)>{
  'on_time': ('ตรงเวลา', Color(0xFF16A34A)),
  'late': ('สาย', Color(0xFFD97706)),
  'missing_out': ('ลืมลงเวลาออก', Color(0xFF7C3AED)),
  'absent': ('ขาด', Color(0xFFDC2626)),
  'leave': ('ลา', Color(0xFF0284C7)),
  'off_day': ('วันหยุด', Color(0xFF64748B)),
};

/// Range presets: this week (Mon–today), last 7 days, this month, last month.
(String, String) attendancePresetRange(String preset, DateTime today) {
  final t = DateTime(today.year, today.month, today.day);
  return switch (preset) {
    'week' => (_ymd(t.subtract(Duration(days: t.weekday - 1))), _ymd(t)),
    'month' => (_ymd(DateTime(t.year, t.month, 1)), _ymd(t)),
    'last_month' => (_ymd(DateTime(t.year, t.month - 1, 1)), _ymd(DateTime(t.year, t.month, 0))),
    _ => (_ymd(t.subtract(const Duration(days: 6))), _ymd(t)),
  };
}

String attendanceHours(num? minutes) {
  if (minutes == null || minutes <= 0) return '—';
  final m = minutes.round();
  return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')} ชม.';
}

/// HR: attendance records over a range — KPI, daily trend, filters, per person, Excel/CSV.
class AttendanceRecordsScreen extends StatefulWidget {
  const AttendanceRecordsScreen({super.key});

  @override
  State<AttendanceRecordsScreen> createState() => _AttendanceRecordsScreenState();
}

class _AttendanceRecordsScreenState extends State<AttendanceRecordsScreen> {
  var _preset = '7d';
  late (String, String) _range = attendancePresetRange(_preset, thaiNow());
  String? _status;
  String? _dept;
  var _q = '';
  var _view = 'records';
  Map<String, dynamic>? _data;
  final _rows = <Map<String, dynamic>>[];
  var _page = 1;
  var _loading = true;
  var _more = false;
  var _exporting = false;
  Object? _error;
  Timer? _debounce;
  var _seq = 0;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load({bool next = false}) async {
    final seq = ++_seq;
    setState(() {
      if (next) {
        _more = true;
      } else {
        _loading = _data == null;
        _error = null;
      }
    });
    try {
      final page = next ? _page + 1 : 1;
      final d = await _api.getAttendanceRecords(from: _range.$1, to: _range.$2, status: _status, department: _dept, q: _q, page: page, limit: 50);
      if (!mounted || seq != _seq) return;
      setState(() {
        _data = d;
        _page = page;
        if (!next) _rows.clear();
        _rows.addAll(((d['list'] as List?) ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)));
        _loading = false;
        _more = false;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = e;
        _loading = false;
        _more = false;
      });
    }
  }

  void _setFilter(VoidCallback f) {
    setState(f);
    _load();
  }

  Future<void> _pickRange() async {
    final now = thaiNow();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      initialDateRange: DateTimeRange(start: DateTime.parse(_range.$1), end: DateTime.parse(_range.$2)),
    );
    if (r == null) return;
    if (r.end.difference(r.start).inDays > 91) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('เลือกได้ไม่เกิน 92 วัน'))));
      return;
    }
    _setFilter(() {
      _preset = 'custom';
      _range = (_ymd(r.start), _ymd(r.end));
    });
  }

  Future<void> _export(String format) async {
    setState(() => _exporting = true);
    try {
      final bytes = await _api.downloadAttendanceRecords(from: _range.$1, to: _range.$2, format: format, status: _status, department: _dept, q: _q);
      await shareFileBytes(bytes, 'attendance_${_range.$1}_${_range.$2}.$format');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final summary = (_data?['summary'] as Map?) ?? const {};
    final kpi = (summary['kpi'] as Map?) ?? const {};
    final trend = ((summary['trend'] as List?) ?? const []).whereType<Map>().toList();
    final people = ((summary['employees'] as List?) ?? const []).whereType<Map>().toList();
    final depts = ((_data?['departments'] as List?) ?? const []).map((e) => '$e').toList();
    final total = (_data?['total'] as num?)?.toInt() ?? 0;

    Widget kpiCard(String label, String value, {String? sub, String? status, Color? color}) {
      final on = status != null && _status == status;
      return InkWell(
        key: ValueKey('att-kpi-${status ?? label}'),
        borderRadius: BorderRadius.circular(14),
        onTap: status == null ? null : () => _setFilter(() => _status = on ? null : status),
        child: Container(
          width: 150,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: on ? (color ?? cs.primary).withValues(alpha: 0.12) : cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: on ? (color ?? cs.primary) : cs.outlineVariant),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr(label), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            Text(value, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: color)),
            if (sub != null) Text(tr(sub), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
      );
    }

    Widget trendChart() {
      if (trend.isEmpty) return const SizedBox.shrink();
      final maxV = trend.map((d) => ((d['present'] as num? ?? 0) + (d['absent'] as num? ?? 0) + (d['leave'] as num? ?? 0)).toDouble()).fold<double>(1, (a, b) => b > a ? b : a);
      Widget seg(num? v, Color c) => (v ?? 0) <= 0 ? const SizedBox.shrink() : Container(height: 70 * (v!.toDouble() / maxV), color: c);
      return Container(
        key: const ValueKey('att-trend'),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(14), border: Border.all(color: cs.outlineVariant)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('แนวโน้มรายวัน'), style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          SizedBox(
            height: 70,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (final d in trend)
                Expanded(
                  child: Tooltip(
                    message: '${d['date']}  ${tr('ตรงเวลา')} ${d['on_time']} · ${tr('สาย')} ${d['late']} · ${tr('ขาด')} ${d['absent']} · ${tr('ลา')} ${d['leave']}',
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: d['working'] == false
                          ? Container(height: 4, color: cs.outlineVariant)
                          : Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                              seg(d['leave'] as num?, attendanceStatusLooks['leave']!.$2),
                              seg(d['absent'] as num?, attendanceStatusLooks['absent']!.$2),
                              seg(d['late'] as num?, attendanceStatusLooks['late']!.$2),
                              seg(((d['present'] as num? ?? 0) - (d['late'] as num? ?? 0)), attendanceStatusLooks['on_time']!.$2),
                            ]),
                    ),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 10, children: [
            for (final k in ['on_time', 'late', 'absent', 'leave'])
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: attendanceStatusLooks[k]!.$2, borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: 4),
                Text(tr(attendanceStatusLooks[k]!.$1), style: theme.textTheme.labelSmall),
              ]),
          ]),
        ]),
      );
    }

    Widget recordTile(Map<String, dynamic> r) {
      final look = attendanceStatusLooks['${r['status']}'];
      return ListTile(
        key: ValueKey('att-row-${r['user_id']}-${r['work_date']}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        title: Text('${r['user_name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text([
          '${r['work_date']}',
          '${tr('เข้า')} ${punchTime(r['clock_in_at'])} · ${tr('ออก')} ${punchTime(r['clock_out_at'])}',
          if ((r['late_minutes'] as num? ?? 0) > 0) '${tr('สาย')} ${r['late_minutes']} ${tr('นาที')}',
          if (r['offsite'] == true) tr('นอกสถานที่'),
        ].join('  ·  ')),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (look != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: look.$2.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
              child: Text(tr(look.$1), style: TextStyle(color: look.$2, fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          Text(attendanceHours(r['worked_minutes'] as num?), style: theme.textTheme.labelSmall),
        ]),
      );
    }

    Widget personTile(Map p) => ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text('${p['user_name'] ?? ''}'),
          subtitle: Text('${p['department'] ?? '-'}  ·  ${tr('มา')} ${p['present']}  ·  ${tr('สาย')} ${p['late']} (${p['late_minutes']} ${tr('นาที')})  ·  ${tr('ขาด')} ${p['absent']}  ·  ${tr('ลา')} ${p['leave']}'),
          trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${p['on_time_rate'] ?? 0}%', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            Text(tr('ตรงเวลา'), style: theme.textTheme.labelSmall),
          ]),
        );

    return NxScrollScaffold(
      header: NxAppHeader(
        title: 'รายการลงเวลา (HR)',
        actions: [
          PopupMenuButton<String>(
            key: const ValueKey('att-export'),
            tooltip: tr('ส่งออก'),
            enabled: !_exporting,
            icon: _exporting ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.downloadSimple),
            onSelected: _export,
            itemBuilder: (_) => [
              PopupMenuItem(value: 'xlsx', child: Text(tr('ส่งออก Excel (.xlsx)'))),
              PopupMenuItem(value: 'csv', child: Text(tr('ส่งออก CSV'))),
            ],
          ),
        ],
      ),
      body: NxRefresh(
        onRefresh: _load,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (_view == 'records' && !_more && _rows.length < total && n.metrics.pixels > n.metrics.maxScrollExtent - 300) _load(next: true);
            return false;
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final p in const [('week', 'สัปดาห์นี้'), ('7d', '7 วันล่าสุด'), ('month', 'เดือนนี้'), ('last_month', 'เดือนก่อน')])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(tr(p.$2)),
                        selected: _preset == p.$1,
                        onSelected: (_) => _setFilter(() {
                          _preset = p.$1;
                          _range = attendancePresetRange(p.$1, thaiNow());
                        }),
                      ),
                    ),
                  ActionChip(
                    key: const ValueKey('att-range'),
                    avatar: const Icon(NxI.calendarBlank, size: 16),
                    label: Text('${_range.$1} – ${_range.$2}'),
                    onPressed: _pickRange,
                  ),
                ]),
              ),
              const SizedBox(height: 10),
              if (_loading)
                const NxSkeletonList(rows: 6)
              else if (_error != null && _data == null)
                Padding(padding: const EdgeInsets.all(24), child: Text(tr(formatApiError(_error!)), textAlign: TextAlign.center))
              else ...[
                SingleChildScrollView(
                  key: const ValueKey('att-kpis'),
                  scrollDirection: Axis.horizontal,
                  child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    kpiCard('อัตราการมา', '${kpi['attendance_rate'] ?? 0}%', sub: '${kpi['present_days'] ?? 0}/${kpi['expected_days'] ?? 0} วันทำงาน'),
                    const SizedBox(width: 8),
                    kpiCard('ตรงเวลา', '${kpi['on_time_rate'] ?? 0}%', sub: '${kpi['on_time'] ?? 0} ครั้ง', status: 'on_time', color: attendanceStatusLooks['on_time']!.$2),
                    const SizedBox(width: 8),
                    kpiCard('สาย', '${kpi['late'] ?? 0}', sub: 'รวม ${kpi['total_late_minutes'] ?? 0} นาที', status: 'late', color: attendanceStatusLooks['late']!.$2),
                    const SizedBox(width: 8),
                    kpiCard('ขาด', '${kpi['absent'] ?? 0}', status: 'absent', color: attendanceStatusLooks['absent']!.$2),
                    const SizedBox(width: 8),
                    kpiCard('ลา', '${kpi['leave'] ?? 0}', status: 'leave', color: attendanceStatusLooks['leave']!.$2),
                    const SizedBox(width: 8),
                    kpiCard('ลืมลงเวลาออก', '${kpi['missing_out'] ?? 0}', status: 'missing_out', color: attendanceStatusLooks['missing_out']!.$2),
                    const SizedBox(width: 8),
                    kpiCard('ชั่วโมงเฉลี่ย/วัน', attendanceHours(kpi['avg_worked_minutes'] as num?), sub: '${kpi['employees'] ?? 0} คน'),
                  ])),
                ),
                const SizedBox(height: 10),
                trendChart(),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('att-search'),
                  decoration: InputDecoration(isDense: true, hintText: tr('ค้นหาชื่อพนักงาน'), prefixIcon: const Icon(NxI.magnifyingGlass)),
                  onChanged: (v) {
                    _debounce?.cancel();
                    _debounce = Timer(const Duration(milliseconds: 350), () => _setFilter(() => _q = v));
                  },
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final s in attendanceStatusLooks.entries)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          key: ValueKey('att-status-${s.key}'),
                          label: Text(tr(s.value.$1)),
                          selected: _status == s.key,
                          onSelected: (on) => _setFilter(() => _status = on ? s.key : null),
                        ),
                      ),
                    if (depts.isNotEmpty)
                      PopupMenuButton<String>(
                        onSelected: (v) => _setFilter(() => _dept = v.isEmpty ? null : v),
                        itemBuilder: (_) => [
                          PopupMenuItem(value: '', child: Text(tr('ทุกแผนก'))),
                          for (final d in depts) PopupMenuItem(value: d, child: Text(d)),
                        ],
                        child: Chip(avatar: const Icon(NxI.buildings, size: 16), label: Text(_dept ?? tr('ทุกแผนก'))),
                      ),
                  ]),
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: 'records', label: Text(tr('รายการ ($total)'))),
                    ButtonSegment(value: 'people', label: Text(tr('รายคน (${people.length})'))),
                  ],
                  selected: {_view},
                  onSelectionChanged: (s) => setState(() => _view = s.first),
                ),
                const SizedBox(height: 4),
                if (_view == 'records') ...[
                  if (_rows.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(tr('ไม่มีรายการในช่วงนี้'), textAlign: TextAlign.center)),
                  for (final r in _rows) recordTile(r),
                  if (_more) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
                ] else
                  for (final p in people) personTile(p),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
