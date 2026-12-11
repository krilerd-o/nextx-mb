/// Pure rules of the Slack-style chat (no widgets): badges, home sections, group-DM names,
/// optimistic send (outbox), permalinks, emoji shortcodes, time presets, Block Kit text.
library;

import 'dart:math';

import 'chat_format.dart';

// ---- badges ------------------------------------------------------------------

int _int(dynamic v) => int.tryParse('${v ?? ''}') ?? 0;

/// Number on a room row: DMs count every unread message, channels only @mentions of me.
/// A muted DM shows no number (it is still bold while unread).
int chatRoomBadge(Map<String, dynamic> room) {
  if (chatRoomIsDirect(room)) return room['muted'] == true ? 0 : _int(room['unread_count']);
  return _int(room['mention_count']);
}

/// Bold row: something new that is not muted (a mention always counts).
bool chatRoomBold(Map<String, dynamic> room) {
  if (_int(room['mention_count']) > 0) return true;
  return room['muted'] != true && _int(room['unread_count']) > 0;
}

bool chatRoomArchived(Map<String, dynamic> room) {
  final a = room['archived_at'] ?? room['archived'];
  return a == true || (a is String && a.isNotEmpty && a != 'null');
}

/// Visible on the list: not hidden by me (the server unhides a room when someone writes).
bool chatRoomVisible(Map<String, dynamic> room) => room['hidden'] != true;

/// Badge of the "DMs" tab: unread direct messages that are not muted.
int chatDmTabBadge(Iterable<Map<String, dynamic>> rooms) =>
    rooms.where((r) => chatRoomIsDirect(r) && chatRoomVisible(r)).fold(0, (n, r) => n + chatRoomBadge(r));

/// Badge of the "Home" tab: mentions in channels.
int chatHomeTabBadge(Iterable<Map<String, dynamic>> rooms) =>
    rooms.where((r) => !chatRoomIsDirect(r) && chatRoomVisible(r)).fold(0, (n, r) => n + chatRoomBadge(r));

// ---- group DM names ----------------------------------------------------------------

/// "Ann, Bo, Cee" from `mpim_user_ids` (the other people) and a user-id → name map.
String chatMpimTitle(Map<String, dynamic> room, Map<String, String> names, {int max = 4}) {
  final ids = room['mpim_user_ids'] is List ? (room['mpim_user_ids'] as List).map((e) => '$e').toList() : const <String>[];
  if (ids.isEmpty) return chatRoomTitle(room);
  final shown = [for (final id in ids.take(max)) names[id] ?? 'User #$id'];
  final more = ids.length - shown.length;
  return more > 0 ? '${shown.join(', ')} +$more' : shown.join(', ');
}

/// Gives group DMs a `display_name` from their members' names (kept when no names are known).
List<Map<String, dynamic>> chatNameMpims(List<Map<String, dynamic>> rooms, Map<String, String> names) => [
      for (final r in rooms)
        r['room_type'] == 'mpim' && r['mpim_user_ids'] is List && names.isNotEmpty ? {...r, 'display_name': chatMpimTitle(r, names)} : r,
    ];

// ---- home sections -----------------------------------------------------------------

class ChatSection {
  const ChatSection(this.key, this.title, this.rooms, {this.emoji, this.custom = false});
  final String key;
  final String title;
  final String? emoji;
  final bool custom;
  final List<Map<String, dynamic>> rooms;
}

