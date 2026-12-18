import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'camp_room_icons.dart';
import 'package:provider/provider.dart';

import '../../core/chat_blocks.dart' show chatRememberRooms;
import '../../core/ai_switch.dart';
import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/chat_list_filter.dart';
import '../../core/i18n.dart';
import '../../core/nx_breakpoint.dart';
import '../../core/nx_page_route.dart';
import '../../core/nx_swr_cache.dart';
import '../../core/omni/omni_case.dart' show omniCaseTab;
import '../../services/chat_outbox.dart';
import '../../services/api_client.dart';
import '../../services/chat_presence.dart';
import '../../services/realtime_service.dart';
import '../../services/unread_service.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_cached_future.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_overlay_panel.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_split_view.dart';
import '../chat/chat_activity_screen.dart';
import '../chat/chat_home_screen.dart' show isChatListEvent;
import '../chat/chat_saved_screen.dart';
import '../chat/chat_search_screen.dart';
import '../chat/home/chat_create.dart';
import '../chat/home/chat_list_widgets.dart';
import '../chat/room/chat_v4.dart';
import 'camp_canvas.dart';
import 'camp_home_cards.dart';
import 'camp_home_parts.dart';
import 'camp_hub.dart';
import 'camp_recent_rooms.dart';
import 'camp_channel.dart';
import 'camp_lists.dart';
import 'camp_sheets.dart';
import 'camp_clear_sheet.dart';
import 'camp_files_screen.dart';
import 'camp_section_sheet.dart';
import 'camp_sidebar_model.dart';

enum CampView { all, unread, mentions }

/// แคมป์ — a Slack-style workspace over the same chat rooms: shortcuts
/// (threads, mentions & reactions, saved, drafts, files), collapsible
/// starred / channels / direct-message sections, browse & create channels,
/// my status, and channel tools (Canvas, bookmarks, AI summary).
class CampHomeScreen extends StatefulWidget {
  const CampHomeScreen({super.key, this.hub});

  /// Inside the Camp shell (floating bar): shares rooms and actions with the
  /// other tabs, and the layout is the Slack-style home (DMs, search and
  /// mentions live on their own tabs). null = the page on its own.
  final CampHub? hub;

  @override
  State<CampHomeScreen> createState() => _CampHomeScreenState();
}

class _CampHomeScreenState extends State<CampHomeScreen> {
  var _revision = 0;
  var _view = CampView.all;
  final _collapsed = <String>{};
  Map<String, dynamic>? _selected;
  String? _selectedFocus;
  List<Map<String, dynamic>> _rooms = const [];
  List<Map<String, dynamic>> _mentions = const [];
  Map<String, int> _mentionCounts = const {};
  int _drafts = 0;
  List<Map<String, dynamic>> _people = const [];
  List<Map<String, dynamic>> _canvases = const [];
  // superadmin: channels of this business I have not joined ("ทุกห้อง (Super Admin)")
  List<Map<String, dynamic>> _overseen = const [];
  final Map<String, Map<String, dynamic>> _overrides = {};
  // custom sections + which sections show all rooms (shared with the web sidebar)
  CampSidebarConfig? _cfg;
  Set<String> _expanded = {};
  StreamSubscription<RealtimeEvent>? _sub;
  StreamSubscription<RealtimeEvent>? _reconnect;
  Timer? _debounce;

  // Counts on the shortcut cards (all from the server).
  int? _threadsNew;
  int? _savedOpen;
  int? _scheduledCount;
  int? _remindersCount;
  // AI summary available for this business (comm-ai settings `available`).
  bool _aiOk = false;
  // open cases of CRM-linked rooms (room id → count)
  Map<String, int> _crmCases = const {};

  late final CampHub _hub = widget.hub ?? CampHub();
  bool get _inShell => widget.hub != null;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _v3 => context.read<AppConfig>().serverInfo?.has('chat_v3') ?? false;

