import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/app_config.dart';
import '../../../core/chat_format.dart';
import '../../../core/entity_display.dart';
import '../../../core/i18n.dart';
import '../../../services/api_client.dart';
import '../../../widgets/nx_app_header.dart';
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_cached_future.dart' show NxErrorRetry;
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_skeleton.dart';

/// Room admin tools (same actions as the web channel details / room form):
/// topic, public ↔ private, invite link, duplicate, board, webhooks, archive, delete.

void _snack(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(text))));

/// `/camp?join=<token>` on the web host (same as the web `inviteLinkUrl`).
String chatInviteLinkUrl(String base, String token) => '${base.replaceAll(RegExp(r'/+$'), '')}/camp?join=${Uri.encodeComponent(token)}';

/// "ใช้ไป 3/10 · หมดอายุ 21/12" — what the invite link sheet shows under the URL.
String chatInviteLinkInfo(Map<String, dynamic> link, [DateTime? now]) {
  final parts = <String>[];
  final uses = int.tryParse('${link['uses'] ?? 0}') ?? 0;
  final max = int.tryParse('${link['max_uses'] ?? ''}');
  parts.add(max == null ? tr('ใช้ไป $uses ครั้ง') : tr('ใช้ไป $uses/$max'));
  final exp = DateTime.tryParse('${link['expires_at'] ?? ''}')?.toLocal();
  if (exp == null) {
    parts.add(tr('ไม่หมดอายุ'));
  } else {
    parts.add(tr('หมดอายุ ${exp.day.toString().padLeft(2, '0')}/${exp.month.toString().padLeft(2, '0')}/${exp.year}'));
  }
  if (link['active'] == false) parts.add(tr('ใช้ไม่ได้แล้ว'));
  return parts.join(' · ');
}

/// What happened in the manage sheet, for the room screen.
enum ChatRoomManageResult { changed, archived, deleted }

