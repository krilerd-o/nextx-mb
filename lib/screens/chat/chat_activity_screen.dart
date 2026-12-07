import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/html_display.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_cached_future.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import 'chat_room_screen.dart';
import 'home/chat_list_widgets.dart';

typedef ChatOpenRoom = void Function(BuildContext context, Map<String, dynamic> room, String? focusMessageId);

void chatOpenRoomDefault(BuildContext context, Map<String, dynamic> room, String? focus) =>
    nxPush<void>(context, ChatRoomScreen(room: room, focusMessageId: focus));

/// Name of the person in a feed item (`sender` / `actor` from the server).
String chatFeedName(Map? person) {
  if (person == null) return '';
  return '${person['name'] ?? [person['first_name'], person['last_name']].where((e) => e != null).join(' ')}'.trim();
}

/// "@ กล่าวถึงฉัน & รีแอคชัน" — mentions, replies in my threads, reactions
/// on my messages, newest first (`GET /api/chat/activity`).
class ChatActivityScreen extends StatefulWidget {
  const ChatActivityScreen({super.key, this.onOpenRoom, this.title = 'กล่าวถึงฉัน & รีแอคชัน', this.embedded = false});
  final ChatOpenRoom? onOpenRoom;
  final String title;

  /// Inside another page (Camp tab): no own header.
  final bool embedded;

  @override
  State<ChatActivityScreen> createState() => _ChatActivityScreenState();
}

class _ChatActivityScreenState extends State<ChatActivityScreen> {
  String _type = 'all';
  var _rev = 0;

  static const _types = {'all': 'ทั้งหมด', 'mention': '@กล่าวถึง', 'thread_reply': 'เธรด', 'reaction': 'รีแอคชัน'};

  Widget _row(Map<String, dynamic> it) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final msg = it['message'] is Map ? Map<String, dynamic>.from(it['message'] as Map) : <String, dynamic>{};
    final room = it['room'] is Map ? Map<String, dynamic>.from(it['room'] as Map) : <String, dynamic>{'id': msg['room_id']};
    final type = '${it['type']}';
    final who = type == 'reaction' ? chatFeedName(it['actor'] as Map?) : chatFeedName(msg['sender'] as Map?);
    final roomName = chatRoomTitle(room);
    final what = switch (type) {
      'mention' => 'กล่าวถึงคุณใน $roomName',
      'thread_reply' => 'ตอบในเธรดใน $roomName',
      'reaction' => 'รีแอค ${it['emoji'] ?? ''} ข้อความของคุณใน $roomName',
      _ => roomName,
    };
    final icon = switch (type) { 'mention' => NxI.at, 'thread_reply' => NxI.thread, _ => NxI.smiley };
    final color = switch (type) { 'mention' => cs.error, 'thread_reply' => cs.primary, _ => Colors.amber.shade700 };
    final body = stripHtmlPreview(chatPlainText(msg['body']?.toString()), maxLen: 140);
    return InkWell(
      key: ValueKey('chat-activity-$type-${msg['id']}-${it['emoji'] ?? ''}'),
      borderRadius: BorderRadius.circular(14),
      onTap: () => (widget.onOpenRoom ?? chatOpenRoomDefault)(context, room, msg['id']?.toString()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Stack(clipBehavior: Clip.none, children: [
            NxAvatar(label: who.isEmpty ? '?' : who, size: 42, imageUrl: (type == 'reaction' ? it['actor'] : msg['sender']) is Map ? ((type == 'reaction' ? it['actor'] : msg['sender']) as Map)['avatar']?.toString() : null),
            Positioned(
              right: -4,
              bottom: -4,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)),
                child: Icon(icon, size: 11, color: Colors.white),
              ),
            ),
          ]),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: who.isEmpty ? tr('มีคน') : who, style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(text: ' ${tr(what)}'),
                ]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
              if (body.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(10)),
                  child: Text(body, maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                ),
              const SizedBox(height: 4),
              Text(tr(chatRoomTime(it['at'] ?? msg['created_at'])), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final api = context.read<AppConfig>().apiClient;
    final chips = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: SizedBox(
        height: 38,
        child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          for (final e in _types.entries)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('chat-activity-type-${e.key}'),
                label: Text(tr(e.value)),
                selected: _type == e.key,
                showCheckmark: false,
                selectedColor: cs.primary,
                labelStyle: TextStyle(color: _type == e.key ? cs.onPrimary : null),
                onSelected: (_) => setState(() => _type = e.key),
              ),
            ),
        ])),
      ),
    );
    final body = NxCachedFuture<List<Map<String, dynamic>>>(
      revision: _rev,
      load: () => api.getChatActivity(limit: 60),
      isEmpty: (l) => l.isEmpty,
      empty: const _FeedEmpty(icon: NxI.at, text: 'ยังไม่มีใครกล่าวถึงหรือรีแอคข้อความของคุณ'),
      builder: (context, list) {
        final shown = _type == 'all' ? list : [for (final it in list) if (it['type'] == _type) it];
        return RefreshIndicator(
          onRefresh: () async => setState(() => _rev++),
          child: ListView(
            key: const ValueKey('chat-activity-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(6, 0, 6, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              if (widget.embedded) chips,
              if (shown.isEmpty) const _FeedEmpty(icon: NxI.funnel, text: 'ไม่มีรายการในหมวดนี้'),
              for (final it in shown) _row(it),
            ],
          ),
        );
      },
    );
    if (widget.embedded) return body;
    return NxScrollScaffold(header: NxAppHeader(title: widget.title), headerBottom: chips, headerBottomHeight: 50, body: body);
  }
}

class _FeedEmpty extends StatelessWidget {
  const _FeedEmpty({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(40),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 40, color: cs.onSurfaceVariant),
        const SizedBox(height: 10),
        Text(tr(text), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
      ]),
    );
  }
}

/// Section label reused by feeds.
typedef ChatFeedSection = ChatSectionLabel;
