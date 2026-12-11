import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/chat_rules.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/app_bottom_sheet.dart' show nxSheetHeight;
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import 'chat_room_screen.dart';
import 'room/chat_message_bubble.dart' show chatSenderName, chatAttachmentsOf;

/// Bottom sheets shared by the chat screens (one-handed: everything sits in the lower half).

/// Standard modal sheet of the chat feature (drag handle, safe area, root navigator).
Future<T?> showChatSheet<T>(BuildContext context, WidgetBuilder builder, {bool scrollControlled = true}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: scrollControlled,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (ctx) => SafeArea(child: builder(ctx)),
  );
}

/// One 56 dp row of an action sheet.
class ChatSheetTile extends StatelessWidget {
  const ChatSheetTile({super.key, required this.icon, required this.label, required this.onTap, this.subtitle, this.color, this.trailing, this.selected = false});
  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;
  final Color? color;
  final Widget? trailing;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      minTileHeight: 52,
      leading: Icon(icon, color: color ?? (selected ? cs.primary : null)),
      title: Text(tr(label), style: TextStyle(color: color, fontWeight: selected ? FontWeight.w700 : null)),
      subtitle: subtitle == null ? null : Text(tr(subtitle!)),
      trailing: trailing ?? (selected ? Icon(NxI.check, color: cs.primary) : null),
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
    );
  }
}

/// Sheet title row.
class ChatSheetTitle extends StatelessWidget {
  const ChatSheetTitle(this.text, {super.key, this.subtitle});
  final String text;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr(text), maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        if (subtitle != null) Text(tr(subtitle!), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ]),
    );
  }
}

/// Long press / swipe menu of a room row → action key: star, read, unread, mute, notify, hide, leave.
Future<String?> showChatRoomActionsSheet(BuildContext context, Map<String, dynamic> room) {
  final muted = room['muted'] == true, starred = room['starred'] == true;
  final unread = chatUnread(room) > 0 || (int.tryParse('${room['mention_count'] ?? 0}') ?? 0) > 0;
  final level = '${room['notify_level'] ?? 'all'}';
  final direct = chatRoomIsDirect(room);
  return showChatSheet<String>(context, (ctx) {
    void pick(String v) => Navigator.pop(ctx, v);
    return SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ChatSheetTitle(chatRoomTitle(room)),
        if (unread)
          ChatSheetTile(key: const ValueKey('chat-room-act-read'), icon: NxI.checks, label: 'ทำเครื่องหมายว่าอ่านแล้ว', onTap: () => pick('read'))
        else if (room['last_message'] is Map)
          ChatSheetTile(key: const ValueKey('chat-room-act-unread'), icon: NxI.envelope, label: 'ทำเครื่องหมายว่ายังไม่อ่าน', onTap: () => pick('unread')),
        ChatSheetTile(key: const ValueKey('chat-room-act-star'), icon: starred ? NxI.starFill : NxI.star, label: starred ? 'เลิกติดดาว' : 'ติดดาว (อยู่บนสุด)', onTap: () => pick('star')),
        ChatSheetTile(key: const ValueKey('chat-room-act-mute'), icon: muted ? NxI.bell : NxI.bellSlash, label: muted ? 'เปิดเสียงแจ้งเตือน' : 'ปิดเสียงแจ้งเตือน', onTap: () => pick('mute')),
        ChatSheetTile(
          key: const ValueKey('chat-room-act-notify'),
          icon: NxI.bellRinging,
          label: 'การแจ้งเตือน',
          subtitle: chatNotifyLevels.firstWhere((l) => l.key == level, orElse: () => chatNotifyLevels.first).label,
          onTap: () => pick('notify'),
        ),
        ChatSheetTile(key: const ValueKey('chat-room-act-hide'), icon: NxI.eyeOff, label: 'ซ่อนจากรายการ', onTap: () => pick('hide')),
        if (!direct && room['is_general'] != true)
          ChatSheetTile(key: const ValueKey('chat-room-act-leave'), icon: NxI.signOut, label: 'ออกจากแชนแนล', color: Theme.of(ctx).colorScheme.error, onTap: () => pick('leave')),
      ]),
    );
  });
}

