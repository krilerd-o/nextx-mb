import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../core/nx_motion.dart';
import '../../core/omni/omni.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';

/// Brand mark of a platform in its colour (LINE green, Messenger blue, Telegram cyan).
class OmniPlatformBadge extends StatelessWidget {
  const OmniPlatformBadge({super.key, required this.platform, this.size = 18});
  final OmniPlatform platform;
  final double size;

  IconData get _icon => switch (platform.id) {
        'line' => NxI.brandLine,
        'facebook' => NxI.brandMessenger,
        'telegram' => NxI.brandTelegram,
        'instagram' => NxI.brandInstagram,
        'whatsapp' => NxI.brandWhatsapp,
        _ => NxI.chatsCircle,
      };

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: platform.color, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Icon(_icon, size: size * 0.62, color: Colors.white),
      );
}

/// Customer photo with a ring and a badge in the platform's colour.
class OmniAvatar extends StatelessWidget {
  const OmniAvatar({super.key, required this.conversation, this.size = 52});
  final OmniConversation conversation;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = conversation.platform;
    final api = context.read<AppConfig>().apiClient;
    final pic = conversation.pictureUrl;
    return SizedBox(
      width: size + 4,
      height: size + 4,
      child: Stack(clipBehavior: Clip.none, children: [
        Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: p.color, width: 2)),
          child: conversation.isGroup && pic == null
              ? CircleAvatar(radius: size / 2 - 2, backgroundColor: p.color.withValues(alpha: 0.15), child: Icon(NxI.users, color: p.color, size: size * 0.42))
              : NxAvatar(label: conversation.name, size: size - 4, imageUrl: pic == null ? null : api.absoluteUrl(pic)),
        ),
        Positioned(
          right: -1,
          bottom: -1,
          child: Container(
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)),
            child: OmniPlatformBadge(platform: p, size: size * 0.36),
          ),
        ),
      ]),
    );
  }
}

/// Unread count pill that pops when the number changes.
class OmniCountPill extends StatelessWidget {
  const OmniCountPill({super.key, required this.count, this.color});
  final int count;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return AnimatedSwitcher(
      duration: nxMotion(context, 260),
      transitionBuilder: (child, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: child),
      child: Container(
        key: ValueKey(count),
        constraints: const BoxConstraints(minWidth: 20),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(10)),
        child: Text(count > 99 ? '99+' : '$count', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
      ),
    );
  }
}

/// One customer chat in the inbox.
class OmniConversationTile extends StatelessWidget {
  const OmniConversationTile({
    super.key,
    required this.conversation,
    required this.me,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
    this.fresh = false,
    this.desk,
  });
  final OmniDeskSettings? desk;
  final OmniConversation conversation;
  final String? me;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;

