import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/ai_switch.dart';
import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../core/nx_launch.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../services/chat_presence.dart';
import '../../widgets/nx_icons.dart';
import '../chat/chat_room_screen.dart';
import '../chat/room/chat_room_info_screen.dart';
import '../comm_ai/chat_summary_sheet.dart';
import 'camp_canvas.dart';
export 'camp_canvas.dart' show CampCanvasScreen, CampCanvasPageScreen;

/// A Camp channel / DM: the shared conversation (messages, threads, files,
/// reactions…) sent as `source_ui: camp`, with Slack-style channel tools
/// under the header: Canvas, bookmarks, files, pins, AI summary, members.
class CampChannelScreen extends StatelessWidget {
  const CampChannelScreen({super.key, required this.room, this.embedded = false, this.focusMessageId});
  final Map<String, dynamic> room;
  final bool embedded;
  final String? focusMessageId;

  @override
  Widget build(BuildContext context) => Listener(
    // using a Camp room counts as "active" for auto presence (throttled to once a minute)
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) {
      final cfg = context.read<AppConfig>();
      ChatPresence.instance.heartbeat(cfg.apiClient, cfg.session.userId);
    },
    child: ChatRoomScreen(
      room: room,
      embedded: embedded,
      focusMessageId: focusMessageId,
      sourceUi: 'camp',
      topStrip: (context, r) => CampChannelStrip(room: r),
    ),
  );
}

/// The right pane before a room is chosen (tablet / unfolded).
class CampPaneEmpty extends StatelessWidget {
  const CampPaneEmpty({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      key: const ValueKey('camp-pane-empty'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: cs.primaryContainer.withValues(alpha: 0.6), shape: BoxShape.circle),
            child: Icon(NxI.chatsCircle, size: 34, color: cs.primary),
          ),
          const SizedBox(height: 14),
          Text(tr('เลือกห้องหรือแชท'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(tr('ข้อความจะแสดงที่นี่'), style: TextStyle(color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

/// Opens a Camp room (also from search / activity / saved).
void campOpenRoom(BuildContext context, Map<String, dynamic> room, String? focusMessageId) {
  nxPush<void>(context, CampChannelScreen(room: room, focusMessageId: focusMessageId));
}

/// "#name" for channels with the hash prefix, the plain title otherwise.
String campRoomLabel(Map<String, dynamic> r) {
  final t = chatRoomTitle(r);
  if (chatRoomIsDm(r) || r['room_type'] == 'mpim') return t;
  final hash = r['use_hash_prefix'];
  final useHash = hash == null || hash == true || hash == 1;
  return useHash && !t.startsWith('#') ? '# $t' : t;
}

bool campIsPrivate(Map<String, dynamic> r) => !chatRoomIsDm(r) && r['visibility'] == 'private';

class CampChannelStrip extends StatefulWidget {
  const CampChannelStrip({super.key, required this.room});
  final Map<String, dynamic> room;

  @override
  State<CampChannelStrip> createState() => _CampChannelStripState();
}

class _CampChannelStripState extends State<CampChannelStrip> {
  int? _bookmarks;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _id => '${widget.room['id']}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _countBookmarks());
  }

  Future<void> _countBookmarks() async {
    try {
      final list = await _api.getChatBookmarks(_id);
      if (mounted) setState(() => _bookmarks = list.length);
    } catch (_) {
      // Older servers: the chip still opens the sheet.
    }
  }

  Future<void> _info(int tab) => nxPush<void>(context, ChatRoomInfoScreen(room: widget.room, initialTab: tab, onOpenRoom: campOpenRoom));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final desc = (widget.room['description'] ?? '').toString().trim();
    final dm = chatRoomIsDm(widget.room);
    Widget chip(String key, IconData icon, String label, VoidCallback onTap, {int? count}) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ActionChip(
        key: ValueKey('camp-strip-$key'),
        visualDensity: VisualDensity.compact,
        avatar: Icon(icon, size: 16, color: cs.primary),
        label: Text(count != null && count > 0 ? '${tr(label)} $count' : tr(label)),
        onPressed: onTap,
      ),
    );
    return Material(
      color: cs.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (desc.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
              child: Text(
                desc,
                key: const ValueKey('camp-topic'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Row(
              children: [
                if (!dm) chip('canvas', NxI.notePencil, 'Canvas', () => nxPush<void>(context, CampCanvasScreen(room: widget.room))),
                chip('bookmarks', NxI.bookmark, 'บุ๊กมาร์ก', () async {
                  await showCampBookmarks(context, widget.room);
                  _countBookmarks();
                }, count: _bookmarks),
                chip('files', NxI.paperclip, 'ไฟล์', () => _info(2)),
                chip('pins', NxI.pushPin, 'ปักหมุด', () => _info(3)),
                if (aiOnOf(context))
                  chip('summary', NxI.sparkle, 'สรุป AI', () => showChatSummarySheet(context, roomId: _id, roomName: chatRoomTitle(widget.room))),
                if (!dm) chip('members', NxI.users, 'สมาชิก', () => _info(0), count: int.tryParse('${widget.room['member_count'] ?? ''}')),
              ],
            ),
          ),
          Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
        ],
      ),
    );
  }
}

/// Bookmarks of a channel: open, add, remove.
Future<void> showCampBookmarks(BuildContext context, Map<String, dynamic> room) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _BookmarksSheet(room: room, api: context.read<AppConfig>().apiClient),
  );
}

class _BookmarksSheet extends StatefulWidget {
  const _BookmarksSheet({required this.room, required this.api});
  final Map<String, dynamic> room;
  final ApiClient api;

