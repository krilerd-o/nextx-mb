import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../app_bottom_sheet.dart';
import '../nx_icons.dart';
import 'review_common.dart';

/// "รีวิวภายใน" (QA): the business checklist, each line ผ่าน / ไม่ผ่าน / ไม่เกี่ยว
/// + note, an overall comment → result ผ่าน / ต้องแก้ไข with %. The server
/// answers 403 when I am not a reviewer; its message is shown.
Future<void> showInternalReviewSheet(BuildContext context, {required String module, required String id, ReviewRecordData? data}) {
  return showAppBottomSheet<void>(
    context: context,
    title: tr('รีวิวภายใน (QA)'),
    child: InternalReviewSheet(module: module, id: id, data: data),
  );
}

class InternalReviewSheet extends StatefulWidget {
  const InternalReviewSheet({super.key, required this.module, required this.id, this.data, this.submit});
  final String module;
  final String id;
  final ReviewRecordData? data;

  /// Test seam: replaces `POST …/internal`.
  final Future<ServiceReview> Function(List<ReviewCheck> checks, String comment, String? result)? submit;

  @override
  State<InternalReviewSheet> createState() => _InternalReviewSheetState();
}

class _InternalReviewSheetState extends State<InternalReviewSheet> {
  ReviewRecordData? _data;
  Object? _loadError;
  List<ReviewCheck> _checks = [];
  final List<TextEditingController> _notes = [];
  final _comment = TextEditingController();

  /// Only without a checklist: the reviewer picks the result.
  String _manual = 'pass';
  bool _busy = false;
  String? _error;
  ServiceReview? _saved;

