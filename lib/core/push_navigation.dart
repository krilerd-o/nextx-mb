import 'package:flutter/material.dart';

/// Holds a go_router location opened from a push notification until the session is ready.
class PushNavigation extends ChangeNotifier {
  PushNavigation._();
  static final PushNavigation instance = PushNavigation._();

  String? _pending;
  String? _businessId;

  String? get pending => _pending;

  /// Business the pending notification belongs to (push `business_id`):
  /// when it is another Space's, the app switches there before opening it.
  String? get pendingBusinessId => _businessId;

  void remember(String? location, {String? businessId}) {
    if (location == null || location.isEmpty) return;
    _pending = location;
    final b = businessId?.trim();
    _businessId = (b == null || b.isEmpty) ? null : b;
    notifyListeners();
  }

  /// Open the pending location wherever the app is now.
  void clearBusiness({bool notify = true}) {
    if (_businessId == null) return;
    _businessId = null;
    if (notify) notifyListeners();
  }

  String? take() {
    final value = _pending;
    _pending = null;
    _businessId = null;
    return value;
  }
}


/// The app's side of a business switch made for a tapped push.
class PushSwitchUi {
  const PushSwitchUi({required this.confirm, required this.closePages, required this.message});

  /// Asks first when something would be lost (an open page, a running call / recording).
  final Future<bool> Function(String businessName) confirm;

  /// Pages of the old business must not stay under the new one.
  final void Function() closePages;
  final void Function(String text) message;
}

/// Text of a tapped push that arrived without its link (a relay that drops the data):
/// the notification center looks it up in the bell and opens that row. Used once.
class PushTapText {
  const PushTapText(this.title, this.body);
  final String title;
  final String body;

  static PushTapText? pending;

  static PushTapText? take() {
    final t = pending;
    pending = null;
    return t;
  }

  static String _clean(Object? v) => '${v ?? ''}'.replaceAll('**', '').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Same title and text as this bell row (`**bold**` marks are not in the push).
  bool matches(Map<String, dynamic> row) {
    final t = _clean(title);
    return t.isNotEmpty && t == _clean(row['title']) && _clean(body) == _clean(row['body']);
  }
}

/// App-wide snackbar host (MaterialApp.scaffoldMessengerKey): messages raised
/// outside a screen, e.g. a tapped notification for a menu this role cannot open.
final GlobalKey<ScaffoldMessengerState> appMessengerKey = GlobalKey<ScaffoldMessengerState>();
