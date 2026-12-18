import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/approval_queue.dart';
import 'api_client.dart';
import 'app_icon_badge.dart';
import 'realtime_service.dart';

/// Unread count from `GET /api/notifications/summary`
/// (`{ total, by_category }`); older shapes (`unread`, list rows) still work.
int parseUnreadSummary(Map<String, dynamic> summary) {
  for (final key in const ['total', 'unread', 'unread_count']) {
    final v = summary[key];
    if (v is num) return v.toInt();
  }
  var sum = 0;
  for (final row in extractMapList(summary)) {
    sum += (row['unread'] as num?)?.toInt() ?? (row['count'] as num?)?.toInt() ?? 0;
  }
  return sum;
}

/// App-wide unread notification count shared by every bell/badge.
class UnreadNotifications extends ChangeNotifier {
  UnreadNotifications._() {
    _sub = RealtimeService.instance.on('notification').listen((_) => bump());
    // Missed events while the socket was down: re-read the real count.
    _reconnect = RealtimeService.instance.on(RealtimeService.connectedEvent).listen((_) => refreshIfBound());
  }
  static final UnreadNotifications instance = UnreadNotifications._();

  // ignore: unused_field
  late final StreamSubscription<RealtimeEvent> _sub;
  // ignore: unused_field
  late final StreamSubscription<RealtimeEvent> _reconnect;
  int _count = 0;
  ApiClient? _api;

  int get count => _count;

  /// A chat room / customer conversation was opened: its bell rows are read
  /// now (like the web), then the badge shows the server's count again.
  Future<void> markReadByLink(ApiClient api, List<String> paths, String id) async {
    var changed = 0;
    for (final p in paths) {
      try {
        changed += await api.markNotificationsReadByLink(p, linkId: id);
      } catch (e) {
        debugPrint('[unread] read-by-link $p: $e');
      }
    }
    if (changed > 0 || _count > 0) await refresh(api);
  }

  void _set(int v) {
    final next = v < 0 ? 0 : v;
    // The app icon shows the same number (first call sets it even when 0).
    unawaited(AppIconBadge.instance.set(next));
    if (next == _count) return;
    _count = next;
    notifyListeners();
  }

  /// Re-reads the server count. Safe to call often (resume, after login).
  Future<void> refresh(ApiClient api) async {
    _api = api;
    try {
      _set(parseUnreadSummary(await api.getNotificationSummary()));
    } catch (e) {
      debugPrint('[unread] $e');
    }
  }

  Future<void> refreshIfBound() async {
    final api = _api;
    if (api != null) await refresh(api);
  }

  void bump() => _set(_count + 1);

  /// A push arrived while the app is open. `badge` (the server's unread
  /// count) wins; without it count one more — unless the socket is up, whose
  /// `notification` event has counted it already. Pushes about another
  /// business (another Space) leave this Space's count alone.
  void onPush(Map<String, dynamic> data, {String? currentBusinessId, String? currentUserId}) {
    final bid = '${data['business_id'] ?? ''}'.trim();
    if (bid.isNotEmpty && currentBusinessId != null && currentBusinessId.isNotEmpty && bid != currentBusinessId) return;
    // Another account signed in on this phone (Spaces share one push token): its badge is not mine.
    final to = '${data['recipient_user_id'] ?? ''}'.trim();
    if (to.isNotEmpty && currentUserId != null && currentUserId.isNotEmpty && to != currentUserId) return;
    final badge = int.tryParse('${data['badge'] ?? ''}'.trim());
    if (badge != null && badge >= 0) {
      _set(badge);
    } else if (!RealtimeService.instance.connected) {
      bump();
    }
  }
  void markedRead() => _set(_count - 1);
  void clear() => _set(0);
}

/// Items waiting for *my* approval (badge on the "รออนุมัติ" menu).
/// New servers: `/api/approvals/inbox` count (quotations + activities + jobs
/// sent to me). Older servers: quotations waiting on me.
class PendingApprovals extends ChangeNotifier {
  PendingApprovals._() {
    _sub = RealtimeService.instance.on('notification').listen((_) => _soon());
  }
  static final PendingApprovals instance = PendingApprovals._();

  // ignore: unused_field
  late final StreamSubscription<RealtimeEvent> _sub;
  int _count = 0;
  ApiClient? _api;
  String? _userId;
  Timer? _debounce;

  int get count => _count;