/// Home sections like Slack's sidebar: starred · my custom sections · channels · direct messages.
/// A room is in one section only (starred wins, then the first custom section that lists it).
/// [unreadOnly] keeps rooms with something new; empty sections are dropped (except channels / DMs
/// when nothing is filtered, so their "+" stays reachable).
List<ChatSection> chatHomeSections(List<Map<String, dynamic>> rooms, Map<String, dynamic>? sidebar, {bool unreadOnly = false}) {
  final visible = chatSortRooms(rooms.where(chatRoomVisible).where((r) => !unreadOnly || chatRoomBold(r) || chatRoomBadge(r) > 0).toList());
  final used = <String>{};
  final out = <ChatSection>[];
  final starred = [for (final r in visible) if (r['starred'] == true) r];
  used.addAll(starred.map((r) => '${r['id']}'));
  if (starred.isNotEmpty) out.add(ChatSection('starred', 'ติดดาว', starred));
  final sections = sidebar?['sections'] is List ? (sidebar!['sections'] as List).whereType<Map>() : const <Map>[];
  for (final s in sections) {
    final ids = (s['room_ids'] is List ? s['room_ids'] as List : const []).map((e) => '$e').toSet();
    final list = [for (final r in visible) if (ids.contains('${r['id']}') && !used.contains('${r['id']}')) r];
    used.addAll(list.map((r) => '${r['id']}'));
    if (list.isEmpty && unreadOnly) continue;
    out.add(ChatSection('custom:${s['id']}', '${s['name'] ?? ''}', list, emoji: s['emoji']?.toString(), custom: true));
  }
  final channels = [for (final r in visible) if (!used.contains('${r['id']}') && !chatRoomIsDirect(r)) r];
  final dms = [for (final r in visible) if (!used.contains('${r['id']}') && chatRoomIsDirect(r)) r];
  if (channels.isNotEmpty || !unreadOnly) out.add(ChatSection('channels', 'แชนแนล', channels));
  if (dms.isNotEmpty || !unreadOnly) out.add(ChatSection('dms', 'ข้อความส่วนตัว', dms));
  return out;
}

// ---- optimistic send (outbox) ------------------------------------------------------

final _rand = Random();

/// Id the client gives a message so a retry is not sent twice (≤ 64 chars).
String newChatClientMsgId({DateTime? now}) {
  final t = (now ?? DateTime.now()).microsecondsSinceEpoch.toRadixString(36);
  final r = List.generate(8, (_) => _rand.nextInt(36).toRadixString(36)).join();
  return 'm-$t-$r';
}

/// States of an outbox item: being sent, waiting for the network, rejected by the server.
const chatOutboxSending = 'sending';
const chatOutboxQueued = 'queued';
const chatOutboxFailed = 'failed';

/// Local stand-in bubble for an outbox item (`id` = `local:<client id>`).
Map<String, dynamic> chatPendingMessage(Map<String, dynamic> item, {String? me}) => {
      'id': 'local:${item['client_msg_id']}',
      'client_msg_id': item['client_msg_id'],
      'room_id': item['room_id'],
      'user_id': me ?? item['user_id'],
      'body': item['body'] ?? '',
      'created_at': item['created_at'],
      'thread_root_id': item['thread_root_id'],
      'reply_to_id': item['reply_to_id'],
      if (item['reply_to'] != null) 'reply_to': item['reply_to'],
      'attachments': item['attachments'] ?? const [],
      '_local': true,
      '_state': item['state'] ?? chatOutboxSending,
      if (item['error'] != null) '_error': item['error'],
    };

bool chatIsLocal(Map<String, dynamic> m) => m['_local'] == true || '${m['id']}'.startsWith('local:');

/// A server message (send response or `new_message`) replaces the pending bubble with the same
/// `client_msg_id`, then is upserted by id — the bubble never shows twice.
List<Map<String, dynamic>> chatApplyEcho(List<Map<String, dynamic>> list, Map<String, dynamic> msg, List<Map<String, dynamic>> Function(List<Map<String, dynamic>>, Map<String, dynamic>) upsert) {
  final cid = msg['client_msg_id']?.toString();
  final rest = cid == null || cid.isEmpty ? list : [for (final m in list) if (!(chatIsLocal(m) && m['client_msg_id']?.toString() == cid)) m];
  return upsert(rest, msg);
}

/// Outbox items of one room (top level or one thread), oldest first.
List<Map<String, dynamic>> chatOutboxFor(Iterable<Map<String, dynamic>> items, String roomId, {String? threadRootId}) => [
      for (final i in items)
        if ('${i['room_id']}' == roomId && (i['thread_root_id']?.toString() ?? '') == (threadRootId ?? '')) i,
    ];

/// Network trouble (send again later) vs. a server answer (show "Not sent").
bool chatIsNetworkError(Object e) {
  final s = e.toString();
  return s.startsWith('ApiException(0)') || s.contains('SocketException');
}

/// "Mark unread" from [messageId]: my new last-read message (the server's answer, else the
/// message just before it in [messages], else the id just below it).
String? chatLastReadBefore(List<Map<String, dynamic>> messages, String messageId, {String? serverLastRead}) {
  final s = serverLastRead?.trim();
  if (s != null && s.isNotEmpty && s != 'null') return s;
  final i = messages.indexWhere((m) => '${m['id']}' == messageId);
  for (var j = i - 1; j >= 0; j--) {
    final id = '${messages[j]['id'] ?? ''}';
    if (int.tryParse(id) != null) return id;
  }
  final n = int.tryParse(messageId);
  return n == null ? null : '${n - 1}';
}

