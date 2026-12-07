import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'realtime_service.dart';

/// Who is online / away and their status (busy, on leave, …), for presence
/// dots in the chat list, Camp and profiles. Loaded once from
/// `GET /api/presence`, then kept fresh by the `presence_updated` socket event.
class ChatPresence extends ChangeNotifier {
  ChatPresence._();
  static final ChatPresence instance = ChatPresence._();

  final Map<String, Map<String, dynamic>> _byUser = {};
  StreamSubscription<RealtimeEvent>? _sub;
  DateTime? _loadedAt;
  Future<void>? _loading;

  /// Status types the web offers (`status_type`) with Thai labels.
  static const statusTypes = <String, String>{
    'busy': 'ไม่ว่าง',
    'sick_leave': 'ลาป่วย',
    'on_leave': 'ลากิจ',
    'vacation': 'ลาพักร้อน',
  };

  Map<String, dynamic>? of(String? userId) => userId == null ? null : _byUser[userId];

  bool isOnline(String? userId) => of(userId)?['status'] == 'online';

  /// Short label for a user's status ("ไม่ว่าง · ประชุมลูกค้า"), or null.
  String? label(String? userId) {
    final p = of(userId);
    if (p == null) return null;
    final type = statusTypes[p['status_type']?.toString()];
    final msg = (p['status_message'] ?? '').toString().trim();
    if (type == null && msg.isEmpty) return null;
    return [?type, if (msg.isNotEmpty) msg].join(' · ');
  }

  /// Load (at most once a minute) and start listening for changes.
  Future<void> ensure(ApiClient api, {bool force = false}) {
    _sub ??= RealtimeService.instance.on('presence_updated').listen((e) {
      final id = e.data['user_id']?.toString();
      if (id == null) return;
      _byUser[id] = {...?_byUser[id], ...e.data};
      notifyListeners();
    });
    final fresh = _loadedAt != null && DateTime.now().difference(_loadedAt!) < const Duration(minutes: 1);
    if (fresh && !force) return Future.value();
    return _loading ??= () async {
      try {
        final all = await api.getPresence();
        _byUser
          ..clear()
          ..addAll(all);
        _loadedAt = DateTime.now();
        notifyListeners();
      } catch (_) {
        // Older servers / no permission: no dots, chat still works.
      } finally {
        _loading = null;
      }
    }();
  }

  /// Set my own status; updates the local copy at once.
  Future<void> setMine(ApiClient api, String myId, {required String status, String? statusType, String? message}) async {
    await api.setPresence(status: status, statusType: statusType, message: message);
    _byUser[myId] = {...?_byUser[myId], 'status': status, 'status_type': statusType, 'status_message': message};
    notifyListeners();
  }

  @visibleForTesting
  void debugSet(Map<String, Map<String, dynamic>> all) {
    _byUser
      ..clear()
      ..addAll(all);
    _loadedAt = DateTime.now();
    notifyListeners();
  }

  @visibleForTesting
  void debugReset() {
    _byUser.clear();
    _loadedAt = null;
  }
}
