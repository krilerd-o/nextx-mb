/// Pure helpers to apply realtime chat events to a loaded message list.
library;

int _order(Map<String, dynamic> m) => int.tryParse(m['id']?.toString() ?? '') ?? 0;

/// Inserts or replaces [msg] (by id), keeping ascending id order.
/// Existing sender fields are kept when the event omits them.
List<Map<String, dynamic>> upsertChatMessage(List<Map<String, dynamic>> list, Map<String, dynamic> msg) {
  final id = msg['id']?.toString();
  if (id == null || id.isEmpty) return list;
  final out = [...list];
  final i = out.indexWhere((m) => m['id']?.toString() == id);
  if (i >= 0) {
    out[i] = {...out[i], ...msg};
  } else {
    out.add(msg);
    out.sort((a, b) => _order(a).compareTo(_order(b)));
  }
  return out;
}

List<Map<String, dynamic>> removeChatMessage(List<Map<String, dynamic>> list, String? id) {
  if (id == null) return list;
  return list.where((m) => m['id']?.toString() != id).toList();
}

/// Adds sender names to a realtime message by reusing what earlier messages from the same user carry.
Map<String, dynamic> fillChatSender(Map<String, dynamic> msg, List<Map<String, dynamic>> known) {
  if ((msg['first_name'] ?? msg['last_name']) != null) return msg;
  final uid = msg['user_id']?.toString();
  for (final m in known.reversed) {
    if (m['user_id']?.toString() == uid && (m['first_name'] ?? m['last_name']) != null) {
      return {...msg, 'first_name': m['first_name'], 'last_name': m['last_name']};
    }
  }
  return msg;
}

/// Applies a `read_receipt` socket event: user [userId] has read up to [messageId].
Map<String, List<String>> applyReadReceipt(
  Map<String, List<String>> readers,
  List<Map<String, dynamic>> messages,
  String userId,
  String messageId,
) {
  final upTo = int.tryParse(messageId) ?? 0;
  final out = {for (final e in readers.entries) e.key: [...e.value]};
  for (final m in messages) {
    final id = m['id']?.toString();
    if (id == null || (int.tryParse(id) ?? 0) > upTo) continue;
    final list = out[id] ??= [];
    if (!list.contains(userId)) list.add(userId);
  }
  return out;
}

/// How many other people have read my latest message (shown under it).
int readCountForLastOwn(List<Map<String, dynamic>> messages, Map<String, List<String>> readers, String? me) {
  for (final m in messages.reversed) {
    if (isOwnChatMessage(m, me)) {
      final ids = readers[m['id']?.toString()] ?? const [];
      return ids.where((u) => u != me).length;
    }
  }
  return 0;
}

/// Reactions in either the `reaction_summary` (Mongo chat) or `reactions` shape.
List<Map<String, dynamic>> chatReactions(Map<String, dynamic> m) {
  final raw = m['reaction_summary'] ?? m['reactions'];
  if (raw is! List) return const [];
  return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

/// A message I wrote myself. Webhook / API bots post under their creator's
/// account (`user_id` = me, `app` set): those are not mine — they count as
/// unread, sit on the left with the bot's name and can't be edited as mine.
bool isOwnChatMessage(Map<String, dynamic> m, String? myUserId) =>
    myUserId != null && myUserId.isNotEmpty && m['user_id']?.toString() == myUserId && m['app'] is! Map;

/// A reply arrived in a thread I am not looking at: bump its root's reply count,
/// last-reply time and participants, and — when I follow the thread (I wrote the
/// root or replied before) and the reply is not mine — its unread count.
List<Map<String, dynamic>> bumpChatThreadRoot(List<Map<String, dynamic>> messages, Map<String, dynamic> reply, String? me) {
  final root = reply['thread_root_id']?.toString();
  if (root == null || root.isEmpty || root == 'null') return messages;
  final mine = isOwnChatMessage(reply, me);
  return [
    for (final m in messages)
      if ('${m['id']}' != root)
        m
      else
        () {
          final ids = [...(m['thread_participant_ids'] is List ? m['thread_participant_ids'] as List : const [])];
          final follows = me != null && ('${m['user_id']}' == me || ids.any((x) => '$x' == me));
          final uid = reply['user_id'];
          return {
            ...m,
            'thread_reply_count': (int.tryParse('${m['thread_reply_count'] ?? 0}') ?? 0) + 1,
            'thread_last_reply_at': reply['created_at'] ?? DateTime.now().toUtc().toIso8601String(),
            'thread_participant_ids': [if (uid != null && !ids.any((x) => '$x' == '$uid')) uid, ...ids],
            if (follows && !mine) 'thread_unread_count': (int.tryParse('${m['thread_unread_count'] ?? 0}') ?? 0) + 1,
          };
        }(),
  ];
}

/// I opened a thread: its root has nothing unread.
List<Map<String, dynamic>> clearChatThreadUnread(List<Map<String, dynamic>> messages, String rootId) => [
      for (final m in messages) '${m['id']}' == rootId && m['thread_unread_count'] != null ? {...m, 'thread_unread_count': 0} : m,
    ];
