import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/chat_format.dart';
import '../../core/chat_rules.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import 'chat_home_screen.dart' show chatUserName;
import 'chat_sheets.dart';

/// "Later" (Slack): saved messages to do, reminders, and completed items.
class ChatLaterScreen extends StatefulWidget {
  const ChatLaterScreen({super.key, this.rooms = const []});
  final List<Map<String, dynamic>> rooms;

  @override
  State<ChatLaterScreen> createState() => _ChatLaterScreenState();
}

class _ChatLaterScreenState extends State<ChatLaterScreen> {
  List<Map<String, dynamic>>? _open;
  List<Map<String, dynamic>>? _done;
  List<Map<String, dynamic>>? _reminders;
  Map<String, String> _names = const {};

  ApiClient get _api => chatApi(context);

  @override
  void initState() {
    super.initState();
    _load();
    _api.getUsersCached().then((u) {
      if (mounted) setState(() => _names = {for (final x in u) '${x['id']}': chatUserName(x)});
    }).catchError((Object _) {});
  }

  Future<void> _load() async {
    final open = _api.getChatSaved().catchError((Object _) => <Map<String, dynamic>>[]);
    final done = _api.getChatSaved(state: 'completed').catchError((Object _) => <Map<String, dynamic>>[]);
    final rem = _api.getChatReminders().catchError((Object _) => <Map<String, dynamic>>[]);
    final o = await open, d = await done, r = await rem;
    if (!mounted) return;
    setState(() {
      _open = o;
      // Older servers ignore `state` and send open items again.
      _done = d.where((x) => x['completed_at'] != null).toList();
      _reminders = r;
    });
  }

  Map<String, dynamic> _msg(Map<String, dynamic> item) {
    final m = item['message'] is Map ? Map<String, dynamic>.from(item['message'] as Map) : <String, dynamic>{'id': item['message_id']};
    final name = _names['${m['user_id']}'];
    return name == null || m['sender'] != null ? m : {...m, 'sender': {'name': name}};
  }

  Future<void> _openMessage(Map<String, dynamic> m) async {
    final roomId = '${m['room_id']}';
    final room = widget.rooms.firstWhere((r) => '${r['id']}' == roomId, orElse: () => {'id': roomId});
    await openChatMessage(context, roomId: roomId, room: room, messageId: m['id']?.toString(), threadRootId: m['thread_root_id']?.toString());
  }

  Future<void> _complete(Map<String, dynamic> item, bool completed) async {
    HapticFeedback.lightImpact();
    final mid = '${item['message_id'] ?? _msg(item)['id']}';
    try {
      await _api.setChatSavedCompleted(mid, completed: completed);
      if (mounted) chatSnack(context, completed ? 'ย้ายไปที่เสร็จแล้ว' : 'ย้ายกลับไปที่บันทึกไว้');
      await _load();
    } catch (e) {
      if (mounted) chatSnack(context, formatApiError(e));
    }
  }

