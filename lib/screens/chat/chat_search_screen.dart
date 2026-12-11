import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/chat_recent_searches.dart';
import '../../core/entity_display.dart';
import '../../core/html_display.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_search_debounce.dart';
import 'chat_room_screen.dart';
import 'home/chat_create.dart';
import 'home/chat_list_widgets.dart';

/// What the search looks in.
enum ChatSearchScope { all, messages, people, rooms, files }

const _scopeLabels = {
  ChatSearchScope.all: 'ทั้งหมด',
  ChatSearchScope.messages: 'ข้อความ',
  ChatSearchScope.people: 'คน',
  ChatSearchScope.rooms: 'ห้อง',
  ChatSearchScope.files: 'ไฟล์',
};

/// Message kinds the search can keep (server `has=`): '' = any.
const chatSearchKinds = <(String, String, IconData)>[
  ('', 'ทุกประเภท', NxI.slidersHorizontal),
  ('image', 'รูป/วิดีโอ', NxI.image),
  ('file', 'ไฟล์', NxI.paperclip),
  ('link', 'ลิงก์', NxI.link2),
  ('code', 'โค้ด', NxI.code),
];

/// Bold + tinted matches of [needle] inside [text].
TextSpan chatHighlight(String text, String needle, TextStyle base, TextStyle hit) {
  final n = needle.trim().toLowerCase();
  if (n.isEmpty) return TextSpan(text: text, style: base);
  final lower = text.toLowerCase();
  final spans = <TextSpan>[];
  var i = 0;
  while (true) {
    final j = lower.indexOf(n, i);
    if (j < 0) break;
    if (j > i) spans.add(TextSpan(text: text.substring(i, j)));
    spans.add(TextSpan(text: text.substring(j, j + n.length), style: hit));
    i = j + n.length;
  }
  if (i < text.length) spans.add(TextSpan(text: text.substring(i)));
  return TextSpan(style: base, children: spans);
}

/// One search for chat: rooms, people (start a DM), messages and files
/// across every room I'm in, with filters (from whom, in which room, when).
/// [roomId] limits it to one room (search inside a conversation).
class ChatSearchScreen extends StatefulWidget {
  const ChatSearchScreen({super.key, required this.rooms, this.initialQuery = '', this.roomId, this.onOpenRoom, this.initialScope = ChatSearchScope.all});

  /// Camp "ไฟล์" opens on the files scope.
  final ChatSearchScope initialScope;

  /// Known rooms, to show names and open the right room.
  final List<Map<String, dynamic>> rooms;
  final String initialQuery;
  final String? roomId;

  /// Open a room (Camp opens its own channel screen). Default: [ChatRoomScreen].
  final void Function(BuildContext context, Map<String, dynamic> room, String? focusMessageId)? onOpenRoom;

  @override
  State<ChatSearchScreen> createState() => _ChatSearchScreenState();
}

class _ChatSearchScreenState extends State<ChatSearchScreen> {
  late final _q = TextEditingController(text: widget.initialQuery);
  final _focus = FocusNode(debugLabel: 'chat-search-screen');
  final _wait = NxSearchDebounce();
  CancelToken? _cancel;
  late var _scope = widget.initialScope;
  List<Map<String, dynamic>>? _hits;
  List<Map<String, dynamic>> _people = const [];
  Map<String, Map<String, dynamic>> _usersById = const {};
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _from;
  String? _inRoom;
  int _days = 0; // 0 = any time
  String _kind = ''; // '' | image | file | link | code

  /// Searches I ran before (tap to run again).
  List<String> _recent = const [];
  late final _recentStore = ChatRecentSearches(context.read<AppConfig>().businessScope);

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _v3 => context.read<AppConfig>().serverInfo?.has('chat_v3') ?? false;
  bool get _inOneRoom => widget.roomId != null;