  @override
  void initState() {
    super.initState();
    if (widget.data != null) {
      _apply(widget.data!);
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    for (final c in _notes) {
      c.dispose();
    }
    _comment.dispose();
    super.dispose();
  }

  void _apply(ReviewRecordData d) {
    _data = d;
    _checks = [for (final l in d.config.qaChecklist) ReviewCheck(label: l)];
    _notes
      ..clear()
      ..addAll([for (final _ in _checks) TextEditingController()]);
  }

  Future<void> _load() async {
    try {
      final d = await context.read<AppConfig>().apiClient.getRecordReview(widget.module, widget.id);
      if (mounted) setState(() => _apply(d));
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  List<ReviewCheck> get _current => [for (var i = 0; i < _checks.length; i++) _checks[i].copyWith(note: _notes[i].text)];

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final checks = _current;
    final result = checks.isEmpty ? _manual : null;
    try {
      final r = widget.submit != null
          ? await widget.submit!(checks, _comment.text, result)
          : await context.read<AppConfig>().apiClient.submitInternalReview(widget.module, widget.id, checklist: checks, comment: _comment.text, result: result);
      HapticFeedback.mediumImpact();
      notifyReviewChanged();
      if (mounted) setState(() => _saved = r);
    } catch (e) {
      if (mounted) setState(() => _error = reviewErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final d = _data;
    if (d == null) {
      return SizedBox(
        height: 160,
        child: Center(
          child: _loadError != null
              ? Text(reviewErrorText(_loadError!), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: cs.error))
              : const CircularProgressIndicator(),
        ),
      );
    }
    final saved = _saved;
    if (saved != null) return _result(theme, cs, saved);
    final score = internalReviewScore(_checks);
    final head = [d.record.no, d.record.name].where((s) => s.isNotEmpty).join(' · ');
    return Column(
      key: const ValueKey('internal-review-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (head.isNotEmpty) Text(head, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        if (!d.canQa) ...[
          const SizedBox(height: 8),
          Text(tr('คุณอาจไม่ได้เป็นผู้ตรวจของงานนี้ — ระบบจะแจ้งหากไม่มีสิทธิ์'), style: theme.textTheme.bodySmall?.copyWith(color: kReviewWarn)),
        ],
        const SizedBox(height: 10),
        if (_checks.isEmpty) ...[
          Text(tr('ยังไม่ได้ตั้งค่าเช็กลิสต์ตรวจคุณภาพ — เลือกผลการตรวจเอง'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            key: const ValueKey('internal-manual'),
            segments: [
              ButtonSegment(value: 'pass', label: Text(tr('ผ่าน'))),
              ButtonSegment(value: 'fix', label: Text(tr('ต้องแก้ไข'))),
            ],
            selected: {_manual},
            onSelectionChanged: (s) => setState(() => _manual = s.first),
          ),
        ] else ...[
          Row(children: [
            Expanded(child: Text(tr('เช็กลิสต์'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurface))),
            ReviewPill(
              key: const ValueKey('internal-live-score'),
              label: '${qaResultLabel(score.result)} ${score.percent}%',
              color: qaResultColor(score.result, cs),
            ),
          ]),
          const SizedBox(height: 6),
          for (var i = 0; i < _checks.length; i++) _checkRow(theme, cs, i),
        ],
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('internal-comment'),
          controller: _comment,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(labelText: tr('ความเห็นโดยรวม')),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, key: const ValueKey('internal-error'), style: theme.textTheme.bodyMedium?.copyWith(color: cs.error)),
        ],
        const SizedBox(height: 14),
        FilledButton.icon(
          key: const ValueKey('internal-submit'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _busy ? null : _submit,
          icon: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.shieldCheck, size: 18),
          label: Text(tr('บันทึกผลตรวจ')),
        ),
      ],
    );
  }

  Widget _checkRow(ThemeData theme, ColorScheme cs, int i) {
    final c = _checks[i];
    Widget opt(String v, String label, Color color) {
      final on = c.result == v;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: OutlinedButton(
            key: ValueKey('internal-$i-$v'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              visualDensity: VisualDensity.compact,
              backgroundColor: on ? color.withValues(alpha: 0.14) : null,
              foregroundColor: on ? color : cs.onSurfaceVariant,
              side: BorderSide(color: on ? color : cs.outlineVariant),
            ),
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _checks[i] = c.copyWith(result: v));
            },
            child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr(label), style: const TextStyle(fontWeight: FontWeight.w700))),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${i + 1}. ${c.label}', style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: cs.onSurface)),
        const SizedBox(height: 8),
        Row(children: [
          opt('pass', 'ผ่าน', kReviewGood),
          opt('fail', 'ไม่ผ่าน', kReviewBad),
          opt('na', 'ไม่เกี่ยว', cs.onSurfaceVariant),
        ]),
        if (c.result == 'fail' || _notes[i].text.isNotEmpty) ...[
          const SizedBox(height: 6),
          TextField(
            key: ValueKey('internal-$i-note'),
            controller: _notes[i],
            decoration: InputDecoration(isDense: true, hintText: tr('หมายเหตุ / สิ่งที่ต้องแก้')),
          ),
        ],
      ]),
    );
  }

  Widget _result(ThemeData theme, ColorScheme cs, ServiceReview r) {
    final local = internalReviewScore(r.checklist.isNotEmpty ? r.checklist : _current);
    final result = r.qaResult ?? (_checks.isEmpty ? _manual : local.result);
    final percent = r.qaScore?.round() ?? local.percent;
    final color = qaResultColor(result, cs);
    return Column(
      key: const ValueKey('internal-result'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.14), shape: BoxShape.circle),
          child: Icon(result == 'pass' ? NxI.checkCircle : NxI.warningCircle, size: 40, color: color),
        ),
        const SizedBox(height: 12),
        Text(qaResultLabel(result), key: const ValueKey('internal-result-label'), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: color)),
        const SizedBox(height: 4),
        Text('$percent%', key: const ValueKey('internal-result-percent'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurface)),
        const SizedBox(height: 6),
        Text(
          result == 'pass' ? tr('งานนี้ผ่านการตรวจคุณภาพ') : tr('แจ้งทีมให้แก้ไขตามรายการที่ไม่ผ่าน'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const ValueKey('internal-close'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('ปิด')),
          ),
        ),
      ],
    );
  }
}
