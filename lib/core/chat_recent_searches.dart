import 'package:shared_preferences/shared_preferences.dart';

/// Chat searches I ran, newest first, kept on the phone (per business).
class ChatRecentSearches {
  ChatRecentSearches(this.scope);

  /// Business scope: another business keeps its own list.
  final String scope;

  static const max = 8;
  String get _key => 'chat_recent_searches_v1_$scope';

  /// [q] first, no repeats (case-insensitive), at most [max]. Blank / 1 letter → unchanged.
  static List<String> push(List<String> list, String q) {
    final t = q.trim();
    if (t.length < 2) return list;
    return [t, ...list.where((r) => r.toLowerCase() != t.toLowerCase())].take(max).toList();
  }

  Future<List<String>> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return p.getStringList(_key) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<String> list) async {
    try {
      final p = await SharedPreferences.getInstance();
      list.isEmpty ? await p.remove(_key) : await p.setStringList(_key, list);
    } catch (_) {}
  }
}
