import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_config.dart';
import '../../camp/camp_room_icons.dart';

import '../../../core/chat_format.dart';
import '../../../core/chat_list_filter.dart';
import '../../../core/i18n.dart';
import '../../../services/chat_presence.dart';
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_icons.dart';

/// Search box that always stays on screen (it lives in the header, never in
/// the list), so the keyboard is not closed by list rebuilds.
class ChatSearchPill extends StatelessWidget {
  const ChatSearchPill({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.onChanged,
    this.onSubmitted,
    this.trailing,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, v, _) => TextField(
                key: const ValueKey('chat-search-input'),
                controller: controller,
                focusNode: focusNode,
                onChanged: onChanged,
                onSubmitted: onSubmitted,
                textInputAction: TextInputAction.search,
                style: Theme.of(context).textTheme.bodyMedium,
                decoration: InputDecoration(
                  hintText: tr(hint),
                  isDense: true,
                  filled: true,
                  fillColor: cs.surfaceContainerHigh,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  prefixIcon: Icon(NxI.magnifyingGlass, size: 20, color: cs.onSurfaceVariant),
                  suffixIcon: v.text.isEmpty
                      ? null
                      : IconButton(
                          key: const ValueKey('chat-search-clear'),
                          tooltip: tr('ล้าง'),
                          icon: const Icon(NxI.xCircle, size: 18),
                          onPressed: () {
                            controller.clear();
                            onChanged('');
                          },
                        ),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide(color: cs.primary, width: 1.4),
                  ),
                ),
              ),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

/// Round icon button with an optional count badge (filter / sort).
class ChatBadgeIconButton extends StatelessWidget {
  const ChatBadgeIconButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.count = 0});
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        IconButton.filledTonal(
          tooltip: tr(tooltip),
          style: IconButton.styleFrom(backgroundColor: count > 0 ? cs.primaryContainer : cs.surfaceContainerHigh, fixedSize: const Size(44, 44)),
          icon: Icon(icon, size: 20, color: count > 0 ? cs.onPrimaryContainer : cs.onSurfaceVariant),
          onPressed: onPressed,
        ),
        if (count > 0)
          Positioned(
            right: 0,
            top: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(8)),
              child: Text(
                '$count',
                style: TextStyle(color: cs.onPrimary, fontSize: 10, fontWeight: FontWeight.w700),
              ),
            ),
          ),
      ],
    );
  }
}