// ---- links -------------------------------------------------------------------------

/// Room id → name, filled whenever a room list loads (link chips, `#channel` autocomplete).
final Map<String, String> chatRoomNameCache = {};

void chatRememberRooms(Iterable<Map<String, dynamic>> rooms) {
  for (final r in rooms) {
    final id = r['id']?.toString();
    if (id != null) chatRoomNameCache[id] = chatRoomTitle(r);
  }
}

/// `#name` picked in the composer → a link to that channel, so it opens on web and mobile.
String chatEncodeChannelLinks(String text, Map<String, String> roomIdByName, String origin) {
  var out = text;
  final names = roomIdByName.keys.toList()..sort((a, b) => b.length.compareTo(a.length));
  final o = origin.replaceAll(RegExp(r'/+$'), '');
  for (final n in names) {
    out = out.replaceAll('#$n', '$o/camp?room=${roomIdByName[n]}');
  }
  return out;
}

/// Internal room links in rendered HTML show as `#room name` instead of the raw URL.
String chatPrettyRoomLinks(String html, Map<String, String> names) => html.replaceAllMapped(
      RegExp(r'<a href="([^"]*?/camp\?room=(\d+))">\1</a>'),
      (m) => names[m[2]] == null ? m[0]! : '<a href="${m[1]}">#${names[m[2]]}</a>',
    );

/// Web link to a message: `/camp?room=<room>&mid=<message>[&thread=<root>]`.
String chatPermalink(String origin, String roomId, String messageId, {String? threadRootId}) {
  final o = origin.replaceAll(RegExp(r'/+$'), '');
  final thread = threadRootId != null && threadRootId.isNotEmpty && threadRootId != messageId ? '&thread=$threadRootId' : '';
  return '$o/camp?room=$roomId&mid=$messageId$thread';
}

/// Room / message / thread of an internal chat link (`/camp?room=…`, `/community-chat?room=…`, `/chat/<id>`).
({String roomId, String? messageId, String? threadRootId})? parseChatLink(String? url) {
  final raw = (url ?? '').trim();
  if (raw.isEmpty) return null;
  final uri = Uri.tryParse(raw.startsWith('/') ? 'http://local.nx$raw' : raw);
  if (uri == null) return null;
  final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  String? clean(String? v) => v == null || v.trim().isEmpty || v == 'null' ? null : v.trim();
  final q = uri.queryParameters;
  String? room;
  if (segs.isNotEmpty && (segs.first == 'camp' || segs.first == 'community-chat')) room = clean(q['room']);
  if (segs.length == 2 && segs.first == 'chat') room = clean(segs[1]);
  if (room == null) return null;
  return (roomId: room, messageId: clean(q['mid']), threadRootId: clean(q['thread']));
}

/// Internal message links in a message body (only links to this server, [origin]).
List<({String roomId, String? messageId, String? threadRootId})> chatInternalLinks(String? body, String origin) {
  final host = Uri.tryParse(origin)?.host ?? '';
  if (host.isEmpty) return const [];
  return [
    for (final url in chatLinks(body, max: 3))
      if (Uri.tryParse(url)?.host == host)
        if (parseChatLink(url) case final l? when l.messageId != null) l,
  ];
}

// ---- emoji ---------------------------------------------------------------------------