  @override
  void initState() {
    super.initState();
    // Chat messages kept on the phone go out again (network back / app restarted).
    ChatOutbox.instance.attach(_api, context.read<AppConfig>().businessScope);
    _sub = RealtimeService.instance.events.where(isChatListEvent).listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 1200), _reload);
    });
    _reconnect = RealtimeService.instance.on(RealtimeService.connectedEvent).listen((_) => _reload());
    _hub
      ..open = ((r, {String? focus}) => _open(r, focus: focus))
      ..newDm = _newDm
      ..compose = _composeMenu
      ..reload = _reload;
    if (_inShell) _hub.addListener(_onHub);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ChatPresence.instance.ensure(_api);
      _loadExtras();
    });
  }

  String? _hubSel;
  void _onHub() {
    final id = _hub.selected == null ? null : '${_hub.selected!['id']}';
    if (id != _hubSel && mounted) setState(() => _hubSel = id);
  }

  /// The room open on the right (two-pane).
  Map<String, dynamic>? get _sel => _inShell ? _hub.selected : _selected;

  @override
  void dispose() {
    if (_inShell) _hub.removeListener(_onHub);
    _sub?.cancel();
    _reconnect?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _overrides.clear();
      _revision++;
    });
    _loadExtras();
  }

  Future<void> _loadExtras() async {
    final scope = context.read<AppConfig>().businessScope;
    // Home cards (web HomeView): online people and recent canvases — a failure just hides the card.
    _api.getUsersCached().then((u) {
      if (mounted) setState(() => _people = u);
    }).catchError((_) {});
    _api.listMyCanvases().then((c) {
      if (mounted) setState(() => _canvases = c);
    }).catchError((_) {});
    if (context.read<AppConfig>().session.isSuperadmin) {
      _api.getOverseeChatRooms().then((l) {
        if (mounted) setState(() => _overseen = l);
      }).catchError((_) {});
    }
    CampDraftsScreen.load(scope)
        .then((d) {
          if (mounted) setState(() => _drafts = d.length);
        })
        .catchError((_) {});
    if (_inShell) _loadCardCounts();
    if (!_v3) return;
    _api.getChatSidebar().then((c) {
      if (!mounted) return;
      setState(() {
        _cfg = CampSidebarConfig(c);
        _expanded = _cfg!.expanded;
      });
    }).catchError((_) {});
    try {
      final list = await _api.getChatMentions(limit: 60);
      if (!mounted) return;
      setState(() {
        _mentions = list;
        _mentionCounts = chatUnreadMentionCounts(list, _rooms);
      });
    } catch (_) {}
  }

  /// Numbers on the home cards: threads with new replies, saved items still
  /// open, scheduled messages, reminders; AI availability; open cases of
  /// rooms linked to a CRM record.
  void _loadCardCounts() {
    _api.getMyChatThreads(limit: 60).then((l) {
      if (mounted) setState(() => _threadsNew = campFilterThreads(l, 'unread').length);
    }).catchError((_) {});
    _api.getSavedChatMessages(limit: 100, state: 'open').then((l) {
      if (mounted) setState(() => _savedOpen = l.length);
    }).catchError((_) {});
    if (chatV4Of(context)) {
      _api.getScheduledChatMessages().then((l) {
        if (mounted) setState(() => _scheduledCount = l.length);
      }).catchError((_) {});
      _api.getChatReminders().then((l) {
        if (mounted) setState(() => _remindersCount = l.length);
      }).catchError((_) {});
    }
    _api.getCommAiSettings().then((s) {
      if (mounted) setState(() => _aiOk = s['available'] == true && aiOnNow(context));
    }).catchError((_) {});
  }

  /// Open-case counts for CRM-linked rooms (at most 8 rooms; one call each).
  var _crmLoadedFor = '';
  void _loadCrmCases(List<Map<String, dynamic>> rooms) {
    final linked = [for (final r in rooms) if ('${r['crm_related_id'] ?? ''}'.isNotEmpty && r['crm_related_id'] != null) '${r['id']}'].take(8).toList();
    final sig = linked.join(',');
    if (sig == _crmLoadedFor) return;
    _crmLoadedFor = sig;
    for (final id in linked) {
      _api.getChatRoomCases(id).then((d) {
        final list = d['list'] is List ? d['list'] as List : const [];
        final related = d['related'] is List ? d['related'] as List : const [];
        // same rule as the room's customer panel (camp_customer.dart)
        bool open(dynamic c) => c is Map && !const {'done', 'cancelled'}.contains(omniCaseTab('${c['case_status'] ?? ''}'));
        final n = [...list, ...related].where(open).length;
        if (mounted) setState(() => _crmCases = {..._crmCases, id: n});
      }).catchError((_) {});
    }
  }

  Future<void> _open(Map<String, dynamic> room, {String? focus}) async {
    final id = '${room['id']}';
    CampRecentRooms.instance.add(context.read<AppConfig>().businessScope, id);
    setState(() {
      _overrides[id] = {...?_overrides[id], 'unread_count': 0};
      _mentionCounts = {..._mentionCounts}..remove(id);
    });
    if (NxBreakpoint.of(context).twoPane) {
      // In the Camp shell the shell shows the room (from every tab).
      if (_inShell) {
        _hub.select(room, focus: focus);
      } else {
        setState(() {
          _selected = room;
          _selectedFocus = focus;
        });
      }
      return;
    }
    await nxPush<void>(context, CampChannelScreen(room: room, focusMessageId: focus));
    _reload();
  }

  void _openFrom(BuildContext _, Map<String, dynamic> room, String? focus) => _open(room, focus: focus);

  Future<void> _markRead(Map<String, dynamic> r) async {
    final id = '${r['id']}';
    setState(() {
      _overrides[id] = {...?_overrides[id], 'unread_count': 0, 'mention_count': 0};
      _mentionCounts = {..._mentionCounts}..remove(id);
    });
    final last = r['last_message'] is Map ? '${(r['last_message'] as Map)['id']}' : null;
    try {
      if (last != null) await _api.markChatRead(id, last);
    } catch (_) {}
    ChatUnread.instance.refreshSoon();
  }

  Future<void> _markAllRead() async {
    final all = campCatchUpRooms(_rooms, mentionCounts: _mentionCounts, limit: 1000).list;
    for (final r in all) {
      await _markRead(r);
    }
    if (mounted && all.isNotEmpty) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('อ่านแล้ว ${all.length} ห้อง'))));
  }

  Future<void> _dmUser(Map<String, dynamic> u) async {
    try {
      final room = await _api.createChatDm('${u['id']}');
      if (mounted && room['id'] != null) await _open(room);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  Future<void> _team() => _go(CampTeamScreen(rooms: _rooms, onOpenRoom: (r) => _open(r)));

  Map<String, String> _roomNames() => {for (final r in _rooms) '${r['id']}': campRoomLabel(r)};

  void _openReminder(String roomId, String messageId) {
    final room = _rooms.where((r) => '${r['id']}' == roomId).firstOrNull;
    if (room == null) return;
    Navigator.of(context).pop();
    _open(room, focus: messageId);
  }

  Future<void> _go(Widget page) async {
    await nxPush<void>(context, page);
    _reload();
  }

  Future<void> _newChannel() async {
    final room = await showCampCreateChannel(context);
    if (room == null || !mounted) return;
    _reload();
    if (room['id'] != null) await _open(room);
  }

  Future<void> _newDm() async {
    final room = await ChatCreate.newDm(context);
    if (room != null && mounted) await _open(room);
  }

  Future<void> _composeMenu() async {
    final pick = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(key: const ValueKey('camp-new-dm'), leading: const Icon(NxI.user), title: Text(tr('ข้อความส่วนตัวใหม่')), onTap: () => Navigator.pop(ctx, 'dm')),
            ListTile(key: const ValueKey('camp-new-group'), leading: const Icon(NxI.users), title: Text(tr('คุยกลุ่มย่อย')), onTap: () => Navigator.pop(ctx, 'group')),
            ListTile(key: const ValueKey('camp-new-channel'), leading: const Icon(NxI.hash), title: Text(tr('สร้างช่องใหม่')), onTap: () => Navigator.pop(ctx, 'channel')),
            if (_v3) ListTile(key: const ValueKey('camp-browse'), leading: const Icon(NxI.globe), title: Text(tr('เรียกดูช่อง')), onTap: () => Navigator.pop(ctx, 'browse')),
          ],
        ),
      ),
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'dm':
        await _newDm();
      case 'group':
        final room = await ChatCreate.newGroup(context);
        if (room != null && mounted) {
          _reload();
          if (room['id'] != null) await _open(room);
        }
      case 'channel':
        await _newChannel();
      case 'browse':
        await _go(const CampBrowseChannelsScreen());
    }
  }

  Future<void> _roomMenu(Map<String, dynamic> r) async {
    final id = '${r['id']}';
    final starred = r['starred'] == true, muted = r['muted'] == true;
    final canLeave = _v3 && !chatRoomIsDm(r) && r['is_general'] != true && r['is_general'] != 1;
    final pick = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(campRoomLabel(r), style: Theme.of(ctx).textTheme.titleMedium),
            ),
            ListTile(leading: Icon(starred ? NxI.starFill : NxI.star), title: Text(tr(starred ? 'เลิกติดดาว' : 'ติดดาว')), onTap: () => Navigator.pop(ctx, 'star')),
            ListTile(leading: Icon(muted ? NxI.bell : NxI.bellSlash), title: Text(tr(muted ? 'เปิดเสียงแจ้งเตือน' : 'ปิดเสียงแจ้งเตือน')), onTap: () => Navigator.pop(ctx, 'mute')),
            if (chatUnread(r) > 0) ListTile(leading: const Icon(NxI.checks), title: Text(tr('ทำเครื่องหมายว่าอ่านแล้ว')), onTap: () => Navigator.pop(ctx, 'read')),
            if (_v3) ListTile(key: const ValueKey('camp-room-move'), leading: const Icon(NxI.folderOpen), title: Text(tr('ย้ายไปหมวด')), onTap: () => Navigator.pop(ctx, 'move')),
            if (_v3 && _cfg?.sectionOf(id) != null)
              ListTile(key: const ValueKey('camp-room-unsection'), leading: const Icon(NxI.folder), title: Text(tr('นำออกจากหมวด')), onTap: () => Navigator.pop(ctx, 'unsection')),
            if (_v3)
              ListTile(
                key: const ValueKey('camp-room-clear'),
                leading: Icon(NxI.eraser, color: Theme.of(ctx).colorScheme.error),
                title: Text(tr('ล้างประวัติแชท'), style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                onTap: () => Navigator.pop(ctx, 'clear'),
              ),
            if (canLeave)
              ListTile(
                key: const ValueKey('camp-room-leave'),
                leading: Icon(NxI.signOut, color: Theme.of(ctx).colorScheme.error),
                title: Text(tr('ออกจากช่อง'), style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                onTap: () => Navigator.pop(ctx, 'leave'),
              ),
          ],
        ),
      ),
    );
    if (pick == null || !mounted) return;
    try {
      switch (pick) {
        case 'star':
          setState(() => _overrides[id] = {...?_overrides[id], 'starred': !starred});
          await _api.setChatRoomStarred(id, !starred);
        case 'mute':
          setState(() => _overrides[id] = {...?_overrides[id], 'muted': !muted});
          await _api.setChatRoomMuted(id, !muted);
        case 'read':
          final last = r['last_message'] is Map ? '${(r['last_message'] as Map)['id']}' : null;
          if (last != null) await _api.markChatRead(id, last);
          ChatUnread.instance.refreshSoon();
          setState(() {
            _overrides[id] = {...?_overrides[id], 'unread_count': 0};
            _mentionCounts = {..._mentionCounts}..remove(id);
          });
        case 'move':
          await _moveToSection(r);
        case 'unsection':
          setState(() => _cfg?.removeRoom(id));
          await _saveSidebar();
        case 'clear':
          if (await showCampClearSheet(context, r) && mounted) _reload();
        case 'leave':
          await _api.leaveChatRoom(id);
          if (_inShell && _hub.isSelected(r)) _hub.clearSelection();
          if (_selected != null && '${_selected!['id']}' == id) setState(() => _selected = null);
          _reload();
      }
    } catch (e) {
      _reload();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  /// Workspace name ▾ — browse / create channel, sections, status, read all.
  Future<void> _workspaceMenu() async {
    final pick = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_v3) ListTile(key: const ValueKey('camp-ws-browse'), leading: const Icon(NxI.globe), title: Text(tr('เรียกดูช่อง')), onTap: () => Navigator.pop(ctx, 'browse')),
            ListTile(key: const ValueKey('camp-ws-new-channel'), leading: const Icon(NxI.hash), title: Text(tr('สร้างช่องใหม่')), onTap: () => Navigator.pop(ctx, 'channel')),
            if (_v3) ListTile(key: const ValueKey('camp-ws-new-section'), leading: const Icon(NxI.folderPlus), title: Text(tr('สร้างหมวดหมู่ใหม่')), onTap: () => Navigator.pop(ctx, 'section')),
            if (_v3 && (_cfg?.sections.length ?? 0) > 1)
              ListTile(key: const ValueKey('camp-ws-reorder'), leading: const Icon(NxI.dotsSixVertical), title: Text(tr('จัดลำดับหมวด')), onTap: () => Navigator.pop(ctx, 'reorder')),
            ListTile(key: const ValueKey('camp-ws-status'), leading: const Icon(NxI.smiley), title: Text(tr('ตั้งสถานะ')), onTap: () => Navigator.pop(ctx, 'status')),
            ListTile(key: const ValueKey('camp-ws-read-all'), leading: const Icon(NxI.checks), title: Text(tr('ทำทุกห้องเป็นอ่านแล้ว')), onTap: () => Navigator.pop(ctx, 'read')),
          ],
        ),
      ),
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'browse':
        await _go(const CampBrowseChannelsScreen());
      case 'channel':
        await _newChannel();
      case 'section':
        await _sectionForm();
      case 'reorder':
        await _reorderSections();
      case 'status':
        await showCampStatusSheet(context);
      case 'read':
        await _markAllRead();
    }
  }

  Future<void> _recentRooms() async {
    final recent = await CampRecentRooms.instance.load(context.read<AppConfig>().businessScope);
    if (!mounted) return;
    final r = await showCampRecentSheet(context, CampRecentRooms.order(_rooms, recent, limit: 10));
    if (r != null && mounted) await _open(r);
  }

  Future<void> _reorderSections() async {
    final cfg = _cfg;
    if (cfg == null) return;
    final order = await showCampReorderSections(context, cfg.sections);
    if (order == null || !mounted) return;
    setState(() => cfg.sections.sort((a, b) => order.indexOf(a.id).compareTo(order.indexOf(b.id))));
    await _saveSidebar();
  }

  Future<void> _catchUp() => _go(
    CampCatchUpScreen(
      rooms: _rooms,
      mentionCounts: _mentionCounts,
      ai: _aiOk,
      me: context.read<AppConfig>().session.userId,
      onOpen: (r) => _open(r),
      onMarkRead: _markRead,
      onMarkAll: _markAllRead,
    ),
  );

  // ---- header --------------------------------------------------------------

  PreferredSizeWidget _header() {
    final session = context.read<AppConfig>().session;
    final biz = (session.businessName ?? '').trim();
    if (_inShell) {
      return NxAppHeader(
        title: biz.isEmpty ? 'แคมป์' : '$biz ▾',
        onTitleTap: _workspaceMenu,
        subtitleWidget: const _GreetingLine(),
        actions: [
          IconButton(key: const ValueKey('camp-recent'), tooltip: tr('เปิดล่าสุด'), icon: const Icon(NxI.clockCounterClockwise), onPressed: _recentRooms),
          Padding(padding: const EdgeInsets.only(right: 8), child: _MyStatusButton(size: 36, onTap: () => showCampStatusSheet(context))),
        ],
      );
    }
    return NxAppHeader(
      title: biz.isEmpty ? 'แคมป์' : biz,
      subtitle: biz.isEmpty ? null : tr('แคมป์'),
      actions: [IconButton(key: const ValueKey('camp-compose'), tooltip: tr('ข้อความใหม่'), icon: const Icon(NxI.squarePen), onPressed: _composeMenu)],
    );
  }

  Widget _headerBottom() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final unread = _rooms.where((r) => chatUnread(r) > 0 && r['muted'] != true).length;
    final mentions = _mentionCounts.values.fold(0, (a, b) => a + b);
    Widget chip(CampView v, String label, {int count = 0}) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        key: ValueKey('camp-view-${v.name}'),
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        label: Text(count > 0 ? '${tr(label)} $count' : tr(label)),
        selected: _view == v,
        onSelected: (_) => setState(() => _view = v),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Material(
                  color: cs.surfaceContainerHigh,
                  shape: const StadiumBorder(),
                  child: InkWell(
                    key: const ValueKey('camp-search'),
                    customBorder: const StadiumBorder(),
                    onTap: () => _go(ChatSearchScreen(rooms: _rooms, onOpenRoom: _openFrom)),
                    child: SizedBox(
                      height: 44,
                      child: Row(
                        children: [
                          const SizedBox(width: 14),
                          Icon(NxI.magnifyingGlass, size: 20, color: cs.onSurfaceVariant),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              tr('ค้นหาข้อความ ช่อง คน และไฟล์'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: cs.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _MyStatusButton(onTap: () => showCampStatusSheet(context)),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 36,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  chip(CampView.all, 'หน้าหลัก'),
                  chip(CampView.unread, 'ยังไม่อ่าน', count: unread),
                  if (_v3) chip(CampView.mentions, '@กล่าวถึง', count: mentions),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---- body ----------------------------------------------------------------

  /// Slack-style horizontal cards with live counts (shell home).
  Widget _cards() {
    final c = campCatchUpRooms(_rooms, mentionCounts: _mentionCounts);
    String? n(int? v, String unit) => v == null ? null : (v == 0 ? tr('ไม่มี') : '$v $unit');
    final cards = <Widget>[
      CampShortcutCard(key: const ValueKey('camp-short-catchup'), icon: NxI.lightning, label: 'ตามให้ทัน', color: const Color(0xFFEF4444), sub: c.total == 0 ? tr('อ่านครบแล้ว') : '${c.total} ${tr('ห้องใหม่')}', hot: c.total > 0, onTap: _catchUp),
      CampShortcutCard(key: const ValueKey('camp-short-threads'), icon: NxI.chatsCircle, label: 'เธรด', color: const Color(0xFF6366F1), sub: n(_threadsNew, tr('ใหม่')), hot: (_threadsNew ?? 0) > 0, onTap: () => _go(CampThreadsScreen(rooms: _rooms))),
      CampShortcutCard(key: const ValueKey('camp-short-saved'), icon: NxI.bookmark, label: 'ไว้ทีหลัง', color: const Color(0xFFF59E0B), sub: n(_savedOpen, tr('รายการ')), onTap: () => _go(ChatSavedScreen(rooms: _rooms, onOpenRoom: _openFrom))),
      CampShortcutCard(key: const ValueKey('camp-short-drafts'), icon: NxI.pencilSimple, label: 'ร่างและส่งแล้ว', color: const Color(0xFF10B981), sub: _drafts == 0 ? tr('ไม่มีฉบับร่าง') : '${tr('ร่าง')} $_drafts', dot: _drafts > 0, onTap: () => _go(CampDraftsScreen(rooms: _rooms))),
      if (chatV4Of(context)) ...[
        CampShortcutCard(key: const ValueKey('camp-short-reminders'), icon: NxI.bell, label: 'เตือน', color: const Color(0xFFEC4899), sub: n(_remindersCount, tr('รายการ')), onTap: () => _go(ChatRemindersScreen(roomNames: _roomNames(), onOpen: _openReminder))),
        CampShortcutCard(key: const ValueKey('camp-short-scheduled'), icon: NxI.clock, label: 'ตั้งเวลาส่ง', color: const Color(0xFF8B5CF6), sub: n(_scheduledCount, tr('ข้อความ')), onTap: () => _go(ChatScheduledScreen(roomNames: _roomNames()))),
      ],
      CampShortcutCard(key: const ValueKey('camp-short-files'), icon: NxI.paperclip, label: 'ไฟล์', color: const Color(0xFF0EA5E9), sub: tr('ทุกห้อง'), onTap: () => _go(CampFilesScreen(rooms: _rooms))),
      CampShortcutCard(key: const ValueKey('camp-short-canvas'), icon: NxI.notePencil, label: 'Canvas', color: const Color(0xFF14B8A6), sub: _canvases.isEmpty ? null : '${_canvases.length} ${tr('หน้า')}', onTap: () => _go(CampCanvasScreen(roomNames: _roomNames()))),
    ];
    return SizedBox(
      height: 96,
      child: ListView.separated(
        key: const ValueKey('camp-cards'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
        itemCount: cards.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) => SizedBox(width: 128, child: cards[i]),
      ),
    );
  }

  Widget _shortcuts() {
    final mentionTotal = _mentionCounts.values.fold(0, (a, b) => a + b);
    final items = <Widget>[
      _Shortcut(
        key: const ValueKey('camp-short-threads'),
        icon: NxI.chatsCircle,
        label: 'เธรด',
        color: const Color(0xFF6366F1),
        onTap: () => _go(CampThreadsScreen(rooms: _rooms)),
      ),
      if (_v3)
        _Shortcut(
          key: const ValueKey('camp-short-activity'),
          icon: NxI.at,
          label: 'กิจกรรม',
          color: const Color(0xFFEF4444),
          badge: mentionTotal,
          onTap: () => _go(ChatActivityScreen(onOpenRoom: _openFrom)),
        ),
      _Shortcut(
        key: const ValueKey('camp-short-saved'),
        icon: NxI.bookmark,
        label: 'ไว้ทีหลัง',
        color: const Color(0xFFF59E0B),
        onTap: () => _go(ChatSavedScreen(rooms: _rooms, onOpenRoom: _openFrom)),
      ),
      _Shortcut(
        key: const ValueKey('camp-short-drafts'),
        icon: NxI.pencilSimple,
        label: 'ร่างและส่งแล้ว',
        color: const Color(0xFF10B981),
        badge: _drafts,
        onTap: () => _go(CampDraftsScreen(rooms: _rooms)),
      ),
      _Shortcut(
        key: const ValueKey('camp-short-team'),
        icon: NxI.users,
        label: 'ทีม',
        color: const Color(0xFF64748B),
        onTap: _team,
      ),
      _Shortcut(
        key: const ValueKey('camp-short-canvas'),
        icon: NxI.notePencil,
        label: 'Canvas',
        color: const Color(0xFF14B8A6),
        onTap: () => _go(CampCanvasScreen(roomNames: _roomNames())),
      ),
      _Shortcut(
        key: const ValueKey('camp-short-files'),
        icon: NxI.paperclip,
        label: 'ไฟล์',
        color: const Color(0xFF0EA5E9),
        onTap: () => _go(CampFilesScreen(rooms: _rooms)),
      ),
      if (chatV4Of(context)) ...[
        _Shortcut(
          key: const ValueKey('camp-short-scheduled'),
          icon: NxI.clock,
          label: 'ตั้งเวลาส่ง',
          color: const Color(0xFF8B5CF6),
          onTap: () => _go(ChatScheduledScreen(roomNames: _roomNames())),
        ),
        _Shortcut(
          key: const ValueKey('camp-short-reminders'),
          icon: NxI.bell,
          label: 'เตือน',
          color: const Color(0xFFEC4899),
          onTap: () => _go(ChatRemindersScreen(roomNames: _roomNames(), onOpen: _openReminder)),
        ),
      ],
    ];
    // Up to 5 share the width; more scroll sideways.
    if (items.length <= 5) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
        child: Row(children: [for (final w in items) Expanded(child: w)]),
      );
    }
    return SingleChildScrollView(
      key: const ValueKey('camp-shortcuts-scroll'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: Row(children: [for (final w in items) SizedBox(width: 76, child: w)]),
    );
  }

  Future<void> _saveSidebar() async {
    final cfg = _cfg;
    if (cfg == null) return;
    try {
      final saved = await _api.saveChatSidebar(cfg.toJson(expanded: _expanded));
      if (mounted) setState(() => _cfg = CampSidebarConfig(saved));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  void _toggleMore(String id) {
    setState(() => _expanded.contains(id) ? _expanded.remove(id) : _expanded.add(id));
    _saveSidebar();
  }

  /// New / edit a custom section (bottom sheet like the web dialog). [preselect]: "ย้ายไป → หมวดใหม่".
  Future<void> _sectionForm({CampSection? editing, String? preselect}) async {
    final cfg = _cfg ??= CampSidebarConfig({});
    final form = await showCampSectionSheet(context, rooms: _rooms, sections: cfg.sections, editing: editing, preselect: preselect);
    if (form == null || !mounted) return;
    setState(() {
      final sec = editing ?? CampSection(id: CampSidebarConfig.newId(), name: form.name);
      sec
        ..name = form.name
        ..emoji = form.emoji;
      if (editing != null) {
        cfg.sections.remove(editing);
        sec.roomIds = [];
      }
      form.top ? cfg.sections.insert(0, sec) : cfg.sections.add(sec);
      cfg.placeRooms(sec, form.roomIds);
    });
    await _saveSidebar();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(editing == null ? 'สร้างหมวดแล้ว' : 'บันทึกหมวดแล้ว'))));
  }

  Future<void> _sectionMenu(CampSection sec) async {
    final cs = Theme.of(context).colorScheme;
    final pick = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Text('${sec.emoji ?? ''} ${sec.name}'.trim(), style: Theme.of(ctx).textTheme.titleMedium)),
            ListTile(key: const ValueKey('camp-sec-edit'), leading: const Icon(NxI.pencilSimple), title: Text(tr('แก้ไขหมวด')), onTap: () => Navigator.pop(ctx, 'edit')),
            ListTile(key: const ValueKey('camp-sec-up'), leading: const Icon(NxI.arrowUp), title: Text(tr('เลื่อนขึ้น')), onTap: () => Navigator.pop(ctx, 'up')),
            ListTile(key: const ValueKey('camp-sec-down'), leading: const Icon(NxI.arrowDown), title: Text(tr('เลื่อนลง')), onTap: () => Navigator.pop(ctx, 'down')),
            ListTile(
              key: const ValueKey('camp-sec-delete'),
              leading: Icon(NxI.trash, color: cs.error),
              title: Text(tr('ลบหมวด'), style: TextStyle(color: cs.error)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (pick == null || !mounted || _cfg == null) return;
    final list = _cfg!.sections;
    final i = list.indexOf(sec);
    switch (pick) {
      case 'edit':
        return _sectionForm(editing: sec);
      case 'up' when i > 0:
        setState(() => list.insert(i - 1, list.removeAt(i)));
      case 'down' when i < list.length - 1:
        setState(() => list.insert(i + 1, list.removeAt(i)));
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('ลบหมวด "{}"?').replaceFirst('{}', sec.name)),
            content: Text(tr('ห้องในหมวดนี้จะกลับไปอยู่ในหมวดเดิม (ช่อง / ข้อความส่วนตัว) ห้องและข้อความไม่ถูกลบ')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
              FilledButton(key: const ValueKey('camp-confirm-ok'), style: FilledButton.styleFrom(backgroundColor: cs.error), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ลบหมวด'))),
            ],
          ),
        );
        if (ok != true || !mounted) return;
        setState(() => list.remove(sec));
      default:
        return;
    }
    await _saveSidebar();
  }

  Future<void> _moveToSection(Map<String, dynamic> r) async {
    final id = '${r['id']}';
    final cfg = _cfg ??= CampSidebarConfig({});
    final cur = cfg.sectionOf(id);
    final pick = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Text(tr('ย้ายไปหมวด'), style: Theme.of(ctx).textTheme.titleMedium)),
            for (final s in cfg.sections)
              ListTile(
                key: ValueKey('camp-move-${s.id}'),
                leading: Text(s.emoji ?? '📁', style: const TextStyle(fontSize: 18)),
                title: Text(s.name),
                trailing: s == cur ? const Icon(NxI.check) : null,
                onTap: () => Navigator.pop(ctx, s.id),
              ),
            ListTile(key: const ValueKey('camp-move-new'), leading: const Icon(NxI.plus), title: Text(tr('หมวดใหม่…')), onTap: () => Navigator.pop(ctx, '+')),
          ],
        ),
      ),
    );
    if (pick == null || !mounted) return;
    if (pick == '+') return _sectionForm(preselect: id);
    final target = cfg.sections.firstWhere((s) => s.id == pick);
    setState(() => cfg.placeRooms(target, [id]));
    await _saveSidebar();
  }

  Widget _section(
    String id,
    String title,
    List<Map<String, dynamic>> rooms, {
    VoidCallback? onAdd,
    String addTip = '',
    List<Widget> footer = const [],
    CampSection? custom,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final open = !_collapsed.contains(id);
    final unread = rooms.where((r) => chatUnread(r) > 0 && r['muted'] != true).length;
    final more = _expanded.contains(id);
    final view = campSectionRooms(rooms, expanded: more, selectedId: _sel == null ? null : '${_sel!['id']}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: ValueKey('camp-sec-$id'),
          // Shell home (Slack): the name opens the whole section; the chevron folds.
          onTap: _inShell
              ? () => _go(CampSectionScreen(title: custom != null ? title : tr(title), rooms: rooms, row: _row, onAdd: onAdd, addLabel: addTip))
              : () => setState(() => open ? _collapsed.add(id) : _collapsed.remove(id)),
          onLongPress: custom == null ? null : () => _sectionMenu(custom),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 4, 4),
            child: Row(
              children: [
                if (!_inShell) ...[
                  AnimatedRotation(
                    turns: open ? 0 : -0.25,
                    duration: const Duration(milliseconds: 150),
                    child: Icon(NxI.caretDown, size: 16, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(width: 6),
                ] else
                  const SizedBox(width: 4),
                if (custom?.emoji != null) ...[Text(custom!.emoji!, style: const TextStyle(fontSize: 15)), const SizedBox(width: 6)],
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(custom != null ? title : tr(title), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      ),
                      if (_inShell) Icon(NxI.caretRight, size: 15, color: cs.onSurfaceVariant),
                      if (!open && unread > 0) ...[
                        const SizedBox(width: 6),
                        Container(width: 7, height: 7, decoration: const BoxDecoration(color: campUnreadDot, shape: BoxShape.circle)),
                      ],
                    ],
                  ),
                ),
                if (custom != null)
                  IconButton(
                    key: ValueKey('camp-sec-menu-$id'),
                    visualDensity: VisualDensity.compact,
                    tooltip: tr('ตัวเลือกหมวด'),
                    icon: Icon(NxI.dotsThree, size: 18, color: cs.onSurfaceVariant),
                    onPressed: () => _sectionMenu(custom),
                  ),
                if (onAdd != null)
                  IconButton(
                    key: ValueKey('camp-add-$id'),
                    visualDensity: VisualDensity.compact,
                    tooltip: tr(addTip),
                    icon: Icon(NxI.plus, size: 18, color: cs.onSurfaceVariant),
                    onPressed: onAdd,
                  ),
                if (_inShell)
                  IconButton(
                    key: ValueKey('camp-fold-$id'),
                    visualDensity: VisualDensity.compact,
                    tooltip: tr(open ? 'ยุบ' : 'ขยาย'),
                    icon: AnimatedRotation(
                      turns: open ? 0 : 0.5,
                      duration: const Duration(milliseconds: 150),
                      child: Icon(NxI.caretUp, size: 16, color: cs.onSurfaceVariant),
                    ),
                    onPressed: () => setState(() => open ? _collapsed.add(id) : _collapsed.remove(id)),
                  ),
              ],
            ),
          ),
        ),
        // Collapsed: unread rooms stay visible (Slack does the same).
        if (!open)
          for (final r in rooms)
            if (chatUnread(r) > 0 && r['muted'] != true) _row(r),
        if (open) ...[
          for (final r in view.shown) _row(r),
          if (custom != null && rooms.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(44, 4, 16, 8),
              child: Text(tr('ยังไม่มีห้องในหมวดนี้ — กดค้างที่ห้องแล้วเลือก "ย้ายไปหมวด"'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ),
          if (view.hidden > 0)
            _actionRow('camp-sec-more-$id', NxI.caretDown, '${tr('แสดงเพิ่มเติม')} (${view.hidden})', () => _toggleMore(id))
          else if (more && rooms.length > campSectionTop)
            _actionRow('camp-sec-less-$id', NxI.caretUp, tr('แสดงน้อยลง'), () => _toggleMore(id)),
          ...footer,
        ],
      ],
    );
  }

  Widget _row(Map<String, dynamic> r) => CampRoomRow(
    key: ValueKey('camp-room-${r['id']}'),
    room: r,
    mentions: _mentionCounts['${r['id']}'] ?? 0,
    openCases: _crmCases['${r['id']}'],
    selected: _sel != null && '${_sel!['id']}' == '${r['id']}',
    onTap: () => _open(r),
    onLongPress: () => _roomMenu(r),
  );

  Widget _actionRow(String key, IconData icon, String label, VoidCallback onTap) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      key: ValueKey(key),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(7)),
              child: Icon(icon, size: 15, color: cs.onSurfaceVariant),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant))),
          ],
        ),
      ),
    );
  }

  /// Overseen channels minus any I have joined since the list loaded.
  List<Map<String, dynamic>> _overseenRooms(List<Map<String, dynamic>> mine) {
    if (_overseen.isEmpty) return const [];
    final ids = {for (final r in mine) '${r['id']}'};
    return [for (final r in _overseen) if (!ids.contains('${r['id']}')) r];
  }

  Widget _list(List<Map<String, dynamic>> all) {
    final cs = Theme.of(context).colorScheme;
    final sorted = chatSortRooms(all);
    final children = <Widget>[];
    if (_view == CampView.all && _inShell) {
      final g = campGroupRooms(sorted, _cfg);
      final mentionRooms = [for (final r in sorted) if ((_mentionCounts['${r['id']}'] ?? 0) > 0) r];
      // DMs live on their own tab; starred DMs stay with ติดดาว.
      children.addAll([
        _cards(),
        if (_aiOk) CampAiCatchUpCard(rooms: all),
        CampRecentCanvases(
          canvases: _canvases,
          roomNames: _roomNames(),
          onOpen: (c) => _go(CampCanvasPageScreen(canvasId: '${c['id']}')),
          onAll: () => _go(CampCanvasScreen(roomNames: _roomNames())),
        ),
        if (mentionRooms.isNotEmpty) _section('mentions', 'กล่าวถึง', mentionRooms),
        for (final (sec, list) in g.custom) _section('custom:${sec.id}', sec.name, list, custom: sec),
        if (g.starred.isNotEmpty) _section('starred', 'ติดดาว', g.starred),
        _section(
          'channels',
          'ช่อง',
          g.channels,
          onAdd: _newChannel,
          addTip: 'สร้างช่องใหม่',
          footer: [
            if (_v3) _actionRow('camp-browse-row', NxI.globe, 'เรียกดูช่องทั้งหมด', () => _go(const CampBrowseChannelsScreen())),
            _actionRow('camp-create-row', NxI.plus, 'สร้างช่องใหม่', _newChannel),
          ],
        ),
        if (_overseenRooms(all).isNotEmpty) _section('oversee', 'ทุกห้อง (Super Admin)', _overseenRooms(all)),
        if (_v3) _actionRow('camp-new-section', NxI.folderPlus, 'สร้างหมวดหมู่ใหม่', () => _sectionForm()),
      ]);
    } else if (_view == CampView.all) {
      final g = campGroupRooms(sorted, _cfg);
      final starred = g.starred, channels = g.channels, dms = g.dms;
      children.addAll([
        _shortcuts(),
        CampCatchUpCard(
          rooms: all,
          mentionCounts: _mentionCounts,
          me: context.read<AppConfig>().session.userId,
          onOpen: (r) => _open(r),
          onMarkRead: _markRead,
          onMarkAll: _markAllRead,
        ),
        CampOnlineStrip(users: _people, me: context.read<AppConfig>().session.userId, onDm: _dmUser, onTeam: _team),
        CampRecentCanvases(
          canvases: _canvases,
          roomNames: _roomNames(),
          onOpen: (c) => _go(CampCanvasPageScreen(canvasId: '${c['id']}')),
          onAll: () => _go(CampCanvasScreen(roomNames: _roomNames())),
        ),
        const SizedBox(height: 6),
        Divider(height: 1, indent: 16, endIndent: 16, color: cs.outlineVariant.withValues(alpha: 0.5)),
        for (final (sec, list) in g.custom) _section('custom:${sec.id}', sec.name, list, custom: sec),
        if (starred.isNotEmpty) _section('starred', 'ติดดาว', starred),
        _section(
          'channels',
          'ช่อง',
          channels,
          onAdd: _newChannel,
          addTip: 'สร้างช่องใหม่',
          footer: [
            if (_v3) _actionRow('camp-browse-row', NxI.globe, 'เรียกดูช่องทั้งหมด', () => _go(const CampBrowseChannelsScreen())),
            _actionRow('camp-create-row', NxI.plus, 'สร้างช่องใหม่', _newChannel),
          ],
        ),
        if (_overseenRooms(all).isNotEmpty) _section('oversee', 'ทุกห้อง (Super Admin)', _overseenRooms(all)),
        _section('dms', 'ข้อความส่วนตัว', dms, onAdd: _newDm, addTip: 'ข้อความส่วนตัวใหม่', footer: [_actionRow('camp-dm-row', NxI.userPlus, 'เริ่มคุยกับเพื่อนร่วมงาน', _newDm)]),
        if (_v3) _actionRow('camp-new-section', NxI.folderPlus, 'สร้างหมวดหมู่ใหม่', () => _sectionForm()),
      ]);
    } else {
      final q = ChatListQuery(filters: {_view == CampView.unread ? ChatFilter.unread : ChatFilter.mentions});
      final rooms = applyChatListQuery(all, q, mentionCounts: _mentionCounts);
      if (rooms.isEmpty) {
        children.add(
          _inShell
              ? CampEmptyState(
                  icon: NxI.checks,
                  title: _view == CampView.unread ? 'อ่านครบทุกช่องแล้ว 🎉' : 'ไม่มีการกล่าวถึงที่ยังไม่อ่าน',
                  text: 'ข้อความใหม่จะขึ้นที่นี่',
                  action: 'ดูทุกห้อง',
                  actionKey: const ValueKey('camp-unread-empty-all'),
                  onAction: () => setState(() => _view = CampView.all),
                )
              : Padding(
            padding: const EdgeInsets.all(40),
            child: Column(
              children: [
                Icon(NxI.checks, size: 44, color: cs.primary),
                const SizedBox(height: 10),
                Text(tr(_view == CampView.unread ? 'อ่านครบทุกช่องแล้ว 🎉' : 'ไม่มีการกล่าวถึงที่ยังไม่อ่าน'), textAlign: TextAlign.center),
              ],
            ),
          ),
        );
      } else {
        children.addAll([const SizedBox(height: 6), for (final r in rooms) _row(r)]);
      }
    }
    return NxRefresh(
      onRefresh: () async => _reload(),
      child: ListView(
        key: const ValueKey('camp-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: (_inShell ? 88 : 24) + MediaQuery.paddingOf(context).bottom),
        children: children,
      ),
    );
  }

  /// Shell home: "ยังไม่อ่าน" toggle (Slack) + compose.
  Widget _fabs() {
    final cs = Theme.of(context).colorScheme;
    final on = _view == CampView.unread;
    final unread = _rooms.where((r) => chatUnread(r) > 0 && r['muted'] != true).length;
    final label = on ? tr('ทั้งหมด') : (unread > 0 ? '${tr('ยังไม่อ่าน')} $unread' : tr('ยังไม่อ่าน'));
    return Padding(
      padding: const EdgeInsets.only(bottom: 72),
      // Narrow list (tablet split view / large text): the unread toggle drops
      // its label so the two buttons never overflow the list pane.
      child: LayoutBuilder(builder: (context, box) => box.maxWidth < 320 ? Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: label,
            child: Badge(
              isLabelVisible: !on && unread > 0,
              label: Text('$unread'),
              child: FloatingActionButton.small(
                key: const ValueKey('camp-unread-toggle'),
                heroTag: 'camp-unread-toggle',
                elevation: 2,
                backgroundColor: on ? cs.primary : cs.surfaceContainerHigh,
                foregroundColor: on ? cs.onPrimary : cs.onSurface,
                onPressed: () {
                  HapticFeedback.selectionClick();
                  setState(() => _view = on ? CampView.all : CampView.unread);
                },
                child: Icon(on ? NxI.x : NxI.envelope, size: 18),
              ),
            ),
          ),
          const SizedBox(width: 10),
          FloatingActionButton(
            key: const ValueKey('camp-compose'),
            heroTag: 'camp-compose',
            tooltip: tr('ข้อความใหม่'),
            onPressed: _composeMenu,
            child: const Icon(NxI.squarePen),
          ),
        ],
      ) : Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton.extended(
            key: const ValueKey('camp-unread-toggle'),
            heroTag: 'camp-unread-toggle',
            elevation: 2,
            shape: const StadiumBorder(),
            backgroundColor: on ? cs.primary : cs.surfaceContainerHigh,
            foregroundColor: on ? cs.onPrimary : cs.onSurface,
            icon: Icon(on ? NxI.x : NxI.envelope, size: 18),
            label: Text(label),
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _view = on ? CampView.all : CampView.unread);
            },
          ),
          const SizedBox(width: 10),
          FloatingActionButton(
            key: const ValueKey('camp-compose'),
            heroTag: 'camp-compose',
            tooltip: tr('ข้อความใหม่'),
            onPressed: _composeMenu,
            child: const Icon(NxI.squarePen),
          ),
        ],
      )),
    );
  }

  @override
  @override
  Widget build(BuildContext context) {
    return NxScrollScaffold(
      header: _header(),
      headerBottom: _inShell ? null : _headerBottom(),
      headerBottomHeight: _inShell ? 0 : 108,
      floatingActionButton: _inShell ? _fabs() : null,
      body: NxCachedFuture<List<Map<String, dynamic>>>(
        revision: _revision,
        load: () => _api.getChatRooms(),
        cacheKey: NxSwrCache.key('/api/chat/rooms'),
        persist: true,
        skeleton: NxSkeleton(
          key: const ValueKey('camp-skeleton'),
          child: NxSkeletonListView(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
            children: [for (var i = 0; i < 10; i++) NxSkeletonRow(style: NxSkelRowStyle.flat, leadingSize: 26, wide: i.isEven, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8))],
          ),
        ),
        builder: (context, loaded) {
          final all = [
            for (final r in loaded) {...r, ...?_overrides['${r['id']}']},
          ];
          if (_mentions.isNotEmpty) _mentionCounts = chatUnreadMentionCounts(_mentions, all);
          if (_rooms.length != all.length) {
            // The header chips count from this list.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(() {});
            });
          }
          _rooms = all;
          chatRememberRooms(all, chatRoomTitle);
          if (_inShell) {
            _hub.publish(all, _mentionCounts);
            _loadCrmCases(all);
          }
          // In the Camp shell the shell splits the screen (every tab opens rooms on the right).
          if (_inShell) return _list(all);
          final sel = _selected;
          return NxSplitView(
            onClose: () => setState(() => _selected = null),
            list: _list(all),
            detail: sel == null
                ? null
                : NxPaneHost(
                    key: ValueKey('camp-pane-${sel['id']}#$_selectedFocus'),
                    onPopRoot: () => setState(() => _selected = null),
                    child: CampChannelScreen(room: sel, embedded: true, focusMessageId: _selectedFocus),
                  ),
            empty: const CampPaneEmpty(),
          );
        },
      ),
    );
  }
}

