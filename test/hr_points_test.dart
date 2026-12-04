import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/app_routes.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/core/navigation/route_access.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/hr/attendance_places.dart';
import 'package:nextx_mobile/screens/hr/attendance_punch_sheet.dart';
import 'package:nextx_mobile/screens/hr/attendance_screen.dart';
import 'package:nextx_mobile/screens/hr/points_screen.dart';
import 'package:nextx_mobile/services/location_service.dart';
import 'package:nextx_mobile/services/checkout_reminder.dart';
import 'package:nextx_mobile/screens/hr/points_widgets.dart';

import 'support/fake_api.dart';

class _FakeGps extends LocationService {
  @override
  Future<GeoFix> currentFix() async => const GeoFix(latitude: 13.7466, longitude: 100.5393, accuracy: 8, address: 'สยาม กรุงเทพฯ');
}

Future<(AppConfig, FakeNextxAdapter)> _pump(WidgetTester tester, Widget home, Map<String, Object?> replies) async {
  SharedPreferences.setMockInitialValues({});
  final adapter = FakeNextxAdapter(replies);
  final config = AppConfig();
  config.debugOverrideSession(
    const SessionState(accessToken: 't', userId: '1', businessId: '1', displayName: 'QA User', menusLoaded: true, menuKeys: ['attendance']),
  );
  config.apiClient.debugSetHttpAdapter(adapter);
  tester.view.physicalSize = const Size(420, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: config,
      child: MaterialApp(home: home),
    ),
  );
  await _settle(tester, 8);
  return (config, adapter);
}

