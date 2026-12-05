import 'chat_format.dart';

/// Quick filters of the chat list (chips under the search box).
enum ChatFilter { all, unread, mentions, dm, groups, starred, muted }

/// Sort order of the chat list (the filter sheet).
enum ChatSort { recent, unreadFirst, name }

const chatFilterLabels = <ChatFilter, String>{
  ChatFilter.all: 'ทั้งหมด',
  ChatFilter.unread: 'ยังไม่อ่าน',
  ChatFilter.mentions: '@ถึงฉัน',
  ChatFilter.dm: 'ส่วนตัว',
  ChatFilter.groups: 'กลุ่ม',
  ChatFilter.starred: 'ติดดาว',
  ChatFilter.muted: 'ปิดเสียง',
};

const chatSortLabels = <ChatSort, String>{
  ChatSort.recent: 'ล่าสุด',
  ChatSort.unreadFirst: 'ยังไม่อ่านก่อน',
  ChatSort.name: 'ชื่อ ก-ฮ',
};

/// When the last message was sent (for the "active within" filter).
enum ChatActiveWithin { any, today, week, month }

const chatActiveLabels = <ChatActiveWithin, String>{
  ChatActiveWithin.any: 'ทุกช่วงเวลา',
  ChatActiveWithin.today: 'วันนี้',
  ChatActiveWithin.week: '7 วัน',
  ChatActiveWithin.month: '30 วัน',
};

/// Everything the list is filtered by. Quick filters combine with AND
/// (e.g. unread + groups = unread group chats).
class ChatListQuery {
  const ChatListQuery({
    this.text = '',
    this.filters = const {},
    this.sort = ChatSort.recent,
    this.activeWithin = ChatActiveWithin.any,
    this.hideMuted = false,
  });

  final String text;
  final Set<ChatFilter> filters;
  final ChatSort sort;
  final ChatActiveWithin activeWithin;
  final bool hideMuted;

  /// Filters chosen in the sheet (badge on the filter icon).
  int get sheetCount => (sort != ChatSort.recent ? 1 : 0) + (activeWithin != ChatActiveWithin.any ? 1 : 0) + (hideMuted ? 1 : 0);

  bool get isDefault => text.isEmpty && filters.isEmpty && sheetCount == 0;

  ChatListQuery copyWith({String? text, Set<ChatFilter>? filters, ChatSort? sort, ChatActiveWithin? activeWithin, bool? hideMuted}) => ChatListQuery(
        text: text ?? this.text,
        filters: filters ?? this.filters,
        sort: sort ?? this.sort,
        activeWithin: activeWithin ?? this.activeWithin,
        hideMuted: hideMuted ?? this.hideMuted,
      );

  /// Tap a chip: "all" clears; dm / groups are exclusive of each other.
  ChatListQuery toggle(ChatFilter f) {
    if (f == ChatFilter.all) return copyWith(filters: const {});
    final next = {...filters};
    if (!next.remove(f)) {
      next.add(f);
      if (f == ChatFilter.dm) next.remove(ChatFilter.groups);
      if (f == ChatFilter.groups) next.remove(ChatFilter.dm);
    }
    return copyWith(filters: next);
  }
}

DateTime? chatLastActivity(Map<String, dynamic> r) =>
    DateTime.tryParse('${r['last_message_at'] ?? r['created_at'] ?? ''}')?.toLocal();

bool _withinActive(Map<String, dynamic> r, ChatActiveWithin w, DateTime now) {
  if (w == ChatActiveWithin.any) return true;
  final t = chatLastActivity(r);
  if (t == null) return false;
  return switch (w) {
    ChatActiveWithin.today => t.year == now.year && t.month == now.month && t.day == now.day,
    ChatActiveWithin.week => now.difference(t) <= const Duration(days: 7),
    ChatActiveWithin.month => now.difference(t) <= const Duration(days: 30),
    ChatActiveWithin.any => true,
  };
}

/// Filter + sort the rooms. [mentionCounts]: unread @mentions per room id.
/// [extraText] adds searchable text per room (e.g. member names).
List<Map<String, dynamic>> applyChatListQuery(
  List<Map<String, dynamic>> rooms,
  ChatListQuery q, {
  String? me,
  Map<String, int> mentionCounts = const {},
  DateTime? now,
}) {
  final t = now ?? DateTime.now();
  final needle = q.text.trim().toLowerCase();
  final out = rooms.where((r) {
    final dm = chatRoomIsDm(r);
    final muted = r['muted'] == true;
    if (q.hideMuted && muted && !q.filters.contains(ChatFilter.muted)) return false;
    for (final f in q.filters) {
      final ok = switch (f) {
        ChatFilter.all => true,
        ChatFilter.unread => chatUnread(r) > 0,
        ChatFilter.mentions => (mentionCounts['${r['id']}'] ?? 0) > 0,
        ChatFilter.dm => dm,
        ChatFilter.groups => !dm,
        ChatFilter.starred => r['starred'] == true,
        ChatFilter.muted => muted,
      };
      if (!ok) return false;
    }
    if (!_withinActive(r, q.activeWithin, t)) return false;
    if (needle.isEmpty) return true;
    final hay = '${chatRoomTitle(r)} ${chatRoomPreview(r, me)} ${r['description'] ?? ''}'.toLowerCase();
    return hay.contains(needle);
  }).toList();

  int byRecent(Map<String, dynamic> a, Map<String, dynamic> b) {
    final ta = chatLastActivity(a), tb = chatLastActivity(b);
    if (ta == null && tb == null) return 0;
    if (ta == null) return 1;
    if (tb == null) return -1;
    return tb.compareTo(ta);
  }

  out.sort((a, b) {
    // Starred stay on top in every order (their own section).
    final sa = a['starred'] == true ? 0 : 1, sb = b['starred'] == true ? 0 : 1;
    if (sa != sb) return sa - sb;
    switch (q.sort) {
      case ChatSort.recent:
        return byRecent(a, b);
      case ChatSort.unreadFirst:
        final ua = chatUnread(a) > 0 ? 0 : 1, ub = chatUnread(b) > 0 ? 0 : 1;
        return ua != ub ? ua - ub : byRecent(a, b);
      case ChatSort.name:
        return chatRoomTitle(a).toLowerCase().compareTo(chatRoomTitle(b).toLowerCase());
    }
  });
  return out;
}

/// Unread @mentions per room from `GET /api/chat/mentions`: a mention counts
/// while its message is newer than the room's read cursor.
Map<String, int> chatUnreadMentionCounts(List<Map<String, dynamic>> mentions, List<Map<String, dynamic>> rooms) {
  final lastRead = <String, int>{};
  for (final r in rooms) {
    // Nothing unread → every mention there is read too.
    final v = chatUnread(r) == 0 ? 1 << 52 : int.tryParse('${r['my_last_read_message_id'] ?? ''}');
    if (v != null) lastRead['${r['id']}'] = v;
  }
  final out = <String, int>{};
  for (final m in mentions) {
    final msg = m['message'] is Map ? m['message'] as Map : const {};
    final roomId = '${msg['room_id'] ?? (m['room'] is Map ? (m['room'] as Map)['id'] : '')}';
    final id = int.tryParse('${msg['id'] ?? ''}');
    if (id == null || roomId.isEmpty) continue;
    final read = lastRead[roomId];
    if (read != null && id <= read) continue;
    out[roomId] = (out[roomId] ?? 0) + 1;
  }
  return out;
}
