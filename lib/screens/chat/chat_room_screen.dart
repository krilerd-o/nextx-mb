import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/chat_merge.dart';
import '../../core/chat_rules.dart';
import '../../core/entity_display.dart';
import '../../core/error_reporting.dart';
import '../../core/i18n.dart';
import '../../core/menu_access.dart';
import '../../core/nx_page_route.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../services/chat_outbox.dart';
import '../../services/realtime_service.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import '../ai/web_session_screen.dart' show WebSessionScreen;
import 'chat_sheets.dart';
import 'room/chat_call_hooks.dart';
import 'room/chat_composer.dart';
import 'room/chat_message_actions.dart';
import '../comm_ai/call_summary_bubble.dart';
import '../comm_ai/chat_summary_sheet.dart';
import 'room/chat_message_bubble.dart';
import 'room/chat_room_info_screen.dart';

/// A file on its way up (progress tray above the composer).
class _Upload {
  _Upload(this.name);
  final String name;
  final progress = ValueNotifier<double>(0);
  final cancel = CancelToken();
}

/// A chat room (or one thread when [threadRoot] is set): bubbles for every message type, long
/// press actions, swipe right to answer in a thread, optimistic send with retry, unread divider,
/// jump to any message (loads the window around it), rich composer, calls from the header.
class ChatRoomScreen extends StatefulWidget {
  const ChatRoomScreen({super.key, required this.room, this.embedded = false, this.threadRoot, this.focusMessageId});
  final Map<String, dynamic> room;
  final bool embedded;
  final Map<String, dynamic>? threadRoot;
  final String? focusMessageId;

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> {
  static const _page = 50;

  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final Map<String, GlobalKey> _keys = {};
  List<Map<String, dynamic>> _messages = [];
  List<Map<String, dynamic>> _pins = [];
  List<Map<String, dynamic>> _members = [];
  Map<String, List<String>> _readers = {};
  final Map<String, String> _typing = {};
  final Map<String, Timer> _typingExpiry = {};
  final List<_Upload> _uploads = [];
  StreamSubscription<RealtimeEvent>? _sub;
  StreamSubscription<({String clientMsgId, Map<String, dynamic> message})>? _sentSub;
  Timer? _typingDebounce;
  bool _iAmTyping = false;
  bool _loading = true;
  bool _loadingOlder = false;
  bool _loadingNewer = false;
  bool _hasOlder = true;
  bool _hasNewer = false;
  bool _sending = false;
  bool _alsoBroadcast = false;
  bool? _following;
  bool _noMarkRead = false;
  int _newBelow = 0;
  String? _lastReadAtOpen;
  bool _unreadPillHidden = false;

  /// The "New" divider is inside the visible part of the list (else the jump-to-unread pill shows).
  bool _dividerOnScreen = false;
  /// The divider is above the visible part (older messages) → the up-arrow pill makes sense.
  /// Last known value while the divider is not built; null until the first check (no flash on open).
  bool? _dividerAbove;
  final _dividerKey = GlobalKey();
  final _listAreaKey = GlobalKey();
  List<String> _quickEmoji = chatQuickReactions;
  Map<String, dynamic>? _editing;
  Map<String, dynamic>? _replyTo;
  String? _highlight;
  late Map<String, dynamic> _room = {...widget.room};

  String get _id => strId(widget.room['id']);
  String? get _me => context.read<AppConfig>().session.userId;
  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _isThread => widget.threadRoot != null;
  String? get _threadId => widget.threadRoot?['id']?.toString();
  bool get _archived => chatRoomArchived(_room);
  String get _origin => WebSessionScreen.webOrigin(context.read<AppConfig>().apiBaseUrl);

  @override
  void initState() {
    super.initState();
    if (!_isThread) RealtimeService.instance.joinChatRoom(_id);
    _sub = RealtimeService.instance.events.listen(_onEvent);
    _scroll.addListener(_onScroll);
    _controller.addListener(_onTextChanged);
    ChatOutbox.instance.attach(_api);
    ChatOutbox.instance.addListener(_onOutbox);
    _sentSub = ChatOutbox.instance.sent.listen((s) {
      if (!mounted || '${s.message['room_id'] ?? ''}' != _id && s.message['room_id'] != null) return;
      if (!_belongsHere(s.message)) return;
      setState(() => _messages = chatApplyEcho(_messages, s.message, upsertChatMessage));
    });
    chatRememberRooms([_room]);
    _load();
    _api.getChatRoomMembers(_id).then((m) {
      if (mounted) setState(() => _members = m);
    }).catchError((Object _) {});
    if (!_isThread && _room['name'] == null && _room['display_name'] == null) {
      _api.getChatRoom(_id).then((r) {
        if (!mounted || r.isEmpty) return;
        chatRememberRooms([r]);
        setState(() => _room = {..._room, ...r});
      }).catchError((Object _) {});
    }
    chatFrequentEmoji().then((e) {
      if (mounted) _quickEmoji = e;
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _sentSub?.cancel();
    ChatOutbox.instance.removeListener(_onOutbox);
    _typingDebounce?.cancel();
    for (final t in _typingExpiry.values) {
      t.cancel();
    }
    for (final u in _uploads) {
      u.cancel.cancel();
    }
    if (_iAmTyping) RealtimeService.instance.typing(_id, active: false, threadRootId: _threadId);
    if (!_isThread) RealtimeService.instance.leaveChatRoom(_id);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onOutbox() {
    if (mounted) setState(() {});
  }

  bool _belongsHere(Map<String, dynamic> m) {
    final root = m['thread_root_id']?.toString();
    if (_isThread) return root == _threadId || '${m['id']}' == _threadId;
    // Thread replies also sent to the channel show in the channel too.
    return root == null || root.isEmpty || root == 'null' || m['also_broadcast_to_channel'] == true || m['broadcast'] == true;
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
          final root = e.data['thread_root_id']?.toString();
          if (!_isThread && root != null) {
            setState(() => _messages = [
                  for (final m in _messages)
                    '${m['id']}' == root ? {...m, 'thread_reply_count': (int.tryParse('${m['thread_reply_count'] ?? 0}') ?? 0) + 1} : m,
                ]);
          }
          return;
        }
        final own = isOwnChatMessage(e.data, _me);
        if (_hasNewer && !own) {
          // Reading an older part of the history: just count it.
          setState(() => _newBelow++);
          return;
        }
        final nearBottom = _isNearBottom();
        setState(() {
          _messages = chatApplyEcho(_messages, fillChatSender(e.data, _messages), upsertChatMessage);
          if (!nearBottom && !own) _newBelow++;
        });
        final id = e.data['id']?.toString();
        if (id != null && nearBottom) _markRead(id);
        if (nearBottom || own) _scrollToBottom();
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
        if (e.roomId != null && e.roomId != _id) return;
        final root = e.data['thread_root_id']?.toString();
        if ((root ?? '') != (_threadId ?? '') && root != null) return;
        if (root == null && _isThread && e.data.containsKey('thread_root_id')) return;
        _typingExpiry[uid]?.cancel();
        _typingExpiry[uid] = Timer(const Duration(seconds: 6), () {
          if (mounted) setState(() => _typing.remove(uid));
        });
        setState(() => _typing[uid] = e.data['display_name']?.toString() ?? 'มีคน');
      case 'read_receipt':
        final uid = e.data['user_id']?.toString();
        final mid = e.data['message_id']?.toString();
        if (uid == null || mid == null || !forRoom) return;
        setState(() => _readers = applyReadReceipt(_readers, _messages, uid, mid));
      case 'user_stopped_typing':
        final uid = e.data['user_id']?.toString();
        if (uid != null && _typing.containsKey(uid)) setState(() => _typing.remove(uid));
      case 'room_updated':
        if ('${e.data['id'] ?? e.data['room_id']}' != _id) return;
        setState(() => _room = {..._room, ...e.data, 'id': _room['id']});
        chatRememberRooms([_room]);
      case 'room_prefs':
        if (e.roomId != _id) return;
        setState(() => _room = {..._room, for (final k in const ['muted', 'notify_level', 'starred', 'hidden']) if (e.data.containsKey(k)) k: e.data[k]});
      case 'room_content_updated':
        if (e.roomId != _id) return;
        switch (e.data['kind']) {
          case 'pins':
            _loadPins();
          case 'archive':
            final archived = e.data['archived'] == true;
            setState(() => _room = {..._room, 'archived_at': archived ? DateTime.now().toUtc().toIso8601String() : null, 'archived': archived});
        }
      case 'thread_follow':
        if (!_isThread || '${e.data['thread_root_id']}' != _threadId) return;
        setState(() => _following = e.data['following'] == true);
    }
  }

  void _onTextChanged() {
    final has = _controller.text.trim().isNotEmpty;
    if (has && !_iAmTyping) {
      _iAmTyping = true;
      RealtimeService.instance.typing(_id, active: true, threadRootId: _threadId);
    }
    _typingDebounce?.cancel();
    _typingDebounce = Timer(const Duration(seconds: 3), () {
      if (_iAmTyping) {
        _iAmTyping = false;
        RealtimeService.instance.typing(_id, active: false, threadRootId: _threadId);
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
        _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  /// Is the "New" divider on screen right now? Updates [_dividerOnScreen] (pill visibility).
  void _checkDivider() {
    if (!mounted) return;
    var on = false;
    bool? above = _dividerAbove;
    final box = _dividerKey.currentContext?.findRenderObject();
    final area = _listAreaKey.currentContext?.findRenderObject();
    if (box is RenderBox && area is RenderBox && box.attached && box.hasSize && area.hasSize) {
      final top = box.localToGlobal(Offset.zero, ancestor: area).dy;
      on = top + box.size.height > 0 && top < area.size.height;
      above = top + box.size.height <= 0;
    } else if (area is RenderBox && area.hasSize) {
      // not built: off screen; keep the last known side (first time: it is older than what we show)
      above ??= true;
    }
    if (on != _dividerOnScreen || above != _dividerAbove) {
      setState(() {
        _dividerOnScreen = on;
        _dividerAbove = above;
      });
    }
  }

  void _onScroll() {
    _checkDivider();
    if (!_scroll.hasClients || _loading) return;
    final pos = _scroll.position;
    if (pos.maxScrollExtent - _scroll.offset < 80 && !_loadingOlder && _hasOlder) _loadOlder();
    if (_scroll.offset < 80) {
      if (_hasNewer && !_loadingNewer) _loadNewer();
      if (!_hasNewer && _newBelow > 0) {
        setState(() => _newBelow = 0);
        final last = _messages.lastWhere((m) => !chatIsLocal(m), orElse: () => const {});
        if (last['id'] != null) _markRead('${last['id']}');
      }
    }
  }

  void _markRead(String messageId) {
    if (_noMarkRead || messageId.startsWith('local:')) return;
    if (_isThread) {
      _api.markChatThreadRead(_id, _threadId!).catchError((Object e) => debugPrint('[chat] thread read: $e'));
      return;
    }
    RealtimeService.instance.markRead(_id, messageId);
    _api.markChatRead(_id, messageId).catchError((Object e) => debugPrint('[chat] mark read: $e'));
  }

  Future<void> _load({String? focus}) async {
    focus ??= widget.focusMessageId;
    try {
      final token = _api.ensureChatFileToken(); // file links need it when the server requires one
      final page = await _api.getChatMessageWindow(_id, limit: _page, threadRoot: _threadId, focusMessageId: focus);
      await token;
      if (!mounted) return;
      setState(() {
        _messages = page.items;
        _readers = page.readers;
        _loading = false;
        _hasOlder = page.hasMoreBefore;
        _hasNewer = page.hasMoreAfter;
        _following = page.threadFollowing ?? _following;
        _lastReadAtOpen ??= page.myLastReadMessageId;
      });
      final lastId = page.items.isEmpty ? null : page.items.last['id']?.toString();
      if (lastId != null && !_hasNewer) _markRead(lastId);
      if (focus != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _jumpTo(focus!, reload: false));
      } else {
        _scrollToBottom(jump: true);
      }
      if (!_isThread) _loadPins();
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
      final list = (await _api.getChatMessageWindow(_id, limit: _page, threadRoot: _threadId)).items;
      if (!mounted) return;
      var merged = _messages;
      final known = {for (final m in merged) '${m['id']}'};
      for (final m in list) {
        // While reading older history only refresh what is on screen.
        if (_hasNewer && !known.contains('${m['id']}')) continue;
        merged = upsertChatMessage(merged, m);
      }
      setState(() => _messages = merged);
    } catch (e, s) {
      ErrorReporting.report(e, s);
    }
  }

  Future<void> _loadOlder() async {
    final first = _messages.where((m) => !chatIsLocal(m)).firstOrNull;
    if (first == null) return;
    setState(() => _loadingOlder = true);
    try {
      final page = await _api.getChatMessageWindow(_id, limit: _page, before: first['created_at']?.toString(), threadRoot: _threadId);
      if (!mounted) return;
      var merged = _messages;
      for (final m in page.items) {
        merged = upsertChatMessage(merged, m);
      }
      // Reversed list: the older page lands above, the visible messages stay put.
      setState(() {
        _messages = merged;
        _hasOlder = page.hasMoreBefore && page.items.isNotEmpty;
        _loadingOlder = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<void> _loadNewer() async {
    final last = _messages.where((m) => !chatIsLocal(m)).lastOrNull;
    if (last == null) return;
    setState(() => _loadingNewer = true);
    try {
      final page = await _api.getChatMessageWindow(_id, limit: _page, after: last['created_at']?.toString(), threadRoot: _threadId);
      if (!mounted) return;
      var merged = _messages;
      for (final m in page.items) {
        merged = upsertChatMessage(merged, m);
      }
      setState(() {
        _messages = merged;
        _hasNewer = page.hasMoreAfter && page.items.isNotEmpty;
        _loadingNewer = false;
        if (!_hasNewer) _newBelow = 0;
      });
      if (!_hasNewer && merged.isNotEmpty) _markRead('${merged.last['id']}');
    } catch (e) {
      if (mounted) setState(() => _loadingNewer = false);
    }
  }

  /// "↓ latest": back to the newest messages (reloads when an older window is open).
  Future<void> _toLatest() async {
    setState(() => _newBelow = 0);
    if (_hasNewer) {
      setState(() => _loading = true);
      await _load(focus: null);
      return;
    }
    _scrollToBottom();
    final last = _messages.lastWhere((m) => !chatIsLocal(m), orElse: () => const {});
    if (last['id'] != null) _markRead('${last['id']}');
  }

  void _snack(String text) => chatSnack(context, text);

  Future<void> _jumpTo(String id, {bool reload = true}) async {
    var index = _messages.indexWhere((m) => '${m['id']}' == id);
    if (index < 0 && reload) {
      // Not loaded: open the window around it.
      setState(() => _loading = true);
      final page = await _api.getChatMessageWindow(_id, limit: _page, threadRoot: _threadId, focusMessageId: id).catchError((Object e) {
        _snack(formatApiError(e));
        return ChatMessagePage(items: _messages, readers: _readers, hasMoreBefore: _hasOlder, hasMoreAfter: _hasNewer);
      });
      if (!mounted) return;
      setState(() {
        _messages = page.items;
        _readers = page.readers;
        _hasOlder = page.hasMoreBefore;
        _hasNewer = page.hasMoreAfter;
        _loading = false;
      });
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
      _snack('ไม่พบข้อความนี้');
      return;
    }
    await Scrollable.ensureVisible(ctx, alignment: 0.4, duration: const Duration(milliseconds: 200));
    if (!mounted) return;
    setState(() => _highlight = id);
    Future.delayed(const Duration(milliseconds: 1800), () {
      if (mounted && _highlight == id) setState(() => _highlight = null);
    });
  }

  // ---- send ---------------------------------------------------------------

  Future<void> _send(String text, Map<String, String> mentions, {List<Map<String, dynamic>>? attachments}) async {
    if (text.trim().isEmpty && (attachments == null || attachments.isEmpty)) return;
    final editing = _editing;
    if (editing != null) {
      setState(() => _sending = true);
      try {
        final updated = await _api.editChatMessage(_id, '${editing['id']}', text);
        if (!mounted) return;
        setState(() {
          _messages = upsertChatMessage(_messages, {...editing, ...updated, 'body': text, 'edited_at': updated['edited_at'] ?? DateTime.now().toIso8601String()});
          _editing = null;
        });
        _controller.clear();
      } catch (e) {
        _snack(formatApiError(e));
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      return;
    }
    // Sending a message means I am reading here again (ends "mark unread").
    _noMarkRead = false;
    // Optimistic: the bubble shows at once (sending → sent / waiting / not sent).
    final enc = chatEncodeMentions(text, mentions);
    final reply = _replyTo;
    final item = <String, dynamic>{
      'room_id': _id,
      'body': enc.body,
      if (enc.ids.isNotEmpty) 'mention_user_ids': enc.ids,
      if (attachments != null && attachments.isNotEmpty) 'attachments': attachments,
      if (reply != null) 'reply_to_id': '${reply['id']}',
      if (reply != null) 'reply_to': {...reply, 'sender_name': chatSenderName(reply)},
      if (_threadId != null) 'thread_root_id': _threadId,
      if (_threadId != null && _alsoBroadcast) 'also_broadcast': true,
    };
    setState(() {
      _replyTo = null;
      _alsoBroadcast = false;
    });
    _controller.clear();
    if (_hasNewer) await _toLatest();
    _scrollToBottom();
    final sent = await ChatOutbox.instance.enqueue(item);
    if (!mounted) return;
    if (sent != null && sent['id'] != null) {
      final withReply = reply == null ? sent : {...sent, 'reply_to': sent['reply_to'] ?? {...reply, 'sender_name': chatSenderName(reply)}};
      setState(() => _messages = chatApplyEcho(_messages, fillChatSender({'user_id': _me, ...withReply}, _messages), upsertChatMessage));
    } else {
      final failed = ChatOutbox.instance.items.where((x) => x['room_id'] == _id && x['archived'] == true);
      if (failed.isNotEmpty && !_archived) setState(() => _room = {..._room, 'archived_at': DateTime.now().toUtc().toIso8601String()});
    }
  }

  Future<void> _retry(Map<String, dynamic> m) async {
    final sent = await ChatOutbox.instance.retry('${m['client_msg_id']}');
    if (!mounted || sent == null) return;
    setState(() => _messages = chatApplyEcho(_messages, fillChatSender({'user_id': _me, ...sent}, _messages), upsertChatMessage));
  }

  Future<bool> _schedule(String text, Map<String, String> mentions) async {
    final at = await showChatTimeSheet(context, title: tr('ตั้งเวลาส่ง'), presets: chatSchedulePresets(DateTime.now()), keyPrefix: 'chat-schedule');
    if (at == null || !mounted) return false;
    final enc = chatEncodeMentions(text, mentions);
    try {
      await _api.scheduleChatMessage(_id, body: enc.body, sendAt: at, mentionIds: enc.ids, threadRootId: _threadId, replyToId: _replyTo?['id']?.toString());
      if (!mounted) return true;
      setState(() => _replyTo = null);
      _controller.clear();
      _snack('ตั้งเวลาส่งแล้ว — ${chatShortWhen(at)}');
      return true;
    } catch (e) {
      _snack(formatApiError(e));
      return false;
    }
  }

  /// Uploads (at most 3 at a time, each with progress + cancel), then one message with them.
  Future<void> _sendFiles(List<ChatPickedFile> files, {String text = ''}) async {
    final jobs = [for (final f in files) (file: f, up: _Upload(f.name))];
    setState(() => _uploads.addAll(jobs.map((j) => j.up)));
    final uploaded = <Map<String, dynamic>>[];
    var failed = false;
    for (var i = 0; i < jobs.length; i += 3) {
      await Future.wait([
        for (final j in jobs.skip(i).take(3))
          () async {
            try {
              final out = await _api.uploadChatFile(
                _id,
                MultipartFile.fromBytes(j.file.bytes, filename: j.file.name),
                cancel: j.up.cancel,
                onProgress: (sent, total) => j.up.progress.value = total <= 0 ? 0 : sent / total,
              );
              uploaded.add(out);
            } catch (e) {
              if (!j.up.cancel.isCancelled) {
                failed = true;
                _snack(formatApiError(e));
              }
            }
          }(),
      ]);
    }
    if (!mounted) return;
    setState(() => _uploads.removeWhere((u) => jobs.any((j) => j.up == u)));
    if (uploaded.isEmpty) return;
    if (failed && uploaded.length < files.length) _snack('ส่งได้ ${uploaded.length} จาก ${files.length} ไฟล์');
    await _send(text, const {}, attachments: uploaded);
  }

  // ---- links --------------------------------------------------------------

  Future<void> _openUrl(String url) async {
    final link = parseChatLink(url);
    final host = Uri.tryParse(url)?.host ?? '';
    final internal = link != null && (host.isEmpty || host == Uri.tryParse(_origin)?.host || url.startsWith('/'));
    if (internal) {
      final thread = link.threadRootId;
      if (link.roomId == _id && (thread ?? '') == (_threadId ?? '') && link.messageId != null) {
        await _jumpTo(link.messageId!);
        return;
      }
      if (link.roomId == _id && thread == null && link.messageId == null) return;
      await openChatMessage(context, roomId: link.roomId, room: link.roomId == _id ? _room : null, messageId: link.messageId, threadRootId: thread);
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  // ---- actions ------------------------------------------------------------

  Future<void> _openThread(Map<String, dynamic> m) async {
    await nxPush<void>(context, ChatRoomScreen(room: _room, threadRoot: m));
    _refreshLatest();
  }

  Future<void> _onLongPress(Map<String, dynamic> m) async {
    if (m['deleted_at'] != null || chatIsLocal(m)) return;
    final mine = isOwnChatMessage(m, _me);
    final text = chatPlainText(m['body']?.toString());
    final action = await showChatMessageActions(
      context,
      mine: mine,
      pinned: _isPinned(m),
      hasText: text.isNotEmpty,
      canThread: !_isThread,
      saved: m['saved'] == true,
      canLink: true,
      canMarkUnread: !_isThread,
      reactions: _quickEmoji,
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
            await _openThread(m);
          case ChatActionKind.copy:
            await Clipboard.setData(ClipboardData(text: text));
            _snack('คัดลอกข้อความแล้ว');
          case ChatActionKind.copyLink:
            final root = _threadId ?? m['thread_root_id']?.toString();
            await Clipboard.setData(ClipboardData(text: chatPermalink(_origin, _id, id, threadRootId: root == 'null' ? null : root)));
            _snack('คัดลอกลิงก์แล้ว');
          case ChatActionKind.share:
            await Share.share(text);
          case ChatActionKind.forward:
            final n = await showChatForwardSheet(context, fromRoomId: _id, message: m);
            if (n != null) _snack('ส่งต่อแล้ว $n ห้อง');
          case ChatActionKind.pin || ChatActionKind.unpin:
            try {
              await _api.setChatPin(_id, id, pinned: kind == ChatActionKind.pin);
              _snack(kind == ChatActionKind.pin ? 'ปักหมุดแล้ว' : 'เลิกปักหมุดแล้ว');
              await _loadPins();
            } catch (e) {
              _snack(formatApiError(e));
            }
          case ChatActionKind.save || ChatActionKind.unsave:
            final save = kind == ChatActionKind.save;
            try {
              save ? await _api.saveChatMessage(_id, id) : await _api.unsaveChatMessage(id);
              if (!mounted) return;
              setState(() => _messages = [for (final x in _messages) '${x['id']}' == id ? {...x, 'saved': save} : x]);
              _snack(save ? 'บันทึกไว้ดูภายหลังแล้ว' : 'เอาออกจากดูภายหลังแล้ว');
            } catch (e) {
              _snack(formatApiError(e));
            }
          case ChatActionKind.remind:
            final at = await showChatTimeSheet(context, title: tr('เตือนฉัน'), presets: chatReminderPresets(DateTime.now()), keyPrefix: 'chat-remind');
            if (at == null) return;
            try {
              await _api.remindChatMessage(_id, id, at);
              _snack('จะเตือน ${chatShortWhen(at)}');
            } catch (e) {
              _snack(formatApiError(e));
            }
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
            _controller.text = text;
            _controller.selection = TextSelection.collapsed(offset: text.length);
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
  /// it, stop marking read while reading on (until I send or open the room again), and tell the
  /// room list so its badge shows the unread count at once.
  void _markedUnread(String messageId, Map<String, dynamic> st) {
    final lastRead = chatLastReadBefore(_messages, messageId, serverLastRead: st['last_read_message_id']?.toString());
    // server count first; else count like the divider does (numeric ids from this one on, not mine,
    // not deleted). Newer pages not loaded yet → at least what we can see; never 0.
    final from = int.tryParse(messageId);
    final counted = from == null
        ? 1
        : _messages.where((m) {
            final id = int.tryParse('${m['id']}');
            return id != null && id >= from && !isOwnChatMessage(m, _me) && !chatIsLocal(m) && m['deleted_at'] == null && m['is_deleted'] != true;
          }).length;
    final unread = int.tryParse('${st['unread_count'] ?? ''}') ?? (counted < 1 ? 1 : counted);
    _noMarkRead = true;
    setState(() {
      _lastReadAtOpen = lastRead;
      _unreadPillHidden = false;
      _dividerOnScreen = true; // it is next to the message I just pressed
    });
    RealtimeService.instance.emitLocal('read_state', {
      'room_id': _id,
      'unread_count': unread,
      'last_read_message_id': ?lastRead,
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkDivider());
  }

  Future<void> _react(Map<String, dynamic> m, String emoji) async {
    final already = chatReactions(m).any((r) => r['emoji'] == emoji && r['me'] == true);
    HapticFeedback.selectionClick();
    if (!already) chatRecordEmoji(emoji);
    try {
      await _api.reactChatMessage(_id, '${m['id']}', emoji, remove: already);
      await _refreshLatest();
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  void _showReactors(Map<String, dynamic> m, String emoji) {
    final r = chatReactions(m).firstWhere((x) => x['emoji'] == emoji, orElse: () => const {});
    final ids = r['user_ids'] is List ? [for (final u in r['user_ids'] as List) '$u'] : const <String>[];
    final names = [
      for (final uid in ids)
        uid == _me ? tr('คุณ') : chatSenderName(_members.firstWhere((x) => '${x['user_id']}' == uid, orElse: () => {'user_id': uid})),
    ];
    showChatReactorsSheet(context, emoji: emoji, names: names);
  }

  Future<void> _toggleFollow() async {
    final next = !(_following ?? true);
    setState(() => _following = next);
    try {
      HapticFeedback.selectionClick();
      await _api.setChatThreadFollow(_id, _threadId!, follow: next);
    } catch (e) {
      if (mounted) setState(() => _following = !next);
      _snack(formatApiError(e));
    }
  }

  Future<void> _openInfo() async {
    final res = await Navigator.of(context).push<ChatInfoResult>(MaterialPageRoute(
      builder: (_) => ChatRoomInfoScreen(room: _room, onChanged: (r) => setState(() => _room = r)),
    ));
    if (res == null || !mounted) return;
    if (res.left) {
      if (!widget.embedded) Navigator.of(context).maybePop();
      return;
    }
    if (res.jumpTo != null) _jumpTo(res.jumpTo!);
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
    final title = _isThread ? tr('เธรด') : chatRoomTitle(_room);
    final topic = '${_room['topic'] ?? ''}'.trim();
    final sub = typingNames.isNotEmpty
        ? '${typingNames.join(', ')} ${tr('กำลังพิมพ์…')}'
        : !RealtimeService.instance.connected
            ? tr('ออฟไลน์ — กำลังเชื่อมต่อ')
            : _isThread
                ? chatRoomTitle(_room)
                : topic.isNotEmpty
                    ? topic
                    : chatRoomIsDm(_room)
                        ? ''
                        : tr('${_members.isNotEmpty ? _members.length : (_room['member_count'] ?? '')} สมาชิก');
    return AppBar(
      automaticallyImplyLeading: !widget.embedded,
      // No back button (embedded pane / opened as the first page): keep the title off the edge.
      titleSpacing: widget.embedded || !(ModalRoute.of(context)?.canPop ?? false) ? 16 : 0,
      title: InkWell(
        key: const ValueKey('chat-room-title'),
        onTap: _isThread ? null : _openInfo,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
          if (!_isThread) ...[ChatRoomAvatar(room: _room, size: 36), const SizedBox(width: 10)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                if (_room['muted'] == true) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(NxI.bellSlash, size: 14, color: cs.onSurfaceVariant)),
                if (_archived) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(NxI.archive, size: 14, color: cs.onSurfaceVariant)),
              ]),
              if (sub.isNotEmpty)
                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: typingNames.isNotEmpty ? cs.primary : cs.onSurfaceVariant)),
            ]),
          ),
        ]),
        ),
      ),
      actions: [
        if (_isThread)
          TextButton(
            key: const ValueKey('chat-thread-follow'),
            onPressed: _toggleFollow,
            child: Text(tr(_following == false ? 'ติดตาม' : 'เลิกติดตาม')),
          ),
        if (!_isThread && MenuAccess.allow(context.read<AppConfig>().session, MenuAccess.commAi))
          IconButton(
            key: const ValueKey('chat-ai-summary'),
            tooltip: tr('ไอแซคสรุปแชท'),
            icon: const Icon(NxI.sparkle, color: Color(0xFF7C3AED)),
            onPressed: () => showChatSummarySheet(context, roomId: _id, roomName: chatRoomTitle(_room)),
          ),
        if (!_isThread && ChatCallHooks.available && !_archived) ...[
          IconButton(key: const ValueKey('chat-call-voice'), tooltip: tr('โทรด้วยเสียง'), icon: const Icon(NxI.phone), onPressed: () => _call(false)),
          IconButton(key: const ValueKey('chat-call-video'), tooltip: tr('วิดีโอคอล'), icon: const Icon(NxI.videoCamera), onPressed: () => _call(true)),
        ],
      ],
    );
  }

  Widget _pill({required Key key, required IconData icon, required String label, required VoidCallback onTap, VoidCallback? onDismiss, Key? dismissKey}) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      key: key,
      color: cs.primary,
      elevation: 2,
      shadowColor: Colors.black26,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 8, onDismiss == null ? 16 : 4, 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 16, color: cs.onPrimary),
                const SizedBox(width: 6),
                Text(tr(label), style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
        if (onDismiss != null)
          InkWell(
            key: dismissKey,
            onTap: onDismiss,
            child: Semantics(
              button: true,
              label: tr('ปิด'),
              child: SizedBox(width: 44, height: 48, child: Icon(NxI.x, size: 16, color: cs.onPrimary)),
            ),
          ),
      ]),
    );
  }

  /// First message after my last read one (not mine) — where the "New" line goes.
  String? _firstUnreadId(List<Map<String, dynamic>> list) {
    final last = int.tryParse(_lastReadAtOpen ?? '');
    if (last == null || _isThread) return null;
    for (final m in list) {
      final id = int.tryParse('${m['id']}');
      if (id != null && id > last && !isOwnChatMessage(m, _me)) return '$id';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    // Server messages + my messages still on their way out.
    final known = {for (final m in _messages) if (m['client_msg_id'] != null) '${m['client_msg_id']}'};
    final pending = [
      for (final i in ChatOutbox.instance.forRoom(_id, threadRootId: _threadId))
        if (!known.contains('${i['client_msg_id']}')) chatPendingMessage(i, me: _me),
    ];
    final shown = _hasNewer ? _messages : [..._messages.where((m) => !chatIsLocal(m)), ...pending];
    final firstUnread = _firstUnreadId(shown);
    final unreadCount = firstUnread == null ? 0 : shown.where((m) => (int.tryParse('${m['id']}') ?? 0) >= int.parse(firstUnread) && !isOwnChatMessage(m, _me)).length;

    // Rows top → bottom as plain data; widgets are built lazily by the reversed builder.
    final rows = <_ChatRow>[];
    String? prevDay;
    String? prevUser;
    final byId = {for (final m in shown) '${m['id']}': m};
    final userNames = {for (final u in _members) '${u['user_id']}': chatSenderName(u)};
    for (var i = 0; i < shown.length; i++) {
      final m = shown[i];
      final day = _day(m['created_at']);
      if (day.isNotEmpty && day != prevDay) {
        rows.add(_ChatRow.day(day));
        prevUser = null;
      }
      prevDay = day;
      if ('${m['id']}' == firstUnread) {
        rows.add(const _ChatRow.unread());
        prevUser = null;
      }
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
      final uid = m['user_id']?.toString();
      final next = i + 1 < shown.length ? shown[i + 1] : null;
      final lastOfRun = next == null || next['user_id']?.toString() != uid || _day(next['created_at']) != day || next['kind'] == 'call';
      rows.add(_ChatRow.message(m, _ChatRowKind.bubble, showName: uid != prevUser, showAvatar: lastOfRun));
      prevUser = uid;
      // Thread: a "N replies" line under the root message (Slack), so the root reads as the topic.
      if (_isThread && '${m['id']}' == _threadId) {
        // the real total (window may hold only part of a long thread); loaded sent replies as a floor
        final loaded = shown.where((x) => '${x['id']}' != _threadId && !chatIsLocal(x)).length;
        final total = int.tryParse('${m['thread_reply_count'] ?? widget.threadRoot?['thread_reply_count'] ?? ''}') ?? 0;
        rows.add(_ChatRow.replies(total > loaded ? total : loaded));
        prevUser = null;
      }
    }
    if (!_isThread && !_hasNewer && shown.isNotEmpty && isOwnChatMessage(shown.last, _me) && !chatIsLocal(shown.last)) {
      rows.add(_ChatRow.receipt(readCountForLastOwn(_messages, _readers, _me)));
    }

    Widget buildRow(_ChatRow row) {
      switch (row.kind) {
        case _ChatRowKind.loader:
        case _ChatRowKind.newerLoader:
          return const Padding(
            padding: EdgeInsets.all(8),
            child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
          );
        case _ChatRowKind.unread:
          return KeyedSubtree(
            key: _dividerKey,
            child: Padding(
            key: const ValueKey('chat-new-divider'),
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Expanded(child: Divider(color: cs.error)),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(tr('ใหม่'), style: theme.textTheme.labelSmall?.copyWith(color: cs.error, fontWeight: FontWeight.w700))),
              Expanded(child: Divider(color: cs.error)),
            ]),
          ),
          );
        case _ChatRowKind.replies:
          return Padding(
            key: const ValueKey('chat-thread-replies'),
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
            child: Row(children: [
              Text(tr(row.seen == 0 ? 'ยังไม่มีการตอบกลับ' : '${row.seen} การตอบกลับ'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
              const SizedBox(width: 8),
              Expanded(child: Divider(color: cs.outlineVariant)),
            ]),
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
        case _ChatRowKind.receipt:
          final seen = row.seen;
          return Padding(
            padding: const EdgeInsets.only(top: 2, right: 4),
            child: Align(
              alignment: Alignment.centerRight,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(seen == 0 ? NxI.check : NxI.checks, size: 14, color: seen == 0 ? cs.onSurfaceVariant : cs.primary),
                const SizedBox(width: 3),
                Text(tr(seen == 0 ? 'ส่งแล้ว' : 'อ่านแล้ว${seen > 1 ? ' $seen' : ''}'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              ]),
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
            child: ChatMessageBubble(
              message: m,
              me: _me,
              showName: row.showName,
              showAvatar: row.showAvatar,
              highlighted: _highlight == id,
              inThread: _isThread,
              replyFallback: replyId == null ? null : byId[replyId],
              onLongPress: () => _onLongPress(m),
              // Swipe right: answer in a thread (inside a thread: quote it).
              onReply: _archived
                  ? null
                  : _isThread
                      ? () => setState(() {
                            _replyTo = m;
                            _editing = null;
                          })
                      : () => _openThread(m),
              onJumpTo: _jumpTo,
              onReact: _archived ? null : (e) => _react(m, e),
              onShowReactors: (e) => _showReactors(m, e),
              onOpenThread: () => _openThread(m),
              onOpenUrl: _openUrl,
              onRetry: () => _retry(m),
              onDiscard: () => ChatOutbox.instance.remove('${m['client_msg_id']}'),
              userNames: userNames,
            ),
          );
      }
    }

    final all = [if (_loadingOlder) const _ChatRow.loader(), ...rows, if (_loadingNewer) const _ChatRow.newerLoader()];
    final rowIndex = {for (var i = 0; i < all.length; i++) all[i].id: i};
    // Jump to the first unread: whenever its "New" divider is off screen (any count), until dismissed.
    final showUnreadPill = firstUnread != null && !_unreadPillHidden && !_dividerOnScreen && _dividerAbove == true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkDivider());
    final showLatestPill = _newBelow > 0 || _hasNewer;

    return Scaffold(
      appBar: _header(),
      body: Column(children: [
        if (_archived)
          Material(
            key: const ValueKey('chat-archived-banner'),
            color: cs.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(children: [
                Icon(NxI.archive, size: 18, color: cs.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(child: Text(tr('ห้องนี้ถูกเก็บถาวร — อ่านได้อย่างเดียว'), style: theme.textTheme.bodyMedium)),
              ]),
            ),
          ),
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
          child: _loading && _messages.isEmpty
              ? const NxSkeletonChat()
              : shown.isEmpty
                  ? Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(NxI.chatCircle, size: 48, color: cs.onSurfaceVariant),
                        const SizedBox(height: 8),
                        Text(tr('เริ่มบทสนทนาได้เลย'), style: theme.textTheme.bodyLarge),
                      ]),
                    )
                  : Stack(key: _listAreaKey, children: [
                      // Reversed + lazy: opens at the newest message without laying out the
                      // whole history, and only the rows near the screen are built.
                      ListView.builder(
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
                      if (_loading) const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(minHeight: 2)),
                      if (showUnreadPill)
                        Positioned(
                          top: 10,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: _pill(
                              key: const ValueKey('chat-jump-unread'),
                              icon: NxI.arrowUp,
                              label: '$unreadCount ข้อความใหม่',
                              onTap: () {
                                setState(() => _unreadPillHidden = true);
                                _jumpTo(firstUnread);
                              },
                              dismissKey: const ValueKey('chat-jump-unread-dismiss'),
                              onDismiss: () => setState(() => _unreadPillHidden = true),
                            ),
                          ),
                        ),
                      if (showLatestPill)
                        Positioned(
                          bottom: 10,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: _pill(
                              key: const ValueKey('chat-new-below'),
                              icon: NxI.arrowDown,
                              label: _newBelow > 0 ? '$_newBelow ข้อความใหม่' : 'ไปข้อความล่าสุด',
                              onTap: _toLatest,
                            ),
                          ),
                        ),
                    ]),
        ),
        if (_uploads.isNotEmpty)
          Container(
            key: const ValueKey('chat-upload-tray'),
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < _uploads.length; i++)
                Row(children: [
                  Icon(NxI.paperclip, size: 16, color: cs.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(_uploads[i].name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium),
                      const SizedBox(height: 3),
                      ValueListenableBuilder<double>(
                        valueListenable: _uploads[i].progress,
                        builder: (_, v, _) => LinearProgressIndicator(value: v <= 0 ? null : v, minHeight: 3),
                      ),
                    ]),
                  ),
                  IconButton(
                    key: ValueKey('chat-upload-cancel-$i'),
                    tooltip: tr('ยกเลิก'),
                    icon: const Icon(NxI.x, size: 18),
                    onPressed: () => _uploads[i].cancel.cancel(),
                  ),
                ]),
            ]),
          ),
        ChatComposer(
          controller: _controller,
          draftKey: 'chat_draft_${context.read<AppConfig>().businessScope}_$_id${_threadId == null ? '' : '_t$_threadId'}',
          roomId: _id,
          threadRootId: _threadId,
          members: [for (final m in _members) if ('${m['user_id']}' != _me) m],
          allowBroadcastMentions: !chatRoomIsDirect(_room),
          sending: _sending,
          enabled: !_archived,
          replyTo: _replyTo,
          onCancelReply: () => setState(() => _replyTo = null),
          editing: _editing,
          onCancelEdit: () {
            setState(() => _editing = null);
            _controller.clear();
          },
          onSend: (text, mentions) => _send(text, mentions),
          onSchedule: _schedule,
          alsoBroadcast: _isThread && !chatRoomIsDirect(_room) ? _alsoBroadcast : null,
          onAlsoBroadcast: (v) => setState(() => _alsoBroadcast = v),
          onFiles: (files) => _sendFiles(files),
          onVoice: (file, _) => _sendFiles([file]),
        ),
      ]),
    );
  }
}

