import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/app_config.dart';
import '../../../core/chat_format.dart';
import '../../../core/chat_merge.dart';
import '../../../core/chat_rules.dart';
import '../../../core/i18n.dart';
import '../../../core/thai_time.dart';
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_html_view.dart';
import '../../../widgets/nx_icons.dart';
import '../../ai/web_session_screen.dart' show WebSessionScreen;
import 'chat_attachments.dart';

String chatSenderName(Map<String, dynamic> m) {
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

/// A room's picture: a person's initials for a DM, else the channel's emoji or # / lock on the
/// accent tint — the same in the list, the room header and the room details.
class ChatRoomAvatar extends StatelessWidget {
  const ChatRoomAvatar({super.key, required this.room, this.size = 50});
  final Map<String, dynamic> room;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final title = chatRoomTitle(room);
    final emoji = room['icon_emoji']?.toString() ?? '';
    if (chatRoomIsDm(room) || (emoji.isEmpty && chatRoomIsDirect(room))) {
      return NxAvatar(label: title, size: size, imageUrl: (room['peer'] is Map) ? (room['peer'] as Map)['avatar']?.toString() : null);
    }
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: cs.primaryContainer,
      child: emoji.isNotEmpty
          ? Text(emoji, style: TextStyle(fontSize: size * 0.44))
          : Icon(room['visibility'] == 'private' ? NxI.lock : NxI.hash, size: size * 0.46, color: cs.onPrimaryContainer),
    );
  }
}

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
                style: TextButton.styleFrom(visualDensity: VisualDensity.standard, tapTargetSize: MaterialTapTargetSize.padded, padding: const EdgeInsets.symmetric(horizontal: 12)),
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
    this.onOpenUrl,
    this.onShowReactors,
    this.onRetry,
    this.onDiscard,
    this.userNames = const {},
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

  /// Links in the message (internal chat links open in the app).
  final Future<void> Function(String url)? onOpenUrl;

  /// Long press on a reaction chip: who reacted.
  final void Function(String emoji)? onShowReactors;

  /// A message that failed to send: try again / throw away.
  final VoidCallback? onRetry;
  final VoidCallback? onDiscard;

  /// User id → name, for `@mentions` inside Block Kit rich text.
  final Map<String, String> userNames;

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
    final link = body.isEmpty ? null : chatLinks(body).firstOrNull;
    final onlyMedia = body.trim().isEmpty && atts.isNotEmpty && atts.every((a) => chatAttachmentKind(a['mime_type']?.toString()) == 'image') && reply == null && fwd == null;
    // Others' messages: a card on the page (light: white on the warm-neutral page, dark: the raised
    // variant) with a hairline border — the page and the bubble must never be the same colour.
    final dark = theme.brightness == Brightness.dark;
    final bg = onlyMedia ? Colors.transparent : (mine ? cs.primary : (dark ? cs.surfaceContainerHighest : cs.surface));
    final border = onlyMedia || mine ? null : Border.all(color: cs.outlineVariant.withValues(alpha: dark ? 0.9 : 1));
    final fg = mine && !onlyMedia ? cs.onPrimary : cs.onSurface;
    final radius = BorderRadius.only(
      topLeft: const Radius.circular(12),
      topRight: const Radius.circular(12),
      bottomLeft: Radius.circular(mine || !showAvatar ? 12 : 4),
      bottomRight: Radius.circular(mine && showAvatar ? 4 : 12),
    );
    final threadCount = int.tryParse('${m['thread_reply_count'] ?? ''}') ?? 0;
    final state = m['_state']?.toString();
    final origin = WebSessionScreen.webOrigin(context.read<AppConfig>().apiBaseUrl);
    final internal = deleted ? const <({String roomId, String? messageId, String? threadRootId})>[] : chatInternalLinks(body, origin);
    final parsed = deleted ? const <Map<String, dynamic>>[] : chatParseBlocks(m['blocks'] ?? (m['metadata'] is Map ? (m['metadata'] as Map)['blocks'] : null), userNames: userNames);
    // Slack sends the same words as text and as rich_text blocks: show the blocks only.
    final dup = body.trim().isNotEmpty && chatBodyDuplicatesRichText(body, parsed);
    final showBody = body.trim().isNotEmpty && !dup;
    // Edited after the blocks were set: the body is the current text, the rich_text is stale.
    final blocks = edited && !dup ? [for (final b in parsed) if (b['type'] != 'rich_text') b] : parsed;

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.76),
      padding: onlyMedia ? EdgeInsets.zero : const EdgeInsets.fromLTRB(12, 8, 12, 6),
      decoration: BoxDecoration(color: bg, borderRadius: radius, border: border),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (fwd != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(NxI.forward, size: 13, color: fg.withValues(alpha: 0.75)),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(tr('ส่งต่อจาก ${fwd['user_name'] ?? 'ผู้ใช้'}'), key: const ValueKey('chat-forwarded'), style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: fg.withValues(alpha: 0.75))),
                ),
              ]),
            ),
          if (m['reply_to_id'] != null && reply != null)
            ChatReplyQuote(reply: reply, onBubble: mine, onTap: onJumpTo == null ? null : () => onJumpTo!('${reply['id'] ?? m['reply_to_id']}')),
          if (deleted)
            Text(tr('ข้อความนี้ถูกลบแล้ว'), style: theme.textTheme.bodyMedium?.copyWith(color: fg.withValues(alpha: 0.7), fontStyle: FontStyle.italic))
          else if (showBody)
            NxHtmlView(
              html: chatPrettyRoomLinks(_mentionsToHtml(chatMarkdownToHtml(body)), chatRoomNameCache),
              selectable: false,
              style: theme.textTheme.bodyMedium?.copyWith(color: fg),
              onOpenUrl: onOpenUrl,
            ),
          if (blocks.isNotEmpty) ChatBlocks(blocks: blocks, fg: fg, onOpenUrl: onOpenUrl),
          if (atts.isNotEmpty) ChatAttachments(attachments: atts, mine: mine && !onlyMedia),
          if (internal.isNotEmpty)
            ChatMessageLinkCard(link: internal.first, mine: mine, onOpen: onOpenUrl == null ? null : () => onOpenUrl!(chatPermalink(origin, internal.first.roomId, internal.first.messageId!, threadRootId: internal.first.threadRootId)))
          else if (link != null && parseChatLink(link) == null)
            ChatLinkPreview(url: link, mine: mine),
          if (!onlyMedia && state == null)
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
            child: Text(chatSenderName(m), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
          ),
        GestureDetector(
          onLongPress: state != null
              ? null
              : () {
                  HapticFeedback.mediumImpact();
                  onLongPress();
                },
          onTap: state == chatOutboxFailed ? onRetry : null,
          child: Opacity(opacity: state == chatOutboxSending || state == chatOutboxQueued ? 0.65 : 1, child: bubble),
        ),
        if (state != null) _pendingLine(context, state),
        if (reactions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Wrap(spacing: 4, runSpacing: 4, children: [
              for (final r in reactions)
                InkWell(
                  key: ValueKey('chat-reaction-${m['id']}-${r['emoji']}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: onReact == null ? null : () => onReact!(r['emoji'].toString()),
                  onLongPress: onShowReactors == null ? null : () => onShowReactors!(r['emoji'].toString()),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: r['me'] == true ? cs.primaryContainer : cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: r['me'] == true ? cs.primary : cs.outlineVariant),
                    ),
                    child: Text('${r['emoji']} ${r['count'] ?? 1}', style: theme.textTheme.labelSmall),
                  ),
                ),
            ]),
          ),
        if (threadCount > 0 && !inThread)
          TextButton.icon(
            key: ValueKey('chat-thread-open-${m['id']}'),
            // Compact look, full 48 pt touch area.
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.standard,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(48, 36),
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            onPressed: onOpenThread,
            icon: const Icon(NxI.thread, size: 15),
            label: Text(tr('$threadCount การตอบกลับ')),
          ),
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
              child: showAvatar ? NxAvatar(label: chatSenderName(m), size: 30) : null,
            ),
          Flexible(child: content),
        ],
      ),
    );
    if (onReply == null || deleted || state != null) return row;
    return _SwipeToReply(onReply: onReply!, child: row);
  }

  Widget _pendingLine(BuildContext context, String state) {
    final cs = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelSmall;
    if (state == chatOutboxFailed) {
      return Padding(
        key: ValueKey('chat-failed-${message['id']}'),
        padding: const EdgeInsets.only(top: 2),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(NxI.warningCircle, size: 14, color: cs.error),
          const SizedBox(width: 4),
          Flexible(child: Text(tr('ส่งไม่สำเร็จ'), style: style?.copyWith(color: cs.error))),
          TextButton(
            key: ValueKey('chat-retry-${message['id']}'),
            style: TextButton.styleFrom(visualDensity: VisualDensity.standard, minimumSize: const Size(48, 36), tapTargetSize: MaterialTapTargetSize.padded, textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 14)),
            onPressed: onRetry,
            child: Text(tr('ลองใหม่')),
          ),
          TextButton(
            key: ValueKey('chat-discard-${message['id']}'),
            style: TextButton.styleFrom(visualDensity: VisualDensity.standard, minimumSize: const Size(48, 36), tapTargetSize: MaterialTapTargetSize.padded, textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 14), foregroundColor: cs.error),
            onPressed: onDiscard,
            child: Text(tr('ลบ')),
          ),
        ]),
      );
    }
    return Padding(
      key: ValueKey('chat-pending-${message['id']}'),
      padding: const EdgeInsets.only(top: 2, right: 2),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(state == chatOutboxQueued ? NxI.cloud : NxI.clock, size: 12, color: cs.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(tr(state == chatOutboxQueued ? 'รอส่งเมื่อออนไลน์' : 'กำลังส่ง…'), style: style?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    );
  }

  /// `@[12:Name]` → bold @Name.
  static String _mentionsToHtml(String body) =>
      body.replaceAllMapped(RegExp(r'@\[(\d+):((?:[^\[\]]|\[[^\[\]]*\])+)\]'), (m) => '<b>@${m[2]}</b>');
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

/// A message link to this workspace: shows the linked message (sender + text) instead of the URL.
class ChatMessageLinkCard extends StatefulWidget {
  const ChatMessageLinkCard({super.key, required this.link, required this.mine, this.onOpen});
  final ({String roomId, String? messageId, String? threadRootId}) link;
  final bool mine;
  final VoidCallback? onOpen;

  static final Map<String, Future<Map<String, dynamic>>> _cache = {};

  @override
  State<ChatMessageLinkCard> createState() => _ChatMessageLinkCardState();
}

class _ChatMessageLinkCardState extends State<ChatMessageLinkCard> {
  late final Future<Map<String, dynamic>> _msg = ChatMessageLinkCard._cache.putIfAbsent(
    '${widget.link.roomId}:${widget.link.messageId}',
    () => context.read<AppConfig>().apiClient.getChatMessage(widget.link.roomId, widget.link.messageId!).catchError((Object _) => <String, dynamic>{}),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = widget.mine ? cs.onPrimary : cs.onSurface;
    return FutureBuilder<Map<String, dynamic>>(
      future: _msg,
      builder: (context, snap) {
        final m = snap.data;
        if (m == null || m.isEmpty) return const SizedBox.shrink();
        final room = chatRoomNameCache[widget.link.roomId];
        return GestureDetector(
          onTap: widget.onOpen,
          child: Container(
            key: ValueKey('chat-link-card-${widget.link.messageId}'),
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            decoration: BoxDecoration(
              color: fg.withValues(alpha: 0.08),
              border: Border(left: BorderSide(color: widget.mine ? cs.onPrimary : cs.primary, width: 3)),
              borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(chatSenderName(m), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
              Text(chatPlainText(m['body']?.toString()), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: fg.withValues(alpha: 0.9))),
              if (room != null) Text('#$room', style: TextStyle(fontSize: 11, color: fg.withValues(alpha: 0.65))),
            ]),
          ),
        );
      },
    );
  }
}