Future<void> _settle(WidgetTester tester, [int n = 14]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

Map<String, Object?> _day(String date, int weekday, String status) => {
  'date': date,
  'weekday': weekday,
  'working': weekday >= 1 && weekday <= 5,
  'status': status,
};

final _summary = {
  'enabled': true,
  'balance': 42,
  'earned_this_month': 30,
  'earned_this_week': 10,
  'today': {'date': '2026-12-01', 'is_working_day': true, 'checkin_deadline': '09:00', 'checkout_from': '18:00'},
  'week': {
    'week_start': '2026-11-30',
    'week_end': '2026-12-06',
    'days': [
      _day('2026-11-30', 1, 'ok'),
      _day('2026-12-01', 2, 'today'),
      _day('2026-12-02', 3, 'pending'),
      _day('2026-12-03', 4, 'holiday'),
      _day('2026-12-04', 5, 'pending'),
      _day('2026-12-05', 6, 'off'),
      _day('2026-12-06', 0, 'off'),
    ],
    'working_days': 4,
    'done_days': 1,
    'remaining_days': 3,
    'achieved': false,
    'still_possible': true,
    'bonus_points': 10,
  },
  'rules': {
    'enabled': true,
    'weekdays': [1, 2, 3, 4, 5],
    'start': '09:00',
    'end': '18:00',
    'holidays': [
      {'date': '2026-12-03', 'name': 'หยุด'},
    ],
    'checkin': {'enabled': true, 'points': 5, 'on_time_only': true, 'grace_minutes': 0},
    'checkout': {'enabled': true, 'points': 5, 'not_before_end': true, 'require_checkin': true},
    'complete_day': {'enabled': false, 'points': 0},
    'weekly_bonus': {'enabled': true, 'points': 10, 'require': 'checkin_and_checkout_on_time'},
  },
};

void main() {
  testWidgets('points screen: balance, weekly bonus progress, rules and history', (tester) async {
    final (_, adapter) = await _pump(tester, const HrPointsScreen(), {
      'GET /api/hr/points/me/summary': {'summary': _summary},
      'GET /api/hr/points/me/history': {
        'items': [
          {
            'id': 3,
            'delta': 5,
            'balance_after': 42,
            'entry_type': 'checkin',
            'work_date': '2026-11-30',
            'note': 'เช็คอินตรงเวลา',
            'created_at': '2026-11-30T01:55:00.000Z',
          },
          {
            'id': 2,
            'delta': -3,
            'balance_after': 37,
            'entry_type': 'admin_adjust',
            'note': 'ปรับคะแนนโดยผู้ดูแล: test',
            'created_at': '2026-11-29T05:00:00.000Z',
          },
        ],
        'has_more': false,
      },
    });
    await _settle(tester);
    expect(find.byKey(const ValueKey('points-hero')), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('ตรงเวลาอีก 3 วัน รับโบนัส +10'), findsOneWidget);
    expect(find.text('เช็คอินไม่เกิน 09:00 น. รับ +5'), findsOneWidget);
    expect(find.text('เช็คอินตรงเวลา'), findsOneWidget);
    expect(find.text('+5'), findsWidgets);
    expect(find.text('-3'), findsOneWidget);
    expect(adapter.calls.firstWhere((c) => c.path == '/api/hr/points/me/history').queryParameters['limit'], 30);
  });

  testWidgets('points screen: company has points off → says so', (tester) async {
    await _pump(tester, const HrPointsScreen(), {
      'GET /api/hr/points/me/summary': {
        'summary': {'enabled': false, 'balance': 0},
      },
      'GET /api/hr/points/me/history': {'items': [], 'has_more': false},
    });
    await _settle(tester);
    expect(find.text('บริษัทยังไม่เปิดใช้คะแนนลงเวลา'), findsOneWidget);
  });

  testWidgets('clock in → success screen shows the points earned', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showAttendancePunchSheet(context, clockIn: true, location: _FakeGps()),
            child: const Text('open'),
          ),
        ),
      ),
      {
        'POST /api/hr/attendance/clock-in': {
          'attendance': {'id': 1},
          'points': {
            'enabled': true,
            'total': 15,
            'balance': 57,
            'awarded': [
              {'entry_type': 'checkin', 'delta': 5, 'note': 'เช็คอินตรงเวลา'},
              {'entry_type': 'weekly_bonus', 'delta': 10, 'note': 'โบนัสตรงเวลาครบสัปดาห์'},
            ],
          },
        },
      },
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('punch-confirm')));
    await _settle(tester);
    expect(find.text('ลงเวลาเข้าสำเร็จ'), findsOneWidget);
    expect(find.byKey(const ValueKey('punch-points')), findsOneWidget);
    expect(find.text('+15 คะแนน'), findsOneWidget);
    expect(find.text('🎉 ได้โบนัสตรงเวลาครบสัปดาห์!'), findsOneWidget);
  });

  testWidgets('clock in on an older server (no points) → no badge', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showAttendancePunchSheet(context, clockIn: true, location: _FakeGps()),
            child: const Text('open'),
          ),
        ),
      ),
      {
        'POST /api/hr/attendance/clock-in': {'ok': true},
      },
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('punch-confirm')));
    await _settle(tester);
    expect(find.text('ลงเวลาเข้าสำเร็จ'), findsOneWidget);
    expect(find.byKey(const ValueKey('punch-points')), findsNothing);
  });

  testWidgets('attendance page shows the points card when points are on', (tester) async {
    await _pump(tester, const AttendanceScreen(), {
      'GET /api/hr/attendance/summary': {'summary': null},
      'GET /api/hr/attendance': [],
      'GET /api/hr/points/me/summary': {'summary': _summary},
    });
    await _settle(tester);
    expect(find.byKey(const ValueKey('att-points')), findsOneWidget);
    expect(find.text('42 คะแนน'), findsOneWidget);
    expect(find.text('เข้างานไม่เกิน 09:00'), findsOneWidget);
  });

  testWidgets('attendance page without the points API → no card, no error', (tester) async {
    await _pump(tester, const AttendanceScreen(), {
      'GET /api/hr/attendance/summary': {'summary': null},
      'GET /api/hr/attendance': [],
    });
    await _settle(tester);
    expect(find.byKey(const ValueKey('att-points')), findsNothing);
    expect(find.text('ลงเวลาเข้า'), findsWidgets);
  });

  testWidgets('punch sheet: off-site toggle is sent as work_mode and the check-out hint shows', (tester) async {
    final (_, adapter) = await _pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showAttendancePunchSheet(context, clockIn: true, location: _FakeGps()),
            child: const Text('open'),
          ),
        ),
      ),
      {
        'POST /api/hr/attendance/clock-in': {
          'attendance': {'id': 1},
          'points': {
            'enabled': true,
            'total': 0,
            'awarded': [],
            'pending': {'needs': 'checkout', 'potential': 10},
          },
        },
      },
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    expect(find.byKey(const ValueKey('punch-work-mode')), findsOneWidget);
    await tester.tap(find.text('นอกสถานที่'));
    await _settle(tester);
    expect(find.byKey(const ValueKey('punch-offsite-hint')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('punch-confirm')));
    await _settle(tester);
    final call = adapter.calls.firstWhere((c) => c.path == '/api/hr/attendance/clock-in');
    expect((call.data as Map)['work_mode'], 'offsite');
    expect(find.byKey(const ValueKey('points-pending')), findsOneWidget);
    expect(find.text('อย่าลืมเช็คเอาท์เพื่อรับ +10 คะแนน'), findsOneWidget);
  });

  testWidgets('points history: grouped by work day, backdated fix badge', (tester) async {
    await _pump(tester, const HrPointsScreen(), {
      'GET /api/hr/points/me/summary': {'summary': _summary},
      'GET /api/hr/points/me/history': {
        'items': [
          {
            'id': 9,
            'delta': -10,
            'balance_after': 0,
            'entry_type': 'recalc',
            'ref_entry_type': 'attendance_day',
            'recalc_run_id': 4,
            'entry_date': '2026-11-27',
            'work_date': '2026-11-27',
            'note': 'หักคืนย้อนหลัง: ลงเวลาครบตามเงื่อนไข',
            'created_at': '2026-12-04T07:00:00.000Z',
          },
          {
            'id': 8,
            'delta': 10,
            'balance_after': 10,
            'entry_type': 'attendance_day',
            'entry_date': '2026-11-27',
            'work_date': '2026-11-27',
            'note': 'ลงเวลาครบตามเงื่อนไข',
            'created_at': '2026-11-27T11:00:00.000Z',
          },
        ],
        'has_more': false,
      },
    });
    await _settle(tester);
    expect(find.byKey(const ValueKey('points-recalc-badge')), findsOneWidget);
    expect(find.text('ปรับย้อนหลัง #4'), findsOneWidget);
    expect(find.textContaining('ของวันที่'), findsOneWidget);
  });

  test('points helpers: work-day grouping, pending text, reasons, mode rules', () {
    final g = groupPointsByWorkDay([
      {'id': 3, 'entry_date': '2026-12-01', 'created_at': '2026-12-04T10:00:00Z'},
      {'id': 2, 'work_date': '2026-12-01', 'created_at': '2026-12-01T03:00:00Z'},
      {'id': 1, 'week_start': '2026-11-23', 'created_at': '2026-11-28T03:00:00Z'},
    ]);
    expect([for (final x in g) '${x.date}:${x.items.length}'], ['2026-12-01:2', '2026-11-23:1']);
    expect(pointsPendingText({'needs': 'checkout', 'potential': 10}), 'อย่าลืมเช็คเอาท์เพื่อรับ +10 คะแนน');
    expect(pointsPendingText({'needs': 'checkout', 'potential': 10, 'checkout_from': '18:00'}, nowHm: '17:00'), 'เช็คเอาท์ตั้งแต่ 18:00 น. เพื่อรับ +10 คะแนน');
    expect(pointsPendingText({'needs': 'checkout', 'potential': 0}), isNull);
    expect(pointsReasonText({'code': 'late', 'th': 'เช็คอินเกิน 09:05', 'en': 'Checked in after 09:05'}), 'เช็คอินเกิน 09:05');
    final lines = pointsRuleLines({
      'rule_mode': 'office_checkout',
      'points_day': 10,
      'start': '09:00',
      'end': '18:00',
      'weekdays': [1, 2, 3, 4, 5],
      'checkin': {'grace_minutes': 5},
    }).map((e) => e.$2).toList();
    expect(lines, contains('เช็คอินไม่เกิน 09:05 น. ในรัศมีบริษัท แล้วเช็คเอาท์ (ที่ไหนก็ได้) รับ +10'));
    expect(lines.last, contains('นอกสถานที่'));
  });

  test('check-out reminder: end + 15 min today, only when points are pending', () {
    final now = DateTime(2026, 12, 4, 9, 2);
    expect(CheckoutReminder.remindAt(now: now, end: '18:00', potential: 10), DateTime(2026, 12, 4, 18, 15));
    expect(CheckoutReminder.remindAt(now: now, end: '18:00', potential: 0), isNull);
    expect(CheckoutReminder.remindAt(now: DateTime(2026, 12, 4, 19), end: '18:00', potential: 10), isNull);
  });

  test('points notification opens the points screen; same access as attendance', () {
    expect(notificationDeepLink('/hr/points', extra: 'hr_points'), AppRoutes.hrPoints);
    expect(requiredMenusFor(AppRoutes.hrPoints), contains('attendance'));
  });

  testWidgets('clock in outside the office → warned before, flagged after (not blocked)', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showAttendancePunchSheet(context, clockIn: true, location: _FakeGps()),
            child: const Text('open'),
          ),
        ),
      ),
      {
        'GET /api/hr/attendance/places': {
          'places': [
            {'id': 'hq', 'name': 'สำนักงานใหญ่', 'lat': 13.7646, 'lng': 100.5393, 'radius_m': 200},
          ],
        },
        'POST /api/hr/attendance/clock-in': {
          'attendance': {'id': 1},
          'location_check': {
            'place': {'id': 'hq', 'name': 'สำนักงานใหญ่'},
            'distance_m': 2002,
            'inside': false,
            'radius_m': 200,
          },
        },
      },
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    expect(find.text('นอกพื้นที่ สำนักงานใหญ่ · 2.0 กม.'), findsOneWidget);
    expect(find.text('ยังลงเวลาได้ ระบบจะบันทึกระยะไว้ให้ HR'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('punch-confirm')));
    await _settle(tester);
    expect(find.text('ลงเวลาเข้าสำเร็จ'), findsOneWidget);
    expect(find.text('นอกพื้นที่ สำนักงานใหญ่ · 2.0 กม.'), findsOneWidget);
  });

  testWidgets('attendance history marks a punch made outside the office', (tester) async {
    await _pump(tester, const AttendanceScreen(), {
      'GET /api/hr/attendance/summary': {'summary': null},
      'GET /api/hr/attendance': [
        {'id': 1, 'work_date': '2026-11-27', 'clock_in_at': '2026-11-27T02:21:00Z', 'clock_in_outside': 1, 'clock_in_distance_m': 2002},
      ],
    });
    await _settle(tester);
    expect(find.byKey(const ValueKey('att-row-outside')), findsOneWidget);
    expect(find.text('นอกพื้นที่ · 2.0 กม.'), findsOneWidget);
  });

  test('nearest office: inside wins, distance in metres', () {
    final near = nearestAttendancePlace(
      [
        {'name': 'A', 'lat': 13.7466, 'lng': 100.5393, 'radius_m': 200},
        {'name': 'B', 'lat': 13.8, 'lng': 100.6, 'radius_m': 300},
      ],
      13.7468,
      100.5395,
    )!;
    expect(near['inside'], isTrue);
    expect((near['place'] as Map)['name'], 'A');
    expect(near['distance_m'], lessThan(50));
  });
}