  @override
  void initState() {
    super.initState();
    _inRoom = widget.roomId;
    if (_inOneRoom) _scope = ChatSearchScope.messages;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadUsers();
      _recentStore.load().then((r) {
        if (mounted) setState(() => _recent = r);
      });
      if (widget.initialQuery.trim().length >= 2 || (_scope == ChatSearchScope.files && _v3)) {
        _run();
      } else {
        _focus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _wait.dispose();
    _cancel?.cancel();
    _q.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    try {
      final users = await _api.getUsers(limit: 200);
      if (!mounted) return;
      setState(() => _usersById = {for (final u in users) '${u['id']}': u});
      _filterPeople();
    } catch (_) {}
  }

  void _filterPeople() {
    final n = _q.text.trim().toLowerCase();
    final me = context.read<AppConfig>().session.userId;
    setState(() => _people = n.isEmpty
        ? const []
        : [
            for (final u in _usersById.values)
              if ('${u['id']}' != me && (userDisplayName(u).toLowerCase().contains(n) || (userEmail(u) ?? '').toLowerCase().contains(n))) u,
          ].take(8).toList());
  }

  bool get _filtered => _from != null || (_inRoom != null && !_inOneRoom) || _days > 0 || _kind.isNotEmpty;

  Future<void> _run() async {
    final q = _q.text.trim();
    _filterPeople();
    final files = _scope == ChatSearchScope.files;
    if (q.length < 2 && !(files && _v3) && !(_filtered && _v3)) {
      setState(() {
        _hits = null;
        _error = q.isEmpty ? null : 'พิมพ์อย่างน้อย 2 ตัวอักษร';
      });
      return;
    }
    if (_scope == ChatSearchScope.people || _scope == ChatSearchScope.rooms) {
      setState(() => _error = null);
      return;
    }
    _cancel?.cancel();
    final cancel = _cancel = CancelToken();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final hits = await _api.searchChat(
        q,
        limit: 50,
        cancel: cancel,
        roomId: _v3 ? _inRoom : null,
        fromUserId: _v3 ? (_from?['id'])?.toString() : null,
        has: !_v3 ? null : (_kind.isNotEmpty ? _kind : (files ? 'file' : null)),
        after: _v3 && _days > 0 ? DateTime.now().subtract(Duration(days: _days)) : null,
      );
      // Old servers ignore the filters: apply what we can here.
      final list = hits.where((m) {
        if (_inRoom != null && '${m['room_id']}' != _inRoom) return false;
        if (_from != null && '${m['user_id']}' != '${_from!['id']}') return false;
        if (m['deleted_at'] != null) return false;
        return true;
      }).toList();
      if (mounted && !cancel.isCancelled) setState(() => _hits = list);
    } catch (e) {
      if (mounted && !cancel.isCancelled) setState(() => _error = formatApiError(e));
    } finally {
      if (mounted && identical(cancel, _cancel)) setState(() => _busy = false);
    }
  }

  Map<String, dynamic> _roomFor(dynamic roomId) {
    for (final r in widget.rooms) {
      if (r['id']?.toString() == roomId?.toString()) return r;
    }
    return {'id': roomId, 'name': 'แชท'};
  }

  void _remember() {
    final next = ChatRecentSearches.push(_recent, _q.text);
    if (identical(next, _recent)) return;
    setState(() => _recent = next);
    _recentStore.save(next);
  }

  void _clearRecent() {
    setState(() => _recent = const []);
    _recentStore.save(const []);
  }

  void _open(Map<String, dynamic> room, [String? focus]) {
    _remember();
    final open = widget.onOpenRoom;
    if (open != null) {
      open(context, room, focus);
      return;
    }
    nxPush<void>(context, ChatRoomScreen(room: room, focusMessageId: focus));
  }

  String _senderName(Map<String, dynamic> m) {
    final full = [m['first_name'], m['last_name']].where((e) => e != null && '$e'.isNotEmpty).join(' ');
    if (full.isNotEmpty) return full;
    final u = _usersById['${m['user_id']}'];
    return u == null ? '' : userDisplayName(u);
  }

  Future<void> _pickFrom() async {
    final users = await ChatCreate.pickUsers(context, multi: false);
    if (!mounted) return;
    setState(() => _from = users.isEmpty ? null : users.first);
    _run();
  }

  Future<void> _pickRoom() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.7,
          child: ListView(children: [
            ListTile(leading: const Icon(NxI.chatsCircle), title: Text(tr('ทุกห้อง')), onTap: () => Navigator.pop(ctx, '')),
            for (final r in widget.rooms)
              ListTile(
                leading: ChatRoomAvatar(room: r, size: 36),
                title: Text(chatRoomTitle(r)),
                selected: '${r['id']}' == _inRoom,
                onTap: () => Navigator.pop(ctx, '${r['id']}'),
              ),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _inRoom = picked.isEmpty ? null : picked);
    _run();
  }

