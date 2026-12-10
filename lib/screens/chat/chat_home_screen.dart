import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/chat_rules.dart';
import '../../core/i18n.dart';
import '../../core/nx_breakpoint.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../services/realtime_service.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_cached_future.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_list_toolbar.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import '../../core/nx_swr_cache.dart';
import '../../widgets/nx_split_view.dart';
import 'chat_channel_browser_screen.dart';
import 'chat_drafts_screen.dart';
import 'chat_room_screen.dart';
import 'chat_search_screen.dart';
import 'chat_sheets.dart';
import 'chat_threads_screen.dart';
import 'room/chat_message_bubble.dart' show ChatRoomAvatar;

/// Which rooms a [ChatHomeScreen] lists.
enum ChatListMode { home, dms }

/// Chat list like Slack mobile: Home = sections (starred · my sections · channels · DMs), collapsible,
/// with Threads / Drafts shortcuts; DMs = direct messages with presence. Swipe a row right =
/// read / unread, left = mute; long press = all room actions. FAB = new message.
class ChatHomeScreen extends StatefulWidget {
  const ChatHomeScreen({super.key, this.mode = ChatListMode.home, this.onRooms, this.threadsUnread = 0});

  final ChatListMode mode;

  /// The loaded list (with local changes), for the shell's tab badges.
  final ValueChanged<List<Map<String, dynamic>>>? onRooms;

  /// Unread threads (Threads shortcut badge).
  final int threadsUnread;

  @override
  State<ChatHomeScreen> createState() => _ChatHomeScreenState();
}

class _ChatHomeScreenState extends State<ChatHomeScreen> {
  static const _collapsedKey = 'chat_collapsed_sections_v1';

  var _revision = 0;
  var _query = '';
  NxListQuery _lq = const NxListQuery();
  Map<String, dynamic>? _selected;
  /// Bumped on every open: tapping the open room again reopens it (ends "mark unread", reloads).
  int _openSeq = 0;
  List<Map<String, dynamic>> _rooms = const [];
  final Map<String, Map<String, dynamic>> _overrides = {}; // local changes until the next load
  Map<String, dynamic>? _sidebar;
  Map<String, String> _names = const {};
  Map<String, dynamic> _presence = const {};
  Set<String> _collapsed = {};
  final List<StreamSubscription<RealtimeEvent>> _subs = [];
  Timer? _debounce;
  bool _namesAsked = false;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _dms => widget.mode == ChatListMode.dms;