  void _soon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () {
      final api = _api;
      if (api != null) refresh(api, userId: _userId);
    });
  }

  Future<void> refresh(ApiClient api, {String? userId}) async {
    _api = api;
    _userId = userId ?? _userId;
    var n = 0;
    try {
      final inbox = await api.getApprovalInbox();
      n = int.tryParse('${inbox['count'] ?? ''}') ??
          [for (final k in ['quotations', 'activities', 'jobs']) (inbox[k] is List ? (inbox[k] as List).length : 0)].fold(0, (a, b) => a + b);
    } catch (_) {
      try {
        final rows = await api.getPendingQuotationApprovals();
        n = rows.where((r) => isAwaitingMyApproval(r, _userId)).length;
      } catch (e) {
        debugPrint('[approvals] $e');
        return;
      }
    }
    if (n != _count) {
      _count = n;
      notifyListeners();
    }
  }

  void clear() {
    _count = 0;
    notifyListeners();
  }
}


/// Unread customer messages in Omni Chat (menu row + bottom tab badge). Server count from
/// `GET /api/menu-counts` (`social-platform`), refreshed when a customer chat changes.
class OmniUnread extends ChangeNotifier {
  OmniUnread._() {
    _subs = [
      RealtimeService.instance.on('social:conversation_updated').listen((_) => _soon()),
      RealtimeService.instance.on('notification').listen((_) => _soon()),
    ];
  }
  static final OmniUnread instance = OmniUnread._();

  // ignore: unused_field
  late final List<StreamSubscription<RealtimeEvent>> _subs;
  int _count = 0;
  ApiClient? _api;
  Timer? _debounce;

  int get count => _count;

  void _soon() {
    if (_api == null) return; // not signed in / no Omni Chat yet
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1500), () {
      final api = _api;
      if (api != null) refresh(api);
    });
  }

  @visibleForTesting
  void reset() {
    _debounce?.cancel();
    _api = null;
    _count = 0;
  }

  /// Re-read soon (a chat was opened / marked read).
  void refreshSoon() => _soon();

  Future<void> refresh(ApiClient api) async {
    _api = api;
    try {
      set(await api.getOmniUnreadCount());
    } catch (e) {
      debugPrint('[omni-unread] $e');
    }
  }

  @visibleForTesting
  void set(int v) {
    final next = v < 0 ? 0 : v;
    if (next == _count) return;
    _count = next;
    notifyListeners();
  }
}


/// Unread team-chat messages (Team Chat and Camp share rooms), from
/// `/api/menu-counts`. Re-read on chat notifications and room updates.
class ChatUnread extends ChangeNotifier {
  ChatUnread._() {
    _subs = [
      RealtimeService.instance.on('notification').listen((_) => _soon()),
      RealtimeService.instance.on('room_updated').listen((_) => _soon()),
      RealtimeService.instance.on('new_message').listen((_) => _soon()),
      RealtimeService.instance.on('read_receipt').listen((_) => _soon()),
    ];
  }
  static final ChatUnread instance = ChatUnread._();

  // ignore: unused_field
  late final List<StreamSubscription<RealtimeEvent>> _subs;
  int _count = 0;
  ApiClient? _api;
  Timer? _debounce;

  int get count => _count;

  void _soon() {
    if (_api == null) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1500), () {
      final api = _api;
      if (api != null) refresh(api);
    });
  }

  @visibleForTesting
  void reset() {
    _debounce?.cancel();
    _api = null;
    _count = 0;
  }

  /// Re-read soon (a room was opened / marked read).
  void refreshSoon() => _soon();

  Future<void> refresh(ApiClient api) async {
    _api = api;
    try {
      set(await api.getChatUnreadCount());
    } catch (e) {
      debugPrint('[chat-unread] $e');
    }
  }

  @visibleForTesting
  void set(int v) {
    final next = v < 0 ? 0 : v;
    if (next == _count) return;
    _count = next;
    notifyListeners();
  }
}

/// Live count shown on a menu row ([MenuItemDef.id]), or null when the row has none.
({Listenable listenable, int Function() count})? menuItemCounter(String id) => switch (id) {
      'approvals' => (listenable: PendingApprovals.instance, count: () => PendingApprovals.instance.count),
      'omni-chat' => (listenable: OmniUnread.instance, count: () => OmniUnread.instance.count),
      'chat' || 'camp' => (listenable: ChatUnread.instance, count: () => ChatUnread.instance.count),
      _ => null,
    };