/// `:shortcode:` → emoji (the common Slack names).
const chatEmojiShortcodes = <String, String>{
  'thumbsup': '👍', '+1': '👍', 'thumbsdown': '👎', '-1': '👎', 'ok_hand': '👌', 'clap': '👏', 'pray': '🙏', 'wave': '👋',
  'raised_hands': '🙌', 'muscle': '💪', 'point_up': '☝️', 'v': '✌️', 'handshake': '🤝', 'eyes': '👀', 'heart': '❤️',
  'orange_heart': '🧡', 'yellow_heart': '💛', 'green_heart': '💚', 'blue_heart': '💙', 'purple_heart': '💜', 'broken_heart': '💔',
  'smile': '😄', 'grin': '😁', 'joy': '😂', 'rofl': '🤣', 'slightly_smiling_face': '🙂', 'wink': '😉', 'blush': '😊',
  'heart_eyes': '😍', 'star_struck': '🤩', 'kissing_heart': '😘', 'yum': '😋', 'thinking_face': '🤔', 'thinking': '🤔',
  'neutral_face': '😐', 'expressionless': '😑', 'smirk': '😏', 'unamused': '😒', 'roll_eyes': '🙄', 'grimacing': '😬',
  'relieved': '😌', 'pensive': '😔', 'sleepy': '😪', 'sleeping': '😴', 'mask': '😷', 'sunglasses': '😎', 'nerd_face': '🤓',
  'confused': '😕', 'worried': '😟', 'open_mouth': '😮', 'astonished': '😲', 'flushed': '😳', 'pleading_face': '🥺',
  'cry': '😢', 'sob': '😭', 'scream': '😱', 'sweat': '😓', 'weary': '😩', 'rage': '😡', 'angry': '😠', 'partying_face': '🥳',
  'tada': '🎉', 'confetti_ball': '🎊', 'fire': '🔥', 'sparkles': '✨', 'star': '⭐', 'star2': '🌟', 'zap': '⚡', 'boom': '💥',
  '100': '💯', 'white_check_mark': '✅', 'heavy_check_mark': '✔️', 'x': '❌', 'warning': '⚠️', 'question': '❓',
  'exclamation': '❗', 'no_entry_sign': '🚫', 'rocket': '🚀', 'trophy': '🏆', 'dart': '🎯', 'bulb': '💡', 'memo': '📝',
  'pushpin': '📌', 'paperclip': '📎', 'calendar': '📅', 'chart_with_upwards_trend': '📈', 'bell': '🔔', 'mega': '📣',
  'phone': '📞', 'computer': '💻', 'coffee': '☕', 'beer': '🍺', 'pizza': '🍕', 'cake': '🍰', 'gift': '🎁', 'house': '🏠',
  'car': '🚗', 'alarm_clock': '⏰', 'hourglass': '⌛', 'lock': '🔒', 'key': '🔑', 'mag': '🔍', 'see_no_evil': '🙈',
  'dog': '🐶', 'cat': '🐱', 'sunny': '☀️', 'rainbow': '🌈', 'moneybag': '💰', 'saluting_face': '🫡', 'heart_hands': '🫶',
};

/// Shortcodes starting with (then containing) [query], at most [max].
List<({String code, String emoji})> chatEmojiSuggestions(String query, {int max = 8}) {
  final q = query.toLowerCase();
  if (q.length < 2) return const [];
  final starts = <({String code, String emoji})>[];
  final contains = <({String code, String emoji})>[];
  final seen = <String>{};
  for (final e in chatEmojiShortcodes.entries) {
    if (e.key.startsWith(q)) {
      if (seen.add(e.value)) starts.add((code: e.key, emoji: e.value));
    } else if (e.key.contains(q)) {
      contains.add((code: e.key, emoji: e.value));
    }
  }
  for (final c in contains) {
    if (seen.add(c.emoji)) starts.add(c);
  }
  return starts.take(max).toList();
}

/// `:fire:` typed in a message → 🔥 (unknown codes stay as typed).
String chatReplaceShortcodes(String text) => text.replaceAllMapped(RegExp(r':([a-z0-9_+-]{1,40}):'), (m) => chatEmojiShortcodes[m[1]] ?? m[0]!);

/// Counts one more use of [emoji] (frequently used list, kept on the device).
Map<String, int> chatBumpEmoji(Map<String, int> counts, String emoji) => {...counts, emoji: (counts[emoji] ?? 0) + 1};

/// Most used first, ties keep insertion order; at most [max].
List<String> chatTopEmoji(Map<String, int> counts, {int max = 8}) {
  final keys = counts.keys.toList();
  final order = {for (var i = 0; i < keys.length; i++) keys[i]: i};
  keys.sort((a, b) {
    final c = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
    return c != 0 ? c : order[a]!.compareTo(order[b]!);
  });
  return keys.take(max).toList();
}

// ---- time presets ------------------------------------------------------------------

DateTime _at(DateTime day, int h, [int m = 0]) => DateTime(day.year, day.month, day.day, h, m);