  @override
  void initState() {
    super.initState();
    final rt = RealtimeService.instance;
    // New messages / room changes anywhere → refresh the list (debounced for bursts).
    for (final type in ['new_message', 'room_activity', 'room_updated']) {
      _subs.add(rt.on(type).listen((_) => _reloadSoon()));
    }
    // My settings / reads on another device apply at once.
    _subs.add(rt.on('room_prefs').listen((e) => _override(e.roomId, {
          if (e.data.containsKey('muted')) 'muted': e.data['muted'],
          if (e.data.containsKey('notify_level')) 'notify_level': e.data['notify_level'],
          if (e.data.containsKey('hidden')) 'hidden': e.data['hidden'],
        })));
    _subs.add(rt.on('read_state').listen((e) => _override(e.roomId, {
          if (e.data['unread_count'] != null) 'unread_count': e.data['unread_count'],
          if (e.data['mention_count'] != null) 'mention_count': e.data['mention_count'],
          if (e.data['last_read_message_id'] != null) 'my_last_read_message_id': e.data['last_read_message_id'],
        })));
    _subs.add(rt.on('sidebar_updated').listen((e) {
      if (mounted) setState(() => _sidebar = e.data);
    }));
    _subs.add(rt.on('presence_updated').listen((e) {
      final uid = e.data['user_id']?.toString();
      if (uid != null && mounted) setState(() => _presence = {..._presence, uid: e.data});
    }));
    _loadExtras();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _loadExtras() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_collapsedKey);
      if (raw != null && mounted) setState(() => _collapsed = {...(jsonDecode(raw) as List).map((e) => '$e')});
    } catch (_) {}
    if (!_dms) {
      _api.getChatSidebar().then((s) {
        if (mounted) setState(() => _sidebar = s);
      }).catchError((Object _) {});
    }
    _api.getPresence().then((p) {
      if (mounted) setState(() => _presence = p);
    }).catchError((Object _) {});
  }

  void _maybeLoadNames(List<Map<String, dynamic>> rooms) {
    if (_namesAsked || !rooms.any((r) => r['room_type'] == 'mpim')) return;
    _namesAsked = true;
    _api.getUsersCached().then((users) {
      if (!mounted) return;
      setState(() => _names = {for (final u in users) '${u['id']}': chatUserName(u)});
    }).catchError((Object _) {});
  }

  void _override(String? roomId, Map<String, dynamic> patch) {
    if (roomId == null || patch.isEmpty || !mounted) return;
    setState(() => _overrides[roomId] = {...?_overrides[roomId], ...patch});
  }

  void _reloadSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1200), _reload);
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _overrides.clear();
      _revision++;
    });
  }

  Future<void> _toggleSection(String key) async {
    HapticFeedback.selectionClick();
    setState(() => _collapsed.contains(key) ? _collapsed.remove(key) : _collapsed.add(key));
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_collapsedKey, jsonEncode(_collapsed.toList()));
    } catch (_) {}
  }

  // ---- new ----------------------------------------------------------------

  Future<void> _newDm() async {
    final users = await showChatUserPicker(context, multi: false);
    if (users.isEmpty || !mounted) return;
    try {
      final room = await _api.createChatDm('${users.first['id']}');
      if (!mounted) return;
      final name = chatUserName(users.first);
      await _openRoom(room.isEmpty ? {'id': users.first['id'], 'name': name} : {...room, 'room_type': 'dm', 'display_name': name});
    } catch (e) {
      if (mounted) chatSnack(context, formatApiError(e));
    }
  }

  /// Group DM (Slack "mpim"): 2+ people, no name needed.
  Future<void> _newGroupDm() async {
    final users = await showChatUserPicker(context, multi: true, title: 'ข้อความถึงหลายคน');
    if (users.isEmpty || !mounted) return;
    try {
      if (users.length == 1) {
        final room = await _api.createChatDm('${users.first['id']}');
        if (mounted) await _openRoom({...room, 'room_type': 'dm', 'display_name': chatUserName(users.first)});
        return;
      }
      final room = await _api.createChatMpim([for (final u in users) '${u['id']}']);
      if (!mounted) return;
      _reload();
      if (room['id'] != null) await _openRoom({...room, 'room_type': 'mpim', 'display_name': users.map(chatUserName).join(', ')});
    } catch (e) {
      if (mounted) chatSnack(context, formatApiError(e));
    }
  }

  Future<void> _newChannel() async {
    final room = await showChatCreateChannelSheet(context);
    if (room == null || !mounted) return;
    _reload();
    if (room['id'] != null) await _openRoom(room);
  }

  Future<void> _browse() async {
    final joined = await nxPush<Map<String, dynamic>>(context, const ChatChannelBrowserScreen());
    if (!mounted) return;
    _reload();
    if (joined != null) await _openRoom(joined);
  }

  Future<void> _newMenu() async {
    final pick = await showChatSheet<String>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
          const ChatSheetTitle('ข้อความใหม่'),
          ChatSheetTile(key: const ValueKey('chat-new-dm'), icon: NxI.user, label: 'แชทส่วนตัว', onTap: () => Navigator.pop(ctx, 'dm')),
          ChatSheetTile(key: const ValueKey('chat-new-group'), icon: NxI.users, label: 'ข้อความถึงหลายคน', onTap: () => Navigator.pop(ctx, 'group')),
          ChatSheetTile(key: const ValueKey('chat-new-channel'), icon: NxI.hash, label: 'สร้างแชนแนล', onTap: () => Navigator.pop(ctx, 'channel')),
          ChatSheetTile(key: const ValueKey('chat-browse-channels'), icon: NxI.magnifyingGlass, label: 'เรียกดูแชนแนล', onTap: () => Navigator.pop(ctx, 'browse')),
          ChatSheetTile(key: const ValueKey('chat-search-messages'), icon: NxI.chatCircle, label: 'ค้นหาในข้อความ', onTap: () => Navigator.pop(ctx, 'search')),
        ]));
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'dm':
        await _newDm();
      case 'group':
        await _newGroupDm();
      case 'channel':
        await _newChannel();
      case 'browse':
        await _browse();
      case 'search':
        await nxPush<void>(context, ChatSearchScreen(rooms: _rooms));
    }
  }

  Future<void> _openRoom(Map<String, dynamic> room) async {
    final id = '${room['id']}';
    setState(() => _overrides[id] = {...?_overrides[id], 'unread_count': 0, 'mention_count': 0});
    if (NxBreakpoint.of(context).twoPane) {
      setState(() {
        _selected = room;
        _openSeq++;
      });
      return;
    }
    await nxPush<void>(context, ChatRoomScreen(room: room));
    _reload();
  }

  // ---- room actions -------------------------------------------------------

  Future<void> _roomMenu(Map<String, dynamic> r) async {
    final pick = await showChatRoomActionsSheet(context, r);
    if (pick == null || !mounted) return;
    await _roomAction(r, pick);
  }

  String? _lastId(Map<String, dynamic> r) => r['last_message'] is Map ? (r['last_message'] as Map)['id']?.toString() : null;

  Future<void> _roomAction(Map<String, dynamic> r, String action) async {
    final id = '${r['id']}';
    try {
      switch (action) {
        case 'star':
          final next = r['starred'] != true;
          await _api.setChatRoomStarred(id, next);
          _override(id, {'starred': next});
        case 'mute':
          final next = r['muted'] != true;
          await _api.setChatRoomPrefs(id, muted: next);
          _override(id, {'muted': next});
          if (mounted) chatSnack(context, next ? 'ปิดเสียงแจ้งเตือนแล้ว' : 'เปิดเสียงแจ้งเตือนแล้ว');
        case 'read':
          final last = _lastId(r);
          if (last != null) await _api.markChatRead(id, last);
          _override(id, {'unread_count': 0, 'mention_count': 0});
        case 'unread':
          final last = _lastId(r);
          if (last == null) return;
          final st = await _api.markChatUnread(id, last);
          _override(id, {'unread_count': st['unread_count'] ?? 1});
        case 'notify':
          final level = await showChatNotifyLevelSheet(context, '${r['notify_level'] ?? 'all'}');
          if (level == null) return;
          await _api.setChatRoomPrefs(id, notifyLevel: level);
          _override(id, {'notify_level': level});
        case 'hide':
          await _api.setChatRoomPrefs(id, hidden: true);
          _override(id, {'hidden': true});
          if (!mounted) return;
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(
              content: Text(tr('ซ่อนแล้ว — จะกลับมาเมื่อมีข้อความใหม่')),
              action: SnackBarAction(
                label: tr('เลิกทำ'),
                onPressed: () async {
                  await _api.setChatRoomPrefs(id, hidden: false);
                  _override(id, {'hidden': false});
                },
              ),
            ));
        case 'leave':
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(tr('ออกจาก ${chatRoomTitle(r)}?')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
                FilledButton(key: const ValueKey('chat-leave-confirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ออก'))),
              ],
            ),
          );
          if (ok != true) return;
          await _api.leaveChatRoom(id);
          _override(id, {'hidden': true});
          _reload();
      }
    } catch (e) {
      if (mounted) chatSnack(context, formatApiError(e));
    }
  }

  /// Swipe right = read / unread, left = mute / unmute (the row snaps back).
  Future<bool> _onSwipe(Map<String, dynamic> r, DismissDirection d) async {
    HapticFeedback.mediumImpact();
    if (d == DismissDirection.startToEnd) {
      await _roomAction(r, chatRoomBold(r) || chatRoomBadge(r) > 0 ? 'read' : 'unread');
    } else {
      await _roomAction(r, 'mute');
    }
    return false;
  }

  // ---- UI -----------------------------------------------------------------

  Widget _toolbar(int totalUnread) => NxListToolbar(
        query: _lq.copyWith(q: _query),
        liveSearch: true,
        padding: const EdgeInsets.only(bottom: 6),
        searchHint: _dms ? 'ค้นหาข้อความส่วนตัว' : 'ค้นหาแชท',
        quickGroup: _dms ? 'state' : 'kind',
        groups: [
          if (!_dms) const NxFilterGroup(key: 'kind', label: 'ประเภท', multi: false, options: [NxFilterOption('dm', 'ส่วนตัว'), NxFilterOption('group', 'กลุ่ม')]),
          NxFilterGroup(key: 'state', label: 'สถานะ', multi: false, options: [NxFilterOption('unread', totalUnread > 0 ? 'ยังไม่อ่าน ($totalUnread)' : 'ยังไม่อ่าน')]),
        ],
        onChanged: (q) => setState(() {
          _query = q.q;
          _lq = q.copyWith(q: '');
        }),
      );

  Widget _shortcuts() {
    final cs = Theme.of(context).colorScheme;
    Widget chip(String key, IconData icon, String label, VoidCallback onTap, {int badge = 0}) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ActionChip(
            key: ValueKey('chat-shortcut-$key'),
            avatar: Icon(icon, size: 18, color: cs.primary),
            label: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(tr(label)),
              if (badge > 0) ...[
                const SizedBox(width: 6),
                Badge(label: Text(badge > 99 ? '99+' : '$badge'), backgroundColor: cs.error),
              ],
            ]),
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onPressed: onTap,
          ),
        );
    return SizedBox(
      height: 52,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
        chip('threads', NxI.thread, 'เธรด', () => nxPush<void>(context, const ChatThreadsScreen()), badge: widget.threadsUnread),
        chip('drafts', NxI.paperPlaneTilt, 'ฉบับร่างและตั้งเวลา', () => nxPush<void>(context, const ChatDraftsScreen())),
        chip('browse', NxI.hash, 'เรียกดูแชนแนล', _browse),
      ]),
    );
  }

  Widget _sectionHeader(ChatSection s) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final collapsed = _collapsed.contains(s.key);
    final badge = s.rooms.fold<int>(0, (n, r) => n + chatRoomBadge(r));
    return InkWell(
      key: ValueKey('chat-section-${s.key}'),
      borderRadius: BorderRadius.circular(12),
      onTap: () => _toggleSection(s.key),
      child: SizedBox(
        height: 48,
        child: Row(children: [
          const SizedBox(width: 8),
          AnimatedRotation(turns: collapsed ? -0.25 : 0, duration: const Duration(milliseconds: 150), child: Icon(NxI.caretDown, size: 18, color: cs.onSurfaceVariant)),
          const SizedBox(width: 6),
          if (s.emoji != null && s.emoji!.isNotEmpty) Padding(padding: const EdgeInsets.only(right: 6), child: Text(s.emoji!)),
          Expanded(
            child: Text(tr(s.title), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
          ),
          if (collapsed && badge > 0) Badge(label: Text('$badge'), backgroundColor: cs.primary),
          if (s.key == 'channels' || s.key == 'dms')
            IconButton(
              key: ValueKey('chat-section-add-${s.key}'),
              tooltip: tr(s.key == 'channels' ? 'เพิ่มแชนแนล' : 'แชทส่วนตัว'),
              icon: Icon(NxI.plus, size: 18, color: cs.onSurfaceVariant),
              onPressed: s.key == 'channels' ? _browse : _newDm,
            )
          else
            const SizedBox(width: 12),
        ]),
      ),
    );
  }

  bool? _online(Map<String, dynamic> r) {
    if (!chatRoomIsDm(r)) return null;
    final peer = r['peer_user_id'] ?? (r['peer'] is Map ? (r['peer'] as Map)['id'] : null);
    if (peer == null) return null;
    final p = _presence['$peer'];
    return p is Map && p['status'] == 'online';
  }

  Widget _row(Map<String, dynamic> r, String? me) {
    final id = '${r['id']}';
    final cs = Theme.of(context).colorScheme;
    final unreadish = chatRoomBold(r) || chatRoomBadge(r) > 0;
    Widget bg(Alignment a, IconData icon, String label, Color color) => Container(
          alignment: a,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: cs.onPrimary, size: 20),
            const SizedBox(width: 8),
            Text(tr(label), style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w600)),
          ]),
        );
    return Dismissible(
      key: ValueKey('chat-swipe-$id'),
      confirmDismiss: (d) => _onSwipe(r, d),
      dismissThresholds: const {DismissDirection.startToEnd: 0.3, DismissDirection.endToStart: 0.3},
      background: bg(Alignment.centerLeft, unreadish ? NxI.checks : NxI.envelope, unreadish ? 'อ่านแล้ว' : 'ยังไม่อ่าน', cs.primary),
      secondaryBackground: bg(Alignment.centerRight, r['muted'] == true ? NxI.bell : NxI.bellSlash, r['muted'] == true ? 'เปิดเสียง' : 'ปิดเสียง', cs.tertiary),
      child: ChatRoomTile(
        key: ValueKey('chat-room-$id'),
        room: r,
        me: me,
        online: _online(r),
        selected: _selected != null && '${_selected!['id']}' == id,
        onTap: () => _openRoom(r),
        onLongPress: () {
          HapticFeedback.mediumImpact();
          _roomMenu(r);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = context.read<AppConfig>().session.userId;
    final twoPane = NxBreakpoint.of(context).twoPane;
    final newButton = FloatingActionButton.extended(
      key: const ValueKey('chat-new'),
      heroTag: 'chat-new-${widget.mode.name}',
      tooltip: tr('แชทใหม่'),
      // The app theme gives FABs a circle; an extended one needs a pill or the label spills out.
      shape: const StadiumBorder(),
      onPressed: _dms ? _newDm : _newMenu,
      icon: const Icon(NxI.squarePen),
      label: Text(tr('ข้อความใหม่')),
    );
    return NxScrollScaffold(
      header: NxAppHeader(
        title: _dms ? 'ข้อความส่วนตัว' : 'แชททีม',
        actions: [
          IconButton(
            key: const ValueKey('chat-search'),
            tooltip: tr('ค้นหาในข้อความ'),
            // Not the list's own magnifier (that one filters rooms): search inside messages.
            icon: const Icon(NxI.textSearch),
            onPressed: () => nxPush<void>(context, ChatSearchScreen(rooms: _rooms)),
          ),
        ],
      ),
      // Two panes: the button lives in the list pane (else it covers the open room's composer).
      floatingActionButton: twoPane && _selected != null ? null : newButton,
      body: NxCachedFuture<List<Map<String, dynamic>>>(
        revision: _revision,
        load: () => _api.getChatRooms(),
        // Last list (also kept on disk): the chat tab opens on it and refreshes.
        cacheKey: NxSwrCache.key('/api/chat/rooms'),
        persist: true,
        // The real toolbar stays; only the rooms are bones (50 px avatar, name /
        // preview, time and unread badge), in the list's own padding.
        skeleton: NxSkeleton(
          key: const ValueKey('chat-home-skeleton'),
          child: NxSkeletonListView(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
            children: [
              Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: IgnorePointer(child: _toolbar(0))),
              for (var i = 0; i < 9; i++)
                NxSkeletonRow(
                  style: NxSkelRowStyle.flat,
                  leadingSize: 50,
                  trailing: NxSkelTrailing.timeBadge,
                  wide: i.isEven,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                ),
            ],
          ),
        ),
        isEmpty: (list) => list.isEmpty,
        empty: ChatEmptyState(
          icon: NxI.chatCircle,
          title: 'ยังไม่มีห้องแชท',
          body: 'เริ่มคุยกับเพื่อนร่วมงาน หรือเข้าร่วมแชนแนลของทีม',
          action: FilledButton.icon(onPressed: _dms ? _newDm : _newMenu, icon: const Icon(NxI.squarePen), label: Text(tr('ข้อความใหม่'))),
        ),
        builder: (context, loaded) {
          _maybeLoadNames(loaded);
          final all = chatNameMpims([for (final r in loaded) {...r, ...?_overrides['${r['id']}']}], _names);
          if (!identical(_rooms, all)) {
            _rooms = all;
            chatRememberRooms(all);
            final cb = widget.onRooms;
            if (cb != null) WidgetsBinding.instance.addPostFrameCallback((_) => cb(all));
          }
          final scope = [for (final r in all) if (chatRoomVisible(r) && (!_dms || chatRoomIsDirect(r))) r];
          final unreadOnly = _lq.filters['state']?.contains('unread') ?? false;
          final filtered = _query.isNotEmpty || (_lq.filters['kind']?.isNotEmpty ?? false);
          final totalUnread = scope.fold<int>(0, (n, r) => n + (chatRoomBold(r) ? 1 : 0));
          final children = <Widget>[
            Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: _toolbar(totalUnread)),
            if (!_dms) _shortcuts(),
          ];
          if (filtered || _dms) {
            final rooms = chatSortRooms(nxApplyLocalQuery<Map<String, dynamic>>(
              scope,
              _lq.copyWith(q: _query),
              text: (r) => '${chatRoomTitle(r)} ${chatRoomPreview(r, me)}',
              filters: {
                'kind': (r, v) => v.contains(chatRoomIsDirect(r) ? 'dm' : 'group'),
                'state': (r, v) => !v.contains('unread') || chatRoomBold(r) || chatRoomBadge(r) > 0,
              },
            ));
            if (rooms.isEmpty) {
              children.add(ChatEmptyState(icon: unreadOnly ? NxI.checks : NxI.magnifyingGlass, title: unreadOnly ? 'อ่านครบแล้ว' : 'ไม่พบห้อง'));
            }
            for (final r in rooms) {
              children.add(_row(r, me));
            }
          } else {
            final sections = chatHomeSections(scope, _sidebar, unreadOnly: unreadOnly);
            if (unreadOnly && sections.isEmpty) children.add(const ChatEmptyState(icon: NxI.checks, title: 'อ่านครบแล้ว', body: 'ไม่มีข้อความใหม่'));
            for (final s in sections) {
              children.add(_sectionHeader(s));
              final open = !_collapsed.contains(s.key);
              children.add(AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                alignment: Alignment.topCenter,
                child: open || unreadOnly
                    ? Column(children: [
                        for (final r in s.rooms) _row(r, me),
                        if (s.rooms.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(40, 0, 16, 8),
                            child: Align(alignment: Alignment.centerLeft, child: Text(tr('ยังไม่มีห้อง'), style: Theme.of(context).textTheme.bodySmall)),
                          ),
                      ])
                    // Collapsed: rooms with something new stay visible (Slack).
                    : Column(children: [for (final r in s.rooms) if (chatRoomBold(r)) _row(r, me)]),
              ));
            }
          }
          final items = NxRefresh(
            onRefresh: () async => _reload(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 96),
              children: children,
            ),
          );
          return NxSplitView(
            onClose: () => setState(() => _selected = null),
            list: twoPane && _selected != null ? Stack(children: [items, Positioned(right: 16, bottom: 16, child: SafeArea(child: newButton))]) : items,
            detail: _selected == null ? null : ChatRoomScreen(key: ValueKey('${_selected!['id']}#$_openSeq'), room: _selected!, embedded: true),
          );
        },
      ),
    );
  }
}

