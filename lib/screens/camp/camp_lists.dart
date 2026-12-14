import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import '../chat/chat_activity_screen.dart' show chatFeedName;
import '../chat/chat_room_screen.dart';
import '../chat/room/chat_message_bubble.dart' show chatSenderName;
import '../chat/room/chat_v4.dart' show chatV4Of;
import 'camp_channel.dart';

String _ago(dynamic raw) {
  final d = DateTime.tryParse('${raw ?? ''}')?.toLocal();
  if (d == null) return '';
  final diff = DateTime.now().difference(d);
  if (diff.inMinutes < 1) return 'เมื่อสักครู่';
  if (diff.inMinutes < 60) return '${diff.inMinutes} นาที';
  if (diff.inHours < 24) return '${diff.inHours} ชม.';
  if (diff.inDays < 7) return '${diff.inDays} วัน';
  return '${d.day}/${d.month}';
}

Map<String, dynamic> _roomFor(List<Map<String, dynamic>> rooms, dynamic id) {
  for (final r in rooms) {
    if ('${r['id']}' == '$id') return r;
  }
  return {'id': id, 'name': 'แชท'};
}

/// เธรด — threads I took part in, newest activity first.
class CampThreadsScreen extends StatefulWidget {
  const CampThreadsScreen({super.key, this.rooms = const []});
  final List<Map<String, dynamic>> rooms;

  @override
  State<CampThreadsScreen> createState() => _CampThreadsScreenState();
}

