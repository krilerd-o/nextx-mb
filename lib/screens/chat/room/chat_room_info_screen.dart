import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_config.dart';
import '../../../core/chat_format.dart';
import '../../../core/chat_rules.dart';
import '../../../core/i18n.dart';
import '../../../core/nx_page_route.dart';
import '../../../services/api_client.dart';
import '../../../widgets/nx_skeleton.dart';
import '../../../widgets/nx_app_header.dart';
import '../../../widgets/nx_attachments.dart' show openNxImageViewer;
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_media.dart';
import '../chat_sheets.dart';
import 'chat_attachments.dart';
import 'chat_canvas_screen.dart';
import 'chat_message_bubble.dart';

/// What the room screen should do after details close.
class ChatInfoResult {
  const ChatInfoResult({this.jumpTo, this.left = false});

  /// Message to scroll to (a pin was tapped).
  final String? jumpTo;

  /// I left the channel — close the room too.
  final bool left;
}

/// Channel details as tabs: About · Members · Pins · Files · Bookmarks · Integrations · Settings.
/// DMs show Pins · Files · Settings. Pops a [ChatInfoResult] when the room should react.
class ChatRoomInfoScreen extends StatefulWidget {
  const ChatRoomInfoScreen({super.key, required this.room, this.onChanged, this.initialTab});
  final Map<String, dynamic> room;
  final void Function(Map<String, dynamic> room)? onChanged;
  final String? initialTab;

  @override
  State<ChatRoomInfoScreen> createState() => _ChatRoomInfoScreenState();
}

class _ChatRoomInfoScreenState extends State<ChatRoomInfoScreen> {
  late Map<String, dynamic> _room = {...widget.room};
  late Future<List<Map<String, dynamic>>> _members = _api.getChatRoomMembers(_id);
  late final Future<List<Map<String, dynamic>>> _files = _api.getChatRoomFiles(_id).catchError((Object _) => <Map<String, dynamic>>[]);
  late final Future<List<Map<String, dynamic>>> _pins = _api.getChatPins(_id).catchError((Object _) => <Map<String, dynamic>>[]);
  late Future<List<Map<String, dynamic>>> _bookmarks = _api.getChatBookmarks(_id).catchError((Object _) => <Map<String, dynamic>>[]);
  var _mediaOnly = true;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _id => '${widget.room['id']}';
  String? get _me => context.read<AppConfig>().session.userId;
  bool get _direct => chatRoomIsDirect(_room);
  bool get _admin => _room['my_role'] == 'admin' || '${_room['created_by']}' == _me;
  bool get _general => _room['is_general'] == true || _room['is_general'] == 1;

  List<(String, String)> get _tabs => _direct
      ? const [('pins', 'ปักหมุด'), ('files', 'ไฟล์'), ('settings', 'ตั้งค่า')]
      : const [
          ('about', 'เกี่ยวกับ'),
          ('members', 'สมาชิก'),
          ('pins', 'ปักหมุด'),
          ('files', 'ไฟล์'),
          ('bookmarks', 'บุ๊กมาร์ก'),
          ('integrations', 'การเชื่อมต่อ'),
          ('settings', 'ตั้งค่า'),
        ];

  void _snack(String t) => chatSnack(context, t);

  void _set(Map<String, dynamic> patch) {
    setState(() => _room = {..._room, ...patch});
    widget.onChanged?.call(_room);
  }

