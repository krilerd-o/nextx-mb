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

  /// Short label for a user's status ("📅 ไม่ว่าง · ประชุมลูกค้า"), or null.
  String? label(String? userId) {
    final p = of(userId);
    if (p == null) return null;
    final type = statusTypes[p['status_type']?.toString()];
    final expired = _past(p['status_expires_at']);
    final msg = expired ? '' : (p['status_message'] ?? '').toString().trim();
    final emoji = emojiOf(userId);
    if (type == null && msg.isEmpty && emoji == null) return null;
    final text = [?type, if (msg.isNotEmpty) msg].join(' · ');
    return [?emoji, if (text.isNotEmpty) text].join(' ');
  }

  /// The status emoji while the status has not expired.
  String? emojiOf(String? userId) {
    final p = of(userId);
    final e = '${p?['status_emoji'] ?? ''}'.trim();
    if (e.isEmpty || _past(p?['status_expires_at'])) return null;
    return e;
  }

  /// Notifications paused until this time (DND), or null.
  DateTime? dndUntil(String? userId) {
    final t = DateTime.tryParse('${of(userId)?['dnd_until'] ?? ''}')?.toLocal();
    return t != null && t.isAfter(DateTime.now()) ? t : null;
  }

  static bool _past(Object? iso) {
    final t = DateTime.tryParse('${iso ?? ''}');
    return t != null && !t.isAfter(DateTime.now());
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

  /// Set my own status; updates the local copy at once. [extra] may hold
  /// `status_emoji`, `status_expires_at`, `dnd_until` (null clears; left out keeps).
  Future<void> setMine(ApiClient api, String myId, {required String status, String? statusType, String? message, Map<String, Object?> extra = const {}}) async {
    await api.setPresence(status: status, statusType: statusType, message: message, extra: extra);
    _byUser[myId] = {...?_byUser[myId], 'status': status, 'status_type': statusType, 'status_message': message, ...extra};
    notifyListeners();
  }

  /// Change only some fields of my status (keeps the rest as saved).
  Future<void> patchMine(ApiClient api, String myId, Map<String, Object?> patch) {
    final now = of(myId) ?? const {};
    final status = '${patch['status'] ?? now['status'] ?? 'online'}';
    final type = patch.containsKey('status_type') ? patch['status_type'] as String? : now['status_type']?.toString();
    final msg = patch.containsKey('status_message') ? patch['status_message'] as String? : now['status_message']?.toString();
    final extra = {for (final e in patch.entries) if (!const {'status', 'status_type', 'status_message'}.contains(e.key)) e.key: e.value};
    return setMine(api, myId, status: status, statusType: type, message: msg, extra: extra);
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