/// All / mentions / nothing.
Future<String?> showChatNotifyLevelSheet(BuildContext context, String current) {
  return showChatSheet<String>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        const ChatSheetTitle('แจ้งเตือนเมื่อ'),
        for (final l in chatNotifyLevels)
          ChatSheetTile(
            key: ValueKey('chat-notify-${l.key}'),
            icon: l.key == 'none' ? NxI.bellSlash : (l.key == 'mentions' ? NxI.at : NxI.bell),
            label: l.label,
            selected: l.key == current,
            onTap: () => Navigator.pop(ctx, l.key),
          ),
      ]));
}

/// Time choice: presets plus "custom" (date + time pickers). Null = cancelled.
Future<DateTime?> showChatTimeSheet(BuildContext context, {required String title, required List<({String key, String label, DateTime at})> presets, String keyPrefix = 'chat-time'}) async {
  final pick = await showChatSheet<Object>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        ChatSheetTitle(title),
        for (final p in presets)
          ChatSheetTile(
            key: ValueKey('$keyPrefix-${p.key}'),
            icon: NxI.clock,
            label: p.label,
            trailing: Text(chatShortWhen(p.at), style: Theme.of(ctx).textTheme.labelMedium),
            onTap: () => Navigator.pop(ctx, p.at),
          ),
        ChatSheetTile(key: ValueKey('$keyPrefix-custom'), icon: NxI.calendarClock, label: 'กำหนดเอง…', onTap: () => Navigator.pop(ctx, 'custom')),
      ]));
  if (pick is DateTime) return pick;
  if (pick != 'custom' || !context.mounted) return null;
  final now = DateTime.now();
  final day = await showDatePicker(context: context, initialDate: now, firstDate: now, lastDate: now.add(const Duration(days: 120)));
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))));
  if (time == null) return null;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  return at.isAfter(now) ? at : null;
}

/// "พรุ่งนี้ 09:00", "14:30", "12/3 09:00" (device time).
String chatShortWhen(DateTime at, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final hm = '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  final d = DateTime(at.year, at.month, at.day).difference(DateTime(n.year, n.month, n.day)).inDays;
  if (d == 0) return hm;
  if (d == 1) return 'พรุ่งนี้ $hm';
  return '${at.day}/${at.month} $hm';
}

/// Pick people (one, or several with a "next" button).
Future<List<Map<String, dynamic>>> showChatUserPicker(BuildContext context, {required bool multi, Set<String> exclude = const {}, String? title}) async {
  final config = context.read<AppConfig>();
  final me = config.session.userId;
  List<Map<String, dynamic>> users;
  try {
    users = (await config.apiClient.getUsersCached()).where((u) => u['id']?.toString() != me && !exclude.contains('${u['id']}')).toList();
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    return const [];
  }
  if (!context.mounted) return const [];
  final picked = await showChatSheet<List<Map<String, dynamic>>>(context, (ctx) => ChatUserPickerSheet(users: users, multi: multi, title: title, exclude: {...exclude, ?me}, api: config.apiClient));
  return picked ?? const [];
}

class ChatUserPickerSheet extends StatefulWidget {
  const ChatUserPickerSheet({super.key, required this.users, required this.multi, this.title, this.exclude = const {}, this.api});
  final List<Map<String, dynamic>> users;
  final bool multi;
  final String? title;

  /// Ids never offered (me, current members) — also applied to people found on the server.
  final Set<String> exclude;

  /// Asks the server for people the loaded list does not have (big companies load only the first 500).
  final ApiClient? api;

  @override
  State<ChatUserPickerSheet> createState() => _ChatUserPickerSheetState();
}