/// "Remind me": 20 minutes, 1 hour, 3 hours, tomorrow 9:00, next Monday 9:00.
List<({String key, String label, DateTime at})> chatReminderPresets(DateTime now) {
  final tomorrow = now.add(const Duration(days: 1));
  final toMonday = (DateTime.monday - now.weekday + 7) % 7;
  final monday = now.add(Duration(days: toMonday == 0 ? 7 : toMonday));
  return [
    (key: '20m', label: 'อีก 20 นาที', at: now.add(const Duration(minutes: 20))),
    (key: '1h', label: 'อีก 1 ชั่วโมง', at: now.add(const Duration(hours: 1))),
    (key: '3h', label: 'อีก 3 ชั่วโมง', at: now.add(const Duration(hours: 3))),
    (key: 'tomorrow', label: 'พรุ่งนี้ 09:00', at: _at(tomorrow, 9)),
    (key: 'monday', label: 'วันจันทร์หน้า 09:00', at: _at(monday, 9)),
  ];
}

/// Schedule send: later today (if before 17:00), tomorrow 9:00, next Monday 9:00.
List<({String key, String label, DateTime at})> chatSchedulePresets(DateTime now) {
  final tomorrow = now.add(const Duration(days: 1));
  final toMonday = (DateTime.monday - now.weekday + 7) % 7;
  final monday = now.add(Duration(days: toMonday == 0 ? 7 : toMonday));
  return [
    if (now.hour < 17) (key: 'today', label: 'วันนี้ 17:00', at: _at(now, 17)),
    (key: 'tomorrow', label: 'พรุ่งนี้ 09:00', at: _at(tomorrow, 9)),
    (key: 'monday', label: 'วันจันทร์หน้า 09:00', at: _at(monday, 9)),
  ];
}

/// Pause notifications: 30 minutes, 1 hour, until tomorrow 8:00.
List<({String key, String label, DateTime at})> chatDndPresets(DateTime now) => [
      (key: '30m', label: '30 นาที', at: now.add(const Duration(minutes: 30))),
      (key: '1h', label: '1 ชั่วโมง', at: now.add(const Duration(hours: 1))),
      (key: 'tomorrow', label: 'จนถึงพรุ่งนี้ 08:00', at: _at(now.add(const Duration(days: 1)), 8)),
    ];

/// Custom status expiry choices: never, 30 minutes, 1 hour, today (end of day).
List<({String key, String label, DateTime? at})> chatStatusExpiryPresets(DateTime now) => [
      (key: 'never', label: 'ไม่ล้าง', at: null),
      (key: '30m', label: '30 นาที', at: now.add(const Duration(minutes: 30))),
      (key: '1h', label: '1 ชั่วโมง', at: now.add(const Duration(hours: 1))),
      (key: 'today', label: 'วันนี้', at: _at(now, 23, 59)),
    ];

/// Notification levels of a room (`PATCH /rooms/:id/me {notify_level}`).
const chatNotifyLevels = <({String key, String label})>[
  (key: 'all', label: 'ทุกข้อความ'),
  (key: 'mentions', label: 'เฉพาะเมื่อถูกกล่าวถึง'),
  (key: 'none', label: 'ไม่แจ้งเตือน'),
];

/// Do-not-disturb is on until a time in the future.
bool chatDndActive(dynamic dndUntil, {DateTime? now}) {
  final t = DateTime.tryParse('${dndUntil ?? ''}');
  return t != null && t.isAfter(now ?? DateTime.now());
}

// ---- Block Kit (messages from Slack / integrations) -------------------------------------

/// Slack mrkdwn → the composer's markdown: *bold* → **bold**, ~strike~ → ~~strike~~, `<url|text>` → `text (url)`.
String chatMrkdwnToMarkdown(String text) {
  var s = text;
  s = s.replaceAllMapped(RegExp(r'<(https?://[^|>]+)\|([^>]+)>'), (m) => '${m[2]} (${m[1]})');
  s = s.replaceAllMapped(RegExp(r'<(https?://[^>]+)>'), (m) => m[1]!);
  s = s.replaceAllMapped(RegExp(r'<@([A-Z0-9]+)>'), (m) => '@${m[1]}');
  s = s.replaceAllMapped(RegExp(r'<!(here|channel|everyone)>'), (m) => '@${m[1]}');
  s = s.replaceAllMapped(RegExp(r'(^|[\s(])\*(\S(?:[^*\n]*\S)?)\*(?=$|[\s).,!?:])', multiLine: true), (m) => '${m[1]}**${m[2]}**');
  s = s.replaceAllMapped(RegExp(r'(^|[\s(])~(\S(?:[^~\n]*\S)?)~(?=$|[\s).,!?:])', multiLine: true), (m) => '${m[1]}~~${m[2]}~~');
  return s.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');
}

