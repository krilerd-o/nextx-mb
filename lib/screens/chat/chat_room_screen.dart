import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/camp_doc.dart';
import '../../core/chat_format.dart';
import '../../core/chat_merge.dart';
import '../../core/chat_upload_jobs.dart';
import '../../core/chat_upload_plan.dart';
import '../../core/entity_display.dart';
import '../../core/error_reporting.dart';
import '../../core/i18n.dart';
import '../../core/menu_access.dart';
import '../../core/nx_page_route.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../services/chat_outbox.dart';
import '../../services/chat_presence.dart';
import '../../services/realtime_service.dart';
import '../../services/unread_service.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import 'room/chat_call_hooks.dart';
import 'room/chat_composer.dart';
import 'room/chat_media.dart';
import 'room/chat_message_actions.dart';
import '../comm_ai/call_summary_bubble.dart';
import '../comm_ai/chat_summary_sheet.dart';
import 'room/chat_message_bubble.dart';
import 'room/chat_room_info_screen.dart';
import 'room/chat_task_sheet.dart';
import 'room/chat_v4.dart';
import 'chat_search_screen.dart';
import '../camp/camp_customer.dart';
import '../camp/camp_canvas.dart' show CampCanvasScreen, campCanvasInternalLink, campCanvasSubtitle;
import 'room/camp_composer_sheets.dart' show CampPickItem;
import '../camp/camp_sheets.dart' show showCampStatusSheet;
import 'home/chat_list_widgets.dart' show ChatRoomAvatar;

/// A chat room (or one thread when [threadRoot] is set): Slack/LINE-like bubbles for every message type,
/// long press actions, swipe to reply, rich composer, calls from the header.
class ChatRoomScreen extends StatefulWidget {
  const ChatRoomScreen({super.key, required this.room, this.embedded = false, this.threadRoot, this.focusMessageId, this.sourceUi = 'community-chat', this.topStrip});
  final Map<String, dynamic> room;
  final bool embedded;
  final Map<String, dynamic>? threadRoot;

  /// Camp: a tools strip under the header (canvas, bookmarks, files…), not in threads.
  final Widget Function(BuildContext context, Map<String, dynamic> room)? topStrip;
  final String? focusMessageId;

  /// `community-chat` (แชททีม) or `camp`: where the web opens notification links.
  final String sourceUi;

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final Map<String, GlobalKey> _keys = {};
  List<Map<String, dynamic>> _messages = [];
  List<Map<String, dynamic>> _pins = [];
  List<Map<String, dynamic>> _members = [];
  Map<String, List<String>> _readers = {};
  final Map<String, String> _typing = {};
  final Map<String, Timer> _typingExpiry = {};
  StreamSubscription<RealtimeEvent>? _sub;
  StreamSubscription<({String clientMsgId, String roomId, Map<String, dynamic> message})>? _outboxSub;
  Timer? _typingDebounce;
  bool _iAmTyping = false;
  bool _loading = true;
  bool _loadingOlder = false;
  bool _hasOlder = true;
  bool _sending = false;
  Map<String, dynamic>? _editing;
  Map<String, dynamic>? _replyTo;

  /// Choosing messages to open a case from (Camp, like the web selection bar).
  bool _selecting = false;
  List<String> _sel = const [];
  String? _highlight;
  late Map<String, dynamic> _room = {...widget.room};
  // can_manage: room admin / creator / business owner-admin / superadmin (channels only — server decides)
  bool get _canManage => _room['can_manage'] == true;
  // superadmin reading a channel they have not joined: read + manage, join to post
  bool get _overseen => _room['overseen'] == true;
  bool _joining = false;

  /// Sends in flight / failed (shown at the bottom with a retry), by local id.
  final List<Map<String, dynamic>> _pending = [];
  var _localSeq = 0;

  /// "ข้อความใหม่" line: above the first message that was unread on open.
  String? _firstUnreadId;
  late final int _unreadOnOpen = chatUnread(widget.room);

  /// Scrolled up reading history: show "jump to latest" with new messages since.
  bool _awayFromBottom = false;
  int _newWhileAway = 0;

  /// A window around an older message is open (deep link / jump): newer pages load on the way down.
  bool _hasNewer = false;
  bool _loadingNewer = false;

  /// "Mark unread" was used: stop marking read while reading on, until I send or reopen.
  bool _noMarkRead = false;

  /// "↑ N new messages" pill: shown while the "New" divider is above the screen.
  bool _unreadPillHidden = false;
  bool _dividerOnScreen = false;
  bool? _dividerAbove;
  final _dividerKey = GlobalKey();
  final _listAreaKey = GlobalKey();

  /// Upload progress text ("ส่งไฟล์ 1/3").
  String? _uploading;

  String get _id => strId(widget.room['id']);
  String? get _me => context.read<AppConfig>().session.userId;
  String get _scope => context.read<AppConfig>().businessScope;
  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _isThread => widget.threadRoot != null;

  /// Camp shows Slack-style flat rows; Team Chat keeps bubbles.
  bool get _flat => widget.sourceUi == 'camp';

  /// Thread replies: also post the reply to the channel (Slack's checkbox).
  bool _alsoToChannel = false;

  String? _memberName(String userId) {
    for (final m in _members) {
      if ('${m['user_id']}' == userId) return chatSenderName(m);
    }
    for (final m in _messages) {
      if ('${m['user_id']}' == userId) return chatSenderName(m);
    }
    return null;
  }
  bool get _v4 => chatV4Of(context);
  bool get _canCase => widget.sourceUi == 'camp' && !_isThread && MenuAccess.allow(context.read<AppConfig>().session, MenuAccess.caseKey);

  void _startSelect(Map<String, dynamic> m) {
    HapticFeedback.selectionClick();
    setState(() {
      _selecting = true;
      _replyTo = null;
      _editing = null;
      _sel = campSelectableMessage(m) ? ['${m['id']}'] : const [];
    });
  }

  void _exitSelect() => setState(() {
        _selecting = false;
        _sel = const [];
      });

  void _toggleSel(Map<String, dynamic> m) {
    if (!campSelectableMessage(m)) return;
    final id = '${m['id']}';
    if (!_sel.contains(id) && _sel.length >= kCampMaxSelectedMessages) {
      _snack('เลือกได้สูงสุด $kCampMaxSelectedMessages ข้อความ');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _sel = _sel.contains(id) ? [for (final x in _sel) if (x != id) x] : [..._sel, id]);
  }

  Future<void> _caseFromSelection() async {
    final picked = {..._sel};
    final list = [for (final m in _messages) if (picked.contains('${m['id']}') && campSelectableMessage(m)) m];
    if (list.isEmpty) return;
    final made = await openCampCaseCreate(context, room: _room, messages: list, nameOf: (m) => _memberName('${m['user_id']}') ?? chatSenderName(m));
    if (made != null && mounted) _exitSelect();
  }

