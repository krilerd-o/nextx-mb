import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import 'chat_sheets.dart';

/// Activity: @mentions, replies in my threads, reactions to my messages and channel invites.
/// Opening it marks the feed seen (the tab badge clears on every device).
class ChatActivityScreen extends StatefulWidget {
  const ChatActivityScreen({super.key, this.rooms = const [], this.onSeen});
  final List<Map<String, dynamic>> rooms;
  final VoidCallback? onSeen;

  @override
  State<ChatActivityScreen> createState() => _ChatActivityScreenState();
}

class _ChatActivityScreenState extends State<ChatActivityScreen> {
  static const _filters = [('all', 'ทั้งหมด'), ('mention', 'กล่าวถึง'), ('thread_reply', 'เธรด'), ('reaction', 'รีแอคชัน'), ('channel_invite', 'คำเชิญ')];

  List<Map<String, dynamic>>? _items;
  String? _error;
  var _filter = 'all';
  bool _more = true;
  bool _loadingMore = false;
  final _scroll = ScrollController();

  ApiClient get _api => chatApi(context);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 300) _loadMore();
    });
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await _api.getChatActivity();
      if (!mounted) return;
      setState(() {
        _items = list;
        _error = null;
        _more = list.length >= 40;
      });
      await _api.markChatActivitySeen();
      widget.onSeen?.call();
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    }
  }

  Future<void> _loadMore() async {
    final items = _items;
    if (!_more || _loadingMore || items == null || items.isEmpty) return;
    _loadingMore = true;
    try {
      final older = await _api.getChatActivity(before: '${items.last['at']}');
      if (!mounted) return;
      setState(() {
        _items = [...items, ...older];
        _more = older.length >= 40;
      });
    } catch (_) {
      _more = false;
    } finally {
      _loadingMore = false;
    }
  }

  String _name(dynamic user) => user is Map ? '${user['name'] ?? user['first_name'] ?? ''}'.trim() : '';

  ({IconData? icon, String? emoji, String headline}) _describe(Map<String, dynamic> it, Map<String, dynamic> m) {
    final sender = _name(m['sender']);
    final actor = _name(it['actor']);
    switch (it['type']) {
      case 'reaction':
        return (icon: null, emoji: '${it['emoji'] ?? '👍'}', headline: '${actor.isEmpty ? 'มีคน' : actor} รีแอคชัน ${it['emoji'] ?? ''}');
      case 'thread_reply':
        return (icon: NxI.thread, emoji: null, headline: '${sender.isEmpty ? 'มีคน' : sender} ตอบในเธรด');
      case 'channel_invite':
        final by = _name(it['added_by']).isNotEmpty ? _name(it['added_by']) : actor;
        return (icon: NxI.userPlus, emoji: null, headline: '${by.isEmpty ? 'มีคน' : by} เพิ่มคุณเข้าแชนแนล');
      default:
        return (icon: NxI.at, emoji: null, headline: '${sender.isEmpty ? 'มีคน' : sender} กล่าวถึงคุณ');
    }
  }

  Future<void> _open(Map<String, dynamic> it) async {
    final m = it['message'] is Map ? Map<String, dynamic>.from(it['message'] as Map) : <String, dynamic>{};
    final brief = it['room'] is Map ? Map<String, dynamic>.from(it['room'] as Map) : <String, dynamic>{};
    final roomId = '${brief['id'] ?? m['room_id'] ?? it['room_id']}';
    final room = widget.rooms.firstWhere((r) => '${r['id']}' == roomId, orElse: () => {...brief, 'id': roomId});
    final root = m['thread_root_id']?.toString();
    await openChatMessage(context, roomId: roomId, room: room, messageId: m['id']?.toString(), threadRootId: root);
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final shown = items == null ? null : [for (final it in items) if (_filter == 'all' || it['type'] == _filter) it];
    return Scaffold(
      appBar: const NxAppHeader(title: 'กิจกรรม'),
      body: Column(children: [
        SizedBox(
          height: 52,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final f in _filters)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  key: ValueKey('chat-activity-filter-${f.$1}'),
                  label: Text(tr(f.$2)),
                  selected: _filter == f.$1,
                  onSelected: (_) => setState(() => _filter = f.$1),
                ),
              ),
          ]),
        ),
        Expanded(
          child: _error != null
              ? ChatEmptyState(icon: NxI.warningCircle, title: _error!, action: TextButton(onPressed: _load, child: Text(tr('ลองใหม่'))))
              : shown == null
                  ? const NxSkeletonRows(count: 7, style: NxSkelRowStyle.flat, leadingSize: 40, trailing: NxSkelTrailing.none)
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: shown.isEmpty
                          ? ListView(children: const [
                              SizedBox(height: 80),
                              ChatEmptyState(icon: NxI.bell, title: 'ยังไม่มีกิจกรรม', body: 'เมื่อมีคน @ถึงคุณ ตอบเธรด หรือรีแอคชันข้อความของคุณ จะแสดงที่นี่'),
                            ])
                          : ListView.separated(
                              controller: _scroll,
                              physics: const AlwaysScrollableScrollPhysics(),
                              itemCount: shown.length,
                              separatorBuilder: (_, _) => const Divider(height: 1, indent: 68),
                              itemBuilder: (_, i) {
                                final it = shown[i];
                                final m = it['message'] is Map ? Map<String, dynamic>.from(it['message'] as Map) : <String, dynamic>{};
                                final d = _describe(it, m);
                                return ChatMessageCard(
                                  key: ValueKey('chat-activity-$i'),
                                  message: it['type'] == 'channel_invite' && m.isEmpty ? {'body': ''} : m,
                                  headline: d.headline,
                                  leadingIcon: d.icon,
                                  leadingEmoji: d.emoji,
                                  roomName: chatRoomNameOf(it['room'], rooms: widget.rooms, roomId: m['room_id']),
                                  time: it['at'],
                                  onTap: () => _open(it),
                                );
                              },
                            ),
                    ),
        ),
      ]),
    );
  }
}