/// The parts of Block Kit the app shows: section (text + fields), context, divider, image, header,
/// buttons as links, and rich_text (see [chatRichTextParagraphs]). Unknown blocks are skipped.
List<Map<String, dynamic>> chatParseBlocks(dynamic blocks, {Map<String, String> userNames = const {}}) {
  if (blocks is! List) return const [];
  String text(dynamic t) {
    if (t is Map) {
      final s = '${t['text'] ?? ''}';
      return t['type'] == 'mrkdwn' ? chatMrkdwnToMarkdown(s) : s;
    }
    return t is String ? t : '';
  }

  final out = <Map<String, dynamic>>[];
  for (final b in blocks.whereType<Map>()) {
    switch (b['type']) {
      case 'header':
        out.add({'type': 'header', 'text': text(b['text'])});
      case 'section':
        final fields = b['fields'] is List ? [for (final f in b['fields'] as List) text(f)] : const <String>[];
        final acc = b['accessory'];
        out.add({
          'type': 'section',
          'text': text(b['text']),
          if (fields.isNotEmpty) 'fields': fields,
          if (acc is Map && acc['type'] == 'button' && acc['url'] != null) 'button': {'text': text(acc['text']), 'url': '${acc['url']}'},
          if (acc is Map && acc['type'] == 'image' && acc['image_url'] != null) 'image': '${acc['image_url']}',
        });
      case 'context':
        final parts = b['elements'] is List ? [for (final e in b['elements'] as List) if (e is Map && e['type'] != 'image') text(e)] : const <String>[];
        if (parts.isNotEmpty) out.add({'type': 'context', 'text': parts.join(' · ')});
      case 'divider':
        out.add({'type': 'divider'});
      case 'image':
        if (b['image_url'] != null) out.add({'type': 'image', 'url': '${b['image_url']}', 'alt': '${b['alt_text'] ?? ''}', 'title': text(b['title'])});
      case 'actions':
        final buttons = b['elements'] is List
            ? [
                for (final e in b['elements'] as List)
                  if (e is Map && e['type'] == 'button' && e['url'] != null) {'text': text(e['text']), 'url': '${e['url']}'},
              ]
            : const <Map<String, String>>[];
        if (buttons.isNotEmpty) out.add({'type': 'actions', 'buttons': buttons});
      case 'rich_text':
        final paras = chatRichTextParagraphs(b, userNames: userNames);
        if (paras.isNotEmpty) out.add({'type': 'rich_text', 'paragraphs': paras, 'plain': chatRichTextPlain(paras)});
    }
  }
  return out;
}

// ---- Block Kit rich_text ------------------------------------------------------------

/// One styled piece of rich text: plain text, a link, or a mention / emoji chip.
class ChatRichRun {
  const ChatRichRun(this.text, {this.bold = false, this.italic = false, this.strike = false, this.code = false, this.url, this.mention = false});
  final String text;
  final bool bold;
  final bool italic;
  final bool strike;
  final bool code;

  /// A link (tap opens it).
  final String? url;

  /// `@user`, `#channel`, `@here` — shown as a highlighted chip, left out of [chatRichTextPlain].
  final bool mention;

  @override
  bool operator ==(Object other) =>
      other is ChatRichRun &&
      other.text == text &&
      other.bold == bold &&
      other.italic == italic &&
      other.strike == strike &&
      other.code == code &&
      other.url == url &&
      other.mention == mention;

  @override
  int get hashCode => Object.hash(text, bold, italic, strike, code, url, mention);

  @override
  String toString() => 'ChatRichRun($text${bold ? ' b' : ''}${italic ? ' i' : ''}${strike ? ' s' : ''}${code ? ' c' : ''}${url != null ? ' →$url' : ''}${mention ? ' @' : ''})';
}

/// One line-level piece of a rich_text block: a paragraph, a list item, a quote or a code block.
class ChatRichParagraph {
  const ChatRichParagraph(this.kind, this.runs, {this.indent = 0, this.marker});

  /// `section` | `item` | `quote` | `pre`.
  final String kind;
  final List<ChatRichRun> runs;

  /// List nesting (0 = top level).
  final int indent;

  /// `•`, `◦`, `1.`, `a.` … for list items.
  final String? marker;

  String get text => runs.map((r) => r.text).join();
}

