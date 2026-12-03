import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../screens/deep_link_loaders.dart';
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
  const FollowUpSheet({super.key, required this.review, this.save, this.createCase});
  final ServiceReview review;

  /// Test seam: replaces `PATCH …/follow-up`.
  final Future<ServiceReview> Function(String status, String note)? save;

  /// Test seam: replaces `POST …/follow-up-case`.
  final Future<ReviewFollowUpCase> Function(Object reviewId)? createCase;

  @override
  State<FollowUpSheet> createState() => _FollowUpSheetState();
}

class _FollowUpSheetState extends State<FollowUpSheet> {
  late String _status = widget.review.followUpStatus ?? 'open';
  late final _note = TextEditingController(text: widget.review.followUpNote);
  bool _tried = false;
  bool _busy = false;
  bool _caseBusy = false;

  /// "สร้างเคสติดตาม": a new case for the complaint, linked to the review.
  /// Snackbar with its number and "เปิด"; 403 (no case menu) shows the
  /// server's message.
  Future<void> _createCase() async {
    final id = widget.review.id;
    if (id == null || _caseBusy) return;
    setState(() => _caseBusy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final nav = Navigator.of(context, rootNavigator: true);
    try {
      final c = widget.createCase != null ? await widget.createCase!(id) : await context.read<AppConfig>().apiClient.createReviewFollowUpCase(id);
      HapticFeedback.mediumImpact();
      notifyReviewChanged();
      final no = c.caseNo.isNotEmpty ? c.caseNo : '#${c.caseId}';
      messenger?.showSnackBar(SnackBar(
        key: const ValueKey('follow-up-case-snack'),
        content: Text(tr('สร้างเคสติดตาม $no แล้ว')),
        action: c.caseId.isEmpty
            ? null
            : SnackBarAction(
                label: tr('เปิด'),
                onPressed: () {
                  if (nav.mounted) nxPush<void>(nav.context, EntityByIdLoader(module: 'case', id: c.caseId), root: true);
                },
              ),
      ));
      if (mounted) Navigator.of(context).pop(c.review ?? widget.review);
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(reviewErrorText(e))));
    } finally {
      if (mounted) setState(() => _caseBusy = false);
    }
  }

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
          if (r.followUpOverdue) const ReviewOverduePill(key: ValueKey('follow-up-overdue')),
        ]),
        if (r.followUpDueAt != null && reviewDate(r.followUpDueAt).isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            '${tr('ครบกำหนดติดตาม')} ${reviewDate(r.followUpDueAt)}',
            key: const ValueKey('follow-up-due'),
            style: theme.textTheme.bodySmall?.copyWith(color: r.followUpOverdue ? kReviewBad : cs.onSurfaceVariant),
          ),
        ],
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
        if (r.id != null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('follow-up-create-case'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            onPressed: _busy || _caseBusy ? null : _createCase,
            icon: _caseBusy ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.headset, size: 18),
            label: Text(tr('สร้างเคสติดตาม')),
          ),
        ],
      ],
    );
  }
}
