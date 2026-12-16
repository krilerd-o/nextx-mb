import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_theme.dart';
import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_motion.dart';
import '../../core/omni/omni.dart';
import '../../core/omni/omni_case.dart';
import '../../core/chat_picked_file.dart';
import '../../widgets/nx_attachments.dart' show openNxImageViewer;
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../chat/room/chat_attachments.dart';
import 'omni_member_sheet.dart' show OmniTagChip;
import 'omni_widgets.dart';

String _clock(DateTime? d) => d == null ? '' : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// One customer-chat message: incoming on the left (sender name + photo in groups), ours on the right
/// in the platform colour with who sent it. Text, photos, video, voice, files, stickers, location,
/// cards (flex / template), unsent; sending / failed / not delivered states.
class OmniMessageBubble extends StatelessWidget {
  const OmniMessageBubble({
    super.key,
    required this.message,
    required this.platform,
    required this.group,
    this.showSender = true,
    this.highlighted = false,
    this.highlightQuery,
    this.onLongPress,
    this.onRetry,
    this.onReplyTap,
    this.onLoadMedia,
    this.onSwipeReply,
    this.onSenderTap,
    this.customer,
  });

  final OmniMessage message;
  final OmniPlatform platform;
  final bool group;
  final bool showSender;
  final bool highlighted;
  final String? highlightQuery;
  final VoidCallback? onLongPress;
  final VoidCallback? onRetry;
  final VoidCallback? onReplyTap;
  final VoidCallback? onLoadMedia;
  final VoidCallback? onSwipeReply;

  /// Tap the sender's picture / name (group): the member sheet.
  final VoidCallback? onSenderTap;

  /// 1:1 chats: the customer shown beside their messages (like the web's
  /// fallback sender) — tap opens the same member sheet.
  final ({String name, String? picture})? customer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final m = message;
    final out = m.outgoing;
    // Incoming: white on the light background, a lifted grey on dark (surface tones match the page there).
    final dark = theme.brightness == Brightness.dark;
    final bubbleColor = out ? platform.color : (dark ? const Color(0xFF2B2B33) : Colors.white);
    final fg = out ? Colors.white : cs.onSurface;
    final api = context.read<AppConfig>().apiClient;