String _alpha(int n) {
  var s = '';
  var x = n;
  while (x > 0) {
    x--;
    s = String.fromCharCode(97 + x % 26) + s;
    x ~/= 26;
  }
  return s;
}

String _roman(int n) {
  const vals = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
  const syms = ['m', 'cm', 'd', 'cd', 'c', 'xc', 'l', 'xl', 'x', 'ix', 'v', 'iv', 'i'];
  var x = n, s = '';
  for (var i = 0; i < vals.length; i++) {
    while (x >= vals[i]) {
      s += syms[i];
      x -= vals[i];
    }
  }
  return s;
}

/// List marker like Slack: bullets • ◦ ▪ and numbers 1. a. i. by nesting level.
String chatRichListMarker(String style, int indent, int number) {
  if (style == 'ordered') {
    return switch (indent % 3) { 0 => '$number.', 1 => '${_alpha(number)}.', _ => '${_roman(number)}.' };
  }
  return const ['•', '◦', '▪'][indent % 3];
}

/// Runs of one `rich_text_section` / quote / preformatted element list.
/// [userNames] resolves `user` mentions (id → name); channels use [chatRoomNameCache].
List<ChatRichRun> chatRichRuns(dynamic elements, {Map<String, String> userNames = const {}, bool code = false}) {
  if (elements is! List) return const [];
  final out = <ChatRichRun>[];
  for (final e in elements.whereType<Map>()) {
    final st = e['style'] is Map ? e['style'] as Map : const {};
    bool f(String k) => st[k] == true;
    switch (e['type']) {
      case 'text':
        final t = '${e['text'] ?? ''}';
        if (t.isNotEmpty) out.add(ChatRichRun(t, bold: f('bold'), italic: f('italic'), strike: f('strike'), code: code || f('code')));
      case 'link':
        final url = '${e['url'] ?? ''}';
        final t = '${e['text'] ?? ''}'.isEmpty ? url : '${e['text']}';
        if (t.isNotEmpty) out.add(ChatRichRun(t, bold: f('bold'), italic: f('italic'), strike: f('strike'), code: code || f('code'), url: url.isEmpty ? null : url));
      case 'user':
        final id = '${e['user_id'] ?? ''}';
        out.add(ChatRichRun('@${userNames[id] ?? id}', bold: f('bold'), mention: true));
      case 'usergroup':
        out.add(ChatRichRun('@${e['usergroup_id'] ?? ''}', mention: true));
      case 'channel':
        final id = '${e['channel_id'] ?? ''}';
        out.add(ChatRichRun('#${chatRoomNameCache[id] ?? id}', mention: true));
      case 'broadcast':
        out.add(ChatRichRun('@${e['range'] ?? 'here'}', mention: true));
      case 'emoji':
        final uni = '${e['unicode'] ?? ''}';
        String? fromHex;
        if (uni.isNotEmpty) {
          final cps = [for (final h in uni.split('-')) int.tryParse(h, radix: 16)];
          if (cps.every((c) => c != null && c <= 0x10FFFF)) fromHex = String.fromCharCodes(cps.cast<int>());
        }
        out.add(ChatRichRun(fromHex ?? chatEmojiShortcodes['${e['name']}'] ?? ':${e['name']}:'));
      case 'date':
        final t = '${e['fallback'] ?? ''}';
        if (t.isNotEmpty) out.add(ChatRichRun(t));
    }
  }
  return out;
}

/// A Block Kit `rich_text` block → paragraphs to draw (sections, lists, quotes, code).
List<ChatRichParagraph> chatRichTextParagraphs(Map<dynamic, dynamic> block, {Map<String, String> userNames = const {}}) {
  final els = block['elements'];
  if (els is! List) return const [];
  final out = <ChatRichParagraph>[];
  for (final e in els.whereType<Map>()) {
    switch (e['type']) {
      case 'rich_text_section':
        final runs = chatRichRuns(e['elements'], userNames: userNames);
        if (runs.isNotEmpty) out.add(ChatRichParagraph('section', runs));
      case 'rich_text_quote':
        final runs = chatRichRuns(e['elements'], userNames: userNames);
        if (runs.isNotEmpty) out.add(ChatRichParagraph('quote', runs));
      case 'rich_text_preformatted':
        final runs = chatRichRuns(e['elements'], userNames: userNames, code: true);
        if (runs.isNotEmpty) out.add(ChatRichParagraph('pre', runs));
      case 'rich_text_list':
        final indent = int.tryParse('${e['indent'] ?? 0}') ?? 0;
        final offset = int.tryParse('${e['offset'] ?? 0}') ?? 0;
        final style = '${e['style'] ?? 'bullet'}';
        final items = e['elements'] is List ? (e['elements'] as List).whereType<Map>().toList() : const <Map>[];
        for (var i = 0; i < items.length; i++) {
          final runs = chatRichRuns(items[i]['elements'], userNames: userNames);
          out.add(ChatRichParagraph('item', runs, indent: indent, marker: chatRichListMarker(style, indent, offset + i + 1)));
        }
    }
  }
  return out;
}