  /// "ชื่อ: ข้อความ" per chosen message, like the web's copy.
  Future<void> _copySelection() async {
    final picked = {..._sel};
    final text = [
      for (final m in _messages)
        if (picked.contains('${m['id']}')) '${_memberName('${m['user_id']}') ?? chatSenderName(m)}: ${campCasePlain(m)}',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('คัดลอก ${picked.length} ข้อความแล้ว'))));
    _exitSelect();
  }

  Future<void> _openCustomer() => nxPush<void>(context, CampCustomerScreen(room: _room, onChanged: (r) => setState(() => _room = {..._room, ...r})));
  String? get _threadId => widget.threadRoot?['id']?.toString();

  @override
  void initState() {
    super.initState();
    if (!_isThread) {
      RealtimeService.instance.joinChatRoom(_id);
      // Opening the room reads its notifications (bell + app badge), like the web.
      unawaited(UnreadNotifications.instance.markReadByLink(_api, const ['/camp', '/community-chat'], _id));
    }
    _draftApi = _api;
    _sub = RealtimeService.instance.events.listen(_onEvent);
    // Messages kept on the phone (typed offline / app closed mid-send) come back and go out again.
    ChatOutbox.instance.attach(_api, _scope);
    _outboxSub = ChatOutbox.instance.sent.listen(_onOutboxSent);
    unawaited(_restoreOutbox());
    _scroll.addListener(_onScroll);
    _controller.addListener(_onTextChanged);
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadScheduledCount();
      unawaited(_resumeUploadJob());
      if (_v4) unawaited(_api.ensureChatFileToken().then((_) => mounted ? setState(() {}) : null));
    });
    _api.getChatRoomMembers(_id).then((m) {
      if (mounted) setState(() => _members = m);
    }).catchError((Object _) {});
    if (!_isThread && !chatRoomIsDm(_room)) unawaited(_loadRoomDetail());
  }

  /// `can_manage` + `overseen` from GET /rooms/:id (the list row may be older or missing them).
  Future<void> _loadRoomDetail() async {
    try {
      final r = await _api.getChatRoomDetail(_id);
      if (!mounted || r.isEmpty) return;
      setState(() => _room = {..._room, 'can_manage': r['can_manage'] == true, 'overseen': r['overseen'] == true});
    } catch (_) {}
  }

  Future<void> _joinOverseen() async {
    setState(() => _joining = true);
    try {
      await _api.joinChatChannel(_id);
      if (!mounted) return;
      setState(() => _room = {..._room, 'overseen': false, 'my_role': 'member'});
      _api.getChatRoomMembers(_id).then((m) {
        if (mounted) setState(() => _members = m);
      }).catchError((Object _) {});
    } catch (e) {
      _snack(formatApiError(e));
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _outboxSub?.cancel();
    _typingDebounce?.cancel();
    // A pending draft sync goes out now (the composer saves on dispose, before this).
    _draftSync?.cancel();
    _draftFlush?.call();
    for (final t in _typingExpiry.values) {
      t.cancel();
    }
    if (_iAmTyping) RealtimeService.instance.typing(_id, active: false);
    if (!_isThread) RealtimeService.instance.leaveChatRoom(_id);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _belongsHere(Map<String, dynamic> m) {
    final root = m['thread_root_id']?.toString();
    if (_isThread) return root == _threadId || '${m['id']}' == _threadId;
    return root == null || root.isEmpty || root == 'null';
  }

  // ---- realtime -----------------------------------------------------------

  void _onEvent(RealtimeEvent e) {
    if (!mounted) return;
    final forRoom = e.roomId == null || e.roomId == _id;
    switch (e.type) {
      case 'new_message':
        if (e.roomId != _id) return;
        if (!_belongsHere(e.data)) {
          // a reply in a thread → bump the root's reply count
          if (!_isThread && e.data['thread_root_id'] != null) {
            setState(() => _messages = bumpChatThreadRoot(_messages, e.data, _me));
          }
          return;
        }
        final nearBottom = _isNearBottom();
        final fresh = !_messages.any((m) => '${m['id']}' == '${e.data['id']}');
        if (_hasNewer) {
          if (fresh && !isOwnChatMessage(e.data, _me)) setState(() => _newWhileAway++);
          return;
        }
        setState(() {
          _messages = upsertChatMessage(_messages, fillChatSender(e.data, _messages));
          if (fresh && !nearBottom && !isOwnChatMessage(e.data, _me)) _newWhileAway++;
        });
        final id = e.data['id']?.toString();
        if (id != null && !_isThread) _markRead(id);
        if (nearBottom || isOwnChatMessage(e.data, _me)) _scrollToBottom();
      case 'message_edited':
        if (!forRoom) return;
        setState(() => _messages = upsertChatMessage(_messages, e.data));
      case 'message_deleted':
        if (!forRoom) return;
        final id = e.data['id']?.toString() ?? e.data['message_id']?.toString();
        setState(() => _messages = [for (final m in _messages) '${m['id']}' == id ? {...m, 'deleted_at': DateTime.now().toIso8601String(), 'body': ''} : m]);
      case 'message_reaction':
        if (e.roomId == _id) _refreshLatest();
      case 'user_typing':
        final uid = e.data['user_id']?.toString();
        if (uid == null || uid == _me) return;
        _typingExpiry[uid]?.cancel();
        _typingExpiry[uid] = Timer(const Duration(seconds: 6), () {
          if (mounted) setState(() => _typing.remove(uid));
        });
        setState(() => _typing[uid] = e.data['display_name']?.toString() ?? 'มีคน');
      case 'read_receipt':
        final uid = e.data['user_id']?.toString();
        final mid = e.data['message_id']?.toString();
        if (uid == null || mid == null) return;
        setState(() => _readers = applyReadReceipt(_readers, _messages, uid, mid));
      case 'user_stopped_typing':
        final uid = e.data['user_id']?.toString();
        if (uid != null && _typing.containsKey(uid)) setState(() => _typing.remove(uid));
      case 'room_cleared':
        // cleared here or on another device / by a room admin → empty now, then load what is left
        if (e.roomId != _id) return;
        setState(() {
          _messages = const [];
          _hasOlder = false;
        });
        _load(focus: false);
    }
  }

  void _onTextChanged() {
    final has = _controller.text.trim().isNotEmpty;
    if (has && !_iAmTyping) {
      _iAmTyping = true;
      RealtimeService.instance.typing(_id, active: true);
    }
    _typingDebounce?.cancel();
    _typingDebounce = Timer(const Duration(seconds: 3), () {
      if (_iAmTyping) {
        _iAmTyping = false;
        RealtimeService.instance.typing(_id, active: false);
      }
    });
  }

  // ---- loading ------------------------------------------------------------

  // The message list is a reversed ListView.builder: offset 0 is the newest message at the
  // bottom, and older pages are added at the far (top) end without moving what is on screen.

  bool _isNearBottom() {
    if (!_scroll.hasClients) return true;
    return _scroll.offset < 160;
  }

  void _scrollToBottom({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      if (jump) {
        _scroll.jumpTo(0);
      } else {
        _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  void _onScroll() {
    _checkDivider();
    final away = _scroll.hasClients && _scroll.offset > 400;
    if (away != _awayFromBottom) {
      setState(() {
        _awayFromBottom = away;
        if (!away && !_hasNewer) _newWhileAway = 0;
      });
    }
    if (_isThread) return;
    if (_scroll.hasClients && _scroll.position.maxScrollExtent - _scroll.offset < 80 && !_loadingOlder && _hasOlder && !_loading) _loadOlder();
    if (_scroll.hasClients && _scroll.offset < 80 && _hasNewer && !_loadingNewer && !_loading) _loadNewer();
  }

  /// Is the "New" divider on screen right now? (the unread pill shows while it is above)
  void _checkDivider() {
    if (!mounted) return;
    var on = false;
    var above = _dividerAbove;
    final box = _dividerKey.currentContext?.findRenderObject();
    final area = _listAreaKey.currentContext?.findRenderObject();
    if (box is RenderBox && area is RenderBox && box.attached && box.hasSize && area.hasSize) {
      final top = box.localToGlobal(Offset.zero, ancestor: area).dy;
      on = top + box.size.height > 0 && top < area.size.height;
      above = top + box.size.height <= 0;
    } else if (area is RenderBox && area.hasSize && _firstUnreadId != null) {
      // not built (far off screen): it is older than what is shown
      above ??= true;
    }
    if (on != _dividerOnScreen || above != _dividerAbove) {
      setState(() {
        _dividerOnScreen = on;
        _dividerAbove = above;
      });
    }
  }

  void _markRead(String messageId) {
    // Not while an older window is open (it would move my read point back) or after "mark unread".
    if (_noMarkRead || _hasNewer) return;
    RealtimeService.instance.markRead(_id, messageId);
    _api.markChatRead(_id, messageId).catchError((Object e) => debugPrint('[chat] mark read: $e'));
    ChatUnread.instance.refreshSoon();
  }

  Future<void> _load({bool focus = true}) async {
    final focusId = focus ? widget.focusMessageId : null;
    try {
      if (focusId != null && !_isThread) {
        // Deep link to a message: open the window around it (it may be far back).
        final page = await _api.getChatMessageWindow(_id, limit: 50, focusMessageId: focusId);
        if (!mounted) return;
        setState(() {
          _messages = page.items;
          _readers = page.readers;
          _loading = false;
          _hasOlder = page.hasMoreBefore;
          _hasNewer = page.hasMoreAfter;
        });
        if (!_hasNewer && page.items.isNotEmpty) _markRead('${page.items.last['id']}');
        WidgetsBinding.instance.addPostFrameCallback((_) => _jumpTo(focusId));
        _loadPins();
        return;
      }
      if (_isThread) {
        final list = await _api.getChatThread(_id, _threadId!);
        if (!mounted) return;
        setState(() {
          _messages = list;
          _loading = false;
          _hasOlder = false;
        });
        _scrollToBottom(jump: true);
        return;
      }
      final page = await _api.getChatMessagesPage(_id, limit: 50);
      final list = page.items;
      if (!mounted) return;
      setState(() {
        _messages = list;
        _readers = page.readers;
        _loading = false;
        _hasOlder = list.length >= 50;
        _hasNewer = false;
        if (_unreadOnOpen > 0 && list.isNotEmpty) {
          final others = [for (final m in list) if (!isOwnChatMessage(m, _me)) m];
          final i = others.length - _unreadOnOpen;
          _firstUnreadId = i <= 0 ? '${others.isEmpty ? list.first['id'] : others.first['id']}' : '${others[i]['id']}';
        }
      });
      final lastId = list.isEmpty ? null : list.last['id']?.toString();
      if (lastId != null) _markRead(lastId);
      if (focus && widget.focusMessageId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _jumpTo(widget.focusMessageId!));
      } else {
        _scrollToBottom(jump: true);
      }
      _loadPins();
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _snack(formatApiError(e));
    }
  }

  Future<void> _loadPins() async {
    try {
      final pins = await _api.getChatPins(_id);
      if (mounted) setState(() => _pins = pins);
    } catch (_) {
      // Pins need the Mongo chat store; older servers do not have them.
    }
  }

  bool _isPinned(Map<String, dynamic> m) => _pins.any((p) => p['message_id']?.toString() == m['id']?.toString());

  Future<void> _refreshLatest() async {
    try {
      final list = _isThread ? await _api.getChatThread(_id, _threadId!) : (await _api.getChatMessagesPage(_id, limit: 50)).items;
      if (!mounted) return;
      var merged = _messages;
      final known = {for (final m in merged) '${m['id']}'};
      for (final m in list) {
        // While an older window is open only refresh what is on screen.
        if (_hasNewer && !known.contains('${m['id']}')) continue;
        merged = upsertChatMessage(merged, m);
      }
      setState(() => _messages = merged);
    } catch (e, s) {
      ErrorReporting.report(e, s);
    }
  }

  Future<void> _loadOlder() async {
    if (_messages.isEmpty) return;
    setState(() => _loadingOlder = true);
    final before = _messages.first['created_at']?.toString();
    try {
      final list = await _api.getChatMessages(_id, limit: 50, before: before);
      if (!mounted) return;
      var merged = _messages;
      for (final m in list) {
        merged = upsertChatMessage(merged, m);
      }
      // Reversed list: the older page lands above, the visible messages stay put.
      setState(() {
        _messages = merged;
        _hasOlder = list.length >= 50;
        _loadingOlder = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<void> _loadNewer() async {
    if (_messages.isEmpty) return;
    setState(() => _loadingNewer = true);
    try {
      final page = await _api.getChatMessageWindow(_id, limit: 50, after: _messages.last['created_at']?.toString());
      if (!mounted) return;
      var merged = _messages;
      for (final m in page.items) {
        merged = upsertChatMessage(merged, m);
      }
      setState(() {
        _messages = merged;
        _hasNewer = page.hasMoreAfter && page.items.isNotEmpty;
        _loadingNewer = false;
        if (!_hasNewer) _newWhileAway = 0;
      });
      if (!_hasNewer && merged.isNotEmpty) _markRead('${merged.last['id']}');
    } catch (e) {
      if (mounted) setState(() => _loadingNewer = false);
    }
  }

  /// "↓": back to the newest messages (reloads when an older window is open).
  Future<void> _toLatest() async {
    setState(() => _newWhileAway = 0);
    if (_hasNewer) {
      setState(() => _loading = true);
      await _load(focus: false);
      return;
    }
    _scrollToBottom();
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr(text)), duration: const Duration(seconds: 2)));
  }

  Future<void> _jumpTo(String id) async {
    var index = _messages.indexWhere((m) => '${m['id']}' == id);
    if (index < 0 && !_isThread) {
      // Not loaded: open the window around it.
      try {
        setState(() => _loading = true);
        final page = await _api.getChatMessageWindow(_id, limit: 50, focusMessageId: id);
        if (!mounted) return;
        setState(() {
          if (page.items.any((m) => '${m['id']}' == id)) {
            _messages = page.items;
            _readers = page.readers;
            _hasOlder = page.hasMoreBefore;
            _hasNewer = page.hasMoreAfter;
          }
          _loading = false;
        });
      } catch (e) {
        if (mounted) setState(() => _loading = false);
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      index = _messages.indexWhere((m) => '${m['id']}' == id);
    }
    // The list only builds what is near the screen: bring a far message's row into the
    // built range first (estimate from its position, a few passes), then reveal it.
    for (var pass = 0; pass < 6 && index >= 0 && _keys[id]?.currentContext == null && _scroll.hasClients; pass++) {
      final pos = _scroll.position;
      final fromBottom = (_messages.length - 1 - index) / (_messages.length <= 1 ? 1 : _messages.length - 1);
      final target = (pos.maxScrollExtent * fromBottom).clamp(0.0, pos.maxScrollExtent);
      if ((target - pos.pixels).abs() < 1 && pass > 0) break;
      _scroll.jumpTo(target);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final ctx = _keys[id]?.currentContext;
    if (ctx == null || !ctx.mounted) {
      _snack('ข้อความนี้อยู่ก่อนหน้า — เลื่อนขึ้นเพื่อดู');
      return;
    }
    await Scrollable.ensureVisible(ctx, alignment: 0.4, duration: const Duration(milliseconds: 300));
    if (!mounted) return;
    setState(() => _highlight = id);
    Future.delayed(const Duration(milliseconds: 1800), () {
      if (mounted && _highlight == id) setState(() => _highlight = null);
    });
  }

  // ---- send ---------------------------------------------------------------

  /// `@name` picks (plain composer) and `@[id:name]` chips (rich composer) → body + mention ids.
  ({String body, List<int> ids}) _encodeMentions(String text, Map<String, String> mentions) {
    final enc = chatEncodeMentions(text, mentions);
    return (body: enc.body, ids: {...enc.ids, ...campMentionIdsOf(enc.body)}.toList());
  }

  /// Web addMissingMembers: someone mentioned from outside the room is added before sending.
  Future<void> _addMentionedToRoom(List<int> ids) async {
    if (chatRoomIsDm(_room) || _members.isEmpty) return;
    final inRoom = {for (final m in _members) '${m['user_id']}'};
    final add = [for (final id in ids) if (!inRoom.contains('$id') && '$id' != _me) '$id'];
    if (add.isEmpty) return;
    for (final uid in add) {
      try {
        await _api.addChatRoomMember(_id, uid);
      } catch (_) {}
    }
    try {
      final m = await _api.getChatRoomMembers(_id);
      if (mounted) setState(() => _members = m);
    } catch (_) {}
  }

  Future<void> _send(String text, Map<String, String> mentions, {List<Map<String, dynamic>>? attachments}) async {
    if (text.trim().isEmpty && (attachments == null || attachments.isEmpty)) return;
    setState(() => _sending = true);
    try {
      final editing = _editing;
      if (editing != null) {
        final updated = await _api.editChatMessage(_id, '${editing['id']}', text);
        if (!mounted) return;
        setState(() {
          _messages = upsertChatMessage(_messages, {...editing, ...updated, 'body': text, 'edited_at': updated['edited_at'] ?? DateTime.now().toIso8601String()});
          _editing = null;
        });
        _controller.clear();
      } else {
        _noMarkRead = false;
        if (_hasNewer) await _toLatest();
        if (!mounted) return;
        final enc = _encodeMentions(text, mentions);
        await _addMentionedToRoom(enc.ids);
        if (!mounted) return;
        final reply = _replyTo;
        // Shows at once (clock); the server copy replaces it. On failure it
        // stays with "ส่งไม่สำเร็จ · ลองใหม่" instead of losing the text.
        final local = <String, dynamic>{
          '_local_id': 'l${++_localSeq}',
          // kept for retries: a send whose answer was lost is not stored twice
          'client_msg_id': 'mb-${_me ?? 0}-${DateTime.now().microsecondsSinceEpoch}-$_localSeq',
          '_status': 'sending',
          'body': enc.body,
          'display': text,
          'mention_ids': enc.ids,
          'reply_to_id': reply?['id']?.toString(),
          'attachments': attachments ?? const <Map<String, dynamic>>[],
          'also_to_channel': _isThread && _alsoToChannel,
          'room_id': _id,
          'thread_root_id': _threadId,
          'source_ui': widget.sourceUi,
          'scope': _scope,
        };
        setState(() {
          _pending.add(local);
          _replyTo = null;
        });
        _controller.clear();
        _scrollToBottom();
        // Kept on the phone until the server has it (survives an app restart).
        await ChatOutbox.instance.save(local);
        await _deliver(local, reply: reply);
      }
    } catch (e) {
      _snack(formatApiError(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deliver(Map<String, dynamic> local, {Map<String, dynamic>? reply}) async {
    try {
      final sent = await ChatOutbox.instance.send(_api, local);
      if (!mounted) return;
      setState(() {
        _pending.removeWhere((p) => p['_local_id'] == local['_local_id']);
        if (sent['id'] != null) {
          final withReply = reply == null ? sent : {...sent, 'reply_to': sent['reply_to'] ?? {...reply, 'sender_name': chatSenderName(reply)}};
          _messages = upsertChatMessage(_messages, fillChatSender({'user_id': _me, ...withReply}, _messages));
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // No network: it stays queued and goes out by itself when the phone is back online.
        local['_status'] = ChatOutbox.isNetworkError(e) ? 'queued' : 'failed';
        local['_error'] = formatApiError(e);
      });
    }
  }

  /// Kept messages of this room (from before the app restarted) back in the list, then resent.
  Future<void> _restoreOutbox() async {
    final kept = await ChatOutbox.instance.forRoom(_scope, _id, threadRootId: _threadId);
    if (!mounted || kept.isEmpty) return;
    final fresh = <Map<String, dynamic>>[];
    setState(() {
      for (final k in kept) {
        if (_pending.any((p) => p['client_msg_id'] == k['client_msg_id'])) continue;
        final local = <String, dynamic>{
          ...k,
          '_local_id': 'l${++_localSeq}',
          '_status': k['refused'] == true ? 'failed' : 'sending',
          'attachments': k['attachments'] is List ? [for (final a in k['attachments'] as List) if (a is Map) Map<String, dynamic>.from(a)] : const <Map<String, dynamic>>[],
        };
        _pending.add(local);
        if (k['refused'] != true) fresh.add(local);
      }
    });
    for (final local in fresh) {
      if (!ChatOutbox.instance.isSending('${local['client_msg_id']}')) await _deliver(local);
    }
  }

  /// A kept message of this room went out in the background (network back / reconnect).
  void _onOutboxSent(({String clientMsgId, String roomId, Map<String, dynamic> message}) s) {
    if (!mounted || s.roomId != _id) return;
    final i = _pending.indexWhere((p) => p['client_msg_id'] == s.clientMsgId);
    if (i < 0) return;
    setState(() {
      _pending.removeAt(i);
      if (s.message['id'] != null && _belongsHere(s.message)) {
        _messages = upsertChatMessage(_messages, fillChatSender({'user_id': _me, ...s.message}, _messages));
      }
    });
  }

  Future<void> _retry(Map<String, dynamic> local) async {
    setState(() => local['_status'] = 'sending');
    await ChatOutbox.instance.save({...local, 'refused': false});
    await _deliver(local);
  }

  /// Photos/videos get a preview (remove some, add a caption) before upload.
  Future<void> _pickedFiles(List<ChatPickedFile> files) async {
    if (!files.any(chatPickedIsMedia)) return _sendFiles(files);
    final r = await showChatMediaPreview(context, files, roomName: chatRoomTitle(_room));
    if (r == null || r.files.isEmpty || !mounted) return;
    await _sendFiles(r.files, text: r.caption);
  }

  String get _jobKey => ChatUploadJobs.key(_scope, _id, _threadId);

  /// Files that were still uploading when the app was closed: carry on now (big files continue
  /// from the bytes the server already has). Files the phone has cleaned away since are named.
  Future<void> _resumeUploadJob() async {
    final key = _jobKey;
    if (ChatUploadJobs.running.contains(key)) return;
    final job = await ChatUploadJobs.load(key);
    if (job == null || !mounted || ChatUploadJobs.running.contains(key)) return;
    final present = [for (final f in job.files) if (f.available) f];
    final missing = [for (final f in job.files) if (!f.available) f.name];
    if (missing.isNotEmpty) _snack('${tr('ไฟล์ไม่อยู่ในเครื่องแล้ว ส่งต่อไม่ได้')}: ${missing.join(', ')}');
    if (present.isEmpty && job.done.isEmpty) {
      await ChatUploadJobs.clear(key);
      return;
    }
    if (present.isNotEmpty && missing.isEmpty) _snack('${tr('อัปโหลดต่อจากครั้งก่อน')} ${present.length} ${tr('ไฟล์')}');
    await _sendFiles(present, text: job.text, done: job.done);
  }

  /// Uploads [files] one by one (each retried on network / server errors, big ones in resumable
  /// chunks from disk), then sends one message with all of them. When a file still fails, nothing is
  /// lost: the files already up are kept and "ลองใหม่" carries on from the failed one. The job is kept
  /// on the phone while it runs, so closing the app mid-upload carries on next time ([_resumeUploadJob]).
  Future<void> _sendFiles(List<ChatPickedFile> files, {String text = '', List<Map<String, dynamic>> done = const []}) async {
    final plan = planChatUploads(files);
    if (plan.empty.isNotEmpty) _snack('${tr('ข้ามไฟล์ว่าง (0 ไบต์)')}: ${plan.empty.join(', ')}');
    final list = plan.files;
    if (list.isEmpty && done.isEmpty) return;
    final key = _jobKey;
    if (!ChatUploadJobs.running.add(key)) {
      _snack(tr('กำลังส่งไฟล์ชุดก่อนอยู่ รอสักครู่'));
      return;
    }
    try {
      setState(() => _sending = true);
      final uploaded = [...done];
      await ChatUploadJobs.save(key, ChatUploadJob(text: text, files: list, done: uploaded));
      for (var i = 0; i < list.length; i++) {
        final f = list[i];
        final label = list.length == 1 ? '${tr('กำลังส่งไฟล์')} ${f.name}' : '${tr('กำลังส่งไฟล์')} ${i + 1}/${list.length}';
        void show(int sent, int total) {
          if (!mounted) return;
          final pct = total > 0 ? (sent * 100 ~/ total).clamp(0, 100) : 0;
          final next = '$label · $pct%';
          if (next != _uploading) setState(() => _uploading = next);
        }

        show(0, f.size);
        try {
          uploaded.add(await _uploadOne(f, show));
          await ChatUploadJobs.save(key, ChatUploadJob(text: text, files: list.sublist(i + 1), done: uploaded));
        } catch (e) {
          // a refused file (too big, no rights …) would fail again next time: do not keep the job
          if (!chatUploadRetryable(e)) await ChatUploadJobs.clear(key);
          if (mounted) {
            setState(() {
              _sending = false;
              _uploading = null;
            });
            final rest = list.sublist(i);
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(
                duration: const Duration(seconds: 12),
                content: Text('${tr('อัปโหลดไม่สำเร็จ')}: ${f.name} — ${formatApiError(e)}'),
                action: SnackBarAction(label: tr('ลองใหม่'), onPressed: () => _sendFiles(rest, text: text, done: uploaded)),
              ));
          }
          return;
        }
      }
      if (mounted) {
        setState(() {
          _sending = false;
          _uploading = null;
        });
      }
      await _send(text, const {}, attachments: uniqueChatAttachments(uploaded));
      await ChatUploadJobs.clear(key);
    } finally {
      ChatUploadJobs.running.remove(key);
    }
  }

  /// One file, tried up to 4 times (waits 1s / 3s / 8s) when the error is worth retrying. Big files
  /// go up in resumable chunks read from disk; small disk files are streamed, not loaded.
  Future<Map<String, dynamic>> _uploadOne(ChatPickedFile f, void Function(int sent, int total) progress) async {
    for (var attempt = 0;; attempt++) {
      try {
        if (f.size > chatChunkThreshold) {
          try {
            return await _api.uploadChatFileChunked(_id, f, onProgress: progress);
          } catch (e) {
            // an older server without resumable uploads (404): send it in one piece (its 50 MB limit)
            if (!chatUploadFallbackToSingle(e, f.size)) rethrow;
          }
        }
        final part = f.inMemory || f.path == null
            ? MultipartFile.fromBytes(f.bytes, filename: f.name)
            : await MultipartFile.fromFile(f.path!, filename: f.name);
        return await _api.uploadChatFile(
          _id,
          part,
          onSendProgress: (s, t) => progress(s, t > 0 ? t : f.size),
        );
      } catch (e) {
        if (attempt >= chatUploadBackoff.length || !chatUploadRetryable(e)) rethrow;
        await Future<void>.delayed(chatUploadBackoff[attempt]);
      }
    }
  }

  // ---- chat_v4: schedule, slash commands, synced drafts ---------------------

  int _scheduledCount = 0;
  Timer? _draftSync;

  Future<void> _loadScheduledCount() async {
    if (!_v4) return;
    try {
      final list = await _api.getScheduledChatMessages(roomId: _id);
      final n = list.where((x) {
        final t = x['thread_root_id']?.toString();
        final none = t == null || t.isEmpty || t == 'null';
        return _threadId == null ? none : t == _threadId;
      }).length;
      if (mounted) setState(() => _scheduledCount = n);
    } catch (_) {}
  }

  Future<bool> _schedule(String text, Map<String, String> mentions) async {
    final at = await showChatWhenSheet(context, title: 'ตั้งเวลาส่ง', subtitle: text);
    if (at == null || !mounted) return false;
    final enc = _encodeMentions(text, mentions);
    await _addMentionedToRoom(enc.ids);
    try {
      await _api.scheduleChatMessage(
        _id,
        enc.body,
        at,
        mentionIds: enc.ids,
        replyToId: _replyTo?['id']?.toString(),
        threadRootId: _threadId,
        sourceUi: widget.sourceUi,
      );
      if (!mounted) return true;
      setState(() => _replyTo = null);
      _snack('ตั้งเวลาส่ง ${chatWhenLabel(at)} แล้ว');
      unawaited(_loadScheduledCount());
      return true;
    } catch (e) {
      _snack(formatApiError(e));
      return false;
    }
  }

  Future<void> _openScheduled() async {
    await nxPush<void>(context, ChatScheduledScreen(roomId: _id));
    unawaited(_loadScheduledCount());
    unawaited(_refreshLatest());
  }

  /// Runs a `/` command like the web (`useCampCommands`). false = keep the typed text (usage / error).
  Future<bool> _slash(ChatSlashCommand c, String args) async {
    final dm = chatRoomIsDm(_room);
    bool usage() {
      _snack('ใช้แบบนี้: ${c.example}');
      return false;
    }

    if (c.channelOnly && dm) {
      _snack('ใช้ได้เฉพาะในแชนแนล');
      return false;
    }
    final reply = _replyTo;
    try {
      switch (c.key) {
        case 'work':
          final base = context.read<AppConfig>().apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
          final page = widget.sourceUi == 'camp' ? 'camp' : 'community-chat';
          final msg = reply ?? {'id': null, 'room_id': _id, 'user_id': _me, 'body': args, 'created_at': DateTime.now().toUtc().toIso8601String()};
          final done = await showChatCreateTaskSheet(context, room: _room, message: msg, messageLink: reply == null ? '' : '$base/$page?room=$_id&mid=${reply['id']}', sourceUi: widget.sourceUi);
          if (done != null && mounted) {
            _snack(done.key.startsWith('#') ? 'สร้างงานแล้ว' : 'สร้างงาน ${done.key} แล้ว');
            if (done.replied) _refreshLatest();
          }
          return true;
        case 'remind':
          final w = chatParseWhen(args);
          if (w == null || (w.rest.isEmpty && reply == null)) return usage();
          if (reply != null) {
            await _api.remindChatMessage(_id, '${reply['id']}', w.at, note: w.rest);
            setState(() => _replyTo = null);
          } else {
            await _api.remindChatNote(_id, w.at, w.rest);
          }
          _snack('จะเตือน ${chatWhenLabel(w.at)}');
          return true;
        case 'schedule':
          final w = chatParseWhen(args);
          if (w == null || w.rest.isEmpty) return usage();
          await _api.scheduleChatMessage(_id, w.rest, w.at, threadRootId: _threadId, sourceUi: widget.sourceUi);
          _snack('ตั้งเวลาส่ง ${chatWhenLabel(w.at)}');
          unawaited(_loadScheduledCount());
          return true;
        case 'summary':
          if (!MenuAccess.allow(context.read<AppConfig>().session, MenuAccess.commAi)) {
            _snack('แพ็กเกจนี้ยังไม่มี AI สรุปแชท');
            return true;
          }
          await showChatSummarySheet(context, roomId: _id, roomName: chatRoomTitle(_room));
          return true;
        case 'canvas':
          await nxPush<void>(context, CampCanvasScreen(room: _room));
          return true;
        case 'invite':
          final ids = chatMentionIdsIn(args).where((x) => x != _me).toList();
          if (ids.isEmpty) {
            await _openInfo();
            return true;
          }
          final added = await _api.bulkAddChatMembers(_id, ids);
          _snack(added > 0 ? 'เพิ่ม $added คนเข้าห้องแล้ว' : 'ทุกคนอยู่ในห้องแล้ว');
          unawaited(_api.getChatRoomMembers(_id).then((m) {
            if (mounted) setState(() => _members = m);
          }).catchError((Object _) {}));
          return true;
        case 'topic':
          await _api.updateChatRoom(_id, {'topic': args});
          if (mounted) setState(() => _room = {..._room, 'topic': args});
          _snack(args.isEmpty ? 'ล้างหัวข้อแล้ว' : 'ตั้งหัวข้อแล้ว');
          return true;
        case 'mute':
          final muted = _room['muted'] == true;
          await _api.setChatRoomPrefs(_id, muted: !muted);
          if (mounted) setState(() => _room = {..._room, 'muted': !muted});
          _snack(muted ? 'เปิดการแจ้งเตือนแล้ว' : 'ปิดการแจ้งเตือนห้องนี้แล้ว');
          return true;
        case 'leave':
          if (_room['is_general'] == true || _room['is_general'] == 1) {
            _snack('ออกจากห้องทั่วไปไม่ได้');
            return true;
          }
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(tr('ออกจากห้อง')),
              content: Text(tr('ออกจาก #${chatRoomTitle(_room)}? เข้าใหม่ได้ถ้าเป็นห้องสาธารณะหรือมีคนเชิญ')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
                FilledButton(
                  key: const ValueKey('chat-leave-confirm'),
                  style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(tr('ออกจากห้อง')),
                ),
              ],
            ),
          );
          if (ok != true || !mounted) return true;
          await _api.leaveChatRoom(_id);
          _snack('ออกจากห้องแล้ว');
          if (mounted && !widget.embedded) Navigator.of(context).maybePop();
          return true;
        case 'status':
          if (args.isEmpty) {
            await showCampStatusSheet(context);
            return true;
          }
          final st = chatSplitStatus(args);
          await ChatPresence.instance.patchMine(_api, _me ?? '', {
            'status_emoji': st.emoji ?? '💬',
            'status_message': st.text.isEmpty ? null : st.text,
            'status_expires_at': null,
          });
          _snack('ตั้งสถานะแล้ว');
          return true;
        case 'search':
          await nxPush<void>(
            context,
            ChatSearchScreen(rooms: [_room], roomId: _id, initialQuery: args, onOpenRoom: (ctx, room, mid) {
              Navigator.of(ctx).pop();
              if (mid != null) _jumpToLoaded(mid);
            }),
          );
          return true;
        case 'shrug':
          await _send('${args.isEmpty ? '' : '$args '}${r'¯\_(ツ)_/¯'}', const {});
          return true;
      }
      if (c.isCreate) {
        if (!mounted) return false;
        final msg = await showChatSlashForm(context, c, initial: args);
        if (msg != null && mounted) await _send(msg, const {});
        return true;
      }
      return false;
    } catch (e) {
      _snack(formatApiError(e));
      return false;
    }
  }

  // Kept so the composer can sync its last draft while the room is closing.
  late final ApiClient _draftApi;

  void _syncDraft(String text) {
    _draftSync?.cancel();
    final api = _draftApi;
    final room = _id;
    final thread = _threadId;
    void flush() {
      _draftFlush = null;
      final f = text.isEmpty ? api.deleteChatDraft(room, threadRootId: thread) : api.putChatDraft(room, text, threadRootId: thread);
      f.catchError((Object e) => debugPrint('[chat] draft sync: $e'));
    }

    _draftFlush = flush;
    _draftSync = Timer(const Duration(milliseconds: 900), flush);
  }

  void Function()? _draftFlush;

  Future<String?> _remoteDraft() async {
    try {
      final drafts = await _api.getChatDrafts();
      for (final d in drafts) {
        final t = d['thread_root_id']?.toString();
        if ('${d['room_id']}' == _id && (t == null || t == 'null' ? _threadId == null : t == _threadId)) return d['body']?.toString();
      }
    } catch (_) {}
    return null;
  }

  // ---- actions ------------------------------------------------------------

  Future<void> _onLongPress(Map<String, dynamic> m) async {
    if (m['deleted_at'] != null) return;
    final mine = isOwnChatMessage(m, _me);
    final text = chatPlainText(m['body']?.toString());
    final hasPreview = m['unfurl_hidden'] != true && chatLinks('${m['body'] ?? ''}').isNotEmpty;
    final action = await showChatMessageActions(
      context,
      mine: mine,
      pinned: _isPinned(m),
      hasText: text.isNotEmpty,
      canThread: !_isThread,
      canRemind: _v4,
      canMarkUnread: !_isThread && !mine,
      canCreateTask: true,
      canReaders: mine && _members.isNotEmpty,
      canHideUnfurl: mine && hasPreview,
      canCreateCase: _canCase,
      // not inside my own notes room
      canSaveSelf: !chatRoomIsSelfDm(_room, _me),
      canDeleteOthers: _canManage && !chatRoomIsDm(_room),
    );
    if (action == null || !mounted) return;
    final id = '${m['id']}';
    switch (action) {
      case ChatReact(:final emoji):
        await _react(m, emoji);
      case ChatSimpleAction(:final kind):
        switch (kind) {
          case ChatActionKind.reply:
            setState(() {
              _replyTo = m;
              _editing = null;
            });
          case ChatActionKind.thread:
            await nxPush<void>(context, ChatRoomScreen(room: _room, threadRoot: m, sourceUi: widget.sourceUi));
            _refreshLatest();
          case ChatActionKind.copy:
            await Clipboard.setData(ClipboardData(text: text));
            _snack('คัดลอกข้อความแล้ว');
          case ChatActionKind.copyLink:
            final base = context.read<AppConfig>().apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
            final page = widget.sourceUi == 'camp' ? 'camp' : 'community-chat';
            await Clipboard.setData(ClipboardData(text: '$base/$page?room=$_id&mid=$id'));
            _snack('คัดลอกลิงก์แล้ว');
          case ChatActionKind.forward:
            final n = await showChatForwardSheet(context, fromRoomId: _id, message: m);
            if (n != null) _snack('ส่งต่อแล้ว $n ห้อง');
          case ChatActionKind.saveSelf:
            // one tap: forward into my self-DM ("บันทึกถึงตัวเอง"); the server finds or creates it
            try {
              final self = await _api.createChatDm(_me ?? '');
              final selfId = '${self['id'] ?? (self['room'] is Map ? (self['room'] as Map)['id'] : null) ?? ''}';
              if (selfId.isEmpty) throw StateError('no self room');
              await _api.forwardChatMessage(_id, id, [selfId]);
              _snack('บันทึกถึงตัวเองแล้ว');
            } catch (_) {
              _snack('บันทึกถึงตัวเองไม่สำเร็จ');
            }
          case ChatActionKind.createTask:
            final base = context.read<AppConfig>().apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
            final page = widget.sourceUi == 'camp' ? 'camp' : 'community-chat';
            final done = await showChatCreateTaskSheet(context, room: _room, message: m, messageLink: '$base/$page?room=$_id&mid=$id', sourceUi: widget.sourceUi);
            if (done == null || !mounted) return;
            _snack(done.key.startsWith('#') ? 'สร้างงานแล้ว' : 'สร้างงาน ${done.key} แล้ว');
            if (done.replied) _refreshLatest();
          case ChatActionKind.createCase:
            _startSelect(m);
          case ChatActionKind.pin || ChatActionKind.unpin:
            try {
              await _api.setChatPin(_id, id, pinned: kind == ChatActionKind.pin);
              _snack(kind == ChatActionKind.pin ? 'ปักหมุดแล้ว' : 'เลิกปักหมุดแล้ว');
              await _loadPins();
            } catch (e) {
              _snack(formatApiError(e));
            }
          case ChatActionKind.save:
            try {
              await _api.saveChatMessage(_id, id);
              _snack('บันทึกไว้ดูภายหลังแล้ว');
            } catch (e) {
              _snack(formatApiError(e));
            }
          case ChatActionKind.remind:
            await chatRemindMe(context, _api, _id, m);
          case ChatActionKind.readers:
            await _showReaders(m);
          case ChatActionKind.hideUnfurl:
            await _hideUnfurl(m);
          case ChatActionKind.markUnread:
            try {
              final st = await _api.markChatUnread(_id, id);
              if (!mounted) return;
              _markedUnread(id, st);
              _snack('ทำเครื่องหมายยังไม่อ่านแล้ว');
            } catch (e) {
              _snack(formatApiError(e));
            }
          case ChatActionKind.edit:
            setState(() {
              _editing = m;
              _replyTo = null;
            });
            // the rich editor loads the stored mrkdwn (formatting, @[id:name] chips);
            // old HTML bodies are edited as plain text
            final raw = '${m['body'] ?? ''}';
            final editText = RegExp(r'<(p|div|br|span|strong|em|b|i|a|ul|ol|li)\b', caseSensitive: false).hasMatch(raw) ? text : raw;
            _controller.text = editText;
            _controller.selection = TextSelection.collapsed(offset: editText.length);
          case ChatActionKind.delete:
            if (!await confirmChatDelete(context)) return;
            try {
              await _api.deleteChatMessage(_id, id);
              if (mounted) {
                setState(() => _messages = [for (final x in _messages) '${x['id']}' == id ? {...x, 'deleted_at': DateTime.now().toIso8601String(), 'body': ''} : x]);
              }
            } catch (e) {
              _snack(formatApiError(e));
            }
        }
    }
  }

  /// "Mark unread" from [messageId] on: stay in the room, move the "New" divider to just before
  /// it, stop marking read while reading on (until I send or open the room again), and refresh
  /// the unread badges.
  void _markedUnread(String messageId, Map<String, dynamic> st) {
    _noMarkRead = true;
    setState(() {
      _firstUnreadId = messageId;
      _unreadPillHidden = false;
      _dividerOnScreen = true; // it is next to the message I just pressed
    });
    ChatUnread.instance.refreshSoon();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkDivider());
  }

  /// Unread messages from the "New" divider down (not mine, not deleted).
  int _unreadFromDivider() {
    final i = _messages.indexWhere((m) => '${m['id']}' == _firstUnreadId);
    if (i < 0) return _unreadOnOpen;
    return _messages.skip(i).where((m) => !isOwnChatMessage(m, _me) && m['deleted_at'] == null).length;
  }

  Future<void> _react(Map<String, dynamic> m, String emoji) async {
    final already = chatReactions(m).any((r) => r['emoji'] == emoji && r['me'] == true);
    try {
      await _api.reactChatMessage(_id, '${m['id']}', emoji, remove: already);
      await _refreshLatest();
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _call(bool video) async {
    final start = ChatCallHooks.start;
    if (start == null) return;
    await start(context, _room, video: video);
  }

  Future<void> _showPins() async {
    final theme = Theme.of(context);
    final jump = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.6),
          child: ListView(shrinkWrap: true, children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(tr('ข้อความที่ปักหมุด (${_pins.length})'), style: theme.textTheme.titleMedium)),
            for (final p in _pins)
              ListTile(
                leading: const Icon(NxI.pushPin),
                title: Text(chatPlainText(asStringKeyedMap(p['message'])?['body']?.toString()), maxLines: 3, overflow: TextOverflow.ellipsis),
                subtitle: Text(chatSenderName(fillChatSender(asStringKeyedMap(p['message']) ?? <String, dynamic>{}, _messages))),
                onTap: () => Navigator.pop(ctx, p['message_id']?.toString()),
              ),
          ]),
        ),
      ),
    );
    if (jump != null) _jumpTo(jump);
  }

  String _dmStatus() {
    final peer = _room['peer'] is Map ? _room['peer'] as Map : null;
    final id = (peer?['id'] ?? _room['peer_user_id'])?.toString();
    final label = ChatPresence.instance.label(id);
    if (ChatPresence.instance.isOnline(id)) return label == null ? tr('ออนไลน์') : '${tr('ออนไลน์')} · $label';
    if (ChatPresence.instance.of(id)?['status'] == 'away') return label ?? tr('ไม่อยู่');
    return label ?? '';
  }

  Future<void> _openInfo() async {
    final result = await Navigator.of(context).push<Object?>(MaterialPageRoute<Object?>(
      builder: (_) => ChatRoomInfoScreen(
        room: _room,
        onChanged: (r) => setState(() => _room = r),
        onJumpTo: _jumpToLoaded,
        onOpenRoom: (ctx, room, mid) {
          Navigator.of(ctx).pop();
          Navigator.of(ctx).pop();
          if (mid != null) _jumpToLoaded(mid);
        },
      ),
    ));
    if (!mounted) return;
    if (result == 'left') {
      if (widget.embedded) {
        _snack('ออกจากห้องแล้ว');
      } else {
        Navigator.of(context).maybePop();
      }
    } else if (result is Map<String, dynamic>) {
      await nxPush<void>(context, ChatRoomScreen(room: result, sourceUi: widget.sourceUi));
    }
  }

  /// Jump to a message; loads older pages first when it isn't loaded yet.
  Future<void> _jumpToLoaded(String id) async {
    for (var i = 0; i < 6 && !_messages.any((m) => '${m['id']}' == id) && _hasOlder && mounted; i++) {
      await _loadOlder();
    }
    if (mounted) await _jumpTo(id);
  }

  /// Remove the link preview under my message (optimistic, undone on error).
  Future<void> _hideUnfurl(Map<String, dynamic> m) async {
    final id = '${m['id']}';
    void set(bool v) => setState(() => _messages = [for (final x in _messages) '${x['id']}' == id ? {...x, 'unfurl_hidden': v} : x]);
    set(true);
    try {
      await _api.hideChatUnfurl(_id, id);
    } catch (e) {
      if (!mounted) return;
      set(false);
      _snack(formatApiError(e));
    }
  }

  /// Who read [message] (default: my last message): its readers and readers of anything after it.
  Future<void> _showReaders([Map<String, dynamic>? message]) async {
    final last = message ?? _messages.lastWhere((m) => isOwnChatMessage(m, _me), orElse: () => const {});
    final ids = <String>{...?_readers['${last['id']}']}..remove(_me);
    // Anyone who read a later message also read this one.
    var after = false;
    for (final m in _messages) {
      if ('${m['id']}' == '${last['id']}') after = true;
      if (after) ids.addAll(_readers['${m['id']}'] ?? const []);
    }
    ids.remove(_me);
    final byId = {for (final m in _members) '${m['user_id']}': m};
    final unread = [for (final m in _members) if ('${m['user_id']}' != _me && !ids.contains('${m['user_id']}')) m];
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
            child: ListView(shrinkWrap: true, children: [
              Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(tr('อ่านแล้ว ${ids.length} คน'), style: theme.textTheme.titleMedium)),
              for (final id in ids)
                ListTile(
                  key: ValueKey('chat-reader-$id'),
                  leading: NxAvatar(label: byId[id] == null ? id : chatSenderName(byId[id]!), size: 34, imageUrl: nxPhotoOf(byId[id], id: id)),
                  title: Text(byId[id] == null ? tr('สมาชิก #$id') : chatSenderName(byId[id]!)),
                  trailing: Icon(NxI.checks, color: theme.colorScheme.primary, size: 18),
                ),
              if (unread.isNotEmpty && !chatRoomIsDm(_room)) ...[
                Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text(tr('ยังไม่อ่าน ${unread.length} คน'), style: theme.textTheme.titleSmall)),
                for (final m in unread)
                  ListTile(leading: NxAvatar(label: chatSenderName(m), size: 34, imageUrl: nxPhotoOf(m)), title: Text(chatSenderName(m)), trailing: Icon(NxI.check, size: 18, color: theme.colorScheme.onSurfaceVariant)),
              ],
            ]),
          ),
        );
      },
    );
  }

  Widget _pendingRow(Map<String, dynamic> p) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final queued = p['_status'] == 'queued';
    final failed = p['_status'] == 'failed' || queued;
    final atts = (p['attachments'] as List?) ?? const [];
    final text = '${p['display'] ?? ''}'.trim().isEmpty && atts.isNotEmpty ? tr('ไฟล์แนบ ${atts.length} ไฟล์') : '${p['display']}';
    return Padding(
      key: ValueKey('chat-pending-${p['_local_id']}'),
      padding: const EdgeInsets.only(top: 4, left: 60),
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: failed ? cs.errorContainer : cs.primary.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(text, style: TextStyle(color: failed ? cs.onErrorContainer : cs.onPrimary)),
        ),
        const SizedBox(height: 3),
        if (!failed)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(NxI.clock, size: 12, color: cs.onSurfaceVariant),
            const SizedBox(width: 3),
            Text(tr('กำลังส่ง…'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ])
        else
          Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Icon(queued ? NxI.clock : NxI.warningCircle, size: 14, color: queued ? cs.onSurfaceVariant : cs.error),
            const SizedBox(width: 4),
            Text(
              tr(queued ? 'ยังไม่ได้ส่ง — จะส่งเองเมื่อออนไลน์' : 'ส่งไม่สำเร็จ'),
              key: queued ? ValueKey('chat-queued-${p['_local_id']}') : null,
              style: theme.textTheme.labelSmall?.copyWith(color: queued ? cs.onSurfaceVariant : cs.error),
            ),
            TextButton(
              key: ValueKey('chat-retry-${p['_local_id']}'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () => _retry(p),
              child: Text(tr('ลองใหม่')),
            ),
            TextButton(
              key: ValueKey('chat-discard-${p['_local_id']}'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: cs.onSurfaceVariant),
              onPressed: () {
                setState(() => _pending.remove(p));
                ChatOutbox.instance.remove('${p['client_msg_id']}');
              },
              child: Text(tr('ลบ')),
            ),
          ]),
      ]),
    );
  }

  // ---- UI -----------------------------------------------------------------

  static String _day(dynamic raw) {
    final d = parseThai(raw?.toString() ?? '');
    if (d == null) return '';
    final now = thaiNow();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    if (day == today) return 'วันนี้';
    if (day == today.subtract(const Duration(days: 1))) return 'เมื่อวาน';
    return '${d.day}/${d.month}/${uiYear(d.year)}';
  }

  PreferredSizeWidget _header() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final typingNames = _typing.values.toSet().toList();
    final title = _isThread ? tr('เธรด') : chatRoomIsSelfDm(_room, _me) ? '${chatRoomTitle(_room)} ${tr('(คุณ)')}' : chatRoomTitle(_room);
    final sub = typingNames.isNotEmpty
        ? '${typingNames.join(', ')} ${tr('กำลังพิมพ์…')}'
        : _isThread
            ? (chatRoomIsDm(_room) ? tr('กับ ${chatRoomTitle(_room)}') : tr('ใน #${chatRoomTitle(_room)}'))
            : !RealtimeService.instance.connected
                ? tr('ออฟไลน์ — กำลังเชื่อมต่อ')
                : chatRoomIsDm(_room)
                    ? _dmStatus()
                    : tr('${_members.isNotEmpty ? _members.length : (_room['member_count'] ?? '')} สมาชิก');
    return AppBar(
      automaticallyImplyLeading: !widget.embedded,
      titleSpacing: widget.embedded ? 16 : 0,
      title: InkWell(
        key: const ValueKey('chat-room-title'),
        onTap: _isThread ? null : _openInfo,
        child: Row(children: [
          if (!_isThread) ...[ChatRoomAvatar(room: _room, size: 38), const SizedBox(width: 10)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                if (_room['muted'] == true) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(NxI.bellSlash, size: 14, color: cs.onSurfaceVariant)),
              ]),
              if (sub.isNotEmpty)
                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: typingNames.isNotEmpty ? cs.primary : cs.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
      actions: [
        IconButton(
          key: const ValueKey('chat-room-search'),
          tooltip: tr('ค้นหาในห้อง'),
          icon: const Icon(NxI.magnifyingGlass),
          onPressed: () => nxPush<void>(
            context,
            ChatSearchScreen(rooms: [_room], roomId: _id, onOpenRoom: (ctx, room, mid) {
              Navigator.of(ctx).pop();
              if (mid != null) _jumpToLoaded(mid);
            }),
          ),
        ),
        if (_canCase && !chatRoomIsDm(_room))
          IconButton(key: const ValueKey('chat-customer'), tooltip: tr('ลูกค้าและเคส'), icon: const Icon(NxI.briefcase), onPressed: _openCustomer),
        if (!_isThread && MenuAccess.allow(context.read<AppConfig>().session, MenuAccess.commAi))
          IconButton(
            key: const ValueKey('chat-ai-summary'),
            tooltip: tr('ไอแซคสรุปแชท'),
            icon: const Icon(NxI.sparkle, color: Color(0xFF7C3AED)),
            onPressed: () => showChatSummarySheet(context, roomId: _id, roomName: chatRoomTitle(_room)),
          ),
        if (!_isThread && ChatCallHooks.available && !chatRoomIsSelfDm(_room, _me)) ...[
          IconButton(key: const ValueKey('chat-call-voice'), tooltip: tr('โทรด้วยเสียง'), icon: const Icon(NxI.phone), onPressed: () => _call(false)),
          IconButton(key: const ValueKey('chat-call-video'), tooltip: tr('วิดีโอคอล'), icon: const Icon(NxI.videoCamera), onPressed: () => _call(true)),
        ],
      ],
    );
  }

  /// While choosing messages: a tick on the left, tap anywhere on the row toggles it.
  Widget _selectable(Map<String, dynamic> m, Widget bubble) {
    if (!_selecting) return bubble;
    final cs = Theme.of(context).colorScheme;
    final ok = campSelectableMessage(m);
    final on = _sel.contains('${m['id']}');
    return GestureDetector(
      key: ValueKey('camp-sel-${m['id']}'),
      behavior: HitTestBehavior.opaque,
      onTap: ok ? () => _toggleSel(m) : null,
      child: Container(
        color: on ? cs.primary.withValues(alpha: 0.08) : null,
        child: Row(children: [
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Icon(on ? NxI.checkCircleFill : NxI.circle, size: 22, color: !ok ? cs.outlineVariant : on ? cs.primary : cs.outline),
          ),
          Expanded(child: IgnorePointer(child: bubble)),
        ]),
      ),
    );
  }

  /// "+" › Canvas ล่าสุด (mine, newest first).
  Future<List<CampPickItem>> _recentCanvases() async {
    final base = context.read<AppConfig>().apiBaseUrl;
    final list = await _api.listMyCanvases();
    return [
      for (final c in list.take(20))
        CampPickItem(
          id: '${c['id']}',
          title: '${c['title'] ?? ''}'.trim().isEmpty ? tr('Canvas ไม่มีชื่อ') : '${c['title']}',
          sub: campCanvasSubtitle(c),
          link: campCanvasInternalLink(base, c['id']),
          icon: NxI.notePencil,
        ),
    ];
  }

  /// "+" › ไฟล์ล่าสุด of this room: a link to the message that holds the file.
  Future<List<CampPickItem>> _recentFiles() async {
    final base = context.read<AppConfig>().apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
    final list = await _api.getChatRoomFiles(_id);
    return [
      for (final f in list.take(30))
        if ((f['message_id'] ?? f['id']) != null)
          CampPickItem(
            id: '${f['id'] ?? f['message_id']}',
            title: '${f['file_name'] ?? tr('ไฟล์')}',
            sub: chatRoomTime(f['created_at']),
            link: '$base/camp?room=$_id&mid=${f['message_id'] ?? f['id']}',
            icon: chatAttachmentKind(f['mime_type']?.toString(), f['file_name']?.toString()) == 'image' ? NxI.images : NxI.file,
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    // Rows top → bottom as plain data; widgets are built lazily by the reversed builder.
    final rows = <_ChatRow>[];
    String? prevDay;
    String? prevUser;
    final byId = {for (final m in _messages) '${m['id']}': m};
    for (var i = 0; i < _messages.length; i++) {
      final m = _messages[i];
      final day = _day(m['created_at']);
      if (day.isNotEmpty && day != prevDay) {
        rows.add(_ChatRow.day(day));
        prevUser = null;
      }
      prevDay = day;
      if (m['kind']?.toString() == 'call_summary' && m['call'] is Map) {
        rows.add(_ChatRow.message(m, _ChatRowKind.callSummary));
        prevUser = null;
        continue;
      }
      if (m['kind']?.toString() == 'call' && m['call'] is Map) {
        rows.add(_ChatRow.message(m, _ChatRowKind.callLog));
        prevUser = null;
        continue;
      }
      if (_firstUnreadId != null && '${m['id']}' == _firstUnreadId) {
        rows.add(const _ChatRow.unread());
        prevUser = null;
      }
      final uid = m['user_id']?.toString();
      final next = i + 1 < _messages.length ? _messages[i + 1] : null;
      final lastOfRun = next == null || next['user_id']?.toString() != uid || _day(next['created_at']) != day || next['kind'] == 'call';
      // Flat rows start a new header after 5 quiet minutes too (Slack).
      final prevAt = i > 0 ? DateTime.tryParse('${_messages[i - 1]['created_at']}') : null;
      final at = DateTime.tryParse('${m['created_at']}');
      final gap = _flat && prevAt != null && at != null && at.difference(prevAt).inMinutes.abs() >= 5;
      final isRoot = _isThread && '${m['id']}' == _threadId;
      rows.add(_ChatRow.message(m, _ChatRowKind.bubble, showName: uid != prevUser || gap || isRoot, showAvatar: lastOfRun));
      prevUser = uid;
      if (isRoot) {
        rows.add(_ChatRow.threadDivider(_messages.length - 1 - i));
        prevUser = null;
      }
    }
    if (!_isThread && _messages.isNotEmpty && isOwnChatMessage(_messages.last, _me)) {
      rows.add(_ChatRow.receipt(readCountForLastOwn(_messages, _readers, _me)));
    }
    for (final p in _pending) {
      rows.add(_ChatRow.pending(p));
    }

    Widget buildRow(_ChatRow row) {
      switch (row.kind) {
        case _ChatRowKind.loader:
          return const Padding(
            padding: EdgeInsets.all(8),
            child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
          );
        case _ChatRowKind.day:
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(12)),
                child: Text(tr(row.day!), style: theme.textTheme.labelSmall),
              ),
            ),
          );
        case _ChatRowKind.threadDivider:
          return Padding(
            key: const ValueKey('chat-thread-divider'),
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
            child: Row(children: [
              Text(
                tr(row.seen == 0 ? 'ยังไม่มีการตอบกลับ' : '${row.seen} การตอบกลับ'),
                style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 10),
              Expanded(child: Divider(color: cs.outlineVariant)),
            ]),
          );
        case _ChatRowKind.unread:
          return KeyedSubtree(
            key: _dividerKey,
            child: Padding(
              key: const ValueKey('chat-unread-divider'),
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(children: [
                Expanded(child: Divider(color: cs.error.withValues(alpha: 0.6))),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(tr('ข้อความใหม่'), style: theme.textTheme.labelSmall?.copyWith(color: cs.error, fontWeight: FontWeight.w700)),
                ),
                Expanded(child: Divider(color: cs.error.withValues(alpha: 0.6))),
              ]),
            ),
          );
        case _ChatRowKind.pending:
          return _pendingRow(row.message!);
        case _ChatRowKind.receipt:
          final seen = row.seen;
          return Padding(
            padding: const EdgeInsets.only(top: 2, right: 4),
            child: Align(
              alignment: Alignment.centerRight,
              child: InkWell(
                key: const ValueKey('chat-read-receipt'),
                borderRadius: BorderRadius.circular(8),
                onTap: _members.isEmpty ? null : () => _showReaders(),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(seen == 0 ? NxI.check : NxI.checks, size: 14, color: seen == 0 ? cs.onSurfaceVariant : cs.primary),
                const SizedBox(width: 3),
                Text(tr(seen == 0 ? 'ส่งแล้ว' : 'อ่านแล้ว${seen > 1 ? ' $seen' : ''}'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              ]),
              ),
            ),
          );
        case _ChatRowKind.callSummary:
        case _ChatRowKind.callLog:
        case _ChatRowKind.bubble:
          final m = row.message!;
          final id = '${m['id']}';
          final key = _keys.putIfAbsent(id, GlobalKey.new);
          if (row.kind == _ChatRowKind.callSummary) return KeyedSubtree(key: key, child: CallSummaryBubble(message: m));
          if (row.kind == _ChatRowKind.callLog) {
            return KeyedSubtree(
              key: key,
              child: ChatCallLogPill(message: m, me: _me, onCallBack: ChatCallHooks.available ? (video) => _call(video) : null),
            );
          }
          final replyId = m['reply_to_id']?.toString();
          return KeyedSubtree(
            key: key,
            child: _selectable(m, ChatMessageBubble(
              message: m,
              me: _me,
              showName: row.showName,
              showAvatar: row.showAvatar,
              highlighted: _highlight == id,
              inThread: _isThread,
              flat: _flat,
              nameOf: _memberName,
              onAddReaction: () => _onLongPress(m),
              onHideUnfurl: () => _hideUnfurl(m),
              replyFallback: replyId == null ? null : byId[replyId],
              onLongPress: () => _onLongPress(m),
              onReply: () => setState(() {
                _replyTo = m;
                _editing = null;
              }),
              onJumpTo: _jumpTo,
              onOpenForwardSource: (f) {
                final rid = strId(f['room_id']);
                final mid = '${f['message_id']}';
                if (rid == _id) {
                  _jumpTo(mid);
                } else {
                  nxPush<void>(context, ChatRoomScreen(room: {'id': f['room_id'], 'name': f['room_name'], 'room_type': f['room_type'] ?? 'channel'}, focusMessageId: mid, sourceUi: widget.sourceUi));
                }
              },
              onReact: (e) => _react(m, e),
              onOpenThread: () async {
                setState(() => _messages = clearChatThreadUnread(_messages, '${m['id']}'));
                await nxPush<void>(context, ChatRoomScreen(room: _room, threadRoot: m, sourceUi: widget.sourceUi));
                _refreshLatest();
              },
            )),
          );
      }
    }

    final all = [if (_loadingOlder) const _ChatRow.loader(), ...rows, if (_loadingNewer) const _ChatRow.loader('below')];
    if (_firstUnreadId != null && !_unreadPillHidden) WidgetsBinding.instance.addPostFrameCallback((_) => _checkDivider());
    final rowIndex = {for (var i = 0; i < all.length; i++) all[i].id: i};

    return Scaffold(
      backgroundColor: _flat ? cs.surface : null,
      appBar: _header(),
      body: Column(children: [
        if (widget.topStrip != null && !_isThread) widget.topStrip!(context, _room),
        if (_pins.isNotEmpty && !_isThread)
          Material(
            color: cs.primary.withValues(alpha: 0.08),
            child: InkWell(
              onTap: _showPins,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(children: [
                  Icon(NxI.pushPin, size: 18, color: cs.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      chatPlainText(asStringKeyedMap(_pins.first['message'])?['body']?.toString()),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  if (_pins.length > 1) Text('+${_pins.length - 1}', style: theme.textTheme.labelMedium?.copyWith(color: cs.primary)),
                ]),
              ),
            ),
          ),
        Expanded(
          child: Stack(key: _listAreaKey, children: [
            Positioned.fill(
          child: _loading && _messages.isEmpty
              ? const NxSkeletonChat()
              : _messages.isEmpty
                  ? Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(chatRoomIsSelfDm(_room, _me) ? NxI.notePencil : NxI.chatCircle, size: 48, color: cs.onSurfaceVariant),
                        const SizedBox(height: 8),
                        if (chatRoomIsSelfDm(_room, _me))
                          Padding(
                            key: const ValueKey('chat-self-dm-intro'),
                            padding: const EdgeInsets.symmetric(horizontal: 32),
                            child: Text(tr('นี่คือพื้นที่ของคุณ ร่างข้อความ จดโน้ต เก็บลิงก์และไฟล์ไว้ที่นี่ได้ — มีแค่คุณที่เห็น'), textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
                          )
                        else
                          Text(tr('เริ่มบทสนทนาได้เลย'), style: theme.textTheme.bodyLarge),
                      ]),
                    )
                  // Reversed + lazy: opens at the newest message without laying out the
                  // whole history, and only the rows near the screen are built.
                  : ListView.builder(
                      key: const ValueKey('chat-messages'),
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                      itemCount: all.length,
                      findChildIndexCallback: (key) {
                        if (key is! ValueKey<String>) return null;
                        final i = rowIndex[key.value];
                        return i == null ? null : all.length - 1 - i;
                      },
                      itemBuilder: (context, i) {
                        final row = all[all.length - 1 - i];
                        return KeyedSubtree(key: ValueKey<String>(row.id), child: buildRow(row));
                      },
                    ),
            ),
            if (_loading && _messages.isNotEmpty) const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(minHeight: 2)),
            // The first unread message is above the screen: one tap up to it.
            if (_firstUnreadId != null && !_unreadPillHidden && !_dividerOnScreen && _dividerAbove == true && !_isThread)
              Positioned(
                top: 10,
                left: 0,
                right: 0,
                child: Center(
                  child: Material(
                    key: const ValueKey('chat-jump-unread'),
                    color: cs.primary,
                    elevation: 2,
                    shape: const StadiumBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      InkWell(
                        onTap: () {
                          setState(() => _unreadPillHidden = true);
                          _jumpTo(_firstUnreadId!);
                        },
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(NxI.arrowUp, size: 16, color: cs.onPrimary),
                              const SizedBox(width: 6),
                              Text(tr('${_unreadFromDivider()} ข้อความใหม่'), style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w600)),
                            ]),
                          ),
                        ),
                      ),
                      InkWell(
                        key: const ValueKey('chat-jump-unread-dismiss'),
                        onTap: () => setState(() => _unreadPillHidden = true),
                        child: Semantics(
                          button: true,
                          label: tr('ปิด'),
                          child: SizedBox(width: 40, height: 44, child: Icon(NxI.x, size: 16, color: cs.onPrimary)),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            // Reading history: one tap back to the newest message (+ how many arrived).
            Positioned(
              right: 12,
              bottom: 12,
              child: AnimatedScale(
                scale: _awayFromBottom || _hasNewer ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: _awayFromBottom || _hasNewer
                    ? Material(
                        key: const ValueKey('chat-jump-latest'),
                        color: cs.surfaceContainerHighest,
                        elevation: 3,
                        shape: const StadiumBorder(),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: _toLatest,
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: _newWhileAway > 0 ? 14 : 10, vertical: 10),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              if (_newWhileAway > 0) ...[
                                Text(tr('$_newWhileAway ข้อความใหม่'), style: theme.textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
                                const SizedBox(width: 6),
                              ],
                              Icon(NxI.arrowDown, size: 18, color: cs.primary),
                            ]),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ]),
        ),
        if (_scheduledCount > 0) ChatScheduledStrip(count: _scheduledCount, onTap: _openScheduled),
        if (_uploading != null)
          Padding(
            key: const ValueKey('chat-uploading'),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(children: [
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 8),
              Expanded(child: Text(tr(_uploading!), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium)),
            ]),
          ),
        if (_selecting)
          CampSelectionBar(count: _sel.length, onClose: _exitSelect, onCreate: _caseFromSelection, onCopy: _copySelection)
        else if (_overseen && !_isThread && _room['archived_at'] == null)
          SafeArea(
            top: false,
            child: Container(
              key: const ValueKey('chat-overseen'),
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Icon(NxI.eye, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(child: Text(tr('คุณกำลังดูในฐานะ Super Admin · เข้าร่วมเพื่อพิมพ์'), style: TextStyle(color: theme.colorScheme.onSurfaceVariant))),
                const SizedBox(width: 8),
                FilledButton(key: const ValueKey('chat-overseen-join'), onPressed: _joining ? null : _joinOverseen, child: Text(tr('เข้าร่วม'))),
              ]),
            ),
          )
        else if (_room['archived_at'] != null && !_isThread)
          SafeArea(
            top: false,
            child: Container(
              key: const ValueKey('chat-archived'),
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                Icon(NxI.archive, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(child: Text(tr('ห้องนี้ถูกเก็บถาวรแล้ว อ่านได้อย่างเดียว'), style: TextStyle(color: theme.colorScheme.onSurfaceVariant))),
              ]),
            ),
          )
        else ...[
        if (_isThread)
          ChatAlsoSendToggle(
            value: _alsoToChannel,
            label: chatRoomIsDm(_room) ? 'ส่งในแชทด้วย' : 'ส่งไปที่ #${chatRoomTitle(_room)} ด้วย',
            onChanged: (v) => setState(() => _alsoToChannel = v),
          ),
        ChatComposer(
          controller: _controller,
          hintText: _isThread ? 'ตอบกลับในเธรด…' : chatRoomIsSelfDm(_room, _me) ? 'จดบันทึกถึงตัวเอง…' : (chatRoomIsDm(_room) ? 'ข้อความถึง ${chatRoomTitle(_room)}' : 'ข้อความถึง #${chatRoomTitle(_room)}'),
          draftKey: 'chat_draft_${context.read<AppConfig>().businessScope}_$_id${_threadId == null ? '' : '_t$_threadId'}',
          members: [for (final m in _members) if ('${m['user_id']}' != _me) m],
          sending: _sending,
          replyTo: _replyTo,
          onCancelReply: () => setState(() => _replyTo = null),
          editing: _editing,
          onCancelEdit: () {
            setState(() => _editing = null);
            _controller.clear();
          },
          onSend: (text, mentions) => _send(text, mentions),
          onFiles: _pickedFiles,
          onVoice: (file, _) => _sendFiles([file]),
          onSchedule: _v4 ? _schedule : null,
          onSlash: _v4 ? _slash : null,
          isDm: chatRoomIsDm(_room),
          onDraftChanged: _v4 ? _syncDraft : null,
          remoteDraft: _v4 ? _remoteDraft : null,
          richText: true,
          recentCanvases: _v4 ? _recentCanvases : null,
          recentFiles: _v4 ? _recentFiles : null,
          broadcasts: !chatRoomIsDm(_room) && _room['room_type']?.toString() != 'mpim',
          searchUsers: (q) => _api.getUsers(q: q, limit: 20),
          selfId: _me,
        ),
        ],
      ]),
    );
  }
}

