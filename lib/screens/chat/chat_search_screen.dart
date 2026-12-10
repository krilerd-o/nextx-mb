import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/chat_rules.dart';
import '../../core/html_display.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_search_debounce.dart';
import 'chat_room_screen.dart';
import 'chat_sheets.dart';
import 'room/chat_file_viewer.dart';
import 'room/chat_message_bubble.dart' show chatSenderName, chatAttachmentsOf;

/// Search tabs: messages · files · people · channels.
enum ChatSearchTab { messages, files, people, channels }

/// Search everything in chat: messages (filters: in a room, from someone, has file/image/link,
/// date range), files, people and channels. Recent searches are kept on the phone.
class ChatSearchScreen extends StatefulWidget {
  const ChatSearchScreen({super.key, required this.rooms, this.initialRoomId});

  /// Known rooms, to show names and open the right room.
  final List<Map<String, dynamic>> rooms;

  /// Start with the "in room" filter on (search inside one room).
  final String? initialRoomId;

  @override
  State<ChatSearchScreen> createState() => _ChatSearchScreenState();
}

class _ChatSearchScreenState extends State<ChatSearchScreen> {
  static const _recentKey = 'chat_recent_searches_v1';

  final _q = TextEditingController();
  final _wait = NxSearchDebounce();
  var _tab = ChatSearchTab.messages;
  List<Map<String, dynamic>>? _hits;
  List<Map<String, dynamic>>? _people;
  List<Map<String, dynamic>>? _channels;
  List<String> _recent = const [];
  bool _busy = false;
  String? _error;
  int _seq = 0;

