import 'dart:async' show unawaited;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../widgets/nx_notification_view.dart' show notifCategory;
import '../core/omni/omni.dart';
import '../core/app_config.dart';
import 'api_client.dart';
import '../core/navigation/notification_deep_link.dart';
import '../core/navigation/push_tap.dart';
import 'calls/call_system_ui.dart';
import 'hms_push.dart';
import 'realtime_service.dart';
import 'unread_service.dart';

const _tokenKey = 'staff_device_push_token';
const _hmsTokenKey = 'staff_device_hms_token';
const _androidChannelId = 'high_importance_channel';

final FlutterLocalNotificationsPlugin _localNotifications =
    FlutterLocalNotificationsPlugin();

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (_) {}
  final data = Map<String, dynamic>.from(message.data);
  if (isCallPush(data)) {
    // Incoming call while closed / in the background → phone's full-screen call UI.
    await handleCallPush(data);
    return;
  }
  // Nothing to open here: the app must not jump to a page the user didn't tap.
  // A tap arrives through getInitialMessage / onMessageOpenedApp.
}

/// The app was started by tapping one of its own local notifications (a
/// foreground chat banner left in the tray, a birthday reminder): open it.
Future<void> openLocalNotificationThatLaunchedApp() async {
  try {
    final details = await _localNotifications.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp ?? false) {
      await handleNotificationPayload(details!.notificationResponse?.payload);
    }
  } catch (e) {
    debugPrint('[push] launch details: $e');
  }
}

Future<void>? _localInit;

Future<void> _ensureLocalNotifications() => _localInit ??= _initLocalNotifications().catchError((Object e) {
      _localInit = null; // try again next time instead of keeping a failed start-up forever
      throw e;
    });

/// The one place that initialises the shared local-notifications plugin (one tap handler,
/// iOS permission not asked at start). Reminder services call this instead of `initialize`.
Future<void> ensureLocalNotifications() => _ensureLocalNotifications();

Future<void> _initLocalNotifications() async {
  const android = AndroidInitializationSettings('@drawable/ic_stat_notify');
  // Permission is asked once the user is signed in (DevicePushService.sync), not at app start.
  const ios = DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false);
  await _localNotifications.initialize(
    const InitializationSettings(android: android, iOS: ios),
    onDidReceiveNotificationResponse: (response) => handleNotificationPayload(response.payload),
  );
  final androidPlugin = _localNotifications.resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin>();
  // Also the FCM default channel (AndroidManifest) for pushes while the app is
  // closed: high importance = heads-up banner with sound. Android keeps a
  // channel's first settings, so these must stay as they are.
  await androidPlugin?.createNotificationChannel(highImportanceChannel);
}

/// A local notification from inside the app (e.g. "ไอแซคตอบแล้ว"); tapping
/// it opens [payload] (an app path). Tests replace it with [debugShowLocal].
Future<void> showAppLocalNotification({required int id, required String title, required String body, String? payload}) async {
  if (debugShowLocal != null) return debugShowLocal!(title, body, payload);
  try {
    await _ensureLocalNotifications();
    await _localNotifications.show(id, title, body, foregroundNotificationDetails(), payload: payload);
  } catch (_) {
    /* no notification permission / platform: skip */
  }
}

@visibleForTesting
Future<void> Function(String title, String body, String? payload)? debugShowLocal;

/// The one notification channel of the app (`high_importance_channel`).
const highImportanceChannel = AndroidNotificationChannel(
  _androidChannelId,
  'MOAI NEXT',
  description: 'แจ้งเตือนงานและแชท',
  importance: Importance.high,
  playSound: true,
  enableVibration: true,
  showBadge: true,
);

