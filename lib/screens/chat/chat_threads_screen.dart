import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import 'chat_sheets.dart';

/// Threads I am in (started, replied to or follow): unread first, tap opens the thread.
class ChatThreadsScreen extends StatefulWidget {
  const ChatThreadsScreen({super.key, this.rooms = const []});
  final List<Map<String, dynamic>> rooms;

  @override
  State<ChatThreadsScreen> createState() => _ChatThreadsScreenState();
}

class _ChatThreadsScreenState extends State<ChatThreadsScreen> {
  List<Map<String, dynamic>>? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await chatApi(context).getChatMyThreads(limit: 50);
      if (mounted) setState(() => _list = list);
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    }
  }

  Future<void> _open(Map<String, dynamic> t) async {
    final roomId = '${t['room_id']}';
    final room = <String, dynamic>{'id': roomId, if (t['room'] is Map) ...Map<String, dynamic>.from(t['room'] as Map)};
    for (final r in widget.rooms) {
      if ('${r['id']}' == roomId) room.addAll(r);
    }
    setState(() => _list = [for (final x in _list ?? const <Map<String, dynamic>>[]) identical(x, t) ? {...x, 'unread_count': 0} : x]);
    await openChatMessage(context, roomId: roomId, room: room, threadRootId: '${t['thread_root_id']}');
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Scaffold(
      appBar: const NxAppHeader(title: 'เธรด'),
      body: _error != null
          ? ChatEmptyState(icon: NxI.warningCircle, title: _error!)
          : list == null
              ? const NxSkeletonRows(count: 6, style: NxSkelRowStyle.flat, leadingSize: 40, trailing: NxSkelTrailing.none)
              : list.isEmpty
                  ? const ChatEmptyState(icon: NxI.thread, title: 'ยังไม่มีเธรด', body: 'ตอบกลับในเธรดหรือกดติดตามเธรด แล้วจะเห็นการตอบกลับใหม่ที่นี่')
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const Divider(height: 1, indent: 68),
                        itemBuilder: (_, i) {
                          final t = list[i];
                          final root = t['root_message'] is Map ? Map<String, dynamic>.from(t['root_message'] as Map) : <String, dynamic>{};
                          final last = t['last_reply'] is Map ? Map<String, dynamic>.from(t['last_reply'] as Map) : null;
                          final unread = int.tryParse('${t['unread_count'] ?? 0}') ?? 0;
                          final replies = int.tryParse('${t['reply_count'] ?? 0}') ?? 0;
                          return ChatMessageCard(
                            key: ValueKey('chat-thread-${t['room_id']}-${t['thread_root_id']}'),
                            message: root.isEmpty ? (last ?? const <String, dynamic>{}) : root,
                            roomName: chatRoomNameOf(t['room'], rooms: widget.rooms, roomId: t['room_id']),
                            leadingIcon: NxI.thread,
                            time: t['last_activity_at'],
                            unread: unread > 0,
                            trailing: Padding(
                              padding: const EdgeInsets.only(left: 6, top: 2),
                              child: unread > 0
                                  ? Badge(label: Text('$unread'))
                                  : Text(tr('$replies การตอบกลับ'), style: Theme.of(context).textTheme.labelSmall),
                            ),
                            onTap: () => _open(t),
                          );
                        },
                      ),
                    ),
    );
  }
}