  Future<void> _pickKind() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final k in chatSearchKinds)
            ListTile(
              key: ValueKey('chat-search-kind-${k.$1.isEmpty ? 'all' : k.$1}'),
              leading: Icon(k.$3),
              title: Text(tr(k.$2)),
              selected: k.$1 == _kind,
              trailing: k.$1 == _kind ? const Icon(NxI.check) : null,
              onTap: () => Navigator.pop(ctx, k.$1),
            ),
        ]),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _kind = picked);
    _run();
  }

  Widget _filterChip({required Key key, required IconData icon, required String label, required bool on, required VoidCallback onTap, VoidCallback? onClear}) {
    final cs = Theme.of(context).colorScheme;
    return InputChip(
      key: key,
      avatar: Icon(icon, size: 16, color: on ? cs.onPrimary : cs.onSurfaceVariant),
      label: Text(tr(label)),
      selected: on,
      showCheckmark: false,
      onPressed: onTap,
      onDeleted: on ? onClear : null,
      deleteIcon: Icon(NxI.x, size: 14, color: on ? cs.onPrimary : null),
    );
  }

  Widget _headerBottom() {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChatSearchPill(
          controller: _q,
          focusNode: _focus,
          hint: _inOneRoom ? 'ค้นหาในห้องนี้' : 'ค้นหาในทุกห้อง',
          onChanged: (_) {
            _filterPeople();
            _wait.schedule(() {
              if (mounted) _run();
            });
          },
          onSubmitted: (_) {
            _wait.cancel();
            _remember();
            _run();
          },
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 40,
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
            if (!_inOneRoom)
              for (final s in ChatSearchScope.values)
                if (s != ChatSearchScope.files || _v3)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: ValueKey('chat-search-scope-${s.name}'),
                      label: Text(tr(_scopeLabels[s]!)),
                      selected: _scope == s,
                      showCheckmark: false,
                      selectedColor: cs.primary,
                      labelStyle: TextStyle(color: _scope == s ? cs.onPrimary : null, fontWeight: _scope == s ? FontWeight.w700 : null),
                      onSelected: (_) {
                        setState(() => _scope = s);
                        _run();
                      },
                    ),
                  ),
            if (_inOneRoom || _scope == ChatSearchScope.messages || _scope == ChatSearchScope.files) ...[
              _filterChip(
                key: const ValueKey('chat-search-from'),
                icon: NxI.user,
                label: _from == null ? 'จากใคร' : 'จาก ${userDisplayName(_from!)}',
                on: _from != null,
                onTap: _pickFrom,
                onClear: () {
                  setState(() => _from = null);
                  _run();
                },
              ),
              const SizedBox(width: 6),
              if (!_inOneRoom) ...[
                _filterChip(
                  key: const ValueKey('chat-search-room'),
                  icon: NxI.hash,
                  label: _inRoom == null ? 'ในห้อง' : chatRoomTitle(_roomFor(_inRoom)),
                  on: _inRoom != null,
                  onTap: _pickRoom,
                  onClear: () {
                    setState(() => _inRoom = null);
                    _run();
                  },
                ),
                const SizedBox(width: 6),
              ],
              if (_v3) ...[
                _filterChip(
                  key: const ValueKey('chat-search-kind'),
                  icon: chatSearchKinds.firstWhere((k) => k.$1 == _kind).$3,
                  label: chatSearchKinds.firstWhere((k) => k.$1 == _kind).$2,
                  on: _kind.isNotEmpty,
                  onTap: _pickKind,
                  onClear: () {
                    setState(() => _kind = '');
                    _run();
                  },
                ),
                const SizedBox(width: 6),
              ],
              _filterChip(
                key: const ValueKey('chat-search-days'),
                icon: NxI.calendarBlank,
                label: _days == 0 ? 'ทุกช่วงเวลา' : '$_days วันล่าสุด',
                on: _days > 0,
                onTap: () {
                  setState(() => _days = switch (_days) { 0 => 7, 7 => 30, 30 => 90, _ => 0 });
                  _run();
                },
                onClear: () {
                  setState(() => _days = 0);
                  _run();
                },
              ),
            ],
          ])),
        ),
      ]),
    );
  }

  Widget _messageTile(Map<String, dynamic> m) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final room = _roomFor(m['room_id']);
    final body = stripHtmlPreview(chatPlainText(m['body']?.toString()), maxLen: 160);
    final sender = _senderName(m);
    final atts = m['attachments'] is List ? (m['attachments'] as List) : const [];
    final fileName = [for (final a in atts) if (a is Map) '${a['file_name'] ?? a['name'] ?? ''}'].where((x) => x.isNotEmpty).join(', ');
    final inThread = m['thread_root_id'] != null && '${m['thread_root_id']}' != '${m['id']}' && '${m['thread_root_id']}' != 'null';
    final base = theme.textTheme.bodyMedium ?? const TextStyle();
    return InkWell(
      key: ValueKey('chat-search-hit-${m['id']}'),
      borderRadius: BorderRadius.circular(14),
      onTap: () => _open(room, '${m['id']}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          NxAvatar(label: sender.isEmpty ? '?' : sender, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(sender.isEmpty ? tr('ไม่ทราบชื่อ') : sender, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text('· ${chatRoomTitle(room)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                ),
                if (inThread)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(color: const Color(0xFF0EA5E9).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(5)),
                    child: Text(tr('ในเธรด'), style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF0284C7))),
                  ),
                const Spacer(),
                Text(thaiDate(m['created_at'], year: uiYear), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              ]),
              const SizedBox(height: 3),
              if (body.isNotEmpty)
                Text.rich(
                  chatHighlight(body, _q.text, base, base.copyWith(fontWeight: FontWeight.w700, color: cs.primary, backgroundColor: cs.primary.withValues(alpha: 0.1))),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              if (fileName.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(children: [
                    Icon(NxI.paperclip, size: 14, color: cs.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Flexible(child: Text(fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium)),
                  ]),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final n = _q.text.trim().toLowerCase();
    final showRooms = !_inOneRoom && (_scope == ChatSearchScope.all || _scope == ChatSearchScope.rooms) && n.isNotEmpty;
    final showPeople = !_inOneRoom && (_scope == ChatSearchScope.all || _scope == ChatSearchScope.people) && _people.isNotEmpty;
    final showMessages = _scope == ChatSearchScope.all || _scope == ChatSearchScope.messages || _scope == ChatSearchScope.files;
    final rooms = showRooms
        ? [for (final r in widget.rooms) if (chatRoomTitle(r).toLowerCase().contains(n) || '${r['description'] ?? ''}'.toLowerCase().contains(n)) r].take(_scope == ChatSearchScope.rooms ? 50 : 5).toList()
        : const <Map<String, dynamic>>[];
    final hits = _hits ?? const <Map<String, dynamic>>[];
    final nothing = !_busy && _hits != null && hits.isEmpty && rooms.isEmpty && !showPeople;
    return NxScrollScaffold(
      header: NxAppHeader(title: _inOneRoom ? 'ค้นหาในห้อง' : 'ค้นหาแชท'),
      headerBottom: _headerBottom(),
      headerBottomHeight: 106,
      body: ListView(
        key: const ValueKey('chat-search-results'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(8, 4, 8, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(tr('$_error'), style: TextStyle(color: theme.colorScheme.error))),
          if (n.isEmpty && _hits == null && !_busy && _recent.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 0, 0),
              child: Row(children: [
                Expanded(child: Text(tr('ค้นหาล่าสุด'), style: theme.textTheme.titleSmall)),
                TextButton(key: const ValueKey('chat-search-recent-clear'), onPressed: _clearRecent, child: Text(tr('ล้าง'))),
              ]),
            ),
            for (var i = 0; i < _recent.length; i++)
              ListTile(
                key: ValueKey('chat-search-recent-$i'),
                leading: const Icon(NxI.clockCounterClockwise),
                title: Text(_recent[i]),
                onTap: () {
                  _q.text = _recent[i];
                  _remember();
                  _run();
                },
              ),
          ] else if (n.isEmpty && _hits == null && !_busy)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Column(children: [
                Icon(NxI.magnifyingGlass, size: 40, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(height: 8),
                Text(tr(_inOneRoom ? 'ค้นหาข้อความ ไฟล์ และลิงก์ในห้องนี้' : 'ค้นหาห้อง คน ข้อความ และไฟล์\nกรองตามคนส่ง ห้อง และช่วงเวลาได้'), textAlign: TextAlign.center),
              ]),
            ),
          if (rooms.isNotEmpty) ...[
            ChatSectionLabel('ห้อง (${rooms.length})'),
            for (final r in rooms)
              ListTile(
                key: ValueKey('chat-search-room-${r['id']}'),
                leading: ChatRoomAvatar(room: r, size: 40),
                title: Text.rich(chatHighlight(chatRoomTitle(r), n, theme.textTheme.titleSmall ?? const TextStyle(), TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w800))),
                subtitle: Text(chatRoomIsDm(r) ? tr('แชทส่วนตัว') : tr('${r['member_count'] ?? ''} สมาชิก')),
                onTap: () => _open(r),
              ),
          ],
          if (showPeople) ...[
            ChatSectionLabel('คน (${_people.length})'),
            for (final u in _people)
              ListTile(
                key: ValueKey('chat-search-person-${u['id']}'),
                leading: NxAvatar(label: userDisplayName(u), size: 40),
                title: Text.rich(chatHighlight(userDisplayName(u), n, theme.textTheme.titleSmall ?? const TextStyle(), TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w800))),
                subtitle: Text(userEmail(u) ?? ''),
                trailing: const Icon(NxI.chatCircle),
                onTap: () async {
                  final room = await ChatCreate.dmWith(context, u);
                  if (room != null && mounted) _open(room);
                },
              ),
          ],
          if (showMessages && hits.isNotEmpty) ...[
            ChatSectionLabel('${_scope == ChatSearchScope.files ? 'ไฟล์' : 'ข้อความ'} (${hits.length}${hits.length >= 50 ? '+' : ''})'),
            for (final m in hits) _messageTile(m),
          ],
          if (nothing) Padding(padding: const EdgeInsets.all(32), child: Center(child: Text(tr('ไม่พบผลลัพธ์')))),
        ],
      ),
    );
  }
}
