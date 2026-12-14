import 'package:flutter/material.dart';
import '../../../widgets/nx_cached_future.dart' show NxErrorRetry;
import 'package:provider/provider.dart';

import '../../../core/app_config.dart';
import '../../../core/chat_format.dart';
import '../../../core/i18n.dart';
import '../../../services/api_client.dart';
import '../../../widgets/nx_skeleton.dart';
import '../../../widgets/nx_app_header.dart';
import '../../../widgets/nx_attachments.dart' show openNxImageViewer;
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_media.dart';
import '../../../core/nx_page_route.dart';
import '../../../services/chat_presence.dart';
import '../chat_search_screen.dart';
import '../home/chat_create.dart';
import '../home/chat_list_widgets.dart';
import 'chat_notify_level.dart';
import '../../camp/camp_clear_sheet.dart';
import 'chat_room_manage.dart';
import 'chat_attachments.dart';
import 'chat_message_bubble.dart';

/// Room details: members (add / remove / admin), photos & videos, files,
/// pins, mute / star / search / leave, edit name & emoji (admins).
/// Pops `'left'` after leaving the room.
class ChatRoomInfoScreen extends StatefulWidget {
  const ChatRoomInfoScreen({super.key, required this.room, this.onChanged, this.onOpenDm, this.onJumpTo, this.onOpenRoom, this.initialTab = 0});
  final Map<String, dynamic> room;

  /// 0 members · 1 media · 2 files · 3 pins.
  final int initialTab;
  final void Function(Map<String, dynamic> room)? onChanged;

  /// Open a DM room (from a member). Default: pops back with the room.
  final void Function(Map<String, dynamic> room)? onOpenDm;

  /// Jump to a pinned message in the conversation.
  final void Function(String messageId)? onJumpTo;

  /// How the in-room search opens a hit (Camp has its own channel screen).
  final void Function(BuildContext context, Map<String, dynamic> room, String? focusMessageId)? onOpenRoom;

  @override
  State<ChatRoomInfoScreen> createState() => _ChatRoomInfoScreenState();
}

class _ChatRoomInfoScreenState extends State<ChatRoomInfoScreen> {
  late Map<String, dynamic> _room = {...widget.room};
  late Future<List<Map<String, dynamic>>> _members = _api.getChatRoomMembers(_id);
  late Future<List<Map<String, dynamic>>> _files = _api.getChatRoomFiles(_id);
  late final Future<List<Map<String, dynamic>>> _pins = _api.getChatPins(_id);
  String? _myRole;
  bool _canManage = false;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _id => '${widget.room['id']}';
  String? get _me => context.read<AppConfig>().session.userId;
  bool get _v3 => context.read<AppConfig>().serverInfo?.has('chat_v3') ?? false;
  bool get _isGeneral => _room['is_general'] == true || _room['is_general'] == 1;
  bool get _admin => _myRole == 'admin' || _myRole == 'owner' || _canManage;

  @override
  void initState() {
    super.initState();
    if (!chatRoomIsDm(_room)) {
      // Topic / visibility / archive / board + whether I may manage (business admins too).
      _api
          .getChatRoomDetail(_id)
          .then((r) {
            if (!mounted || r.isEmpty) return;
            setState(() {
              _canManage = r['can_manage'] == true;
              for (final k in const ['topic', 'visibility', 'archived_at', 'linked_board_id', 'linked_board_code', 'description']) {
                if (r.containsKey(k)) _room[k] = r[k];
              }
            });
          })
          .catchError((Object _) {});
    }
    _members
        .then((list) {
          final mine = list.where((m) => '${m['user_id']}' == _me).firstOrNull;
          if (mounted) setState(() => _myRole = mine?['role']?.toString());
        })
        .catchError((Object _) {});
  }

