import '../../core/chat_format.dart';

/// Each sidebar section shows this many rooms first (most used), the rest behind "แสดงเพิ่มเติม".
const campSectionTop = 10;

double _visit(Map<String, dynamic> r) => (r['visit_score'] is num) ? (r['visit_score'] as num).toDouble() : double.tryParse('${r['visit_score'] ?? ''}') ?? 0;

DateTime _last(Map<String, dynamic> r) => DateTime.tryParse('${r['last_message_at'] ?? r['last_activity_at'] ?? r['updated_at'] ?? ''}') ?? DateTime.fromMillisecondsSinceEpoch(0);

/// Most used first (server frecency `visit_score`), then latest activity, then name — same order as the web sidebar.
List<Map<String, dynamic>> campSortFrequent(List<Map<String, dynamic>> rooms) {
  final out = [...rooms];
  out.sort((a, b) {
    final v = _visit(b).compareTo(_visit(a));
    if (v != 0) return v;
    final t = _last(b).compareTo(_last(a));
    if (t != 0) return t;
    return chatRoomTitle(a).compareTo(chatRoomTitle(b));
  });
  return out;
}

/// The rooms a section shows: the [top] most used, plus — while folded — the open room and
/// unread rooms (never hidden). [hidden] is what "แสดงเพิ่มเติม (N)" counts.
({List<Map<String, dynamic>> shown, int hidden}) campSectionRooms(
  List<Map<String, dynamic>> rooms, {
  bool expanded = false,
  String? selectedId,
  int top = campSectionTop,
}) {
  final byUse = campSortFrequent(rooms);
  if (byUse.length <= top) return (shown: byUse, hidden: 0);
  final head = byUse.take(top).toList();
  final rest = byUse.skip(top).toList();
  if (expanded) return (shown: [...head, ...rest], hidden: 0);
  final keep = [
    for (final r in rest)
      if ('${r['id']}' == selectedId || (chatUnread(r) > 0 && r['muted'] != true)) r,
  ];
  return (shown: [...head, ...keep], hidden: rest.length - keep.length);
}

/// One custom sidebar section (shared with the web: `GET/PUT /api/chat/sidebar`).
class CampSection {
  CampSection({required this.id, required this.name, this.emoji, List<String>? roomIds}) : roomIds = roomIds ?? [];
  final String id;
  String name;
  String? emoji;
  List<String> roomIds;

  factory CampSection.fromJson(Map<String, dynamic> j) => CampSection(
    id: '${j['id']}',
    name: '${j['name'] ?? ''}',
    emoji: (j['emoji'] == null || '${j['emoji']}'.isEmpty) ? null : '${j['emoji']}',
    roomIds: [for (final r in (j['room_ids'] is List ? j['room_ids'] as List : const [])) '$r'],
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'emoji': emoji,
    'room_ids': [for (final r in roomIds) int.tryParse(r) ?? r],
  };
}

/// The whole sidebar config; unknown keys from the server are kept so the app never drops web settings.
class CampSidebarConfig {
  CampSidebarConfig(this.raw) : sections = [for (final s in (raw['sections'] is List ? raw['sections'] as List : const [])) if (s is Map) CampSection.fromJson(Map<String, dynamic>.from(s))];
  final Map<String, dynamic> raw;
  final List<CampSection> sections;

  Set<String> get expanded => {for (final k in (raw['expanded'] is List ? raw['expanded'] as List : const [])) '$k'};

  Map<String, dynamic> toJson({Set<String>? expanded}) => {
    ...raw,
    'sections': [for (final s in sections) s.toJson()],
    'expanded': [...(expanded ?? this.expanded)],
  };

  /// A new section id the server accepts (`[a-z0-9_-]{1,40}`).
  static String newId() => 's${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';

  /// Puts [roomIds] in [target] only (a room lives in one section).
  void placeRooms(CampSection target, Iterable<String> roomIds) {
    final ids = roomIds.toSet();
    for (final s in sections) {
      if (s != target) s.roomIds.removeWhere(ids.contains);
    }
    target.roomIds = [...target.roomIds.where((r) => !ids.contains(r)), ...ids];
  }

  void removeRoom(String roomId) {
    for (final s in sections) {
      s.roomIds.remove(roomId);
    }
  }

  CampSection? sectionOf(String roomId) {
    for (final s in sections) {
      if (s.roomIds.contains(roomId)) return s;
    }
    return null;
  }
}

/// Sidebar groups like the web: custom sections first (a starred room stays under Starred),
/// then starred / channels / direct messages for the rest.
({List<(CampSection, List<Map<String, dynamic>>)> custom, List<Map<String, dynamic>> starred, List<Map<String, dynamic>> channels, List<Map<String, dynamic>> dms})
campGroupRooms(List<Map<String, dynamic>> rooms, CampSidebarConfig? cfg) {
  final byId = {for (final r in rooms) '${r['id']}': r};
  final placed = <String>{};
  final custom = <(CampSection, List<Map<String, dynamic>>)>[];
  for (final s in cfg?.sections ?? const <CampSection>[]) {
    final list = <Map<String, dynamic>>[];
    for (final id in s.roomIds) {
      final r = byId[id];
      if (r != null && r['starred'] != true && placed.add(id)) list.add(r);
    }
    custom.add((s, list));
  }
  final rest = [
    for (final r in rooms)
      if (!placed.contains('${r['id']}')) r,
  ];
  bool dm(Map<String, dynamic> r) => chatRoomIsDm(r) || r['room_type'] == 'mpim';
  return (
    custom: custom,
    starred: [for (final r in rest) if (r['starred'] == true) r],
    channels: [for (final r in rest) if (r['starred'] != true && !dm(r)) r],
    dms: [for (final r in rest) if (r['starred'] != true && dm(r)) r],
  );
}