enum _ChatRowKind { loader, newerLoader, unread, day, bubble, callSummary, callLog, receipt, replies }

/// One row of the message list (built lazily).
class _ChatRow {
  const _ChatRow.loader()
      : kind = _ChatRowKind.loader,
        message = null,
        day = null,
        seen = 0,
        showName = false,
        showAvatar = false;
  const _ChatRow.newerLoader()
      : kind = _ChatRowKind.newerLoader,
        message = null,
        day = null,
        seen = 0,
        showName = false,
        showAvatar = false;
  const _ChatRow.unread()
      : kind = _ChatRowKind.unread,
        message = null,
        day = null,
        seen = 0,
        showName = false,
        showAvatar = false;
  const _ChatRow.day(String this.day)
      : kind = _ChatRowKind.day,
        message = null,
        seen = 0,
        showName = false,
        showAvatar = false;
  const _ChatRow.replies(this.seen)
      : kind = _ChatRowKind.replies,
        message = null,
        day = null,
        showName = false,
        showAvatar = false;
  const _ChatRow.receipt(this.seen)
      : kind = _ChatRowKind.receipt,
        message = null,
        day = null,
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
        _ChatRowKind.loader => 'loader',
        _ChatRowKind.newerLoader => 'loader-newer',
        _ChatRowKind.unread => 'unread',
        _ChatRowKind.day => 'day:$day',
        _ChatRowKind.receipt => 'receipt',
        _ChatRowKind.replies => 'replies',
        _ => 'm:${message!['client_msg_id'] != null && chatIsLocal(message!) ? 'local:${message!['client_msg_id']}' : message!['id']}',
      };
}