  Future<void> _itemMenu(Map<String, dynamic> item, {required bool done}) async {
    final m = _msg(item);
    final pick = await showChatSheet<String>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
          ChatSheetTitle(chatPlainText('${m['body'] ?? ''}')),
          ChatSheetTile(key: const ValueKey('chat-later-open'), icon: NxI.arrowSquareOut, label: 'เปิดข้อความ', onTap: () => Navigator.pop(ctx, 'open')),
          ChatSheetTile(
            key: const ValueKey('chat-later-complete'),
            icon: done ? NxI.arrowCounterClockwise : NxI.checkCircle,
            label: done ? 'ทำเครื่องหมายว่ายังไม่เสร็จ' : 'ทำเครื่องหมายว่าเสร็จแล้ว',
            onTap: () => Navigator.pop(ctx, 'complete'),
          ),
          if (!done) ChatSheetTile(key: const ValueKey('chat-later-remind'), icon: NxI.clock, label: 'เตือนฉัน', onTap: () => Navigator.pop(ctx, 'remind')),
          ChatSheetTile(key: const ValueKey('chat-later-remove'), icon: NxI.trash, label: 'นำออกจากรายการ', color: Theme.of(ctx).colorScheme.error, onTap: () => Navigator.pop(ctx, 'remove')),
        ]));
    if (pick == null || !mounted) return;
    try {
      switch (pick) {
        case 'open':
          await _openMessage(m);
        case 'complete':
          await _complete(item, !done);
          return;
        case 'remind':
          final at = await showChatTimeSheet(context, title: 'เตือนฉัน', presets: chatReminderPresets(DateTime.now()), keyPrefix: 'chat-remind');
          if (at == null) return;
          await _api.remindChatMessage('${m['room_id']}', '${m['id']}', at);
          if (mounted) chatSnack(context, 'จะเตือนคุณ ${chatShortWhen(at)}');
        case 'remove':
          await _api.unsaveChatMessage('${item['message_id'] ?? m['id']}');
      }
      await _load();
    } catch (e) {
      if (mounted) chatSnack(context, formatApiError(e));
    }
  }

  Widget _savedList(List<Map<String, dynamic>>? list, {required bool done}) {
    if (list == null) return const NxSkeletonRows(count: 5, style: NxSkelRowStyle.flat, leadingSize: 40, trailing: NxSkelTrailing.none);
    if (list.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          const SizedBox(height: 60),
          done
              ? const ChatEmptyState(icon: NxI.checkCircle, title: 'ยังไม่มีรายการที่เสร็จแล้ว')
              : const ChatEmptyState(icon: NxI.bookmark, title: 'ไม่มีข้อความที่บันทึกไว้', body: 'กดค้างที่ข้อความแล้วเลือก "บันทึกไว้ดูภายหลัง"'),
        ]),
      );
    }
    final cs = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        itemCount: list.length,
        separatorBuilder: (_, _) => const Divider(height: 1, indent: 68),
        itemBuilder: (_, i) {
          final item = list[i];
          final m = _msg(item);
          final mid = '${item['message_id'] ?? m['id']}';
          return Dismissible(
            key: ValueKey('chat-later-${done ? 'done' : 'open'}-$mid'),
            direction: DismissDirection.startToEnd,
            confirmDismiss: (_) async {
              await _complete(item, !done);
              return false;
            },
            background: Container(
              color: cs.primary,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Icon(done ? NxI.arrowCounterClockwise : NxI.check, color: cs.onPrimary),
            ),
            child: ChatMessageCard(
              message: m,
              roomName: chatRoomNameOf(null, rooms: widget.rooms, roomId: m['room_id']),
              leadingIcon: done ? NxI.checkCircle : NxI.bookmark,
              time: done ? item['completed_at'] : item['saved_at'],
              trailing: IconButton(
                key: ValueKey('chat-later-check-$mid'),
                tooltip: tr(done ? 'ยังไม่เสร็จ' : 'เสร็จแล้ว'),
                icon: Icon(done ? NxI.checkCircleFill : NxI.circle, color: done ? cs.primary : cs.onSurfaceVariant),
                onPressed: () => _complete(item, !done),
              ),
              onTap: () => _itemMenu(item, done: done),
            ),
          );
        },
      ),
    );
  }

  Widget _reminderList() {
    final list = _reminders;
    if (list == null) return const NxSkeletonRows(count: 5, style: NxSkelRowStyle.flat, leading: NxSkelLeading.icon, leadingSize: 40, trailing: NxSkelTrailing.none);
    if (list.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: const [
          SizedBox(height: 60),
          ChatEmptyState(icon: NxI.clock, title: 'ไม่มีการเตือนความจำ', body: 'กดค้างที่ข้อความแล้วเลือก "เตือนฉัน"'),
        ]),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(children: [
        for (final r in list)
          ListTile(
            key: ValueKey('chat-reminder-${r['id']}'),
            minTileHeight: 64,
            leading: const CircleAvatar(child: Icon(NxI.clock)),
            title: Text(chatPlainText('${r['preview'] ?? r['note'] ?? ''}').isEmpty ? tr('ข้อความ') : chatPlainText('${r['preview'] ?? r['note']}'), maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(tr([
              chatRoomNameOf(null, rooms: widget.rooms, roomId: r['room_id']),
              if (DateTime.tryParse('${r['remind_at']}') != null) 'เตือน ${chatShortWhen(DateTime.parse('${r['remind_at']}').toLocal())}',
            ].where((e) => e.isNotEmpty).join(' · '))),
            trailing: IconButton(
              tooltip: tr('ยกเลิกการเตือน'),
              icon: const Icon(NxI.x),
              onPressed: () async {
                try {
                  await _api.deleteChatReminder('${r['id']}');
                  await _load();
                } catch (e) {
                  if (mounted) chatSnack(context, formatApiError(e));
                }
              },
            ),
            onTap: () => _openMessage({'id': r['message_id'], 'room_id': r['room_id']}),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    String count(List? l) => l == null || l.isEmpty ? '' : ' (${l.length})';
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: const NxAppHeader(title: 'ไว้ทีหลัง'),
        body: Column(children: [
          TabBar(tabs: [
            Tab(key: const ValueKey('chat-later-tab-open'), text: tr('บันทึกไว้${count(_open)}')),
            Tab(key: const ValueKey('chat-later-tab-reminders'), text: tr('เตือนความจำ${count(_reminders)}')),
            Tab(key: const ValueKey('chat-later-tab-done'), text: tr('เสร็จแล้ว')),
          ]),
          Expanded(child: TabBarView(children: [_savedList(_open, done: false), _reminderList(), _savedList(_done, done: true)])),
        ]),
      ),
    );
  }
}
