// People search in chat pickers: same rules as the web Camp (frontend/src/features/camp/campModel.js).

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
