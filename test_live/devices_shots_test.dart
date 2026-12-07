// Manual screenshots of "จัดการอุปกรณ์" (not part of CI).
// SHOTS_DIR=/some/dir flutter test test_live/devices_shots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/screens/settings/devices_screen.dart';
import 'package:nextx_mobile/services/api_client.dart';

import '../test/support/profile_harness.dart';
import 'shots_support.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

const _chrome = 'Mozilla/5.0 (Windows NT 10.0) Chrome/120.0 Safari/537.36';
const _edge = 'Mozilla/5.0 (Windows NT 10.0) Chrome/120.0 Safari/537.36 Edg/120.0';

Map<String, Object?> _replies() => {
      'GET /api/me/sessions': {
        'current_sid': 'me',
        'list': [
          {'sid': 'me', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'app_version': '1.0.1+14', 'ip': '183.89.11.219', 'last_seen_at': _ago(Duration.zero), 'current': true},
          {'sid': 'c1', 'client': 'web', 'platform': 'windows', 'user_agent': _chrome, 'ip': '183.89.11.10', 'last_seen_at': _ago(const Duration(minutes: 4))},
          {'sid': 'e1', 'client': 'web', 'platform': 'windows', 'user_agent': _edge, 'ip': '183.89.11.10', 'last_seen_at': _ago(const Duration(hours: 13))},
          {'sid': 'h1', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'app_version': '1.0.1+14', 'last_seen_at': _ago(const Duration(hours: 14))},
          {'sid': 'h2', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'app_version': '1.0.1+14', 'last_seen_at': _ago(const Duration(hours: 14, minutes: 5))},
          {'sid': 'i1', 'client': 'mobile', 'platform': 'ios', 'device_name': 'iPhone', 'app_version': '1.0.0+334', 'last_seen_at': _ago(const Duration(hours: 18))},
          {'sid': 'b1', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI BKY-W09', 'app_version': '1.0.1+14', 'last_seen_at': _ago(const Duration(days: 1, hours: 2))},
          {'sid': 'g1', 'client': 'mobile', 'platform': 'android', 'device_name': 'Google sdk_gphone64_arm64', 'app_version': '1.0.1+14', 'last_seen_at': _ago(const Duration(days: 1, hours: 3))},
          for (var n = 0; n < 4; n++)
            {'sid': 'ip$n', 'client': 'mobile', 'platform': 'ios', 'device_name': 'iPhone', 'app_version': '1.0.1+369', 'last_seen_at': _ago(Duration(days: 1, hours: 4 + n))},
          {'sid': 'pad1', 'client': 'mobile', 'platform': 'ipados', 'device_name': 'iPad', 'app_version': '1.0.1+369', 'last_seen_at': _ago(const Duration(days: 1, hours: 9))},
          for (var n = 0; n < 9; n++)
            {'sid': 'o$n', 'client': n.isEven ? 'mobile' : 'web', 'platform': n.isEven ? 'ios' : 'windows', 'device_name': n.isEven ? 'iPhone' : null, 'user_agent': _chrome, 'ip': '10.9.0.$n', 'app_version': n.isEven ? '0.9.${n}+2$n' : null, 'last_seen_at': _ago(Duration(days: 9 + n))},
        ],
        'history': [
          {'sid': 'me', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'app_version': '1.0.1+14', 'ip': '183.89.11.219', 'created_at': _ago(const Duration(hours: 2)), 'current': true},
          {'sid': 'c1', 'client': 'web', 'platform': 'windows', 'user_agent': _chrome, 'ip': '183.89.11.10', 'created_at': _ago(const Duration(hours: 5))},
          {'sid': 'x1', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'app_version': '1.0.1+13', 'ip': '183.89.11.219', 'created_at': _ago(const Duration(hours: 9)), 'ended': true, 'ended_at': _ago(const Duration(hours: 2)), 'ended_reason': 'replaced'},
          {'sid': 'e1', 'client': 'web', 'platform': 'windows', 'user_agent': _edge, 'ip': '183.89.11.10', 'created_at': _ago(const Duration(days: 1, hours: 1))},
          {'sid': 'x2', 'client': 'web', 'platform': 'macos', 'user_agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit Safari/605.1', 'ip': '49.228.5.77', 'created_at': _ago(const Duration(days: 1, hours: 6)), 'ended': true, 'ended_at': _ago(const Duration(days: 1, hours: 4)), 'ended_reason': 'logout'},
          {'sid': 'i1', 'client': 'mobile', 'platform': 'ios', 'device_name': 'iPhone', 'app_version': '1.0.0+334', 'ip': '110.164.2.8', 'created_at': _ago(const Duration(days: 3))},
          {'sid': 'x3', 'client': 'mobile', 'platform': 'ios', 'device_name': 'iPhone', 'app_version': '1.0.0+330', 'ip': '110.164.2.8', 'created_at': _ago(const Duration(days: 4)), 'ended': true, 'ended_at': _ago(const Duration(days: 3)), 'ended_reason': 'limit'},
          {'sid': 'x4', 'client': 'web', 'platform': 'windows', 'user_agent': _chrome, 'ip': '10.9.0.4', 'created_at': _ago(const Duration(days: 12)), 'ended': true, 'ended_at': _ago(const Duration(days: 11)), 'ended_reason': 'admin'},
          {'sid': 'x5', 'client': 'mobile', 'platform': 'android', 'device_name': 'Google sdk_gphone64_arm64', 'app_version': '1.0.0+9', 'created_at': _ago(const Duration(days: 45)), 'ended': true, 'ended_at': _ago(const Duration(days: 14)), 'ended_reason': 'idle'},
        ],
      },
      'GET /api/notifications/devices': {
        'items': [
          {'id': 1, 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'last_seen_at': _ago(const Duration(minutes: 11)), 'current': true},
          for (var n = 2; n < 22; n++) {'id': n, 'platform': 'ios', 'device_name': 'iPhone', 'last_seen_at': _ago(Duration(hours: 18 * n))},
        ],
      },
    };

Future<void> _snap(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  final rv = tester.binding.renderViews.first;
  final layer = rv.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final img = await layer.toImage(Offset.zero & rv.size, pixelRatio: 2);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$shotsOut/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => Directory.systemTemp.path,
    );
    await loadShotFonts();
    ApiClient.deviceHeaders = const {'X-Device-Name': 'HUAWEI%20SGT-LX9', 'X-Device-Platform': 'android'};
  });

  for (final dark in [false, true]) {
    final s = dark ? '_dark' : '';
    testWidgets('devices $s', (tester) async {
      await pumpProfilePage(tester, const DevicesScreen(), _replies(), size: const Size(400, 1900), brightness: dark ? Brightness.dark : Brightness.light);
      await _snap(tester, 'devices_1$s');
      await tester.tap(find.byKey(const ValueKey('dev-row-h1')));
      await _snap(tester, 'devices_2_same_device$s');
      await tester.tapAt(const Offset(200, 30));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dev-push')));
      await _snap(tester, 'devices_3_push$s');
      await tester.tapAt(const Offset(200, 30));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dev-tab-history')));
      await _snap(tester, 'devices_4_history$s');
      await tester.tap(find.byKey(const ValueKey('dev-hf-ended')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dev-hf-week')));
      await _snap(tester, 'devices_5_history_filtered$s');
      await tester.tap(find.byKey(const ValueKey('dev-history-x1')));
      await _snap(tester, 'devices_6_history_detail$s');
    });
  }
}
