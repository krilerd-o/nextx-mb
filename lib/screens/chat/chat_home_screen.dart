import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/chat_blocks.dart' show chatRememberRooms;
import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/chat_list_filter.dart';
import '../../core/i18n.dart';
import '../../core/nx_breakpoint.dart';
import '../../core/nx_page_route.dart';
import '../../core/nx_swr_cache.dart';
import '../../services/chat_outbox.dart';
import '../../services/api_client.dart';
import '../../services/chat_presence.dart';
import '../../services/realtime_service.dart';
import '../../services/unread_service.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_cached_future.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_overlay_panel.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_split_view.dart';
import 'chat_activity_screen.dart';
import 'chat_room_screen.dart';
import 'room/chat_v4.dart';
import 'chat_saved_screen.dart';
import 'chat_search_screen.dart';
import 'home/chat_create.dart';
import 'home/chat_list_widgets.dart';

export 'home/chat_list_widgets.dart' show ChatRoomTile;

/// Realtime events that change the chat list: a message in the open room,
/// a chat notification (message / mention in any other room), a room change.
bool isChatListEvent(RealtimeEvent e) {
  if (e.type == 'new_message' || e.type == 'room_updated' || e.type == 'room_cleared' || e.type == 'sidebar_updated') return true;
  if (e.type != 'notification') return false;
  final d = e.data;
  final meta = d['meta'] is Map ? d['meta'] as Map : const {};
  final event = '${meta['event'] ?? d['event'] ?? d['notify_event'] ?? ''}';
  if (event.startsWith('chat_')) return true;
  final type = '${d['type'] ?? ''}';
  final link = '${d['link_path'] ?? ''}';
  return (type == 'chat' || type == 'mention' || type == 'file') && (link.startsWith('/camp') || link.startsWith('/community-chat'));
}

/// แชททีม — quick chat like LINE: a search box that always stays, one-tap
/// filter chips (unread, @me, DMs, groups, starred, muted), sort + time
/// filters, people online now, starred on top, swipe to star / mute.
class ChatHomeScreen extends StatefulWidget {
  const ChatHomeScreen({super.key});

  @override
  State<ChatHomeScreen> createState() => _ChatHomeScreenState();
}