/// A Slack-style sidebar row: `#` / lock / emoji / small avatar, bold when
/// unread, red @ badge, muted rooms dimmed.
/// The unread dot / badge colour (web `.camp-row-dot` #e5484d).
const campUnreadDot = Color(0xFFE5484D);

class CampRoomRow extends StatelessWidget {
  const CampRoomRow({super.key, required this.room, required this.onTap, this.onLongPress, this.mentions = 0, this.selected = false, this.openCases});
  final Map<String, dynamic> room;

  /// Open cases when the room is linked to a CRM record (null = not loaded / not linked).
  final int? openCases;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final int mentions;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final unread = chatUnread(room);
    final muted = room['muted'] == true;
    final bold = unread > 0 && !muted;
    final dm = chatRoomIsDm(room) || room['room_type'] == 'mpim';
    // number badge: @mentions, or the unread count of a direct message; otherwise a red dot after the name
    final count = mentions > 0 ? 0 : (dm && !muted ? unread : 0);
    final dot = unread > 0 && mentions == 0 && count == 0;
    final emoji = '${room['icon_emoji'] ?? ''}'.trim();
    final title = dm
        ? (chatRoomIsSelfDm(room, context.read<AppConfig>().session.userId) ? '${chatRoomTitle(room)} ${tr('(คุณ)')}' : chatRoomTitle(room))
        : chatRoomTitle(room).replaceFirst(RegExp(r'^#\s*'), '');
    final color = muted ? cs.onSurfaceVariant.withValues(alpha: 0.6) : (bold ? cs.onSurface : cs.onSurfaceVariant);
    Widget lead;
    final custom = dm ? null : campRoomCustomIcon(room, size: 18, resolveUrl: context.read<AppConfig>().apiClient.absoluteUrl, color: color);
    if (dm) {
      lead = SizedBox(width: 26, height: 26, child: ChatRoomAvatar(room: room, size: 26));
    } else if (custom != null && '${room['icon_type'] ?? ''}'.isNotEmpty) {
      lead = SizedBox(width: 26, child: Center(child: custom));
    } else if (emoji.isNotEmpty) {
      lead = SizedBox(
        width: 26,
        child: Text(emoji, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17)),
      );
    } else {
      lead = SizedBox(width: 26, child: Icon(campIsPrivate(room) ? NxI.lock : NxI.hash, size: 18, color: color));
    }
    final status = dm ? ChatPresence.instance.label(((room['peer'] is Map ? (room['peer'] as Map)['id'] : null) ?? room['peer_user_id'])?.toString()) : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Material(
        color: selected ? cs.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                lead,
                const SizedBox(width: 12),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: title,
                          style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w500, color: color),
                        ),
                        if (dot)
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Container(
                                key: ValueKey('camp-room-dot-${room['id']}'),
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(color: muted ? cs.outline : campUnreadDot, shape: BoxShape.circle),
                              ),
                            ),
                          ),
                        if (status != null)
                          TextSpan(
                            text: '  $status',
                            style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
                if ('${room['crm_related_label'] ?? ''}'.isNotEmpty && openCases != null) _CrmChip(id: '${room['id']}', label: '${room['crm_related_label']}', cases: openCases!),
                if (muted) Icon(NxI.bellSlash, size: 14, color: color),
                if (mentions > 0)
                  _Pill(key: ValueKey('camp-mention-${room['id']}'), text: '@$mentions', color: cs.error, on: cs.onError)
                else if (count > 0)
                  _Pill(key: ValueKey('camp-unread-${room['id']}'), text: count > 99 ? '99+' : '$count', color: campUnreadDot, on: Colors.white),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// CRM-linked room: customer / project name and open cases.
class _CrmChip extends StatelessWidget {
  const _CrmChip({required this.id, required this.label, required this.cases});
  final String id, label;
  final int cases;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hot = cases > 0;
    final fg = hot ? const Color(0xFFB45309) : cs.onSurfaceVariant;
    return Container(
      key: ValueKey('camp-room-crm-$id'),
      constraints: const BoxConstraints(maxWidth: 190),
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: hot ? const Color(0xFFF59E0B).withValues(alpha: 0.14) : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(NxI.briefcase, size: 11, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              hot ? '$label · $cases ${tr('เคส')}' : label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.text, required this.color, required this.on});
  final String text;
  final Color color, on;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(left: 6),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: on, fontWeight: FontWeight.w800),
    ),
  );
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({super.key, required this.icon, required this.label, required this.color, required this.onTap, this.badge = 0});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          children: [
            Badge(
              isLabelVisible: badge > 0,
              label: Text('$badge'),
              child: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, color: color, size: 22),
              ),
            ),
            const SizedBox(height: 6),
            Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium),
          ],
        ),
      ),
    );
  }
}