/// Id + tag of a foreground notification. Chat messages of one room share
/// both, so a new message replaces the room's previous notification instead
/// of piling up; everything else gets its own ([fallbackId]).
({int id, String? tag}) foregroundNotificationSlot(Map<String, dynamic> data, {required int fallbackId}) {
  final event = '${data['event'] ?? ''}'.trim();
  // Omni Chat: one notification per customer conversation (a new message replaces the last one).
  final omni = omniPushConversation(data);
  if (omni != null && omni.isNotEmpty) {
    final key = 'omni:$omni';
    var h = 17;
    for (final c in key.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    // Team alerts (assigned / note mention / SLA) keep their own slot so a
    // customer message for the same chat can't replace them.
    if (omniPushIsAlert(data)) {
      h = (h * 31 + 7) & 0x7fffffff;
      return (id: h, tag: 'omni-alert-$omni');
    }
    return (id: h, tag: 'omni-$omni');
  }
  final isChatMessage = event == 'chat_message' || event == 'chat_mention' || (event.isEmpty && '${data['url'] ?? ''}'.contains('room='));
  final room = isChatMessage ? pushChatRoom(data) : null;
  if (room == null || room.isEmpty) return (id: fallbackId, tag: null);
  final key = 'chat:$room';
  // Stable across runs (String.hashCode is not): 31-hash kept positive 31-bit.
  var h = 17;
  for (final c in key.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return (id: h, tag: 'chat-$room');
}

/// What a foreground notification looks like on Android / iOS.
NotificationDetails foregroundNotificationDetails({String? tag, int? badge, String? body}) => NotificationDetails(
      android: AndroidNotificationDetails(
        _androidChannelId,
        'MOAI NEXT',
        channelDescription: 'แจ้งเตือนงานและแชท',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        tag: tag,
        number: badge,
        color: const Color(0xFFFB923C),
        // Expanded banner shows every line of the message (like the web), not one cut line.
        styleInformation: body == null || body.isEmpty ? null : BigTextStyleInformation(body),
      ),
      iOS: const DarwinNotificationDetails(),
    );

/// Whether a push that arrives while the app is open needs our own banner.
/// Always: iOS no longer shows foreground pushes itself (presentation
/// `alert: false`), so the app can skip the chat that is already on screen
/// on both platforms and never shows a banner twice.
bool shouldShowLocalForeground({required bool ios, required bool hasNotification}) => true;

/// The push is about the chat on screen (team chat room or customer
/// conversation): the message is already visible, no banner.
bool isPushForOpenChat(Map<String, dynamic> data) {
  final omni = omniPushConversation(data);
  if (omni != null && omni.isNotEmpty) return !omniPushIsAlert(data) && omni == OmniOpenConversation.id;
  final event = '${data['event'] ?? ''}'.trim();
  final isChat = event == 'chat_message' || event == 'chat_mention' || (event.isEmpty && '${data['url'] ?? ''}'.contains('room='));
  if (!isChat) return false;
  final room = pushChatRoom(data);
  final open = RealtimeService.instance.openChatRoom;
  return room != null && room.isNotEmpty && room == open;
}

/// A push arrived with the app open: count it, and show it unless the phone does.
@visibleForTesting
Future<void> onForegroundPush(
  Map<String, dynamic> data, {
  required bool hasNotification,
  bool? ios,
  String? currentBusinessId,
  String? currentUserId,
  bool aiEnabled = true,
  Future<void> Function()? show,
}) async {
  // Calls in the foreground come over the socket (in-app call screen) — no notification.
  if (isCallPush(data)) return;
  // Business switched AI off: the server stops AI pushes; one already in flight is dropped here too.
  if (!aiEnabled && notifCategory(data) == 'ai') return;
  UnreadNotifications.instance.onPush(data, currentBusinessId: currentBusinessId, currentUserId: currentUserId);
  if (isPushForOpenChat(data)) return;
  final isIos = ios ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);
  if (shouldShowLocalForeground(ios: isIos, hasNotification: hasNotification)) await show?.call();
}

Future<void> _showForegroundNotification(RemoteMessage message) async {
  final n = message.notification;
  final title = n?.title ?? message.data['title']?.toString() ?? 'MOAI NEXT';
  final body = n?.body ?? message.data['body']?.toString() ?? '';
  final data = Map<String, dynamic>.from(message.data);
  final loc = encodePushPayload(data, title: title, body: body);
  final slot = foregroundNotificationSlot(data, fallbackId: message.hashCode & 0x7fffffff);
  await _localNotifications.show(
    slot.id,
    title,
    body,
    foregroundNotificationDetails(tag: slot.tag, badge: int.tryParse('${data['badge'] ?? ''}'), body: body),
    payload: loc,
  );
}

Future<void>? _firebaseInit;

/// Starts Firebase push once (main calls it after the first frame); later callers
/// — e.g. [DevicePushService.sync] — wait for that same start-up.
Future<void> initFirebasePush() => _firebaseInit ??= _initFirebasePush();

Future<void> _initFirebasePush() async {
  if (kIsWeb) return;
  // Each step on its own: one failing step (iOS timeout, local notifications) must not
  // stop taps from being handled — that left "tap does nothing" for the whole session.
  if (!await _startFirebase()) {
    // The app's own notifications still open on tap, and Firebase is tried again:
    // giving up here left every tap of this run without an effect.
    try {
      await _ensureLocalNotifications();
    } catch (e) {
      debugPrint('[push] local notifications: $e');
    }
    await openLocalNotificationThatLaunchedApp();
    unawaited(_retryFirebase());
    return;
  }
  await _listenFirebase();
  await openLocalNotificationThatLaunchedApp();
  await _openLaunchPush();
}

Future<bool> _startFirebase() async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp().timeout(const Duration(seconds: 15));
    }
    return true;
  } catch (e) {
    debugPrint('[push] Firebase init: $e');
    return false;
  }
}

