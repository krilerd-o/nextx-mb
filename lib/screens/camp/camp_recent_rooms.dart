import 'package:shared_preferences/shared_preferences.dart';

/// Rooms I opened in Camp on this phone, newest first (per business) — the
/// "เพิ่งเปิดล่าสุด" list on the search tab and the history button.
class CampRecentRooms {
  CampRecentRooms._();
  static final instance = CampRecentRooms._();

  static const max = 20;
  String _key(String scope) => 'camp_recent_rooms_v1_$scope';

  final Map<String, List<String>> _mem = {};

  /// [id] first, no repeats, at most [max].
  static List<String> push(List<String> list, String id) => [id, ...list.where((x) => x != id)].take(max).toList();

  Future<List<String>> load(String scope) async {
    final m = _mem[scope];
    if (m != null) return m;
    try {
      final p = await SharedPreferences.getInstance();
      return _mem[scope] = p.getStringList(_key(scope)) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> add(String scope, String id) async {
    final next = push(await load(scope), id);
    _mem[scope] = next;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_key(scope), next);
    } catch (_) {}
  }

  /// Known rooms in "last opened" order; rooms never opened here follow by
  /// how often they are used (`visit_score`).
  static List<Map<String, dynamic>> order(List<Map<String, dynamic>> rooms, List<String> recent, {int limit = 12}) {
    final byId = {for (final r in rooms) '${r['id']}': r};
    final out = <Map<String, dynamic>>[
      for (final id in recent)
        if (byId[id] != null) byId[id]!,
    ];
    if (out.length < limit) {
      final rest = [for (final r in rooms) if (!recent.contains('${r['id']}') && (num.tryParse('${r['visit_score'] ?? ''}') ?? 0) > 0) r]
        ..sort((a, b) => (num.tryParse('${b['visit_score']}') ?? 0).compareTo(num.tryParse('${a['visit_score']}') ?? 0));
      out.addAll(rest);
    }
    return out.take(limit).toList();
  }
}