/// Block Kit content of an integration message (header, sections, fields, context, images, buttons).
class ChatBlocks extends StatelessWidget {
  const ChatBlocks({super.key, required this.blocks, required this.fg, this.onOpenUrl});
  final List<Map<String, dynamic>> blocks;
  final Color fg;
  final Future<void> Function(String url)? onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyMedium?.copyWith(color: fg);
    Widget md(String text, {TextStyle? style}) => NxHtmlView(html: chatMarkdownToHtml(text), selectable: false, style: style ?? body, onOpenUrl: onOpenUrl);
    Widget button(Map b) => Padding(
          padding: const EdgeInsets.only(right: 6, top: 4),
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: fg, side: BorderSide(color: fg.withValues(alpha: 0.4)), visualDensity: VisualDensity.compact),
            onPressed: onOpenUrl == null ? null : () => onOpenUrl!('${b['url']}'),
            child: Text('${b['text']}'),
          ),
        );
    return Column(key: const ValueKey('chat-blocks'), crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      for (final b in blocks)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: switch (b['type']) {
            'header' => Text('${b['text']}', style: theme.textTheme.titleSmall?.copyWith(color: fg, fontWeight: FontWeight.w700)),
            'divider' => Divider(height: 8, color: fg.withValues(alpha: 0.25)),
            'context' => md('${b['text']}', style: theme.textTheme.labelSmall?.copyWith(color: fg.withValues(alpha: 0.75))),
            'image' => ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network('${b['url']}', fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink())),
            'actions' => Wrap(children: [for (final x in (b['buttons'] as List).whereType<Map>()) button(x)]),
            'rich_text' => ChatRichTextView(paragraphs: (b['paragraphs'] as List).cast<ChatRichParagraph>(), fg: fg, onOpenUrl: onOpenUrl),
            _ => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                if ('${b['text'] ?? ''}'.isNotEmpty) md('${b['text']}'),
                if (b['fields'] is List)
                  Wrap(spacing: 12, runSpacing: 4, children: [for (final f in b['fields'] as List) SizedBox(width: 140, child: md('$f'))]),
                if (b['button'] is Map) button(b['button'] as Map),
              ]),
          },
        ),
    ]);
  }
}

