import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../services/chat_presence.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_cached_future.dart' show NxErrorRetry;
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import 'camp_canvas.dart';
import 'camp_channel.dart' show campRoomLabel;

/// Rooms to catch up on, like the web's `catchUpRooms`: unread or mentioned (muted only when mentioned),
/// mentions first, then DMs, then newest. `total` counts all of them, `list` keeps the first [limit].
({int total, List<Map<String, dynamic>> list}) campCatchUpRooms(List<Map<String, dynamic>> rooms, {Map<String, int> mentionCounts = const {}, int limit = 5}) {
  int mentions(Map<String, dynamic> r) => mentionCounts['${r['id']}'] ?? (int.tryParse('${r['mention_count'] ?? ''}') ?? 0);
  final list = [
    for (final r in rooms)
      if (r['archived_at'] == null && r['archived'] != true && (r['muted'] == true ? mentions(r) > 0 : chatUnread(r) > 0 || mentions(r) > 0)) r,
  ];
  int prio(Map<String, dynamic> r) => mentions(r) > 0 ? 2 : (chatRoomIsDm(r) ? 1 : 0);
  DateTime at(Map<String, dynamic> r) => DateTime.tryParse('${r['last_message_at'] ?? ''}') ?? DateTime(2000);
  list.sort((a, b) {
    final p = prio(b).compareTo(prio(a));
    return p != 0 ? p : at(b).compareTo(at(a));
  });
  return (total: list.length, list: list.take(limit).toList());
}

/// A person's name for Camp (first + last, else email).
String campPersonName(Map<String, dynamic> p) => userDisplayName(p);

/// Team directory grouped by department (no department last), each group sorted by name.
List<({String department, List<Map<String, dynamic>> people})> campGroupByDepartment(List<Map<String, dynamic>> people) {
  final map = <String, List<Map<String, dynamic>>>{};
  for (final p in people) {
    map.putIfAbsent('${p['department'] ?? ''}'.trim(), () => []).add(p);
  }
  final keys = map.keys.toList()
    ..sort((a, b) {
      if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1;
      return a.compareTo(b);
    });
  return [
    for (final k in keys) (department: k, people: map[k]!..sort((a, b) => campPersonName(a).compareTo(campPersonName(b)))),
  ];
}

/// Every word of [q] must appear in the name, email, department or title.
bool campPersonMatches(Map<String, dynamic> p, String q) {
  final words = q.trim().toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  if (words.isEmpty) return true;
  final hay = [campPersonName(p), p['email1'], p['email'], p['department'], p['title']].where((e) => e != null).join(' ').toLowerCase();
  return words.every(hay.contains);
}

class _CardShell extends StatelessWidget {
  const _CardShell({super.key, required this.title, required this.icon, this.action, required this.child});
  final String title;
  final IconData icon;
  final Widget? action;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(16), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 2),
          child: Row(children: [
            Icon(icon, size: 18, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(tr(title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
            ?action,
          ]),
        ),
        child,
      ]),
    );
  }
}

