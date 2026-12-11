import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/nx_launch.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/services/offline_queue.dart';

import 'support/fake_api.dart';

const _checkin = 'POST /api/activity/55/checkin';

Future<AppConfig> _config(FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  adapter.replies['GET /api/health'] = {'app': 'MOAI NEXT API', 'signature': 'aisystem', 'mobile': {'features': <String>[]}};
  final config = AppConfig();
  config.apiClient.debugSetHttpAdapter(adapter);
  while (!config.isReady) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '7', businessId: '3'));
  return config;
}

/// R110 — fixes for the live app: refused offline check-ins stay visible; links open or say why.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('offline check-ins', () {
    test('a check-in the server refuses is kept with its reason, then can be retried or dismissed', () async {
      final adapter = FakeNextxAdapter({}, errorsFor: {_checkin: {'error_code': 'CLOSED', 'message': 'นัดหมายนี้ปิดไปแล้ว'}}, statusFor: {_checkin: 409});
      final config = await _config(adapter);
      await config.queueFieldAction({'type': 'checkin', 'id': '55', 'lat': 13.7, 'lng': 100.5, 'client_time': '2026-12-03T02:00:00Z'});
      await config.flushOfflineQueue();
      expect((await OfflineQueue().load()), isEmpty);
      expect(config.failedFieldActions, hasLength(1));
      expect(config.failedFieldActions.single['id'], '55');
      expect(config.failedFieldActions.single['error'], isNotEmpty);

      // Retry: server accepts now → gone from the failed list and sent.
      adapter.errorsFor.remove(_checkin);
      adapter.statusFor.remove(_checkin);
      adapter.replies[_checkin] = {'activity': {'id': 55}};
      await config.retryFailedFieldAction(config.failedFieldActions.single);
      expect(config.failedFieldActions, isEmpty);
      expect(adapter.calls.where((c) => c.path == '/api/activity/55/checkin'), hasLength(2));
    });

    test('still offline: the check-in stays queued, not failed', () async {
      final adapter = FakeNextxAdapter({}, offline: {_checkin});
      final config = await _config(adapter);
      await config.queueFieldAction({'type': 'checkin', 'id': '55', 'lat': 13.7, 'lng': 100.5});
      await config.flushOfflineQueue();
      expect(await OfflineQueue().load(), hasLength(1));
      expect(config.failedFieldActions, isEmpty);
    });

    test('dismissing removes it for good', () async {
      final adapter = FakeNextxAdapter({});
      final config = await _config(adapter);
      await config.queueFieldAction({'type': 'checkout', 'id': '55', 'lat': 1.0, 'lng': 1.0});
      await config.flushOfflineQueue();
      // checkout endpoint isn't mocked either → refused too
      expect(config.failedFieldActions, hasLength(1));
      await config.dismissFailedFieldAction(config.failedFieldActions.single);
      expect(config.failedFieldActions, isEmpty);
    });
  });

  group('nxLaunch', () {
    late bool canOpen;
    late List<MethodCall> launches;
    setUp(() {
      canOpen = true;
      launches = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), (c) async {
        launches.add(c);
        return canOpen;
      });
    });

    Future<BuildContext> pump(WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      return ctx;
    }

    testWidgets('opens a phone link without asking canLaunch first', (tester) async {
      final ctx = await pump(tester);
      expect(await nxLaunch(ctx, Uri(scheme: 'tel', path: '0812345678')), isTrue);
      expect(launches.map((c) => c.method), isNot(contains('canLaunch')));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('says why when nothing can open it', (tester) async {
      canOpen = false;
      final ctx = await pump(tester);
      expect(await nxLaunch(ctx, Uri(scheme: 'tel', path: '0812345678')), isFalse);
      await tester.pump();
      expect(find.text('ไม่พบแอปโทรศัพท์บนเครื่องนี้'), findsOneWidget);
    });
  });
}
