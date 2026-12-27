import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/app_config.dart';
import '../../../core/camp_emoji_shortcodes.g.dart';
import '../../../core/chat_format.dart';
import '../../../core/chat_merge.dart';
import '../../../core/i18n.dart';
import '../../../core/thai_time.dart';
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_html_view.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_attachments.dart' show NxImageCaption;
import '../../../core/chat_blocks.dart';
import 'chat_attachments.dart';
import 'chat_collapsible.dart';
import 'chat_blocks_view.dart';
import 'chat_rich.dart';
import 'chat_ws_card.dart';
import 'chat_v4.dart' show chatRecordLinksToHtml, chatRecordLinkTarget;
import '../../../widgets/nx_net_image.dart';

/// Bot / webhook / API message: `{kind, name, icon_emoji, icon_url}`.
/// It is saved under its creator's user id but is not "from" that person.
Map<String, dynamic>? chatAppOf(Map<String, dynamic> m) => m['app'] is Map ? Map<String, dynamic>.from(m['app'] as Map) : null;

/// Groups consecutive messages: a bot never merges with its owner's lines.
String? chatSenderKey(Map<String, dynamic> m) {
  final app = chatAppOf(m);
  if (app != null) return 'app:${app['hook_id'] ?? app['key_id'] ?? app['name'] ?? ''}';
  return m['user_id']?.toString();
}

String chatSenderName(Map<String, dynamic> m) {
  final app = chatAppOf(m);
  final appName = app?['name']?.toString().trim() ?? '';
  if (appName.isNotEmpty) return appName;
  final who = [m['first_name'], m['last_name']].where((e) => e != null && e.toString().isNotEmpty).join(' ');
  if (who.isNotEmpty) return who;
  final ext = m['external_display_name']?.toString() ?? m['sender_name']?.toString() ?? m['email1']?.toString() ?? '';
  return ext.isNotEmpty ? ext : 'User #${m['user_id'] ?? ''}';
}

String chatClock(dynamic raw) {
  final d = parseThai(raw?.toString() ?? '');
  if (d == null) return '';
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

List<Map<String, dynamic>> chatAttachmentsOf(Map<String, dynamic> m) =>
    (m['attachments'] is List ? m['attachments'] as List : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

/// Call log message (kind = call) — centred pill with "โทรกลับ".
class ChatCallLogPill extends StatelessWidget {
  const ChatCallLogPill({super.key, required this.message, required this.me, this.onCallBack});
  final Map<String, dynamic> message;
  final String? me;
  final void Function(bool video)? onCallBack;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final call = message['call'] is Map ? Map<String, dynamic>.from(message['call'] as Map) : <String, dynamic>{};
    final l = chatCallLabel(call, me);
    final video = call['media'] == 'video';
    final tone = l.missed ? cs.error : const Color(0xFF16A34A);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(
        child: Container(
          key: ValueKey('chat-call-log-${message['id']}'),
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
          decoration: BoxDecoration(
            color: l.missed ? cs.errorContainer.withValues(alpha: 0.5) : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(
              radius: 17,
              backgroundColor: tone,
              child: Icon(l.missed ? NxI.phoneMissed : (video ? NxI.videoCamera : NxI.phone), size: 17, color: Colors.white),
            ),
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(tr(l.title), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              Text('${tr(l.detail)} · ${chatClock(message['created_at'])}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ]),
            if (onCallBack != null) ...[
              const SizedBox(width: 10),
              TextButton(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 12)),
                onPressed: () => onCallBack!(video),
                child: Text(tr('โทรกลับ')),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Quote of the message being replied to (inside a bubble or above the composer).
/// Forwarded message: "ส่งต่อข้อความ", then a left-bordered card with the original author,
/// the room it came from and when, the content, and "ดูข้อความต้นฉบับ".
class ChatForwardCard extends StatelessWidget {
  const ChatForwardCard({super.key, required this.forwardedFrom, required this.children, required this.fg, this.onOpen});
  final Map<String, dynamic> forwardedFrom;
  final List<Widget> children;
  final Color fg;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final f = forwardedFrom;
    final who = '${f['user_name'] ?? ''}'.trim().isEmpty ? tr('ผู้ใช้') : '${f['user_name']}';
    final type = '${f['room_type'] ?? ''}';
    final roomName = '${f['room_name'] ?? ''}'.trim();
    final where = type == 'dm' || type == 'mpim' ? tr('ข้อความส่วนตัว') : (roomName.isNotEmpty ? '#$roomName' : '');
    final when = chatClock(f['created_at']);
    final muted = fg.withValues(alpha: 0.7);
    return Column(key: const ValueKey('chat-forwarded'), crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(NxI.forward, size: 13, color: muted),
        const SizedBox(width: 4),
        Text(tr('ข้อความที่ส่งต่อ'), style: TextStyle(fontSize: 11.5, color: muted)),
      ]),
      const SizedBox(height: 4),
      Container(
        padding: const EdgeInsets.only(left: 10),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.outlineVariant, width: 3))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            ClipRRect(borderRadius: BorderRadius.circular(5), child: NxAvatar(label: who, size: 18, imageUrl: nxPhotoOf(f))),
            const SizedBox(width: 6),
            Flexible(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: who, style: TextStyle(fontWeight: FontWeight.w700, color: fg)),
                  if (where.isNotEmpty) TextSpan(text: '  ${tr('ใน')} $where'),
                  if (when.isNotEmpty) TextSpan(text: ' · $when'),
                ]),
                key: const ValueKey('chat-forwarded-src'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ),
          ]),
          const SizedBox(height: 3),
          ...children,
          if (onOpen != null)
            InkWell(
              key: const ValueKey('chat-forwarded-open'),
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 2),
                child: Text(tr('ดูข้อความต้นฉบับ ›'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: cs.primary)),
              ),
            ),
        ]),
      ),
    ]);
  }
}