/// Display name of a user row (`first_name last_name`, else e-mail).
String chatUserName(Map<String, dynamic> u) {
  final n = [u['first_name'], u['last_name']].where((e) => e != null && '$e'.trim().isNotEmpty).join(' ').trim();
  if (n.isNotEmpty) return n;
  return '${u['name'] ?? u['email1'] ?? u['email'] ?? 'User #${u['id']}'}';
}

/// One row of the chat list.
class ChatRoomTile extends StatelessWidget {
  const ChatRoomTile({super.key, required this.room, required this.me, required this.onTap, this.onLongPress, this.selected = false, this.online});
  final Map<String, dynamic> room;
  final String? me;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;

  /// DM presence dot (null = not shown).
  final bool? online;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final title = chatRoomTitle(room);
    final badge = chatRoomBadge(room);
    final muted = room['muted'] == true;
    final starred = room['starred'] == true;
    final preview = chatRoomPreview(room, me);
    final time = chatRoomTime(room['last_message_at'] ?? room['created_at']);
    final direct = chatRoomIsDirect(room);
    final archived = chatRoomArchived(room);
    final last = room['last_message'] is Map ? room['last_message'] as Map : null;
    final missedCall = last?['kind'] == 'call' && preview.contains('ไม่ได้รับ');
    final bold = chatRoomBold(room);
    final mention = !direct && badge > 0;
    return Material(
      color: selected ? cs.primary.withValues(alpha: 0.1) : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(children: [
            Stack(clipBehavior: Clip.none, children: [
              ChatRoomAvatar(room: room, size: 50),
              if (online != null)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    key: ValueKey('chat-presence-${room['id']}'),
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: online! ? const Color(0xFF16A34A) : cs.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: online! ? cs.surface : cs.outline, width: 2),
                    ),
                  ),
                ),
              if (room['room_type'] == 'mpim')
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(color: cs.surface, shape: BoxShape.circle),
                    child: Icon(NxI.users, size: 12, color: cs.onSurfaceVariant),
                  ),
                ),
            ]),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  if (starred) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(NxI.starFill, size: 14, color: Colors.amber.shade600)),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                        color: muted && !bold ? cs.onSurfaceVariant : null,
                      ),
                    ),
                  ),
                  if (archived) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(NxI.archive, size: 14, color: cs.onSurfaceVariant)),
                  if (muted || room['notify_level'] == 'none')
                    Padding(padding: const EdgeInsets.only(left: 4), child: Icon(NxI.bellSlash, size: 14, color: cs.onSurfaceVariant)),
                  const SizedBox(width: 6),
                  Text(tr(time), style: theme.textTheme.labelSmall?.copyWith(color: bold ? cs.primary : cs.onSurfaceVariant, fontWeight: bold ? FontWeight.w700 : null)),
                ]),
                const SizedBox(height: 3),
                Row(children: [
                  Expanded(
                    child: Text(
                      tr(preview.isEmpty ? (direct ? 'เริ่มแชทได้เลย' : '${room['member_count'] ?? ''} สมาชิก') : preview),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: missedCall ? cs.error : (bold ? cs.onSurface : cs.onSurfaceVariant),
                        fontWeight: bold ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                  if (badge > 0) ...[
                    const SizedBox(width: 8),
                    Container(
                      key: ValueKey('chat-unread-${room['id']}'),
                      constraints: const BoxConstraints(minWidth: 20),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: mention ? cs.error : cs.primary, borderRadius: BorderRadius.circular(10)),
                      child: Text(
                        '${mention ? '@' : ''}${badge > 99 ? '99+' : '$badge'}',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: mention ? cs.onError : cs.onPrimary, fontSize: 11, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ] else if (bold) ...[
                    const SizedBox(width: 8),
                    Container(key: ValueKey('chat-dot-${room['id']}'), width: 8, height: 8, decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle)),
                  ],
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