/// Bottom sheet with the admin actions. [room] is updated in place through [onChanged].
Future<ChatRoomManageResult?> showChatRoomManageSheet(
  BuildContext context, {
  required Map<String, dynamic> room,
  required bool canManage,
  required ValueChanged<Map<String, dynamic>> onChanged,
  void Function(Map<String, dynamic> newRoom)? onOpenRoom,
}) async {
  final api = context.read<AppConfig>().apiClient;
  final id = '${room['id']}';
  final general = room['is_general'] == true || room['is_general'] == 1;
  final archived = room['archived_at'] != null;
  final private = room['visibility'] == 'private';
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      Widget tile(String key, IconData icon, String label, {String? sub, bool danger = false}) => ListTile(
        key: ValueKey('room-manage-$key'),
        leading: Icon(icon, color: danger ? cs.error : null),
        title: Text(tr(label), style: danger ? TextStyle(color: cs.error) : null),
        subtitle: sub == null ? null : Text(tr(sub)),
        onTap: () => Navigator.pop(ctx, key),
      );
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!archived) tile('topic', NxI.textT, 'ตั้งหัวข้อห้อง', sub: '${room['topic'] ?? ''}'.trim().isEmpty ? 'ยังไม่มีหัวข้อ' : '${room['topic']}'),
              if (canManage && !general && !archived)
                tile(
                  'visibility',
                  private ? NxI.globe : NxI.lock,
                  private ? 'เปลี่ยนเป็นห้องสาธารณะ' : 'เปลี่ยนเป็นห้องส่วนตัว',
                  sub: private ? 'ตอนนี้: ส่วนตัว (เฉพาะคนที่ได้รับเชิญ)' : 'ตอนนี้: สาธารณะ (ทุกคนในองค์กรค้นเจอและเข้าร่วมได้)',
                ),
              if (canManage && !general && !archived) tile('invite', NxI.link, 'ลิงก์เชิญ', sub: 'สร้าง แชร์ หรือยกเลิกลิงก์เข้าห้อง'),
              if (canManage && !archived)
                tile('board', NxI.kanban, 'ผูกบอร์ด Workspace', sub: room['linked_board_id'] == null ? 'ยังไม่ได้ผูก' : 'ผูกกับ ${room['linked_board_code'] ?? '#${room['linked_board_id']}'}'),
              if (canManage) tile('webhooks', NxI.plug, 'Webhook เข้าห้อง', sub: 'ดู เปิด/ปิด และคัดลอกลิงก์'),
              if (!general) tile('duplicate', NxI.copySimple, 'ทำซ้ำห้อง', sub: 'สร้างห้องใหม่จากห้องนี้'),
              if (canManage && !general) const Divider(height: 1),
              if (canManage && !general) tile(archived ? 'unarchive' : 'archive', archived ? NxI.archiveRestore : NxI.archive, archived ? 'เลิกเก็บถาวร' : 'เก็บถาวรห้อง', danger: !archived),
              if (canManage && !general) tile('delete', NxI.trash, 'ลบห้อง', danger: true),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    },
  );
  if (pick == null || !context.mounted) return null;
  Future<void> patch(Map<String, dynamic> body, String done) async {
    final updated = await api.updateChatRoom(id, body);
    room.addAll({...body, ...updated});
    onChanged(room);
    if (context.mounted) _snack(context, done);
  }

  try {
    switch (pick) {
      case 'topic':
        final t = await _askText(context, title: 'ตั้งหัวข้อห้อง', initial: '${room['topic'] ?? ''}', hint: 'เช่น ยอดขายไตรมาส 4', key: 'room-topic-input', maxLength: 250);
        if (t == null) return null;
        await patch({'topic': t}, t.isEmpty ? 'ล้างหัวข้อแล้ว' : 'ตั้งหัวข้อแล้ว');
        return ChatRoomManageResult.changed;
      case 'visibility':
        final ok = await _confirm(
          context,
          title: private ? 'เปลี่ยนเป็นห้องสาธารณะ?' : 'เปลี่ยนเป็นห้องส่วนตัว?',
          body: private ? 'ทุกคนในองค์กรจะค้นเจอและเข้าร่วมห้องนี้ได้' : 'เฉพาะสมาชิกและคนที่ได้รับเชิญเท่านั้นที่เห็นห้องนี้',
          action: 'เปลี่ยน',
        );
        if (!ok) return null;
        await patch({'visibility': private ? 'public' : 'private'}, private ? 'เปลี่ยนเป็นห้องสาธารณะแล้ว' : 'เปลี่ยนเป็นห้องส่วนตัวแล้ว');
        return ChatRoomManageResult.changed;
      case 'invite':
        await showChatInviteLinkSheet(context, room: room);
        return null;
      case 'board':
        final changed = await showChatBoardPicker(context, room: room);
        if (changed == null) return null;
        room.addAll(changed);
        onChanged(room);
        return ChatRoomManageResult.changed;
      case 'webhooks':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChatRoomWebhooksScreen(room: room)));
        return null;
      case 'duplicate':
        final made = await showChatDuplicateSheet(context, room: room);
        if (made != null && context.mounted) {
          _snack(context, 'สร้างห้อง ${chatRoomTitle(made)} แล้ว');
          onOpenRoom?.call(made);
        }
        return null;
      case 'archive':
      case 'unarchive':
        final on = pick == 'archive';
        if (on &&
            !await _confirm(
              context,
              title: 'เก็บถาวร #${chatRoomTitle(room)}?',
              body: 'ห้องจะเป็นแบบอ่านอย่างเดียว ไม่มีใครส่งข้อความได้ แต่ยังค้นและเปิดอ่านได้ เลิกเก็บถาวรได้ภายหลัง',
              action: 'เก็บถาวร',
              danger: true,
            )) {
          return null;
        }
        final r = await api.setChatRoomArchived(id, on);
        room.addAll({...r, 'archived_at': on ? (r['archived_at'] ?? DateTime.now().toUtc().toIso8601String()) : null});
        onChanged(room);
        if (context.mounted) _snack(context, on ? 'เก็บถาวรห้องแล้ว' : 'เลิกเก็บถาวรแล้ว');
        return on ? ChatRoomManageResult.archived : ChatRoomManageResult.changed;
      case 'delete':
        if (!await _confirm(context, title: 'ลบ #${chatRoomTitle(room)}?', body: 'ข้อความและไฟล์ทั้งหมดในห้องจะถูกลบ ย้อนกลับไม่ได้', action: 'ลบห้อง', danger: true)) return null;
        await api.deleteChatRoom(id);
        if (context.mounted) _snack(context, 'ลบห้องแล้ว');
        return ChatRoomManageResult.deleted;
    }
  } catch (e) {
    if (context.mounted) _snack(context, formatApiError(e));
  }
  return null;
}