/// "ตามให้ทัน" (web Catch up): unread conversations with a per-row mark-read and "อ่านทั้งหมดแล้ว".
class CampCatchUpCard extends StatelessWidget {
  const CampCatchUpCard({super.key, required this.rooms, this.mentionCounts = const {}, required this.onOpen, required this.onMarkRead, required this.onMarkAll, this.me});
  final List<Map<String, dynamic>> rooms;
  final Map<String, int> mentionCounts;
  final void Function(Map<String, dynamic> room) onOpen;
  final void Function(Map<String, dynamic> room) onMarkRead;
  final VoidCallback onMarkAll;
  final String? me;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = campCatchUpRooms(rooms, mentionCounts: mentionCounts);
    if (c.total == 0) return const SizedBox.shrink();
    return _CardShell(
      key: const ValueKey('camp-home-catchup'),
      title: 'ตามให้ทัน (${c.total})',
      icon: NxI.chatsCircle,
      action: TextButton.icon(key: const ValueKey('camp-home-mark-all'), onPressed: onMarkAll, icon: const Icon(NxI.checks, size: 16), label: Text(tr('อ่านทั้งหมดแล้ว'))),
      child: Column(children: [
        for (final r in c.list)
          InkWell(
            key: ValueKey('camp-home-unread-${r['id']}'),
            onTap: () => onOpen(r),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Flexible(child: Text(campRoomLabel(r), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                      const SizedBox(width: 6),
                      Text(chatRoomTime(r['last_message_at']), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ]),
                    Text(chatRoomPreview(r, me), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                  ]),
                ),
                if ((mentionCounts['${r['id']}'] ?? int.tryParse('${r['mention_count'] ?? ''}') ?? 0) > 0)
                  _Pill(text: '@${mentionCounts['${r['id']}'] ?? r['mention_count']}', color: cs.error, on: cs.onError),
                if (chatUnread(r) > 0) _Pill(text: chatUnread(r) > 99 ? '99+' : '${chatUnread(r)}', color: cs.primary, on: cs.onPrimary),
                IconButton(key: ValueKey('camp-home-read-${r['id']}'), tooltip: tr('ทำเป็นอ่านแล้ว'), icon: Icon(NxI.checks, size: 18, color: cs.onSurfaceVariant), onPressed: () => onMarkRead(r)),
              ]),
            ),
          ),
        if (c.total > c.list.length)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Text(tr('และอีก ${c.total - c.list.length} ห้อง'), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          )
        else
          const SizedBox(height: 6),
      ]),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, required this.on});
  final String text;
  final Color color, on;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(left: 4),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: TextStyle(color: on, fontSize: 11, fontWeight: FontWeight.w700)),
      );
}

