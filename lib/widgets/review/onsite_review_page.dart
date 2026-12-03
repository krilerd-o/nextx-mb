import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../nx_icons.dart';
import 'nx_star_rating.dart';
import 'review_common.dart';

/// What blocks sending an on-site score: no stars, or no comment while the
/// score is below the business' `comment_required_below` (6 = always
/// required). A switched-off comment box ([commentEnabled] false) is never
/// required. null = OK.
String? onsiteReviewError({required int score, required String comment, required int commentRequiredBelow, bool commentEnabled = true}) {
  if (score < 1) return 'กรุณาเลือกคะแนน';
  if (!commentEnabled || commentRequiredBelow <= 0 || comment.trim().isNotEmpty) return null;
  if (commentRequiredBelow > 5) return 'กรุณากรอกความคิดเห็น';
  if (score < commentRequiredBelow) return 'กรุณาบอกเหตุผลเพิ่มเติม';
  return null;
}

const _commentErrors = {'กรุณากรอกความคิดเห็น', 'กรุณาบอกเหตุผลเพิ่มเติม'};

/// Full-screen page the customer scores on the staff's phone ("ให้ลูกค้าให้
/// คะแนนตอนนี้" / after signing). Returns the saved review, or null.
Future<ServiceReview?> openOnsiteReview(BuildContext context, {required String module, required String id, required ReviewRecordData data, String channel = 'onsite'}) {
  return Navigator.of(context, rootNavigator: true).push<ServiceReview>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => OnsiteReviewPage(module: module, id: id, data: data, channel: channel)),
  );
}

class OnsiteReviewPage extends StatefulWidget {
  const OnsiteReviewPage({super.key, required this.module, required this.id, required this.data, this.channel = 'onsite', this.submit});
  final String module;
  final String id;
  final ReviewRecordData data;

  /// `onsite` (the customer taps) | `staff`.
  final String channel;

  /// Test seam: replaces the API call.
  final Future<ServiceReview> Function(Map<String, dynamic> body)? submit;

  @override
  State<OnsiteReviewPage> createState() => _OnsiteReviewPageState();
}

class _OnsiteReviewPageState extends State<OnsiteReviewPage> {
  int _score = 0;
  final Map<String, int> _aspects = {};
  final Set<String> _tags = {};
  int? _nps;
  bool _contact = false;
  final _comment = TextEditingController();
  late final _name = TextEditingController(text: widget.data.record.customerName);
  bool _tried = false;
  bool _busy = false;
  String? _serverError;
  ServiceReview? _done;

  ReviewConfig get _cfg => widget.data.config;
  bool get _commentRequired => _cfg.commentAlways || _cfg.commentRequiredFor(_score);

  String? _error() => onsiteReviewError(score: _score, comment: _comment.text, commentRequiredBelow: _cfg.commentRequiredBelow, commentEnabled: _cfg.comment);

  @override
  void dispose() {
    _comment.dispose();
    _name.dispose();
    super.dispose();
  }

  void _setScore(int s) {
    setState(() {
      // Other band (good ↔ bad) → the other tag list.
      if ((s >= 4) != (_score >= 4)) _tags.clear();
      _score = s;
    });
  }