class _CampThreadsScreenState extends State<CampThreadsScreen> {
  List<Map<String, dynamic>>? _list;
  String? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final l = await _api.getMyChatThreads(limit: 40);
      if (mounted) setState(() => _list = l);
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final list = _list;
    return Scaffold(
      appBar: AppBar(title: Text(tr('เธรด'))),
      body: _error != null
          ? Center(child: Text(_error!))
          : list == null
          ? const Center(child: CircularProgressIndicator())
          : list.isEmpty
          ? _Empty(icon: NxI.chatsCircle, title: 'ยังไม่มีเธรด', body: 'ตอบกลับในเธรดของข้อความ แล้วเธรดจะมารวมอยู่ที่นี่')
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: list.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (context, i) {
                  final t = list[i];
                  final root = t['root_message'] is Map ? Map<String, dynamic>.from(t['root_message'] as Map) : <String, dynamic>{};
                  final room = _roomFor(widget.rooms, t['room_id']);
                  final who = chatFeedName(root['sender'] as Map?).isNotEmpty ? chatFeedName(root['sender'] as Map?) : chatSenderName(root);
                  final replies = int.tryParse('${t['reply_count'] ?? root['reply_count'] ?? root['thread_reply_count'] ?? ''}');
                  final unread = int.tryParse('${t['unread_count'] ?? ''}') ?? 0;
                  final lastReply = t['last_reply'] is Map ? Map<String, dynamic>.from(t['last_reply'] as Map) : null;
                  final lastWho = lastReply == null ? '' : chatSenderName(lastReply);
                  return Card(
                    key: ValueKey('camp-thread-${t['thread_root_id']}'),
                    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    elevation: 0,
                    color: cs.surfaceContainerLow,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () async {
                        if (unread > 0) setState(() => _list = [for (final x in _list ?? const <Map<String, dynamic>>[]) identical(x, t) ? {...x, 'unread_count': 0} : x]);
                        await nxPush<void>(context, ChatRoomScreen(room: room, threadRoot: root, sourceUi: 'camp'));
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    campRoomLabel(room),
                                    style: theme.textTheme.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                if (unread > 0)
                                  Container(
                                    key: ValueKey('camp-thread-unread-${t['thread_root_id']}'),
                                    margin: const EdgeInsets.only(right: 6),
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                                    decoration: BoxDecoration(color: const Color(0xFF0EA5E9), borderRadius: BorderRadius.circular(99)),
                                    child: Text('$unread ${tr('ใหม่')}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                                  ),
                                Text(tr(_ago(t['last_activity_at'])), style: theme.textTheme.labelSmall?.copyWith(color: unread > 0 ? cs.primary : cs.onSurfaceVariant, fontWeight: unread > 0 ? FontWeight.w700 : null)),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (who.isNotEmpty) Text(who, style: theme.textTheme.titleSmall),
                            Text(chatPlainText('${root['body'] ?? ''}'), maxLines: 3, overflow: TextOverflow.ellipsis),
                            if (lastReply != null && '${lastReply['body'] ?? ''}'.trim().isNotEmpty)
                              Container(
                                margin: const EdgeInsets.only(top: 6),
                                padding: const EdgeInsets.only(left: 8),
                                decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.outlineVariant, width: 2))),
                                child: Text.rich(
                                  TextSpan(children: [
                                    if (lastWho.isNotEmpty) TextSpan(text: '$lastWho: ', style: const TextStyle(fontWeight: FontWeight.w700)),
                                    TextSpan(text: chatPlainText('${lastReply['body']}')),
                                  ]),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                                ),
                              ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Icon(NxI.chatsCircle, size: 14, color: cs.primary),
                                const SizedBox(width: 4),
                                Text(tr(replies != null && replies > 0 ? '$replies การตอบกลับ · เปิดเธรด' : 'เปิดเธรด'), style: theme.textTheme.labelMedium?.copyWith(color: cs.primary)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

/// ฉบับร่าง — unsent text kept by the composer, per room / thread.
class CampDraftsScreen extends StatefulWidget {
  const CampDraftsScreen({super.key, this.rooms = const []});
  final List<Map<String, dynamic>> rooms;

  /// Drafts of this business: `(key, roomId, threadId, text)`.
  static Future<List<({String key, String roomId, String? threadId, String text})>> load(String scope) async {
    final p = await SharedPreferences.getInstance();
    final prefix = 'chat_draft_${scope}_';
    final out = <({String key, String roomId, String? threadId, String text})>[];
    for (final k in p.getKeys()) {
      if (!k.startsWith(prefix)) continue;
      final text = p.getString(k)?.trim() ?? '';
      if (text.isEmpty) continue;
      final rest = k.substring(prefix.length);
      final parts = rest.split('_t');
      out.add((key: k, roomId: parts.first, threadId: parts.length > 1 ? parts[1] : null, text: text));
    }
    return out;
  }

  @override
  State<CampDraftsScreen> createState() => _CampDraftsScreenState();
}

class _CampDraftsScreenState extends State<CampDraftsScreen> {
  List<({String key, String roomId, String? threadId, String text})>? _list;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final config = context.read<AppConfig>();
    final v4 = chatV4Of(context);
    final l = await CampDraftsScreen.load(config.businessScope);
    // Drafts typed on another device (server-synced, chat_v4).
    if (v4) {
      try {
        final have = {for (final d in l) '${d.roomId}|${d.threadId ?? ''}'};
        for (final d in await config.apiClient.getChatDrafts()) {
          final room = '${d['room_id']}';
          final t = d['thread_root_id']?.toString();
          final thread = t == null || t.isEmpty || t == 'null' ? null : t;
          final text = '${d['body'] ?? ''}'.trim();
          if (text.isEmpty || have.contains('$room|${thread ?? ''}')) continue;
          l.add((key: 'srv:$room:${thread ?? ''}', roomId: room, threadId: thread, text: text));
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _list = l);
  }

  Future<void> _delete(String key) async {
    final config = context.read<AppConfig>();
    final d = _list?.where((x) => x.key == key).firstOrNull;
    if (!key.startsWith('srv:')) {
      final p = await SharedPreferences.getInstance();
      await p.remove(key);
    }
    if (d != null && mounted && chatV4Of(context)) {
      await config.apiClient.deleteChatDraft(d.roomId, threadRootId: d.threadId).catchError((Object _) {});
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final list = _list;
    final drafts = list == null
          ? const Center(child: CircularProgressIndicator())
          : list.isEmpty
          ? _Empty(icon: NxI.pencilSimple, title: 'ไม่มีฉบับร่าง', body: 'ข้อความที่พิมพ์ค้างไว้แต่ยังไม่ได้ส่ง จะเก็บไว้ที่นี่')
          : ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                for (final d in list)
                  Dismissible(
                    key: ValueKey('camp-draft-${d.key}'),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: cs.errorContainer,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      child: Icon(NxI.trash, color: cs.onErrorContainer),
                    ),
                    onDismissed: (_) => _delete(d.key),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: cs.tertiaryContainer,
                        child: Icon(NxI.pencilSimple, size: 18, color: cs.onTertiaryContainer),
                      ),
                      title: Text('${campRoomLabel(_roomFor(widget.rooms, d.roomId))}${d.threadId == null ? '' : tr(' · ในเธรด')}', style: theme.textTheme.labelLarge?.copyWith(color: cs.primary)),
                      subtitle: Text(d.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
                      onTap: () async {
                        await nxPush<void>(context, CampChannelScreen(room: _roomFor(widget.rooms, d.roomId)));
                        _load();
                      },
                    ),
                  ),
              ],
            );
    // Like the web "ฉบับร่างและที่ส่งแล้ว": drafts | sent.
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('ฉบับร่างและที่ส่งแล้ว')),
          bottom: TabBar(tabs: [
            Tab(key: const ValueKey('camp-drafts-tab'), text: tr('ฉบับร่าง')),
            Tab(key: const ValueKey('camp-sent-tab'), text: tr('ส่งแล้ว')),
          ]),
        ),
        body: TabBarView(children: [drafts, CampSentList(rooms: widget.rooms)]),
      ),
    );
  }
}