Future<bool> _confirm(BuildContext context, {required String title, required String body, required String action, bool danger = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr(title)),
      content: Text(tr(body)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
        FilledButton(
          key: const ValueKey('room-manage-confirm'),
          style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr(action)),
        ),
      ],
    ),
  );
  return ok == true;
}

Future<String?> _askText(BuildContext context, {required String title, String initial = '', String? hint, required String key, int? maxLength}) async {
  final c = TextEditingController(text: initial);
  final r = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr(title)),
      content: TextField(
        key: ValueKey(key),
        controller: c,
        autofocus: true,
        maxLength: maxLength,
        minLines: 1,
        maxLines: 3,
        decoration: InputDecoration(hintText: hint == null ? null : tr(hint)),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก'))),
        FilledButton(key: const ValueKey('room-text-save'), onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(tr('บันทึก'))),
      ],
    ),
  );
  // Not disposed here: the dialog is still animating out and uses it.
  return r;
}

// ── invite link ─────────────────────────────────────────────────────────────

Future<void> showChatInviteLinkSheet(BuildContext context, {required Map<String, dynamic> room}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _InviteLinkSheet(room: room),
);

class _InviteLinkSheet extends StatefulWidget {
  const _InviteLinkSheet({required this.room});
  final Map<String, dynamic> room;
  @override
  State<_InviteLinkSheet> createState() => _InviteLinkSheetState();
}

class _InviteLinkSheetState extends State<_InviteLinkSheet> {
  Map<String, dynamic>? _link;
  bool _loading = true;
  bool _busy = false;
  Object? _error;
  int? _days = 7;
  int? _uses;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _id => '${widget.room['id']}';
  String get _url => chatInviteLinkUrl(context.read<AppConfig>().apiBaseUrl, '${_link?['token'] ?? ''}');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final l = await _api.getChatInviteLink(_id);
      if (mounted) setState(() => _link = l);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _create() async {
    setState(() => _busy = true);
    try {
      final l = await _api.createChatInviteLink(_id, expiresInDays: _days, maxUses: _uses);
      if (mounted) setState(() => _link = l);
      if (mounted) _snack(context, 'สร้างลิงก์เชิญใหม่แล้ว');
    } catch (e) {
      if (mounted) _snack(context, formatApiError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke() async {
    if (!await _confirm(context, title: 'ยกเลิกลิงก์เชิญ?', body: 'คนที่มีลิงก์นี้จะเข้าห้องไม่ได้อีก', action: 'ยกเลิกลิงก์', danger: true)) return;
    setState(() => _busy = true);
    try {
      await _api.revokeChatInviteLink(_id);
      if (mounted) setState(() => _link = null);
      if (mounted) _snack(context, 'ยกเลิกลิงก์เชิญแล้ว');
    } catch (e) {
      if (mounted) _snack(context, formatApiError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final active = _link != null && _link!['active'] != false;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('ลิงก์เชิญเข้า #${chatRoomTitle(widget.room)}'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(tr('คนในองค์กรเดียวกันที่มีลิงก์นี้เข้าห้องได้เลย'), style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 14),
            if (_loading)
              const NxSkeletonRows(count: 2, style: NxSkelRowStyle.flat, trailing: NxSkelTrailing.none)
            else if (_error != null)
              NxErrorRetry(error: _error!, onRetry: _load)
            else ...[
              if (active) ...[
                Container(
                  key: const ValueKey('invite-link-url'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
                  child: SelectableText(_url, style: theme.textTheme.bodySmall),
                ),
                const SizedBox(height: 6),
                Text(
                  chatInviteLinkInfo(_link!),
                  key: const ValueKey('invite-link-info'),
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('invite-link-copy'),
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: _url));
                          if (context.mounted) _snack(context, 'คัดลอกลิงก์แล้ว');
                        },
                        icon: const Icon(NxI.copySimple, size: 18),
                        label: Text(tr('คัดลอก')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        key: const ValueKey('invite-link-share'),
                        onPressed: () => Share.share('${tr('เข้าห้อง #${chatRoomTitle(widget.room)}')}\n$_url'),
                        icon: const Icon(NxI.shareNetwork, size: 18),
                        label: Text(tr('แชร์')),
                      ),
                    ),
                  ],
                ),
                TextButton.icon(
                  key: const ValueKey('invite-link-revoke'),
                  onPressed: _busy ? null : _revoke,
                  style: TextButton.styleFrom(foregroundColor: cs.error),
                  icon: const Icon(NxI.unlink, size: 18),
                  label: Text(tr('ยกเลิกลิงก์')),
                ),
                const Divider(),
              ] else
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(tr(_link == null ? 'ยังไม่มีลิงก์เชิญ' : 'ลิงก์เดิมใช้ไม่ได้แล้ว (${chatInviteLinkInfo(_link!)})'), style: TextStyle(color: cs.onSurfaceVariant)),
                ),
              Text(tr('อายุลิงก์'), style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final d in const [1, 7, 30, null])
                    ChoiceChip(key: ValueKey('invite-days-${d ?? 'never'}'), label: Text(tr(d == null ? 'ไม่หมดอายุ' : '$d วัน')), selected: _days == d, onSelected: (_) => setState(() => _days = d)),
                ],
              ),
              const SizedBox(height: 8),
              Text(tr('จำนวนครั้งที่ใช้ได้'), style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final u in const [null, 1, 10, 50])
                    ChoiceChip(key: ValueKey('invite-uses-${u ?? 'any'}'), label: Text(tr(u == null ? 'ไม่จำกัด' : '$u ครั้ง')), selected: _uses == u, onSelected: (_) => setState(() => _uses = u)),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton(key: const ValueKey('invite-link-create'), onPressed: _busy ? null : _create, child: Text(tr(active ? 'สร้างลิงก์ใหม่ (ลิงก์เดิมจะใช้ไม่ได้)' : 'สร้างลิงก์เชิญ'))),
            ],
          ],
        ),
      ),
    );
  }
}