  // filters
  String? _roomId;
  Map<String, dynamic>? _from;
  String? _has;
  DateTimeRange? _range;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _roomId = widget.initialRoomId;
    chatRememberRooms(widget.rooms);
    _loadRecent();
  }

  @override
  void dispose() {
    _wait.dispose();
    _q.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (mounted) setState(() => _recent = p.getStringList(_recentKey) ?? const []);
    } catch (_) {}
  }

  Future<void> _remember(String q) async {
    final next = [q, ..._recent.where((r) => r != q)].take(8).toList();
    setState(() => _recent = next);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_recentKey, next);
    } catch (_) {}
  }

  Future<void> _clearRecent() async {
    setState(() => _recent = const []);
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_recentKey);
    } catch (_) {}
  }

  bool get _hasFilters => _roomId != null || _from != null || _has != null || _range != null;

  String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _run({bool remember = false}) async {
    final q = _q.text.trim();
    final seq = ++_seq;
    if (q.isEmpty && !(_tab == ChatSearchTab.messages && _hasFilters) && _tab != ChatSearchTab.files) {
      setState(() {
        _hits = null;
        _people = null;
        _channels = null;
        _error = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      switch (_tab) {
        case ChatSearchTab.messages || ChatSearchTab.files:
          final hits = await _api.searchChat(
            q,
            limit: 40,
            roomId: _roomId,
            fromUserId: _from == null ? null : '${_from!['id'] ?? _from!['user_id']}',
            has: _tab == ChatSearchTab.files ? (_has == 'image' ? 'image' : 'file') : _has,
            after: _range == null ? null : _day(_range!.start),
            before: _range == null ? null : _day(_range!.end.add(const Duration(days: 1))),
          );
          if (mounted && seq == _seq) setState(() => _hits = hits);
        case ChatSearchTab.people:
          final users = await _api.getUsers(q: q, limit: 30);
          if (mounted && seq == _seq) setState(() => _people = users);
        case ChatSearchTab.channels:
          final lower = q.toLowerCase();
          final mine = [for (final r in widget.rooms) if (!chatRoomIsDirect(r) && chatRoomTitle(r).toLowerCase().contains(lower)) r];
          List<Map<String, dynamic>> others = const [];
          try {
            final known = {for (final r in mine) '${r['id']}'};
            others = [for (final r in await _api.browseChatChannels(q: q)) if (!known.contains('${r['id']}')) r];
          } catch (_) {}
          if (mounted && seq == _seq) setState(() => _channels = [...mine, ...others]);
      }
      if (remember && q.length >= 2) _remember(q);
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = formatApiError(e));
    } finally {
      if (mounted && seq == _seq) setState(() => _busy = false);
    }
  }

  Map<String, dynamic> _roomFor(dynamic roomId) {
    for (final r in widget.rooms) {
      if (r['id']?.toString() == roomId?.toString()) return r;
    }
    final name = chatRoomNameCache['$roomId'];
    return {'id': roomId, 'name': name ?? tr('แชท')};
  }

  // ---- filters ----------------------------------------------------------------

  Future<void> _pickRoom() async {
    if (_roomId != null) {
      setState(() => _roomId = null);
      return _run();
    }
    final rooms = chatSortRooms(widget.rooms);
    final picked = await showChatSheet<String>(context, (ctx) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.6),
          child: ListView(shrinkWrap: true, children: [
            ChatSheetTitle(tr('ค้นหาในห้อง')),
            for (final r in rooms)
              ListTile(
                key: ValueKey('chat-search-room-${r['id']}'),
                leading: NxAvatar(label: chatRoomTitle(r), size: 32),
                title: Text(chatRoomTitle(r), maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(ctx, '${r['id']}'),
              ),
          ]),
        ));
    if (picked == null || !mounted) return;
    setState(() => _roomId = picked);
    _run();
  }

  Future<void> _pickFrom() async {
    if (_from != null) {
      setState(() => _from = null);
      return _run();
    }
    final picked = await showChatUserPicker(context, multi: false, title: tr('จากใคร'));
    if (picked.isEmpty || !mounted) return;
    setState(() => _from = picked.first);
    _run();
  }

  Future<void> _pickHas() async {
    final picked = await showChatSheet<String>(context, (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
          ChatSheetTitle(tr('มี…')),
          for (final h in const [('file', 'ไฟล์', NxI.file), ('image', 'รูปภาพ', NxI.image), ('link', 'ลิงก์', NxI.link), ('code', 'โค้ด', NxI.code)])
            ChatSheetTile(key: ValueKey('chat-search-has-${h.$1}'), icon: h.$3, label: h.$2, selected: _has == h.$1, onTap: () => Navigator.pop(ctx, h.$1)),
          if (_has != null) ChatSheetTile(key: const ValueKey('chat-search-has-none'), icon: NxI.x, label: 'ไม่กรอง', onTap: () => Navigator.pop(ctx, '')),
        ]));
    if (picked == null || !mounted) return;
    setState(() => _has = picked.isEmpty ? null : picked);
    _run();
  }

  Future<void> _pickRange() async {
    if (_range != null) {
      setState(() => _range = null);
      return _run();
    }
    final now = DateTime.now();
    final r = await showDateRangePicker(context: context, firstDate: DateTime(now.year - 5), lastDate: now, initialEntryMode: DatePickerEntryMode.calendarOnly);
    if (r == null || !mounted) return;
    setState(() => _range = r);
    _run();
  }

  // ---- open ---------------------------------------------------------------------

  void _openHit(Map<String, dynamic> m) {
    final root = m['thread_root_id']?.toString();
    openChatMessage(
      context,
      roomId: '${m['room_id']}',
      room: _roomFor(m['room_id']),
      messageId: '${m['id']}',
      threadRootId: root == null || root == 'null' || root.isEmpty ? null : root,
    );
  }

  Future<void> _openPerson(Map<String, dynamic> u) async {
    try {
      final room = await _api.createChatDm('${u['id']}');
      if (!mounted) return;
      await nxPush<void>(context, ChatRoomScreen(room: room));
    } catch (e) {
      if (mounted) chatSnack(context, formatApiError(e));
    }
  }

  Future<void> _openChannel(Map<String, dynamic> r) async {
    final member = widget.rooms.any((x) => '${x['id']}' == '${r['id']}');
    try {
      if (!member) await _api.joinChatChannel('${r['id']}');
      if (!mounted) return;
      await nxPush<void>(context, ChatRoomScreen(room: r));
    } catch (e) {
      if (mounted) chatSnack(context, formatApiError(e));
    }
  }

  // ---- UI -----------------------------------------------------------------------

  Widget _filters() {
    Widget chip(String key, String label, bool on, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: FilterChip(
            key: ValueKey('chat-search-filter-$key'),
            label: Text(tr(label)),
            selected: on,
            showCheckmark: false,
            avatar: on ? const Icon(NxI.x, size: 16) : null,
            // Full 48 pt touch row even with the app's compact UI scale.
            materialTapTargetSize: MaterialTapTargetSize.padded,
            visualDensity: VisualDensity.standard,
            onSelected: (_) => onTap(),
          ),
        );
    final room = _roomId == null ? null : chatRoomTitle(_roomFor(_roomId));
    final range = _range == null ? null : '${_range!.start.day}/${_range!.start.month} – ${_range!.end.day}/${_range!.end.month}';
    final hasLabel = const {'file': 'มีไฟล์', 'image': 'มีรูป', 'link': 'มีลิงก์', 'code': 'มีโค้ด'}[_has];
    return SizedBox(
      height: 48,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
        chip('room', room == null ? 'ในห้อง' : 'ใน $room', room != null, _pickRoom),
        chip('from', _from == null ? 'จาก' : 'จาก ${chatSenderName(_from!)}', _from != null, _pickFrom),
        if (_tab == ChatSearchTab.messages) chip('has', hasLabel ?? 'ประเภท', _has != null, _pickHas),
        chip('date', range ?? 'ช่วงวันที่', _range != null, _pickRange),
      ]),
    );
  }

  Widget _recentList() {
    final theme = Theme.of(context);
    if (_recent.isEmpty) {
      return const ChatEmptyState(icon: NxI.magnifyingGlass, title: 'ค้นหาในแชท', body: 'ข้อความ ไฟล์ คน และห้อง — กรองตามห้อง คนส่ง หรือช่วงวันที่ได้');
    }
    return ListView(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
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
            _run(remember: true);
          },
        ),
    ]);
  }

  Widget _results() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final api = _api;
    switch (_tab) {
      case ChatSearchTab.messages:
        final hits = _hits;
        if (hits == null) return _recentList();
        if (hits.isEmpty) return const ChatEmptyState(icon: NxI.chatCircle, title: 'ไม่พบข้อความ', body: 'ลองคำอื่น หรือเอาตัวกรองออก');
        return ListView.separated(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: hits.length,
          separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
          itemBuilder: (_, i) {
            final m = hits[i];
            final sender = m['sender'] is Map ? Map<String, dynamic>.from(m['sender'] as Map) : m;
            return ListTile(
              key: ValueKey('chat-search-hit-${m['id']}'),
              leading: NxAvatar(label: chatSenderName(sender), size: 40),
              title: Text(
                [chatSenderName(sender), chatRoomTitle(_roomFor(m['room_id']))].where((e) => e.isNotEmpty).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge,
              ),
              // Markdown (**bold**, links) shows as plain words, like the room list preview.
              subtitle: Text(stripHtmlPreview(chatPlainText(chatMarkdownToHtml(m['body']?.toString() ?? '')), maxLen: 160), maxLines: 3, overflow: TextOverflow.ellipsis),
              trailing: Text(thaiDate(m['created_at'], year: uiYear), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              onTap: () => _openHit(m),
            );
          },
        );
      case ChatSearchTab.files:
        final hits = _hits;
        if (hits == null) return _recentList();
        final files = [
          for (final m in hits)
            for (final a in chatAttachmentsOf(m)) (m: m, a: a),
        ];
        if (files.isEmpty) return const ChatEmptyState(icon: NxI.file, title: 'ไม่พบไฟล์');
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: files.length,
          itemBuilder: (_, i) {
            final f = files[i];
            final name = '${f.a['file_name'] ?? f.a['original_name'] ?? 'file'}';
            final kind = chatAttachmentKind(f.a['mime_type']?.toString());
            return ListTile(
              key: ValueKey('chat-search-file-${f.a['id'] ?? i}'),
              leading: CircleAvatar(
                backgroundColor: cs.secondaryContainer,
                child: Icon(kind == 'image' ? NxI.image : (name.toLowerCase().endsWith('.pdf') ? NxI.filePdf : NxI.file), color: cs.onSecondaryContainer),
              ),
              title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${chatRoomTitle(_roomFor(f.m['room_id']))} · ${thaiDate(f.m['created_at'], year: uiYear)}', maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(tooltip: tr('ไปที่ข้อความ'), icon: const Icon(NxI.chatCircle), onPressed: () => _openHit(f.m)),
              onTap: () => openChatFile(context, url: api.chatFileUrl(f.a['file_path']?.toString()), name: name, mime: f.a['mime_type']?.toString()),
            );
          },
        );
      case ChatSearchTab.people:
        final people = _people;
        if (people == null) return const ChatEmptyState(icon: NxI.users, title: 'ค้นหาคน', body: 'พิมพ์ชื่อหรืออีเมล แล้วแตะเพื่อเริ่มแชท');
        if (people.isEmpty) return const ChatEmptyState(icon: NxI.users, title: 'ไม่พบคน');
        final me = context.read<AppConfig>().session.userId;
        return ListView(children: [
          for (final u in people)
            if ('${u['id']}' != me)
              ListTile(
                key: ValueKey('chat-search-person-${u['id']}'),
                leading: NxAvatar(label: chatSenderName(u), size: 40),
                title: Text(chatSenderName(u)),
                subtitle: Text('${u['email1'] ?? u['email'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: const Icon(NxI.chatCircle),
                onTap: () => _openPerson(u),
              ),
        ]);
      case ChatSearchTab.channels:
        final channels = _channels;
        if (channels == null) return const ChatEmptyState(icon: NxI.hash, title: 'ค้นหาห้อง', body: 'ห้องของคุณและห้องสาธารณะที่เข้าร่วมได้');
        if (channels.isEmpty) return const ChatEmptyState(icon: NxI.hash, title: 'ไม่พบห้อง');
        return ListView(children: [
          for (final r in channels)
            ListTile(
              key: ValueKey('chat-search-channel-${r['id']}'),
              leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(r['visibility'] == 'private' ? NxI.lock : NxI.hash, color: cs.onPrimaryContainer)),
              title: Text(chatRoomTitle(r)),
              subtitle: Text(
                [if ('${r['topic'] ?? r['description'] ?? ''}'.isNotEmpty) '${r['topic'] ?? r['description']}', if (r['member_count'] != null) tr('${r['member_count']} สมาชิก')].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: widget.rooms.any((x) => '${x['id']}' == '${r['id']}') ? null : Text(tr('เข้าร่วม'), style: TextStyle(color: cs.primary)),
              onTap: () => _openChannel(r),
            ),
        ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const tabs = [
      (ChatSearchTab.messages, 'ข้อความ'),
      (ChatSearchTab.files, 'ไฟล์'),
      (ChatSearchTab.people, 'คน'),
      (ChatSearchTab.channels, 'ห้อง'),
    ];
    return Scaffold(
      appBar: AppBar(
        titleSpacing: (ModalRoute.of(context)?.canPop ?? false) ? 0 : 16,
        title: TextField(
          key: const ValueKey('chat-search-input'),
          controller: _q,
          style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurface, fontWeight: FontWeight.w500),
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (_) => _wait.schedule(() {
            if (mounted) _run();
          }),
          onSubmitted: (_) {
            _wait.cancel();
            _run(remember: true);
          },
          // A soft filled box (page colour on the bar), no outline: calm, and the words stand out.
          decoration: InputDecoration(
            hintText: tr('ค้นหาในแชท'),
            filled: true,
            fillColor: theme.scaffoldBackgroundColor,
            isDense: true,
            constraints: const BoxConstraints(minHeight: 48),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        // Clear sits next to the field (a full 48 pt button), not squeezed inside it.
        actions: [
          if (_q.text.isNotEmpty)
            IconButton(
              key: const ValueKey('chat-search-clear'),
              tooltip: tr('ล้าง'),
              icon: const Icon(NxI.x),
              onPressed: () {
                _q.clear();
                _run();
              },
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(children: [
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final t in tabs)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  key: ValueKey('chat-search-tab-${t.$1.name}'),
                  label: Text(tr(t.$2)),
                  selected: _tab == t.$1,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  visualDensity: VisualDensity.standard,
                  onSelected: (_) {
                    setState(() {
                      _tab = t.$1;
                      _hits = null;
                    });
                    _run();
                  },
                ),
              ),
          ]),
        ),
        if (_tab == ChatSearchTab.messages || _tab == ChatSearchTab.files) _filters(),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text(tr('$_error'), style: TextStyle(color: theme.colorScheme.error))),
        Expanded(child: _results()),
      ]),
    );
  }
}