  /// Just moved to the top because of a new message: a short tint.
  final bool fresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = conversation;
    final bold = c.unread > 0;
    final time = c.lastAt == null ? '' : chatRoomTime(c.lastAt!.toIso8601String());
    final mine = c.isMine(me);
    final bg = selected
        ? cs.primary.withValues(alpha: 0.1)
        : fresh
            ? c.platform.color.withValues(alpha: 0.1)
            : Colors.transparent;
    return AnimatedContainer(
      duration: nxMotion(context, 500),
      curve: Curves.easeOut,
      margin: const EdgeInsets.symmetric(vertical: 1),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            child: Row(children: [
              OmniAvatar(conversation: c),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    if (c.pinned) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(NxI.pushPin, size: 14, color: cs.primary)),
                    if (c.isMutedBy(me)) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(NxI.bellSlash, key: const ValueKey('omni-row-muted'), size: 14, color: cs.onSurfaceVariant)),
                    Expanded(
                      child: Text(
                        c.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: bold ? FontWeight.w800 : FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(time, style: theme.textTheme.labelSmall?.copyWith(color: bold ? c.platform.color : cs.onSurfaceVariant, fontWeight: bold ? FontWeight.w700 : null)),
                  ]),
                  const SizedBox(height: 3),
                  Row(children: [
                    if (c.chatbotOn) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(NxI.robot, size: 14, color: cs.tertiary)),
                    Expanded(
                      child: Text(
                        c.preview.isEmpty ? tr('ยังไม่มีข้อความ') : c.preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: bold ? cs.onSurface : cs.onSurfaceVariant, fontWeight: bold ? FontWeight.w600 : null),
                      ),
                    ),
                    if (c.unread > 0) ...[const SizedBox(width: 6), OmniCountPill(count: c.unread, color: c.platform.color)],
                  ]),
                  if (c.slaOverdue || c.isClosed || c.status == 'pending' || c.labels.isNotEmpty || c.assignedUserId != null || c.crmLabel != null || c.channelName != null) ...[
                    const SizedBox(height: 5),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      if (c.slaOverdue) _MiniTag(key: const ValueKey('omni-row-overdue'), icon: NxI.clock, label: tr('เกินเวลา'), color: cs.error),
                      if (c.isClosed) _MiniTag(icon: NxI.archive, label: tr('ปิดแล้ว'), color: cs.onSurfaceVariant),
                      if (c.status == 'pending') _MiniTag(icon: NxI.clock, label: tr('รอดำเนินการ'), color: const Color(0xFFF59E0B)),
                      for (final l in c.labels.take(3)) _MiniTag(icon: null, label: l, color: desk?.colorOf(l) ?? const Color(0xFF6366F1)),
                      if (c.assignedUserId != null)
                        _MiniTag(
                          icon: NxI.userCheck,
                          label: mine ? tr('ของฉัน') : (c.assignedUserName ?? tr('มีผู้รับแล้ว')),
                          color: mine ? const Color(0xFF16A34A) : cs.onSurfaceVariant,
                        ),
                      if (c.crmLabel != null) _MiniTag(icon: NxI.link, label: c.crmLabel!, color: cs.primary),
                      if (c.channelName != null) _MiniTag(icon: null, label: c.channelName!, color: c.platform.color),
                    ]),
                  ],
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({super.key, required this.icon, required this.label, required this.color});
  final IconData? icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 11, color: color), const SizedBox(width: 3)],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
          ),
        ]),
      );
}

/// Coloured action shown under a row while it is swiped.
class OmniSwipeBackground extends StatelessWidget {
  const OmniSwipeBackground({super.key, required this.alignment, required this.color, required this.icon, required this.label});
  final Alignment alignment;
  final Color color;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(16)),
        alignment: alignment,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: Colors.white),
          const SizedBox(height: 2),
          Text(tr(label), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
        ]),
      );
}

class OmniOfflineBanner extends StatelessWidget {
  const OmniOfflineBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('omni-offline'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Icon(NxI.wifiOff, size: 18, color: cs.onErrorContainer),
        const SizedBox(width: 8),
        Expanded(child: Text(tr('ออฟไลน์อยู่ — ข้อความที่ส่งจะรอส่งใหม่เมื่อกลับมาออนไลน์'), style: TextStyle(color: cs.onErrorContainer, fontSize: 12))),
      ]),
    );
  }
}

/// [text] with every match of [query] in bold colour (search results).
class OmniHighlightText extends StatelessWidget {
  const OmniHighlightText({super.key, required this.text, required this.query, this.style, this.maxLines = 2});
  final String text;
  final String query;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = style ?? DefaultTextStyle.of(context).style;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return Text(text, style: base, maxLines: maxLines, overflow: TextOverflow.ellipsis);
    final spans = <TextSpan>[];
    final lower = text.toLowerCase();
    var i = 0;
    while (i < text.length) {
      final j = lower.indexOf(q, i);
      if (j < 0) {
        spans.add(TextSpan(text: text.substring(i)));
        break;
      }
      if (j > i) spans.add(TextSpan(text: text.substring(i, j)));
      spans.add(TextSpan(text: text.substring(j, j + q.length), style: TextStyle(fontWeight: FontWeight.w800, color: cs.primary, backgroundColor: cs.primary.withValues(alpha: 0.12))));
      i = j + q.length;
    }
    return Text.rich(TextSpan(style: base, children: spans), maxLines: maxLines, overflow: TextOverflow.ellipsis);
  }
}
