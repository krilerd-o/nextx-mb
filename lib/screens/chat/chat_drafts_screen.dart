import 'package:flutter/material.dart';

import '../../core/chat_format.dart';
import '../../core/chat_rules.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import 'chat_sheets.dart';

/// "Drafts & scheduled": unsent drafts (synced with the web) and scheduled messages
/// (edit, reschedule, send now, delete).
class ChatDraftsScreen extends StatefulWidget {
  const ChatDraftsScreen({super.key, this.rooms = const [], this.initialTab = 0});
  final List<Map<String, dynamic>> rooms;
  final int initialTab;

  @override
  State<ChatDraftsScreen> createState() => _ChatDraftsScreenState();
}

class _ChatDraftsScreenState extends State<ChatDraftsScreen> {
  List<Map<String, dynamic>>? _drafts;
  List<Map<String, dynamic>>? _scheduled;
  List<Map<String, dynamic>> _rooms = const [];

  ApiClient get _api => chatApi(context);

  @override
  void initState() {
    super.initState();
    _rooms = widget.rooms;
    _load();
    if (_rooms.isEmpty) {
      _api.getChatRooms().then((r) {
        if (mounted) setState(() => _rooms = r);
      }).catchError((Object _) {});
    }
  }

  Future<void> _load() async {
    final drafts = _api.getChatDrafts().catchError((Object _) => <Map<String, dynamic>>[]);
    final scheduled = _api.getChatScheduled().catchError((Object _) => <Map<String, dynamic>>[]);
    final d = await drafts, s = await scheduled;
    if (mounted) {
      setState(() {
        _drafts = d.where((x) => '${x['body'] ?? ''}'.trim().isNotEmpty).toList();
        _scheduled = s;
      });
    }
  }

  String _roomName(dynamic id) => chatRoomNameOf(null, rooms: _rooms, roomId: id);

