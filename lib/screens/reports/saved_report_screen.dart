import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_exceptions.dart';
import '../../services/file_open.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_cached_future.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';

/// Runs one saved report (`GET /api/analytics-reports/:id/run`) and shows it
/// as a table; more rows on demand; export to Excel / CSV / PDF and share.
class SavedReportScreen extends StatefulWidget {
  const SavedReportScreen({super.key, required this.id, this.name = ''});
  final String id;
  final String name;

  static const pageSize = 100;

  @override
  State<SavedReportScreen> createState() => _SavedReportScreenState();
}

class _SavedReportScreenState extends State<SavedReportScreen> {
  List<Map<String, dynamic>> _columns = [];
  List<Map<String, dynamic>> _rows = [];
  int _page = 1;
  int? _total;
  String _name = '';
  String? _asOf;
  Object? _error;
  bool _loading = true;
  bool _more = false;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _name = widget.name;
    _run();
  }

  Future<void> _run({bool next = false}) async {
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
      final r = await context.read<AppConfig>().apiClient.runAnalyticsReport(widget.id, page: page, limit: SavedReportScreen.pageSize, fresh: !next && _rows.isNotEmpty);
      if (!mounted) return;
      final meta = r['meta'] is Map ? r['meta'] as Map : const {};
      final rep = r['report'] is Map ? r['report'] as Map : const {};
      setState(() {
        _columns = [for (final c in (r['columns'] as List? ?? const [])) if (c is Map) Map<String, dynamic>.from(c)];
        final rows = [for (final x in (r['list'] as List? ?? const [])) if (x is Map) Map<String, dynamic>.from(x)];
        _rows = next ? [..._rows, ...rows] : rows;
        _page = page;
        _total = meta['total'] is num ? (meta['total'] as num).toInt() : null;
        _asOf = meta['data_as_of']?.toString();
        if ('${rep['name'] ?? ''}'.isNotEmpty) _name = '${rep['name']}';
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

  Future<void> _export(String format) async {
    setState(() => _exporting = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await context.read<AppConfig>().apiClient.exportAnalyticsReport(widget.id, format: format, locale: L10n.isEn ? 'en' : 'th');
      final ext = format == 'excel' ? 'xlsx' : format;
      final base = (_name.isEmpty ? 'report-${widget.id}' : _name).replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      await shareFileBytes(bytes, '$base.$ext');
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('${tr('ส่งออกไม่สำเร็จ')} — ${tr(formatApiError(e))}')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _label(Map<String, dynamic> c) => '${c['label'] ?? c['field'] ?? ''}';

  String _cell(Object? v) {
    if (v == null) return '';
    if (v is num) {
      if (v == v.roundToDouble()) return v.toInt().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
      return v.toStringAsFixed(2);
    }
    final s = '$v';
    // ISO timestamps → date + time only.
    final m = RegExp(r'^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})').firstMatch(s);
    if (m != null) return '${m[1]} ${m[2]}';
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(64),
        child: SafeArea(
          bottom: false,
          child: NxAppHeader(
            title: _name.isEmpty ? 'รายงาน' : _name,
            actions: [
              if (_exporting)
                const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
              else
                PopupMenuButton<String>(
                  key: const ValueKey('report-export'),
                  tooltip: tr('ส่งออก'),
                  icon: const Icon(NxI.downloadSimple),
                  onSelected: _export,
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'xlsx', child: Text(tr('Excel (.xlsx)'))),
                    PopupMenuItem(value: 'csv', child: Text(tr('CSV'))),
                    PopupMenuItem(value: 'pdf', child: Text(tr('PDF'))),
                  ],
                ),
              IconButton(key: const ValueKey('report-rerun'), tooltip: tr('รันใหม่'), onPressed: _loading ? null : () => _run(), icon: const Icon(NxI.arrowClockwise)),
            ],
          ),
        ),
      ),
      body: _loading
          ? const NxSkeletonList()
          : _error != null
              ? NxErrorRetry(key: const ValueKey('report-error'), error: _error!, onRetry: _run)
              : _rows.isEmpty
                  ? Center(child: Text(tr('รายงานนี้ไม่มีข้อมูล')))
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Text(
                          [
                            _total != null ? tr('${_rows.length} จาก $_total แถว') : tr('${_rows.length} แถว'),
                            if (_asOf != null && _asOf!.length >= 16) '${tr('ข้อมูล ณ')} ${_cell(_asOf)}',
                          ].join(' · '),
                          key: const ValueKey('report-count'),
                          style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                            child: DataTable(
                              key: const ValueKey('report-table'),
                              headingRowHeight: 40,
                              dataRowMinHeight: 36,
                              dataRowMaxHeight: 56,
                              columnSpacing: 20,
                              headingTextStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w800),
                              columns: [for (final c in _columns) DataColumn(label: Text(_label(c)), numeric: c['aggregation'] != null)],
                              rows: [
                                for (final r in _rows)
                                  DataRow(cells: [
                                    for (final c in _columns)
                                      DataCell(ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 240),
                                        child: Text(_cell(r[_label(c)] ?? r[c['field']]), maxLines: 2, overflow: TextOverflow.ellipsis),
                                      )),
                                  ]),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_total != null && _rows.length < _total!)
                        SafeArea(
                          top: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                            child: _more
                                ? const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
                                : OutlinedButton.icon(
                                    key: const ValueKey('report-more'),
                                    onPressed: () => _run(next: true),
                                    icon: const Icon(NxI.caretDown, size: 18),
                                    label: Text(tr('โหลดเพิ่ม')),
                                  ),
                          ),
                        ),
                    ]),
    );
  }
}