/// Background of my own chat bubble: the theme colour at 10 % (light) / 22 % (dark) over the surface.
Color chatMineBubbleColor(ColorScheme cs, bool light) => Color.alphaBlend(cs.primary.withValues(alpha: light ? 0.10 : 0.22), cs.surface);

class ChatReplyQuote extends StatelessWidget {
  const ChatReplyQuote({super.key, required this.reply, required this.onBubble, this.onTap});
  final Map<String, dynamic> reply;
  final bool onBubble;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final api = context.read<AppConfig>().apiClient;
    final name = reply['sender_name']?.toString() ?? chatSenderName(reply);
    final kind = reply['attachment_kind']?.toString() ??
        (chatAttachmentsOf(reply).isNotEmpty ? chatAttachmentKind(chatAttachmentsOf(reply).first['mime_type']?.toString()) : null);
    var text = reply['missing'] == true
        ? 'ข้อความต้นฉบับไม่พร้อมแสดง'
        : reply['deleted'] == true
            ? 'ข้อความถูกลบแล้ว'
            : chatPlainText(reply['body']?.toString()).replaceAll('\n', ' ');
    if (text.isEmpty && kind != null) text = chatKindLabel(kind);
    final thumbPath = reply['attachment_path']?.toString() ??
        (kind == 'image' && chatAttachmentsOf(reply).isNotEmpty ? chatAttachmentsOf(reply).first['file_path']?.toString() : null);
    final fg = onBubble ? cs.onPrimary : cs.onSurface;
    final accent = onBubble ? cs.onPrimary : cs.primary;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        key: const ValueKey('chat-reply-quote'),
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
        decoration: BoxDecoration(
          color: fg.withValues(alpha: 0.08),
          border: Border(left: BorderSide(color: accent, width: 3)),
          borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (reply['missing'] != true) Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent)),
              Text(tr(text), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.85))),
            ]),
          ),
          if (thumbPath != null && thumbPath.isNotEmpty) ...[
            const SizedBox(width: 6),
            ClipRRect(borderRadius: BorderRadius.circular(4), child: SizedBox(width: 36, height: 36, child: ChatNetworkImage(urls: api.chatFileUrls(thumbPath)))),
          ],
        ]),
      ),
    );
  }
}

/// One chat message. Long press = actions, swipe right = reply.
class ChatMessageBubble extends StatelessWidget {
  const ChatMessageBubble({
    super.key,
    required this.message,
    required this.me,
    required this.showName,
    required this.showAvatar,
    required this.onLongPress,
    this.onReply,
    this.onJumpTo,
    this.onReact,
    this.onOpenThread,
    this.replyFallback,
    this.highlighted = false,
    this.inThread = false,
    this.flat = false,
    this.nameOf,
    this.onAddReaction,
    this.onHideUnfurl,
    this.onOpenForwardSource,
  });

