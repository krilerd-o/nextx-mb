import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../core/app_config.dart';
import '../../../core/i18n.dart';
import '../../../core/workspace_chat.dart';
import '../../../core/workspace_models.dart' show parseDuration;
import '../../../services/api_client.dart';
import '../../../services/realtime_service.dart';
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_icons.dart';
import 'chat_rich.dart' show ChatWsRef;
import '../../../core/ui_font.dart';

/// One store for every workspace card in every room (batched lookups, LRU + TTL).
WsItemStore? _store;
WsItemStore wsChatStore(ApiClient api) => _store ??= WsItemStore(fetcher: api.resolveWorkspaceItems);

/// Tests: start from an empty store.
void resetWsChatStore([WsItemStore? store]) => _store = store;

/// Live cards: while any card list is on screen, listen to business-wide Workspace events and refetch
/// only the items a card shows (one subscription for every list; the server checks membership).
const wsLiveEvents = {'workspace:item_updated', 'workspace:item_deleted', 'workspace:item_restored', 'workspace:worklog_added'};
int _liveRefs = 0;
StreamSubscription<RealtimeEvent>? _liveSub;

/// Pure: event → store refresh (tests).
List<String> wsApplyLiveEvent(WsItemStore store, RealtimeEvent e) {
  if (!wsLiveEvents.contains(e.type)) return const [];
  return store.refreshRef(boardId: e.data['boardId'], kind: e.data['itemType']?.toString(), id: e.data['itemId']);
}

void _retainLive(WsItemStore store, RealtimeService rt) {
  _liveRefs++;
  if (_liveRefs > 1) return;
  _liveSub = rt.events.listen((e) => wsApplyLiveEvent(store, e));
  rt.retainWorkspaceBusiness();
}

void _releaseLive(RealtimeService rt) {
  if (_liveRefs == 0) return;
  _liveRefs--;
  if (_liveRefs > 0) return;
  _liveSub?.cancel();
  _liveSub = null;
  rt.releaseWorkspaceBusiness();
}

/// Several items in one message (bulk send): 3 shown, the rest behind "ดูอีก N งาน".
class ChatWsItemList extends StatefulWidget {
  const ChatWsItemList({super.key, required this.items});
  final List<ChatWsRef> items;

  @override
  State<ChatWsItemList> createState() => _ChatWsItemListState();
}

class _ChatWsItemListState extends State<ChatWsItemList> {
  var _all = false;
  var _live = false;

  @override
  void initState() {
    super.initState();
    try {
      _retainLive(wsChatStore(context.read<AppConfig>().apiClient), RealtimeService.instance);
      _live = true;
    } catch (_) {
      // no AppConfig above (isolated widget tests) → static cards
    }
  }

  @override
  void dispose() {
    if (_live) _releaseLive(RealtimeService.instance);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final shown = _all || items.length <= 3 ? items : items.take(3).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final w in shown) ChatWsItemCard(key: ValueKey('ws-card-${w.key}'), itemKey: w.key, url: w.url),
      if (!_all && items.length > 3)
        TextButton(
          key: const ValueKey('ws-card-more'),
          onPressed: () => setState(() => _all = true),
          child: Text(tr('ดูอีก ${items.length - 3} งาน')),
        ),
    ]);
  }
}

/// A Task / Epic like a pasted Jira link: key, title, status, priority, assignee, due, epic.
/// Tap a chip to change it right here; "ลงเวลา" logs time.
class ChatWsItemCard extends StatefulWidget {
  const ChatWsItemCard({super.key, required this.itemKey, required this.url});
  final String itemKey;
  final String url;

  @override
  State<ChatWsItemCard> createState() => _ChatWsItemCardState();
}

class _ChatWsItemCardState extends State<ChatWsItemCard> {
  late final WsItemStore _s = wsChatStore(context.read<AppConfig>().apiClient);
  VoidCallback0? _unsub;
  var _failed = false;
  var _busy = false;
  var _open = false;

  @override
  void initState() {
    super.initState();
    _unsub = _s.subscribe(widget.itemKey, () {
      if (mounted) setState(() {});
    });
    if (!_s.isFresh(widget.itemKey)) {
      _s.load(widget.itemKey).catchError((_) {
        if (mounted) setState(() => _failed = true);
        return <String, dynamic>{};
      });
    }
  }

  @override
  void dispose() {
    _unsub?.call();
    super.dispose();
  }

  ApiClient get _api => context.read<AppConfig>().apiClient;