    if (m.isNote) {
      final dark = theme.brightness == Brightness.dark;
      return GestureDetector(
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Center(
            child: Container(
              key: ValueKey('omni-note-${m.id}'),
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF3B3415) : const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.6)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(NxI.pencilSimple, size: 14, color: Color(0xFFB45309)),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '${tr('โน้ตภายใน')} · ${m.senderName ?? ''} · ${_clock(m.at)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFFB45309)),
                    ),
                  ),
                  if (m.pending) ...[const SizedBox(width: 4), const SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5))],
                  if (m.failed) ...[const SizedBox(width: 4), Icon(NxI.warningCircle, size: 13, color: cs.error)],
                ]),
                const SizedBox(height: 4),
                SelectableText(m.text, style: TextStyle(fontSize: 14, height: 1.35, color: dark ? const Color(0xFFFDE68A) : const Color(0xFF78350F))),
                if (m.failed)
                  InkWell(
                    onTap: onRetry,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(tr('ส่งไม่สำเร็จ · แตะเพื่อส่งใหม่'), style: TextStyle(fontSize: 11, color: cs.error, fontWeight: FontWeight.w600)),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      );
    }

    if (m.unsent) {
      return _row(context, Text(tr('ลูกค้ายกเลิกข้อความนี้'), style: theme.textTheme.bodySmall?.copyWith(fontStyle: FontStyle.italic, color: cs.onSurfaceVariant)), plain: true);
    }

    final atts = m.attachments;
    final children = <Widget>[];
    final reply = m.replyTo;
    if (reply != null) {
      final rt = (reply['content'] ?? reply['text'] ?? '').toString();
      children.add(GestureDetector(
        onTap: onReplyTap,
        child: Container(
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          decoration: BoxDecoration(
            color: fg.withValues(alpha: 0.1),
            border: Border(left: BorderSide(color: out ? Colors.white : platform.color, width: 3)),
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
          ),
          child: Text(
            rt.isEmpty ? tr(omniKindLabel('${reply['message_type'] ?? ''}')) : rt,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.85)),
          ),
        ),
      ));
    }

    // Sticker: big, no bubble.
    if (m.type == 'sticker') {
      final url = atts.isNotEmpty ? atts.first.path : null;
      return _row(
        context,
        SizedBox(
          width: 120,
          height: 120,
          child: url == null ? Center(child: Text(tr(omniKindLabel('sticker')))) : ChatNetworkImage(urls: api.chatFileUrls(url), fit: BoxFit.contain),
        ),
        plain: true,
      );
    }

    final loc = m.type == 'location' ? m.location : null;
    final local = m.localFile;
    if (local is ChatPickedFile && atts.isEmpty) {
      // Still on the phone (sending / failed): show what is going out, with upload progress.
      final isImage = RegExp(r'\.(jpe?g|png|gif|webp)$', caseSensitive: false).hasMatch(local.name);
      children.add(ClipRRect(
        key: ValueKey('omni-local-${m.id}'),
        borderRadius: BorderRadius.circular(12),
        child: isImage
            ? ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220, maxHeight: 240),
                child: local.inMemory || local.path == null
                    ? Image.memory(local.bytes, fit: BoxFit.cover, cacheWidth: 600, gaplessPlayback: true)
                    : Image.file(File(local.path!), fit: BoxFit.cover, cacheWidth: 600, gaplessPlayback: true),
              )
            : Container(
                padding: const EdgeInsets.all(10),
                color: fg.withValues(alpha: 0.1),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(NxI.file, color: fg, size: 22),
                  const SizedBox(width: 8),
                  Flexible(child: Text(local.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13))),
                ]),
              ),
      ));
      if (m.pending) {
        children.add(Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SizedBox(
            width: 180,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                key: ValueKey('omni-progress-${m.id}'),
                value: m.progress,
                minHeight: 4,
                color: fg,
                backgroundColor: fg.withValues(alpha: 0.25),
              ),
            ),
          ),
        ));
      }
    } else if (loc != null) {
      children.add(_LocationCard(lat: loc.lat, lng: loc.lng, title: loc.title, fg: fg));
    } else if (atts.isNotEmpty) {
      final images = [for (final a in atts) if (a.kind == 'image' || a.kind == 'sticker') a];
      final others = [for (final a in atts) if (a.kind != 'image' && a.kind != 'sticker') a];
      if (images.isNotEmpty) {
        final urls = [for (final a in images) api.chatFileUrl(a.path)];
        children.add(Wrap(spacing: 4, runSpacing: 4, children: [
          for (var i = 0; i < images.length; i++)
            GestureDetector(
              key: ValueKey('omni-img-${m.id}-$i'),
              onTap: () => openNxImageViewer(context, urls, i, names: [for (final a in images) a.name]),
              child: Hero(
                tag: 'omni-img-${m.id}-$i',
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: images.length == 1 ? 240 : 116, maxHeight: images.length == 1 ? 280 : 116, minWidth: 80, minHeight: 80),
                    child: ChatNetworkImage(urls: api.chatFileUrls(images[i].path)),
                  ),
                ),
              ),
            ),
        ]));
      }
      if (others.isNotEmpty) {
        children.add(ChatAttachments(attachments: [for (final a in others) a.asChatAttachment], mine: out));
      }
    } else if (const {'image', 'video', 'audio', 'file'}.contains(m.type)) {
      // Media the platform has not handed over yet (LINE keeps it for a while): fetch on tap.
      children.add(InkWell(
        key: ValueKey('omni-load-media-${m.id}'),
        onTap: onLoadMedia,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(NxI.downloadSimple, size: 18, color: fg),
            const SizedBox(width: 6),
            Flexible(child: Text('${tr(omniKindLabel(m.type))} · ${tr('แตะเพื่อโหลด')}', style: TextStyle(color: fg, fontSize: 13))),
          ]),
        ),
      ));
    } else if (const {'flex', 'template', 'imagemap', 'coupon', 'postback'}.contains(m.type)) {
      children.add(Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: fg.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(NxI.info, size: 16, color: fg),
          const SizedBox(width: 6),
          Flexible(child: Text(tr(omniKindLabel(m.type)), style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13))),
        ]),
      ));
    }

    final text = m.type == 'location' && loc != null ? '' : m.text;
    if (text.isNotEmpty) {
      final style = TextStyle(color: fg, fontSize: 15, height: 1.35);
      children.add(Padding(
        padding: EdgeInsets.only(top: children.isEmpty ? 0 : 4),
        child: highlightQuery != null && highlightQuery!.isNotEmpty
            ? OmniHighlightText(text: text, query: highlightQuery!, style: style, maxLines: 400)
            : omniMessageMentions(m.raw).isNotEmpty
                ? SelectableText.rich(_mentionSpans(text, omniMessageMentions(m.raw), style), key: ValueKey('omni-mentions-${m.id}'))
                : SelectableText(text, style: style, onTap: null),
      ));
      final link = RegExp(r'https?://[^\s<>"]+').firstMatch(text)?.group(0);
      if (link != null && m.localState == null && !link.contains('maps.google.')) {
        children.add(Padding(padding: const EdgeInsets.only(top: 6), child: ChatLinkPreview(url: link, mine: out)));
      }
    }

    final bubble = Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.76),
      decoration: BoxDecoration(
        color: bubbleColor,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(out ? 18 : 6),
          bottomRight: Radius.circular(out ? 6 : 18),
        ),
        border: highlighted ? Border.all(color: cs.tertiary, width: 2) : null,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        ...children,
        const SizedBox(height: 3),
        Row(mainAxisSize: MainAxisSize.min, children: [
          if (out && m.isSystem) ...[
            Icon(NxI.robot, size: 11, color: fg.withValues(alpha: 0.85)),
            const SizedBox(width: 3),
            Text(tr('ระบบอัตโนมัติ'), style: TextStyle(fontSize: 10, color: fg.withValues(alpha: 0.85), fontWeight: FontWeight.w600)),
            Text(' · ', style: TextStyle(fontSize: 10, color: fg.withValues(alpha: 0.75))),
          ] else if (out && m.senderName != null) ...[
            Flexible(child: Text(m.senderName!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: fg.withValues(alpha: 0.75)))),
            Text(' · ', style: TextStyle(fontSize: 10, color: fg.withValues(alpha: 0.75))),
          ],
          Text(_clock(m.at), style: TextStyle(fontSize: 10, color: fg.withValues(alpha: 0.75))),
          if (out) ...[
            const SizedBox(width: 4),
            Icon(
              m.pending || m.queued ? NxI.clock : (m.failed || m.notDelivered ? NxI.warningCircle : NxI.check),
              size: 12,
              color: m.failed || m.notDelivered ? const Color(0xFFFFE4E6) : fg.withValues(alpha: 0.85),
            ),
          ],
        ]),
      ]),
    );

    return _row(context, bubble);
  }

  Widget _row(BuildContext context, Widget content, {bool plain = false}) {
    final cs = Theme.of(context).colorScheme;
    final m = message;
    final out = m.outgoing;
    final avatarCol = !out && !m.isNote && (group || customer != null);
    final showAvatar = avatarCol && showSender;
    final body = Column(
      crossAxisAlignment: out ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (group && !out && showSender && m.senderName != null)
          GestureDetector(
            key: ValueKey('omni-sender-${m.id}'),
            onTap: onSenderTap,
            child: Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 2),
              child: Wrap(spacing: 4, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(m.senderName!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: platform.color)),
                for (final l in m.senderCrmLinks)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
                    child: Text(omniCrmShort('${l['module']}'), style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: cs.accentInk)),
                  ),
                if (m.senderTags.isNotEmpty) OmniTagChip(label: m.senderTags.length > 1 ? '${m.senderTags.first} +${m.senderTags.length - 1}' : m.senderTags.first, dense: true),
              ]),
            ),
          ),
        content,
        if (m.queued)
          Padding(
            key: ValueKey('omni-queued-${m.id}'),
            padding: const EdgeInsets.only(top: 3),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(NxI.wifiOff, size: 13, color: cs.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(tr('รอส่ง · จะส่งเองเมื่อกลับมาออนไลน์'), style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
            ]),
          ),
        if (m.failed || m.notDelivered)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: InkWell(
              key: ValueKey('omni-retry-${m.id}'),
              onTap: m.failed ? onRetry : null,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(NxI.warningCircle, size: 13, color: cs.error),
                const SizedBox(width: 4),
                Text(
                  tr(m.failed ? 'ส่งไม่สำเร็จ · แตะเพื่อส่งใหม่' : 'บันทึกแล้ว แต่ส่งถึงลูกค้าไม่สำเร็จ'),
                  style: TextStyle(fontSize: 11, color: cs.error, fontWeight: FontWeight.w600),
                ),
              ]),
            ),
          ),
      ],
    );
    final row = Padding(
      padding: EdgeInsets.only(top: showSender ? 6 : 2, bottom: 2),
      child: Row(
        mainAxisAlignment: out ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (avatarCol)
            SizedBox(
              width: 34,
              child: showAvatar
                  ? GestureDetector(
                      key: ValueKey('omni-avatar-${m.id}'),
                      onTap: onSenderTap,
                      child: group
                          ? NxAvatar(label: omniAvatarLabel(m.senderName ?? '?'), size: 28, imageUrl: m.senderPicture)
                          : NxAvatar(label: omniAvatarLabel(customer!.name), size: 28, imageUrl: customer!.picture ?? m.senderPicture),
                    )
                  : null,
            ),
          Flexible(child: body),
        ],
      ),
    );
    return _SwipeToReply(
      enabled: onSwipeReply != null && m.localState == null,
      onReply: onSwipeReply,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: onLongPress == null
            ? null
            : () {
                HapticFeedback.mediumImpact();
                onLongPress!();
              },
        child: AnimatedContainer(
          duration: nxMotion(context, 400),
          color: highlighted ? cs.tertiary.withValues(alpha: 0.12) : Colors.transparent,
          child: row,
        ),
      ),
    );
  }
}

