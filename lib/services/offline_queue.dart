import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'offline_checkin_queue_v1';

/// Field actions (activity check-in) saved while offline and replayed later.
/// Other features keep their own list under another [storageKey] (e.g. chat's outbox).
class OfflineQueue {
  OfflineQueue([this.storageKey = _key]);

  final String storageKey;

  /// Number of check-in items waiting, for the "pending sync" banner.
  static final ValueNotifier<int> pending = ValueNotifier<int>(0);

  void _count(int n) {
    if (storageKey == _key) pending.value = n;
  }

  Future<List<Map<String, dynamic>>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) {
      _count(0);
      return [];
    }
    final decoded = jsonDecode(raw);
    final list = decoded is List
        ? decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
    _count(list.length);
    return list;
  }

  Future<void> enqueue(Map<String, dynamic> item) async {
    final list = await load();
    list.add({...item, 'queued_at': DateTime.now().toIso8601String()});
    await save(list);
  }

  Future<void> save(List<Map<String, dynamic>> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, jsonEncode(items));
    _count(items.length);
  }
}
