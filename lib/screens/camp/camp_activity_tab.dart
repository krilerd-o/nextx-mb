import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/html_display.dart';
import '../../core/i18n.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../services/realtime_service.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import '../chat/chat_activity_screen.dart' show chatFeedName;
import '../chat/chat_home_screen.dart' show isChatListEvent;
import '../chat/home/chat_list_widgets.dart';
import '../chat/room/chat_message_bubble.dart' show chatSenderName;
import '../chat/room/chat_task_sheet.dart';
import '../chat/room/chat_v4.dart' show chatRemindMe;
import 'camp_customer.dart' show openCampCaseCreate;
import 'camp_home_parts.dart';
import 'camp_hub.dart';
import '../../widgets/nx_net_image.dart';

/// Activity filters (Slack: All · DMs · Mentions · Threads · Reactions).
const campActivityFilters = <(String, String, IconData)>[
  ('all', 'ทั้งหมด', NxI.bell),
  ('dm', 'ข้อความ', NxI.chatsCircle),
  ('mention', 'กล่าวถึง', NxI.at),
  ('thread_reply', 'เธรด', NxI.thread),
  ('reaction', 'รีแอคชัน', NxI.smiley),
];

const campQuickReactions = ['👍', '❤️', '😂', '🎉', '👀', '✅'];

