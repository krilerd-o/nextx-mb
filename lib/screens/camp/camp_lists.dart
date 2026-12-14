import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_avatar.dart';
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

/// Thread filters (web `THREAD_FILTERS`): all / unread / the ones I started.
List<Map<String, dynamic>> campFilterThreads(List<Map<String, dynamic>> list, String filter) => switch (filter) {
  'unread' => [for (final t in list) if ((int.tryParse('${t['unread_count'] ?? ''}') ?? 0) > 0) t],
  'mine' => [for (final t in list) if (t['started_by_me'] == true) t],
  _ => list,
};

/// เธรด — threads I took part in, newest activity first (web Threads page): filters with counts,
/// room tag, "ใหม่ N", root message, participants, reply count + last reply time, the latest two
/// replies, mark read and stop following.
class CampThreadsScreen extends StatefulWidget {
  const CampThreadsScreen({super.key, this.rooms = const []});
  final List<Map<String, dynamic>> rooms;

  @override
  State<CampThreadsScreen> createState() => _CampThreadsScreenState();
}

class _CampThreadsScreenState extends State<CampThreadsScreen> {
  List<Map<String, dynamic>>? _list;
  String? _error;
  var _filter = 'all';
  Map<String, Map<String, dynamic>> _users = {};

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      _api.getUsersCached().then((u) {
        if (mounted) setState(() => _users = {for (final x in u) '${x['id']}': x});
      }).catchError((_) {});
    });
  }

  Future<void> _load() async {
    try {
      final l = await _api.getMyChatThreads(limit: 40);
      if (mounted) setState(() => _list = l);
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    }
  }

  void _patch(Map<String, dynamic> t, Map<String, dynamic>? change) => setState(() {
    _list = [
      for (final x in _list ?? const <Map<String, dynamic>>[])
        if (!identical(x, t)) x else if (change != null) {...x, ...change},
    ];
  });

  Future<void> _markRead(Map<String, dynamic> t) async {
    _patch(t, {'unread_count': 0});
    try {
      await _api.markChatThreadRead('${t['room_id']}', '${t['thread_root_id']}');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  Future<void> _unfollow(Map<String, dynamic> t) async {
    _patch(t, null);
    try {
      await _api.setChatThreadFollow('${t['room_id']}', '${t['thread_root_id']}', false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('เลิกติดตามเธรดแล้ว'))));
    } catch (e) {
      _load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  Future<void> _open(Map<String, dynamic> t, Map<String, dynamic> room, Map<String, dynamic> root) async {
    if ((int.tryParse('${t['unread_count'] ?? ''}') ?? 0) > 0) _patch(t, {'unread_count': 0});
    await nxPush<void>(context, ChatRoomScreen(room: room, threadRoot: root, sourceUi: 'camp'));
    _load();
  }

  String _name(Map<String, dynamic> m) {
    final s = chatFeedName(m['sender'] as Map?);
    if (s.isNotEmpty) return s;
    final u = _users['${m['user_id']}'];
    if (u != null) return chatFeedName(u);
    return chatSenderName(m);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final all = _list;
    final list = all == null ? null : campFilterThreads(all, _filter);
    Widget chip(String id, String label) {
      final n = all == null ? 0 : campFilterThreads(all, id).length;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          key: ValueKey('camp-threads-f-$id'),
          label: Text('${tr(label)}${n > 0 ? '  $n' : ''}'),
          selected: _filter == id,
          showCheckmark: false,
          onSelected: (_) => setState(() => _filter = id),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(tr('เธรด'))),
      body: _error != null
          ? Center(child: Text(_error!))
          : list == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                SizedBox(
                  height: 48,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                    children: [chip('all', 'ทั้งหมด'), chip('unread', 'ยังไม่อ่าน'), chip('mine', 'ที่ฉันเริ่ม')],
                  ),
                ),
                Expanded(
                  child: list.isEmpty
                      ? _Empty(
                          icon: NxI.chatsCircle,
                          title: _filter == 'unread' ? 'อ่านครบทุกเธรดแล้ว' : (_filter == 'mine' ? 'ยังไม่มีเธรดที่คุณเริ่ม' : 'ยังไม่มีเธรด'),
                          body: 'ตอบกลับในเธรดของข้อความ แล้วเธรดจะมารวมอยู่ที่นี่',
                        )
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView.separated(
                            key: const ValueKey('camp-threads-list'),
                            padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
                            itemCount: list.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 10),
                            itemBuilder: (context, i) => _card(list[i], theme, cs),
                          ),
                        ),
                ),
              ],
            ),
    );
  }

  Widget _card(Map<String, dynamic> t, ThemeData theme, ColorScheme cs) {
    final root = t['root_message'] is Map ? Map<String, dynamic>.from(t['root_message'] as Map) : <String, dynamic>{};
    final room = _roomFor(widget.rooms, t['room_id']);
    final who = _name(root);
    final replies = int.tryParse('${t['reply_count'] ?? root['reply_count'] ?? root['thread_reply_count'] ?? ''}') ?? 0;
    final unread = int.tryParse('${t['unread_count'] ?? ''}') ?? 0;
    final last = [
      for (final r in (t['last_replies'] is List ? t['last_replies'] as List : (t['last_reply'] is Map ? [t['last_reply']] : const [])))
        if (r is Map) Map<String, dynamic>.from(r),
    ];
    final people = [for (final id in (t['participant_ids'] is List ? t['participant_ids'] as List : const [])) '$id'];
    final older = replies - last.length;
    final id = '${t['thread_root_id']}';
    return Material(
      key: ValueKey('camp-thread-$id'),
      color: cs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: unread > 0 ? cs.primary.withValues(alpha: 0.45) : cs.outlineVariant.withValues(alpha: 0.7))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(t, room, root),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(99)),
                    child: Text(campRoomLabel(room), style: theme.textTheme.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
                  ),
                  if (unread > 0)
                    Container(
                      key: ValueKey('camp-thread-unread-$id'),
                      margin: const EdgeInsets.only(left: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(color: const Color(0xFFE5484D), borderRadius: BorderRadius.circular(99)),
                      child: Text('${tr('ใหม่')} $unread', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                  const Spacer(),
                  if (unread > 0)
                    IconButton(
                      key: ValueKey('camp-thread-read-$id'),
                      visualDensity: VisualDensity.compact,
                      tooltip: tr('ทำเครื่องหมายว่าอ่านแล้ว'),
                      icon: Icon(NxI.checks, size: 18, color: cs.onSurfaceVariant),
                      onPressed: () => _markRead(t),
                    ),
                  IconButton(
                    key: ValueKey('camp-thread-unfollow-$id'),
                    visualDensity: VisualDensity.compact,
                    tooltip: tr('เลิกติดตามเธรด'),
                    icon: Icon(NxI.bellSlash, size: 18, color: cs.onSurfaceVariant),
                    onPressed: () => _unfollow(t),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NxAvatar(label: who.isEmpty ? '?' : who, size: 32, imageUrl: nxPhotoOf(root)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text.rich(
                            TextSpan(children: [
                              TextSpan(text: who, style: const TextStyle(fontWeight: FontWeight.w800)),
                              TextSpan(text: '  ${tr(_ago(root['created_at']))}', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                            ]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(chatPlainText('${root['body'] ?? ''}'), maxLines: 6, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (people.isNotEmpty) ...[
                    SizedBox(
                      key: ValueKey('camp-thread-faces-$id'),
                      width: 24.0 + 16 * (people.take(5).length - 1),
                      height: 24,
                      child: Stack(
                        children: [
                          for (final (i, p) in people.take(5).indexed)
                            Positioned(
                              left: 16.0 * i,
                              child: Container(
                                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 1.5)),
                                child: NxAvatar(label: _users[p] == null ? '?' : chatFeedName(_users[p]), size: 21, imageUrl: nxPhotoOf(_users[p], id: p)),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      '$replies ${tr('การตอบกลับ')}${t['last_activity_at'] != null ? ' · ${tr('ตอบล่าสุด')} ${tr(_ago(t['last_activity_at']))}' : ''}',
                      key: ValueKey('camp-thread-meta-$id'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              if (last.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.only(left: 10),
                  decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.outlineVariant, width: 2))),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (older > 0)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text('${tr('ดูคำตอบก่อนหน้าอีก')} $older ${tr('รายการ')}', style: theme.textTheme.labelSmall?.copyWith(color: cs.primary)),
                        ),
                      for (final r in last)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text.rich(
                            TextSpan(children: [
                              TextSpan(text: '${_name(r)}  ', style: const TextStyle(fontWeight: FontWeight.w700)),
                              TextSpan(text: chatPlainText('${r['body'] ?? ''}')),
                            ]),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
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
