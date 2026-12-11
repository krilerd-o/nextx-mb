import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android 14+: an incoming call can only cover the screen (like a phone call) when the user
/// lets the app use full-screen notifications. Google Play pre-grants this only to apps whose
/// main job is calling or alarms, so MOAI NEXT asks the user instead. Without it the call
/// still rings, as a heads-up notification at the top of the screen.
class FullScreenCallPermission {
  FullScreenCallPermission({Future<bool?> Function()? check, Future<void> Function()? openSettings, Future<SharedPreferences> Function()? prefs})
      : _check = check ?? _platformCheck,
        _open = openSettings ?? _platformOpen,
        _prefs = prefs ?? SharedPreferences.getInstance;

  static FullScreenCallPermission instance = FullScreenCallPermission();

  static const askedKey = 'full_screen_call_asked';

  final Future<bool?> Function() _check;
  final Future<void> Function() _open;
  final Future<SharedPreferences> Function() _prefs;

  /// True while the one-time "show calls full screen" prompt should be on screen.
  final ValueNotifier<bool> askAfterCall = ValueNotifier(false);

  /// true allowed, false needs the user, null not applicable (iOS, web, older Android) or unknown.
  Future<bool?> allowed() async {
    try {
      return await _check();
    } catch (_) {
      return null;
    }
  }

  /// Opens the phone's "full screen notifications" page for this app.
  Future<void> openSettings() async {
    try {
      await _open();
    } catch (_) {}
  }

  /// After a call ends: ask once, only when the permission is actually missing.
  Future<void> onCallEnded() async {
    try {
      final prefs = await _prefs();
      if (prefs.getBool(askedKey) == true) return;
      if (await allowed() != false) return;
      await prefs.setBool(askedKey, true);
      askAfterCall.value = true;
    } catch (_) {}
  }

  void dismiss() => askAfterCall.value = false;

  static Future<bool?> _platformCheck() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    return FlutterCallkitIncoming.canUseFullScreenIntent();
  }

  static Future<void> _platformOpen() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await FlutterCallkitIncoming.requestFullIntentPermission();
  }
}