  final Map<String, dynamic> message;
  final String? me;
  final bool showName;
  final bool showAvatar;
  final VoidCallback onLongPress;
  final VoidCallback? onReply;
  final void Function(String id)? onJumpTo;
  final void Function(String emoji)? onReact;
  final VoidCallback? onOpenThread;
  final Map<String, dynamic>? replyFallback;
  final bool highlighted;
  final bool inThread;

  /// Camp: Slack-style flat rows (avatar left, name + time, text below) instead of bubbles.
  final bool flat;

  /// Display name for a user id (thread participants). Optional.
  final String? Function(String userId)? nameOf;

  /// Flat rows: the small "add reaction" chip after the reactions.
  final VoidCallback? onAddReaction;

  /// My message: remove its link preview (web "เอาตัวอย่างลิงก์ออก").
  final VoidCallback? onHideUnfurl;

  /// "View original" on a forwarded message (opens the source room at that message).
  final void Function(Map<String, dynamic> forwardedFrom)? onOpenForwardSource;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final m = message;
    final mine = isOwnChatMessage(m, me);
    final deleted = m['deleted_at'] != null;
    final body = deleted ? '' : (m['body']?.toString() ?? m['content']?.toString() ?? '');
    final atts = deleted ? const <Map<String, dynamic>>[] : chatAttachmentsOf(m);
    final reactions = chatReactions(m);
    final edited = !deleted && (m['edited_at'] != null || m['is_edited'] == true);
    final fwd = m['forwarded_from'] is Map ? Map<String, dynamic>.from(m['forwarded_from'] as Map) : null;
    final reply = m['reply_to'] is Map ? Map<String, dynamic>.from(m['reply_to'] as Map) : replyFallback;
    final html = body.isNotEmpty && chatBodyIsHtml(body);
    // long messages: ≤ 12 lines in full, longer fold to 8 + "แสดงเพิ่มเติม" (web: CampCollapsibleText)
    final bodyStyle = theme.textTheme.bodyMedium;
    final lineH = (bodyStyle?.fontSize ?? 14) * (bodyStyle?.height ?? 1.43);
    Widget fold(Widget w, Color? link) => ChatCollapsible(
          storageId: '${m['id'] ?? ''}',
          lineHeight: lineH,
          forceOpen: highlighted,
          linkColor: link ?? (theme.brightness == Brightness.dark ? const Color(0xFF1D9BD1) : const Color(0xFF1264A3)),
          child: w,
        );
    final rich = deleted || html ? null : parseChatRich(body, appHost: Uri.tryParse(context.read<AppConfig>().apiBaseUrl)?.host, keepLinkText: flat, noInternalPreview: flat);
    final link = html ? chatLinks(body).firstOrNull : rich?.link;
    // Block Kit (Camp web rich text, Slack, integrations).
    final meta = m['metadata'];
    final parsed = deleted ? const <Map<String, dynamic>>[] : chatParseBlocks(m['blocks'] ?? (meta is Map ? meta['blocks'] : null), userName: nameOf);
    // Web/app messages also carry blocks made from the body: show the body only (like the web).
    // Slack imports keep their blocks, and hide the body when it only repeats them.
    final shown = chatBlocksBesideBody(body: body, parsed: parsed, fromSlack: m['raw_slack'] is Map, edited: edited);
    final dup = shown.dup;
    final blocks = shown.blocks;
    final jumbo = !dup && (rich?.jumbo ?? 0) > 0 && atts.isEmpty && reply == null && fwd == null;
    final onlyMedia = jumbo || (body.trim().isEmpty && blocks.isEmpty && atts.isNotEmpty && atts.every((a) => chatAttachmentKind(a['mime_type']?.toString()) == 'image') && reply == null && fwd == null);
    final created = DateTime.tryParse('${m['created_at'] ?? ''}');
    final fresh = created != null && DateTime.now().difference(created).inSeconds.abs() < 20;
    // Light theme: the page is surfaceContainerHighest, so incoming bubbles
    // use the white card with a hairline to stay visible.
    final light = Theme.of(context).brightness == Brightness.light;
    // My bubble: a light, thin tint of the theme colour (not the solid dark theme colour) with normal text,
    // so links, quotes, cards and the time read the same as in other bubbles.
    final bg = onlyMedia ? Colors.transparent : (mine ? chatMineBubbleColor(cs, light) : (light ? cs.surface : cs.surfaceContainerHighest));
    final edge = onlyMedia
        ? null
        : mine
            ? Border.all(color: cs.primary.withValues(alpha: light ? 0.18 : 0.30), width: 0.8)
            : light
                ? Border.all(color: cs.outlineVariant.withValues(alpha: 0.6), width: 0.6)
                : null;
    final fg = cs.onSurface;
    final radius = BorderRadius.only(
      topLeft: const Radius.circular(18),
      topRight: const Radius.circular(18),
      bottomLeft: Radius.circular(mine || !showAvatar ? 18 : 6),
      bottomRight: Radius.circular(mine && showAvatar ? 6 : 18),
    );
    final threadCount = int.tryParse('${m['thread_reply_count'] ?? ''}') ?? 0;