  Future<void> _send() async {
    setState(() {
      _tried = true;
      _serverError = null;
    });
    final err = _error();
    if (err != null) {
      HapticFeedback.heavyImpact();
      return;
    }
    setState(() => _busy = true);
    final body = <String, dynamic>{
      'overall_score': _score,
      'aspects': Map<String, int>.of(_aspects),
      'tags': _tags.toList(),
      'comment': _cfg.comment ? _comment.text.trim() : '',
      if (_cfg.nps && _nps != null) 'nps': _nps,
      'contact_request': _cfg.contactRequest && _contact,
      if (_cfg.reviewerName) 'reviewer_name': _name.text.trim(),
      'channel': widget.channel,
    };
    try {
      final ServiceReview r;
      if (widget.submit != null) {
        r = await widget.submit!(body);
      } else {
        r = await context.read<AppConfig>().apiClient.submitStaffScore(
              widget.module,
              widget.id,
              overallScore: _score,
              aspects: Map<String, int>.of(_aspects),
              tags: _tags.toList(),
              comment: _cfg.comment ? _comment.text : '',
              nps: _cfg.nps ? _nps : null,
              contactRequest: _cfg.contactRequest && _contact,
              reviewerName: _cfg.reviewerName ? _name.text : null,
              channel: widget.channel,
            );
      }
      HapticFeedback.mediumImpact();
      notifyReviewChanged();
      if (mounted) setState(() => _done = r);
    } catch (e) {
      if (mounted) setState(() => _serverError = reviewErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final rec = widget.data.record;
    final head = [rec.no, rec.name].where((s) => s.isNotEmpty).join(' · ');
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(key: const ValueKey('onsite-close'), tooltip: tr('ปิด'), icon: const Icon(NxI.x), onPressed: () => Navigator.of(context).pop(_done)),
        title: Text(tr('ให้คะแนนบริการ')),
      ),
      body: SafeArea(
        top: false,
        child: _done != null ? _thanks(theme, cs) : _form(theme, cs, head),
      ),
    );
  }

  Widget _thanks(ThemeData theme, ColorScheme cs) {
    final text = _cfg.thanksText.isNotEmpty ? _cfg.thanksText : tr('ขอบคุณสำหรับคะแนนและความคิดเห็นของคุณ');
    return Center(
      key: const ValueKey('onsite-thanks'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(color: kReviewGood.withValues(alpha: 0.14), shape: BoxShape.circle),
            child: const Icon(NxI.check, size: 44, color: kReviewGood),
          ),
          const SizedBox(height: 18),
          Text(tr('ขอบคุณ'), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurface)),
          const SizedBox(height: 8),
          Text(text, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 18),
          NxStarRating(value: _done?.overallScore ?? _score, size: 30),
          const SizedBox(height: 28),
          FilledButton(
            key: const ValueKey('onsite-done'),
            style: FilledButton.styleFrom(minimumSize: const Size(200, 50)),
            onPressed: () => Navigator.of(context).pop(_done),
            child: Text(tr('เสร็จสิ้น')),
          ),
        ]),
      ),
    );
  }

  Widget _form(ThemeData theme, ColorScheme cs, String head) {
    final err = _tried ? _error() : null;
    final required = _commentRequired;
    final commentTitle = _cfg.commentLabel.isNotEmpty ? _cfg.commentLabel : tr(required ? 'บอกเราเพิ่มเติม' : 'ความคิดเห็นเพิ่มเติม');
    final tags = _score > 0 ? _cfg.tagsFor(_score) : const <String>[];
    final label = theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurface);
    return Column(children: [
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (head.isNotEmpty) Text(head, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 10),
            Text(tr('คุณพอใจกับบริการครั้งนี้แค่ไหน?'), textAlign: TextAlign.center, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurface)),
            const SizedBox(height: 16),
            Center(child: NxStarRating(key: const ValueKey('onsite-stars'), value: _score, onChanged: _setScore, size: 46, keyPrefix: 'onsite-star')),
            const SizedBox(height: 6),
            Text(
              reviewScoreLabel(_score),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(color: _score == 0 ? cs.onSurfaceVariant : reviewScoreColor(_score), fontWeight: FontWeight.w700),
            ),
            if (_tried && _score == 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(tr('กรุณาเลือกคะแนน'), key: const ValueKey('onsite-score-error'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: cs.error)),
              ),
            if (_cfg.aspects.isNotEmpty) ...[
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(18)),
                child: Column(children: [
                  for (final a in _cfg.aspects)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(children: [
                        Expanded(child: Text(a.label, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurface))),
                        NxStarRating(value: _aspects[a.key] ?? 0, size: 24, keyPrefix: 'onsite-aspect-${a.key}', onChanged: (v) => setState(() => _aspects[a.key] = v)),
                      ]),
                    ),
                ]),
              ),
            ],
            if (tags.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(_score >= 4 ? tr('ชอบอะไรเป็นพิเศษ?') : tr('ควรปรับปรุงเรื่องใด?'), style: label),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final t in tags)
                  FilterChip(
                    key: ValueKey('onsite-tag-$t'),
                    label: Text(t),
                    selected: _tags.contains(t),
                    onSelected: (v) => setState(() => v ? _tags.add(t) : _tags.remove(t)),
                  ),
              ]),
            ],
            if (_cfg.comment) ...[
              const SizedBox(height: 20),
              Text(required ? '$commentTitle (${tr('จำเป็น')})' : commentTitle, key: const ValueKey('onsite-comment-label'), style: label),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('onsite-comment'),
                controller: _comment,
                minLines: 3,
                maxLines: 6,
                onChanged: (_) {
                  if (_tried) setState(() {});
                },
                decoration: InputDecoration(
                  hintText: tr('เล่าให้เราฟังสักนิด…'),
                  errorText: _commentErrors.contains(err) ? tr(err!) : null,
                ),
              ),
            ],
            if (_cfg.nps) ...[
              const SizedBox(height: 20),
              Text(tr('คุณจะแนะนำเราให้คนรู้จักไหม? (0–10)'), style: label),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (var i = 0; i <= 10; i++)
                  ChoiceChip(
                    key: ValueKey('onsite-nps-$i'),
                    label: Text('$i'),
                    selected: _nps == i,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (v) => setState(() => _nps = v ? i : null),
                  ),
              ]),
            ],
            if (_cfg.contactRequest) ...[
              const SizedBox(height: 14),
              CheckboxListTile(
                key: const ValueKey('onsite-contact'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _contact,
                onChanged: (v) => setState(() => _contact = v ?? false),
                title: Text(tr('ขอให้ติดต่อกลับ')),
              ),
            ],
            if (_cfg.reviewerName) ...[
              SizedBox(height: _cfg.contactRequest ? 6 : 20),
              TextField(
                key: const ValueKey('onsite-name'),
                controller: _name,
                decoration: InputDecoration(labelText: tr('ชื่อลูกค้า')),
              ),
            ],
            if (_serverError != null) ...[
              const SizedBox(height: 12),
              Text(_serverError!, key: const ValueKey('onsite-server-error'), style: theme.textTheme.bodyMedium?.copyWith(color: cs.error)),
            ],
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          FilledButton.icon(
            key: const ValueKey('onsite-submit'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
            onPressed: _busy ? null : _send,
            icon: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.paperPlaneTilt),
            label: Text(tr('ส่งคะแนน')),
          ),
          if (_cfg.privacyText.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _cfg.privacyText,
                key: const ValueKey('onsite-privacy'),
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
        ]),
      ),
    ]);
  }
}