// ── duplicate ───────────────────────────────────────────────────────────────

/// Name + public/private + what to copy (web defaults: members and settings on). Returns the new room.
Future<Map<String, dynamic>?> showChatDuplicateSheet(BuildContext context, {required Map<String, dynamic> room}) => showModalBottomSheet<Map<String, dynamic>>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _DuplicateSheet(room: room),
);

class _DuplicateSheet extends StatefulWidget {
  const _DuplicateSheet({required this.room});
  final Map<String, dynamic> room;
  @override
  State<_DuplicateSheet> createState() => _DuplicateSheetState();
}

class _DuplicateSheetState extends State<_DuplicateSheet> {
  late final _name = TextEditingController(text: '${widget.room['name'] ?? chatRoomTitle(widget.room)}-copy');
  late String _visibility = widget.room['visibility'] == 'private' ? 'private' : 'public';
  final _copy = {'members': true, 'settings': true, 'bookmarks': true, 'canvas': true};
  bool _busy = false;

  static const _labels = {'members': 'สมาชิก', 'settings': 'การตั้งค่า (หัวข้อ คำอธิบาย ไอคอน)', 'bookmarks': 'บุ๊กมาร์ก', 'canvas': 'แคนวาส'};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    setState(() => _busy = true);
    try {
      final r = await context.read<AppConfig>().apiClient.duplicateChatRoom('${widget.room['id']}', name: name, visibility: _visibility, copy: _copy);
      if (mounted) Navigator.pop(context, r);
    } catch (e) {
      if (mounted) _snack(context, formatApiError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('ทำซ้ำห้อง #${chatRoomTitle(widget.room)}'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('dup-name'),
                controller: _name,
                decoration: InputDecoration(labelText: tr('ชื่อห้องใหม่'), prefixText: '# '),
              ),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'public', icon: const Icon(NxI.globe, size: 18), label: Text(tr('สาธารณะ'))),
                  ButtonSegment(value: 'private', icon: const Icon(NxI.lock, size: 18), label: Text(tr('ส่วนตัว'))),
                ],
                selected: {_visibility},
                onSelectionChanged: (s) => setState(() => _visibility = s.first),
              ),
              const SizedBox(height: 8),
              Text(tr('คัดลอก'), style: theme.textTheme.labelLarge),
              for (final k in _labels.keys)
                CheckboxListTile(
                  key: ValueKey('dup-copy-$k'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _copy[k],
                  title: Text(tr(_labels[k]!)),
                  onChanged: (v) => setState(() => _copy[k] = v ?? false),
                ),
              const SizedBox(height: 8),
              FilledButton(key: const ValueKey('dup-save'), onPressed: _busy ? null : _save, child: Text(tr('สร้างห้อง'))),
            ],
          ),
        ),
      ),
    );
  }
}

// ── board link ──────────────────────────────────────────────────────────────