    List<Widget> body0(bool onBubble, Color fg) => [
          if (reply != null && (m['reply_to_id'] != null || m['reply_to'] is Map))
            ChatReplyQuote(reply: reply, onBubble: onBubble, onTap: onJumpTo == null ? null : () => onJumpTo!('${reply['id'] ?? m['reply_to_id']}')),
          if (deleted)
            Text(tr('ข้อความนี้ถูกลบแล้ว'), style: theme.textTheme.bodyMedium?.copyWith(color: fg.withValues(alpha: 0.7), fontStyle: FontStyle.italic))
          else if (jumbo)
            ChatJumboEmoji(text: rich!.text, count: rich.jumbo, fresh: fresh)
          else if (dup)
            const SizedBox.shrink()
          else if (rich != null && rich.text.isNotEmpty)
            fold(ChatRichText(text: rich.text, color: fg, onBubble: onBubble, me: me, style: theme.textTheme.bodyMedium, linkChip: true), onBubble ? fg : null)
          else if (html)
            fold(NxHtmlView(
              html: chatRecordLinksToHtml(_mentionsToHtml(chatMarkdownToHtml(body))),
              selectable: false,
              style: theme.textTheme.bodyMedium?.copyWith(color: fg),
              linkColor: onBubble ? fg : null,
              onOpenUrl: (url) async {
                final rec = chatRecordLinkTarget(url);
                if (rec != null) {
                  chatOpenRecord(context, rec.$1, rec.$2);
                  return;
                }
                await NxHtmlView.openExternal(url);
              },
            ), onBubble ? fg : null),
          if (blocks.isNotEmpty) ChatBlocks(blocks: blocks, fg: fg, onOpenUrl: NxHtmlView.openExternal),
          if (rich != null && rich.workspace.isNotEmpty) ChatWsItemList(items: rich.workspace),
          for (final r in rich?.records ?? const <ChatRecordRef>[]) ChatRecordCard(record: r),
          if (rich?.geo != null) ChatLocationCard(geo: rich!.geo!),
          if (atts.isNotEmpty)
            ChatAttachments(
              attachments: atts,
              mine: onBubble,
              caption: NxImageCaption(
                sender: chatSenderName(m),
                when: chatPhotoWhen(m['created_at']),
                onJump: onJumpTo == null ? null : () => onJumpTo!('${m['id']}'),
              ),
            ),
          if (link != null && m['unfurl_hidden'] != true)
            mine && onHideUnfurl != null
                ? Stack(children: [
                    ChatLinkCard(url: link),
                    Positioned(
                      top: 10,
                      right: 4,
                      child: Material(
                        color: cs.surface.withValues(alpha: 0.92),
                        shape: const CircleBorder(),
                        elevation: 1,
                        child: InkWell(
                          key: ValueKey('chat-unfurl-hide-${m['id']}'),
                          customBorder: const CircleBorder(),
                          onTap: onHideUnfurl,
                          child: Padding(padding: const EdgeInsets.all(4), child: Icon(NxI.x, size: 14, color: cs.onSurfaceVariant)),
                        ),
                      ),
                    ),
                  ])
                : ChatLinkCard(url: link),
        ];
    // a forwarded message: the content sits in a quote card that says where it came from
    List<Widget> parts(bool onBubble, Color fg) => fwd == null
        ? body0(onBubble, fg)
        : [
            ChatForwardCard(
              forwardedFrom: fwd,
              fg: fg,
              onOpen: onOpenForwardSource == null || fwd['message_id'] == null ? null : () => onOpenForwardSource!(fwd),
              children: body0(onBubble, fg),
            ),
          ];

