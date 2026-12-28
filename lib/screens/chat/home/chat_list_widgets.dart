import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_config.dart';
import '../../camp/camp_room_icons.dart';

import '../../../core/chat_format.dart';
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
      face = NxAvatar(label: title, size: size, imageUrl: nxPhotoOf(peer, id: peerId));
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
