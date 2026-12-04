import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../core/i18n.dart';
import '../core/navigation/push_tap.dart';
import '../core/thai_time.dart';

/// "อย่าลืมเช็คเอาท์เพื่อรับ +N คะแนน" — a local notification 15 minutes after
/// the end of the workday, set when the user checks in with points still pending
/// (`points.pending.needs == 'checkout'`), cancelled on check-out. Backup for the
/// server push (which also works when the app is closed on another phone).
class CheckoutReminder {
  CheckoutReminder._();
  static final CheckoutReminder instance = CheckoutReminder._();

  static const _channelId = 'hr_checkout_reminder';
  static const _id = 742100;
  static const afterEndMinutes = 15;

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  bool get _supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  /// When to remind (Thai time), or null if not needed / already past.
  @visibleForTesting
  static DateTime? remindAt({required DateTime now, required String? end, required int potential}) {
    if (potential <= 0 || end == null) return null;
    final p = end.split(':');
    final h = int.tryParse(p.first);
    final m = int.tryParse(p.length > 1 ? p[1] : '0');
    if (h == null || m == null) return null;
    final at = DateTime(now.year, now.month, now.day, h, m).add(const Duration(minutes: afterEndMinutes));
    return at.isAfter(now) ? at : null;
  }

  Future<bool> _init() async {
    if (_ready) return true;
    if (!_supported) return false;
    try {
      tzdata.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('Asia/Bangkok'));
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_stat_notify'),
          iOS: DarwinInitializationSettings(),
        ),
        onDidReceiveNotificationResponse: (r) => handleNotificationPayload(r.payload),
      );
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(const AndroidNotificationChannel(
            _channelId,
            'เตือนเช็คเอาท์',
            description: 'เตือนให้เช็คเอาท์เพื่อรับคะแนนลงเวลา',
            importance: Importance.high,
          ));
      _ready = true;
    } catch (_) {
      _ready = false;
    }
    return _ready;
  }

  /// After a check-in: schedule (or replace) today's reminder.
  Future<void> schedule({required String? end, required int potential}) async {
    final at = remindAt(now: thaiNow(), end: end, potential: potential);
    if (at == null || !await _init()) return;
    try {
      await _plugin.cancel(_id);
      await _plugin.zonedSchedule(
        _id,
        tr('อย่าลืมเช็คเอาท์เพื่อรับ +$potential คะแนน'),
        tr('เลยเวลาเลิกงานแล้ว — แตะเพื่อลงเวลาออก'),
        tz.TZDateTime(tz.local, at.year, at.month, at.day, at.hour, at.minute),
        const NotificationDetails(
          android: AndroidNotificationDetails(_channelId, 'เตือนเช็คเอาท์', importance: Importance.high, priority: Priority.high),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        payload: '/hr/attendance',
      );
    } catch (_) {}
  }

  Future<void> cancel() async {
    if (!await _init()) return;
    try {
      await _plugin.cancel(_id);
    } catch (_) {}
  }
}
