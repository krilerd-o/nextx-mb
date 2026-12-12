import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/app_config.dart';
import '../../../core/chat_format.dart' show chatRoomTitle;
import '../../../core/i18n.dart';
import '../../../core/task_from_message.dart';
import '../../../core/thai_time.dart';
import '../../../core/workspace_chat.dart' show wsWebUrl;
import '../../../core/workspace_models.dart' show wsLinkKey;
import '../../../services/api_client.dart';
import '../../../widgets/fields/nx_pick_option.dart';
import '../../../widgets/fields/nx_picker_sheet.dart';
import '../../../widgets/nx_icons.dart';
import 'chat_message_bubble.dart' show chatSenderName;

const _lastBoardKey = 'camp.taskFromMessage.board';

/// What the sheet created: the task and its web link.
class ChatTaskCreated {
  const ChatTaskCreated({required this.task, required this.key, required this.url, required this.replied});
  final Map<String, dynamic> task;
  final String key;
  final String url;
  final bool replied;
}

/// Camp › long-press › "สร้างงานจากข้อความ": pick a board (the room's linked
/// board first), edit the title, create the task with the full message as its
/// description, and (optionally) reply in the thread with the task link — which
/// shows as a task card. Same result as the web dialog.
Future<ChatTaskCreated?> showChatCreateTaskSheet(
  BuildContext context, {
  required Map<String, dynamic> room,
  required Map<String, dynamic> message,
  required String messageLink,
  String sourceUi = 'camp',
}) {
  return showModalBottomSheet<ChatTaskCreated>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (ctx) => ChatCreateTaskSheet(room: room, message: message, messageLink: messageLink, sourceUi: sourceUi),
  );
}

class ChatCreateTaskSheet extends StatefulWidget {
  const ChatCreateTaskSheet({super.key, required this.room, required this.message, required this.messageLink, this.sourceUi = 'camp'});
  final Map<String, dynamic> room;
  final Map<String, dynamic> message;
  final String messageLink;
  final String sourceUi;

  @override
  State<ChatCreateTaskSheet> createState() => _ChatCreateTaskSheetState();
}

