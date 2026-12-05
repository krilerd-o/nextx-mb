import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../core/nx_launch.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_markdown.dart';
import '../chat/chat_room_screen.dart';
import '../chat/room/chat_room_info_screen.dart';
import '../comm_ai/chat_summary_sheet.dart';

/// A Camp channel / DM: the shared conversation (messages, threads, files,
/// reactions…) sent as `source_ui: camp`, with Slack-style channel tools
/// under the header: Canvas, bookmarks, files, pins, AI summary, members.
class CampChannelScreen extends StatelessWidget {
  const CampChannelScreen({super.key, required this.room, this.embedded = false, this.focusMessageId});
  final Map<String, dynamic> room;
  final bool embedded;
  final String? focusMessageId;

  @override
  Widget build(BuildContext context) => ChatRoomScreen(
    room: room,
    embedded: embedded,
    focusMessageId: focusMessageId,
    sourceUi: 'camp',
    topStrip: (context, r) => CampChannelStrip(room: r),
  );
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

/// Channel Canvas: a shared markdown page (agenda, links, decisions).
class CampCanvasScreen extends StatefulWidget {
  const CampCanvasScreen({super.key, required this.room});
  final Map<String, dynamic> room;

  @override
  State<CampCanvasScreen> createState() => _CampCanvasScreenState();
}

class _CampCanvasScreenState extends State<CampCanvasScreen> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  bool _loading = true, _editing = false, _saving = false;
  String? _error;
  Map<String, dynamic> _doc = const {};

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _id => '${widget.room['id']}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await _api.getChatCanvas(_id);
      if (!mounted) return;
      setState(() {
        _doc = d;
        _title.text = '${d['title'] ?? 'Canvas'}';
        _body.text = '${d['body'] ?? ''}';
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = formatApiError(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final d = await _api.saveChatCanvas(_id, title: _title.text.trim().isEmpty ? 'Canvas' : _title.text.trim(), body: _body.text);
      if (!mounted) return;
      setState(() {
        _doc = {..._doc, ...d, 'title': _title.text.trim(), 'body': _body.text};
        _editing = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('บันทึก Canvas แล้ว'))));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final body = '${_doc['body'] ?? ''}'.trim();
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${_doc['title'] ?? 'Canvas'}', maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(campRoomLabel(widget.room), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
        actions: [
          if (!_loading && _error == null && !_editing)
            IconButton(key: const ValueKey('camp-canvas-edit'), tooltip: tr('แก้ไข'), icon: const Icon(NxI.pencilSimple), onPressed: () => setState(() => _editing = true)),
          if (_editing)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                key: const ValueKey('camp-canvas-save'),
                onPressed: _saving ? null : _save,
                child: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('บันทึก')),
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error!),
                  TextButton(onPressed: _load, child: Text(tr('ลองใหม่'))),
                ],
              ),
            )
          : _editing
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  key: const ValueKey('camp-canvas-title'),
                  controller: _title,
                  style: theme.textTheme.titleLarge,
                  decoration: InputDecoration(hintText: tr('หัวข้อ'), border: InputBorder.none),
                ),
                TextField(
                  key: const ValueKey('camp-canvas-body'),
                  controller: _body,
                  maxLines: null,
                  minLines: 12,
                  decoration: InputDecoration(hintText: tr('เขียนบันทึก วาระ ลิงก์ หรือข้อตกลงของช่อง (รองรับ Markdown)'), border: InputBorder.none),
                ),
              ],
            )
          : body.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(NxI.notePencil, size: 44, color: cs.onSurfaceVariant),
                    const SizedBox(height: 10),
                    Text(tr('ยังไม่มี Canvas ของช่องนี้'), style: theme.textTheme.titleMedium),
                    const SizedBox(height: 6),
                    Text(
                      tr('ใช้จดวาระ ลิงก์สำคัญ และข้อตกลงร่วมกันของทีม'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(onPressed: () => setState(() => _editing = true), icon: const Icon(NxI.pencilSimple, size: 18), label: Text(tr('เริ่มเขียน'))),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [NxMarkdown(data: body, onOpenLink: (url) => nxLaunch(context, Uri.parse(url)))],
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
