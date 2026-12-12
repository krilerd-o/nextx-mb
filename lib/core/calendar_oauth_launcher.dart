/// Calendar sync sign-in inside the app: Custom Tabs (Android) /
/// ASWebAuthenticationSession (iOS) that closes itself on
/// `moainext://calendar-oauth?setup=<id>` — no trip through the external browser.
library;

import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

/// The user closed the sign-in window.
class CalOAuthCancelled implements Exception {
  const CalOAuthCancelled();
}

/// Swappable in tests.
abstract class CalendarOAuthLauncher {
  const CalendarOAuthLauncher();

  /// Opens [url]; returns the callback URL, throws [CalOAuthCancelled] when closed,
  /// anything else when in-app sign-in is not available (caller falls back to the browser).
  Future<String> authenticate(String url);

  static CalendarOAuthLauncher instance = const _WebAuth2Launcher();
}

class _WebAuth2Launcher extends CalendarOAuthLauncher {
  const _WebAuth2Launcher();

  @override
  Future<String> authenticate(String url) async {
    try {
      return await FlutterWebAuth2.authenticate(url: url, callbackUrlScheme: 'moainext');
    } on PlatformException catch (e) {
      if (e.code == 'CANCELED' || e.code == 'CANCELLED') throw const CalOAuthCancelled();
      rethrow;
    }
  }
}

/// `moainext://calendar-oauth?setup=12&business_id=1` → its parts.
({String? setup, String? error}) parseCalOAuthCallback(String url) {
  final q = Uri.tryParse(url)?.queryParameters ?? const <String, String>{};
  String? v(String k) => (q[k] ?? '').trim().isEmpty ? null : q[k]!.trim();
  return (setup: v('setup'), error: v('calendar_oauth_error'));
}