class _ChatUserPickerSheetState extends State<ChatUserPickerSheet> {
  /// Picked people by id (kept when the search text changes, also people found on the server).
  final Map<String, Map<String, dynamic>> _picked = {};
  final Set<String> _asked = {};
  late List<Map<String, dynamic>> _users = widget.users;
  var _text = '';
  var _words = const <String>[];

  /// Word waiting for / being asked of the server (shows the progress bar instead of "not found").
  String? _pending;

  /// Word whose server search failed (shows an error with "retry" instead of "not found").
  String? _failed;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  bool _matches(Map<String, dynamic> u) => chatUserMatchesWords(u, _words, name: userDisplayName(u), email: userEmail(u));

  /// Filters the loaded list; when it answers poorly, asks the server (300 ms after typing stops, once per word).
  void _onChanged(String v) {
    final q = chatRemoteUserQuery(v);
    setState(() {
      _text = v;
      _words = chatUserSearchWords(v);
      if (_failed != q) _failed = null;
    });
    if (q.isNotEmpty && q == _pending) return; // already on its way
    _timer?.cancel();
    final api = widget.api;
    if (api == null || q.isEmpty || _asked.contains(q) || !chatShouldAskServerForUsers(q, _users.where(_matches).length)) {
      if (_pending != null) setState(() => _pending = null);
      return;
    }
    setState(() {
      _pending = q;
      _failed = null;
    });
    _timer = Timer(const Duration(milliseconds: 300), () async {
      _asked.add(q);
      try {
        final found = await api.getUsers(q: q, limit: 20);
        if (!mounted) return;
        final fresh = [for (final u in found) if (u['id'] != null && !widget.exclude.contains('${u['id']}')) u];
        setState(() => _users = chatMergeUsers(_users, fresh));
      } catch (_) {
        _asked.remove(q); // ask again on retry
        if (mounted && _pending == q) setState(() => _failed = q);
      } finally {
        if (mounted && _pending == q) setState(() => _pending = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _users.where(_matches).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: nxSheetHeight(context, 0.8),
        child: Column(children: [
          if (widget.title != null) ChatSheetTitle(widget.title!),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              key: const ValueKey('chat-user-search'),
              autofocus: !widget.multi,
              decoration: InputDecoration(hintText: tr(widget.multi ? 'ค้นหาสมาชิก' : 'ค้นหาคนที่จะแชท'), prefixIcon: const Icon(NxI.magnifyingGlass), isDense: true),
              onChanged: _onChanged,
            ),
          ),
          if (_pending != null) const LinearProgressIndicator(key: ValueKey('chat-user-searching'), minHeight: 2),
          Expanded(
            child: filtered.isEmpty && _pending == null
                ? Center(
                    child: _failed != null
                        ? Column(mainAxisSize: MainAxisSize.min, children: [
                            Text(tr('ค้นหาผู้ใช้ไม่สำเร็จ'), key: const ValueKey('chat-user-error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                            TextButton(key: const ValueKey('chat-user-retry'), onPressed: () => _onChanged(_text), child: Text(tr('ลองใหม่'))),
                          ])
                        : Text(tr('ไม่พบผู้ใช้'), key: const ValueKey('chat-user-empty'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  )
                : ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (_, i) {
                final u = filtered[i];
                final id = '${u['id']}';
                final leading = NxAvatar(label: userDisplayName(u), size: 38);
                if (!widget.multi) {
                  return ListTile(
                    key: ValueKey('chat-user-$id'),
                    leading: leading,
                    title: Text(userDisplayName(u)),
                    subtitle: Text(userEmail(u) ?? ''),
                    onTap: () => Navigator.pop(context, [u]),
                  );
                }
                return CheckboxListTile(
                  key: ValueKey('chat-user-$id'),
                  value: _picked.containsKey(id),
                  secondary: leading,
                  title: Text(userDisplayName(u)),
                  subtitle: Text(userEmail(u) ?? ''),
                  onChanged: (v) => setState(() => v == true ? _picked[id] = u : _picked.remove(id)),
                );
              },
            ),
          ),
          if (widget.multi)
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const ValueKey('chat-user-next'),
                  onPressed: _picked.isEmpty ? null : () => Navigator.pop(context, _picked.values.toList()),
                  child: Text(tr('ถัดไป (${_picked.length} คน)')),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// New channel: name, purpose, public / private, then members. Returns the created room.
Future<Map<String, dynamic>?> showChatCreateChannelSheet(BuildContext context) async {
  final form = await showChatSheet<({String name, String description, String visibility})>(context, (ctx) => const _CreateChannelForm());
  if (form == null || !context.mounted) return null;
  final members = await showChatUserPicker(context, multi: true, title: 'เพิ่มสมาชิก (ข้ามได้)');
  if (!context.mounted) return null;
  try {
    return await context.read<AppConfig>().apiClient.createChatRoom(
          name: form.name,
          description: form.description,
          memberIds: [for (final u in members) '${u['id']}'],
          visibility: form.visibility,
        );
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    return null;
  }
}

class _CreateChannelForm extends StatefulWidget {
  const _CreateChannelForm();

  @override
  State<_CreateChannelForm> createState() => _CreateChannelFormState();
}

class _CreateChannelFormState extends State<_CreateChannelForm> {
  final _name = TextEditingController();
  final _desc = TextEditingController();
  var _visibility = 'public';

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('สร้างแชนแนล'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('chat-channel-name'),
          controller: _name,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('ชื่อแชนแนล'), prefixText: '# '),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 10),
        TextField(key: const ValueKey('chat-channel-desc'), controller: _desc, decoration: InputDecoration(labelText: tr('คำอธิบาย (ไม่บังคับ)'))),
        const SizedBox(height: 14),
        SegmentedButton<String>(
          key: const ValueKey('chat-channel-visibility'),
          segments: [
            ButtonSegment(value: 'public', icon: const Icon(NxI.hash, size: 18), label: Text(tr('สาธารณะ'))),
            ButtonSegment(value: 'private', icon: const Icon(NxI.lock, size: 18), label: Text(tr('ส่วนตัว'))),
          ],
          selected: {_visibility},
          onSelectionChanged: (v) => setState(() => _visibility = v.first),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            tr(_visibility == 'public' ? 'ทุกคนในบริษัทค้นหาและเข้าร่วมได้' : 'เฉพาะคนที่ได้รับเชิญเท่านั้นที่เห็นแชนแนลนี้'),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        FilledButton(
          key: const ValueKey('chat-channel-create'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _name.text.trim().isEmpty ? null : () => Navigator.pop(context, (name: _name.text.trim(), description: _desc.text.trim(), visibility: _visibility)),
          child: Text(tr('ถัดไป')),
        ),
      ]),
    );
  }
}

/// Who reacted with one emoji (long press on a reaction chip).
Future<void> showChatReactorsSheet(BuildContext context, {required String emoji, required List<String> names}) {
  return showChatSheet<void>(context, (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: nxSheetHeight(ctx, 0.6)),
        child: ListView(shrinkWrap: true, key: const ValueKey('chat-reactors'), children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text('$emoji  ${names.length}', style: Theme.of(ctx).textTheme.titleLarge)),
          for (final n in names) ListTile(leading: NxAvatar(label: n, size: 34), title: Text(n)),
        ]),
      ));
}

/// Snack bar helper for the chat screens.
void chatSnack(BuildContext context, String text) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(tr(text)), duration: const Duration(seconds: 2)));
}