/// After the customer signed a job: when the business turned on
/// `onsite_after_sign` and the customer has not scored yet, ask
/// "ให้ลูกค้าให้คะแนนบริการ?" and open [OnsiteReviewPage]. Never throws —
/// a failing review API must not disturb signing. [context] should outlive
/// the record page's rebuilds (the root navigator's).
Future<void> offerOnsiteReviewAfterSign(BuildContext context, {required String module, required String id}) async {
  try {
    final d = await context.read<AppConfig>().apiClient.getRecordReview(module, id);
    if (!d.config.enabled || !d.config.onsiteAfterSign || d.customerSubmitted) return;
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('onsite-offer'),
        icon: const Icon(NxI.star, color: kNxStarColor),
        title: Text(tr('ให้ลูกค้าให้คะแนนบริการ?')),
        content: Text(tr('ส่งโทรศัพท์ให้ลูกค้าให้คะแนนงานนี้ได้ทันที ใช้เวลาไม่ถึงนาที')),
        actions: [
          TextButton(key: const ValueKey('onsite-offer-later'), onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('ภายหลัง'))),
          FilledButton(key: const ValueKey('onsite-offer-yes'), onPressed: () => Navigator.of(ctx).pop(true), child: Text(tr('ให้คะแนนตอนนี้'))),
        ],
      ),
    );
    if (ok == true && context.mounted) await openOnsiteReview(context, module: module, id: id, data: d);
  } catch (_) {
    // Review API missing / offline: signing already succeeded.
  }
}