/// A Block Kit rich_text block: styled text, links, mention chips, lists, quotes and code.
class ChatRichTextView extends StatefulWidget {
  const ChatRichTextView({super.key, required this.paragraphs, required this.fg, this.onOpenUrl});
  final List<ChatRichParagraph> paragraphs;
  final Color fg;
  final Future<void> Function(String url)? onOpenUrl;

  @override
  State<ChatRichTextView> createState() => _ChatRichTextViewState();
}

class _ChatRichTextViewState extends State<ChatRichTextView> {
  // One recognizer per link URL, kept across rebuilds: a rebuild between pointer down and up
  // (typing, scroll checks) must not dispose the recognizer that is tracking the tap.
  final Map<String, TapGestureRecognizer> _taps = {};

  @override
  void didUpdateWidget(covariant ChatRichTextView old) {
    super.didUpdateWidget(old);
    final urls = {for (final p in widget.paragraphs) for (final r in p.runs) if (r.url != null) r.url!};
    _taps.removeWhere((url, t) {
      if (urls.contains(url)) return false;
      t.dispose();
      return true;
    });
  }

  @override
  void dispose() {
    for (final t in _taps.values) {
      t.dispose();
    }
    _taps.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fg = widget.fg;
    // On my own (accent) bubble the text colour is onPrimary: links and chips follow it.
    final onAccent = fg == cs.onPrimary;
    final accent = onAccent ? fg : cs.primary;
    final base = theme.textTheme.bodyMedium?.copyWith(color: fg) ?? TextStyle(color: fg);

    InlineSpan span(ChatRichRun r) {
      var st = base.copyWith(
        fontWeight: r.bold ? FontWeight.w700 : null,
        fontStyle: r.italic ? FontStyle.italic : null,
        decoration: r.strike ? TextDecoration.lineThrough : null,
      );
      if (r.code) st = st.copyWith(fontFamily: 'monospace', fontSize: (base.fontSize ?? 15) - 1.5, backgroundColor: fg.withValues(alpha: 0.10));
      if (r.mention) st = st.copyWith(color: accent, fontWeight: FontWeight.w600, backgroundColor: accent.withValues(alpha: onAccent ? 0.18 : 0.10));
      TapGestureRecognizer? tap;
      if (r.url != null) {
        st = st.copyWith(color: accent, decoration: TextDecoration.underline, decorationColor: accent.withValues(alpha: 0.6));
        if (widget.onOpenUrl != null) {
          final url = r.url!;
          tap = _taps.putIfAbsent(url, TapGestureRecognizer.new)..onTap = () => widget.onOpenUrl!(url);
        }
      }
      return TextSpan(text: r.text, style: st, recognizer: tap);
    }

    Widget rich(List<ChatRichRun> runs) => Text.rich(TextSpan(children: [for (final r in runs) span(r)]));

    return Column(key: const ValueKey('chat-rich-text'), crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      for (final p in widget.paragraphs)
        switch (p.kind) {
          'item' => Padding(
              padding: EdgeInsets.only(left: 4.0 + p.indent * 16, bottom: 2),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: p.marker != null && p.marker!.length > 2 ? 28 : 20, child: Text(p.marker ?? '•', style: base)),
                Flexible(child: rich(p.runs)),
              ]),
            ),
          'quote' => Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.only(left: 10),
              decoration: BoxDecoration(border: Border(left: BorderSide(color: fg.withValues(alpha: 0.35), width: 3))),
              child: rich(p.runs),
            ),
          'pre' => Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.all(10),
              width: double.infinity,
              decoration: BoxDecoration(
                color: fg.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: fg.withValues(alpha: 0.12)),
              ),
              child: Text(p.text, style: base.copyWith(fontFamily: 'monospace', fontSize: (base.fontSize ?? 15) - 1.5, height: 1.4)),
            ),
          _ => Padding(padding: const EdgeInsets.only(bottom: 2), child: rich(p.runs)),
        },
    ]);
  }
}