class _ChatHomeScreenState extends State<ChatHomeScreen> {
  var _revision = 0;
  var _q = const ChatListQuery();
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'chat-search');
  Map<String, dynamic>? _selected;
  List<Map<String, dynamic>> _rooms = const [];
  Map<String, int> _mentionCounts = const {};
  List<Map<String, dynamic>> _mentions = const [];
  final Map<String, Map<String, dynamic>> _overrides = {}; // local muted / starred / read until the next load
  StreamSubscription<RealtimeEvent>? _sub;
  StreamSubscription<RealtimeEvent>? _reconnect;
  Timer? _debounce;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _v3 => context.read<AppConfig>().serverInfo?.has('chat_v3') ?? false;

  @override
  void initState() {
    super.initState();
    // Chat messages kept on the phone go out again (network back / app restarted).
    ChatOutbox.instance.attach(_api, context.read<AppConfig>().businessScope);
    // New messages anywhere → refresh the list (debounced for bursts). The
    // server sends `new_message` only to the room on screen; other rooms show
    // up as a chat `notification`, and `room_updated` covers new / renamed rooms.
    _sub = RealtimeService.instance.events.where(isChatListEvent).listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 1200), _reload);
    });
    // Back after the socket was down: messages may have been missed.
    _reconnect = RealtimeService.instance.on(RealtimeService.connectedEvent).listen((_) => _reload());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ChatPresence.instance.ensure(_api);
      _loadMentions();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _reconnect?.cancel();
    _debounce?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _overrides.clear();
      _revision++;
    });
    _loadMentions();
  }

  Future<void> _loadMentions() async {
    if (!_v3) return;
    try {
      final list = await _api.getChatMentions(limit: 60);
      if (!mounted) return;
      setState(() {
        _mentions = list;
        _mentionCounts = chatUnreadMentionCounts(list, _rooms);
      });
    } catch (_) {
      // Mentions are a bonus; the list works without them.
    }
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(t))));

  Future<void> _newMenu() async {
    final v3 = _v3;
    final v4 = chatV4Of(context);
    final pick = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(key: const ValueKey('chat-new-dm'), leading: const Icon(NxI.user), title: Text(tr('แชทส่วนตัว')), onTap: () => Navigator.pop(ctx, 'dm')),
          ListTile(key: const ValueKey('chat-new-group'), leading: const Icon(NxI.users), title: Text(tr('สร้างกลุ่ม')), onTap: () => Navigator.pop(ctx, 'group')),
          const Divider(height: 8),
          ListTile(key: const ValueKey('chat-search-messages'), leading: const Icon(NxI.magnifyingGlass), title: Text(tr('ค้นหาในข้อความ')), onTap: () => Navigator.pop(ctx, 'search')),
          ListTile(key: const ValueKey('chat-open-saved'), leading: const Icon(NxI.bookmark), title: Text(tr('ข้อความที่บันทึกไว้')), onTap: () => Navigator.pop(ctx, 'saved')),
          if (v3) ListTile(key: const ValueKey('chat-open-activity'), leading: const Icon(NxI.at), title: Text(tr('กล่าวถึงฉัน & รีแอคชัน')), onTap: () => Navigator.pop(ctx, 'activity')),
          if (v4) ListTile(key: const ValueKey('chat-open-scheduled'), leading: const Icon(NxI.clock), title: Text(tr('ข้อความที่ตั้งเวลาส่ง')), onTap: () => Navigator.pop(ctx, 'scheduled')),
          if (v4) ListTile(key: const ValueKey('chat-open-reminders'), leading: const Icon(NxI.bell), title: Text(tr('การเตือน')), onTap: () => Navigator.pop(ctx, 'reminders')),
        ]),
      ),
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'dm':
        final room = await ChatCreate.newDm(context);
        if (room != null && mounted) await _openRoom(room);
      case 'group':
        final room = await ChatCreate.newGroup(context);
        if (room != null && mounted) {
          _reload();
          if (room['id'] != null) await _openRoom(room);
        }
      case 'search':
        await nxPush<void>(context, ChatSearchScreen(rooms: _rooms));
      case 'saved':
        await nxPush<void>(context, const ChatSavedScreen());
      case 'activity':
        await nxPush<void>(context, const ChatActivityScreen());
        _reload();
      case 'scheduled':
        await nxPush<void>(context, ChatScheduledScreen(roomNames: {for (final r in _rooms) '${r['id']}': chatRoomTitle(r)}));
        _reload();
      case 'reminders':
        await nxPush<void>(context, ChatRemindersScreen(
          roomNames: {for (final r in _rooms) '${r['id']}': chatRoomTitle(r)},
          onOpen: (roomId, mid) {
            final room = _rooms.where((r) => '${r['id']}' == roomId).firstOrNull;
            if (room == null) return;
            Navigator.of(context).pop();
            nxPush<void>(context, ChatRoomScreen(room: room, focusMessageId: mid));
          },
        ));
    }
  }

  Future<void> _openRoom(Map<String, dynamic> room) async {
    final id = '${room['id']}';
    setState(() {
      _overrides[id] = {...?_overrides[id], 'unread_count': 0};
      _mentionCounts = {..._mentionCounts}..remove(id);
    });
    if (NxBreakpoint.of(context).twoPane) {
      setState(() => _selected = room);
      return;
    }
    await nxPush<void>(context, ChatRoomScreen(room: room));
    _reload();
  }

  Future<void> _toggleStar(Map<String, dynamic> r) async {
    final id = '${r['id']}';
    final starred = r['starred'] == true;
    setState(() => _overrides[id] = {...?_overrides[id], 'starred': !starred});
    try {
      await _api.setChatRoomStarred(id, !starred);
    } catch (e) {
      if (!mounted) return;
      setState(() => _overrides[id] = {...?_overrides[id], 'starred': starred});
      _snack(formatApiError(e));
    }
  }

  Future<void> _toggleMute(Map<String, dynamic> r) async {
    final id = '${r['id']}';
    final muted = r['muted'] == true;
    setState(() => _overrides[id] = {...?_overrides[id], 'muted': !muted});
    try {
      await _api.setChatRoomMuted(id, !muted);
    } catch (e) {
      if (!mounted) return;
      setState(() => _overrides[id] = {...?_overrides[id], 'muted': muted});
      _snack(formatApiError(e));
    }
  }

  Future<void> _roomMenu(Map<String, dynamic> r) async {
    final id = '${r['id']}';
    final muted = r['muted'] == true, starred = r['starred'] == true;
    final canLeave = _v3 && !chatRoomIsDm(r) && r['is_general'] != true && r['is_general'] != 1;
    final pick = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Text(chatRoomTitle(r), style: Theme.of(ctx).textTheme.titleMedium)),
          ListTile(leading: Icon(starred ? NxI.starFill : NxI.star), title: Text(tr(starred ? 'เลิกติดดาว' : 'ติดดาว (อยู่บนสุด)')), onTap: () => Navigator.pop(ctx, 'star')),
          ListTile(leading: Icon(muted ? NxI.bell : NxI.bellSlash), title: Text(tr(muted ? 'เปิดเสียงแจ้งเตือน' : 'ปิดเสียงแจ้งเตือน')), onTap: () => Navigator.pop(ctx, 'mute')),
          if (chatUnread(r) > 0) ListTile(leading: const Icon(NxI.checks), title: Text(tr('ทำเครื่องหมายว่าอ่านแล้ว')), onTap: () => Navigator.pop(ctx, 'read')),
          if (canLeave)
            ListTile(
              key: const ValueKey('chat-room-leave'),
              leading: Icon(NxI.signOut, color: Theme.of(ctx).colorScheme.error),
              title: Text(tr('ออกจากห้อง'), style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
              onTap: () => Navigator.pop(ctx, 'leave'),
            ),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    try {
      switch (pick) {
        case 'star':
          await _toggleStar(r);
        case 'mute':
          await _toggleMute(r);
        case 'read':
          final last = r['last_message'] is Map ? '${(r['last_message'] as Map)['id']}' : null;
          if (last != null) await _api.markChatRead(id, last);
          ChatUnread.instance.refreshSoon();
          setState(() {
            _overrides[id] = {...?_overrides[id], 'unread_count': 0};
            _mentionCounts = {..._mentionCounts}..remove(id);
          });
        case 'leave':
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(tr('ออกจาก "${chatRoomTitle(r)}"?')),
              content: Text(tr('จะไม่ได้รับข้อความจากห้องนี้อีก จนกว่าจะมีคนเชิญกลับเข้ามา')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
                FilledButton(key: const ValueKey('chat-room-leave-confirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ออกจากห้อง'))),
              ],
            ),
          );
          if (ok != true || !mounted) return;
          await _api.leaveChatRoom(id);
          if (_selected != null && '${_selected!['id']}' == id) setState(() => _selected = null);
          _snack('ออกจากห้องแล้ว');
          _reload();
      }
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _filterSheet() async {
    var draft = _q;
    final next = await showModalBottomSheet<ChatListQuery>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final theme = Theme.of(ctx);
          Widget group(String title, List<Widget> chips) => Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr(title), style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: chips),
                ]),
              );
          return SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 12), child: Text(tr('ตัวกรองและการเรียง'), style: theme.textTheme.titleLarge)),
              group('เรียงตาม', [
                for (final s in ChatSort.values)
                  ChoiceChip(key: ValueKey('chat-sort-${s.name}'), label: Text(tr(chatSortLabels[s]!)), selected: draft.sort == s, onSelected: (_) => setS(() => draft = draft.copyWith(sort: s))),
              ]),
              group('ข้อความล่าสุดภายใน', [
                for (final w in ChatActiveWithin.values)
                  ChoiceChip(key: ValueKey('chat-active-${w.name}'), label: Text(tr(chatActiveLabels[w]!)), selected: draft.activeWithin == w, onSelected: (_) => setS(() => draft = draft.copyWith(activeWithin: w))),
              ]),
              group('แสดง', [
                for (final f in [ChatFilter.unread, ChatFilter.mentions, ChatFilter.dm, ChatFilter.groups, ChatFilter.starred, ChatFilter.muted])
                  if (f != ChatFilter.mentions || _v3)
                    FilterChip(label: Text(tr(chatFilterLabels[f]!)), selected: draft.filters.contains(f), onSelected: (_) => setS(() => draft = draft.toggle(f))),
              ]),
              SwitchListTile(
                key: const ValueKey('chat-hide-muted'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                title: Text(tr('ซ่อนห้องที่ปิดเสียง')),
                value: draft.hideMuted,
                onChanged: (v) => setS(() => draft = draft.copyWith(hideMuted: v)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Row(children: [
                  TextButton(onPressed: () => Navigator.pop(ctx, ChatListQuery(text: _q.text)), child: Text(tr('ล้างทั้งหมด'))),
                  const Spacer(),
                  FilledButton(key: const ValueKey('chat-filter-apply'), onPressed: () => Navigator.pop(ctx, draft), child: Text(tr('ใช้ตัวกรอง'))),
                ]),
              ),
            ]),
          );
        },
      ),
    );
    if (next != null && mounted) setState(() => _q = next.copyWith(text: _q.text));
  }

  Map<ChatFilter, int> _chipCounts(List<Map<String, dynamic>> all) => {
        ChatFilter.unread: all.where((r) => chatUnread(r) > 0 && r['muted'] != true).length,
        ChatFilter.mentions: _mentionCounts.values.fold(0, (a, b) => a + b),
      };

  Widget _onlineStrip(List<Map<String, dynamic>> all) {
    return ListenableBuilder(
      listenable: ChatPresence.instance,
      builder: (context, _) {
        final online = [
          for (final r in all)
            if (chatRoomIsDm(r) && ChatPresence.instance.isOnline(((r['peer'] is Map ? (r['peer'] as Map)['id'] : null) ?? r['peer_user_id'])?.toString())) r,
        ];
        if (online.isEmpty) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ChatSectionLabel('ออนไลน์ตอนนี้ (${online.length})'),
          SizedBox(
            height: 84,
            child: ListView.separated(
              key: const ValueKey('chat-online-strip'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: online.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, i) {
                final r = online[i];
                final name = chatRoomTitle(r).split(' ').first;
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _openRoom(r),
                  child: SizedBox(
                    width: 60,
                    child: Column(children: [
                      ChatRoomAvatar(room: r, size: 52),
                      const SizedBox(height: 4),
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall),
                    ]),
                  ),
                );
              },
            ),
          ),
        ]);
      },
    );
  }

  PreferredSizeWidget _header() => NxAppHeader(
        title: 'แชททีม',
        actions: [
          IconButton(key: const ValueKey('chat-new'), tooltip: tr('แชทใหม่'), icon: const Icon(NxI.squarePen), onPressed: _newMenu),
        ],
      );

  Widget _headerBottom() {
    final counts = _chipCounts(_rooms);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(children: [
        ChatSearchPill(
          controller: _search,
          focusNode: _searchFocus,
          hint: 'ค้นหาแชท ชื่อคน หรือข้อความ',
          onChanged: (v) => setState(() => _q = _q.copyWith(text: v.trim())),
          onSubmitted: (v) {
            if (v.trim().length >= 2) nxPush<void>(context, ChatSearchScreen(rooms: _rooms, initialQuery: v.trim()));
          },
          trailing: ChatBadgeIconButton(
            key: const ValueKey('chat-filter-sheet'),
            icon: NxI.slidersHorizontal,
            tooltip: 'ตัวกรอง',
            count: _q.sheetCount,
            onPressed: _filterSheet,
          ),
        ),
        const SizedBox(height: 10),
        ChatFilterChipRow(
          query: _q,
          counts: counts,
          available: [for (final f in ChatFilter.values) if (f != ChatFilter.mentions || _v3) f],
          onChanged: (q) => setState(() => _q = q),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = context.read<AppConfig>().session.userId;
    return NxScrollScaffold(
      header: _header(),
      headerBottom: _headerBottom(),
      headerBottomHeight: 102,
      body: NxCachedFuture<List<Map<String, dynamic>>>(
        revision: _revision,
        load: () => _api.getChatRooms(),
        // Last list (also kept on disk): the chat tab opens on it and refreshes.
        cacheKey: NxSwrCache.key('/api/chat/rooms'),
        persist: true,
        skeleton: NxSkeleton(
          key: const ValueKey('chat-home-skeleton'),
          child: NxSkeletonListView(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
            children: [
              for (var i = 0; i < 9; i++)
                NxSkeletonRow(
                  style: NxSkelRowStyle.flat,
                  leadingSize: 52,
                  trailing: NxSkelTrailing.timeBadge,
                  wide: i.isEven,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                ),
            ],
          ),
        ),
        isEmpty: (list) => list.isEmpty,
        empty: _EmptyChats(onNew: _newMenu),
        builder: (context, loaded) {
          final all = [for (final r in loaded) {...r, ...?_overrides['${r['id']}']}];
          if (_mentions.isNotEmpty) _mentionCounts = chatUnreadMentionCounts(_mentions, all);
          _rooms = all;
          chatRememberRooms(all, chatRoomTitle);
          final rooms = applyChatListQuery(all, _q, me: me, mentionCounts: _mentionCounts);
          final starred = [for (final r in rooms) if (r['starred'] == true) r];
          final rest = [for (final r in rooms) if (r['starred'] != true) r];
          Widget tile(Map<String, dynamic> r) => ChatRoomTile(
                key: ValueKey('chat-room-${r['id']}'),
                room: r,
                me: me,
                mentions: _mentionCounts['${r['id']}'] ?? 0,
                selected: _selected != null && '${_selected!['id']}' == '${r['id']}',
                onTap: () => _openRoom(r),
                onLongPress: () => _roomMenu(r),
                onStar: () => _toggleStar(r),
                onMute: () => _toggleMute(r),
              );
          final text = _q.text;
          final items = NxRefresh(
            onRefresh: () async => _reload(),
            child: ListView(
              key: const ValueKey('chat-room-list'),
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(6, 0, 6, 24 + MediaQuery.paddingOf(context).bottom),
              children: [
                if (text.length >= 2)
                  ListTile(
                    key: const ValueKey('chat-search-everywhere'),
                    leading: CircleAvatar(backgroundColor: Theme.of(context).colorScheme.primaryContainer, child: const Icon(NxI.magnifyingGlass, size: 20)),
                    title: Text(tr('ค้นหา "$text" ในข้อความทั้งหมด')),
                    subtitle: Text(tr('รวมไฟล์ ลิงก์ และคน')),
                    trailing: const Icon(NxI.caretRight),
                    onTap: () => nxPush<void>(context, ChatSearchScreen(rooms: _rooms, initialQuery: text)),
                  ),
                if (_q.isDefault) _onlineStrip(all),
                if (rooms.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(children: [
                      Icon(NxI.funnel, size: 40, color: Theme.of(context).colorScheme.onSurfaceVariant),
                      const SizedBox(height: 8),
                      Text(tr('ไม่พบห้องตามตัวกรอง'), textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      TextButton(
                        key: const ValueKey('chat-clear-filters'),
                        onPressed: () => setState(() {
                          _search.clear();
                          _q = const ChatListQuery();
                        }),
                        child: Text(tr('ล้างตัวกรอง')),
                      ),
                    ]),
                  ),
                if (starred.isNotEmpty) ...[ChatSectionLabel('ติดดาว (${starred.length})'), for (final r in starred) tile(r)],
                if (rest.isNotEmpty) ...[
                  if (starred.isNotEmpty || _q.isDefault) ChatSectionLabel(_q.isDefault ? 'แชททั้งหมด' : 'ผลลัพธ์ (${rest.length})'),
                  for (final r in rest) tile(r),
                ],
              ],
            ),
          );
          return NxSplitView(
            onClose: () => setState(() => _selected = null),
            list: items,
            detail: _selected == null ? null : ChatRoomScreen(key: ValueKey(_selected!['id']), room: _selected!, embedded: true),
          );
        },
      ),
    );
  }
}

class _EmptyChats extends StatelessWidget {
  const _EmptyChats({required this.onNew});
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(24)),
            child: Icon(NxI.chatsCircle, size: 38, color: cs.onPrimaryContainer),
          ),
          const SizedBox(height: 16),
          Text(tr('ยังไม่มีห้องแชท'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(tr('เริ่มคุยกับเพื่อนร่วมทีม หรือสร้างกลุ่มงาน'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: onNew, icon: const Icon(NxI.squarePen, size: 18), label: Text(tr('เริ่มแชท'))),
        ]),
      ),
    );
  }
}