    if (flat) return _flat(context, m, deleted: deleted, parts: parts(false, cs.onSurface), reactions: reactions, edited: edited, threadCount: threadCount);


    final bubble = Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.76),
      padding: onlyMedia ? EdgeInsets.zero : const EdgeInsets.fromLTRB(12, 8, 12, 6),
      decoration: BoxDecoration(color: bg, borderRadius: radius, border: edge),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ...parts(false, fg),
          if (jumbo)
            Text(chatClock(m['created_at']), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontSize: 10.5))
          else if (!onlyMedia)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                tr('${edited ? 'แก้ไขแล้ว · ' : ''}${chatClock(m['created_at'])}'),
                style: theme.textTheme.labelSmall?.copyWith(color: fg.withValues(alpha: 0.65), fontSize: 10.5),
              ),
            ),
        ],
      ),
    );

    final content = Column(
      crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        if (showName && !mine)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 2),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: Text(chatSenderName(m), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600))),
              if (chatAppOf(m) != null) ...[const SizedBox(width: 4), ChatAppTag(key: ValueKey('chat-app-tag-${m['id']}'))],
            ]),
          ),
        GestureDetector(onLongPress: () {
          HapticFeedback.mediumImpact();
          onLongPress();
        }, child: bubble),
        if (reactions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Wrap(spacing: 4, runSpacing: 4, children: [
              for (final r in reactions)
                ChatReactionChip(emoji: '${r['emoji']}', count: int.tryParse('${r['count'] ?? 1}') ?? 1, mine: r['me'] == true, compact: true, onTap: onReact == null ? null : () => onReact!(r['emoji'].toString())),
            ]),
          ),
        if (threadCount > 0 && !inThread)
          ChatThreadSummary(message: m, count: threadCount, nameOf: nameOf, onTap: onOpenThread, compact: true),
      ],
    );

    final row = AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      color: highlighted ? cs.primary.withValues(alpha: 0.12) : Colors.transparent,
      padding: EdgeInsets.only(top: showName ? 10 : 2, bottom: 2),
      child: Row(
        mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!mine)
            SizedBox(
              width: 38,
              child: showAvatar ? ChatSenderAvatar(m: m, size: 30) : null,
            ),
          Flexible(child: content),
        ],
      ),
    );
    if (onReply == null || deleted) return row;
    return _SwipeToReply(onReply: onReply!, child: row);
  }

  Widget _flat(
    BuildContext context,
    Map<String, dynamic> m, {
    required bool deleted,
    required List<Widget> parts,
    required List<Map<String, dynamic>> reactions,
    required bool edited,
    required int threadCount,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final head = showName;
    final name = chatSenderName(m);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (head)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Flexible(
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, fontSize: 15)),
              ),
              if (chatAppOf(m) != null) ...[
                const SizedBox(width: 6),
                ChatAppTag(key: ValueKey('chat-app-tag-${m['id']}')),
              ],
              const SizedBox(width: 6),
              Text(chatClock(m['created_at']), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        if (m['broadcast_from_thread_root'] != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(NxI.thread, size: 12, color: cs.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(tr('ตอบกลับในเธรด'), key: const ValueKey('chat-from-thread'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        if (deleted)
          Text(tr('ข้อความนี้ถูกลบแล้ว'), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, fontStyle: FontStyle.italic))
        else
          ...parts,
        if (edited)
          Text(tr('(แก้ไขแล้ว)'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontSize: 10.5)),
        if (reactions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(spacing: 5, runSpacing: 5, children: [
              for (final r in reactions)
                ChatReactionChip(emoji: '${r['emoji']}', count: int.tryParse('${r['count'] ?? 1}') ?? 1, mine: r['me'] == true, onTap: onReact == null ? null : () => onReact!(r['emoji'].toString())),
              if (onAddReaction != null)
                InkWell(
                  key: const ValueKey('chat-add-reaction'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: onAddReaction,
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(14), border: Border.all(color: cs.outlineVariant)),
                    child: Icon(NxI.smiley, size: 16, color: cs.onSurfaceVariant),
                  ),
                ),
            ]),
          ),
        if (threadCount > 0 && !inThread)
          ChatThreadSummary(message: m, count: threadCount, nameOf: nameOf, onTap: onOpenThread),
      ],
    );
    final row = AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        color: highlighted ? cs.primary.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      padding: EdgeInsets.fromLTRB(4, head ? 10 : 2, 4, 2),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 46,
          child: head
              ? Align(
                  alignment: Alignment.topLeft,
                  child: Padding(padding: const EdgeInsets.only(top: 2), child: ClipRRect(borderRadius: BorderRadius.circular(9), child: ChatSenderAvatar(m: m, size: 36))),
                )
              : null,
        ),
        Expanded(child: content),
      ]),
    );
    final pressable = GestureDetector(
      key: ValueKey('chat-flat-${m['id']}'),
      behavior: HitTestBehavior.opaque,
      onLongPress: () {
        HapticFeedback.mediumImpact();
        onLongPress();
      },
      child: row,
    );
    if (onReply == null || deleted) return pressable;
    return _SwipeToReply(onReply: onReply!, child: pressable);
  }

  /// `@[12:Name]` → bold @Name.
  static String _mentionsToHtml(String body) =>
      body.replaceAllMapped(RegExp(r'@\[(\d+):((?:[^\[\]]|\[[^\[\]]*\])+)\]'), (m) => '<b>@${m[2]}</b>');
}

