import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_config.dart';
import '../../../core/chat_format.dart';
import '../../../core/i18n.dart';
import '../../../core/workspace_chat.dart';
import '../../../services/api_client.dart';
import '../home/chat_list_widgets.dart' show ChatRoomAvatar;
import '../../../widgets/nx_emoji_picker.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_overlay_panel.dart';
import 'chat_rich.dart' show ChatRecordCard, ChatRecordRef, chatModuleLook;

const chatQuickReactions = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

/// What the user picked in the long-press sheet.
sealed class ChatAction {
  const ChatAction();
}

class ChatReact extends ChatAction {
  const ChatReact(this.emoji);
  final String emoji;
}

enum ChatActionKind { reply, thread, copy, copyLink, forward, saveSelf, createTask, createCase, pin, unpin, save, remind, markUnread, readers, hideUnfurl, edit, delete }

class ChatSimpleAction extends ChatAction {
  const ChatSimpleAction(this.kind);
  final ChatActionKind kind;
}

/// Long-press sheet: quick reactions (+ all emoji), reply, thread, copy, forward, pin, save, edit, delete.
Future<ChatAction?> showChatMessageActions(
  BuildContext context, {
  required bool mine,
  required bool pinned,
  required bool hasText,
  bool canThread = true,
  bool canRemind = false,
  bool canMarkUnread = false,
  bool canCreateTask = false,
  bool canReaders = false,
  bool canHideUnfurl = false,
  bool canCreateCase = false,
  bool canSaveSelf = false,
  // room admin / business admin / superadmin: delete other people's messages (moderation; never edit)
  bool canDeleteOthers = false,
}) {
  return showNxBlurPanel<ChatAction>(
    context: context,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      Widget item(ChatActionKind k, IconData icon, String label, {Color? color}) => ListTile(
            key: ValueKey('chat-act-${k.name}'),
            dense: true,
            leading: Icon(icon, color: color),
            title: Text(tr(label), style: TextStyle(color: color)),
            onTap: () => Navigator.pop(ctx, ChatSimpleAction(k)),
          );
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              for (final e in chatQuickReactions)
                InkResponse(
                  key: ValueKey('chat-react-$e'),
                  radius: 24,
                  onTap: () => Navigator.pop(ctx, ChatReact(e)),
                  child: Padding(padding: const EdgeInsets.all(5), child: Text(e, style: const TextStyle(fontSize: 26))),
                ),
              InkResponse(
                key: const ValueKey('chat-react-more'),
                radius: 24,
                onTap: () async {
                  final e = await showNxEmojiPicker(ctx);
                  if (e != null && ctx.mounted) Navigator.pop(ctx, ChatReact(e));
                },
                child: CircleAvatar(radius: 17, backgroundColor: cs.surfaceContainerHighest, child: Icon(NxI.plus, size: 18, color: cs.onSurface)),
              ),
            ]),
          ),
          const Divider(height: 12),
          item(ChatActionKind.reply, NxI.reply, 'ตอบกลับ'),
          if (canThread) item(ChatActionKind.thread, NxI.thread, 'ตอบในเธรด'),
          item(ChatActionKind.forward, NxI.forward, 'ส่งต่อ'),
          if (canSaveSelf) item(ChatActionKind.saveSelf, NxI.notePencil, 'บันทึกถึงตัวเอง'),
          if (hasText) item(ChatActionKind.copy, NxI.copySimple, 'คัดลอกข้อความ'),
          item(ChatActionKind.copyLink, NxI.link, 'คัดลอกลิงก์ข้อความ'),
          if (canCreateTask) item(ChatActionKind.createTask, NxI.listPlus, 'สร้างงานจากข้อความ'),
          if (canCreateCase) item(ChatActionKind.createCase, NxI.headset, 'เลือกข้อความเพื่อเปิดเคส'),
          item(pinned ? ChatActionKind.unpin : ChatActionKind.pin, NxI.pushPin, pinned ? 'เลิกปักหมุด' : 'ปักหมุด'),
          item(ChatActionKind.save, NxI.bookmark, 'บันทึกไว้ดูภายหลัง'),
          if (canRemind) item(ChatActionKind.remind, NxI.bell, 'เตือนฉันทีหลัง'),
          if (canMarkUnread) item(ChatActionKind.markUnread, NxI.envelope, 'ทำเครื่องหมายยังไม่อ่านจากตรงนี้'),
          if (canReaders) item(ChatActionKind.readers, NxI.checks, 'ดูว่าใครอ่านแล้ว'),
          if (canHideUnfurl) item(ChatActionKind.hideUnfurl, NxI.unlink, 'เอาตัวอย่างลิงก์ออก'),
          if (mine && hasText) item(ChatActionKind.edit, NxI.pencilSimple, 'แก้ไข'),
          if (mine || canDeleteOthers) item(ChatActionKind.delete, NxI.trash, 'ลบข้อความ', color: cs.error),
        ]),
      );
    },
  );
}

