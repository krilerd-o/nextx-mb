import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_icons.dart';

/// The word a clear asks the user to type: the room name, or "ล้าง" for a DM / group DM (server checks the same).
String campClearConfirmWord(Map<String, dynamic> room) {
  final dmLike = chatRoomIsDm(room) || room['room_type'] == 'mpim';
  return dmLike ? 'ล้าง' : '${room['name'] ?? ''}'.trim();
}

bool campClearConfirmOk(Map<String, dynamic> room, String typed) {
  final t = typed.trim();
  final dmLike = chatRoomIsDm(room) || room['room_type'] == 'mpim';
  if (dmLike) return t == 'ล้าง' || t.toLowerCase() == 'clear';
  return t.isNotEmpty && t == campClearConfirmWord(room);
}

/// Clear chat (web ClearRoomDialog): "for me" (anyone) or "for everyone" (room admins, not DMs),
/// the real counts of what goes, what stays, who is affected, and a typed confirmation.
/// Returns true when the room was cleared.
Future<bool> showCampClearSheet(BuildContext context, Map<String, dynamic> room, {String scope = 'me'}) async {
  final ok = await showAppBottomSheet<bool>(
    context: context,
    title: null,
    child: _ClearSheet(room: room, initialScope: scope),
  );
  return ok == true;
}

class _ClearSheet extends StatefulWidget {
  const _ClearSheet({required this.room, required this.initialScope});
  final Map<String, dynamic> room;
  final String initialScope;

  @override
  State<_ClearSheet> createState() => _ClearSheetState();
}

class _ClearSheetState extends State<_ClearSheet> {
  late String _scope = widget.initialScope;
  final _previews = <String, Map<String, dynamic>>{};
  final _typed = TextEditingController();
  var _busy = false;
  String? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _id => '${widget.room['id']}';
  bool get _dm => chatRoomIsDm(widget.room);
  bool get _dmLike => _dm || widget.room['room_type'] == 'mpim';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(_scope));
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _load(String scope) async {
    if (_previews.containsKey(scope)) return;
    try {
      final p = await _api.chatClearPreview(_id, scope: scope);
      if (mounted) setState(() => _previews[scope] = p);
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    }
  }

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _api.clearChatRoom(_id, scope: _scope, confirm: _typed.text.trim());
      if (!mounted) return;
      final name = chatRoomTitle(widget.room);
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context, true);
      messenger.showSnackBar(SnackBar(content: Text(_scope == 'all' ? '${tr('ล้างห้องสำหรับทุกคนแล้ว')} · $name' : '${tr('ล้างประวัติสำหรับคุณแล้ว')} · $name')));
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = formatApiError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final p = _previews[_scope];
    final canAll = (_previews['me'] ?? _previews['all'])?['can_clear_all'] == true;
    final word = campClearConfirmWord(widget.room);
    final typedOk = campClearConfirmOk(widget.room, _typed.text);
    final total = p == null ? 0 : ((p['messages'] as num? ?? 0) + (p['thread_replies'] as num? ?? 0)).toInt();
    final members = (p?['members'] as num?)?.toInt() ?? 0;

    Widget scopeTile(String value, String title, String hint, {bool enabled = true, String? note}) => Opacity(
      opacity: enabled ? 1 : 0.5,
      child: InkWell(
        key: ValueKey('camp-clear-scope-$value'),
        borderRadius: BorderRadius.circular(12),
        onTap: !enabled
            ? null
            : () {
                setState(() => _scope = value);
                _load(value);
              },
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _scope == value ? (value == 'all' ? cs.error : cs.primary) : cs.outlineVariant, width: _scope == value ? 1.6 : 1),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_scope == value ? NxI.radioOn : NxI.radioOff, size: 20, color: _scope == value ? (value == 'all' ? cs.error : cs.primary) : cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr(title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    Text(tr(hint), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    if (note != null) Text(tr(note), style: theme.textTheme.labelSmall?.copyWith(color: cs.error)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    Widget stat(String key, String label, Object? n) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(10)),
        child: Column(
          children: [
            Text('${n ?? '–'}', key: ValueKey('camp-clear-n-$key'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            Text(tr(label), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
      ),
    );

    return Column(
      key: const ValueKey('camp-clear'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(NxI.eraser, color: cs.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${tr('ล้างประวัติแชท')} · ${chatRoomTitle(widget.room)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        scopeTile('me', 'ล้างประวัติสำหรับฉัน', 'ซ่อนข้อความเดิมเฉพาะคุณ คนอื่นยังเห็นเหมือนเดิม'),
        if (!_dm) ...[
          const SizedBox(height: 8),
          scopeTile('all', 'ล้างห้องสำหรับทุกคน', 'ลบข้อความเดิมของทุกคนในห้อง ย้อนกลับไม่ได้', enabled: canAll, note: canAll ? null : 'เฉพาะผู้ดูแลห้องเท่านั้น'),
        ],
        const SizedBox(height: 14),
        Text(tr('สิ่งที่จะถูกล้าง'), style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        Row(
          children: [
            stat('messages', 'ข้อความ', p?['messages']),
            const SizedBox(width: 6),
            stat('replies', 'คำตอบในเธรด', p?['thread_replies']),
            const SizedBox(width: 6),
            stat('files', 'ไฟล์', p?['files']),
            if (_scope == 'all') ...[const SizedBox(width: 6), stat('pins', 'ปักหมุด', p?['pins'])],
          ],
        ),
        if (_scope == 'all')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(tr('รวมถึงรีแอคชัน ข้อความที่บันทึกไว้ และการกล่าวถึงที่อ้างถึงข้อความเหล่านี้'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ),
        const SizedBox(height: 12),
        Text(tr('สิ่งที่ไม่ถูกล้าง'), style: theme.textTheme.labelLarge),
        const SizedBox(height: 2),
        Text(
          tr(_dmLike ? 'การสนทนานี้ การตั้งค่า และข้อความใหม่หลังจากนี้' : 'สมาชิก การตั้งค่าห้อง Canvas ลิงก์ CRM เว็บฮุก และข้อความใหม่หลังจากนี้'),
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Container(
          key: const ValueKey('camp-clear-who'),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: (_scope == 'all' ? cs.errorContainer : cs.primaryContainer).withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(_scope == 'all' ? NxI.users : NxI.user, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _scope == 'all' ? tr('มีผลกับสมาชิกทุกคน {} คน ทุกคนจะเห็นห้องว่างทันที').replaceFirst('{}', '$members') : tr('มีผลเฉพาะคุณ ในทุกอุปกรณ์ของคุณ'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(tr('พิมพ์ "{}" เพื่อยืนยัน').replaceFirst('{}', word), style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('camp-clear-type'),
          controller: _typed,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(hintText: word, isDense: true),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: TextStyle(color: cs.error)),
          ),
        if (p != null && total == 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(tr('ไม่มีข้อความให้ล้าง'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: Text(tr('ยกเลิก')))),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                key: const ValueKey('camp-clear-ok'),
                style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
                onPressed: (!typedOk || _busy || p == null || total == 0) ? null : _run,
                child: Text(tr(_scope == 'all' ? 'ล้างห้องสำหรับทุกคน' : 'ล้างประวัติของฉัน')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