  void _reloadMembers() {
    setState(() {
      _members = _api.getChatRoomMembers(_id);
    });
    _members
        .then((list) {
          final mine = list.where((m) => '${m['user_id']}' == _me).firstOrNull;
          if (mounted) setState(() => _myRole = mine?['role']?.toString());
        })
        .catchError((Object _) {});
  }

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ออกจาก "${chatRoomTitle(_room)}"?')),
        content: Text(tr('จะไม่ได้รับข้อความจากห้องนี้อีก จนกว่าจะมีคนเชิญกลับเข้ามา')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('room-info-leave-confirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ออกจากห้อง'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _api.leaveChatRoom(_id);
      if (!mounted) return;
      _snack('ออกจากห้องแล้ว');
      Navigator.of(context).pop('left');
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _edit() async {
    final name = TextEditingController(text: '${_room['name'] ?? chatRoomTitle(_room)}');
    final desc = TextEditingController(text: '${_room['description'] ?? ''}');
    final emoji = TextEditingController(text: '${_room['icon_emoji'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('แก้ไขห้อง')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('room-edit-name'),
                controller: name,
                decoration: InputDecoration(labelText: tr('ชื่อห้อง')),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: desc,
                maxLines: 3,
                minLines: 1,
                decoration: InputDecoration(labelText: tr('คำอธิบาย')),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: emoji,
                decoration: InputDecoration(labelText: tr('ไอคอน (อีโมจิ)'), hintText: '🚀'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('room-edit-save'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('บันทึก'))),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty || !mounted) return;
    try {
      final patch = {'name': name.text.trim(), 'description': desc.text.trim(), 'icon_emoji': emoji.text.trim().isEmpty ? null : emoji.text.trim()};
      final updated = await _api.updateChatRoom(_id, patch);
      setState(() => _room = {..._room, ...patch, ...updated, 'display_name': patch['name']});
      widget.onChanged?.call(_room);
      _snack('บันทึกแล้ว');
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _memberMenu(Map<String, dynamic> m) async {
    final uid = '${m['user_id']}';
    if (uid == _me) return;
    final isAdmin = m['role'] == 'admin' || m['role'] == 'owner';
    final canManage = _admin && !chatRoomIsDm(_room) && !_isGeneral;
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: NxAvatar(label: chatSenderName(m), size: 40),
              title: Text(chatSenderName(m), style: Theme.of(ctx).textTheme.titleMedium),
              subtitle: Text('${m['email1'] ?? ''}'),
            ),
            const Divider(height: 1),
            ListTile(key: const ValueKey('member-dm'), leading: const Icon(NxI.chatCircle), title: Text(tr('ส่งข้อความส่วนตัว')), onTap: () => Navigator.pop(ctx, 'dm')),
            if (canManage)
              ListTile(
                key: const ValueKey('member-role'),
                leading: Icon(isAdmin ? NxI.user : NxI.shieldCheck),
                title: Text(tr(isAdmin ? 'ยกเลิกผู้ดูแลห้อง' : 'ตั้งเป็นผู้ดูแลห้อง')),
                onTap: () => Navigator.pop(ctx, 'role'),
              ),
            if (canManage && _v3)
              ListTile(
                key: const ValueKey('member-remove'),
                leading: Icon(NxI.signOut, color: Theme.of(ctx).colorScheme.error),
                title: Text(tr('นำออกจากห้อง'), style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                onTap: () => Navigator.pop(ctx, 'remove'),
              ),
          ],
        ),
      ),
    );
    if (pick == null || !mounted) return;
    try {
      switch (pick) {
        case 'dm':
          final room = await ChatCreate.dmWith(context, {'id': m['user_id'], 'first_name': m['first_name'], 'last_name': m['last_name'], 'email1': m['email1']});
          if (room == null || !mounted) return;
          if (widget.onOpenDm != null) {
            widget.onOpenDm!(room);
          } else {
            Navigator.of(context).pop(room);
          }
        case 'role':
          await _api.setChatMemberRole(_id, uid, admin: !isAdmin);
          _reloadMembers();
          _snack(isAdmin ? 'ยกเลิกผู้ดูแลแล้ว' : 'ตั้งเป็นผู้ดูแลแล้ว');
        case 'remove':
          await _api.removeChatRoomMember(_id, uid);
          _reloadMembers();
          _snack('นำออกจากห้องแล้ว');
      }
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(t))));

  Future<void> _toggle(String key) async {
    final next = !(_room[key] == true);
    try {
      if (key == 'muted') {
        await _api.setChatRoomMuted(_id, next);
      } else {
        await _api.setChatRoomStarred(_id, next);
      }
      setState(() => _room = {..._room, key: next});
      widget.onChanged?.call(_room);
      _snack(key == 'muted' ? (next ? 'ปิดเสียงแจ้งเตือนแล้ว (ยกเว้นเมื่อมีคน @ถึงคุณ)' : 'เปิดเสียงแจ้งเตือนแล้ว') : (next ? 'ติดดาวแล้ว' : 'เลิกติดดาวแล้ว'));
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _notifyLevel() async {
    final level = await showChatNotifyLevelSheet(context, chatNotifyLevelOf(_room));
    if (level == null || !mounted) return;
    try {
      await _api.setChatRoomPrefs(_id, notifyLevel: level);
      if (!mounted) return;
      setState(() => _room = {..._room, 'notify_level': level});
      widget.onChanged?.call(_room);
      _snack('ตั้งค่าการแจ้งเตือนแล้ว');
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _addMember(List<Map<String, dynamic>> current) async {
    final n = await showChatBulkAddSheet(context, roomId: _id, inRoom: current.map((m) => '${m['user_id']}').toSet());
    if (n == null || !mounted) return;
    _reloadMembers();
    _snack(n > 0 ? 'เพิ่ม $n คนเข้าห้องแล้ว' : 'ทุกคนอยู่ในห้องแล้ว');
  }

  Future<void> _manage() async {
    final r = await showChatRoomManageSheet(
      context,
      room: _room,
      canManage: _admin,
      onChanged: (room) {
        if (!mounted) return;
        setState(() => _room = {...room});
        widget.onChanged?.call(_room);
      },
      onOpenRoom: (made) => Navigator.of(context).pop(made),
    );
    if (r == ChatRoomManageResult.deleted && mounted) Navigator.of(context).pop('left');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dm = chatRoomIsDm(_room);
    final canLeave = _v3 && !dm && !_isGeneral;
    return DefaultTabController(
      length: 4,
      initialIndex: widget.initialTab.clamp(0, 3),
      child: Scaffold(
        appBar: NxAppHeader(
          title: tr(dm ? 'ข้อมูลแชท' : 'ข้อมูลห้อง'),
          actions: [
            if (_admin && !dm) IconButton(key: const ValueKey('room-info-edit'), tooltip: tr('แก้ไขห้อง'), icon: const Icon(NxI.pencilSimple), onPressed: _edit),
            if (!dm && _v3) IconButton(key: const ValueKey('room-info-manage'), tooltip: tr('จัดการห้อง'), icon: const Icon(NxI.dotsThreeVertical), onPressed: _manage),
          ],
        ),
        body: NestedScrollView(
          headerSliverBuilder: (_, _) => [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  const SizedBox(height: 16),
                  ChatRoomAvatar(room: _room, size: 76),
                  const SizedBox(height: 10),
                  Text(
                    chatRoomTitle(_room),
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                    textAlign: TextAlign.center,
                  ),
                  if (_room['archived_at'] != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Chip(key: const ValueKey('room-info-archived'), avatar: const Icon(NxI.archive, size: 16), label: Text(tr('เก็บถาวรแล้ว')), visualDensity: VisualDensity.compact),
                    ),
                  if ((_room['topic']?.toString() ?? '').trim().isNotEmpty)
                    Padding(
                      key: const ValueKey('room-info-topic'),
                      padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '${tr('หัวข้อ')}: ',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            TextSpan(text: _room['topic'].toString().trim()),
                          ],
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  if ((_room['description']?.toString() ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                      child: Text(
                        _room['description'].toString(),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ),
                  const SizedBox(height: 12),
                  // Wraps on narrow phones (up to 5 actions).
                  Wrap(
                    alignment: WrapAlignment.center,
                    children: [
                      _RoundAction(
                        key: const ValueKey('room-info-mute'),
                        icon: _room['muted'] == true ? NxI.bellSlash : NxI.bell,
                        label: _room['muted'] == true ? 'เปิดเสียง' : 'ปิดเสียง',
                        onTap: () => _toggle('muted'),
                      ),
                      const SizedBox(width: 8),
                      _RoundAction(
                        key: const ValueKey('room-info-notify'),
                        icon: switch (chatNotifyLevelOf(_room)) {
                          'mentions' => NxI.at,
                          'none' => NxI.bellSlash,
                          _ => NxI.bellRinging,
                        },
                        label: 'แจ้งเตือน',
                        onTap: _notifyLevel,
                      ),
                      const SizedBox(width: 8),
                      _RoundAction(
                        key: const ValueKey('room-info-star'),
                        icon: _room['starred'] == true ? NxI.starFill : NxI.star,
                        label: _room['starred'] == true ? 'เลิกติดดาว' : 'ติดดาว',
                        onTap: () => _toggle('starred'),
                      ),
                      const SizedBox(width: 8),
                      _RoundAction(
                        key: const ValueKey('room-info-search'),
                        icon: NxI.magnifyingGlass,
                        label: 'ค้นหา',
                        onTap: () => nxPush<void>(context, ChatSearchScreen(rooms: [_room], roomId: _id, onOpenRoom: widget.onOpenRoom)),
                      ),
                      const SizedBox(width: 8),
                      _RoundAction(
                        key: const ValueKey('room-info-clear'),
                        icon: NxI.eraser,
                        label: 'ล้างแชท',
                        danger: true,
                        onTap: () async {
                          if (await showCampClearSheet(context, _room) && context.mounted) Navigator.of(context).maybePop();
                        },
                      ),
                      if (canLeave) ...[const SizedBox(width: 8), _RoundAction(key: const ValueKey('room-info-leave'), icon: NxI.signOut, label: 'ออกจากห้อง', danger: true, onTap: _leave)],
                    ],
                  ),
                  const SizedBox(height: 8),
                  TabBar(
                    isScrollable: true,
                    tabAlignment: TabAlignment.center,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 20),
                    tabs: [
                      Tab(text: tr('สมาชิก')),
                      Tab(text: tr('รูปและวิดีโอ')),
                      Tab(text: tr('ไฟล์')),
                      Tab(text: tr('ปักหมุด')),
                    ],
                  ),
                ],
              ),
            ),
          ],
          body: TabBarView(
            children: [
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _members,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return NxErrorRetry(
                      key: const ValueKey('room-members-error'),
                      error: snap.error!,
                      onRetry: () => setState(() {
                        _members = _api.getChatRoomMembers(_id);
                      }),
                    );
                  }
                  if (!snap.hasData) {
                    return const NxSkeletonRows(key: ValueKey('room-members-skeleton'), count: 6, style: NxSkelRowStyle.flat, leadingSize: 40, trailing: NxSkelTrailing.none);
                  }
                  final list = snap.data!;
                  return ListView(
                    children: [
                      if (!dm && _room['is_general'] != true)
                        ListTile(
                          leading: CircleAvatar(
                            backgroundColor: cs.primaryContainer,
                            child: Icon(NxI.userPlus, color: cs.onPrimaryContainer),
                          ),
                          title: Text(tr('เพิ่มสมาชิก')),
                          onTap: () async {
                            await _addMember(list);
                          },
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: Text(tr('${list.length} สมาชิก'), style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
                      ),
                      for (final m in list)
                        ListenableBuilder(
                          listenable: ChatPresence.instance,
                          builder: (context, _) {
                            final uid = '${m['user_id']}';
                            final admin = (m['role']?.toString() ?? '') == 'admin' || (m['role']?.toString() ?? '') == 'owner';
                            final online = ChatPresence.instance.isOnline(uid);
                            final status = ChatPresence.instance.label(uid);
                            return ListTile(
                              key: ValueKey('room-member-$uid'),
                              leading: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  NxAvatar(label: chatSenderName(m), size: 38),
                                  if (online)
                                    Positioned(
                                      right: 0,
                                      bottom: 0,
                                      child: Container(
                                        width: 11,
                                        height: 11,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF22C55E),
                                          shape: BoxShape.circle,
                                          border: Border.all(color: cs.surface, width: 2),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              title: Text('${chatSenderName(m)}${uid == _me ? ' ${tr('(คุณ)')}' : ''}'),
                              subtitle: status == null ? null : Text(status, maxLines: 1, overflow: TextOverflow.ellipsis),
                              trailing: admin
                                  ? Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(8)),
                                      child: Text(
                                        tr('ผู้ดูแล'),
                                        style: TextStyle(color: cs.onPrimaryContainer, fontSize: 11, fontWeight: FontWeight.w600),
                                      ),
                                    )
                                  : null,
                              onTap: uid == _me ? null : () => _memberMenu(m),
                            );
                          },
                        ),
                    ],
                  );
                },
              ),
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _files,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return NxErrorRetry(
                      error: snap.error!,
                      onRetry: () => setState(() {
                        _files = _api.getChatRoomFiles(_id);
                      }),
                    );
                  }
                  if (!snap.hasData) {
                    return const SingleChildScrollView(
                      physics: NeverScrollableScrollPhysics(),
                      padding: EdgeInsets.all(4),
                      child: NxSkeletonGrid(key: ValueKey('room-media-skeleton'), cols: 3, count: 12, square: true, gap: 4, radius: 4),
                    );
                  }
                  final media = snap.data!.where((f) {
                    final k = chatAttachmentKind(f['mime_type']?.toString(), f['file_name']?.toString());
                    return k == 'image' || k == 'video';
                  }).toList();
                  if (media.isEmpty) return Center(child: Text(tr('ยังไม่มีรูปหรือวิดีโอ')));
                  final images = media.where((f) => chatAttachmentKind(f['mime_type']?.toString(), f['file_name']?.toString()) == 'image').toList();
                  final urls = [for (final f in images) _api.chatFileUrl(f['file_path']?.toString())];
                  return GridView.builder(
                    padding: const EdgeInsets.all(4),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 4, crossAxisSpacing: 4),
                    itemCount: media.length,
                    itemBuilder: (_, i) {
                      final f = media[i];
                      final video = chatAttachmentKind(f['mime_type']?.toString(), f['file_name']?.toString()) == 'video';
                      final url = _api.chatFileUrl(f['file_path']?.toString());
                      return GestureDetector(
                        onTap: () => video ? openNxVideoPlayer(context, url, name: f['file_name']?.toString()) : openNxImageViewer(context, urls, images.indexOf(f)),
                        child: video
                            ? Container(
                                color: Colors.black87,
                                child: const Center(child: Icon(NxI.play, color: Colors.white)),
                              )
                            : ChatNetworkImage(urls: _api.chatFileUrls(f['file_path']?.toString())),
                      );
                    },
                  );
                },
              ),
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _files,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return NxErrorRetry(
                      error: snap.error!,
                      onRetry: () => setState(() {
                        _files = _api.getChatRoomFiles(_id);
                      }),
                    );
                  }
                  if (!snap.hasData) {
                    return const NxSkeletonRows(
                      key: ValueKey('room-files-skeleton'),
                      count: 6,
                      style: NxSkelRowStyle.flat,
                      leading: NxSkelLeading.icon,
                      leadingSize: 40,
                      trailing: NxSkelTrailing.none,
                    );
                  }
                  final docs = snap.data!.where((f) {
                    final k = chatAttachmentKind(f['mime_type']?.toString(), f['file_name']?.toString());
                    return k == 'file' || k == 'audio';
                  }).toList();
                  if (docs.isEmpty) return Center(child: Text(tr('ยังไม่มีไฟล์')));
                  return ListView(
                    padding: const EdgeInsets.all(12),
                    children: [
                      for (final f in docs)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ChatFileCard(attachment: f, mine: false),
                          ),
                        ),
                    ],
                  );
                },
              ),
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _pins,
                builder: (context, snap) {
                  if (snap.hasError) return Center(child: Text(tr('ยังไม่มีข้อความที่ปักหมุด')));
                  if (!snap.hasData) return const NxSkeletonRows(count: 4, style: NxSkelRowStyle.flat, leadingSize: 36, trailing: NxSkelTrailing.none);
                  final pins = snap.data!;
                  if (pins.isEmpty) return Center(child: Text(tr('ยังไม่มีข้อความที่ปักหมุด')));
                  return ListView(
                    padding: const EdgeInsets.all(8),
                    children: [
                      for (final p in pins)
                        Card(
                          child: ListTile(
                            key: ValueKey('room-pin-${p['message_id']}'),
                            leading: Icon(NxI.pushPin, color: cs.primary),
                            title: Text(chatPlainText(asStringKeyedMap(p['message'])?['body']?.toString()), maxLines: 3, overflow: TextOverflow.ellipsis),
                            subtitle: Text(chatSenderName(asStringKeyedMap(p['message']) ?? const <String, dynamic>{})),
                            onTap: widget.onJumpTo == null
                                ? null
                                : () {
                                    Navigator.of(context).pop();
                                    widget.onJumpTo!('${p['message_id']}');
                                  },
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({super.key, required this.icon, required this.label, required this.onTap, this.danger = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: 76,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Column(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: danger ? cs.errorContainer : cs.surfaceContainerHighest,
                child: Icon(icon, color: danger ? cs.onErrorContainer : cs.onSurface),
              ),
              const SizedBox(height: 4),
              Text(
                tr(label),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: danger ? cs.error : null),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