  Future<void> _toggle(String key) async {
    final next = !(_room[key] == true);
    try {
      if (key == 'muted') {
        await _api.setChatRoomPrefs(_id, muted: next);
      } else {
        await _api.setChatRoomStarred(_id, next);
      }
      _set({key: next});
      _snack(key == 'muted' ? (next ? 'ปิดเสียงแจ้งเตือนแล้ว (ยกเว้นเมื่อมีคน @ถึงคุณ)' : 'เปิดเสียงแจ้งเตือนแล้ว') : (next ? 'ติดดาวแล้ว' : 'เลิกติดดาวแล้ว'));
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _notifyLevel() async {
    final level = await showChatNotifyLevelSheet(context, '${_room['notify_level'] ?? 'all'}');
    if (level == null) return;
    try {
      await _api.setChatRoomPrefs(_id, notifyLevel: level);
      _set({'notify_level': level});
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _editField(String key, String label, {int lines = 1}) async {
    final c = TextEditingController(text: '${_room[key] ?? ''}');
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('แก้ไข$label')),
        content: TextField(key: ValueKey('chat-info-edit-$key'), controller: c, autofocus: true, minLines: lines, maxLines: lines == 1 ? 1 : 6),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('chat-info-edit-save'), onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(tr('บันทึก'))),
        ],
      ),
    );
    if (text == null || (key == 'name' && text.isEmpty)) return;
    try {
      final out = await _api.updateChatRoom(_id, name: key == 'name' ? text : null, topic: key == 'topic' ? text : null, description: key == 'description' ? text : null);
      _set({key: text, ...out});
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _addMember(List<Map<String, dynamic>> current) async {
    final picked = await showChatUserPicker(context, multi: true, exclude: current.map((m) => '${m['user_id']}').toSet(), title: 'เพิ่มสมาชิก');
    if (picked.isEmpty) return;
    try {
      for (final u in picked) {
        await _api.addChatRoomMember(_id, '${u['id']}');
      }
      setState(() => _members = _api.getChatRoomMembers(_id));
      _snack('เพิ่มสมาชิกแล้ว');
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _memberMenu(Map<String, dynamic> m) async {
    final uid = '${m['user_id']}';
    final isAdmin = m['role'] == 'admin' || m['role'] == 'owner';
    final pick = await showChatSheet<String>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
          ChatSheetTitle(chatSenderName(m)),
          ChatSheetTile(
            key: const ValueKey('chat-member-role'),
            icon: NxI.shieldCheck,
            label: isAdmin ? 'ยกเลิกสิทธิ์ผู้ดูแล' : 'ตั้งเป็นผู้ดูแลห้อง',
            onTap: () => Navigator.pop(ctx, 'role'),
          ),
          ChatSheetTile(
            key: const ValueKey('chat-member-remove'),
            icon: NxI.userCircle,
            label: 'นำออกจากแชนแนล',
            color: Theme.of(ctx).colorScheme.error,
            onTap: () => Navigator.pop(ctx, 'remove'),
          ),
        ]));
    if (pick == null) return;
    try {
      if (pick == 'role') {
        await _api.setChatMemberRole(_id, uid, isAdmin ? 'member' : 'admin');
      } else {
        await _api.removeChatRoomMember(_id, uid);
      }
      setState(() => _members = _api.getChatRoomMembers(_id));
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _addBookmark() async {
    final url = TextEditingController(), title = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('เพิ่มบุ๊กมาร์ก')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const ValueKey('chat-bookmark-url'), controller: url, autofocus: true, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'URL')),
          TextField(key: const ValueKey('chat-bookmark-title'), controller: title, decoration: InputDecoration(labelText: tr('ชื่อ (ไม่บังคับ)'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('chat-bookmark-save'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('เพิ่ม'))),
        ],
      ),
    );
    if (ok != true || url.text.trim().isEmpty) return;
    var link = url.text.trim();
    if (!link.startsWith('http')) link = 'https://$link';
    try {
      await _api.addChatBookmark(_id, url: link, title: title.text);
      setState(() => _bookmarks = _api.getChatBookmarks(_id));
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _archive(bool archived) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(archived ? 'เก็บแชนแนลนี้ถาวร?' : 'นำแชนแนลกลับมาใช้?')),
        content: Text(tr(archived ? 'สมาชิกยังอ่านข้อความเดิมได้ แต่จะส่งข้อความใหม่ไม่ได้' : 'สมาชิกจะส่งข้อความได้อีกครั้ง')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('chat-archive-confirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr(archived ? 'เก็บถาวร' : 'นำกลับมา'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final out = await _api.setChatRoomArchived(_id, archived: archived);
      _set({...out, 'archived_at': archived ? (out['archived_at'] ?? DateTime.now().toIso8601String()) : null});
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ออกจาก ${chatRoomTitle(_room)}?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('chat-leave-confirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ออก'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.leaveChatRoom(_id);
      if (mounted) Navigator.pop(context, const ChatInfoResult(left: true));
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  // ---- tabs ---------------------------------------------------------------

  Widget _about() {
    final theme = Theme.of(context);
    Widget field(String key, String label, IconData icon, {int lines = 1}) {
      final v = '${_room[key] ?? ''}'.trim();
      return ListTile(
        key: ValueKey('chat-info-$key'),
        minTileHeight: 56,
        leading: Icon(icon),
        title: Text(tr(label), style: theme.textTheme.labelMedium),
        subtitle: Text(v.isEmpty || v == 'null' ? tr('ยังไม่ได้ตั้ง') : v, style: theme.textTheme.bodyLarge),
        trailing: _admin ? const Icon(NxI.pencilSimple, size: 18) : null,
        onTap: _admin ? () => _editField(key, label, lines: lines) : null,
      );
    }

    return ListView(children: [
      field('name', 'ชื่อ', NxI.hash),
      field('topic', 'หัวข้อ', NxI.megaphone),
      field('description', 'คำอธิบาย', NxI.info, lines: 3),
      ListTile(
        minTileHeight: 56,
        leading: Icon(_room['visibility'] == 'public' ? NxI.globe : NxI.lock),
        title: Text(tr(_room['visibility'] == 'public' ? 'แชนแนลสาธารณะ' : 'แชนแนลส่วนตัว')),
        subtitle: Text(tr(_room['visibility'] == 'public' ? 'ทุกคนในบริษัทค้นหาและเข้าร่วมได้' : 'เฉพาะสมาชิกที่ได้รับเชิญ')),
      ),
      ListTile(
        key: const ValueKey('chat-info-canvas'),
        minTileHeight: 56,
        leading: const Icon(NxI.notePencil),
        title: Text(tr('แคนวาส')),
        subtitle: Text(tr('บันทึกที่ทุกคนในแชนแนลแก้ไขได้')),
        trailing: const Icon(NxI.caretRight),
        onTap: () => nxPush<void>(context, ChatCanvasScreen(roomId: _id, roomName: chatRoomTitle(_room))),
      ),
    ]);
  }

  Widget _membersTab() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _members,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const NxSkeletonRows(key: ValueKey('room-members-skeleton'), count: 6, style: NxSkelRowStyle.flat, leadingSize: 40, trailing: NxSkelTrailing.none);
        }
        final cs = Theme.of(context).colorScheme;
        final list = snap.data!;
        return ListView(children: [
          if (!_general)
            ListTile(
              key: const ValueKey('chat-info-add-member'),
              minTileHeight: 56,
              leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(NxI.userPlus, color: cs.onPrimaryContainer)),
              title: Text(tr('เพิ่มสมาชิก')),
              onTap: () => _addMember(list),
            ),
          for (final m in list)
            ListTile(
              key: ValueKey('chat-member-${m['user_id']}'),
              leading: NxAvatar(label: chatSenderName(m), size: 36),
              title: Text(chatSenderName(m)),
              subtitle: (m['role']?.toString() ?? '') == 'admin' || (m['role']?.toString() ?? '') == 'owner' ? Text(tr('ผู้ดูแลห้อง')) : null,
              trailing: _admin && '${m['user_id']}' != _me && !_general ? const Icon(NxI.dotsThreeVertical) : null,
              onTap: _admin && '${m['user_id']}' != _me && !_general ? () => _memberMenu(m) : null,
            ),
        ]);
      },
    );
  }

  Widget _pinsTab() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _pins,
      builder: (context, snap) {
        if (!snap.hasData) return const NxSkeletonRows(count: 4, style: NxSkelRowStyle.flat, leading: NxSkelLeading.icon, leadingSize: 36, trailing: NxSkelTrailing.none);
        final list = snap.data!;
        if (list.isEmpty) return const ChatEmptyState(icon: NxI.pushPin, title: 'ยังไม่มีข้อความที่ปักหมุด', body: 'กดค้างที่ข้อความแล้วเลือก "ปักหมุด"');
        return ListView(children: [
          for (final p in list)
            ListTile(
              key: ValueKey('chat-info-pin-${p['message_id']}'),
              minTileHeight: 56,
              leading: const Icon(NxI.pushPin),
              title: Text(chatPlainText(asStringKeyedMap(p['message'])?['body']?.toString()), maxLines: 3, overflow: TextOverflow.ellipsis),
              subtitle: Text(chatSenderName(asStringKeyedMap(p['message']) ?? const {})),
              onTap: () => Navigator.pop(context, ChatInfoResult(jumpTo: p['message_id']?.toString())),
            ),
        ]);
      },
    );
  }

  Widget _filesTab() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _files,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const SingleChildScrollView(
            physics: NeverScrollableScrollPhysics(),
            padding: EdgeInsets.all(4),
            child: NxSkeletonGrid(key: ValueKey('room-media-skeleton'), cols: 3, count: 12, square: true, gap: 4, radius: 4),
          );
        }
        String kind(Map<String, dynamic> f) => chatAttachmentKind(f['mime_type']?.toString(), f['file_name']?.toString());
        final media = snap.data!.where((f) => kind(f) == 'image' || kind(f) == 'video').toList();
        final docs = snap.data!.where((f) => kind(f) == 'file' || kind(f) == 'audio').toList();
        final toggle = Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, icon: const Icon(NxI.images, size: 18), label: Text(tr('รูปและวิดีโอ'))),
              ButtonSegment(value: false, icon: const Icon(NxI.file, size: 18), label: Text(tr('ไฟล์'))),
            ],
            selected: {_mediaOnly},
            onSelectionChanged: (v) => setState(() => _mediaOnly = v.first),
          ),
        );
        if (_mediaOnly) {
          if (media.isEmpty) return Column(children: [toggle, Expanded(child: Center(child: Text(tr('ยังไม่มีรูปหรือวิดีโอ'))))]);
          final images = media.where((f) => kind(f) == 'image').toList();
          final urls = [for (final f in images) _api.chatFileUrl(f['file_path']?.toString())];
          return Column(children: [
            toggle,
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(4),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 4, crossAxisSpacing: 4),
                itemCount: media.length,
                itemBuilder: (_, i) {
                  final f = media[i];
                  final video = kind(f) == 'video';
                  final url = _api.chatFileUrl(f['file_path']?.toString());
                  return GestureDetector(
                    onTap: () => video ? openNxVideoPlayer(context, url, name: f['file_name']?.toString()) : openNxImageViewer(context, urls, images.indexOf(f)),
                    child: video
                        ? Container(color: Colors.black87, child: const Center(child: Icon(NxI.play, color: Colors.white)))
                        : ChatNetworkImage(urls: _api.chatFileUrls(f['file_path']?.toString())),
                  );
                },
              ),
            ),
          ]);
        }
        return Column(children: [
          toggle,
          Expanded(
            child: docs.isEmpty
                ? Center(child: Text(tr('ยังไม่มีไฟล์')))
                : ListView(padding: const EdgeInsets.all(12), children: [
                    for (final f in docs)
                      Padding(padding: const EdgeInsets.only(bottom: 8), child: Align(alignment: Alignment.centerLeft, child: ChatFileCard(attachment: f, mine: false))),
                  ]),
          ),
        ]);
      },
    );
  }

  Widget _bookmarksTab() {
    final cs = Theme.of(context).colorScheme;
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _bookmarks,
      builder: (context, snap) {
        if (!snap.hasData) return const NxSkeletonRows(count: 4, style: NxSkelRowStyle.flat, leading: NxSkelLeading.icon, leadingSize: 36, trailing: NxSkelTrailing.none);
        final list = snap.data!;
        return ListView(children: [
          ListTile(
            key: const ValueKey('chat-bookmark-add'),
            minTileHeight: 56,
            leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(NxI.plus, color: cs.onPrimaryContainer)),
            title: Text(tr('เพิ่มบุ๊กมาร์ก')),
            subtitle: Text(tr('ลิงก์ที่ใช้บ่อยของแชนแนลนี้')),
            onTap: _addBookmark,
          ),
          for (final b in list)
            ListTile(
              key: ValueKey('chat-bookmark-${b['id']}'),
              leading: const Icon(NxI.link),
              title: Text('${b['title'] ?? b['url']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${b['url'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                final uri = Uri.tryParse('${b['url']}');
                if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
              },
              trailing: IconButton(
                tooltip: tr('ลบ'),
                icon: const Icon(NxI.trash, size: 20),
                onPressed: () async {
                  try {
                    await _api.deleteChatBookmark(_id, '${b['id']}');
                    setState(() => _bookmarks = _api.getChatBookmarks(_id));
                  } catch (e) {
                    _snack(formatApiError(e));
                  }
                },
              ),
            ),
        ]);
      },
    );
  }

  Widget _integrationsTab() {
    final cs = Theme.of(context).colorScheme;
    final slack = '${_room['slack_channel_id'] ?? ''}';
    final linked = slack.isNotEmpty && slack != 'null';
    return ListView(children: [
      ListTile(
        key: const ValueKey('chat-info-slack'),
        minTileHeight: 64,
        leading: CircleAvatar(backgroundColor: linked ? const Color(0xFF16A34A).withValues(alpha: 0.15) : cs.surfaceContainerHighest, child: Icon(NxI.arrowsLeftRight, color: linked ? const Color(0xFF16A34A) : cs.onSurfaceVariant)),
        title: const Text('Slack'),
        subtitle: Text(tr(linked ? 'ซิงก์ข้อความกับ Slack อยู่ ($slack)' : 'ไม่ได้เชื่อมกับ Slack — ตั้งค่าได้บนเว็บ')),
      ),
    ]);
  }

  Widget _settingsTab() {
    final cs = Theme.of(context).colorScheme;
    final archived = chatRoomArchived(_room);
    final level = '${_room['notify_level'] ?? 'all'}';
    return ListView(children: [
      ListTile(
        key: const ValueKey('chat-info-notify'),
        minTileHeight: 56,
        leading: const Icon(NxI.bellRinging),
        title: Text(tr('การแจ้งเตือน')),
        subtitle: Text(tr(chatNotifyLevels.firstWhere((l) => l.key == level, orElse: () => chatNotifyLevels.first).label)),
        trailing: const Icon(NxI.caretRight),
        onTap: _notifyLevel,
      ),
      SwitchListTile(
        key: const ValueKey('chat-info-mute'),
        secondary: const Icon(NxI.bellSlash),
        title: Text(tr('ปิดเสียง')),
        value: _room['muted'] == true,
        onChanged: (_) => _toggle('muted'),
      ),
      SwitchListTile(
        key: const ValueKey('chat-info-star'),
        secondary: const Icon(NxI.star),
        title: Text(tr('ติดดาว')),
        value: _room['starred'] == true,
        onChanged: (_) => _toggle('starred'),
      ),
      if (!_direct && !_general && _admin)
        ListTile(
          key: const ValueKey('chat-info-archive'),
          minTileHeight: 56,
          leading: Icon(archived ? NxI.archiveRestore : NxI.archive),
          title: Text(tr(archived ? 'นำแชนแนลกลับมาใช้' : 'เก็บแชนแนลถาวร')),
          onTap: () => _archive(!archived),
        ),
      if (!_direct && !_general)
        ListTile(
          key: const ValueKey('chat-info-leave'),
          minTileHeight: 56,
          leading: Icon(NxI.signOut, color: cs.error),
          title: Text(tr('ออกจากแชนแนล'), style: TextStyle(color: cs.error)),
          onTap: _leave,
        ),
    ]);
  }

  Widget _tabBody(String key) => switch (key) {
        'about' => _about(),
        'members' => _membersTab(),
        'pins' => _pinsTab(),
        'files' => _filesTab(),
        'bookmarks' => _bookmarksTab(),
        'integrations' => _integrationsTab(),
        _ => _settingsTab(),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tabs = _tabs;
    final start = widget.initialTab == null ? 0 : tabs.indexWhere((t) => t.$1 == widget.initialTab).clamp(0, tabs.length - 1);
    final topic = '${_room['topic'] ?? _room['description'] ?? ''}'.trim();
    return DefaultTabController(
      length: tabs.length,
      initialIndex: start,
      child: Scaffold(
        appBar: NxAppHeader(title: tr(_direct ? 'ข้อมูลแชท' : 'ข้อมูลแชนแนล')),
        // Tablets: a readable column instead of rows stretched across the screen.
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: NestedScrollView(
          headerSliverBuilder: (_, _) => [
            SliverToBoxAdapter(
              child: Column(children: [
                const SizedBox(height: 12),
                ChatRoomAvatar(room: _room, size: 68),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(chatRoomTitle(_room), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700), textAlign: TextAlign.center),
                ),
                if (topic.isNotEmpty && topic != 'null')
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                    child: Text(topic, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant)),
                  ),
                const SizedBox(height: 10),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  _RoundAction(
                    key: const ValueKey('room-info-mute'),
                    icon: _room['muted'] == true ? NxI.bellSlash : NxI.bell,
                    label: _room['muted'] == true ? 'เปิดเสียง' : 'ปิดเสียง',
                    onTap: () => _toggle('muted'),
                  ),
                  const SizedBox(width: 18),
                  _RoundAction(
                    key: const ValueKey('room-info-star'),
                    icon: _room['starred'] == true ? NxI.starFill : NxI.star,
                    label: _room['starred'] == true ? 'เลิกติดดาว' : 'ติดดาว',
                    onTap: () => _toggle('starred'),
                  ),
                  if (!_direct) ...[
                    const SizedBox(width: 18),
                    _RoundAction(
                      key: const ValueKey('room-info-canvas'),
                      icon: NxI.notePencil,
                      label: 'แคนวาส',
                      onTap: () => nxPush<void>(context, ChatCanvasScreen(roomId: _id, roomName: chatRoomTitle(_room))),
                    ),
                  ],
                ]),
                const SizedBox(height: 8),
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 16),
                  tabs: [for (final t in tabs) Tab(key: ValueKey('chat-info-tab-${t.$1}'), text: tr(t.$2))],
                ),
              ]),
            ),
          ],
          body: TabBarView(children: [for (final t in tabs) _tabBody(t.$1)]),
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({super.key, required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(children: [
          // A card-coloured circle with a hairline (light: white on the page; dark: the raised variant).
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark ? cs.surfaceContainerHighest : cs.surface,
              shape: BoxShape.circle,
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Icon(icon, color: cs.onSurface),
          ),
          const SizedBox(height: 4),
          Text(tr(label), style: Theme.of(context).textTheme.labelMedium),
        ]),
      ),
    );
  }
}
