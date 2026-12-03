import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../screens/journey/job_sign_link.dart' show NxQrCode, sharePublicLink;
import '../../services/api_client.dart';
import '../app_bottom_sheet.dart';
import '../nx_icons.dart';
import 'onsite_review_page.dart';
import 'review_common.dart';

/// Load a record's review data; null (with a message) on error.
Future<ReviewRecordData?> loadRecordReview(BuildContext context, {required String module, required String id}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    return await context.read<AppConfig>().apiClient.getRecordReview(module, id);
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(reviewErrorText(e))));
    return null;
  }
}

/// "ขอรีวิว": send the customer's review link by email / LINE / Omni chat,
/// copy / share it, show its QR, or let the customer score on this phone.
Future<void> showRequestReviewSheet(BuildContext context, {required String module, required String id, ReviewRecordData? data}) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final onsite = await showAppBottomSheet<ReviewRecordData>(
    context: context,
    title: tr('ขอรีวิวจากลูกค้า'),
    child: RequestReviewSheet(module: module, id: id, data: data),
  );
  // "ให้ลูกค้าให้คะแนนตอนนี้": the sheet closed itself with the data.
  if (onsite != null && nav.mounted) await openOnsiteReview(nav.context, module: module, id: id, data: onsite);
}

class RequestReviewSheet extends StatefulWidget {
  const RequestReviewSheet({super.key, required this.module, required this.id, this.data, this.request});
  final String module;
  final String id;
  final ReviewRecordData? data;

  /// Test seam: replaces `POST …/request`.
  final Future<ReviewRequestResult> Function(List<String> channels, String? email)? request;

  @override
  State<RequestReviewSheet> createState() => _RequestReviewSheetState();
}