/// Pick a Workspace board for the room (or unlink). Returns the room fields that changed.
Future<Map<String, dynamic>?> showChatBoardPicker(BuildContext context, {required Map<String, dynamic> room}) async {
  final api = context.read<AppConfig>().apiClient;
  final current = room['linked_board_id']?.toString();
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.7,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: api.getBoards(),
          builder: (ctx, snap) {
            if (snap.hasError) return Center(child: Text(formatApiError(snap.error!)));
            if (!snap.hasData) return const NxSkeletonRows(count: 6, style: NxSkelRowStyle.flat, trailing: NxSkelTrailing.none);
            final boards = snap.data!;
            return ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(tr('ผูกบอร์ดกับห้อง'), style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(tr('งานใหม่ในบอร์ดแจ้งเข้าห้อง และ /work สร้างงานในบอร์ดนี้ (1 บอร์ดต่อ 1 ห้อง)'), style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
                ),
                if (current != null) ListTile(key: const ValueKey('board-unlink'), leading: const Icon(NxI.unlink), title: Text(tr('เลิกผูกบอร์ด')), onTap: () => Navigator.pop(ctx, '')),
                if (boards.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Text(tr('ยังไม่มีบอร์ด'))),
                for (final b in boards)
                  ListTile(
                    key: ValueKey('board-pick-${b['id']}'),
                    leading: const Icon(NxI.kanban),
                    title: Text('${b['name'] ?? ''}'),
                    subtitle: (b['code'] ?? '').toString().isEmpty ? null : Text('${b['code']}'),
                    trailing: '${b['id']}' == current ? const Icon(NxI.check) : null,
                    onTap: () => Navigator.pop(ctx, '${b['id']}'),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );
  if (pick == null || !context.mounted) return null;
  final boardId = pick.isEmpty ? null : pick;
  if (boardId == current) return null;
  try {
    final r = await api.setChatRoomBoard('${room['id']}', boardId);
    if (context.mounted) _snack(context, boardId == null ? 'เลิกผูกบอร์ดแล้ว' : 'ผูกบอร์ดแล้ว');
    return {'linked_board_id': r['linked_board_id'] ?? (boardId == null ? null : int.tryParse(boardId)), 'linked_board_code': r['linked_board_code']};
  } catch (e) {
    if (context.mounted) _snack(context, formatApiError(e));
    return null;
  }
}

// ── webhooks ────────────────────────────────────────────────────────────────

/// Room webhooks: see, turn on/off. Creating / re-keying shows the secret URL once, so it stays on the web.
class ChatRoomWebhooksScreen extends StatefulWidget {
  const ChatRoomWebhooksScreen({super.key, required this.room});
  final Map<String, dynamic> room;
  @override
  State<ChatRoomWebhooksScreen> createState() => _ChatRoomWebhooksScreenState();
}

class _ChatRoomWebhooksScreenState extends State<ChatRoomWebhooksScreen> {
  late Future<List<Map<String, dynamic>>> _hooks = _api.getChatRoomWebhooks(_id);
  final _busy = <String>{};

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _id => '${widget.room['id']}';

  Future<void> _toggle(Map<String, dynamic> h, bool on) async {
    final hid = '${h['id']}';
    setState(() {
      _busy.add(hid);
      h['enabled'] = on;
    });
    try {
      await _api.setChatWebhookEnabled(_id, hid, on);
      if (mounted) _snack(context, on ? 'เปิด Webhook แล้ว' : 'ปิด Webhook แล้ว');
    } catch (e) {
      if (mounted) {
        setState(() => h['enabled'] = !on);
        _snack(context, formatApiError(e));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(hid));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: NxAppHeader(title: tr('Webhook เข้าห้อง')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _hooks,
        builder: (context, snap) {
          if (snap.hasError)
            return NxErrorRetry(
              error: snap.error!,
              onRetry: () => setState(() {
                _hooks = _api.getChatRoomWebhooks(_id);
              }),
            );
          if (!snap.hasData) return const NxSkeletonRows(count: 4, style: NxSkelRowStyle.flat, trailing: NxSkelTrailing.none);
          final list = snap.data!;
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Text(
                  tr('ระบบอื่นส่งข้อความเข้า #${chatRoomTitle(widget.room)} ผ่าน Webhook ได้ การสร้างหรือเปลี่ยนรหัสทำบนเว็บ (ลิงก์ลับแสดงครั้งเดียว)'),
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(child: Text(tr('ยังไม่มี Webhook'))),
                ),
              for (final h in list)
                SwitchListTile(
                  key: ValueKey('hook-${h['id']}'),
                  secondary: CircleAvatar(
                    backgroundColor: cs.surfaceContainerHighest,
                    child: (h['icon_emoji'] ?? '').toString().isNotEmpty ? Text('${h['icon_emoji']}') : Icon(NxI.robot, color: cs.onSurfaceVariant),
                  ),
                  title: Text('${h['name'] ?? 'Webhook'}'),
                  subtitle: Text(_hookSub(h)),
                  value: h['enabled'] != false,
                  onChanged: _busy.contains('${h['id']}') ? null : (v) => _toggle(h, v),
                ),
            ],
          );
        },
      ),
    );
  }
}