enum _ChatRowKind { loader, day, bubble, callSummary, callLog, receipt, unread, pending, threadDivider }

/// One row of the message list (built lazily).
class _ChatRow {
  const _ChatRow.loader([this.day])
      : kind = _ChatRowKind.loader,
        message = null,
        seen = 0,
        showName = false,
        showAvatar = false;
  const _ChatRow.day(String this.day)
      : kind = _ChatRowKind.day,
        message = null,
        seen = 0,
        showName = false,
        showAvatar = false;
  const _ChatRow.receipt(this.seen)
      : kind = _ChatRowKind.receipt,
        message = null,
        day = null,
        showName = false,
        showAvatar = false;
  const _ChatRow.threadDivider(this.seen)
      : kind = _ChatRowKind.threadDivider,
        message = null,
        day = null,
        showName = false,
        showAvatar = false;
  const _ChatRow.unread()
      : kind = _ChatRowKind.unread,
        message = null,
        day = null,
        seen = 0,
        showName = false,
        showAvatar = false;
  const _ChatRow.pending(Map<String, dynamic> this.message)
      : kind = _ChatRowKind.pending,
        day = null,
        seen = 0,
        showName = false,
        showAvatar = false;
  const _ChatRow.message(Map<String, dynamic> this.message, this.kind, {this.showName = false, this.showAvatar = false})
      : day = null,
        seen = 0;

  final _ChatRowKind kind;
  final Map<String, dynamic>? message;
  final String? day;
  final int seen;
  final bool showName;
  final bool showAvatar;

  /// Stable per row, so rows keep their state when older pages arrive.
  String get id => switch (kind) {
        _ChatRowKind.loader => 'loader:$day',
        _ChatRowKind.day => 'day:$day',
        _ChatRowKind.receipt => 'receipt',
        _ChatRowKind.unread => 'unread',
        _ChatRowKind.threadDivider => 'thread-divider',
        _ChatRowKind.pending => 'p:${message!['_local_id']}',
        _ => 'm:${message!['id']}',
      };
}