class _RequestReviewSheetState extends State<RequestReviewSheet> {
  ReviewRecordData? _data;
  Object? _loadError;
  final _email = TextEditingController();
  bool _byEmail = false;
  bool _byLine = false;
  bool _byOmni = false;
  bool _busy = false;
  ReviewRequestResult? _result;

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
    _email.dispose();
    super.dispose();
  }

  void _apply(ReviewRecordData d) {
    _data = d;
    _email.text = d.record.customerEmail;
    _byEmail = d.config.channel('email') && d.record.customerEmail.isNotEmpty;
    _byLine = d.config.channel('line') && d.record.hasContact;
    _byOmni = false;
  }

  Future<void> _load() async {
    try {
      final d = await context.read<AppConfig>().apiClient.getRecordReview(widget.module, widget.id);
      if (mounted) setState(() => _apply(d));
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  String get _url => _result?.url.isNotEmpty == true ? _result!.url : (_data?.pendingRequest?.url ?? '');

  List<String> get _channels => [if (_byEmail) 'email', if (_byLine) 'line', if (_byOmni) 'omni'];

  Future<ReviewRequestResult?> _call(List<String> channels) async {
    final email = _byEmail ? _email.text.trim() : null;
    setState(() => _busy = true);
    try {
      final r = widget.request != null
          ? await widget.request!(channels, email)
          : await context.read<AppConfig>().apiClient.requestReview(widget.module, widget.id, channels: channels, email: email);
      if (!mounted) return r;
      setState(() => _result = r);
      notifyReviewChanged();
      return r;
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(reviewErrorText(e))));
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    if (_byEmail && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim())) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('อีเมลไม่ถูกต้อง'))));
      return;
    }
    final r = await _call(_channels);
    if (r != null) HapticFeedback.mediumImpact();
  }

  Future<void> _copy() async {
    var url = _url;
    if (url.isEmpty) {
      final r = await _call(const []);
      url = r?.url ?? '';
    }
    if (url.isEmpty || !mounted) return;
    await Clipboard.setData(ClipboardData(text: url));
    HapticFeedback.selectionClick();
    if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('คัดลอกลิงก์แล้ว'))));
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
    final rec = d.record;
    final head = [rec.no, rec.name].where((s) => s.isNotEmpty).join(' · ');
    final url = _url;
    final res = _result;
    final submitted = d.customerSubmitted || res?.alreadySubmitted == true;
    return Column(
      key: const ValueKey('request-review-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (head.isNotEmpty) Text(head, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        if (rec.customerName.isNotEmpty) Text('${tr('ลูกค้า')}: ${rec.customerName}', style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w600)),
        if (submitted) ...[
          const SizedBox(height: 10),
          _Banner(key: const ValueKey('request-review-submitted'), icon: NxI.checkCircle, color: kReviewGood, text: tr('ลูกค้าให้คะแนนรอบนี้แล้ว')),
        ],
        const SizedBox(height: 12),
        Text(tr('ส่งลิงก์ให้ลูกค้าทาง'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurface)),
        const SizedBox(height: 4),
        _ChannelTile(
          key: const ValueKey('request-ch-email'),
          icon: NxI.envelope,
          label: tr('อีเมล'),
          value: _byEmail,
          enabled: d.config.channel('email'),
          onChanged: (v) => setState(() => _byEmail = v),
        ),
        if (_byEmail)
          Padding(
            padding: const EdgeInsets.only(left: 44, bottom: 6),
            child: TextField(
              key: const ValueKey('request-email'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(isDense: true, hintText: tr('อีเมลลูกค้า')),
            ),
          ),
        _ChannelTile(
          key: const ValueKey('request-ch-line'),
          icon: NxI.chatCircle,
          label: 'LINE',
          value: _byLine,
          enabled: d.config.channel('line') && rec.hasContact,
          hint: rec.hasContact ? null : tr('ลูกค้ายังไม่ได้เชื่อม LINE'),
          onChanged: (v) => setState(() => _byLine = v),
        ),
        _ChannelTile(
          key: const ValueKey('request-ch-omni'),
          icon: NxI.chatsCircle,
          label: tr('Omni แชต'),
          value: _byOmni,
          enabled: d.config.channel('omni'),
          hint: tr('ส่งในห้องแชตล่าสุดของลูกค้า'),
          onChanged: (v) => setState(() => _byOmni = v),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          key: const ValueKey('request-send'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _busy || _channels.isEmpty ? null : _send,
          icon: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.paperPlaneTilt, size: 18),
          label: Text(tr('ส่งคำขอรีวิว')),
        ),
        if (res != null && (res.sent.isNotEmpty || res.failed.isNotEmpty)) ...[
          const SizedBox(height: 10),
          for (final s in res.sent)
            _Banner(key: ValueKey('request-sent-$s'), icon: NxI.checkCircle, color: kReviewGood, text: '${tr('ส่งแล้วทาง')} ${reviewChannelLabel(s)}'),
          for (final f in res.failed)
            _Banner(
              key: ValueKey('request-failed-${f.channel}'),
              icon: NxI.warningCircle,
              color: kReviewBad,
              text: '${reviewChannelLabel(f.channel)}: ${f.reason.isEmpty ? tr('ส่งไม่สำเร็จ') : tr(f.reason)}',
            ),
        ],
        const SizedBox(height: 16),
        if (url.isNotEmpty) ...[
          Center(child: NxQrCode(key: const ValueKey('request-qr'), data: url, size: 150)),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Row(children: [
              Icon(NxI.link, size: 16, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(child: SelectableText(url, key: const ValueKey('request-url'), maxLines: 2, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurface))),
            ]),
          ),
          const SizedBox(height: 10),
        ],
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              key: const ValueKey('request-copy'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
              onPressed: _busy ? null : _copy,
              icon: const Icon(NxI.copySimple, size: 16),
              label: Text(tr('คัดลอกลิงก์')),
            ),
          ),
          if (url.isNotEmpty) ...[
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('request-share'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
                onPressed: () => sharePublicLink('${tr('ช่วยให้คะแนนบริการของเรา')}\n$url'),
                icon: const Icon(NxI.shareNetwork, size: 16),
                label: Text(tr('แชร์')),
              ),
            ),
          ],
        ]),
        if (!submitted) ...[
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            key: const ValueKey('request-onsite'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            onPressed: () => Navigator.of(context).pop(d),
            icon: const Icon(NxI.deviceMobile, size: 18),
            label: Text(tr('ให้ลูกค้าให้คะแนนตอนนี้')),
          ),
        ],
      ],
    );
  }
}

class _ChannelTile extends StatelessWidget {
  const _ChannelTile({super.key, required this.icon, required this.label, required this.value, required this.enabled, required this.onChanged, this.hint});
  final IconData icon;
  final String label;
  final bool value;
  final bool enabled;
  final String? hint;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fg = enabled ? cs.onSurface : cs.onSurface.withValues(alpha: 0.4);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: enabled ? () => onChanged(!value) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Checkbox(value: enabled && value, onChanged: enabled ? (v) => onChanged(v ?? false) : null),
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: fg, fontWeight: FontWeight.w600)),
              if (hint != null) Text(hint!, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({super.key, required this.icon, required this.color, required this.text});
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurface))),
      ]),
    );
  }
}