/// The words of rich text without mentions (for comparing with the message body).
String chatRichTextPlain(List<ChatRichParagraph> paras) =>
    paras.map((p) => p.runs.where((r) => !r.mention).map((r) => r.text).join()).join('\n');

// Both sides go through the same rules: a link keeps its label (or its URL when bare),
// a Slack date keeps its fallback text, mentions/emoji/markup are dropped.
String _dupKey(String s) => s
    .replaceAllMapped(RegExp(r'<!date\^[^|>]*\|([^>]*)>'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\((https?://[^)\s]+)\)'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'<(https?://[^|>]+)>'), (m) => m[1]!)
    .replaceAll(RegExp(r'<[@#!][^>]*>'), ' ')
    .replaceAll(RegExp(r'@\[\d+:[^\]]*\]'), ' ')
    .replaceAll(RegExp(r':[a-z0-9_+-]{1,40}:'), ' ')
    .replaceAllMapped(RegExp(r'<(https?://[^|>]+)\|([^>]+)>'), (m) => m[2]!)
    .replaceAll(RegExp(r'<[^>]+>'), ' ')
    .replaceAll(RegExp(r'&[a-z]+;'), ' ')
    .replaceAll(RegExp(r'@\S+'), ' ')
    .replaceAll(RegExp(r'#\S+'), ' ')
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// The message body only repeats its rich_text blocks (Slack sends both) → show the blocks only.
bool chatBodyDuplicatesRichText(String? body, List<Map<String, dynamic>> blocks) {
  final rich = [for (final b in blocks) if (b['type'] == 'rich_text') '${b['plain'] ?? ''}'];
  if (rich.isEmpty) return false;
  final a = _dupKey(body ?? '');
  final r = _dupKey(rich.join('\n'));
  return a == r;
}

// ---- People search ---------------------------------------------------------------------------

/// Words of a people search: lower case, leading `@` dropped. `#…` (a channel) → none.
List<String> chatUserSearchWords(String q) {
  var s = q.trim().toLowerCase();
  while (s.startsWith('@')) {
    s = s.substring(1).trimLeft();
  }
  if (s.isEmpty || s.startsWith('#')) return const [];
  return s.split(RegExp(r'\s+'));
}

/// A person matches when every word is in their name, email or username (any order), like the server's
/// one-word-per-column search.
bool chatUserMatchesWords(Map<String, dynamic> u, List<String> words, {String? name, String? email}) {
  if (words.isEmpty) return true;
  final hay = [name ?? '${u['first_name'] ?? ''} ${u['last_name'] ?? ''}', email ?? '${u['email1'] ?? u['email'] ?? ''}', '${u['user_name'] ?? ''}'].join(' ').toLowerCase();
  return words.every(hay.contains);
}

/// Word sent to the server (it searches one word): the last one of 2+ letters, so "somchai jaidee" also asks
/// for "jaidee" when "somchai" alone gave too many people. '' = do not ask.
String chatRemoteUserQuery(String q) {
  final words = chatUserSearchWords(q);
  for (var i = words.length - 1; i >= 0; i--) {
    if (words[i].length >= 2) return words[i];
  }
  return '';
}

/// Ask the server only for a real word (2+ letters) that the loaded list answers poorly.
bool chatShouldAskServerForUsers(String q, int localCount, {int min = 5}) => q.trim().length >= 2 && localCount < min;

/// [a] then the people of [b] not already in [a] (by id).
List<Map<String, dynamic>> chatMergeUsers(List<Map<String, dynamic>> a, List<Map<String, dynamic>> b) {
  final have = {for (final u in a) '${u['id']}'};
  final add = [for (final u in b) if (u['id'] != null && have.add('${u['id']}')) u];
  return add.isEmpty ? a : [...a, ...add];
}