/// Drag a message to the right to reply (haptic tick at the threshold).
class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({required this.child, required this.enabled, this.onReply});
  final Widget child;
  final bool enabled;
  final VoidCallback? onReply;

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  double _dx = 0;
  bool _armed = false;
  static const _threshold = 64.0;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onHorizontalDragUpdate: (d) {
        final next = (_dx + d.delta.dx).clamp(0.0, 96.0);
        if (!_armed && next >= _threshold) HapticFeedback.selectionClick();
        setState(() {
          _dx = next;
          _armed = next >= _threshold;
        });
      },
      onHorizontalDragEnd: (_) {
        if (_armed) widget.onReply?.call();
        setState(() {
          _dx = 0;
          _armed = false;
        });
      },
      child: Stack(alignment: Alignment.centerLeft, children: [
        if (_dx > 4)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Opacity(opacity: (_dx / _threshold).clamp(0.0, 1.0), child: Icon(NxI.reply, color: _armed ? cs.accentInk : cs.onSurfaceVariant)),
          ),
        AnimatedContainer(duration: Duration(milliseconds: _dx == 0 ? 180 : 0), transform: Matrix4.translationValues(_dx, 0, 0), child: widget.child),
      ]),
    );
  }
}

class _LocationCard extends StatelessWidget {
  const _LocationCard({required this.lat, required this.lng, required this.title, required this.fg});
  final double lat;
  final double lng;
  final String? title;
  final Color fg;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => launchUrl(Uri.parse('https://maps.google.com/?q=$lat,$lng'), mode: LaunchMode.externalApplication),
        child: Container(
          width: 220,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: fg.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(NxI.mapPin, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title ?? tr('ตำแหน่งที่แชร์'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13)),
                Text(tr('เปิดในแผนที่'), style: TextStyle(color: fg.withValues(alpha: 0.75), fontSize: 11)),
              ]),
            ),
          ]),
        ),
      );
}

/// "── ข้อความที่ยังไม่อ่าน ──" line.
class OmniUnreadDivider extends StatelessWidget {
  const OmniUnreadDivider({super.key, required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          Expanded(child: Divider(color: color.withValues(alpha: 0.5))),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(tr('ข้อความที่ยังไม่อ่าน'), style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700))),
          Expanded(child: Divider(color: color.withValues(alpha: 0.5))),
        ]),
      );
}

/// `@name` parts of a sent LINE message, bold in the bubble's colour.
TextSpan _mentionSpans(String text, List<String> names, TextStyle style) {
  final sorted = [...names]..sort((a, b) => b.length.compareTo(a.length));
  final re = RegExp(sorted.map((n) => RegExp.escape('@$n')).join('|'));
  final spans = <TextSpan>[];
  var i = 0;
  for (final m in re.allMatches(text)) {
    if (m.start > i) spans.add(TextSpan(text: text.substring(i, m.start)));
    spans.add(TextSpan(text: m[0], style: const TextStyle(fontWeight: FontWeight.w800, decoration: TextDecoration.underline)));
    i = m.end;
  }
  if (i < text.length) spans.add(TextSpan(text: text.substring(i)));
  return TextSpan(style: style, children: spans);
}