/// Pick rooms (search) and add an optional note, then forward. Returns how many rooms got it.
Future<int?> showChatForwardSheet(
  BuildContext context, {
  required String fromRoomId,
  required Map<String, dynamic> message,
}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (ctx) => _ForwardSheet(fromRoomId: fromRoomId, message: message),
  );
}

/// Share a CRM record into chat rooms: it shows up there as a record card
/// (same "/" command format the web uses). Returns how many rooms got it.
Future<int?> showChatShareRecordSheet(BuildContext context, {required String module, required String id, String? title}) {
  final look = chatModuleLook(module);
  final name = (title ?? '').trim().isEmpty ? '${look.label} #$id' : title!.trim().replaceAll(RegExp(r'[\n.]+'), ' ');
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (ctx) => _ForwardSheet(
      fromRoomId: '',
      message: const {},
      heading: 'แชร์เข้าแชท',
      action: 'แชร์',
      preview: ChatRecordCard(record: ChatRecordRef(module, id, headline: '📌 ${look.label}', title: name)),
      submit: (api, rooms, note) async {
        final body = chatShareRecordBody(module, id, name);
        for (final r in rooms) {
          if (note.trim().isNotEmpty) await api.postChatMessage(r, note.trim());
          await api.postChatMessage(r, body);
        }
        return rooms.length;
      },
    ),
  );
}

/// Send workspace items (Task / Epic) to Camp rooms as Code & Link — each room shows
/// them as item cards. ≤ 50 per message; the board's own room is listed first.
Future<int?> showChatShareWorkspaceSheet(BuildContext context, {required List<WsShareItem> items}) {
  if (items.isEmpty) return Future.value(null);
  final cs = Theme.of(context).colorScheme;
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (ctx) => _ForwardSheet(
      fromRoomId: '',
      message: const {},
      heading: 'ส่งไปห้อง Camp (${items.length} งาน)',
      action: 'ส่ง',
      sortRooms: (rooms) => wsSortRoomsForItems(rooms, items),
      preview: Container(
        key: const ValueKey('ws-share-preview'),
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final it in items.take(4))
            Text('${it.key}  ${it.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
          if (items.length > 4) Text(tr('และอีก ${items.length - 4} งาน'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ]),
      ),
      submit: (api, rooms, note) async {
        final bodies = wsShareBodies(items, note: note);
        for (final r in rooms) {
          for (final b in bodies) {
            await api.postChatMessage(r, b);
          }
        }
        return rooms.length;
      },
    ),
  );
}

/// "📌 ผู้มุ่งหวัง: Siam Plus. กดดูรายละเอียด: [lead:5]": the web turns the token
/// into a link and the app into a record card.
String chatShareRecordBody(String module, String id, String title) =>
    '📌 ${tr(chatModuleLook(module).label)}: $title. ${tr('กดดูรายละเอียด')}: [$module:$id]';