String _hookSub(Map<String, dynamic> h) {
  final n = int.tryParse('${h['call_count'] ?? 0}') ?? 0;
  final last = DateTime.tryParse('${h['last_used_at'] ?? ''}')?.toLocal();
  final key = (h['token_prefix'] ?? '').toString();
  return [
    if (key.isNotEmpty) '$key…',
    tr('ส่งแล้ว $n ครั้ง'),
    if (last != null) tr('ล่าสุด ${last.day.toString().padLeft(2, '0')}/${last.month.toString().padLeft(2, '0')} ${last.hour.toString().padLeft(2, '0')}:${last.minute.toString().padLeft(2, '0')}'),
  ].join(' · ');
}

// ── add many people ─────────────────────────────────────────────────────────

/// Search + tick many people, then add them at once (`/members/bulk`). Returns how many were added.
Future<int?> showChatBulkAddSheet(BuildContext context, {required String roomId, required Set<String> inRoom}) => showModalBottomSheet<int>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _BulkAddSheet(roomId: roomId, inRoom: inRoom),
);

class _BulkAddSheet extends StatefulWidget {
  const _BulkAddSheet({required this.roomId, required this.inRoom});
  final String roomId;
  final Set<String> inRoom;
  @override
  State<_BulkAddSheet> createState() => _BulkAddSheetState();
}

class _BulkAddSheetState extends State<_BulkAddSheet> {
  late final Future<List<Map<String, dynamic>>> _users = context.read<AppConfig>().apiClient.getAllUsers();
  final _picked = <String>{};
  String _q = '';
  bool _busy = false;

  Future<void> _add() async {
    setState(() => _busy = true);
    try {
      final n = await context.read<AppConfig>().apiClient.bulkAddChatMembers(widget.roomId, _picked.toList());
      if (mounted) Navigator.pop(context, n);
    } catch (e) {
      if (mounted) _snack(context, formatApiError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                key: const ValueKey('bulk-search'),
                decoration: InputDecoration(prefixIcon: const Icon(NxI.magnifyingGlass), hintText: tr('ค้นชื่อ อีเมล'), isDense: true),
                onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _users,
                builder: (context, snap) {
                  if (snap.hasError) return Center(child: Text(formatApiError(snap.error!)));
                  if (!snap.hasData) return const NxSkeletonRows(count: 8, style: NxSkelRowStyle.flat, trailing: NxSkelTrailing.none);
                  final list = [
                    for (final u in snap.data!)
                      if (!widget.inRoom.contains('${u['id']}') && (_q.isEmpty || userDisplayName(u).toLowerCase().contains(_q) || (userEmail(u) ?? '').toLowerCase().contains(_q))) u,
                  ];
                  if (list.isEmpty) return Center(child: Text(tr(_q.isEmpty ? 'ทุกคนอยู่ในห้องแล้ว' : 'ไม่พบคน')));
                  return ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final u = list[i];
                      final id = '${u['id']}';
                      return CheckboxListTile(
                        key: ValueKey('bulk-user-$id'),
                        value: _picked.contains(id),
                        secondary: NxAvatar(label: userDisplayName(u), size: 34, imageUrl: nxPhotoOf(u)),
                        title: Text(userDisplayName(u)),
                        subtitle: Text(userEmail(u) ?? '', style: TextStyle(color: cs.onSurfaceVariant)),
                        onChanged: (v) => setState(() => v == true ? _picked.add(id) : _picked.remove(id)),
                      );
                    },
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const ValueKey('bulk-add'),
                  onPressed: _picked.isEmpty || _busy ? null : _add,
                  child: Text(tr(_picked.isEmpty ? 'เลือกคนที่จะเพิ่ม' : 'เพิ่ม ${_picked.length} คน')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
