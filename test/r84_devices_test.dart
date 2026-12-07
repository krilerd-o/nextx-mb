import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/app_version.dart';
import 'package:nextx_mobile/core/thai_time.dart';
import 'package:nextx_mobile/screens/settings/devices_screen.dart';
import 'package:nextx_mobile/services/api_client.dart';

import 'support/profile_harness.dart';

String _isoAgo(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, Object?> _sessions() => {
      'current_sid': 'me',
      'list': [
        {'sid': 'me', 'client': 'mobile', 'platform': 'android', 'device_name': 'Pixel 8', 'app_version': '1.4.0', 'ip': '10.0.0.2', 'last_seen_at': _isoAgo(Duration.zero), 'current': true},
        {'sid': 'web1', 'client': 'web', 'platform': 'windows', 'user_agent': 'Mozilla/5.0 (Windows NT 10.0) Chrome/120.0 Safari/537.36', 'ip': '203.0.113.9', 'last_seen_at': _isoAgo(const Duration(hours: 3))},
        {'sid': 'ios1', 'client': 'mobile', 'platform': 'ios', 'device_name': 'iPhone ของสมชาย', 'app_version': '1.3.9', 'last_seen_at': _isoAgo(const Duration(days: 2))},
      ],
    };

void main() {
  setUp(() => ApiClient.deviceHeaders = const {'X-Device-Name': 'Galaxy%20S24', 'X-Device-Platform': 'android', 'X-App-Version': '1.4.0'});
  tearDown(() => ApiClient.deviceHeaders = const {});

  test('device labels: browser from the user agent, Bangkok last active', () {
    expect(browserFromUserAgent('Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit Safari/605.1'), 'Safari · macOS');
    expect(browserFromUserAgent('Mozilla/5.0 (Windows NT 10.0) Chrome/120.0 Safari/537.36 Edg/120.0'), 'Edge · Windows');
    expect(deviceDisplayName({'client': 'web', 'platform': 'windows', 'user_agent': 'Mozilla/5.0 (Windows NT 10.0) Chrome/120 Safari/537'}), 'Chrome · Windows');
    expect(deviceDisplayName({'client': 'mobile', 'platform': 'ios'}), 'แอป iPhone');
    // 07:05 UTC = 14:05 in Bangkok.
    expect(deviceLastActive('2026-01-02T07:05:00Z'), '02/01/2569 14:05');
    expect(formatThaiField('2026-01-02T07:05:00Z', null), '02/01/2026 14:05');
  });

  testWidgets('this device card, other devices with version, IP and last active', (tester) async {
    await pumpProfilePage(tester, const DevicesScreen(), {'GET /api/me/sessions': _sessions()}, size: const Size(430, 2400));
    final me = find.byKey(const ValueKey('dev-this-device'));
    expect(find.descendant(of: me, matching: find.text('Pixel 8')), findsOneWidget);
    expect(find.descendant(of: me, matching: find.text('เครื่องนี้')), findsOneWidget);
    expect(find.descendant(of: me, matching: find.text('แอป Android · v1.4.0')), findsOneWidget);
    expect(find.descendant(of: me, matching: find.textContaining('1.4.0')), findsOneWidget);
    // Grouped by last use; each row is one compact line.
    expect(find.byKey(const ValueKey('dev-group-today')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-group-week')), findsOneWidget);
    expect(find.text('Chrome · Windows'), findsOneWidget);
    expect(find.text('iPhone ของสมชาย'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('dev-line-ios1'))).data, startsWith('แอป iPhone · v1.3.9 · '));
    expect(tester.widget<Text>(find.byKey(const ValueKey('dev-line-web1'))).data, contains('3 ชั่วโมงที่แล้ว'));
    // Overview counts double as filters.
    expect(find.descendant(of: find.byKey(const ValueKey('dev-filter-all')), matching: find.text('2')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('dev-filter-web')), matching: find.text('1')), findsOneWidget);
    // Details sheet: IP, exact Bangkok time.
    await tester.tap(find.byKey(const ValueKey('dev-row-web1')));
    await tester.pumpAndSettle();
    expect(find.text('203.0.113.9'), findsOneWidget);
    final seen = tester.widget<Text>(find.byKey(const ValueKey('dev-seen-web1'))).data!;
    expect(seen, contains('3 ชั่วโมงที่แล้ว'));
    expect(seen, matches(RegExp(r'\d{2}/\d{2}/25\d{2} \d{2}:\d{2}')), reason: 'absolute Bangkok time, BE year');
    expect(find.byKey(const ValueKey('dev-detail-kick-web1')), findsOneWidget);
    // Menu / role / Home moved to จัดการธีม.
    for (final k in ['dev-tab-editor', 'dev-role-editor', 'dev-home-editor']) {
      expect(find.byKey(ValueKey(k)), findsNothing);
    }
  });

  testWidgets('many devices: search, filters, folded groups, sign out the unused ones', (tester) async {
    final list = <Map<String, Object?>>[
      {'sid': 'me', 'client': 'mobile', 'platform': 'android', 'device_name': 'Pixel 8', 'last_seen_at': _isoAgo(Duration.zero), 'current': true},
      for (var n = 0; n < 30; n++)
        {'sid': 'w$n', 'client': 'web', 'platform': 'windows', 'user_agent': 'Mozilla/5.0 (Windows NT 10.0) Chrome/120.0 Safari/537.36', 'ip': '10.1.0.$n', 'last_seen_at': _isoAgo(Duration(days: 40 + n))},
      for (var n = 0; n < 13; n++)
        {'sid': 'a$n', 'client': 'mobile', 'platform': 'ios', 'device_name': 'iPhone $n', 'last_seen_at': _isoAgo(Duration(hours: 30 + n))},
    ];
    final responses = <String, Object?>{'GET /api/me/sessions': {'current_sid': 'me', 'list': list}};
    for (var n = 0; n < 30; n++) {
      responses['DELETE /api/me/sessions/w$n'] = {'revoked': 'w$n'};
    }
    final (_, api) = await pumpProfilePage(tester, const DevicesScreen(), responses, size: const Size(430, 3200));
    expect(find.text('7 วันที่ผ่านมา (13)'.toUpperCase()), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-more-older')), findsOneWidget, reason: '30 old ones fold after 5');
    expect(find.byKey(const ValueKey('dev-row-w5')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('dev-more-older')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-row-w29')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('dev-filter-app')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-row-w0')), findsNothing);
    expect(find.byKey(const ValueKey('dev-row-a0')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dev-filter-app')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('dev-search')), 'iphone 12');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-row-a12')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-row-a1')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('dev-search')), 'zzz');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-no-match')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('dev-search')), '');
    await tester.pumpAndSettle();

    expect(find.descendant(of: find.byKey(const ValueKey('dev-revoke-idle')), matching: find.text('ออกจากระบบ 30 เครื่อง')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dev-revoke-idle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('dev-confirm-ok')));
    await tester.pumpAndSettle();
    expect(callCount(api, 'DELETE /api/me/sessions/w0'), 1);
    expect(callCount(api, 'DELETE /api/me/sessions/w29'), 1);
    expect(callCount(api, 'DELETE /api/me/sessions/a0'), 0);
  });

  test('device age groups and filters', () {
    final now = DateTime(2026, 1, 31, 12);
    expect(deviceAge('2026-01-31T03:00:00Z', now: now), DeviceAge.today);
    expect(deviceAge('2026-01-27T03:00:00Z', now: now), DeviceAge.week);
    expect(deviceAge('2026-01-10T03:00:00Z', now: now), DeviceAge.month);
    expect(deviceAge('2025-11-01T03:00:00Z', now: now), DeviceAge.older);
    expect(deviceAge(null, now: now), DeviceAge.older);
    final l = [
      {'sid': '1', 'client': 'web', 'platform': 'windows', 'ip': '1.2.3.4'},
      {'sid': '2', 'client': 'mobile', 'platform': 'android', 'device_name': 'Galaxy', 'location': 'Bangkok'},
    ];
    expect(filterDevices(l, filter: DeviceFilter.web).single['sid'], '1');
    expect(filterDevices(l, filter: DeviceFilter.app).single['sid'], '2');
    expect(filterDevices(l, query: 'bangkok').single['sid'], '2');
    expect(filterDevices(l, query: '1.2.3').single['sid'], '1');
  });

  testWidgets('sign one device out after confirming; cancel sends nothing', (tester) async {
    final (_, api) = await pumpProfilePage(tester, const DevicesScreen(), {
      'GET /api/me/sessions': _sessions(),
      'DELETE /api/me/sessions/web1': {'revoked': 'web1'},
    }, size: const Size(430, 2400));
    // Row → details → sign out (no red icon on every row).
    await tester.tap(find.byKey(const ValueKey('dev-row-web1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('dev-detail-kick-web1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('dev-confirm-cancel')));
    await tester.pumpAndSettle();
    expect(api.callKeys, isNot(contains('DELETE /api/me/sessions/web1')));
    await tester.tap(find.byKey(const ValueKey('dev-row-web1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('dev-detail-kick-web1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('dev-confirm-ok')));
    await tester.pumpAndSettle();
    expect(callCount(api, 'DELETE /api/me/sessions/web1'), 1);
  });

  testWidgets('sign out all other devices', (tester) async {
    final (config, api) = await pumpProfilePage(tester, const DevicesScreen(), {
      'GET /api/me/sessions': _sessions(),
      'POST /api/me/sessions/revoke-others': {'ok': true},
    }, size: const Size(430, 2400));
    expect(find.text('ออกจากระบบ 2 เครื่อง · เครื่องนี้ใช้ต่อได้'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dev-revoke-others')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('dev-confirm-ok')));
    await tester.pumpAndSettle();
    expect(callCount(api, 'POST /api/me/sessions/revoke-others'), 1);
    expect(config.isLoggedIn, isTrue, reason: 'this device stays signed in');
  });

  testWidgets('server says unavailable → this device + a gentle note, not a blank page', (tester) async {
    await pumpProfilePage(tester, const DevicesScreen(), {
      'GET /api/me/sessions': {'list': [], 'current_sid': null, 'unavailable': true},
    });
    expect(find.byKey(const ValueKey('dev-this-device')), findsOneWidget);
    expect(find.text('Galaxy S24'), findsOneWidget, reason: 'name from the headers this app sends');
    expect(find.textContaining(AppVersion.value), findsWidgets);
    expect(find.byKey(const ValueKey('dev-unavailable')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-revoke-others')), findsNothing);
  });

  testWidgets('older server (404) → same: this device + note', (tester) async {
    await pumpProfilePage(tester, const DevicesScreen(), const {});
    expect(find.byKey(const ValueKey('dev-this-device')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-unavailable')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-error')), findsNothing);
  });

  test('same device signed in more than once is one entry; two PCs on Chrome stay two', () {
    final l = <Map<String, dynamic>>[
      {'sid': 'h1', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'app_version': '1.0.1+14'},
      {'sid': 'h2', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'app_version': '1.0.1+14'},
      {'sid': 'h3', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'app_version': '1.0.0+9'},
      {'sid': 'c1', 'client': 'web', 'platform': 'windows', 'user_agent': 'Mozilla/5.0 (Windows NT 10.0) Chrome/120.0 Safari/537.36', 'ip': '1.1.1.1'},
      {'sid': 'c2', 'client': 'web', 'platform': 'windows', 'user_agent': 'Mozilla/5.0 (Windows NT 10.0) Chrome/120.0 Safari/537.36', 'ip': '2.2.2.2'},
    ];
    final m = mergeSameDevices(l);
    expect(m.map((e) => e.map((s) => s['sid']).toList()).toList(), [
      ['h1', 'h2'],
      ['h3'],
      ['c1'],
      ['c2'],
    ]);
  });

  testWidgets('a device signed in twice: one row ×2, sheet lists both, sign out one or all', (tester) async {
    final (_, api) = await pumpProfilePage(tester, const DevicesScreen(), {
      'GET /api/me/sessions': {
        'current_sid': 'me',
        'list': [
          {'sid': 'me', 'client': 'mobile', 'platform': 'android', 'device_name': 'Pixel 8', 'last_seen_at': _isoAgo(Duration.zero), 'current': true},
          {'sid': 'h1', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'app_version': '1.0.1', 'last_seen_at': _isoAgo(const Duration(hours: 1))},
          {'sid': 'h2', 'client': 'mobile', 'platform': 'android', 'device_name': 'HUAWEI SGT-LX9', 'app_version': '1.0.1', 'last_seen_at': _isoAgo(const Duration(hours: 2))},
        ],
      },
      'DELETE /api/me/sessions/h1': {'revoked': 'h1'},
      'DELETE /api/me/sessions/h2': {'revoked': 'h2'},
    }, size: const Size(430, 2400));
    expect(find.byKey(const ValueKey('dev-row-h1')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-row-h2')), findsNothing);
    expect(find.text('×2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dev-row-h1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-kick-h1')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-kick-h2')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dev-sessions-kick-h1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('dev-confirm-ok')));
    await tester.pumpAndSettle();
    expect(callCount(api, 'DELETE /api/me/sessions/h1'), 1);
    expect(callCount(api, 'DELETE /api/me/sessions/h2'), 1);
  });
  test('history capsules combine: time, app / web, still in / ended; reasons and day labels', () {
    final now = DateTime(2026, 12, 7, 15);
    final list = <Map<String, dynamic>>[
      {'sid': 'a', 'client': 'mobile', 'created_at': '2026-12-07T01:00:00Z'},
      {'sid': 'b', 'client': 'web', 'created_at': '2026-12-05T01:00:00Z', 'ended': true, 'ended_reason': 'replaced'},
      {'sid': 'c', 'client': 'mobile', 'created_at': '2026-11-20T01:00:00Z', 'revoked_at': '2026-11-21T01:00:00Z', 'revoked_reason': 'idle'},
      {'sid': 'd', 'client': 'web', 'created_at': '2026-09-20T01:00:00Z', 'ended': true},
    ];
    List<String> ids(List<Map<String, dynamic>> l) => [for (final s in l) s['sid'] as String];
    expect(ids(filterHistory(list, range: HistoryRange.today, now: now)), ['a']);
    expect(ids(filterHistory(list, range: HistoryRange.week, now: now)), ['a', 'b']);
    expect(ids(filterHistory(list, range: HistoryRange.month, now: now)), ['a', 'b', 'c']);
    expect(ids(filterHistory(list, kind: DeviceFilter.web, now: now)), ['b', 'd']);
    expect(ids(filterHistory(list, ended: true, now: now)), ['b', 'c', 'd']);
    expect(ids(filterHistory(list, range: HistoryRange.month, kind: DeviceFilter.web, ended: true, now: now)), ['b']);
    expect(historyEndReason(list[1]), 'มีการเข้าสู่ระบบจากเครื่องอื่น');
    expect(historyEndReason(list[2]), 'ไม่ได้ใช้งานนาน');
    expect(historyEndReason(list[3]), 'ออกจากระบบแล้ว');
    expect(historyDayLabel('2026-12-07T01:00:00Z', now: now), 'วันนี้');
    expect(historyDayLabel('2026-12-06T01:00:00Z', now: now), 'เมื่อวาน');
    expect(historyDayLabel('2026-11-20T01:00:00Z', now: now), '20/11/2569');
  });

  testWidgets('tabs: กำลังใช้ keeps the devices, ประวัติ lists every sign-in with capsules', (tester) async {
    final (_, api) = await pumpProfilePage(tester, const DevicesScreen(), {
      'GET /api/me/sessions': {
        ..._sessions(),
        'history': [
          {'sid': 'me', 'client': 'mobile', 'platform': 'android', 'device_name': 'Pixel 8', 'created_at': _isoAgo(const Duration(hours: 1)), 'current': true},
          {'sid': 'web1', 'client': 'web', 'platform': 'windows', 'user_agent': 'Mozilla/5.0 (Windows NT 10.0) Chrome/120.0 Safari/537.36', 'ip': '203.0.113.9', 'created_at': _isoAgo(const Duration(hours: 3))},
          {'sid': 'old1', 'client': 'web', 'platform': 'macos', 'user_agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit Safari/605.1', 'ip': '198.51.100.4', 'created_at': _isoAgo(const Duration(days: 3)), 'ended': true, 'ended_at': _isoAgo(const Duration(days: 2)), 'ended_reason': 'logout'},
          {'sid': 'old2', 'client': 'mobile', 'platform': 'ios', 'device_name': 'iPhone เก่า', 'created_at': _isoAgo(const Duration(days: 40)), 'ended': true, 'ended_at': _isoAgo(const Duration(days: 39)), 'ended_reason': 'idle'},
        ],
      },
    }, size: const Size(430, 2400));
    expect(api.calls.any((c) => c.path == '/api/me/sessions' && c.queryParameters['history'] == '1'), isTrue);
    expect(find.byKey(const ValueKey('dev-this-device')), findsOneWidget);
    expect(find.text('กำลังใช้ (3)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('dev-tab-history')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-this-device')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const ValueKey('dev-history-count'))).data, 'เข้าสู่ระบบ 4 ครั้ง · 90 วันล่าสุด');
    for (final sid in ['me', 'web1', 'old1', 'old2']) {
      expect(find.byKey(ValueKey('dev-history-$sid')), findsOneWidget);
    }
    expect(find.descendant(of: find.byKey(const ValueKey('dev-history-badge-me')), matching: find.text('เครื่องนี้')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('dev-history-badge-web1')), matching: find.text('ใช้อยู่')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('dev-history-badge-old1')), matching: find.textContaining('ออกจากระบบเอง')), findsOneWidget);

    // Capsules narrow step by step; counts follow the other capsules.
    expect(tester.widget<Text>(find.byKey(const ValueKey('dev-hf-ended-n'))).data, '2');
    await tester.tap(find.byKey(const ValueKey('dev-hf-ended')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-history-web1')), findsNothing);
    expect(find.byKey(const ValueKey('dev-history-old2')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('dev-hf-week-n'))).data, '1');
    await tester.tap(find.byKey(const ValueKey('dev-hf-week')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-history-old2')), findsNothing);
    expect(find.byKey(const ValueKey('dev-history-old1')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('dev-history-count'))).data, 'แสดง 1 จาก 4 ครั้ง · 90 วันล่าสุด');
    await tester.tap(find.byKey(const ValueKey('dev-hf-app')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-history-empty')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dev-hf-clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-history-old2')), findsOneWidget);

    // An ended sign-in: when and why, no sign-out button.
    await tester.tap(find.byKey(const ValueKey('dev-history-old1')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('dev-ended-reason-old1'))).data, 'ออกจากระบบเอง');
    expect(find.byKey(const ValueKey('dev-ended-at-old1')), findsOneWidget);
    expect(find.byKey(const ValueKey('dev-detail-kick-old1')), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    // Still signed in: the usual sheet, with sign-out.
    await tester.tap(find.byKey(const ValueKey('dev-history-web1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-detail-kick-web1')), findsOneWidget);
  });

  testWidgets('older server without history → a note in ประวัติ', (tester) async {
    await pumpProfilePage(tester, const DevicesScreen(), {'GET /api/me/sessions': _sessions()}, size: const Size(430, 1600));
    await tester.tap(find.byKey(const ValueKey('dev-tab-history')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-history-unavailable')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dev-tab-active')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dev-this-device')), findsOneWidget);
  });
}
