import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/camp_presence.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/camp/camp_presence_scope.dart' show CampAwayBanner;
import 'package:nextx_mobile/services/chat_presence.dart';

import 'support/fake_api.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Future<AppConfig> _pump(WidgetTester tester, Widget home, FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3'}));
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: Scaffold(body: home))));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  return config;
}

Future<void> _settle(WidgetTester tester, Future<void> f) async {
  await tester.pumpAndSettle();
  await f;
}

Map _json(FakeNextxAdapter a, String method, String path) {
  final c = a.calls.lastWhere((c) => c.method == method && c.path == path);
  return (c.data is String ? jsonDecode(c.data as String) : c.data) as Map;
}

void main() {
  setUp(() => ChatPresence.instance.debugReset());

  group('rule = server + web', () {
    test('auto: online within 2 h of last use, away after', () {
      final now = DateTime.now();
      expect(campPresenceNow({'status': 'online', 'auto': true, 'last_active_at': _ago(const Duration(minutes: 90))}, now), 'online');
      expect(campPresenceNow({'status': 'online', 'auto': true, 'last_active_at': _ago(const Duration(hours: 2, minutes: 1))}, now), 'away');
    });

    test('hand-set away and leave statuses never change by themselves', () {
      expect(campPresenceNow({'status': 'away', 'auto': false, 'manual': true, 'last_active_at': _ago(const Duration(minutes: 1))}), 'away');
      expect(campPresenceNow({'status': 'away', 'auto': false, 'status_type': 'on_leave'}), 'away');
      expect(campIsManualAway({'status': 'away', 'manual': true}), isTrue);
      expect(campIsManualAway({'status': 'away', 'manual': true, 'status_type': 'sick_leave'}), isFalse);
      expect(campIsManualAway({'status': 'away', 'auto': true}), isFalse);
    });

    test('ChatPresence ages people to away without a server event', () {
      ChatPresence.instance.debugSet({
        '5': {'status': 'online', 'auto': true, 'last_active_at': _ago(const Duration(hours: 1))},
        '6': {'status': 'online', 'auto': true, 'last_active_at': _ago(const Duration(hours: 3))},
      });
      expect(ChatPresence.instance.isOnline('5'), isTrue);
      expect(ChatPresence.instance.isOnline('6'), isFalse, reason: 'idle 3 h → away on load');
      expect(ChatPresence.instance.decay(DateTime.now().add(const Duration(hours: 1, minutes: 1))), isTrue);
      expect(ChatPresence.instance.of('5')?['status'], 'away');
    });
  });

  testWidgets('heartbeat turns an old "away" online; throttled to once a minute', (tester) async {
    final a = FakeNextxAdapter({
      'POST /api/presence/heartbeat': {'status': 'online', 'auto': true, 'manual': false, 'last_active_at': DateTime.now().toUtc().toIso8601String(), 'changed': true},
    });
    final cfg = await _pump(tester, const SizedBox(), a);
    ChatPresence.instance.debugSet({'3': {'status': 'away'}});
    await _settle(tester, ChatPresence.instance.heartbeat(cfg.apiClient, '3', force: true));
    expect(ChatPresence.instance.isOnline('3'), isTrue);
    await _settle(tester, ChatPresence.instance.heartbeat(cfg.apiClient, '3'));
    expect(a.callKeys.where((k) => k == 'POST /api/presence/heartbeat').length, 1);
  });

  testWidgets('emoji-only change keeps auto mode (sends auto:true)', (tester) async {
    final a = FakeNextxAdapter({'PUT /api/presence': {'status': 'online', 'auto': true, 'manual': false}});
    final cfg = await _pump(tester, const SizedBox(), a);
    ChatPresence.instance.debugSet({'3': {'status': 'online', 'auto': true, 'last_active_at': _ago(const Duration(minutes: 3))}});
    await _settle(tester, ChatPresence.instance.patchMine(cfg.apiClient, '3', {'status_emoji': '🍜'}));
    expect(_json(a, 'PUT', '/api/presence')['auto'], isTrue);
    await _settle(tester, ChatPresence.instance.patchMine(cfg.apiClient, '3', {'status': 'away'}));
    expect(_json(a, 'PUT', '/api/presence').containsKey('auto'), isFalse, reason: 'choosing away is a hand-set status');
  });

  testWidgets('hand-set away → banner → กลับมาออนไลน์', (tester) async {
    final a = FakeNextxAdapter({'PUT /api/presence': {'status': 'online', 'auto': true, 'manual': false, 'last_active_at': DateTime.now().toUtc().toIso8601String()}});
    ChatPresence.instance.debugSet({'3': {'status': 'away', 'manual': true}});
    expect(ChatPresence.instance.isManualAway('3'), isTrue);
    await _pump(tester, const CampAwayBanner(me: '3'), a);
    expect(find.text('กลับมาออนไลน์'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('camp-back-online')));
    await tester.pumpAndSettle();
    expect(_json(a, 'PUT', '/api/presence')['status'], 'online');
    expect(ChatPresence.instance.isOnline('3'), isTrue);
    expect(ChatPresence.instance.isManualAway('3'), isFalse);
  });
}