Future<void> _retryFirebase() async {
  for (final wait in const [5, 20, 60]) {
    await Future<void>.delayed(Duration(seconds: wait));
    if (!await _startFirebase()) continue;
    await _listenFirebase();
    await _openLaunchPush();
    final config = DevicePushService.instance._boundConfig;
    if (config != null && config.isLoggedIn) await DevicePushService.instance.sync(config);
    return;
  }
}

Future<void> _handleMessageTap(RemoteMessage m, String source) =>
    handlePushTap(Map<String, dynamic>.from(m.data), source: source, title: m.notification?.title, body: m.notification?.body);

/// The push that started the app.
Future<void> _openLaunchPush() async {
  try {
    final initial = await launchPush(
      FirebaseMessaging.instance.getInitialMessage,
      retry: defaultTargetPlatform == TargetPlatform.iOS,
    );
    if (initial != null) await _handleMessageTap(initial, 'fcm-launch');
  } catch (e) {
    debugPrint('[push] initial message: $e');
  }
}

/// [read] = getInitialMessage. iOS answers null when it is asked before the system has handed
/// over the tap, and then never reports that tap again: ask a few more times ([retry]).
@visibleForTesting
Future<T?> launchPush<T>(Future<T?> Function() read, {required bool retry, List<int> waitsMs = const [300, 700, 1500]}) async {
  var m = await read();
  if (!retry) return m;
  for (final ms in waitsMs) {
    if (m != null) break;
    await Future<void>.delayed(Duration(milliseconds: ms));
    m = await read();
  }
  return m;
}

Future<void> _listenFirebase() async {
  // Tap listener first, so a tap made while the rest starts up is not lost.
  try {
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _handleMessageTap(message, 'fcm');
    });
    FirebaseMessaging.onMessage.listen((message) {
      onForegroundPush(
        Map<String, dynamic>.from(message.data),
        hasNotification: message.notification != null,
        currentBusinessId: DevicePushService.instance._boundConfig?.session.businessId,
        currentUserId: DevicePushService.instance._boundConfig?.session.userId,
        aiEnabled: DevicePushService.instance._boundConfig?.session.aiEnabled ?? true,
        show: () => _showForegroundNotification(message),
      );
    });
    FirebaseMessaging.instance.onTokenRefresh.listen((value) {
      DevicePushService.instance.onTokenRefreshed(value);
    });
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  } catch (e) {
    debugPrint('[push] listeners: $e');
  }
  try {
    await _ensureLocalNotifications();
  } catch (e) {
    debugPrint('[push] local notifications: $e');
  }
  // iOS: the app draws foreground banners itself (so the open chat stays
  // quiet); the system only updates the badge. Set before any push arrives.
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    try {
      await FirebaseMessaging.instance
          .setForegroundNotificationPresentationOptions(alert: false, badge: true, sound: false)
          .timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('[push] iOS presentation options: $e');
    }
  }
}

/// Registers this device with `/api/notifications/device-token` after FCM is ready.
class DevicePushService {
  DevicePushService._();
  static final DevicePushService instance = DevicePushService._();

  /// SharedPreferences key of the last registered push token.
  static const storageKey = _tokenKey;

  String? lastToken;
  bool get isReady => lastToken != null && lastToken!.isNotEmpty;

  /// Session the token was last registered for; used to re-register on rotation.
  AppConfig? _boundConfig;

  Future<void> sync(AppConfig config) async {
    _boundConfig = config;
    // AppGallery build: HMS first. One token per device, so a phone that also has
    // GBox / microG does not get every notification twice.
    if (HmsPush.enabled && await _syncHms(config)) return;
    try {
      // Firebase starts after the first frame; a quick login / session restore can get here first.
      await _firebaseInit;
      await _refreshFcmToken();
    } catch (e) {
      debugPrint('[push] token: $e');
    }
    final prefs = await SharedPreferences.getInstance();
    final token = lastToken ?? prefs.getString(_tokenKey);
    if (token == null || token.isEmpty) return;
    lastToken = token;
    await registerEverywhere(config, token, config.devicePlatform);
  }

  /// One device token serves every account signed in on this phone: register
  /// it with the active account and with each other Space. Re-registering also
  /// keeps the server's `last_seen_at` fresh (it drops tokens unseen for 60 days).
  @visibleForTesting
  Future<void> registerEverywhere(AppConfig config, String token, String platform) async {
    final name = ApiClient.pushDeviceName;
    try {
      await config.apiClient.registerDeviceToken(token: token, platform: platform, deviceName: name);
    } catch (e) {
      debugPrint('[push] register: $e');
    }
    if (!config.hasOtherSpaces || debugSkipOtherAccounts) return;
    List<ApiClient> others;
    try {
      others = await config.otherSpaceClients();
    } catch (_) {
      return;
    }
    await Future.wait([
      for (final api in others)
        api
            .registerDeviceToken(token: token, platform: platform, deviceName: name)
            .catchError((Object e) => debugPrint('[push] register (other account): $e')),
    ]);
  }

