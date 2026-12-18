import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/business_switch_reload.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/nx_breakpoint.dart';
import '../../core/nx_network.dart';
import '../../core/nx_page_route.dart';
import '../../core/omni/omni.dart';
import '../../services/api_client.dart';
import '../../services/realtime_service.dart';
import '../../services/unread_service.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_overlay_panel.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_split_view.dart';
import 'omni_conversation_screen.dart';
import 'omni_pickers.dart';
import 'omni_reports_screen.dart';
import '../../core/entity_display.dart';
import 'omni_search_screen.dart';
import 'omni_widgets.dart';

/// Omni Chat inbox: every customer chat (LINE / Messenger / Telegram) of the business.
/// Channel switcher, chips (all / unread / mine / unassigned) with live counts, filters, search,
/// swipe to take / pin, long press for quick actions, realtime updates, two panes on tablets.
class OmniInboxScreen extends StatefulWidget {
  const OmniInboxScreen({super.key, this.initialChannelId});

  /// `?ch=` of a link: open on that channel.
  final String? initialChannelId;

  @override
  State<OmniInboxScreen> createState() => _OmniInboxScreenState();
}

class _OmniInboxScreenState extends State<OmniInboxScreen> with ReloadOnBusinessSwitch {
  static const _pageSize = 100;

  List<OmniChannel> _channels = const [];
  final Map<String, Map<String, dynamic>> _botProfiles = {};
  List<OmniConversation> _list = const [];
  Map<OmniFilter, int>? _serverCounts;
  int? _nextOffset;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  String _channel = 'all';
  OmniFilter _filter = OmniFilter.all;
  OmniListOptions _options = const OmniListOptions();
  final _search = TextEditingController();
  String _query = '';
  bool _searching = false;
  String? _selectedId;
  final Set<String> _fresh = {}; // rows that just moved to the top (short highlight)
  final Map<String, String> _lastDirection = {}; // conversation → direction of its latest social:message
  final List<StreamSubscription<RealtimeEvent>> _subs = [];
  final _scroll = ScrollController();
  int _loadSeq = 0;
  OmniDeskSettings? _desk;
  bool _selecting = false;
  final Set<String> _picked = {};

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String? get _me => context.read<AppConfig>().session.userId;