/// Empty state with an icon, a line and an optional action.
class ChatEmptyState extends StatelessWidget {
  const ChatEmptyState({super.key, required this.icon, required this.title, this.body, this.action});
  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircleAvatar(radius: 32, backgroundColor: cs.primaryContainer, child: Icon(icon, size: 28, color: cs.onPrimaryContainer)),
          const SizedBox(height: 14),
          Text(tr(title), textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (body != null) ...[
            const SizedBox(height: 6),
            Text(tr(body!), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ],
          if (action != null) ...[const SizedBox(height: 16), action!],
        ]),
      ),
    );
  }
}

/// Short relative time for lists ("14:05", "เมื่อวาน", "9 พ.ย.").
String chatListTime(dynamic raw) => chatRoomTime(raw);

ApiClient chatApi(BuildContext context) => context.read<AppConfig>().apiClient;

/// Opens a room at a message, or a thread ([threadRootId]) — from activity, saved items, search, links.
Future<void> openChatMessage(BuildContext context, {required String roomId, Map<String, dynamic>? room, String? messageId, String? threadRootId}) {
  final r = room ?? <String, dynamic>{'id': roomId};
  final thread = threadRootId != null && threadRootId.isNotEmpty && threadRootId != 'null' ? threadRootId : null;
  return nxPush<void>(
    context,
    thread != null
        ? ChatRoomScreen(room: r, threadRoot: {'id': thread}, focusMessageId: messageId)
        : ChatRoomScreen(room: r, focusMessageId: messageId),
  );
}

