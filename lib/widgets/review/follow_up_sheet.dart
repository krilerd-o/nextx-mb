import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../app_bottom_sheet.dart';
import '../nx_icons.dart';
import '../nx_sliding_segmented.dart';
import 'nx_star_rating.dart';
import 'review_common.dart';

/// Follow-up of a low score: รอติดตาม / กำลังติดตาม / ติดตามแล้ว + note
/// (required to finish). Returns the updated review.
Future<ServiceReview?> showFollowUpSheet(BuildContext context, {required ServiceReview review}) {
  return showAppBottomSheet<ServiceReview>(
    context: context,
    title: tr('ติดตามผลรีวิว'),
    child: FollowUpSheet(review: review),
  );
}

/// Note is required for `done`. null = OK.
String? followUpError(String status, String note) => status == 'done' && note.trim().isEmpty ? 'กรุณาบันทึกผลการติดตาม' : null;

class FollowUpSheet extends StatefulWidget {
  const FollowUpSheet({super.key, required this.review, this.save});
  final ServiceReview review;

  /// Test seam: replaces `PATCH …/follow-up`.
  final Future<ServiceReview> Function(String status, String note)? save;

  @override
  State<FollowUpSheet> createState() => _FollowUpSheetState();
}

class _FollowUpSheetState extends State<FollowUpSheet> {
  late String _status = widget.review.followUpStatus ?? 'open';
  late final _note = TextEditingController(text: widget.review.followUpNote);
  bool _tried = false;
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _tried = true);
    if (followUpError(_status, _note.text) != null) return;
    final id = widget.review.id;
    if (id == null) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final r = widget.save != null
          ? await widget.save!(_status, _note.text)
          : await context.read<AppConfig>().apiClient.updateReviewFollowUp(id, status: _status, note: _note.text);
      HapticFeedback.mediumImpact();
      notifyReviewChanged();
      messenger?.showSnackBar(SnackBar(content: Text(tr('บันทึกการติดตามแล้ว'))));
      if (mounted) Navigator.of(context).pop(r);
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(reviewErrorText(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final r = widget.review;
    final err = _tried ? followUpError(_status, _note.text) : null;
    final head = [r.recordNo, r.recordName].where((s) => s.isNotEmpty).join(' · ');
    return Column(
      key: const ValueKey('follow-up-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (head.isNotEmpty) Text(head, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 4),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 6, children: [
          NxStarRating(value: r.overallScore ?? 0, size: 18),
          Text(reviewScoreLabel(r.overallScore), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w700)),
          if (r.contactRequest) ReviewPill(icon: NxI.phoneCall, label: tr('ขอให้ติดต่อกลับ'), color: kReviewInfo),
        ]),
        if (r.comment.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('“${r.comment}”', style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        ],
        const SizedBox(height: 14),
        NxSlidingSegmented<String>(
          value: _status,
          options: const [('open', 'รอติดตาม', null), ('in_progress', 'กำลังติดตาม', null), ('done', 'ติดตามแล้ว', null)],
          onChanged: (v) => setState(() => _status = v),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('follow-up-note'),
          controller: _note,
          minLines: 2,
          maxLines: 5,
          onChanged: (_) {
            if (_tried) setState(() {});
          },
          decoration: InputDecoration(
            labelText: _status == 'done' ? tr('ผลการติดตาม (จำเป็น)') : tr('บันทึก'),
            errorText: err == null ? null : tr(err),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(
          key: const ValueKey('follow-up-save'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _busy ? null : _save,
          child: Text(tr('บันทึก')),
        ),
      ],
    );
  }
}