/// "ออนไลน์ตอนนี้": avatars of people online (not me); tap to message.
class CampOnlineStrip extends StatelessWidget {
  const CampOnlineStrip({super.key, required this.users, required this.me, required this.onDm, this.onTeam});
  final List<Map<String, dynamic>> users;
  final String? me;
  final void Function(Map<String, dynamic> user) onDm;
  final VoidCallback? onTeam;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final online = [
      for (final u in users)
        if ('${u['id']}' != me && ChatPresence.instance.isOnline('${u['id']}')) u,
    ]..sort((a, b) => campPersonName(a).compareTo(campPersonName(b)));
    if (online.isEmpty) return const SizedBox.shrink();
    return _CardShell(
      key: const ValueKey('camp-home-online'),
      title: 'ออนไลน์ตอนนี้ (${online.length})',
      icon: NxI.users,
      action: onTeam == null ? null : TextButton(key: const ValueKey('camp-home-team'), onPressed: onTeam, child: Text(tr('ทีม'))),
      child: SizedBox(
        height: 92,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          children: [
            for (final u in online.take(30))
              InkWell(
                key: ValueKey('camp-home-person-${u['id']}'),
                borderRadius: BorderRadius.circular(12),
                onTap: () => onDm(u),
                child: SizedBox(
                  width: 68,
                  child: Column(children: [
                    const SizedBox(height: 6),
                    Stack(children: [
                      NxAvatar(label: campPersonName(u), size: 44, imageUrl: nxPhotoOf(u)),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(width: 12, height: 12, decoration: BoxDecoration(color: const Color(0xFF22C55E), shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2))),
                      ),
                    ]),
                    const SizedBox(height: 4),
                    Text(campPersonName(u).split(' ').first, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                  ]),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// "Canvas ล่าสุด": the newest canvases I can open, sideways; "ดูทั้งหมด" opens every canvas.
class CampRecentCanvases extends StatelessWidget {
  const CampRecentCanvases({super.key, required this.canvases, required this.roomNames, required this.onOpen, required this.onAll});
  final List<Map<String, dynamic>> canvases;
  final Map<String, String> roomNames;
  final void Function(Map<String, dynamic> canvas) onOpen;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (canvases.isEmpty) return const SizedBox.shrink();
    return _CardShell(
      key: const ValueKey('camp-home-canvases'),
      title: 'Canvas ล่าสุด',
      icon: NxI.notePencil,
      action: TextButton(key: const ValueKey('camp-home-canvas-all'), onPressed: onAll, child: Text(tr('ดูทั้งหมด'))),
      child: SizedBox(
        height: 86,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          children: [
            for (final c in canvases.take(8))
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: InkWell(
                  key: ValueKey('camp-home-canvas-${c['id']}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onOpen(c),
                  child: Container(
                    width: 180,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Text('${c['icon'] ?? '📄'}', style: const TextStyle(fontSize: 16)),
                        const SizedBox(width: 6),
                        Expanded(child: Text('${c['title'] ?? 'Canvas'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                      ]),
                      const Spacer(),
                      Text(campCanvasSubtitle(c, allRooms: true, roomNames: roomNames), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ── team ────────────────────────────────────────────────────────────────────

/// Everyone in the business by department (web TeamView): search, online only, message, add a person or a
/// whole department to a channel I'm in.
class CampTeamScreen extends StatefulWidget {
  const CampTeamScreen({super.key, required this.rooms, required this.onOpenRoom});
  final List<Map<String, dynamic>> rooms;
  final Future<void> Function(Map<String, dynamic> room) onOpenRoom;

  @override
  State<CampTeamScreen> createState() => _CampTeamScreenState();
}

class _CampTeamScreenState extends State<CampTeamScreen> {
  late Future<List<Map<String, dynamic>>> _people = _api.getChatTeam();
  String _q = '';
  bool _onlineOnly = false;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String? get _me => context.read<AppConfig>().session.userId;

  /// Channels I can add people to (not DMs, not the general room, not archived).
  List<Map<String, dynamic>> get _invitable => [
        for (final r in widget.rooms)
          if (!chatRoomIsDm(r) && r['room_type'] != 'mpim' && r['is_general'] != true && r['is_general'] != 1 && r['archived_at'] == null) r,
      ]..sort((a, b) => chatRoomTitle(a).compareTo(chatRoomTitle(b)));

  Future<void> _dm(Map<String, dynamic> p) async {
    try {
      final room = await _api.createChatDm('${p['id']}');
      if (!mounted || room['id'] == null) return;
      await widget.onOpenRoom(room);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  Future<void> _addTo(List<String> ids, String label) async {
    final room = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _RoomPicker(rooms: _invitable),
    );
    if (room == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final added = await _api.bulkAddChatMembers('${room['id']}', ids);
      final name = chatRoomTitle(room);
      messenger.showSnackBar(SnackBar(
        content: Text(added > 0 ? tr('เพิ่ม $label เข้า #$name แล้ว ($added คน)') : tr('$label อยู่ใน #$name แล้ว')),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      appBar: NxAppHeader(title: tr('ทีม')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _people,
        builder: (context, snap) {
          if (snap.hasError) return NxErrorRetry(error: snap.error!, onRetry: () => setState(() => _people = _api.getChatTeam()));
          if (!snap.hasData) return const NxSkeletonRows(count: 8, style: NxSkelRowStyle.flat, trailing: NxSkelTrailing.none);
          final all = snap.data!;
          final online = all.where((p) => ChatPresence.instance.isOnline('${p['id']}')).length;
          final shown = [
            for (final p in all)
              if (campPersonMatches(p, _q) && (!_onlineOnly || ChatPresence.instance.isOnline('${p['id']}'))) p,
          ];
          final groups = campGroupByDepartment(shown);
          final canAdd = _invitable.isNotEmpty;
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('camp-team-q'),
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(NxI.magnifyingGlass, size: 20),
                      hintText: tr('ค้นหาชื่อ อีเมล แผนก หรือตำแหน่ง'),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onChanged: (v) => setState(() => _q = v),
                  ),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  key: const ValueKey('camp-team-online'),
                  label: Text(tr('ออนไลน์')),
                  avatar: Container(width: 10, height: 10, decoration: const BoxDecoration(color: Color(0xFF22C55E), shape: BoxShape.circle)),
                  selected: _onlineOnly,
                  onSelected: (v) => setState(() => _onlineOnly = v),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
              child: Align(alignment: Alignment.centerLeft, child: Text(tr('${all.length} คน · ออนไลน์ $online'), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13))),
            ),
            Expanded(
              child: shown.isEmpty
                  ? Center(child: Text(tr('ไม่พบคนที่ตรงกับการค้นหา'), style: TextStyle(color: cs.onSurfaceVariant)))
                  : ListView(key: const ValueKey('camp-team-list'), padding: const EdgeInsets.only(bottom: 24), children: [
                      for (final g in groups) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 8, 2),
                          child: Row(children: [
                            Expanded(
                              child: Text('${g.department.isEmpty ? tr('ไม่ระบุแผนก') : g.department}  ${g.people.length}',
                                  style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
                            ),
                            if (canAdd && g.people.where((p) => '${p['id']}' != _me).length > 1)
                              TextButton.icon(
                                key: ValueKey('camp-team-add-dept-${g.department}'),
                                onPressed: () => _addTo(
                                  [for (final p in g.people) if ('${p['id']}' != _me) '${p['id']}'],
                                  g.department.isEmpty ? tr('ไม่ระบุแผนก') : g.department,
                                ),
                                icon: const Icon(NxI.userPlus, size: 16),
                                label: Text(tr('ชวนทั้งแผนกเข้าห้อง')),
                              ),
                          ]),
                        ),
                        for (final p in g.people) _person(p, canAdd),
                      ],
                    ]),
            ),
          ]);
        },
      ),
    );
  }

  Widget _person(Map<String, dynamic> p, bool canAdd) {
    final cs = Theme.of(context).colorScheme;
    final id = '${p['id']}';
    final isMe = id == _me;
    final on = ChatPresence.instance.isOnline(id);
    final sub = '${p['title'] ?? ''}'.trim().isNotEmpty ? '${p['title']}' : '${p['email1'] ?? p['email'] ?? ''}';
    return ListTile(
      key: ValueKey('camp-team-person-$id'),
      leading: Stack(children: [
        NxAvatar(label: campPersonName(p), size: 40, imageUrl: nxPhotoOf(p)),
        if (on)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(width: 11, height: 11, decoration: BoxDecoration(color: const Color(0xFF22C55E), shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2))),
          ),
      ]),
      title: Text(isMe ? '${campPersonName(p)} ${tr('(คุณ)')}' : campPersonName(p), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: sub.isEmpty ? null : Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
      // me too: my own notes room (Slack: DM yourself)
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(key: ValueKey('camp-team-dm-$id'), tooltip: isMe ? tr('จดบันทึกถึงตัวเอง') : tr('ส่งข้อความ'), icon: const Icon(NxI.chatCircle), onPressed: () => _dm(p)),
        if (canAdd && !isMe) IconButton(key: ValueKey('camp-team-add-$id'), tooltip: tr('เพิ่มเข้าห้อง'), icon: const Icon(NxI.userPlus), onPressed: () => _addTo([id], campPersonName(p))),
      ]),
      onTap: () => _dm(p),
    );
  }
}

class _RoomPicker extends StatefulWidget {
  const _RoomPicker({required this.rooms});
  final List<Map<String, dynamic>> rooms;

  @override
  State<_RoomPicker> createState() => _RoomPickerState();
}

class _RoomPickerState extends State<_RoomPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final r in widget.rooms)
        if (_q.isEmpty || chatRoomTitle(r).toLowerCase().contains(_q)) r,
    ];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.6,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Text(tr('เพิ่มเข้าห้อง'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const ValueKey('camp-team-room-q'),
            decoration: InputDecoration(isDense: true, prefixIcon: const Icon(NxI.magnifyingGlass, size: 20), hintText: tr('ค้นหาห้อง'), border: const OutlineInputBorder()),
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? Center(child: Text(tr('ไม่พบห้อง')))
              : ListView(children: [
                  for (final r in shown.take(60))
                    ListTile(
                      key: ValueKey('camp-team-room-${r['id']}'),
                      leading: const Icon(NxI.hash),
                      title: Text(chatRoomTitle(r)),
                      onTap: () => Navigator.pop(context, r),
                    ),
                ]),
        ),
      ]),
    );
  }
}

/// Opens [CampTeamScreen].
Future<void> openCampTeam(BuildContext context, {required List<Map<String, dynamic>> rooms, required Future<void> Function(Map<String, dynamic> room) onOpenRoom}) =>
    nxPush<void>(context, CampTeamScreen(rooms: rooms, onOpenRoom: onOpenRoom));