/// One-tap filter chips: ทั้งหมด · ยังไม่อ่าน (n) · @ถึงฉัน (n) · ส่วนตัว · กลุ่ม · ติดดาว · ปิดเสียง.
class ChatFilterChipRow extends StatelessWidget {
  const ChatFilterChipRow({super.key, required this.query, required this.onChanged, this.counts = const {}, this.available = ChatFilter.values});
  final ChatListQuery query;
  final ValueChanged<ChatListQuery> onChanged;
  final Map<ChatFilter, int> counts;
  final List<ChatFilter> available;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return SizedBox(
      height: 36,
      // Few chips: build them all (a lazy list drops the ones scrolled away).
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < available.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Builder(
                builder: (context) {
                  final f = available[i];
                  final on = f == ChatFilter.all ? query.filters.isEmpty : query.filters.contains(f);
                  final n = counts[f] ?? 0;
                  final icon = switch (f) {
                    ChatFilter.mentions => NxI.at,
                    ChatFilter.starred => NxI.star,
                    ChatFilter.muted => NxI.bellSlash,
                    _ => null,
                  };
                  return Material(
                    key: ValueKey('chat-filter-${f.name}'),
                    color: on ? cs.primary : cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => onChanged(query.toggle(f)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 13),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (icon != null) ...[Icon(icon, size: 15, color: on ? cs.onPrimary : cs.onSurfaceVariant), const SizedBox(width: 5)],
                            Text(
                              tr(chatFilterLabels[f]!),
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: on ? cs.onPrimary : cs.onSurface,
                                fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                            if (n > 0) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: on ? cs.onPrimary.withValues(alpha: 0.22) : (f == ChatFilter.mentions ? cs.error : cs.primary),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Text(
                                  n > 99 ? '99+' : '$n',
                                  style: TextStyle(color: on ? cs.onPrimary : Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Avatar with a green dot when the person is online (DMs), or the room's
/// emoji / colour with a small group badge.
class ChatRoomAvatar extends StatelessWidget {
  const ChatRoomAvatar({super.key, required this.room, this.size = 50});
  final Map<String, dynamic> room;
  final double size;

  static Color? parseColor(String? hex) {
    final h = (hex ?? '').replaceFirst('#', '').trim();
    if (h.length != 6) return null;
    final v = int.tryParse(h, radix: 16);
    return v == null ? null : Color(0xFF000000 | v);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dm = chatRoomIsDm(room);
    final title = chatRoomTitle(room);
    final emoji = room['icon_emoji']?.toString() ?? '';
    final peer = room['peer'] is Map ? room['peer'] as Map : null;
    final peerId = (peer?['id'] ?? room['peer_user_id'])?.toString();
    final color = parseColor(room['room_color']?.toString());
    final Widget face;
    final custom = !dm && '${room['icon_type'] ?? ''}'.isNotEmpty
        ? campRoomCustomIcon(room, size: size * 0.52, resolveUrl: context.read<AppConfig>().apiClient.absoluteUrl, color: color ?? cs.primary)
        : null;
    if (custom != null) {
      face = Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: (color ?? cs.primary).withValues(alpha: 0.16), borderRadius: BorderRadius.circular(size * 0.3)),
        child: room['icon_type'] == 'image'
            ? campRoomCustomIcon(room, size: size, resolveUrl: context.read<AppConfig>().apiClient.absoluteUrl)
            : custom,
      );
    } else if (dm || emoji.isEmpty) {
      face = NxAvatar(label: title, size: size, imageUrl: peer?['avatar']?.toString());
    } else {
      face = Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: (color ?? cs.primary).withValues(alpha: 0.16), borderRadius: BorderRadius.circular(size * 0.3)),
        child: Text(emoji, style: TextStyle(fontSize: size * 0.44)),
      );
    }
    return ListenableBuilder(
      listenable: ChatPresence.instance,
      builder: (context, child) {
        final online = dm && ChatPresence.instance.isOnline(peerId);
        final away = dm && !online && ChatPresence.instance.of(peerId)?['status'] == 'away';
        return Stack(
          clipBehavior: Clip.none,
          children: [
            child!,
            if (online || away)
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  key: ValueKey('chat-presence-${room['id']}'),
                  width: size * 0.28,
                  height: size * 0.28,
                  decoration: BoxDecoration(
                    color: online ? const Color(0xFF22C55E) : const Color(0xFFF59E0B),
                    shape: BoxShape.circle,
                    border: Border.all(color: cs.surface, width: 2.5),
                  ),
                ),
              ),
            if (!dm && emoji.isEmpty)
              Positioned(
                right: -2,
                bottom: -2,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(color: cs.surface, shape: BoxShape.circle),
                  child: Icon(NxI.users, size: 12, color: cs.onSurfaceVariant),
                ),
              ),
          ],
        );
      },
      child: face,
    );
  }
}

/// One row of the chat list: avatar (+ online dot), name, last message with
/// sender, time, @ and unread badges. Swipe right = star, left = mute.
class ChatRoomTile extends StatelessWidget {
  const ChatRoomTile({
    super.key,
    required this.room,
    required this.me,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
    this.mentions = 0,
    this.typing,
    this.onStar,
    this.onMute,
  });
  final Map<String, dynamic> room;
  final String? me;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final int mentions;

