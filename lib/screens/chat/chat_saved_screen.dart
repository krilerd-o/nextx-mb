import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/html_display.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart' show ApiClient, formatApiError;
import '../../widgets/nx_app_header.dart';
import 'home/chat_list_widgets.dart' show ChatRoomAvatar;
import '../../widgets/nx_cached_future.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import 'chat_activity_screen.dart';

/// Messages I saved for later (`GET /api/chat/saved`) like the web "ไว้ทีหลัง":
/// tabs กำลังดำเนินการ / เสร็จแล้ว, tick to move to done (`PATCH`), swipe to remove.
class ChatSavedScreen extends StatefulWidget {
  const ChatSavedScreen({super.key, this.onOpenRoom, this.rooms = const [], this.embedded = false});
  final ChatOpenRoom? onOpenRoom;

  /// Known rooms, for names.
  final List<Map<String, dynamic>> rooms;
  final bool embedded;

  @override
  State<ChatSavedScreen> createState() => _ChatSavedScreenState();
}

class _ChatSavedScreenState extends State<ChatSavedScreen> {
  var _rev = 0;
  final Set<String> _removed = {};
  var _done = false;

  Future<void> _setDone(ApiClient api, String id, bool done) async {
    setState(() => _removed.add(id));
    final messenger = ScaffoldMessenger.of(context);
    try {
      await api.setSavedChatCompleted(id, done);
      messenger.showSnackBar(SnackBar(
        content: Text(tr(done ? 'ย้ายไป “เสร็จแล้ว”' : 'ย้ายกลับ')),
        action: SnackBarAction(
          label: tr('เลิกทำ'),
          onPressed: () async {
            await api.setSavedChatCompleted(id, !done).catchError((Object _) {});
            if (mounted) setState(() => _removed.remove(id));
          },
        ),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _removed.remove(id));
      messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  Map<String, dynamic> _room(dynamic id) {
    for (final r in widget.rooms) {
      if ('${r['id']}' == '$id') return r;
    }
    return {'id': id, 'name': 'แชท'};
  }

  @override
  Widget build(BuildContext context) {
    final api = context.read<AppConfig>().apiClient;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final body = NxCachedFuture<List<Map<String, dynamic>>>(
      key: ValueKey('chat-saved-${_done ? 'done' : 'open'}'),
      revision: _rev,
      load: () => api.getSavedChatMessages(limit: 100, state: _done ? 'completed' : 'open'),
      isEmpty: (l) => l.isEmpty,
      empty: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(NxI.bookmark, size: 40, color: cs.onSurfaceVariant),
          const SizedBox(height: 10),
          Text(tr(_done ? 'ยังไม่มีรายการที่ทำเสร็จ' : 'ยังไม่มีข้อความที่บันทึกไว้\nกดค้างที่ข้อความ แล้วเลือก "บันทึก"'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
        ]),
      ),
      builder: (context, list) {
        final shown = [for (final it in list) if (!_removed.contains('${it['message_id'] ?? (it['message'] as Map?)?['id']}')) it];
        return RefreshIndicator(
          onRefresh: () async => setState(() => _rev++),
          child: ListView(
            key: const ValueKey('chat-saved-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(8, 4, 8, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              for (final it in shown)
                Builder(builder: (context) {
                  final m = it['message'] is Map ? Map<String, dynamic>.from(it['message'] as Map) : <String, dynamic>{};
                  final id = '${it['message_id'] ?? m['id']}';
                  final room = _room(m['room_id']);
                  final body = stripHtmlPreview(chatMrkdwnPlain(m['body']?.toString()), maxLen: 200);
                  return Dismissible(
                    key: ValueKey('chat-saved-$id'),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 24),
                      decoration: BoxDecoration(color: cs.error, borderRadius: BorderRadius.circular(16)),
                      child: const Icon(NxI.bookmark, color: Colors.white),
                    ),
                    onDismissed: (_) async {
                      setState(() => _removed.add(id));
                      try {
                        await api.unsaveChatMessage(id);
                      } catch (e) {
                        if (!context.mounted) return;
                        setState(() => _removed.remove(id));
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
                      }
                    },
                    child: Card(
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => (widget.onOpenRoom ?? chatOpenRoomDefault)(context, room, '${m['id']}'),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            ChatRoomAvatar(room: room, size: 36),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  Expanded(child: Text(chatRoomTitle(room), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge)),
                                  Text(tr(chatRoomTime(it['saved_at'] ?? m['created_at'])), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                                ]),
                                const SizedBox(height: 4),
                                Text(body.isEmpty ? tr('ไฟล์แนบ') : body, maxLines: 4, overflow: TextOverflow.ellipsis),
                              ]),
                            ),
                            IconButton(
                              key: ValueKey('chat-saved-done-$id'),
                              visualDensity: VisualDensity.compact,
                              tooltip: tr(_done ? 'ย้ายกลับ' : 'ทำเครื่องหมายว่าเสร็จ'),
                              onPressed: () => _setDone(api, id, !_done),
                              icon: Icon(_done ? NxI.checkCircleFill : NxI.checkCircle, size: 22, color: _done ? const Color(0xFF16A34A) : cs.onSurfaceVariant),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),
        );
      },
    );
    final tabs = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: SegmentedButton<bool>(
        key: const ValueKey('chat-saved-tabs'),
        showSelectedIcon: false,
        segments: [
          ButtonSegment(value: false, label: Text(tr('กำลังดำเนินการ'), key: const ValueKey('chat-saved-tab-open'))),
          ButtonSegment(value: true, label: Text(tr('เสร็จแล้ว'), key: const ValueKey('chat-saved-tab-done'))),
        ],
        selected: {_done},
        onSelectionChanged: (v) => setState(() {
          _done = v.first;
          _removed.clear();
        }),
      ),
    );
    final page = Column(children: [tabs, Expanded(child: body)]);
    if (widget.embedded) return page;
    return NxScrollScaffold(header: const NxAppHeader(title: 'ไว้ทีหลัง'), body: page);
  }
}