/// "วันนี้" / "เมื่อวาน" / "สัปดาห์นี้" / "ก่อนหน้านี้".
String campActivityDay(dynamic at, {DateTime? now}) {
  final d = parseThai('${at ?? ''}');
  if (d == null) return 'ก่อนหน้านี้';
  final n = now ?? thaiNow();
  final diff = DateTime(n.year, n.month, n.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  if (diff <= 0) return 'วันนี้';
  if (diff == 1) return 'เมื่อวาน';
  if (diff < 7) return 'สัปดาห์นี้';
  return 'ก่อนหน้านี้';
}

/// Items of one filter, newest first; [unreadOnly] keeps new ones.
List<Map<String, dynamic>> campActivityView(List<Map<String, dynamic>> items, String filter, {bool unreadOnly = false, Set<String> read = const {}}) => [
  for (final it in items)
    if ((filter == 'all' || it['type'] == filter) && (!unreadOnly || campActivityUnread(it, read))) it,
];

bool campActivityUnread(Map<String, dynamic> it, Set<String> read) => it['unread'] == true && !read.contains('${it['key']}');

/// กิจกรรม — the Slack Activity tab and more: grouped by day, swipe right =
/// read, swipe left = remind me, reply / react right on the card, long-press =
/// make a task or a case from the message.
class CampActivityTab extends StatefulWidget {
  const CampActivityTab({super.key, required this.hub});
  final CampHub hub;

  @override
  State<CampActivityTab> createState() => _CampActivityTabState();
}

class _CampActivityTabState extends State<CampActivityTab> {
  List<Map<String, dynamic>>? _items;
  Object? _error;
  var _filter = 'all';
  var _unreadOnly = false;
  final Set<String> _read = {};
  final Set<String> _reacted = {};
  StreamSubscription<RealtimeEvent>? _sub;
  Timer? _debounce;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _sub = RealtimeService.instance.events.where((e) => e.type == 'activity_changed' || isChatListEvent(e)).listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 1500), _load);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await _api.getChatActivity(limit: 80, includeDm: true);
      if (!mounted) return;
      setState(() {
        _items = list;
        _error = null;
        _read.clear();
      });
      _publish();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Bar badge = new items that are not DMs (DMs have their own tab badge), like the server's count.
  void _publish() {
    final n = (_items ?? const []).where((it) => it['type'] != 'dm' && campActivityUnread(it, _read)).length;
    widget.hub.setActivityUnread(n);
  }

  Map<String, dynamic> _msg(Map<String, dynamic> it) => it['message'] is Map ? Map<String, dynamic>.from(it['message'] as Map) : <String, dynamic>{};
  Map<String, dynamic> _room(Map<String, dynamic> it) {
    final brief = it['room'] is Map ? Map<String, dynamic>.from(it['room'] as Map) : <String, dynamic>{'id': _msg(it)['room_id']};
    return {...brief, ...?widget.hub.roomById('${brief['id']}')};
  }

  Future<void> _markRead(Map<String, dynamic> it) async {
    final key = '${it['key'] ?? ''}';
    if (key.isEmpty || !campActivityUnread(it, _read)) return;
    HapticFeedback.lightImpact();
    setState(() => _read.add(key));
    _publish();
    try {
      await _api.markChatActivityRead([key]);
    } catch (e) {
      setState(() => _read.remove(key));
      _publish();
      _snack(formatApiError(e));
    }
  }

  Future<void> _markAll() async {
    try {
      await _api.markChatActivitySeen();
      if (!mounted) return;
      setState(() {
        for (final it in _items ?? const <Map<String, dynamic>>[]) {
          _read.add('${it['key']}');
        }
      });
      _publish();
      _snack(tr('อ่านกิจกรรมทั้งหมดแล้ว'));
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _open(Map<String, dynamic> it) async {
    unawaited(_markRead(it));
    final msg = _msg(it);
    await widget.hub.open?.call(_room(it), focus: msg['id']?.toString());
  }

  Future<void> _remind(Map<String, dynamic> it) async {
    final msg = _msg(it);
    if (msg['id'] == null) return;
    await chatRemindMe(context, _api, '${_room(it)['id']}', msg);
  }

  Future<void> _react(Map<String, dynamic> it, String emoji) async {
    final msg = _msg(it);
    final key = '${msg['id']}:$emoji';
    HapticFeedback.selectionClick();
    final remove = _reacted.contains(key);
    setState(() => remove ? _reacted.remove(key) : _reacted.add(key));
    try {
      await _api.reactChatMessage('${_room(it)['id']}', '${msg['id']}', emoji, remove: remove);
      unawaited(_markRead(it));
    } catch (e) {
      setState(() => remove ? _reacted.add(key) : _reacted.remove(key));
      _snack(formatApiError(e));
    }
  }

  /// Reply without opening the room: in the thread of a channel message, straight into a DM.
  Future<void> _reply(Map<String, dynamic> it) async {
    final msg = _msg(it);
    final room = _room(it);
    final dm = CampHub.isDm(room) || it['type'] == 'dm';
    final root = msg['thread_root_id'] != null && '${msg['thread_root_id']}' != 'null' ? '${msg['thread_root_id']}' : (dm ? null : '${msg['id']}');
    final text = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _ReplySheet(
        title: root == null ? '${tr('ตอบใน')} ${chatRoomTitle(room)}' : '${tr('ตอบในเธรด')} · ${chatRoomTitle(room)}',
        quote: stripHtmlPreview(chatPlainText(msg['body']?.toString()), maxLen: 120),
      ),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    try {
      await _api.postChatMessage('${room['id']}', text.trim(), threadRootId: root, sourceUi: 'camp');
      unawaited(_markRead(it));
      _snack(tr('ส่งแล้ว'));
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _more(Map<String, dynamic> it) async {
    HapticFeedback.mediumImpact();
    final msg = _msg(it);
    if (msg['id'] == null) return;
    final room = _room(it);
    final pick = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(key: const ValueKey('camp-act-menu-task'), leading: const Icon(NxI.checkSquare), title: Text(tr('สร้างงานจากข้อความนี้')), onTap: () => Navigator.pop(ctx, 'task')),
          if (!CampHub.isDm(room))
            ListTile(key: const ValueKey('camp-act-menu-case'), leading: const Icon(NxI.headset), title: Text(tr('เปิดเคสจากข้อความนี้')), onTap: () => Navigator.pop(ctx, 'case')),
          ListTile(key: const ValueKey('camp-act-menu-remind'), leading: const Icon(NxI.clock), title: Text(tr('เตือนฉันภายหลัง')), onTap: () => Navigator.pop(ctx, 'remind')),
          if (campActivityUnread(it, _read))
            ListTile(key: const ValueKey('camp-act-menu-read'), leading: const Icon(NxI.checks), title: Text(tr('ทำเครื่องหมายว่าอ่านแล้ว')), onTap: () => Navigator.pop(ctx, 'read')),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'task':
        final base = context.read<AppConfig>().apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
        final done = await showChatCreateTaskSheet(context, room: room, message: msg, messageLink: '$base/camp?room=${room['id']}&mid=${msg['id']}', sourceUi: 'camp');
        if (done != null) _snack(tr(done.key.startsWith('#') ? 'สร้างงานแล้ว' : 'สร้างงาน ${done.key} แล้ว'));
      case 'case':
        await openCampCaseCreate(context, room: room, messages: [msg], nameOf: chatSenderName);
      case 'remind':
        await _remind(it);
      case 'read':
        await _markRead(it);
    }
  }

  Widget _chips(List<Map<String, dynamic>> items) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 46,
      // every chip is built (few of them): taps and counts work even off-screen
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        child: Row(children: [
          for (final (id, label, icon) in campActivityFilters)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Builder(builder: (context) {
                final on = _filter == id;
                final n = id == 'all' ? 0 : campActivityView(items, id, unreadOnly: true, read: _read).length;
                return ChoiceChip(
                  key: ValueKey('camp-act-filter-$id'),
                  showCheckmark: false,
                  avatar: Icon(icon, size: 15, color: on ? cs.onPrimary : cs.onSurfaceVariant),
                  selectedColor: cs.primary,
                  labelStyle: TextStyle(color: on ? cs.onPrimary : null, fontWeight: on ? FontWeight.w700 : null),
                  label: Text(n > 0 ? '${tr(label)} $n' : tr(label)),
                  selected: on,
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    setState(() => _filter = id);
                  },
                );
              }),
            ),
        ]),
      ),
    );
  }

  Widget _card(Map<String, dynamic> it) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final msg = _msg(it);
    final room = _room(it);
    final type = '${it['type']}';
    final key = '${it['key'] ?? '$type-${msg['id']}-${it['emoji'] ?? ''}'}';
    final unread = campActivityUnread(it, _read);
    final actor = type == 'reaction' || type == 'channel_invite' ? it['actor'] as Map? : msg['sender'] as Map?;
    final who = chatFeedName(actor).isNotEmpty ? chatFeedName(actor) : chatSenderName(msg);
    final roomName = chatRoomTitle(room);
    final what = switch (type) {
      'mention' => 'กล่าวถึงคุณใน $roomName',
      'thread_reply' => 'ตอบในเธรดใน $roomName',
      'reaction' => 'รีแอค ${it['emoji'] ?? ''} ข้อความของคุณใน $roomName',
      'channel_invite' => 'เพิ่มคุณเข้า $roomName',
      'dm' => CampHub.isDm(room) && chatRoomIsDm(room) ? 'ส่งข้อความถึงคุณ' : 'ส่งข้อความใน $roomName',
      _ => roomName,
    };
    final (icon, color) = switch (type) {
      'mention' => (NxI.at, const Color(0xFFE5484D)),
      'thread_reply' => (NxI.thread, cs.primary),
      'reaction' => (NxI.smiley, Colors.amber.shade700),
      'channel_invite' => (NxI.hash, const Color(0xFF10B981)),
      _ => (NxI.chatsCircle, const Color(0xFF6366F1)),
    };
    final body = stripHtmlPreview(chatPlainText(msg['body']?.toString()), maxLen: 220);
    final atts = msg['attachments'] is List ? msg['attachments'] as List : const [];
    final image = [for (final a in atts) if (a is Map && '${a['mime_type'] ?? a['file_type'] ?? ''}'.startsWith('image/')) a].firstOrNull;
    final canAct = msg['id'] != null && type != 'channel_invite';
    final card = Material(
      color: unread ? Color.alphaBlend(cs.primary.withValues(alpha: 0.05), cs.surface) : cs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5))),
      child: InkWell(
        key: ValueKey('camp-act-$key'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(it),
        onLongPress: canAct ? () => _more(it) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Stack(clipBehavior: Clip.none, children: [
              NxAvatar(label: who.isEmpty ? '?' : who, size: 40, imageUrl: nxPhotoOf(actor) ?? nxPhotoOf(msg)),
              Positioned(
                right: -4,
                bottom: -4,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)),
                  child: Icon(icon, size: 10, color: Colors.white),
                ),
              ),
            ]),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(children: [
                        TextSpan(text: who.isEmpty ? tr('มีคน') : who, style: const TextStyle(fontWeight: FontWeight.w800)),
                        TextSpan(text: ' ${tr(what)}', style: TextStyle(color: cs.onSurfaceVariant)),
                      ]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(tr(chatRoomTime(it['at'] ?? msg['created_at'])), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                  if (unread)
                    Container(
                      key: ValueKey('camp-act-dot-$key'),
                      margin: const EdgeInsets.only(left: 6, top: 4),
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(color: Color(0xFFE5484D), shape: BoxShape.circle),
                    ),
                ]),
                if (body.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(body, maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: unread ? FontWeight.w600 : null)),
                  ),
                if (image != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: NxNetImage(
                        _api.chatFileUrl('${image['file_path'] ?? ''}'),
                        height: 110,
                        width: 160,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                if (canAct)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    // Narrow list (tablet split view): drop quick reactions
                    // that do not fit instead of overflowing.
                    child: LayoutBuilder(builder: (context, box) => Row(children: [
                      _MiniAction(key: ValueKey('camp-act-reply-$key'), icon: NxI.arrowBendUpLeft, label: 'ตอบ', onTap: () => _reply(it)),
                      for (final e in campQuickReactions.take(((box.maxWidth - 120) / 46).floor().clamp(0, 3)))
                        _MiniAction(
                          key: ValueKey('camp-act-react-$key-$e'),
                          emoji: e,
                          on: _reacted.contains('${msg['id']}:$e'),
                          onTap: () => _react(it, e),
                        ),
                      const Spacer(),
                      IconButton(
                        key: ValueKey('camp-act-more-$key'),
                        visualDensity: VisualDensity.compact,
                        tooltip: tr('เพิ่มเติม'),
                        icon: Icon(NxI.dotsThree, size: 18, color: cs.onSurfaceVariant),
                        onPressed: () => _more(it),
                      ),
                    ])),
                  )
                else
                  const SizedBox(height: 6),
              ]),
            ),
          ]),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Dismissible(
        key: ValueKey('camp-act-swipe-$key'),
        // never removed: swipe right = read, swipe left = remind me
        confirmDismiss: (dir) async {
          if (dir == DismissDirection.startToEnd) {
            await _markRead(it);
          } else if (canAct) {
            HapticFeedback.mediumImpact();
            await _remind(it);
          }
          return false;
        },
        background: _swipeBg(NxI.checks, 'อ่านแล้ว', cs.primary, Alignment.centerLeft),
        secondaryBackground: _swipeBg(NxI.clock, 'เตือนภายหลัง', const Color(0xFFF59E0B), Alignment.centerRight),
        child: card,
      ),
    );
  }

  Widget _swipeBg(IconData icon, String label, Color color, Alignment align) => Container(
    decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(16)),
    alignment: align,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, color: color, size: 20),
      const SizedBox(width: 6),
      Text(tr(label), style: TextStyle(color: color, fontWeight: FontWeight.w700)),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = _items;
    final unreadAll = items == null ? 0 : campActivityView(items, 'all', unreadOnly: true, read: _read).length;
    Widget body;
    if (items == null && _error == null) {
      body = NxSkeleton(
        key: const ValueKey('camp-act-skeleton'),
        child: NxSkeletonListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          children: [for (var i = 0; i < 7; i++) NxSkeletonRow(leadingSize: 40, wide: i.isEven, padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10))],
        ),
      );
    } else if (items == null) {
      body = CampEmptyState(icon: NxI.warningCircle, title: 'โหลดกิจกรรมไม่สำเร็จ', text: formatApiError(_error!), action: 'ลองอีกครั้ง', onAction: _load);
    } else {
      final shown = campActivityView(items, _filter, unreadOnly: _unreadOnly, read: _read);
      final children = <Widget>[_chips(items)];
      String? day;
      for (final it in shown) {
        final d = campActivityDay(it['at'] ?? _msg(it)['created_at']);
        if (d != day) {
          day = d;
          children.add(ChatSectionLabel(d));
        }
        children.add(_card(it));
      }
      if (shown.isEmpty) {
        children.add(_unreadOnly
            ? CampEmptyState(icon: NxI.checks, title: 'ไม่มีกิจกรรมใหม่ 🎉', text: 'อ่านครบทุกรายการแล้ว', action: 'ดูทั้งหมด', actionKey: const ValueKey('camp-act-empty-all'), onAction: () => setState(() => _unreadOnly = false))
            : const CampEmptyState(icon: NxI.bell, title: 'ยังไม่มีกิจกรรม', text: 'เมื่อมีคนกล่าวถึง ตอบเธรด รีแอค หรือส่งข้อความถึงคุณ จะขึ้นที่นี่'));
      }
      body = NxRefresh(
        onRefresh: _load,
        child: ListView(
          key: const ValueKey('camp-act-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(bottom: 150 + MediaQuery.paddingOf(context).bottom),
          children: children,
        ),
      );
    }
    return NxScrollScaffold(
      header: NxAppHeader(
        title: 'กิจกรรม',
        subtitle: unreadAll == 0 ? null : '${tr('ใหม่')} $unreadAll',
        automaticallyImplyLeading: false,
        actions: [
          if (unreadAll > 0)
            IconButton(key: const ValueKey('camp-act-seen'), tooltip: tr('อ่านทั้งหมด'), icon: const Icon(NxI.checks), onPressed: _markAll),
        ],
      ),
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 72),
        child: FloatingActionButton.extended(
          key: const ValueKey('camp-act-unread'),
          heroTag: 'camp-act-unread',
          elevation: 2,
          shape: const StadiumBorder(),
          backgroundColor: _unreadOnly ? cs.primary : cs.surfaceContainerHigh,
          foregroundColor: _unreadOnly ? cs.onPrimary : cs.onSurface,
          icon: Icon(_unreadOnly ? NxI.x : NxI.envelope, size: 18),
          label: Text(_unreadOnly ? tr('ทั้งหมด') : (unreadAll > 0 ? '${tr('ยังไม่อ่าน')} $unreadAll' : tr('ยังไม่อ่าน'))),
          onPressed: () {
            HapticFeedback.selectionClick();
            setState(() => _unreadOnly = !_unreadOnly);
          },
        ),
      ),
      body: body,
    );
  }
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({super.key, this.icon, this.label, this.emoji, this.on = false, required this.onTap});
  final IconData? icon;
  final String? label;
  final String? emoji;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: on ? cs.primary.withValues(alpha: 0.14) : cs.surfaceContainerHigh,
        shape: StadiumBorder(side: BorderSide(color: on ? cs.primary : Colors.transparent)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: emoji != null
                ? Text(emoji!, style: const TextStyle(fontSize: 14))
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 14, color: cs.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text(tr(label ?? ''), style: Theme.of(context).textTheme.labelMedium),
                  ]),
          ),
        ),
      ),
    );
  }
}

class _ReplySheet extends StatefulWidget {
  const _ReplySheet({required this.title, required this.quote});
  final String title;
  final String quote;

  @override
  State<_ReplySheet> createState() => _ReplySheetState();
}

class _ReplySheetState extends State<_ReplySheet> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.title, style: theme.textTheme.titleMedium),
        if (widget.quote.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.primary, width: 3)), color: cs.surfaceContainerHigh),
            child: Text(widget.quote, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
          ),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: TextField(
              key: const ValueKey('camp-act-reply-field'),
              controller: _c,
              autofocus: true,
              minLines: 1,
              maxLines: 5,
              textInputAction: TextInputAction.newline,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(hintText: tr('พิมพ์ข้อความตอบกลับ…'), border: const OutlineInputBorder()),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            key: const ValueKey('camp-act-reply-send'),
            tooltip: tr('ส่ง'),
            onPressed: _c.text.trim().isEmpty ? null : () => Navigator.pop(context, _c.text),
            icon: const Icon(NxI.send),
          ),
        ]),
      ]),
    );
  }
}