  @override
  void initState() {
    super.initState();
    _channel = widget.initialChannelId ?? 'all';
    watchBusiness();
    NxNetwork.instance.ensureStarted();
    _subs
      ..add(RealtimeService.instance.on('social:message').listen(_onMessage))
      ..add(RealtimeService.instance.on('social:conversation_updated').listen(_onConversationUpdated))
      ..add(RealtimeService.instance.on(RealtimeService.connectedEvent).listen((_) => _load(quiet: true)));
    _scroll.addListener(_maybeLoadMore);
    _load();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void onBusinessSwitched() {
    setState(() {
      _list = const [];
      _channels = const [];
      _channel = 'all';
      _selectedId = null;
      _loading = true;
    });
    _load();
  }

  Future<void> _load({bool quiet = false}) async {
    final seq = ++_loadSeq;
    if (!quiet) setState(() => _error = null);
    try {
      final results = await Future.wait([
        _api.getOmniChannels(),
        _api.getOmniConversations(channelId: _channel, limit: _pageSize, status: _options.status),
        _api.getOmniSettings().then<Object?>((v) => v).catchError((_) => null),
      ]);
      if (!mounted || seq != _loadSeq) return;
      final page = results[1] as Map<String, dynamic>;
      setState(() {
        _channels = [for (final c in results[0] as List<Map<String, dynamic>>) OmniChannel(c)];
        _loadBotProfiles();
        if (results[2] is Map) _desk = OmniDeskSettings(Map<String, dynamic>.from(results[2] as Map));
        _list = [for (final c in page['list'] as List<Map<String, dynamic>>) OmniConversation(c)]..sort(omniCompare);
        _serverCounts = _countsOf(page['counts']);
        _nextOffset = page['next_offset'] is num ? (page['next_offset'] as num).toInt() : null;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  int? _closedCount;
  int? _overdueCount;

  Map<OmniFilter, int>? _countsOf(dynamic raw) {
    if (raw is! Map) return null;
    _closedCount = (raw['closed'] as num?)?.toInt();
    _overdueCount = (raw['overdue'] as num?)?.toInt();
    return {for (final f in OmniFilter.values) f: (raw[f.name] as num?)?.toInt() ?? 0};
  }

  void _maybeLoadMore() {
    if (_nextOffset == null || _loadingMore || !_scroll.hasClients) return;
    if (_scroll.position.extentAfter > 600) return;
    _loadMore();
  }

  Future<void> _loadMore() async {
    final offset = _nextOffset;
    if (offset == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _api.getOmniConversations(channelId: _channel, limit: _pageSize, offset: offset, status: _options.status);
      if (!mounted) return;
      final have = {for (final c in _list) c.id};
      setState(() {
        _list = [..._list, for (final c in page['list'] as List<Map<String, dynamic>>) if (!have.contains('${c['id']}')) OmniConversation(c)]..sort(omniCompare);
        _nextOffset = page['next_offset'] is num ? (page['next_offset'] as num).toInt() : null;
        _serverCounts = _countsOf(page['counts']) ?? _serverCounts;
      });
    } catch (_) {
      // Next scroll tries again.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  // ---- realtime

  void _onMessage(RealtimeEvent e) {
    final id = '${e.data['conversation_id'] ?? ''}';
    final m = e.data['message'];
    if (id.isNotEmpty && m is Map) _lastDirection[id] = '${m['direction'] ?? 'in'}';
  }

  void _onConversationUpdated(RealtimeEvent e) {
    if (!mounted) return;
    final conv = e.data['conversation'];
    if (conv is! Map) return;
    final id = '${conv['id'] ?? ''}';
    final channelId = '${conv['channel_id'] ?? e.data['channel_id'] ?? ''}';
    if (_channel != 'all' && channelId != _channel) return;
    final isMessage = conv.containsKey('last_message_at') || conv.containsKey('last_message_preview');
    final incoming = isMessage && _lastDirection.remove(id) != 'out';
    final known = _list.any((c) => c.id == id);
    // Platform / channel name for a brand-new conversation.
    final ch = _channels.where((c) => c.id == channelId).firstOrNull;
    final event = known || ch == null
        ? e.data
        : {
            ...e.data,
            'conversation': {...conv, 'platform': ch.platformId, 'channel_name': ch.name},
          };
    setState(() {
      _list = omniApplyConversationUpdate(_list, event, openConversationId: _selectedId ?? OmniOpenConversation.id, incoming: incoming);
      if (incoming) _fresh.add(id);
    });
    if (incoming) {
      Timer(const Duration(milliseconds: 1600), () {
        if (mounted) setState(() => _fresh.remove(id));
      });
    }
  }

  // ---- actions

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(t))));

  void _replace(OmniConversation c, Map<String, dynamic> patch) {
    setState(() {
      _list = [for (final x in _list) x.id == c.id ? OmniConversation({...x.raw, ...patch}) : x]..sort(omniCompare);
    });
  }

  Future<void> _patch(OmniConversation c, Map<String, dynamic> patch, {Map<String, dynamic>? local, String? done}) async {
    final before = c.raw;
    _replace(c, local ?? patch);
    try {
      final saved = await _api.patchOmniConversation(c.id, patch);
      if (!mounted) return;
      if (saved.isNotEmpty) _replace(c, {...saved, 'platform': c.platformId, 'channel_name': c.channelName});
      if (done != null) _snack(done);
    } catch (e) {
      if (!mounted) return;
      setState(() => _list = [for (final x in _list) x.id == c.id ? OmniConversation(before) : x]..sort(omniCompare));
      _snack(formatApiError(e));
    }
  }

  Future<void> _takeIt(OmniConversation c) async {
    final s = context.read<AppConfig>().session;
    HapticFeedback.mediumImpact();
    await _patch(c, {'assigned_user_id': int.tryParse(s.userId ?? '') ?? s.userId, 'assigned_user_name': s.displayName}, done: 'รับเรื่องแล้ว');
  }

  Future<void> _togglePin(OmniConversation c) async {
    HapticFeedback.selectionClick();
    final pin = !c.pinned;
    await _patch(c, {'pinned': pin}, local: {'pinned_at': pin ? DateTime.now().toIso8601String() : null});
  }

  Future<void> _markRead(OmniConversation c) async {
    _replace(c, {'unread_count': 0});
    try {
      // Opening the newest page is what marks a conversation read on the server.
      await _api.getOmniMessages(c.id, limit: 1);
      OmniUnread.instance.refreshSoon();
    } catch (e) {
      // Put the badge back so it matches the server, and say why.
      if (!mounted) return;
      _replace(c, {'unread_count': c.unread});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${tr('ทำเครื่องหมายว่าอ่านแล้วไม่สำเร็จ')} — ${tr(formatApiError(e))}')));
    }
  }

  Future<void> _open(OmniConversation c) async {
    HapticFeedback.selectionClick();
    _replace(c, {'unread_count': 0});
    if (NxBreakpoint.of(context).twoPane) {
      setState(() => _selectedId = c.id);
      return;
    }
    await nxPush<void>(context, OmniConversationScreen(conversationId: c.id, initial: c.raw));
    if (mounted) _load(quiet: true);
  }

  void _togglePick(OmniConversation c) {
    HapticFeedback.selectionClick();
    setState(() => _picked.contains(c.id) ? _picked.remove(c.id) : _picked.add(c.id));
  }

  void _toggleSelecting() => setState(() {
        _selecting = !_selecting;
        _picked.clear();
      });

  /// One change for every picked chat (POST /conversations/bulk), shown at once, reloaded after.
  Future<void> _bulk(Map<String, dynamic> patch, Map<String, dynamic> local, String done) async {
    final ids = _picked.toList();
    if (ids.isEmpty) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _list = [for (final x in _list) ids.contains(x.id) ? OmniConversation({...x.raw, ...local}) : x]..sort(omniCompare);
      _selecting = false;
      _picked.clear();
    });
    try {
      final n = await _api.bulkOmniConversations(ids, patch);
      _snack('$done ($n)');
      OmniUnread.instance.refreshSoon();
    } catch (e) {
      _snack(formatApiError(e));
    }
    if (mounted) _load(quiet: true);
  }

  Future<void> _bulkAssign() async {
    final s = context.read<AppConfig>().session;
    List<Map<String, dynamic>> users;
    try {
      users = await _api.getUsers(limit: 200);
    } catch (e) {
      _snack(formatApiError(e));
      return;
    }
    if (!mounted) return;
    final pick = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.6,
        child: ListView(children: [
          ListTile(key: const ValueKey('omni-bulk-me'), leading: const Icon(NxI.userCheck), title: Text(tr('ฉันเอง')), onTap: () => Navigator.pop(ctx, {'id': s.userId, 'name': s.displayName})),
          for (final u in users)
            if ('${u['id']}' != s.userId)
              ListTile(key: ValueKey('omni-bulk-user-${u['id']}'), leading: const Icon(NxI.user), title: Text(userDisplayName(u)), onTap: () => Navigator.pop(ctx, {'id': '${u['id']}', 'name': userDisplayName(u)})),
        ]),
      ),
    );
    if (pick == null) return;
    final id = int.tryParse('${pick['id']}') ?? pick['id'];
    await _bulk({'assigned_user_id': id, 'assigned_user_name': pick['name']}, {'assigned_user_id': id, 'assigned_user_name': pick['name']}, 'มอบหมายแล้ว');
  }