  /// Registers the HMS token (platform `huawei`) and drops an FCM token this
  /// device registered before. False when HMS is not available → use FCM.
  Future<bool> _syncHms(AppConfig config) async {
    HmsPush.onTokenRefresh = (t) => _registerHms(t);
    final hms = await HmsPush.token();
    if (hms == null) return false;
    await _registerHms(hms);
    final prefs = await SharedPreferences.getInstance();
    final fcm = prefs.getString(_tokenKey);
    if (fcm != null && fcm.isNotEmpty) {
      try {
        await config.apiClient.unregisterDeviceToken(fcm);
      } catch (_) {}
      await prefs.remove(_tokenKey);
      lastToken = null;
    }
    return true;
  }

  Future<void> _registerHms(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_hmsTokenKey, token);
    hmsToken = token;
    final config = _boundConfig;
    if (config == null || !config.isLoggedIn) return;
    await registerEverywhere(config, token, 'huawei');
  }

  /// HMS token of this device (AppGallery build), if any.
  String? hmsToken;

  /// FCM rotated the token: persist it and tell every signed-in account's
  /// server, otherwise pushes stop arriving for the accounts not on screen.
  Future<void> onTokenRefreshed(String token) async {
    await saveToken(token);
    final config = _boundConfig;
    if (config == null || !config.isLoggedIn) return;
    await registerEverywhere(config, token, config.devicePlatform);
  }

  /// Removes this device's push registration from one server only (signing
  /// out of a Space) — the FCM token stays valid for the other Spaces.
  Future<void> unregisterFrom(ApiClient api) async {
    final prefs = await SharedPreferences.getInstance();
    final hms = hmsToken ?? prefs.getString(_hmsTokenKey);
    if (hms != null && hms.isNotEmpty) {
      try {
        await api.unregisterDeviceToken(hms);
      } catch (_) {}
    }
    final token = lastToken ?? prefs.getString(_tokenKey);
    if (token == null || token.isEmpty) return;
    await api.unregisterDeviceToken(token);
  }

  /// Tests: other accounts' servers are real hosts; most tests skip them
  /// (test/flutter_test_config.dart), r107 turns it back on with a fake adapter.
  @visibleForTesting
  static bool debugSkipOtherAccounts = false;

  /// Tests: replaces deleting the device's FCM / HMS token.
  @visibleForTesting
  static Future<void> Function()? debugDeleteDeviceToken;

  /// Signing out of the active account. The phone's push token is shared by
  /// every signed-in account, so it is only deleted (FCM / HMS) when no other
  /// account remains — otherwise just this account's server row goes.
  Future<void> unregister(AppConfig config) async {
    _boundConfig = null;
    final keepToken = config.hasOtherSpaces;
    final prefs = await SharedPreferences.getInstance();
    final hms = hmsToken ?? prefs.getString(_hmsTokenKey);
    if (hms != null && hms.isNotEmpty) {
      try {
        await config.apiClient.unregisterDeviceToken(hms);
      } catch (_) {}
      if (!keepToken) {
        await prefs.remove(_hmsTokenKey);
        hmsToken = null;
        await (debugDeleteDeviceToken ?? HmsPush.deleteToken)();
      }
    }
    final token = lastToken ?? prefs.getString(_tokenKey);
    if (token == null || token.isEmpty) return;
    try {
      await config.apiClient.unregisterDeviceToken(token);
    } catch (_) {}
    if (keepToken) return;
    await prefs.remove(_tokenKey);
    lastToken = null;
    try {
      await (debugDeleteDeviceToken ?? FirebaseMessaging.instance.deleteToken)();
    } catch (_) {}
  }

  Future<void> saveToken(String token) async {
    lastToken = token;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
  }

  Future<void> _refreshFcmToken() async {
    if (kIsWeb || Firebase.apps.isEmpty) return;
    final messaging = FirebaseMessaging.instance;
    // Every step is bounded: on phones with GBox / microG the Google push
    // service can stall forever.
    const limit = Duration(seconds: 8);
    await messaging.requestPermission(alert: true, badge: true, sound: true).timeout(const Duration(seconds: 30));
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await Permission.notification.request().timeout(const Duration(seconds: 30));
    }
    final token = await messaging.getToken().timeout(limit);
    if (token != null && token.isNotEmpty) {
      await saveToken(token);
      if (kDebugMode) debugPrint('[push] FCM token $token');
    }
  }
}