class _ChatCreateTaskSheetState extends State<ChatCreateTaskSheet> {
  late final ApiClient _api = context.read<AppConfig>().apiClient;
  late final TextEditingController _title = TextEditingController(text: taskTitleFromMessage(widget.message, fallback: tr('งานจากแชท')));
  List<Map<String, dynamic>>? _boards;
  String? _boardId;
  String? _error;
  var _reply = true;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final boards = await _api.getBoards(writable: true);
      String? last;
      try {
        last = (await SharedPreferences.getInstance()).getString(_lastBoardKey);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _boards = boards;
        _boardId = taskDefaultBoardId(boards, linkedBoardId: widget.room['linked_board_id']?.toString(), lastUsedId: last);
      });
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    }
  }

  Map<String, dynamic>? get _board {
    for (final b in _boards ?? const <Map<String, dynamic>>[]) {
      if ('${b['id']}' == _boardId) return b;
    }
    return null;
  }

  Future<void> _pickBoard() async {
    final linked = widget.room['linked_board_id']?.toString();
    final v = await showNxPickerSheet(
      context: context,
      title: tr('เลือกบอร์ด'),
      value: _boardId,
      radio: true,
      options: [
        for (final b in _boards ?? const <Map<String, dynamic>>[])
          NxPickOption(
            value: '${b['id']}',
            label: '${b['name'] ?? b['id']}',
            subtitle: [if ('${b['code'] ?? ''}'.isNotEmpty) '${b['code']}', if ('${b['id']}' == linked) tr('บอร์ดของห้องนี้')].join(' · '),
          ),
      ],
    );
    if (v != null && mounted) setState(() => _boardId = v);
  }

  Future<void> _create() async {
    final board = _board;
    final title = _title.text.trim();
    if (board == null || title.isEmpty) return;
    setState(() => _busy = true);
    final apiBase = context.read<AppConfig>().apiBaseUrl;
    final m = widget.message;
    final isThai = !L10n.isEn;
    final at = parseThai(m['created_at']);
    final atText = at == null
        ? ''
        : '${at.day}/${at.month}/${isThai ? at.year + 543 : at.year} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    try {
      final task = await _api.postBoardTask(
        '${board['id']}',
        title: title,
        type: 'task',
        description: taskDescriptionFromMessage(
          msg: m,
          sender: chatSenderName(m),
          roomName: chatRoomTitle(widget.room),
          link: widget.messageLink,
          isThai: isThai,
          atText: atText,
        ),
      );
      try {
        await (await SharedPreferences.getInstance()).setString(_lastBoardKey, '${board['id']}');
      } catch (_) {}
      final key = wsLinkKey(task, boardCode: board['code']?.toString());
      final url = key.startsWith('#') ? '' : wsWebUrl(apiBase, key);
      var replied = false;
      if (_reply) {
        final root = '${m['thread_root_id'] ?? ''}';
        try {
          await _api.postChatMessage(
            '${widget.room['id']}',
            taskCreatedReply(url: url, key: key, title: title, isThai: isThai),
            threadRootId: root.isNotEmpty && root != 'null' ? root : '${m['id']}',
            sourceUi: widget.sourceUi,
          );
          replied = true;
        } catch (_) {
          // The task exists; a failed reply is not worth undoing it.
        }
      }
      if (mounted) Navigator.pop(context, ChatTaskCreated(task: task, key: key, url: url, replied: replied));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final board = _board;
    final preview = taskMessageText(widget.message['body']?.toString());
    final boards = _boards;
    return Padding(
      key: const ValueKey('chat-task-sheet'),
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('สร้างงานจากข้อความ'), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            if (_error != null)
              Text(tr(_error!), style: TextStyle(color: cs.error))
            else if (boards == null)
              const SizedBox(height: 56, child: Center(child: CircularProgressIndicator()))
            else if (boards.isEmpty)
              Text(tr('ยังไม่มีบอร์ดที่คุณเพิ่มงานได้'), style: TextStyle(color: cs.onSurfaceVariant))
            else
              Material(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
                child: ListTile(
                  key: const ValueKey('chat-task-board'),
                  dense: true,
                  leading: const Icon(NxI.kanban),
                  title: Text(board == null ? tr('เลือกบอร์ด') : '${board['name'] ?? board['id']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: board == null || '${board['code'] ?? ''}'.isEmpty ? null : Text('${board['code']}'),
                  trailing: const Icon(NxI.caretDown, size: 18),
                  onTap: _pickBoard,
                ),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('chat-task-title'),
              controller: _title,
              maxLength: 200,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(labelText: tr('ชื่องาน')),
              onChanged: (_) => setState(() {}),
            ),
            Text(tr('รายละเอียด (จากข้อความ)'), style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Container(
              key: const ValueKey('chat-task-preview'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(10),
                border: Border(left: BorderSide(color: cs.primary, width: 3)),
              ),
              child: Text(
                preview.isEmpty ? tr('(ไม่มีข้อความ)') : preview,
                maxLines: 8,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ),
            SwitchListTile(
              key: const ValueKey('chat-task-reply'),
              contentPadding: EdgeInsets.zero,
              value: _reply,
              onChanged: (v) => setState(() => _reply = v),
              title: Text(tr('ตอบในเทรดด้วยการ์ดงาน'), style: const TextStyle(fontSize: 14)),
            ),
            const SizedBox(height: 4),
            FilledButton.icon(
              key: const ValueKey('chat-task-create'),
              onPressed: _busy || board == null || _title.text.trim().isEmpty ? null : _create,
              icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.plus),
              label: Text(tr('สร้างงาน')),
            ),
          ]),
        ),
      ),
    );
  }
}