/// A message in a list (activity, saved, threads, search): who, where, what, when.
class ChatMessageCard extends StatelessWidget {
  const ChatMessageCard({
    super.key,
    required this.message,
    required this.onTap,
    this.roomName,
    this.leadingIcon,
    this.leadingEmoji,
    this.headline,
    this.time,
    this.trailing,
    this.unread = false,
  });

  final Map<String, dynamic> message;
  final VoidCallback onTap;
  final String? roomName;
  final IconData? leadingIcon;
  final String? leadingEmoji;

  /// Line above the text, e.g. "Ann reacted 👍" (defaults to the sender).
  final String? headline;
  final dynamic time;
  final Widget? trailing;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final sender = message['sender'] is Map ? '${(message['sender'] as Map)['name'] ?? ''}' : '';
    final who = sender.isNotEmpty ? sender : chatSenderName(message);
    final text = chatPlainText(message['body']?.toString()).replaceAll(RegExp(r'\s+'), ' ');
    final atts = chatAttachmentsOf(message);
    final body = text.isNotEmpty ? text : (atts.isNotEmpty ? chatKindLabel(chatAttachmentKind(atts.first['mime_type']?.toString(), atts.first['file_name']?.toString())) : '');
    return Material(
      color: unread ? cs.primary.withValues(alpha: 0.06) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Stack(clipBehavior: Clip.none, children: [
              NxAvatar(label: who, size: 40),
              if (leadingIcon != null || leadingEmoji != null)
                Positioned(
                  right: -4,
                  bottom: -4,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(color: cs.surface, shape: BoxShape.circle),
                    child: leadingEmoji != null ? Text(leadingEmoji!, style: const TextStyle(fontSize: 12)) : Icon(leadingIcon, size: 13, color: cs.primary),
                  ),
                ),
            ]),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(
                      tr(headline ?? who),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: unread ? FontWeight.w800 : FontWeight.w600),
                    ),
                  ),
                  if (time != null) Text(tr(chatRoomTime(time)), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
                if (roomName != null && roomName!.isNotEmpty)
                  Text(roomName!, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(color: cs.primary)),
                if (body.isNotEmpty) Text(tr(body), maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
              ]),
            ),
            ?trailing,
          ]),
        ),
      ),
    );
  }
}

/// Room name from a brief `{id, name, room_type, ...}` (activity items) or a known list.
String chatRoomNameOf(dynamic brief, {List<Map<String, dynamic>> rooms = const [], dynamic roomId}) {
  final id = '${brief is Map ? brief['id'] : roomId}';
  for (final r in rooms) {
    if ('${r['id']}' == id) return chatRoomTitle(r);
  }
  if (brief is Map) return chatRoomTitle(Map<String, dynamic>.from(brief));
  return '';
}
