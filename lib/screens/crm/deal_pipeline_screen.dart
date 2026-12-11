import 'package:flutter/material.dart';
import '../../core/status_labels.dart' show statusValueLabel;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/deal_stage.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_cached_future.dart';
import '../../widgets/nx_confirm_sheet.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import 'entity_detail_screen.dart';
import 'entity_record_actions.dart';

/// ฿ in short form for column totals: ฿950, ฿12.5K, ฿3.2M.
String dealMoneyShort(num v) {
  String trim(double x) => x.toStringAsFixed(x >= 100 ? 0 : 1).replaceFirst(RegExp(r'\.0$'), '');
  final a = v.abs();
  final s = a >= 1e6 ? '${trim(a / 1e6)}M' : a >= 1e3 ? '${trim(a / 1e3)}K' : trim(a.toDouble());
  return '${v < 0 ? '-' : ''}฿$s';
}

num dealAmount(Map<String, dynamic> row) => num.tryParse('${row['amount'] ?? row['deal_amount'] ?? 0}'.replaceAll(',', '')) ?? 0;

/// Deals as a Kanban board: one column per stage with its count and value.
/// Long-press a card and drop it on another stage to move it (same rules as
/// the detail stepper: probability follows the stage, Closed Lost asks why).
class DealPipelineScreen extends StatefulWidget {
  const DealPipelineScreen({super.key});

  /// Deals loaded at once (the board is for open work, not the archive).
  static const pageSize = 200;

  @override
  State<DealPipelineScreen> createState() => _DealPipelineScreenState();
}

