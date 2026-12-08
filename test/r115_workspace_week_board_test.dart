import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/thai_time.dart';
import 'package:nextx_mobile/core/workspace_models.dart';
import 'package:nextx_mobile/core/workspace_week.dart';
import 'package:nextx_mobile/screens/workspace/workspace_board_screen.dart';
import 'package:nextx_mobile/screens/workspace/workspace_home_screen.dart';

import 'support/fake_api.dart';

Map<String, dynamic> _json(RequestOptions o) =>
    o.data is String ? jsonDecode(o.data as String) as Map<String, dynamic> : Map<String, dynamic>.from(o.data as Map);

const _session = SessionState(accessToken: 't', userId: '5', businessId: '1', menusLoaded: true, menuKeys: ['workspace']);

Future<void> _settle(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final monday = wsMondayOf(thaiNow());
  DateTime day(int i) => DateTime(monday.year, monday.month, monday.day + i);
  final tue = wsYmd(day(1));
  final wed = wsYmd(day(2));
  final thu = wsYmd(day(3));

  final statuses = [
    {'id': 1, 'label_th': 'To do', 'sequence': 1, 'is_initial': 1, 'color': '#64748B'},
    {'id': 3, 'label_th': 'เสร็จ', 'sequence': 3, 'is_done': 1, 'color': '#10B981'},
    {'id': 9, 'label_th': 'ยกเลิก', 'sequence': 4, 'color': '#EF4444'},
  ];
  List<Map<String, dynamic>> tasks() => [
        {'id': 11, 'item_no': 1, 'title': '[QA] งานวันอังคาร', 'type': 'task', 'status_id': 1, 'assignee_id': 5, 'start_date': tue, 'end_date': tue},
        {'id': 12, 'item_no': 2, 'title': '[QA] ไม่มีวันเริ่ม', 'type': 'task', 'status_id': 1, 'assignee_id': 5},
        {'id': 13, 'item_no': 3, 'title': '[QA] งานของนก', 'type': 'task', 'status_id': 1, 'assignee_id': 6, 'start_date': tue},
        {'id': 14, 'item_no': 4, 'title': '[QA] เสร็จสัปดาห์ก่อน', 'type': 'task', 'status_id': 3, 'assignee_id': 5, 'start_date': wsYmd(day(-4))},
        {'id': 15, 'item_no': 5, 'title': '[QA] สัปดาห์หน้า', 'type': 'task', 'status_id': 1, 'assignee_id': 5, 'start_date': wsYmd(day(8))},
        {'id': 16, 'item_no': 6, 'title': '[QA] ยกเลิกแล้ว', 'type': 'task', 'status_id': 9, 'assignee_id': 5, 'start_date': tue},
        {'id': 17, 'item_no': 7, 'title': '[QA] เช็คลิสต์', 'type': 'checklist', 'status_id': 1, 'assignee_id': 5, 'start_date': tue, 'parent_id': 11},
        {'id': 18, 'item_no': 8, 'title': '[QA] เสาร์', 'type': 'task', 'status_id': 1, 'assignee_id': 5, 'start_date': wsYmd(day(5))},
      ];
  final epics = [
    {'id': 7, 'item_no': 9, 'title': '[QA] Epic วันพุธ', 'status_id': 1, 'assignee_id': 5, 'start_date': wed, 'end_date': wsYmd(day(10))},
  ];

  Future<FakeNextxAdapter> pumpBoard(
    WidgetTester tester, {
    bool resetPrefs = true,
    Map<String, Map<String, Object?>>? errorsFor,
    Map<String, Object?> more = const {},
    List<Map<String, dynamic>> extraTasks = const [],
  }) async {
    if (resetPrefs) SharedPreferences.setMockInitialValues({'ws_board_views__1': jsonEncode({'last': 'weekly'})});
    final adapter = FakeNextxAdapter({
      'GET /api/boards/1/statuses': statuses,
      'GET /api/boards/1/tasks': {'list': [...tasks(), ...extraTasks]},
      'GET /api/boards/1/epics': {'list': epics},
      'GET /api/boards/1': {'id': 1, 'code': 'QAM', 'name': '[QA] Mobile board'},
      'GET /api/users': {'list': [{'id': 5, 'first_name': 'QA', 'last_name': 'Tester'}, {'id': 6, 'first_name': 'Nok'}]},
      'GET /api/boards/1/sprints': {'list': []},
      'GET /api/boards/1/list-preference': {},
      'POST /api/me/recent-boards': {'ok': true},
      'PUT /api/boards/1/tasks/11': {'id': 11},
      'PUT /api/boards/1/tasks/12': {'id': 12},
      'PUT /api/boards/1/epics/7': {'id': 7},
      'POST /api/boards/1/tasks': {'id': 99},
      ...more,
    }, statusFor: {if (errorsFor != null) for (final k in errorsFor.keys) k: 500}, errorsFor: errorsFor);
    final config = AppConfig()..debugOverrideSession(_session);
    config.apiClient.debugSetHttpAdapter(adapter);
    // Wide: every column is laid out.
    tester.view.physicalSize = const Size(2400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: config,
      child: const MaterialApp(home: WorkspaceBoardScreen(board: {'id': 1, 'name': '[QA] Mobile board', 'code': 'QAM'})),
    ));
    await _settle(tester);
    if (find.byKey(const ValueKey('ws-weekly')).evaluate().isEmpty) {
      await tester.ensureVisible(find.byKey(const ValueKey('ws-view-weekly')));
      await tester.tap(find.byKey(const ValueKey('ws-view-weekly')));
      await _settle(tester);
    }
    return adapter;
  }

  Finder inCol(String col, String text) => find.descendant(of: find.byKey(ValueKey('ws-week-col-$col')), matching: find.text(text));
  Finder card(String key) => find.byKey(ValueKey('ws-week-card-$key'));

  /// Long-press [from], drag to [to]'s centre, release.
  Future<void> drag(WidgetTester tester, Finder from, Finder to) async {
    final a = tester.getCenter(from);
    final b = tester.getCenter(to);
    final g = await tester.startGesture(a);
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(Offset.lerp(a, b, i / 10)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await _settle(tester);
  }

  group('board', () {
    testWidgets('a column per day after "ค้าง"; a card sits on its Start Date; my work first', (tester) async {
      await pumpBoard(tester);
      expect(find.byKey(const ValueKey('ws-week-col-remain')), findsOneWidget);
      for (var i = 0; i < 5; i++) {
        expect(find.byKey(ValueKey('ws-week-col-${wsYmd(day(i))}')), findsOneWidget);
      }
      expect(find.byKey(ValueKey('ws-week-col-${wsYmd(day(5))}')), findsNothing, reason: 'weekend off by default');
      expect(inCol(tue, '[QA] งานวันอังคาร'), findsOneWidget);
      expect(inCol(wed, '[QA] Epic วันพุธ'), findsOneWidget);
      expect(inCol(kWsRemain, '[QA] ไม่มีวันเริ่ม'), findsOneWidget);
      expect(inCol(kWsRemain, 'ไม่มีวันเริ่ม'), findsOneWidget);
      for (final t in ['[QA] งานของนก', '[QA] เสร็จสัปดาห์ก่อน', '[QA] สัปดาห์หน้า', '[QA] ยกเลิกแล้ว', '[QA] เช็คลิสต์']) {
        expect(find.text(t), findsNothing, reason: t);
      }
      expect(find.byKey(const ValueKey('ws-mine-toggle')), findsNothing, reason: 'the week has its own person picker');

      // Everyone → Nok's card too; weekend → Saturday.
      await tester.tap(find.byKey(const ValueKey('ws-week-who')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('ws-week-who-all')));
      await _settle(tester);
      expect(inCol(tue, '[QA] งานของนก'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ws-week-weekend')));
      await _settle(tester);
      expect(inCol(wsYmd(day(5)), '[QA] เสาร์'), findsOneWidget);

      // Remembered for the board.
      await tester.pumpWidget(const SizedBox());
      await pumpBoard(tester, resetPrefs: false);
      expect(inCol(wsYmd(day(5)), '[QA] เสาร์'), findsOneWidget);
      expect(inCol(tue, '[QA] งานของนก'), findsOneWidget);

      // Next week: the card that starts then.
      await tester.tap(find.byKey(const ValueKey('ws-week-next')));
      await _settle(tester);
      expect(inCol(wsYmd(day(8)), '[QA] สัปดาห์หน้า'), findsOneWidget);
      expect(inCol(kWsRemain, '[QA] งานวันอังคาร'), findsOneWidget, reason: 'started before that week, not done');
      await tester.tap(find.byKey(const ValueKey('ws-week-today')));
      await _settle(tester);
      expect(inCol(tue, '[QA] งานวันอังคาร'), findsOneWidget);
    });

    testWidgets('drag a card to another day: Start Date (End follows when it would end first); undo', (tester) async {
      final a = await pumpBoard(tester);
      await drag(tester, card('task-11'), find.byKey(ValueKey('ws-week-col-$thu')));
      final put = a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/boards/1/tasks/11');
      expect(_json(put), {'start_date': thu, 'end_date': thu});
      expect(inCol(thu, '[QA] งานวันอังคาร'), findsOneWidget);
      expect(inCol(tue, '[QA] งานวันอังคาร'), findsNothing);

      // Undo puts both dates back.
      await tester.tap(find.text('เลิกทำ'));
      await _settle(tester);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/boards/1/tasks/11')), {'start_date': tue, 'end_date': tue});
      expect(inCol(tue, '[QA] งานวันอังคาร'), findsOneWidget);

      // An epic is saved as an epic.
      await drag(tester, card('epic-7'), find.byKey(ValueKey('ws-week-col-$thu')));
      expect(_json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/boards/1/epics/7')), {'start_date': thu});
    });

    testWidgets('drop on the "ย้ายไปที่" strip; hold still for the menu (to Remain, open)', (tester) async {
      final a = await pumpBoard(tester);
      // The strip shows while dragging; drop on Wednesday there.
      final start = tester.getCenter(card('task-11'));
      final g = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 400));
      await g.moveBy(const Offset(0, 30));
      await _settle(tester, 8);
      final wedChip = find.descendant(of: find.byKey(const ValueKey('ws-week-dock')), matching: find.text('พ'));
      expect(wedChip, findsOneWidget);
      final from = start + const Offset(0, 30);
      final to = tester.getCenter(wedChip);
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(Offset.lerp(from, to, i / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await _settle(tester);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/boards/1/tasks/11')), {'start_date': wed, 'end_date': wed});
      expect(inCol(wed, '[QA] งานวันอังคาร'), findsOneWidget);

      // Hold still → menu → ค้าง.
      await tester.longPress(card('task-11'));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('ws-week-move-remain')));
      await _settle(tester);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/boards/1/tasks/11')), {'start_date': null});
      expect(inCol(kWsRemain, '[QA] งานวันอังคาร'), findsOneWidget);
    });

    testWidgets('refused by the server: the card goes back', (tester) async {
      final a = await pumpBoard(tester, errorsFor: {
        'PUT /api/boards/1/tasks/11': {'error_code': 'FORBIDDEN', 'message': 'ไม่มีสิทธิ์'},
      });
      await drag(tester, card('task-11'), find.byKey(ValueKey('ws-week-col-$thu')));
      expect(a.callKeys, contains('PUT /api/boards/1/tasks/11'));
      expect(inCol(tue, '[QA] งานวันอังคาร'), findsOneWidget);
      expect(inCol(thu, '[QA] งานวันอังคาร'), findsNothing);
      expect(find.textContaining('ไม่มีสิทธิ์'), findsWidgets);
    });

    testWidgets('"+ เพิ่มงาน" under a day creates a task starting that day', (tester) async {
      final a = await pumpBoard(tester);
      final add = find.descendant(of: find.byKey(ValueKey('ws-week-add-$thu')), matching: find.text('เพิ่มงาน'));
      await tester.tap(add);
      await _settle(tester, 4);
      await tester.enterText(find.descendant(of: find.byKey(ValueKey('ws-week-add-$thu')), matching: find.byType(TextField)), '[QA] งานใหม่');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      final body = _json(a.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/boards/1/tasks'));
      expect(body['start_date'], thu);
      expect(body['title'], '[QA] งานใหม่');
      expect(body['assignee_id'], 5);
    });
  });

  group('web extras (notes, labels, day marks, order, time logs)', () {
    Map<String, Object?> bundle({List<Map<String, Object?>> ranks = const []}) => {
          'GET /api/workspace/weekly': {
            'settings': {'show_weekend': true, 'day_colors': {'tue': '#fde68a'}, 'member_order': [6, 5]},
            'labels': [
              {'id': 1, 'name': 'OT', 'color': '#b45309'},
              {'id': 2, 'name': 'งานแทรก', 'color': '#6d28d9'},
            ],
            'notes': [
              {'user_id': 5, 'plan_date': tue, 'note': '[QA] โน้ตวันอังคาร'},
              {'user_id': 6, 'plan_date': tue, 'note': '[QA] โน้ตของนก'},
            ],
            'item_labels': [
              {'board_id': 1, 'item_kind': 'task', 'item_id': 11, 'label_id': 1},
            ],
            'day_types': [
              {'id': 4, 'name': 'ลาป่วย', 'color': '#fdba74'},
              {'id': 5, 'name': 'ลาพักร้อน', 'color': '#fed7aa'},
            ],
            'day_marks': [
              {'user_id': 5, 'plan_date': thu, 'day_type_id': 4},
            ],
            'item_ranks': ranks,
          },
          'GET /api/workspace/weekly/worklogs': {
            'logs': [
              for (var i = 0; i < 4; i++)
                {'id': 100 + i, 'task_id': 11, 'board_id': 1, 'user_id': 5, 'time_spent_minutes': 30, 'work_date': tue, 'item_no': 1, 'title': '[QA] งานวันอังคาร', 'board_code': 'QAM'},
              {'id': 110, 'task_id': 13, 'board_id': 1, 'user_id': 6, 'time_spent_minutes': 60, 'work_date': tue, 'item_no': 3, 'title': '[QA] งานของนก', 'board_code': 'QAM'},
            ],
          },
          'PUT /api/workspace/weekly/notes': {'ok': true},
          'PUT /api/workspace/weekly/day-marks': {'ok': true},
          'DELETE /api/workspace/weekly/day-marks': {'ok': true},
          'PUT /api/workspace/weekly/item-rank': {'ok': true},
          'PUT /api/workspace/weekly/item-labels': {'ok': true},
          'PUT /api/workspace/weekly/settings': {'ok': true},
          'POST /api/workspace/weekly/labels': {'id': 3, 'name': '[QA] ด่วน', 'color': '#b91c1c'},
        };
    final second = {'id': 20, 'item_no': 20, 'title': '[QA] งานที่สองวันอังคาร', 'type': 'task', 'status_id': 1, 'assignee_id': 5, 'start_date': tue};

    testWidgets('shows labels, notes, day marks, time logs, the web\'s weekend and order', (tester) async {
      final a = await pumpBoard(tester, more: bundle(ranks: [
        {'user_id': 5, 'bucket': tue, 'board_id': 1, 'item_kind': 'task', 'item_id': 11, 'sort_order': 0},
      ]), extraTasks: [second]);
      final q = a.calls.firstWhere((c) => c.path == '/api/workspace/weekly').queryParameters;
      expect(q['board_id'], '1');
      expect(q['from'], wsYmd(monday));
      expect(a.calls.firstWhere((c) => c.path == '/api/workspace/weekly/worklogs').queryParameters['board_ids'], '1');

      expect(find.descendant(of: find.byKey(const ValueKey('ws-week-labels-task-11')), matching: find.text('OT')), findsOneWidget);
      expect(inCol(tue, '[QA] โน้ตวันอังคาร'), findsOneWidget);
      expect(inCol(tue, '[QA] โน้ตของนก'), findsNothing, reason: 'only my notes in "ของฉัน"');
      expect(inCol(thu, 'ลาป่วย'), findsOneWidget);
      // Weekend from the web's setting (nothing set on this device).
      expect(find.byKey(ValueKey('ws-week-col-${wsYmd(day(5))}')), findsOneWidget);
      // Time logs: mine only, 3 shown, the rest on demand.
      expect(find.byKey(ValueKey('ws-week-logs-$tue')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(ValueKey('ws-week-logs-total-$tue'))).data, formatMinutes(120));
      expect(find.text('อีก 1 รายการ'), findsOneWidget);
      // Placed by hand first: #1 above #20 (newest first otherwise).
      expect(tester.getTopLeft(card('task-11')).dy, lessThan(tester.getTopLeft(card('task-20')).dy));

      // Everyone: everyone's notes with names.
      await tester.tap(find.byKey(const ValueKey('ws-week-who')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('ws-week-who-all')));
      await _settle(tester);
      expect(find.descendant(of: find.byKey(ValueKey('ws-week-col-$tue')), matching: find.textContaining('[QA] โน้ตของนก')), findsOneWidget);
    });

    testWidgets('a marked day takes no drops; note and day mark are saved', (tester) async {
      final a = await pumpBoard(tester, more: bundle());
      await drag(tester, card('task-11'), find.byKey(ValueKey('ws-week-col-$thu')));
      expect(a.callKeys, isNot(contains('PUT /api/boards/1/tasks/11')));
      expect(find.text('วันนี้มีประกาศแล้ว วางงานไม่ได้'), findsOneWidget);
      expect(find.descendant(of: find.byKey(ValueKey('ws-week-col-$tue')), matching: card('task-11')), findsOneWidget);

      // Wednesday: mark it, then clear; write a note.
      await tester.tap(find.byKey(ValueKey('ws-week-day-$wed')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('ws-week-mark-pick-5')));
      await _settle(tester);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/workspace/weekly/day-marks')), {'user_id': 5, 'plan_date': wed, 'day_type_id': 5});
      await tester.tap(find.byKey(const ValueKey('ws-week-mark-none')));
      await _settle(tester);
      final del = a.calls.lastWhere((c) => c.method == 'DELETE' && c.path == '/api/workspace/weekly/day-marks');
      expect(del.queryParameters, {'user_id': '5', 'plan_date': wed});
      await tester.enterText(find.byKey(const ValueKey('ws-week-note-field')), '[QA] ประชุมลูกค้า');
      await tester.tap(find.byKey(const ValueKey('ws-week-note-save')));
      await _settle(tester);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/workspace/weekly/notes')), {'user_id': 5, 'plan_date': wed, 'note': '[QA] ประชุมลูกค้า'});
      expect(inCol(wed, '[QA] ประชุมลูกค้า'), findsOneWidget);
    });

    testWidgets('drag within a day: new order saved for the person', (tester) async {
      final a = await pumpBoard(tester, more: bundle(), extraTasks: [second]);
      // Newest first: #20 above #1; move #20 below #1.
      expect(tester.getTopLeft(card('task-20')).dy, lessThan(tester.getTopLeft(card('task-11')).dy));
      await drag(tester, card('task-20'), find.byKey(ValueKey('ws-week-logs-$tue')));
      final body = _json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/workspace/weekly/item-rank'));
      expect(body['user_id'], 5);
      expect(body['bucket'], tue);
      expect(body['items'], [
        {'board_id': 1, 'item_kind': 'task', 'item_id': 11},
        {'board_id': 1, 'item_kind': 'task', 'item_id': 20},
      ]);
      expect(a.callKeys, isNot(contains('PUT /api/boards/1/tasks/20')), reason: 'same day: no date change');
      expect(tester.getTopLeft(card('task-11')).dy, lessThan(tester.getTopLeft(card('task-20')).dy));
    });

    testWidgets('labels on a card: tick, save; add a label to the list', (tester) async {
      final a = await pumpBoard(tester, more: bundle());
      await tester.longPress(card('task-11'));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('ws-week-labels')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('ws-week-label-2')));
      await _settle(tester, 4);

      // Add one to the list on the way.
      await tester.tap(find.byKey(const ValueKey('ws-week-labels-manage')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('ws-week-tag-add')));
      await _settle(tester);
      await tester.enterText(find.byKey(const ValueKey('ws-week-tag-name')), '[QA] ด่วน');
      await tester.tap(find.byKey(const ValueKey('ws-week-tag-color-2')));
      await tester.tap(find.byKey(const ValueKey('ws-week-tag-save')));
      await _settle(tester);
      expect(_json(a.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/workspace/weekly/labels')), {'name': '[QA] ด่วน', 'color': '#b91c1c'});
      expect(find.byKey(const ValueKey('ws-week-tag-3')), findsOneWidget);
      await tester.tapAt(const Offset(20, 20));
      await _settle(tester);

      await tester.tap(find.byKey(const ValueKey('ws-week-labels-save')));
      await _settle(tester);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/workspace/weekly/item-labels')),
          {'board_id': 1, 'item_kind': 'task', 'item_id': 11, 'label_ids': [1, 2]});
      expect(find.descendant(of: find.byKey(const ValueKey('ws-week-labels-task-11')), matching: find.text('งานแทรก')), findsOneWidget);
    });

    testWidgets('weekend switch is saved as the web setting too', (tester) async {
      final a = await pumpBoard(tester, more: bundle());
      await tester.tap(find.byKey(const ValueKey('ws-week-weekend')));
      await _settle(tester);
      final body = _json(a.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/workspace/weekly/settings'));
      expect(body['show_weekend'], false);
      expect(body['member_order'], [6, 5]);
      expect(body['scope'], 'user');
    });

    testWidgets('no extras on the server: the board still works', (tester) async {
      await pumpBoard(tester, errorsFor: {
        'GET /api/workspace/weekly': {'error_code': 'WEEKLY_MIGRATION', 'message': 'ยังไม่ได้สร้างตาราง Weekly'},
      });
      expect(inCol(tue, '[QA] งานวันอังคาร'), findsOneWidget);
      expect(find.textContaining('ตาราง Weekly'), findsNothing);
    });
  });

  group('All Space', () {
    final items = [
      {'id': 31, 'item_no': 1, 'board_id': 1, 'board_code': 'ALP', 'board_name': 'Alpha', 'title': '[QA] งาน Alpha', 'item_type': 'task', 'type': 'task', 'assignee_id': 5, 'status_label_th': 'To do', 'start_date': tue},
      {'id': 33, 'item_no': 3, 'board_id': 2, 'board_code': 'BET', 'board_name': 'Beta', 'title': '[QA] งาน Beta', 'item_type': 'task', 'type': 'bug', 'assignee_id': 5, 'status_label_th': 'กำลังทำ'},
      {'id': 34, 'item_no': 4, 'board_id': 2, 'board_code': 'BET', 'board_name': 'Beta', 'title': '[QA] Beta เสร็จ', 'item_type': 'task', 'assignee_id': 5, 'status_label_th': 'Done', 'status_is_done': 1, 'start_date': wed},
      {'id': 35, 'item_no': 5, 'board_id': 2, 'board_code': 'BET', 'board_name': 'Beta', 'title': '[QA] ของนก', 'item_type': 'task', 'assignee_id': 6, 'status_label_th': 'To do', 'start_date': tue},
    ];

    testWidgets('weekly tab: asks the server for the week and Remain; drop saves on the card\'s board', (tester) async {
      SharedPreferences.setMockInitialValues({'ws_allspace_view': 'weekly'});
      final adapter = FakeNextxAdapter({
        'GET /api/boards': {'list': [{'id': 1, 'name': 'Alpha', 'code': 'ALP'}, {'id': 2, 'name': 'Beta', 'code': 'BET'}]},
        'GET /api/workspace/items': {'list': items},
        'GET /api/me/recent-boards': {'items': []},
        'GET /api/users': {'list': [{'id': 5, 'first_name': 'QA'}, {'id': 6, 'first_name': 'Nok'}]},
        'GET /api/workspace/board-meta': {'statuses': {}},
        'PUT /api/boards/2/tasks/33': {'id': 33},
      });
      // Stand-in for the server's Weekly Follow query.
      adapter.onRequest = (o) {
        if (o.path != '/api/workspace/items') return;
        final p = o.queryParameters.map((k, v) => MapEntry(k, '$v'));
        var list = [...items];
        if (p['assignee_ids'] != null) list = list.where((t) => p['assignee_ids']!.split(',').contains('${t['assignee_id']}')).toList();
        if (p['weekly_part'] == 'week') {
          list = list.where((t) => t['start_date'] != null && '${t['start_date']}'.compareTo(p['week_from']!) >= 0 && '${t['start_date']}'.compareTo(p['week_to']!) <= 0).toList();
        } else if (p['weekly_part'] == 'remain') {
          list = list.where((t) => t['status_is_done'] != 1 && (t['start_date'] == null || '${t['start_date']}'.compareTo(p['week_from']!) < 0)).toList();
        }
        adapter.replies['GET /api/workspace/items'] = {'list': list, 'total': list.length};
      };
      final config = AppConfig()..debugOverrideSession(_session);
      config.apiClient.debugSetHttpAdapter(adapter);
      tester.view.physicalSize = const Size(2400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: WorkspaceHomeScreen())));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('ws-home-tab-items')));
      await _settle(tester, 20);

      expect(find.byKey(const ValueKey('ws-weekly')), findsOneWidget);
      final weekCalls = [for (final c in adapter.calls) if (c.path == '/api/workspace/items' && c.queryParameters['weekly_part'] != null) c.queryParameters];
      final week = weekCalls.firstWhere((q) => q['weekly_part'] == 'week');
      final remain = weekCalls.firstWhere((q) => q['weekly_part'] == 'remain');
      expect(week['week_from'], wsYmd(monday));
      expect(week['week_to'], wsYmd(day(6)));
      expect(week['assignee_ids'], '5', reason: 'my work first');
      expect(week.containsKey('exclude_done'), isFalse, reason: 'done work stays on its day');
      expect(remain['limit'], '40');

      expect(inCol(tue, '[QA] งาน Alpha'), findsOneWidget);
      expect(inCol(wed, '[QA] Beta เสร็จ'), findsOneWidget);
      expect(inCol(kWsRemain, '[QA] งาน Beta'), findsOneWidget);
      expect(find.text('[QA] ของนก'), findsNothing);
      expect(find.text('BET-3'), findsOneWidget, reason: 'cards show their own board code');

      await drag(tester, card('task-33'), find.byKey(ValueKey('ws-week-col-$thu')));
      final put = adapter.calls.lastWhere((c) => c.method == 'PUT');
      expect(put.path, '/api/boards/2/tasks/33');
      expect(_json(put), {'start_date': thu});
      expect(inCol(thu, '[QA] งาน Beta'), findsOneWidget);
      expect(inCol(kWsRemain, '[QA] งาน Beta'), findsNothing);

      // Everyone: asks again without the person.
      await tester.tap(find.byKey(const ValueKey('ws-week-who')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('ws-week-who-all')));
      await _settle(tester, 20);
      final last = adapter.calls.lastWhere((c) => c.queryParameters['weekly_part'] == 'week').queryParameters;
      expect(last.containsKey('assignee_ids'), isFalse);
      expect(inCol(tue, '[QA] ของนก'), findsOneWidget);
    });
  });
}