/// My recently sent messages (`GET /api/chat/sent`), newest first; tap opens the message.
class CampSentList extends StatefulWidget {
  const CampSentList({super.key, this.rooms = const []});
  final List<Map<String, dynamic>> rooms;

  @override
  State<CampSentList> createState() => _CampSentListState();
}

class _CampSentListState extends State<CampSentList> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>>? _list;
  Object? _error;
  bool _more = true, _loadingMore = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool more = false}) async {
    final api = context.read<AppConfig>().apiClient;
    if (more) {
      if (_loadingMore || !_more || _list == null || _list!.isEmpty) return;
      _loadingMore = true;
    }
    try {
      final before = more ? '${_list!.last['created_at']}' : null;
      final l = await api.getSentChatMessages(limit: 40, before: before);
      if (!mounted) return;
      setState(() {
        _error = null;
        _list = more ? [...?_list, ...l] : l;
        _more = l.length >= 40;
      });
    } catch (e) {
      if (mounted && !more) setState(() => _error = e);
    } finally {
      _loadingMore = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final list = _list;
    if (_error != null && list == null) {
      return Center(child: TextButton(onPressed: _load, child: Text(tr(formatApiError(_error!)))));
    }
    if (list == null) return const Center(child: CircularProgressIndicator());
    if (list.isEmpty) return const _Empty(icon: NxI.paperPlaneTilt, title: 'ยังไม่มีข้อความที่ส่ง', body: 'ข้อความที่คุณส่งล่าสุดจะแสดงที่นี่');
    return RefreshIndicator(
      onRefresh: _load,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.extentAfter < 300) _load(more: true);
          return false;
        },
        child: ListView.builder(
          key: const ValueKey('camp-sent-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: list.length,
          itemBuilder: (context, i) {
            final m = list[i];
            final room = _roomFor(widget.rooms, m['room_id']);
            final text = chatMrkdwnPlain('${m['body'] ?? ''}').trim();
            final files = (m['attachments'] as List?)?.length ?? 0;
            final thread = m['thread_root_id'] != null;
            return ListTile(
              key: ValueKey('camp-sent-${m['id']}'),
              leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(NxI.paperPlaneTilt, size: 18, color: cs.onPrimaryContainer)),
              title: Row(children: [
                Expanded(
                  child: Text('${campRoomLabel(room)}${thread ? tr(' · ในเธรด') : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge?.copyWith(color: cs.primary)),
                ),
                Text(tr(_ago(m['created_at'])), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              ]),
              subtitle: Text(
                text.isNotEmpty ? text : (files > 0 ? tr('ไฟล์แนบ $files ไฟล์') : ''),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
              onTap: () => nxPush<void>(context, CampChannelScreen(room: room, focusMessageId: '${m['thread_root_id'] ?? m['id']}')),
            );
          },
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title, body;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: cs.onSurfaceVariant),
            const SizedBox(height: 10),
            Text(tr(title), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              tr(body),
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