  Future<void> _bulkClose() async {
    final reason = await showOmniCloseReasonPicker(context, _desk?.closeReasons ?? const ['ขายได้', 'ไม่สนใจ', 'แก้ปัญหาแล้ว', 'อื่น ๆ']);
    if (reason == null) return;
    final patch = {'status': 'closed', if (reason.isNotEmpty) 'close_reason': reason};
    await _bulk(patch, patch, 'ปิดเรื่องแล้ว');
  }

  Future<void> _bulkLabel() async {
    final labels = [for (final l in _desk?.labels ?? const <({String name, Color? color})>[]) l.name];
    if (labels.isEmpty) {
      _snack('ยังไม่มีป้ายกำกับ — ตั้งได้ที่ ช่องทาง › ตั้งค่า Help desk');
      return;
    }
    final pick = await showModalBottomSheet<(String, bool)>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final l in labels)
            ListTile(
              key: ValueKey('omni-bulk-label-$l'),
              leading: NxDot(size: 12, color: _desk?.colorOf(l)),
              title: Text(l),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                TextButton(onPressed: () => Navigator.pop(ctx, (l, false)), child: Text(tr('เอาออก'))),
                FilledButton.tonal(key: ValueKey('omni-bulk-label-add-$l'), onPressed: () => Navigator.pop(ctx, (l, true)), child: Text(tr('ติดป้าย'))),
              ]),
            ),
        ]),
      ),
    );
    if (pick == null) return;
    final (label, add) = pick;
    await _bulk(add ? {'labels_add': [label]} : {'labels_remove': [label]}, const {}, add ? 'ติดป้ายแล้ว' : 'เอาป้ายออกแล้ว');
  }

  Widget _bulkBar() {
    final cs = Theme.of(context).colorScheme;
    final n = _picked.length;
    Widget act(String key, IconData icon, String label, VoidCallback? onTap) => Expanded(
          child: InkWell(
            key: ValueKey('omni-bulk-$key'),
            onTap: n == 0 ? null : onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, color: n == 0 ? cs.onSurfaceVariant : cs.primary),
                const SizedBox(height: 2),
                Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
              ]),
            ),
          ),
        );
    return Material(
      key: const ValueKey('omni-bulk-bar'),
      elevation: 8,
      color: cs.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
            child: Row(children: [
              Text('${tr('เลือกแล้ว')} $n', style: const TextStyle(fontWeight: FontWeight.w700)),
              const Spacer(),
              TextButton(onPressed: () => setState(() => _picked.addAll(_visible.map((c) => c.id))), child: Text(tr('เลือกทั้งหมด'))),
            ]),
          ),
          Row(children: [
            act('assign', NxI.userCheck, 'มอบหมาย', _bulkAssign),
            act('close', NxI.archive, 'ปิดเรื่อง', _bulkClose),
            act('read', NxI.checks, 'อ่านแล้ว', () => _bulk({'read': true}, {'unread_count': 0}, 'ทำเป็นอ่านแล้ว')),
            act('label', NxI.tag, 'ป้ายกำกับ', _bulkLabel),
          ]),
        ]),
      ),
    );
  }

  Future<void> _quickActions(OmniConversation c) async {
    HapticFeedback.mediumImpact();
    final mine = c.isMine(_me);
    // The last few messages, without marking the chat read.
    final recent = _api.getOmniMessages(c.id, limit: 4, peek: true).then((p) => [for (final m in p['list'] as List<Map<String, dynamic>>) OmniMessage(m)]);
    final pick = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: Row(children: [
                OmniAvatar(conversation: c, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c.name, style: theme.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(c.preview.isEmpty ? '—' : c.preview, maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                  ]),
                ),
              ]),
            ),
            FutureBuilder<List<OmniMessage>>(
              future: recent,
              builder: (ctx, snap) {
                final list = snap.data ?? const <OmniMessage>[];
                if (snap.connectionState != ConnectionState.done) {
                  return const Padding(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6), child: LinearProgressIndicator(minHeight: 2));
                }
                if (list.isEmpty) return const SizedBox.shrink();
                final cs = theme.colorScheme;
                return Container(
                  key: const ValueKey('omni-qa-preview'),
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(14)),
                  child: Column(children: [
                    for (final m in list)
                      Align(
                        alignment: m.outgoing ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 2),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          constraints: const BoxConstraints(maxWidth: 260),
                          decoration: BoxDecoration(
                            color: m.outgoing ? c.platform.color : cs.surface,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            m.text.isNotEmpty ? m.text : tr(omniKindLabel(m.type)),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: m.outgoing ? Colors.white : cs.onSurface),
                          ),
                        ),
                      ),
                  ]),
                );
              },
            ),
            ListTile(key: const ValueKey('omni-qa-open'), leading: const Icon(NxI.chatCircle), title: Text(tr('เปิดแชท')), onTap: () => Navigator.pop(ctx, 'open')),
            if (!mine) ListTile(key: const ValueKey('omni-qa-take'), leading: const Icon(NxI.userCheck), title: Text(tr('รับเรื่องเอง')), onTap: () => Navigator.pop(ctx, 'take')),
            ListTile(
              key: const ValueKey('omni-qa-pin'),
              leading: Icon(c.pinned ? NxI.pushPinSlash : NxI.pushPin),
              title: Text(tr(c.pinned ? 'เลิกปักหมุด' : 'ปักหมุดไว้บนสุด')),
              onTap: () => Navigator.pop(ctx, 'pin'),
            ),
            ListTile(
              key: const ValueKey('omni-qa-status'),
              leading: Icon(c.isClosed ? NxI.arrowsClockwise : NxI.archive),
              title: Text(tr(c.isClosed ? 'เปิดเรื่องอีกครั้ง' : 'ปิดเรื่อง')),
              onTap: () => Navigator.pop(ctx, 'status'),
            ),
            if (c.unread > 0) ListTile(key: const ValueKey('omni-qa-read'), leading: const Icon(NxI.checks), title: Text(tr('ทำเครื่องหมายว่าอ่านแล้ว')), onTap: () => Navigator.pop(ctx, 'read')),
          ]),
        );
      },
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'open':
        await _open(c);
      case 'take':
        await _takeIt(c);
      case 'pin':
        await _togglePin(c);
      case 'read':
        await _markRead(c);
      case 'status':
        HapticFeedback.mediumImpact();
        if (c.isClosed) {
          await _patch(c, {'status': 'open'}, done: 'เปิดเรื่องอีกครั้งแล้ว');
        } else {
          final reason = await showOmniCloseReasonPicker(context, _desk?.closeReasons ?? const ['ขายได้', 'ไม่สนใจ', 'แก้ปัญหาแล้ว', 'อื่น ๆ']);
          if (reason == null) return;
          await _patch(c, {'status': 'closed', if (reason.isNotEmpty) 'close_reason': reason}, done: 'ปิดเรื่องแล้ว');
        }
        // Leaves the current tab (active ↔ closed).
        if (mounted && !_options.accepts(_list.firstWhere((x) => x.id == c.id, orElse: () => c))) setState(() {});
    }
  }

  Future<void> _openFilters() async {
    final platforms = {for (final c in _channels) c.platformId}.toList()..sort();
    final next = await showModalBottomSheet<OmniListOptions>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => OmniFilterSheet(initial: _options, platforms: platforms, labels: [for (final l in _desk?.labels ?? const <({String name, Color? color})>[]) l.name]),
    );
    if (next != null && mounted) _setOptions(next);
  }

  void _setOptions(OmniListOptions next) {
    final reload = next.status != _options.status;
    setState(() {
      _options = next;
      if (reload) {
        _loading = true;
        _list = const [];
      }
    });
    if (reload) _load();
  }

  void _pickChannel(String id) {
    if (id == _channel) return;
    HapticFeedback.selectionClick();
    setState(() {
      _channel = id;
      _loading = true;
      _list = const [];
    });
    _load();
  }

  // ---- build

  List<OmniConversation> get _visible {
    final me = _me;
    return [
      for (final c in _list)
        if (omniMatches(c, _filter, me) && _options.accepts(c) && omniTextMatch(c, _query)) c,
    ];
  }

  /// LINE / Telegram bot pictures + names for the channel bar (once per channel).
  void _loadBotProfiles() {
    for (final ch in _channels) {
      if (!ch.hasBotProfile || _botProfiles.containsKey(ch.id)) continue;
      _botProfiles[ch.id] = const {};
      _api.getOmniBotProfile(ch.id).then((p) {
        if (mounted && p.isNotEmpty) setState(() => _botProfiles[ch.id] = p);
      }).catchError((Object _) {});
    }
  }

  Widget _channelLead(OmniChannel ch) {
    final cs = Theme.of(context).colorScheme;
    final pic = ch.pictureUrl(_botProfiles[ch.id]);
    final dot = switch (ch.connection) { 'error' => cs.error, 'online' => const Color(0xFF22C55E), _ => const Color(0xFFF59E0B) };
    return SizedBox(
      width: 24,
      height: 24,
      child: Stack(clipBehavior: Clip.none, children: [
        if (pic != null && pic.startsWith('http'))
          CircleAvatar(radius: 12, backgroundColor: ch.platform.color.withValues(alpha: 0.15), backgroundImage: NetworkImage(pic), onBackgroundImageError: (_, _) {})
        else
          Center(child: OmniPlatformBadge(platform: ch.platform, size: 18)),
        if (pic != null && pic.startsWith('http')) Positioned(right: -4, bottom: -3, child: OmniPlatformBadge(platform: ch.platform, size: 11)),
        Positioned(
          left: -2,
          top: -2,
          child: Container(
            key: ValueKey('omni-channel-status-${ch.id}-${ch.connection}'),
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 1.5)),
          ),
        ),
      ]),
    );
  }

  Widget _channelBar() {
    final cs = Theme.of(context).colorScheme;
    final totalUnread = _channels.fold<int>(0, (s, c) => s + c.unreadConversations);
    Widget chip(String id, String label, {OmniPlatform? platform, OmniChannel? channel, int unread = 0}) {
      final selected = _channel == id;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: AnimatedContainer(
          duration: nxMotion(context, 200),
          decoration: BoxDecoration(
            color: selected ? (platform?.color ?? cs.primary).withValues(alpha: 0.14) : cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: selected ? (platform?.color ?? cs.primary) : Colors.transparent, width: 1.4),
          ),
          child: InkWell(
            key: ValueKey('omni-channel-$id'),
            borderRadius: BorderRadius.circular(20),
            onTap: () => _pickChannel(id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (channel != null) ...[_channelLead(channel), const SizedBox(width: 8)] else if (platform != null) ...[OmniPlatformBadge(platform: platform, size: 16), const SizedBox(width: 6)] else ...[
                  Icon(NxI.chatsCircle, size: 16, color: selected ? cs.primary : cs.onSurfaceVariant),
                  const SizedBox(width: 6),
                ],
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w500, fontSize: 13)),
                ),
                if (unread > 0) ...[const SizedBox(width: 6), OmniCountPill(count: unread, color: platform?.color ?? cs.primary)],
              ]),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 44,
      child: ListView(
        key: const ValueKey('omni-channel-bar'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          chip('all', tr('ทุกช่องทาง'), unread: totalUnread),
          for (final ch in _channels) chip(ch.id, ch.displayName(_botProfiles[ch.id]), platform: ch.platform, channel: ch, unread: ch.unreadConversations),
        ],
      ),
    );
  }

  Widget _filterBar() {
    final cs = Theme.of(context).colorScheme;
    final counts = _serverCounts ?? omniCounts(_list, _me);
    return SizedBox(
      height: 44,
      child: ListView(
        key: const ValueKey('omni-filter-bar'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        children: [
          for (final f in OmniFilter.values)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('omni-filter-${f.name}'),
                label: Text('${tr(f.label)}${(counts[f] ?? 0) > 0 ? '  ${counts[f]}' : ''}'),
                selected: _filter == f,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                labelPadding: const EdgeInsets.symmetric(horizontal: 8),
                labelStyle: const TextStyle(fontSize: 13),
                onSelected: (_) {
                  HapticFeedback.selectionClick();
                  setState(() => _filter = f);
                },
              ),
            ),
          if ((_overdueCount ?? 0) > 0 || _options.overdueOnly)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilterChip(
                key: const ValueKey('omni-filter-overdue'),
                avatar: Icon(NxI.clock, size: 16, color: cs.error),
                label: Text('${tr('เกินเวลา')}${(_overdueCount ?? 0) > 0 ? '  $_overdueCount' : ''}'),
                selected: _options.overdueOnly,
                showCheckmark: false,
                selectedColor: cs.errorContainer,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                labelStyle: TextStyle(fontSize: 13, color: cs.error, fontWeight: FontWeight.w600),
                onSelected: (v) => _setOptions(_options.copyWith(overdueOnly: v)),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: FilterChip(
              key: const ValueKey('omni-filter-closed'),
              avatar: Icon(NxI.archive, size: 16, color: _options.status == 'closed' ? cs.primary : cs.onSurfaceVariant),
              label: Text('${tr('ปิดแล้ว')}${(_closedCount ?? 0) > 0 ? '  $_closedCount' : ''}'),
              selected: _options.status == 'closed',
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              labelStyle: const TextStyle(fontSize: 13),
              onSelected: (v) => _setOptions(_options.copyWith(status: v ? 'closed' : 'active', overdueOnly: false)),
            ),
          ),
          Badge(
            isLabelVisible: _options.activeCount > 0,
            label: Text('${_options.activeCount}'),
            child: ActionChip(
              key: const ValueKey('omni-filter-more'),
              avatar: Icon(NxI.listFilter, size: 16, color: _options.isDefault ? cs.onSurfaceVariant : cs.primary),
              label: Text(tr('ตัวกรอง')),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              labelStyle: const TextStyle(fontSize: 13),
              onPressed: _openFilters,
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty() {
    final cs = Theme.of(context).colorScheme;
    final (icon, title, body) = _channels.isEmpty && !_loading
        ? (NxI.plug, 'ยังไม่ได้เชื่อมช่องทาง', 'เชื่อม LINE OA, Facebook Page หรือ Telegram บนเว็บ แล้วแชทลูกค้าจะมาอยู่ที่นี่')
        : switch (_filter) {
            OmniFilter.unread => (NxI.checks, 'อ่านครบแล้ว', 'ไม่มีแชทที่ยังไม่อ่าน'),
            OmniFilter.mine => (NxI.userCheck, 'ยังไม่มีแชทของคุณ', 'กด "รับเรื่อง" ที่แชทลูกค้าเพื่อดูแลเอง'),
            OmniFilter.unassigned => (NxI.users, 'ทุกแชทมีผู้รับแล้ว', 'ไม่มีแชทที่รอคนรับเรื่อง'),
            OmniFilter.all => (NxI.chatsCircle, _query.isNotEmpty || !_options.isDefault ? 'ไม่พบแชท' : 'ยังไม่มีแชทลูกค้า', 'เมื่อลูกค้าทักมา แชทจะขึ้นที่นี่ทันที'),
          };
    return Padding(
      key: const ValueKey('omni-empty'),
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 32),
      child: Column(children: [
        Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primary.withValues(alpha: 0.1)),
          child: Icon(icon, size: 34, color: cs.primary),
        ),
        const SizedBox(height: 14),
        Text(tr(title), style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
        const SizedBox(height: 6),
        Text(tr(body), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant), textAlign: TextAlign.center),
        if (_channels.isEmpty && !_loading) ...[
          const SizedBox(height: 16),
          OutlinedButton.icon(
            key: const ValueKey('omni-empty-channels'),
            onPressed: () => context.push(AppRoutes.omniChannels),
            icon: const Icon(NxI.plug, size: 18),
            label: Text(tr('ดูช่องทาง')),
          ),
        ],
      ]),
    );
  }

  Widget _row(OmniConversation c) {
    final me = _me;
    final mine = c.isMine(me);
    final tile = OmniConversationTile(
      key: ValueKey('omni-conv-${c.id}'),
      conversation: c,
      me: me,
      selected: _selecting ? _picked.contains(c.id) : _selectedId == c.id,
      fresh: _fresh.contains(c.id),
      desk: _desk,
      onTap: _selecting ? () => _togglePick(c) : () => _open(c),
      onLongPress: _selecting ? () => _togglePick(c) : () => _quickActions(c),
    );
    if (_selecting) {
      return Row(children: [
        Checkbox(key: ValueKey('omni-pick-${c.id}'), value: _picked.contains(c.id), onChanged: (_) => _togglePick(c)),
        Expanded(child: tile),
      ]);
    }
    // Swipe right: take it (or mark read when it is already mine); left: pin / unpin.
    return Dismissible(
      key: ValueKey('omni-swipe-${c.id}'),
      direction: DismissDirection.horizontal,
      dismissThresholds: const {DismissDirection.startToEnd: 0.28, DismissDirection.endToStart: 0.28},
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.startToEnd) {
          if (mine) {
            await _markRead(c);
          } else {
            await _takeIt(c);
          }
        } else {
          await _togglePin(c);
        }
        return false;
      },
      background: OmniSwipeBackground(
        alignment: Alignment.centerLeft,
        color: mine ? const Color(0xFF0EA5E9) : const Color(0xFF16A34A),
        icon: mine ? NxI.checks : NxI.userCheck,
        label: mine ? 'อ่านแล้ว' : 'รับเรื่อง',
      ),
      secondaryBackground: OmniSwipeBackground(
        alignment: Alignment.centerRight,
        color: const Color(0xFFF59E0B),
        icon: c.pinned ? NxI.pushPinSlash : NxI.pushPin,
        label: c.pinned ? 'เลิกปักหมุด' : 'ปักหมุด',
      ),
      child: tile,
    );
  }

  Widget _skeleton() => NxSkeleton(
        key: const ValueKey('omni-inbox-skeleton'),
        child: NxSkeletonListView(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
          children: [
            for (var i = 0; i < 9; i++)
              NxSkeletonRow(
                style: NxSkelRowStyle.flat,
                leadingSize: 52,
                trailing: NxSkelTrailing.timeBadge,
                wide: i.isEven,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              ),
          ],
        ),
      );

  Widget _errorView() => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(NxI.warningCircle, size: 40, color: Theme.of(context).colorScheme.error),
            const SizedBox(height: 10),
            Text(formatApiError(_error!), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: () {
              setState(() => _loading = true);
              _load();
            }, child: Text(tr('ลองใหม่'))),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final unreadChats = omniTotalUnread(_list);
    final selected = _selectedId == null ? null : _list.where((c) => c.id == _selectedId).firstOrNull;
    final list = NxRefresh(
      onRefresh: _load,
      child: ListView.builder(
        key: const ValueKey('omni-inbox-list'),
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 96),
        itemCount: visible.isEmpty ? 1 : visible.length + (_nextOffset != null ? 1 : 0),
        itemBuilder: (context, i) {
          if (visible.isEmpty) return _empty();
          if (i >= visible.length) {
            return const Padding(padding: EdgeInsets.all(16), child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))));
          }
          return _row(visible[i]);
        },
      ),
    );
    final body = Column(children: [
      ValueListenableBuilder<bool>(
        valueListenable: NxNetwork.instance.online,
        builder: (context, online, _) => AnimatedSize(
          duration: nxMotion(context, 200),
          child: online ? const SizedBox(width: double.infinity) : const OmniOfflineBanner(),
        ),
      ),
      AnimatedSize(
        duration: nxMotion(context, 180),
        child: _searching
            ? Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                child: TextField(
                  key: const ValueKey('omni-search'),
                  controller: _search,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: tr('ค้นหาชื่อลูกค้า ข้อความล่าสุด'),
                    prefixIcon: const Icon(NxI.magnifyingGlass),
                    isDense: true,
                    suffixIcon: IconButton(
                      tooltip: tr('ค้นหาในข้อความทั้งหมด'),
                      icon: const Icon(NxI.textAlignLeft),
                      onPressed: () => nxPush<void>(context, OmniSearchScreen(initialQuery: _query, channelId: _channel)),
                    ),
                  ),
                ),
              )
            : const SizedBox(width: double.infinity),
      ),
      _channelBar(),
      _filterBar(),
      Expanded(
        child: _loading && _list.isEmpty
            ? _skeleton()
            : _error != null && _list.isEmpty
                ? _errorView()
                : list,
      ),
         if (_selecting) _bulkBar(),
    ]);
    return NxScrollScaffold(
      header: NxAppHeader(
        title: 'Omni Chat',
        subtitle: unreadChats > 0 ? '$unreadChats ${tr('แชทยังไม่อ่าน')}' : null,
        actions: [
          IconButton(
            key: const ValueKey('omni-select-toggle'),
            tooltip: tr(_selecting ? 'เลิกเลือก' : 'เลือกหลายแชท'),
            icon: Icon(_selecting ? NxI.x : NxI.listChecks),
            onPressed: _toggleSelecting,
          ),
          IconButton(
            key: const ValueKey('omni-open-reports'),
            tooltip: tr('รายงาน'),
            icon: const Icon(NxI.chartBar),
            onPressed: () => nxPush<void>(context, const OmniReportsScreen()),
          ),
          IconButton(
            key: const ValueKey('omni-search-toggle'),
            tooltip: tr('ค้นหา'),
            icon: Icon(_searching ? NxI.x : NxI.magnifyingGlass),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) {
                _search.clear();
                _query = '';
              }
            }),
          ),
          IconButton(
            key: const ValueKey('omni-open-channels'),
            tooltip: tr('ช่องทาง'),
            icon: const Icon(NxI.plug),
            onPressed: () => context.push(AppRoutes.omniChannels),
          ),
        ],
      ),
      body: NxSplitView(
        onClose: () => setState(() => _selectedId = null),
        list: body,
        detail: selected == null
            ? null
            // Own navigator: customer profile, media, CRM pages opened from
            // the chat stay in the right pane instead of covering the list.
            : NxPaneHost(
                key: ValueKey('omni-detail-${selected.id}'),
                onPopRoot: () => setState(() => _selectedId = null),
                child: OmniConversationScreen(
                  conversationId: selected.id,
                  initial: selected.raw,
                  embedded: true,
                  onChanged: (raw) => _replace(selected, raw),
                ),
              ),
        empty: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(NxI.chatsCircle, size: 48, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(height: 8),
            Text(tr('เลือกแชทลูกค้าทางซ้าย')),
          ]),
        ),
      ),
    );
  }
}