  Future<void> _scheduledMenu(Map<String, dynamic> s) async {
    final id = '${s['id']}';
    final pick = await showChatSheet<String>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
          ChatSheetTitle(chatPlainText('${s['body'] ?? ''}'), subtitle: _roomName(s['room_id'])),
          ChatSheetTile(key: const ValueKey('chat-sched-now'), icon: NxI.paperPlaneTilt, label: 'ส่งตอนนี้', onTap: () => Navigator.pop(ctx, 'now')),
          ChatSheetTile(key: const ValueKey('chat-sched-time'), icon: NxI.calendarClock, label: 'เปลี่ยนเวลาส่ง', onTap: () => Navigator.pop(ctx, 'time')),
          ChatSheetTile(key: const ValueKey('chat-sched-edit'), icon: NxI.pencilSimple, label: 'แก้ไขข้อความ', onTap: () => Navigator.pop(ctx, 'edit')),
          ChatSheetTile(key: const ValueKey('chat-sched-delete'), icon: NxI.trash, label: 'ลบ', color: Theme.of(ctx).colorScheme.error, onTap: () => Navigator.pop(ctx, 'delete')),
        ]));
    if (pick == null || !mounted) return;
    try {
      switch (pick) {
        case 'now':
          await _api.sendChatScheduledNow(id);
          if (mounted) chatSnack(context, 'ส่งแล้ว');
        case 'time':
          final at = await showChatTimeSheet(context, title: 'ส่งเมื่อ', presets: chatSchedulePresets(DateTime.now()), keyPrefix: 'chat-sched-at');
          if (at == null) return;
          await _api.updateChatScheduled(id, sendAt: at);
        case 'edit':
          final c = TextEditingController(text: '${s['body'] ?? ''}');
          final text = await showDialog<String>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(tr('แก้ไขข้อความ')),
              content: TextField(key: const ValueKey('chat-sched-edit-text'), controller: c, autofocus: true, minLines: 2, maxLines: 6),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก'))),
                FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(tr('บันทึก'))),
              ],
            ),
          );
          if (text == null || text.isEmpty) return;
          await _api.updateChatScheduled(id, body: text);
        case 'delete':
          await _api.deleteChatScheduled(id);
      }
      await _load();
    } catch (e) {
      if (mounted) chatSnack(context, formatApiError(e));
    }
  }

  Widget _draftsTab() {
    final list = _drafts;
    if (list == null) return const NxSkeletonRows(count: 5, style: NxSkelRowStyle.flat, leading: NxSkelLeading.icon, leadingSize: 40, trailing: NxSkelTrailing.none);
    if (list.isEmpty) return const ChatEmptyState(icon: NxI.pencilSimple, title: 'ไม่มีฉบับร่าง', body: 'ข้อความที่พิมพ์ค้างไว้จะอยู่ที่นี่ ทั้งบนมือถือและเว็บ');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(children: [
        for (final d in list)
          ListTile(
            key: ValueKey('chat-draft-${d['room_id']}-${d['thread_root_id'] ?? ''}'),
            minTileHeight: 64,
            leading: const CircleAvatar(child: Icon(NxI.pencilSimple)),
            title: Text(_roomName(d['room_id']).isEmpty ? tr('ห้องแชท') : _roomName(d['room_id']), maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(chatPlainText('${d['body'] ?? ''}'), maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
              tooltip: tr('ลบฉบับร่าง'),
              icon: const Icon(NxI.trash),
              onPressed: () async {
                try {
                  await _api.deleteChatDraft('${d['room_id']}', threadRootId: d['thread_root_id']?.toString());
                  await _load();
                } catch (e) {
                  if (mounted) chatSnack(context, formatApiError(e));
                }
              },
            ),
            onTap: () async {
              final room = _rooms.firstWhere((r) => '${r['id']}' == '${d['room_id']}', orElse: () => {'id': d['room_id']});
              await openChatMessage(context, roomId: '${d['room_id']}', room: room, threadRootId: d['thread_root_id']?.toString());
              if (mounted) _load();
            },
          ),
      ]),
    );
  }

  Widget _scheduledTab() {
    final list = _scheduled;
    final cs = Theme.of(context).colorScheme;
    if (list == null) return const NxSkeletonRows(count: 5, style: NxSkelRowStyle.flat, leading: NxSkelLeading.icon, leadingSize: 40, trailing: NxSkelTrailing.none);
    if (list.isEmpty) return const ChatEmptyState(icon: NxI.calendarClock, title: 'ไม่มีข้อความตั้งเวลาไว้', body: 'กดค้างที่ปุ่มส่งในห้องแชทเพื่อตั้งเวลาส่ง');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(children: [
        for (final s in list)
          ListTile(
            key: ValueKey('chat-scheduled-${s['id']}'),
            minTileHeight: 64,
            leading: CircleAvatar(
              backgroundColor: s['status'] == 'failed' ? cs.errorContainer : cs.primaryContainer,
              child: Icon(s['status'] == 'failed' ? NxI.warningCircle : NxI.clock, color: s['status'] == 'failed' ? cs.onErrorContainer : cs.onPrimaryContainer),
            ),
            title: Text(chatPlainText('${s['body'] ?? ''}'), maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(tr([
              _roomName(s['room_id']),
              if (DateTime.tryParse('${s['send_at']}') != null) chatShortWhen(DateTime.parse('${s['send_at']}').toLocal()),
              if (s['status'] == 'failed') 'ส่งไม่สำเร็จ',
            ].where((e) => e.isNotEmpty).join(' · '))),
            trailing: const Icon(NxI.dotsThreeVertical),
            onTap: () => _scheduledMenu(s),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab.clamp(0, 1),
      child: Scaffold(
        appBar: const NxAppHeader(title: 'ฉบับร่างและตั้งเวลา'),
        body: Column(children: [
          TabBar(tabs: [
            Tab(key: const ValueKey('chat-drafts-tab'), text: tr('ฉบับร่าง${_drafts == null || _drafts!.isEmpty ? '' : ' (${_drafts!.length})'}')),
            Tab(key: const ValueKey('chat-scheduled-tab'), text: tr('ตั้งเวลาส่ง${_scheduled == null || _scheduled!.isEmpty ? '' : ' (${_scheduled!.length})'}')),
          ]),
          Expanded(child: TabBarView(children: [_draftsTab(), _scheduledTab()])),
        ]),
      ),
    );
  }
}
