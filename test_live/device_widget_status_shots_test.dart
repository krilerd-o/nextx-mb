// Manual tools (not part of `flutter test`); they use the same test-only hooks as test/.
// ignore_for_file: invalid_use_of_visible_for_testing_member

// Shots for the phone widgets' status line in "วิดเจ็ตบนหน้าจอโทรศัพท์" (Android):
// the phone's last refresh failed (with its code), then connected after "ซิงก์ตอนนี้".
// SHOTS_DIR=… flutter test test_live/device_widget_status_shots_test.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/device_widgets/device_widget_sync.dart';
import 'package:nextx_mobile/screens/dashboard/device_widget_help_sheet.dart';

import 'shots_support.dart';

const _channel = MethodChannel('nx/device_widgets');

void main() {
  setUpAll(loadShotFonts);

  testWidgets('help sheet status line', (tester) async {
    for (final dark in [false, true]) {
      Map<String, Object?> status = {
        'signedIn': true,
        'fetchedAt': 0,
        'errorCode': 503,
        'errorMessage': 'ระบบไม่ว่าง ลองใหม่ในอีกสักครู่',
        'errorAt': DateTime.now().millisecondsSinceEpoch,
      };
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (c) async {
        switch (c.method) {
          case 'placed':
            return ['today', 'upcoming'];
          case 'hasToken':
            return true;
          case 'canPin':
            return true;
          case 'status':
            return status;
          case 'saveData':
            status = {'signedIn': true, 'fetchedAt': DateTime.now().millisecondsSinceEpoch};
            return true;
          default:
            return true;
        }
      });
      final sync = DeviceWidgetSync.forTest(_channel);
      final config = await shotConfig(tester, {
        'POST /api/me/widget-token': {'token': 'nxw_abc', 'business_id': 1},
        'GET /api/widgets/data': {
          'list': [
            {'id': 'today', 'view': {}},
            {'id': 'upcoming', 'view': {}},
          ],
        },
      }, size: const Size(400, 900), menuKeys: ['calendar', 'attendance']);
      await tester.pumpWidget(shotApp(
        Builder(builder: (ctx) => Scaffold(body: Center(child: TextButton(onPressed: () => showDeviceWidgetHelp(ctx, sync: sync, isIos: false), child: const Text('open'))))),
        config,
        dark: dark,
      ));
      await tester.tap(find.text('open'));
      await settleFrames(tester);
      await shot(tester, 'widget_status_failed${dark ? '_dark' : ''}');
      await tester.tap(find.byKey(const ValueKey('device-widget-sync-now')));
      await settleFrames(tester, 14);
      await shot(tester, 'widget_status_ok${dark ? '_dark' : ''}');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 2));
    }
  });
}
