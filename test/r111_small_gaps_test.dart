import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/deep_link_loaders.dart';
import 'package:nextx_mobile/screens/lead_register/lead_form_detail_screen.dart';
import 'package:nextx_mobile/services/api_exceptions.dart';

import 'support/fake_api.dart';

const _admin = SessionState(accessToken: 't', userId: '7', businessId: '3');

Future<FakeNextxAdapter> _pump(WidgetTester tester, Widget screen, FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig()..debugOverrideSession(_admin);
  config.apiClient.debugSetHttpAdapter(adapter);
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(home: screen)));
  await _settle(tester);
  return adapter;
}

Future<void> _settle(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// R111 — small gaps: failures say so (with retry) instead of a blank page or a spinner.
void main() {
  group('error text', () {
    test('server message first, otherwise friendly Thai by status', () {
      expect(ApiException(409, '{"status":"E","message":"ชื่อซ้ำ"}').userMessage, 'ชื่อซ้ำ');
      expect(ApiException(404, '<html>Not Found</html>').userMessage, isNot(contains('<html>')));
      expect(ApiException(500, '').userMessage, isNot(contains('500 ')));
      expect(formatApiError(Exception('boom')), isNot(startsWith('Exception:')));
    });
  });

  group('deep links', () {
    test('/workspace/item/<CODE-12> opens the item (board route resolves the slug)', () {
      expect(notificationDeepLink('/workspace/item/ABC-12'), '/workspace/ABC-12');
      expect(notificationDeepLink('/workspace/item/nope'), isNot(contains('nope')));
    });

    testWidgets('record link: an error shows retry, and retry loads the record', (tester) async {
      final adapter = FakeNextxAdapter({}, offline: {'GET /api/entity/activity/9'});
      await _pump(tester, const ActivityByIdLoader(id: '9'), adapter);
      expect(find.byKey(const ValueKey('link-activity-error')), findsOneWidget);
      expect(find.text('ลองใหม่'), findsOneWidget);

      adapter.offline.clear();
      adapter.replies['GET /api/entity/activity/9'] = {'id': 9, 'subject': 'เยี่ยมลูกค้า'};
      await tester.tap(find.text('ลองใหม่'));
      await _settle(tester);
      expect(find.byKey(const ValueKey('link-activity-error')), findsNothing);
      expect(adapter.callKeys.where((k) => k == 'GET /api/entity/activity/9').length, greaterThanOrEqualTo(2));
    });

    testWidgets('CRM record link: error → retry', (tester) async {
      final adapter = FakeNextxAdapter({}, offline: {'GET /api/entity/lead/5'});
      await _pump(tester, const EntityByIdLoader(module: 'lead', id: '5'), adapter);
      expect(find.byKey(const ValueKey('link-entity-error')), findsOneWidget);
    });
  });

  group('lead register', () {
    testWidgets('form that fails to load shows retry instead of spinning', (tester) async {
      final adapter = FakeNextxAdapter({}, offline: {'GET /api/lead-register/forms/4'});
      await _pump(tester, const LeadFormDetailScreen(formId: 4, name: 'งานแสดงสินค้า'), adapter);
      expect(find.byKey(const ValueKey('lead-form-error')), findsOneWidget);
    });
  });
}
