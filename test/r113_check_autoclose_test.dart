import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/calendar/visit_check_sheet.dart';
import 'package:nextx_mobile/screens/hr/attendance_punch_sheet.dart';
import 'package:nextx_mobile/services/location_service.dart';

import 'support/fake_api.dart';

class _FakeGps extends LocationService {
  @override
  Future<GeoFix> currentFix() async => const GeoFix(latitude: 13.7466, longitude: 100.5393, accuracy: 8);
}

Future<FakeNextxAdapter> _pump(WidgetTester tester, Map<String, Object?> replies, Future<void> Function(BuildContext) open) async {
  SharedPreferences.setMockInitialValues({});
  final adapter = FakeNextxAdapter(replies);
  final config = AppConfig();
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '1', businessId: '1', displayName: 'QA', menusLoaded: true, menuKeys: ['attendance', 'calendar']));
  config.apiClient.debugSetHttpAdapter(adapter);
  tester.view.physicalSize = const Size(420, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: MaterialApp(
      home: Builder(builder: (context) => Scaffold(body: TextButton(onPressed: () => open(context), child: const Text('open')))),
    ),
  ));
  await tester.tap(find.text('open'));
  await _settle(tester, 10);
  return adapter;
}

Future<void> _settle(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  testWidgets('clock in: ✓ shows, then the sheet closes by itself; summary stays in a snackbar', (tester) async {
    PunchResult? result;
    await _pump(
      tester,
      {
        'POST /api/hr/attendance/clock-in': {
          'ok': true,
          'points': {'total': 5, 'balance': 40, 'awarded': []},
          'location_check': {'place': {'name': 'สำนักงานใหญ่'}, 'distance_m': 20, 'inside': true},
        },
      },
      (ctx) async => result = await showAttendancePunchSheet(ctx, clockIn: true, location: _FakeGps()),
    );
    await tester.tap(find.byKey(const ValueKey('punch-confirm')));
    await _settle(tester, 6);
    expect(find.text('ลงเวลาเข้าสำเร็จ'), findsOneWidget, reason: 'the ✓ is shown first');
    expect(result, isNull, reason: 'not closed yet');

    await tester.pump(PunchSheetTiming.autoClose);
    await _settle(tester, 8);
    expect(find.byKey(const ValueKey('punch-done')), findsNothing, reason: 'closed without tapping เสร็จสิ้น');
    expect(result?.clockIn, isTrue);
    final snack = find.byKey(const ValueKey('punch-snack'));
    expect(snack, findsOneWidget);
    final text = tester.widget<Text>(find.descendant(of: snack, matching: find.byType(Text)).first).data!;
    expect(text, startsWith('ลงเวลาเข้า '));
    expect(text, contains('+5 คะแนน'));
    expect(text, contains('อยู่ในพื้นที่ สำนักงานใหญ่'));

    // "ดู" reopens the details.
    await tester.tap(find.text('ดู'));
    await _settle(tester);
    expect(find.text('ลงเวลาเข้าสำเร็จ'), findsOneWidget);
  });

  testWidgets('clock in: tapping เสร็จสิ้น during the ✓ closes at once (no double pop)', (tester) async {
    PunchResult? result;
    await _pump(tester, {'POST /api/hr/attendance/clock-in': {'ok': true}}, (ctx) async => result = await showAttendancePunchSheet(ctx, clockIn: true, location: _FakeGps()));
    await tester.tap(find.byKey(const ValueKey('punch-confirm')));
    await _settle(tester, 6);
    await tester.tap(find.byKey(const ValueKey('punch-finish')));
    await _settle(tester, 6);
    expect(result?.clockIn, isTrue);
    await tester.pump(PunchSheetTiming.autoClose * 2);
    await _settle(tester, 4);
    expect(find.text('open'), findsOneWidget, reason: 'the page underneath was not popped by the timer');
  });

  testWidgets('quick punch (autoConfirm): punches as soon as there is a location, then closes', (tester) async {
    PunchResult? result;
    final adapter = await _pump(tester, {'POST /api/hr/attendance/clock-out': {'ok': true}}, (ctx) async => result = await showAttendancePunchSheet(ctx, clockIn: false, location: _FakeGps(), autoConfirm: true));
    await _settle(tester, 8);
    expect(adapter.callKeys, contains('POST /api/hr/attendance/clock-out'), reason: 'no confirm tap needed');
    await tester.pump(PunchSheetTiming.autoClose);
    await _settle(tester, 8);
    expect(result?.clockIn, isFalse);
  });

  testWidgets('visit check-in: ✓ then closes by itself; snackbar has the time', (tester) async {
    VisitCheckResult? result;
    await _pump(
      tester,
      {
        'GET /api/activity/7/checkin/validate': {'allowed': true, 'button': true},
        'POST /api/activity/7/checkin': {'ok': true},
      },
      (ctx) async => result = await showVisitCheckSheet(ctx, activityId: '7', checkIn: true, location: _FakeGps()),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'ยืนยันเช็คอิน'));
    await _settle(tester, 6);
    expect(find.text('เช็คอินสำเร็จ'), findsOneWidget);
    await tester.pump(VisitCheckTiming.autoClose);
    await _settle(tester, 8);
    expect(find.byKey(const ValueKey('visit-check-finish')), findsNothing);
    expect(result?.checkIn, isTrue);
    expect(find.byKey(const ValueKey('visit-check-snack')), findsOneWidget);
    expect(find.textContaining(RegExp(r'^เช็คอินสำเร็จ \d\d:\d\d$')), findsOneWidget);
  });
}