class _DealPipelineScreenState extends State<DealPipelineScreen> {
  List<Map<String, dynamic>> _rows = [];
  Map<String, List<Map<String, dynamic>>> _picklists = const {};
  int? _total;
  Object? _error;
  bool _loading = true;
  String? _hover;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _rows.isEmpty;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _api.getEntityList('deal', limit: DealPipelineScreen.pageSize),
        _api.getFieldSchema('deal').then((s) => s.picklists).catchError((Object _) => const <String, List<Map<String, dynamic>>>{}),
      ]);
      if (!mounted) return;
      final page = results[0] as EntityListPage;
      setState(() {
        _rows = page.items;
        _total = page.total;
        _picklists = results[1] as Map<String, List<Map<String, dynamic>>>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// Stage columns: the business's picklist order, else the standard pipeline.
  List<({String value, String label, String? color})> get _stages {
    // A label that is just the stored value ("Qualification") reads in the app's language.
    String label(String value, String raw) {
      if (raw.isNotEmpty && raw != value) return raw;
      final l = statusValueLabel(value, module: 'deal', field: 'deal_stage');
      return l.isEmpty ? value : l;
    }

    final opts = EntityRecordActions.statusOptions('deal', 'deal_stage', _picklists);
    if (opts.isNotEmpty) return [for (final o in opts) (value: o.value, label: label(o.value, o.label), color: o.color)];
    return [for (final s in [...kDealPipeline, kDealClosedLost]) (value: s, label: label(s, ''), color: null)];
  }

  String _stageOf(Map<String, dynamic> r) => '${r['deal_stage'] ?? kDealDefaultStage}';

  Future<void> _move(Map<String, dynamic> row, String to) async {
    final from = _stageOf(row);
    if (from == to) return;
    final ok = await EntityRecordActions.confirmStatus(context, module: 'deal', row: row, options: _stages, from: from, to: to);
    if (ok == null || !mounted) return;
    HapticFeedback.mediumImpact();
    final payload = dealStagePayload(to, lostReason: to == kDealClosedLost ? ok.note : null);
    final id = '${row['id']}';
    final before = {'deal_stage': row['deal_stage'], 'probability': row['probability']};
    void apply(Map<String, dynamic> p) => setState(() {
          _rows = [for (final r in _rows) '${r['id']}' == id ? {...r, ...p} : r];
        });
    apply(payload);
    final messenger = ScaffoldMessenger.of(context);
    final label = _stages.where((s) => s.value == to).firstOrNull?.label ?? to;
    try {
      await _api.putEntity('deal', id, payload);
      messenger.showSnackBar(SnackBar(content: Text('${tr('ย้ายไป')} ${tr(label)}')));
    } catch (e) {
      if (!mounted) return;
      apply(before);
      messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  void _open(Map<String, dynamic> row) {
    nxPush<void>(context, EntityDetailScreen(module: 'deal', row: row)).then((_) {
      if (mounted) _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const PreferredSize(
        preferredSize: Size.fromHeight(64),
        child: SafeArea(
          bottom: false,
          child: NxAppHeader(
            title: 'ไปป์ไลน์ดีล',
          ),
        ),
      ),
      body: _loading
          ? const NxSkeletonList()
          : _error != null && _rows.isEmpty
              ? NxErrorRetry(key: const ValueKey('pipeline-error'), error: _error!, onRetry: _load)
              : _board(context),
    );
  }

  Widget _board(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final colW = width < 600 ? width * 0.82 : 300.0;
    final stages = _stages;
    final byStage = <String, List<Map<String, dynamic>>>{for (final s in stages) s.value: []};
    for (final r in _rows) {
      (byStage[_stageOf(r)] ??= []).add(r);
    }
    final openValue = [for (final s in stages) if (!isClosedDealStage(s.value)) ...?byStage[s.value]].fold<num>(0, (a, r) => a + dealAmount(r));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            _pill(cs, NxI.trendUp, '${tr('มูลค่าที่เปิดอยู่')} ${dealMoneyShort(openValue)}', key: const ValueKey('pipeline-open-value')),
            _pill(cs, NxI.handshake, '${_rows.length} ${tr('ดีล')}'),
            if (_total != null && _total! > _rows.length)
              Text(tr('แสดง ${_rows.length} จาก $_total รายการล่าสุด'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            notificationPredicate: (n) => n.depth == 1,
            child: ListView(
              key: const ValueKey('pipeline-board'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              children: [
                for (final s in stages) _column(context, s, byStage[s.value] ?? const [], colW),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _pill(ColorScheme cs, IconData icon, String text, {Key? key}) => Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: cs.onSecondaryContainer),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(color: cs.onSecondaryContainer, fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _column(BuildContext context, ({String value, String label, String? color}) s, List<Map<String, dynamic>> rows, double w) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tone = nxStatusTone(cs, s.value, s.color);
    final sum = rows.fold<num>(0, (a, r) => a + dealAmount(r));
    return DragTarget<Map<String, dynamic>>(
      key: ValueKey('pipeline-col-${s.value}'),
      onWillAcceptWithDetails: (d) {
        final ok = _stageOf(d.data) != s.value;
        if (ok) setState(() => _hover = s.value);
        return ok;
      },
      onLeave: (_) => setState(() => _hover = null),
      onAcceptWithDetails: (d) {
        setState(() => _hover = null);
        _move(d.data, s.value);
      },
      builder: (context, _, _) {
        final hot = _hover == s.value;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: w,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: hot ? tone.withValues(alpha: 0.12) : cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: hot ? tone : cs.outlineVariant.withValues(alpha: 0.5), width: hot ? 2 : 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Row(children: [
                  Container(width: 10, height: 10, decoration: BoxDecoration(color: tone, shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(tr(s.label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
                  Text('${rows.length}', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(30, 0, 12, 8),
                child: Text(dealMoneyShort(sum), key: ValueKey('pipeline-sum-${s.value}'), style: theme.textTheme.titleMedium?.copyWith(color: tone, fontWeight: FontWeight.w800)),
              ),
              Expanded(
                child: rows.isEmpty
                    ? Center(child: Text(tr(hot ? 'วางที่นี่' : 'ไม่มีดีล'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)))
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                        itemCount: rows.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, i) => _card(context, rows[i], w - 16),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> r, double w) {
    final card = _DealCard(row: r, onTap: () => _open(r), onMove: () => _pickStage(r));
    return LongPressDraggable<Map<String, dynamic>>(
      key: ValueKey('pipeline-card-${r['id']}'),
      data: r,
      hapticFeedbackOnStart: true,
      feedback: Material(color: Colors.transparent, child: SizedBox(width: w, child: Opacity(opacity: 0.92, child: _DealCard(row: r, lifted: true)))),
      childWhenDragging: Opacity(opacity: 0.35, child: card),
      child: card,
    );
  }

  /// Same move without dragging (one hand, screen readers).
  Future<void> _pickStage(Map<String, dynamic> r) async {
    final picked = await showAppBottomSheet<String>(
      context: context,
      title: tr('ย้ายไปขั้น'),
      child: EntityStatusPickList(options: _stages, current: _stageOf(r)),
    );
    if (picked != null && mounted) await _move(r, picked);
  }
}

class _DealCard extends StatelessWidget {
  const _DealCard({required this.row, this.onTap, this.onMove, this.lifted = false});
  final Map<String, dynamic> row;
  final VoidCallback? onTap;
  final VoidCallback? onMove;
  final bool lifted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final who = '${row['account_name'] ?? row['account_id_label'] ?? row['contact_name'] ?? ''}'.trim();
    final close = '${row['expected_close_date'] ?? row['closingdate'] ?? ''}';
    final amount = dealAmount(row);
    return Card(
      margin: EdgeInsets.zero,
      elevation: lifted ? 6 : 0,
      color: cs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6))),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(entityTitle(row, module: 'deal'), maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                if (who.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(who, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ],
                const SizedBox(height: 6),
                Row(children: [
                  Text(dealMoneyShort(amount), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800, color: cs.primary)),
                  if (close.length >= 10) ...[
                    const SizedBox(width: 8),
                    Icon(NxI.calendarBlank, size: 13, color: cs.onSurfaceVariant),
                    const SizedBox(width: 3),
                    Text(close.substring(0, 10), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ]),
              ]),
            ),
            if (onMove != null)
              IconButton(
                key: ValueKey('pipeline-move-${row['id']}'),
                tooltip: tr('ย้ายขั้น'),
                visualDensity: VisualDensity.compact,
                icon: Icon(NxI.arrowsLeftRight, size: 18, color: cs.onSurfaceVariant),
                onPressed: onMove,
              ),
          ]),
        ),
      ),
    );
  }
}