/// Filter sheet: platform, 1:1 / groups, pinned, chatbot, hide unfollowed.
class OmniFilterSheet extends StatefulWidget {
  const OmniFilterSheet({super.key, required this.initial, required this.platforms, this.labels = const []});
  final OmniListOptions initial;
  final List<String> platforms;
  final List<String> labels;

  @override
  State<OmniFilterSheet> createState() => _OmniFilterSheetState();
}

class _OmniFilterSheetState extends State<OmniFilterSheet> {
  late OmniListOptions _o = widget.initial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget section(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 14, 4, 6), child: Text(tr(t), style: theme.textTheme.labelLarge));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(tr('ตัวกรองแชท'), style: theme.textTheme.titleMedium)),
            TextButton(onPressed: () => setState(() => _o = OmniListOptions(status: _o.status)), child: Text(tr('ล้าง'))),
          ]),
          if (widget.platforms.length > 1) ...[
            section('แพลตฟอร์ม'),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final p in widget.platforms)
                FilterChip(
                  key: ValueKey('omni-filter-platform-$p'),
                  avatar: OmniPlatformBadge(platform: OmniPlatform.of(p), size: 16),
                  label: Text(OmniPlatform.of(p).label),
                  selected: _o.platform == p,
                  onSelected: (v) => setState(() => _o = v ? _o.copyWith(platform: p) : _o.copyWith(clearPlatform: true)),
                ),
            ]),
          ],
          section('ประเภทแชท'),
          Wrap(spacing: 8, children: [
            for (final (k, l) in kOmniCategories)
              FilterChip(
                key: ValueKey('omni-filter-thread-$k'),
                label: Text(tr(l)),
                selected: _o.threadType == k,
                onSelected: (v) => setState(() => _o = v ? _o.copyWith(threadType: k) : _o.copyWith(clearThread: true)),
              ),
          ]),
          if (widget.labels.isNotEmpty) ...[
            section('ป้ายกำกับ'),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final l in widget.labels)
                FilterChip(
                  key: ValueKey('omni-filter-label-$l'),
                  label: Text(l),
                  selected: _o.label == l,
                  onSelected: (v) => setState(() => _o = v ? _o.copyWith(label: l) : _o.copyWith(clearLabel: true)),
                ),
            ]),
          ],
          const SizedBox(height: 6),
          SwitchListTile(
            key: const ValueKey('omni-filter-pinned'),
            contentPadding: EdgeInsets.zero,
            title: Text(tr('เฉพาะที่ปักหมุด')),
            value: _o.pinnedOnly,
            onChanged: (v) => setState(() => _o = _o.copyWith(pinnedOnly: v)),
          ),
          SwitchListTile(
            key: const ValueKey('omni-filter-bot'),
            contentPadding: EdgeInsets.zero,
            title: Text(tr('เฉพาะที่บอทกำลังตอบ')),
            value: _o.chatbotOnly,
            onChanged: (v) => setState(() => _o = _o.copyWith(chatbotOnly: v)),
          ),
          SwitchListTile(
            key: const ValueKey('omni-filter-unfollowed'),
            contentPadding: EdgeInsets.zero,
            title: Text(tr('ซ่อนลูกค้าที่บล็อก/เลิกติดตาม')),
            value: _o.hideUnfollowed,
            onChanged: (v) => setState(() => _o = _o.copyWith(hideUnfollowed: v)),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(key: const ValueKey('omni-filter-apply'), onPressed: () => Navigator.pop(context, _o), child: Text(tr('ใช้ตัวกรอง'))),
          ),
        ]),
      ),
    );
  }
}

/// Day label for the list (today = time) — re-exported for tests.
String omniListTime(DateTime? d) => d == null ? '' : chatRoomTime(d.toIso8601String());