/// One reaction pill: emoji + count; mine is tinted.
class ChatReactionChip extends StatelessWidget {
  const ChatReactionChip({super.key, required this.emoji, required this.count, required this.mine, this.onTap, this.compact = false});
  final String emoji;
  final int count;
  final bool mine;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        height: compact ? 24 : 28,
        padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 9),
        decoration: BoxDecoration(
          color: mine ? cs.primary.withValues(alpha: 0.14) : cs.surfaceContainer,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: mine ? cs.primary : cs.outlineVariant, width: mine ? 1.2 : 1),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(emoji, style: TextStyle(fontSize: compact ? 13 : 15)),
          const SizedBox(width: 4),
          Text('$count', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: mine ? cs.primary : cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

/// Slack-style "thread summary" under a root message: who replied, how many, when.
class ChatThreadSummary extends StatelessWidget {
  const ChatThreadSummary({super.key, required this.message, required this.count, this.nameOf, this.onTap, this.compact = false});
  final Map<String, dynamic> message;
  final int count;
  final String? Function(String userId)? nameOf;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ids = (message['thread_participant_ids'] is List ? message['thread_participant_ids'] as List : const []).map((e) => '$e').take(4).toList();
    final names = [for (final id in ids) nameOf?.call(id) ?? '#$id'];
    final last = message['thread_last_reply_at'];
    final when = last == null ? '' : chatThreadAgo(last);
    final unread = int.tryParse('${message['thread_unread_count'] ?? ''}') ?? 0;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('chat-thread-summary-${message['id']}'),
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: compact ? null : Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)),
              color: compact ? null : cs.surface,
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (names.isNotEmpty)
                SizedBox(
                  width: 22.0 + (names.length - 1) * 15,
                  height: 22,
                  child: Stack(children: [
                    for (var i = 0; i < names.length; i++)
                      Positioned(
                        left: i * 15.0,
                        child: Container(
                          decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: cs.surface, width: 1.5)),
                          child: ClipRRect(borderRadius: BorderRadius.circular(5), child: NxAvatar(label: names[i], size: 20, userId: ids[i])),
                        ),
                      ),
                  ]),
                )
              else
                Icon(NxI.thread, size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Text(tr('$count การตอบกลับ'), style: theme.textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w800)),
              if (unread > 0) ...[
                const SizedBox(width: 6),
                Container(
                  key: ValueKey('chat-thread-unread-${message['id']}'),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: const Color(0xFF0EA5E9), borderRadius: BorderRadius.circular(99)),
                  child: Text('$unread ${tr('ใหม่')}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                ),
              ],
              if (when.isNotEmpty) ...[
                const SizedBox(width: 6),
                Flexible(child: Text(tr('ล่าสุด ${tr(when)}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant))),
              ],
              const SizedBox(width: 2),
              Icon(NxI.caretRight, size: 14, color: cs.onSurfaceVariant),
            ]),
          ),
        ),
      ),
    );
  }
}