class _ForwardSheet extends StatefulWidget {
  const _ForwardSheet({required this.fromRoomId, required this.message, this.heading = 'ส่งต่อข้อความ', this.action = 'ส่งต่อ', this.preview, this.submit, this.sortRooms});
  final List<Map<String, dynamic>> Function(List<Map<String, dynamic>> rooms)? sortRooms;
  final String fromRoomId;
  final Map<String, dynamic> message;
  final String heading;
  final String action;
  final Widget? preview;
  final Future<int> Function(ApiClient api, List<String> rooms, String note)? submit;

  @override
  State<_ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardSheetState extends State<_ForwardSheet> {
  late final Future<List<Map<String, dynamic>>> _rooms = context.read<AppConfig>().apiClient.getChatRooms();
  final _picked = <String>{};
  final _note = TextEditingController();
  var _q = '';
  var _busy = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      if (widget.submit != null) {
        final n = await widget.submit!(context.read<AppConfig>().apiClient, _picked.toList(), _note.text);
        if (mounted) Navigator.pop(context, n);
        return;
      }
      final out = await context.read<AppConfig>().apiClient.forwardChatMessage(
            widget.fromRoomId,
            '${widget.message['id']}',
            _picked.toList(),
            comment: _note.text,
          );
      if (!mounted) return;
      Navigator.pop(context, (out['sent'] is List ? (out['sent'] as List).length : _picked.length));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final preview = chatPlainText(widget.message['body']?.toString());
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.78,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(children: [
                Expanded(child: Text(tr(widget.heading), style: Theme.of(context).textTheme.titleMedium)),
                if (_picked.isNotEmpty) Text(tr('เลือก ${_picked.length} ห้อง'), style: TextStyle(color: cs.primary)),
              ]),
            ),
            if (widget.preview != null)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Align(alignment: Alignment.centerLeft, child: widget.preview!))
            else if (preview.isNotEmpty)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.all(10),
                width: double.infinity,
                decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
                child: Text(preview, maxLines: 3, overflow: TextOverflow.ellipsis),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: TextField(
                decoration: InputDecoration(isDense: true, hintText: tr('ค้นหาห้องหรือคน'), prefixIcon: const Icon(NxI.magnifyingGlass)),
                onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _rooms,
                builder: (context, snap) {
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  final sorted = chatSortRooms(snap.data!);
                  final rooms = (widget.sortRooms?.call(sorted) ?? sorted).where((r) => _q.isEmpty || chatRoomTitle(r).toLowerCase().contains(_q)).toList();
                  return ListView.builder(
                    itemCount: rooms.length,
                    itemBuilder: (_, i) {
                      final r = rooms[i];
                      final id = '${r['id']}';
                      final on = _picked.contains(id);
                      return CheckboxListTile(
                        key: ValueKey('chat-forward-room-$id'),
                        value: on,
                        onChanged: (_) => setState(() => on ? _picked.remove(id) : _picked.add(id)),
                        secondary: ChatRoomAvatar(room: r, size: 36),
                        title: Text(chatRoomTitle(r), maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(tr(chatRoomIsDm(r) ? 'แชทส่วนตัว' : '${r['member_count'] ?? 0} สมาชิก')
                            + ('${r['linked_board_code'] ?? ''}'.isEmpty ? '' : ' · ${tr('บอร์ด')} ${r['linked_board_code']}')),
                      );
                    },
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _note,
                    decoration: InputDecoration(isDense: true, hintText: tr('เพิ่มข้อความ (ไม่บังคับ)')),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const ValueKey('chat-forward-send'),
                  onPressed: _picked.isEmpty || _busy ? null : _send,
                  child: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr(widget.action)),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Delete confirmation.
Future<bool> confirmChatDelete(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('ลบข้อความนี้?')),
      content: Text(tr('ทุกคนในห้องจะเห็นว่า "ข้อความนี้ถูกลบแล้ว"')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
        FilledButton(
          key: const ValueKey('chat-delete-confirm'),
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('ลบข้อความ')),
        ),
      ],
    ),
  );
  return ok == true;
}