  /// "กำลังพิมพ์…" preview when someone types in this room.
  final String? typing;
  final VoidCallback? onStar;
  final VoidCallback? onMute;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final title = chatRoomIsSelfDm(room) ? '${chatRoomTitle(room)} ${tr('(คุณ)')}' : chatRoomTitle(room);
    final unread = chatUnread(room);
    final muted = room['muted'] == true;
    final starred = room['starred'] == true;
    final preview = chatRoomPreview(room, me);
    final time = chatRoomTime(room['last_message_at'] ?? room['created_at']);
    final dm = chatRoomIsDm(room);
    final last = room['last_message'] is Map ? room['last_message'] as Map : null;
    final missedCall = last?['kind'] == 'call' && preview.contains('ไม่ได้รับ');
    final bold = unread > 0 && !muted;
    final hash = !dm && (room['use_hash_prefix'] == 1 || room['use_hash_prefix'] == true) && room['visibility'] == 'public';
    final peerStatus = dm ? ChatPresence.instance.label((room['peer'] is Map ? (room['peer'] as Map)['id'] : room['peer_user_id'])?.toString()) : null;

    final row = Material(
      color: selected ? cs.primary.withValues(alpha: 0.1) : Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              ChatRoomAvatar(room: room, size: 52),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (hash) Text('# ', style: theme.textTheme.titleSmall?.copyWith(color: cs.onSurfaceVariant)),
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(fontWeight: bold ? FontWeight.w800 : FontWeight.w600),
                          ),
                        ),
                        if (starred)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Icon(NxI.starFill, size: 13, color: Colors.amber.shade600),
                          ),
                        if (muted)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Icon(NxI.bellSlash, size: 13, color: cs.onSurfaceVariant),
                          ),
                        const Spacer(),
                        const SizedBox(width: 6),
                        Text(
                          tr(time),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: bold ? cs.primary : cs.onSurfaceVariant,
                            fontWeight: bold ? FontWeight.w700 : null,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: typing != null
                              ? Text(
                                  typing!,
                                  key: ValueKey('chat-typing-${room['id']}'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(color: cs.primary, fontStyle: FontStyle.italic),
                                )
                              : Text(
                                  tr(preview.isEmpty ? (peerStatus ?? (dm ? 'เริ่มแชทได้เลย' : '${room['member_count'] ?? ''} สมาชิก')) : preview),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: missedCall ? cs.error : (bold ? cs.onSurface : cs.onSurfaceVariant),
                                    fontWeight: bold ? FontWeight.w600 : null,
                                  ),
                                ),
                        ),
                        if (mentions > 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            key: ValueKey('chat-mention-badge-${room['id']}'),
                            width: 20,
                            height: 20,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: cs.error, shape: BoxShape.circle),
                            child: const Text(
                              '@',
                              style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800, height: 1),
                            ),
                          ),
                        ],
                        if (unread > 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            key: ValueKey('chat-unread-${room['id']}'),
                            constraints: const BoxConstraints(minWidth: 20),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: muted ? cs.outline : cs.primary, borderRadius: BorderRadius.circular(10)),
                            child: Text(
                              unread > 99 ? '99+' : '$unread',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: cs.onPrimary, fontSize: 11, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (onStar == null && onMute == null) return row;
    Widget bg(Color c, IconData icon, String label, Alignment a) => Container(
      alignment: a,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(16)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 22),
          const SizedBox(height: 2),
          Text(
            tr(label),
            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
    return Dismissible(
      key: ValueKey('chat-swipe-${room['id']}'),
      direction: DismissDirection.horizontal,
      dismissThresholds: const {DismissDirection.startToEnd: 0.28, DismissDirection.endToStart: 0.28},
      background: bg(Colors.amber.shade700, starred ? NxI.star : NxI.starFill, starred ? 'เลิกติดดาว' : 'ติดดาว', Alignment.centerLeft),
      secondaryBackground: bg(cs.secondary, muted ? NxI.bell : NxI.bellSlash, muted ? 'เปิดเสียง' : 'ปิดเสียง', Alignment.centerRight),
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.startToEnd) {
          onStar?.call();
        } else {
          onMute?.call();
        }
        return false; // the row stays; the action shows on it
      },
      child: row,
    );
  }
}

/// Small grey section title ("ติดดาว", "แชททั้งหมด").
class ChatSectionLabel extends StatelessWidget {
  const ChatSectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 14, 8, 4),
      child: Row(
        children: [
          Text(
            tr(text),
            style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700, letterSpacing: 0.2),
          ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}