/// "เมื่อสักครู่", "5 นาทีที่แล้ว", "2 ชม.ที่แล้ว", else the room-list date.
String chatThreadAgo(dynamic raw, {DateTime? now}) {
  final d = DateTime.tryParse('$raw');
  if (d == null) return '';
  final diff = (now ?? DateTime.now()).difference(d.toLocal());
  if (diff.inMinutes < 1) return 'เมื่อสักครู่';
  if (diff.inMinutes < 60) return '${diff.inMinutes} นาทีที่แล้ว';
  if (diff.inHours < 24) return '${diff.inHours} ชม.ที่แล้ว';
  return chatRoomTime(raw);
}

class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({required this.child, required this.onReply});
  final Widget child;
  final VoidCallback onReply;

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  double _dx = 0;
  bool _fired = false;
  static const _trigger = 64.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (d) {
        final next = (_dx + d.delta.dx).clamp(0.0, 90.0);
        if (next >= _trigger && !_fired) {
          _fired = true;
          HapticFeedback.selectionClick();
        }
        setState(() => _dx = next);
      },
      onHorizontalDragEnd: (_) {
        if (_fired) widget.onReply();
        setState(() {
          _dx = 0;
          _fired = false;
        });
      },
      child: Stack(alignment: Alignment.centerLeft, children: [
        if (_dx > 8)
          Positioned(
            left: 8,
            child: Opacity(
              opacity: (_dx / _trigger).clamp(0.0, 1.0),
              child: CircleAvatar(radius: 14, backgroundColor: cs.primaryContainer, child: Icon(NxI.reply, size: 16, color: cs.onPrimaryContainer)),
            ),
          ),
        AnimatedContainer(
          duration: Duration(milliseconds: _dx == 0 ? 180 : 0),
          transform: Matrix4.translationValues(_dx, 0, 0),
          child: widget.child,
        ),
      ]),
    );
  }
}

/// "6 ธ.ค. 14:05" for the photo viewer (Thai time).
String chatPhotoWhen(dynamic raw) {
  final d = DateTime.tryParse('${raw ?? ''}');
  if (d == null) return '';
  final t = toThai(d);
  const mo = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.day} ${tr(mo[t.month - 1])} ${two(t.hour)}:${two(t.minute)}';
}


/// Sender picture: the bot's emoji / icon for app messages, else the person.
class ChatSenderAvatar extends StatelessWidget {
  const ChatSenderAvatar({super.key, required this.m, this.size = 36});
  final Map<String, dynamic> m;
  final double size;

  @override
  Widget build(BuildContext context) {
    final app = chatAppOf(m);
    if (app == null) return NxAvatar(label: chatSenderName(m), size: size, imageUrl: nxPhotoOf(m));
    final cs = Theme.of(context).colorScheme;
    // Slack-style `:rotating_light:` → 🚨; unknown codes fall back to the bot icon.
    var emoji = app['icon_emoji']?.toString().trim() ?? '';
    final code = RegExp(r'^:([\w+\-]+):$').firstMatch(emoji);
    if (code != null) emoji = campEmojiShortcodes[code.group(1)!.toLowerCase()] ?? '';
    if (emoji.length > 8) emoji = '';
    final url = app['icon_url']?.toString().trim() ?? '';
    final Widget inner = url.startsWith('http')
        ? NxNetImage(url, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => Icon(NxI.robot, size: size * 0.55, color: cs.primary))
        : emoji.isNotEmpty
            ? Text(emoji, style: TextStyle(fontSize: size * 0.55, height: 1))
            : Icon(NxI.robot, size: size * 0.55, color: cs.primary);
    return Container(
      key: ValueKey('chat-app-avatar-${m['id']}'),
      width: size,
      height: size,
      alignment: Alignment.center,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: cs.primaryContainer.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(size * 0.25)),
      child: inner,
    );
  }
}

/// Small "แอป" label next to a bot's name (Slack's APP tag).
class ChatAppTag extends StatelessWidget {
  const ChatAppTag({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(4)),
      child: Text(tr('แอป'), style: theme.textTheme.labelSmall?.copyWith(fontSize: 10, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
    );
  }
}