/// My avatar with presence; opens "ตั้งสถานะ".
class _MyStatusButton extends StatelessWidget {
  const _MyStatusButton({required this.onTap, this.size = 42});
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cfg = context.read<AppConfig>();
    final me = cfg.session.userId;
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: ChatPresence.instance,
      builder: (context, _) {
        final p = ChatPresence.instance.of(me);
        final away = p?['status'] == 'away';
        final hasType = ChatPresence.instance.label(me) != null;
        final emoji = ChatPresence.instance.emojiOf(me);
        final dnd = ChatPresence.instance.dndUntil(me) != null;
        return Tooltip(
          message: tr(ChatPresence.instance.label(me) ?? 'ตั้งสถานะ'),
          child: InkWell(
            key: const ValueKey('camp-my-status'),
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                NxAvatar(label: cfg.session.displayName ?? 'ฉัน', size: size, imageUrl: cfg.profileAvatarUrl),
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: Container(
                    width: 15,
                    height: 15,
                    decoration: BoxDecoration(
                      color: hasType ? Colors.amber.shade600 : (away ? cs.outline : Colors.green.shade600),
                      shape: BoxShape.circle,
                      border: Border.all(color: cs.surface, width: 2.5),
                    ),
                  ),
                ),
                if (emoji != null)
                  Positioned(
                    right: -6,
                    top: -6,
                    child: Container(
                      key: const ValueKey('camp-my-status-emoji'),
                      padding: const EdgeInsets.all(1.5),
                      decoration: BoxDecoration(color: cs.surface, shape: BoxShape.circle),
                      child: Text(emoji, style: const TextStyle(fontSize: 13)),
                    ),
                  ),
                if (dnd)
                  Positioned(
                    left: -4,
                    bottom: -3,
                    child: Container(
                      key: const ValueKey('camp-my-dnd'),
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(color: cs.surface, shape: BoxShape.circle),
                      child: Icon(NxI.bellSlash, size: 12, color: cs.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// "สวัสดีตอนเช้า, ชื่อ · สถานะ · ห้ามรบกวนถึง 13:00" under the workspace name.
class _GreetingLine extends StatelessWidget {
  const _GreetingLine();

  @override
  Widget build(BuildContext context) {
    final cfg = context.read<AppConfig>();
    final me = cfg.session.userId;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return ListenableBuilder(
      listenable: ChatPresence.instance,
      builder: (context, _) {
        final name = (cfg.session.displayName ?? '').trim().split(RegExp(r'\s+')).first;
        final parts = <String>[name.isEmpty ? tr(campGreeting()) : '${tr(campGreeting())}, $name'];
        final status = ChatPresence.instance.label(me);
        if (status != null) parts.add(status);
        final dnd = ChatPresence.instance.dndUntil(me);
        if (dnd != null) {
          final l = dnd.toLocal();
          parts.add('${tr('ห้ามรบกวนถึง')} ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}');
        }
        return Text(
          parts.join(' · '),
          key: const ValueKey('camp-greeting'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        );
      },
    );
  }
}