  void _toast(String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(m))));

  String _err(Object e) {
    final code = e is ApiException ? e.statusCode : null;
    if (code == 409) return 'มีคนแก้งานนี้ก่อนหน้า — โหลดค่าล่าสุดแล้ว ลองอีกครั้ง';
    if (code == 403) return 'ไม่มีสิทธิ์แก้งานนี้';
    if (code == 423) return 'งานนี้ถูกล็อกอยู่';
    return formatApiError(e);
  }

  Future<void> _save(Map<String, dynamic> item, String field, Object? value, Map<String, dynamic> patch) async {
    final body = wsEditBody(item, field, value);
    if (body == null) return;
    setState(() => _busy = true);
    try {
      final board = '${(item['board'] as Map)['id']}';
      await _api.updateWorkspaceItem(board, item['kind'] == 'epic' ? 'epic' : 'task', '${item['id']}', body);
      _s.put(widget.itemKey, patch);
      _s.load(widget.itemKey, force: true).ignore();
    } catch (e) {
      _toast(_err(e));
      _s.load(widget.itemKey, force: true).ignore();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickStatus(Map<String, dynamic> item) async {
    final list = _s.statusesOf((item['board'] as Map?)?['id']);
    if (list.isEmpty) return;
    final cur = '${(item['status'] as Map?)?['id']}';
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final s in list)
            ListTile(
              key: ValueKey('ws-status-${s['id']}'),
              leading: Icon(NxI.circle, color: _hex(s['color']) ?? Theme.of(ctx).colorScheme.outline, size: 14),
              title: Text(wsStatusLabel(s)),
              trailing: '${s['id']}' == cur ? const Icon(NxI.check) : null,
              onTap: () => Navigator.pop(ctx, s),
            ),
        ]),
      ),
    );
    if (picked != null) await _save(item, 'status', picked['id'], {'status': picked});
  }

  Future<void> _pickPriority(Map<String, dynamic> item) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final p in wsPriorities)
            ListTile(
              title: Text('${wsPriorityLook(p)!.arrow}  ${tr(wsPriorityLook(p)!.th)}'),
              trailing: item['priority'] == p ? const Icon(NxI.check) : null,
              onTap: () => Navigator.pop(ctx, p),
            ),
        ]),
      ),
    );
    if (picked != null) await _save(item, 'priority', picked, {'priority': picked});
  }

  Future<void> _pickAssignee(Map<String, dynamic> item) async {
    final users = await _api.getAllUsers().catchError((_) => <Map<String, dynamic>>[]);
    if (!mounted) return;
    String name(Map u) => ['${u['first_name'] ?? ''}', '${u['last_name'] ?? ''}'].join(' ').trim().isNotEmpty
        ? ['${u['first_name'] ?? ''}', '${u['last_name'] ?? ''}'].join(' ').trim()
        : '${u['name'] ?? u['email'] ?? u['id']}';
    var q = '';
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final list = users.where((u) => q.isEmpty || name(u).toLowerCase().contains(q)).toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.6,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    decoration: InputDecoration(isDense: true, hintText: tr('ค้นหาคน'), prefixIcon: const Icon(NxI.magnifyingGlass)),
                    onChanged: (v) => set(() => q = v.trim().toLowerCase()),
                  ),
                ),
                ListTile(leading: const Icon(NxI.userCircle), title: Text(tr('ยังไม่มอบหมาย')), onTap: () => Navigator.pop(ctx, <String, dynamic>{'id': null})),
                Expanded(
                  child: ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) => ListTile(
                      leading: NxAvatar(label: name(list[i]), size: 32, imageUrl: nxPhotoOf(list[i])),
                      title: Text(name(list[i])),
                      onTap: () => Navigator.pop(ctx, list[i]),
                    ),
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
    if (picked == null) return;
    final id = picked['id'];
    await _save(item, 'assignee', id, {'assignee': id == null ? null : {'id': int.tryParse('$id'), 'name': name(picked), 'image': null}});
  }

  Future<void> _pickDue(Map<String, dynamic> item) async {
    final cur = DateTime.tryParse('${item['due_date'] ?? ''}');
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: cur ?? now,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 5),
    );
    if (d == null) return;
    final ymd = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    await _save(item, 'due', ymd, {'due_date': ymd});
  }

  Future<void> _logTime(Map<String, dynamic> item) async {
    final time = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ลงเวลา ${widget.itemKey}')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            key: const ValueKey('ws-log-time'),
            controller: time,
            autofocus: true,
            decoration: InputDecoration(labelText: tr('เวลา'), hintText: tr('เช่น 1h 30m, 45m')),
          ),
          TextField(controller: note, decoration: InputDecoration(labelText: tr('ทำอะไร (ไม่บังคับ)'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('ws-log-save'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('บันทึก'))),
        ],
      ),
    );
    final minutes = parseDuration(time.text);
    time.dispose();
    final desc = note.text;
    note.dispose();
    if (ok != true) return;
    if (minutes == null || minutes <= 0) {
      _toast('ใส่เวลา เช่น 1h 30m หรือ 45m');
      return;
    }
    setState(() => _busy = true);
    try {
      final board = '${(item['board'] as Map)['id']}';
      if (item['kind'] == 'epic') {
        await _api.updateWorkspaceItem(board, 'epic', '${item['id']}', wsEpicWorklogBody(item, minutes, desc));
      } else {
        await _api.addWorklog(board, '${item['id']}', minutes: minutes, description: desc.trim());
      }
      _s.put(widget.itemKey, {'time_spent_minutes': ((item['time_spent_minutes'] as num?) ?? 0) + minutes});
      _toast('ลงเวลา ${wsFmtMinutes(minutes)} แล้ว');
      _s.load(widget.itemKey, force: true).ignore();
    } catch (e) {
      _toast(_err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static Color? _hex(Object? c) {
    final s = '${c ?? ''}';
    if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(s)) return null;
    return Color(int.parse('FF${s.substring(1)}', radix: 16));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? cs.surfaceContainerHigh : cs.surface;
    final border = BorderSide(color: cs.outlineVariant);
    final item = _s.peek(widget.itemKey);
    final muted = TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant);
    final keyStyle = TextStyle(fontFamily: kCodeFont, fontFamilyFallback: kCodeFontFallback, fontSize: 12, fontWeight: FontWeight.w700, color: cs.onSurfaceVariant);

    Widget shell(Widget child, {bool dashed = false}) => Container(
          key: ValueKey('ws-item-card-${widget.itemKey}'),
          margin: const EdgeInsets.symmetric(vertical: 3),
          constraints: const BoxConstraints(maxWidth: 420),
          decoration: BoxDecoration(color: dashed ? cs.surfaceContainerLow : bg, borderRadius: BorderRadius.circular(12), border: Border.fromBorderSide(border)),
          child: child,
        );

    if (item == null) {
      return shell(Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(children: [
          Icon(NxI.checkSquare, size: 16, color: cs.onSurfaceVariant),
          const SizedBox(width: 6),
          Text(widget.itemKey, style: keyStyle),
          const SizedBox(width: 6),
          Expanded(child: Text(tr(_failed ? 'โหลดไม่สำเร็จ' : 'กำลังโหลด…'), style: muted)),
        ]),
      ));
    }
    if (item['error'] != null) {
      return shell(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            Icon(NxI.lock, size: 16, color: cs.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(widget.itemKey, style: keyStyle),
            const SizedBox(width: 6),
            Expanded(child: Text(tr('ไม่สามารถเข้าถึงงานนี้'), style: muted)),
          ]),
        ),
        dashed: true,
      );
    }

    final status = item['status'] is Map ? Map<String, dynamic>.from(item['status'] as Map) : null;
    final done = status?['is_done'] == true;
    final epic = item['epic'] is Map ? item['epic'] as Map : null;
    final assignee = item['assignee'] is Map ? item['assignee'] as Map : null;
    final due = '${item['due_date'] ?? (item['kind'] == 'epic' ? item['end_date'] ?? '' : '')}';
    final today = DateTime.now();
    final todayYmd = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    final tone = wsDueTone(due.isEmpty ? null : due, todayYmd, done: done);
    final pri = wsPriorityLook(item['priority']?.toString());
    final type = '${item['type'] ?? 'task'}';
    final icon = switch (type) { 'epic' => NxI.lightning, 'bug' => NxI.bug, 'subtask' || 'sub-task' => NxI.subtask, _ => NxI.checkSquare };
    final iconColor = switch (type) { 'epic' => const Color(0xFF7C3AED), 'bug' => const Color(0xFFE11D48), _ => const Color(0xFF0284C7) };
    final statusColor = _hex(status?['color']);
    final spent = item['time_spent_minutes'] as num?;
    final est = item['estimate_minutes'] as num?;

    Widget chip(String label, {Key? key, Color? fg, Color? bg, IconData? lead, VoidCallback? onTap}) => Material(
          key: key,
          color: bg ?? cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: _busy ? null : onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (lead != null) ...[Icon(lead, size: 12, color: fg ?? cs.onSurfaceVariant), const SizedBox(width: 3)],
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: fg ?? cs.onSurfaceVariant)),
                ),
              ]),
            ),
          ),
        );

    final facts = <(String, String)>[
      ('วันเริ่ม', wsFmtYmd(item['start_date']?.toString())),
      ('วันสิ้นสุด', wsFmtYmd(item['end_date']?.toString())),
      ('ครบกำหนด', wsFmtYmd(item['due_date']?.toString())),
      ('เวลาประมาณ', wsFmtMinutes(est)),
      ('ใช้ไป', wsFmtMinutes(spent)),
      ('คงเหลือ', wsFmtMinutes(item['time_remaining_minutes'] as num?)),
      ('ความคืบหน้า', item['progress_pct'] == null ? '' : '${item['progress_pct']}%'),
      ('บอร์ด', '${(item['board'] as Map?)?['name'] ?? ''}'),
    ].where((f) => f.$2.isNotEmpty).toList();

    return shell(Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: iconColor)),
          const SizedBox(width: 6),
          Expanded(
            child: InkWell(
              key: ValueKey('ws-open-${widget.itemKey}'),
              onTap: () => GoRouter.maybeOf(context)?.push('/workspace/${widget.itemKey}'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text.rich(
                  TextSpan(children: [
                    TextSpan(text: '${widget.itemKey}  ', style: keyStyle.copyWith(decoration: done ? TextDecoration.lineThrough : null)),
                    TextSpan(text: '${item['title'] ?? ''}', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: cs.onSurface)),
                  ]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (epic != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(children: [
                      const Icon(NxI.lightning, size: 11, color: Color(0xFF7C3AED)),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text('${epic['key']} · ${epic['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: Color(0xFF7C3AED))),
                      ),
                    ]),
                  ),
              ]),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: tr('รายละเอียด'),
            icon: Icon(_open ? NxI.caretUp : NxI.caretDown, size: 16),
            onPressed: () => setState(() => _open = !_open),
          ),
        ]),
        const SizedBox(height: 4),
        Wrap(spacing: 4, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          chip(
            wsStatusLabel(status).isEmpty ? tr('ไม่มีสถานะ') : wsStatusLabel(status),
            key: const ValueKey('ws-chip-status'),
            fg: statusColor,
            bg: statusColor?.withValues(alpha: 0.14),
            lead: done ? NxI.check : null,
            onTap: () => _pickStatus(item),
          ),
          chip(
            pri == null ? tr('ความสำคัญ') : '${pri.arrow} ${tr(pri.th)}',
            key: const ValueKey('ws-chip-priority'),
            fg: pri == null ? null : [cs.onSurfaceVariant, const Color(0xFF0369A1), const Color(0xFFB45309), const Color(0xFFBE123C)][pri.tone],
            onTap: () => _pickPriority(item),
          ),
          chip(
            '${assignee?['name'] ?? tr('ยังไม่มอบหมาย')}',
            key: const ValueKey('ws-chip-assignee'),
            lead: NxI.user,
            onTap: () => _pickAssignee(item),
          ),
          chip(
            due.isEmpty ? tr('ครบกำหนด') : wsFmtYmd(due),
            key: const ValueKey('ws-chip-due'),
            lead: NxI.calendarClock,
            fg: tone == 'overdue' ? const Color(0xFFBE123C) : tone == 'soon' ? const Color(0xFFB45309) : null,
            bg: tone == 'overdue' ? const Color(0x1FE11D48) : tone == 'soon' ? const Color(0x1FF59E0B) : null,
            onTap: () => _pickDue(item),
          ),
          if ((spent ?? 0) > 0 || (est ?? 0) > 0)
            Text('⏱ ${wsFmtMinutes(spent ?? 0)}${(est ?? 0) > 0 ? ' / ${wsFmtMinutes(est)}' : ''}', style: muted.copyWith(fontSize: 11.5)),
        ]),
        Row(children: [
          if (_busy) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          const Spacer(),
          TextButton.icon(
            key: const ValueKey('ws-log'),
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: _busy ? null : () => _logTime(item),
            icon: const Icon(NxI.timer, size: 14),
            label: Text(tr('ลงเวลา'), style: const TextStyle(fontSize: 12)),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: tr('คัดลอก Key & Link'),
            icon: const Icon(NxI.copySimple, size: 16),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: '${widget.itemKey}\n${widget.url}'));
              _toast('คัดลอกแล้ว');
            },
          ),
        ]),
        if (_open) ...[
          Divider(height: 8, color: cs.outlineVariant),
          Padding(
            padding: const EdgeInsets.only(right: 6, bottom: 2),
            child: Wrap(spacing: 16, runSpacing: 6, children: [
              for (final f in facts)
                SizedBox(
                  width: 120,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr(f.$1), style: muted.copyWith(fontSize: 11)),
                    Text(f.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ]),
                ),
            ]),
          ),
          if ((item['labels'] as List?)?.isNotEmpty == true)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(spacing: 4, runSpacing: 4, children: [
                for (final l in item['labels'] as List) chip('$l'),
              ]),
            ),
        ],
      ]),
    ));
  }
}