  @override
  State<_BookmarksSheet> createState() => _BookmarksSheetState();
}

class _BookmarksSheetState extends State<_BookmarksSheet> {
  List<Map<String, dynamic>>? _list;
  String? _error;
  String get _id => '${widget.room['id']}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await widget.api.getChatBookmarks(_id);
      if (mounted) setState(() => _list = l);
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    }
  }

  Future<void> _add() async {
    final title = TextEditingController(), url = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('เพิ่มบุ๊กมาร์ก')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('camp-bm-url'),
              controller: url,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(labelText: tr('ลิงก์ (URL)'), hintText: 'https://'),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('camp-bm-title'),
              controller: title,
              decoration: InputDecoration(labelText: tr('ชื่อที่แสดง')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('camp-bm-save'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('เพิ่ม'))),
        ],
      ),
    );
    var link = url.text.trim();
    final name = title.text.trim();
    // The dialog's fields still animate out: dispose afterwards.
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      title.dispose();
      url.dispose();
    });
    if (ok != true || link.isEmpty) return;
    if (!link.contains('://')) link = 'https://$link';
    try {
      final b = await widget.api.addChatBookmark(_id, title: name.isEmpty ? link : name, url: link);
      if (mounted)
        setState(
          () => _list = [
            ...?_list,
            {'title': name.isEmpty ? link : name, 'url': link, ...b},
          ],
        );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  Future<void> _remove(Map<String, dynamic> b) async {
    final before = _list;
    setState(
      () => _list = [
        for (final x in _list!)
          if (x['id'] != b['id']) x,
      ],
    );
    try {
      await widget.api.removeChatBookmark(_id, '${b['id']}');
    } catch (e) {
      if (mounted) {
        setState(() => _list = before);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final list = _list;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(child: Text(tr('บุ๊กมาร์กของ ${campRoomLabel(widget.room)}'), style: theme.textTheme.titleMedium)),
                  TextButton.icon(key: const ValueKey('camp-bm-add'), onPressed: _add, icon: const Icon(NxI.plus, size: 18), label: Text(tr('เพิ่ม'))),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center),
              )
            else if (list == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
                child: Text(
                  tr('ยังไม่มีบุ๊กมาร์ก — เก็บลิงก์ที่ทีมใช้บ่อยไว้ตรงนี้'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final b in list)
                      ListTile(
                        key: ValueKey('camp-bm-${b['id']}'),
                        leading: CircleAvatar(
                          backgroundColor: cs.primaryContainer,
                          child: Icon(NxI.link, size: 18, color: cs.onPrimaryContainer),
                        ),
                        title: Text('${b['title'] ?? b['url']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${b['url'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () => nxLaunch(context, Uri.parse('${b['url']}')),
                        trailing: IconButton(tooltip: tr('ลบ'), icon: const Icon(NxI.trash, size: 18), onPressed: () => _remove(b)),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
