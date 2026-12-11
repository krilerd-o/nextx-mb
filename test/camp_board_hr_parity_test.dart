import 'dart:convert';

import 'package:dio/dio.dart' show RequestOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/fsm/service_more.dart';
import 'package:nextx_mobile/screens/hr/attendance_records_screen.dart';
import 'package:nextx_mobile/screens/workspace/board_camp_sheet.dart';

import 'support/fake_api.dart';

Map<String, dynamic> bodyOf(RequestOptions c) => Map<String, dynamic>.from(c.data is String ? jsonDecode(c.data as String) as Map : c.data as Map);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> settle(WidgetTester t, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  Future<FakeNextxAdapter> pump(WidgetTester tester, Widget home, Map<String, Object?> replies, {Size size = const Size(420, 1400)}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async => null);
    final adapter = FakeNextxAdapter(replies);
    final config = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    config.debugOverrideSession(SessionState(accessToken: 't', userId: '1', businessId: '1', businessRole: 'admin', menusLoaded: true, menuKeys: const ['deal', 'workspace', 'hr']));
    config.apiClient.debugSetHttpAdapter(adapter);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(home: home)));
    await settle(tester, 6);
    return adapter;
  }

  Future<void> drain(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  }

  group('deal handoff (item 2)', () {
    testWidgets('code prefilled from the deal; a taken code blocks create and offers a suggestion', (tester) async {
      final a = await pump(
        tester,
        Scaffold(body: Builder(builder: (ctx) => TextButton(onPressed: () => showDealWorkspaceHandoff(ctx, '14', afterWon: true), child: const Text('go')))),
        {
          'GET /api/entity/deal/14/workspace': {'suggest_name': 'D26121100002', 'suggest_code': 'XYZCRM', 'deal_code': 'XYZ-CRM', 'is_closed_won': true},
          'GET /api/boards/code-availability': {'available': false, 'normalized': 'XYZCRM', 'suggestion': 'XYZCRM2'},
          'POST /api/entity/deal/14/workspace': {'board_id': 19, 'board_name': 'D26121100002', 'created': true, 'camp_room': {'id': 9, 'name': 'xyzcrm2'}},
        },
      );
      await tester.tap(find.text('go'));
      await settle(tester, 6);
      final code = tester.widget<TextField>(find.byKey(const ValueKey('deal-ws-code')));
      expect(code.controller!.text, 'XYZCRM');
      expect(find.text('รหัสนี้ถูกใช้แล้ว'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('deal-ws-ok'))).onPressed, isNull, reason: 'create is blocked while the code is taken');

      a.replies['GET /api/boards/code-availability'] = {'available': true, 'normalized': 'XYZCRM2', 'suggestion': null};
      await tester.tap(find.byKey(const ValueKey('deal-ws-code-suggest')));
      await settle(tester, 6);
      expect(find.text('รหัสนี้ถูกใช้แล้ว'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('deal-ws-camp')));
      await settle(tester, 2);
      expect(find.byKey(const ValueKey('camp-member-mode')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('deal-ws-ok')));
      await settle(tester, 6);
      final b = bodyOf(a.calls.lastWhere((c) => c.method == 'POST' && c.path.endsWith('/deal/14/workspace')));
      expect(b['code'], 'XYZCRM2');
      expect(b['camp'], {'enabled': true, 'member_mode': 'all', 'member_ids': <int>[]});
      expect(find.textContaining('#xyzcrm2'), findsOneWidget);
      await drain(tester);
    });
  });

  group('board Camp room (item 7)', () {
    testWidgets('no room yet → create with board members', (tester) async {
      final a = await pump(
        tester,
        Scaffold(body: Builder(builder: (ctx) => TextButton(onPressed: () => showBoardCampSheet(ctx, {'id': 13, 'code': 'UIT', 'name': 'UI test'}), child: const Text('go')))),
        {
          'GET /api/boards/13/camp-room': {'board_id': 13, 'room': null, 'suggest_name': 'uit'},
          'POST /api/boards/13/camp-room': {'id': 7, 'name': 'uit', 'created': true, 'member_count': 2},
        },
      );
      await tester.tap(find.text('go'));
      await settle(tester, 6);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('board-camp-name'))).controller!.text, 'uit');
      await tester.tap(find.byKey(const ValueKey('board-camp-create')));
      await settle(tester, 6);
      final b = bodyOf(a.calls.lastWhere((c) => c.method == 'POST'));
      expect(b, {'name': 'uit', 'member_mode': 'board', 'member_ids': <int>[]});
      await drain(tester);
    });

    testWidgets('room exists → open it', (tester) async {
      await pump(
        tester,
        Scaffold(body: Builder(builder: (ctx) => TextButton(onPressed: () => showBoardCampSheet(ctx, {'id': 18, 'code': 'XYZCRM'}), child: const Text('go')))),
        {'GET /api/boards/18/camp-room': {'board_id': 18, 'room': {'id': 6, 'name': 'xyzcrm', 'member_count': 3}, 'suggest_name': 'xyzcrm'}},
      );
      await tester.tap(find.text('go'));
      await settle(tester, 6);
      expect(find.text('#xyzcrm'), findsOneWidget);
      expect(find.byKey(const ValueKey('board-camp-open')), findsOneWidget);
      expect(find.byKey(const ValueKey('board-camp-create')), findsNothing);
      await drain(tester);
    });
  });

  group('HR attendance records (item 5)', () {
    test('range presets', () {
      final t = DateTime(2026, 12, 11); // Friday
      expect(attendancePresetRange('week', t), ('2026-12-07', '2026-12-11'));
      expect(attendancePresetRange('7d', t), ('2026-12-05', '2026-12-11'));
      expect(attendancePresetRange('month', t), ('2026-12-01', '2026-12-11'));
      expect(attendancePresetRange('last_month', t), ('2026-11-01', '2026-11-30'));
      expect(attendanceHours(538), '8:58 ชม.');
    });

    Map<String, dynamic> data({String? onlyStatus}) {
      final rows = [
        {'user_id': 1, 'user_name': 'Admin System', 'work_date': '2026-12-11', 'clock_in_at': '2026-12-11T01:42:00.000Z', 'clock_out_at': '2026-12-11T10:40:00.000Z', 'worked_minutes': 538, 'late_minutes': 0, 'status': 'on_time'},
        {'user_id': 8, 'user_name': 'Tech', 'work_date': '2026-12-08', 'clock_in_at': null, 'clock_out_at': null, 'worked_minutes': 0, 'late_minutes': 0, 'status': 'absent'},
      ].where((r) => onlyStatus == null || r['status'] == onlyStatus).toList();
      return {
        'list': rows,
        'total': rows.length,
        'departments': ['บริการ', 'บริหาร'],
        'summary': {
          'kpi': {'employees': 3, 'present_days': 24, 'expected_days': 25, 'attendance_rate': 96, 'on_time': 15, 'late': 6, 'total_late_minutes': 42, 'absent': 1, 'leave': 2, 'missing_out': 5, 'on_time_rate': 62.5, 'avg_worked_minutes': 540},
          'trend': [
            {'date': '2026-12-10', 'working': true, 'present': 3, 'on_time': 2, 'late': 1, 'absent': 0, 'leave': 0},
            {'date': '2026-12-11', 'working': true, 'present': 2, 'on_time': 2, 'late': 0, 'absent': 1, 'leave': 0},
          ],
          'employees': [
            {'user_id': 8, 'user_name': 'Tech', 'department': 'บริการ', 'present': 8, 'on_time': 4, 'late': 2, 'late_minutes': 14, 'absent': 1, 'leave': 0, 'on_time_rate': 50},
          ],
        },
      };
    }

    testWidgets('KPI, trend, list; tapping a KPI filters by status; phone width has no overflow', (tester) async {
      final a = await pump(tester, const AttendanceRecordsScreen(), {'GET /api/hr/attendance/records': data()}, size: const Size(390, 900));
      expect(find.text('96%'), findsOneWidget);
      expect(find.byKey(const ValueKey('att-trend')), findsOneWidget);
      expect(find.text('Admin System'), findsOneWidget);
      expect(find.text('09:00'), findsNothing);
      expect(find.textContaining('08:42'), findsOneWidget, reason: 'punch shown in Bangkok time');
      a.replies['GET /api/hr/attendance/records'] = data(onlyStatus: 'absent');
      await tester.ensureVisible(find.byKey(const ValueKey('att-kpi-absent')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('att-kpi-absent')));
      await settle(tester, 6);
      final last = a.calls.lastWhere((c) => c.path == '/api/hr/attendance/records');
      expect(last.queryParameters['status'], 'absent');
      expect(find.text('Admin System'), findsNothing);
      expect(find.text('Tech'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await drain(tester);
    });
  });
}
