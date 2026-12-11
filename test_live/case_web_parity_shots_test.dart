// Case detail like the web: overview (KPI / profile / descriptions), work
// tree, template picker + preview, relations (manual, not CI).
// SHOTS_DIR=/some/dir flutter test test_live/case_web_parity_shots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/crm/entity_detail_screen.dart';
import 'package:nextx_mobile/screens/fsm/case_work_generate_screen.dart';

import '../test/support/fake_api.dart';
import 'shots_support.dart';

String _wall(Duration d) {
  final t = DateTime.now().toUtc().add(const Duration(hours: 7)).add(d);
  String two(int n) => '$n'.padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

String _day(int days) => _wall(Duration(days: days)).substring(0, 10);

final _case = <String, dynamic>{
  'id': 7,
  'case_no': 'CS-2612-0042',
  'case_name': 'แอร์ห้องประชุมชั้น 3 ไม่เย็น',
  'case_status': 'กำลังดำเนินการ',
  'case_type': 'Bug',
  'case_priority': 'High',
  'case_received_on': 'LINE OA',
  'case_topic': 'ระบบปรับอากาศ',
  'smownerid': 21,
  'customer_name': 'คุณวิภา ศรีสุข',
  'customer_mobile': '0812345678',
  'customer_email': 'wipa@siamplus.co.th',
  'source_system': 'mailbox',
  'mail_from_email': 'wipa@siamplus.co.th',
  'parent_case_id': 5,
  'parent_case_no': 'CS-2612-0031',
  'open_datetime': _wall(const Duration(hours: -20)),
  'acknowledge_datetime': _wall(const Duration(hours: -19)),
  'due_datetime': _wall(const Duration(hours: 6)),
  'estimate_workday': 480,
  'actual_workday': 210,
  'case_description_open':
      '<p>ลูกค้าแจ้งว่าแอร์ห้องประชุมชั้น 3 เปิดแล้วมีแต่ลม ไม่เย็น ตั้งแต่เช้าวันนี้<br>รุ่น Daikin FTKC24 ติดตั้งปี 2023 · มีประชุมใหญ่พรุ่งนี้ 10:00</p>',
};

final _tree = {
  'epics': [
    {'id': 1, 'title': 'CS-2612-0042 · ซ่อมแอร์ห้องประชุม', 'board_id': 3, 'board_code': 'SV', 'item_no': 'SV-118', 'status_name': 'กำลังทำ', 'status_color': '#3B82F6'},
  ],
  'tasks': [
    {'id': 11, 'type': 'task', 'epic_id': 1, 'board_id': 3, 'item_no': 'SV-119', 'title': 'ตรวจหน้างานและวัดแรงดันน้ำยา', 'assignee_id': 21, 'status_name': 'เสร็จ', 'status_color': '#10B981', 'status_is_done': 1},
    {'id': 12, 'type': 'task', 'epic_id': 1, 'board_id': 3, 'item_no': 'SV-120', 'title': 'เปลี่ยนคาปาซิเตอร์คอมเพรสเซอร์', 'assignee_id': 22, 'status_name': 'กำลังทำ', 'status_color': '#3B82F6', 'due_date': _day(0), 'priority': 'high'},
    {'id': 13, 'type': 'subtask', 'parent_id': 12, 'epic_id': 1, 'board_id': 3, 'item_no': 'SV-121', 'title': 'เบิกอะไหล่จากคลัง', 'assignee_id': 22, 'status_name': 'เสร็จ', 'status_color': '#10B981', 'status_is_done': 1},
    {'id': 14, 'type': 'subtask', 'parent_id': 12, 'epic_id': 1, 'board_id': 3, 'item_no': 'SV-122', 'title': 'ทดสอบหลังเปลี่ยน 30 นาที', 'assignee_id': 22, 'status_name': 'รอทำ', 'status_color': '#94A3B8', 'due_date': _day(1)},
    {'id': 17, 'type': 'checklist', 'parent_id': 14, 'board_id': 3, 'title': 'วัดอุณหภูมิลมออก', 'is_completed': 0},
    {'id': 15, 'type': 'bug', 'epic_id': 1, 'board_id': 3, 'item_no': 'SV-123', 'title': 'ท่อน้ำทิ้งรั่วซึมใต้ฝ้า', 'assignee_id': 23, 'status_name': 'รอทำ', 'status_color': '#94A3B8', 'due_date': _day(-2), 'priority': 'highest'},
    {'id': 16, 'type': 'task', 'epic_id': 1, 'board_id': 3, 'item_no': 'SV-124', 'title': 'สรุปรายงานและปิดงานกับลูกค้า', 'assignee_id': 21, 'status_name': 'รอทำ', 'status_color': '#94A3B8', 'due_date': _day(4)},
    {'id': 18, 'type': 'task', 'board_id': 3, 'item_no': 'SV-126', 'title': 'ส่งใบเสนอราคาเปลี่ยนท่อน้ำทิ้ง', 'assignee_id': 3, 'status_name': 'รอทำ', 'status_color': '#94A3B8'},
  ],
  'board_ids': [3],
  'progress': {'total': 9, 'done': 2, 'percent': 22},
};

Map<String, Object?> _replies() => {
      'GET /api/entity/case/7': _case,
      'GET /api/entity/case/7/comments': {'list': []},
      'GET /api/entity/case/7/tags': {'list': []},
      'GET /api/tags': {'list': [
        {'id': 1, 'name': 'ด่วน', 'color': '#E11D48'},
        {'id': 2, 'name': 'ลูกค้า VIP', 'color': '#7C3AED'},
        {'id': 3, 'name': 'ในประกัน', 'color': '#059669'},
        {'id': 4, 'name': 'รออะไหล่', 'color': '#D97706'},
        {'id': 5, 'name': 'ออนไซต์', 'color': '#0891B2'},
      ]},
      'POST /api/entity/case/7/tags': {'ok': true},
      'GET /api/entity/case/7/watchers': {'list': [
        {'id': 1, 'case_id': 7, 'user_id': 2, 'user_name': 'สมชาย ช่างใหญ่'},
        {'id': 2, 'case_id': 7, 'user_id': 3, 'user_name': 'กมล ใจดี'},
        {'id': 3, 'case_id': 7, 'user_id': 4, 'user_name': 'วิภา ศรีสุข'},
      ], 'following': true},
      'GET /api/service-review/record/case/7': {
        'record': {'module': 'case', 'id': 7},
        'config': {'enabled': true, 'qa': {'enabled': true, 'checklist': []}},
        'can_qa': true,
        'items': [],
      },
      'GET /api/entity/case/7/manday-summary': {'case_contracts': []},
      'GET /api/entity/case/7/manday-requests': {'list': []},
      'GET /api/fields/case': {'list': [], 'picklists': {}},
      'GET /api/entity/case/7/work-tree': _tree,
      'GET /api/entity/case/7/worklogs': {'list': [
        {'id': 1, 'time_spent_minutes': 90, 'user_name': 'สมชาย ช่างใหญ่', 'work_description': 'ตรวจหน้างาน วัดแรงดันน้ำยาปกติ คาปาซิเตอร์บวม', 'started_at': _wall(const Duration(hours: -18))},
        {'id': 2, 'time_spent_minutes': 45, 'user_name': 'มานะ ใจดี', 'work_description': 'เบิกอะไหล่', 'started_at': _wall(const Duration(hours: -3))},
      ]},
      'GET /api/entity/case/7/status-events': {'list': []},
      'GET /api/entity/case/7/related': {'groups': [
        {'key': 'accounts', 'items': [{'id': 4, 'module': 'account', 'title': 'บริษัท สยามพลัส จำกัด', 'subtitle': 'AC-0004', 'status': 'Active'}]},
        {'key': 'contacts', 'items': [{'id': 9, 'module': 'contact', 'title': 'วิภา ศรีสุข', 'subtitle': '081-234-5678', 'role': 'ผู้ดูแลอาคาร'}]},
        {'key': 'activities', 'items': [
          {'id': 8, 'module': 'activity', 'title': 'นัดเข้าตรวจหน้างาน', 'activitytype': 'Meeting', 'date_start': _wall(const Duration(hours: -19)), 'status': 'Held'},
          {'id': 10, 'module': 'activity', 'title': 'นัดเปลี่ยนอะไหล่', 'activitytype': 'Meeting', 'date_start': _wall(const Duration(hours: 2)), 'status': 'Planned'},
        ]},
        {'key': 'contracts', 'items': [{'id': 12, 'module': 'service_contract', 'title': 'สัญญา MA ระบบปรับอากาศ 2026', 'subtitle': 'SC-0012', 'status': 'Active'}]},
        {'key': 'files', 'items': [{'id': 31, 'module': 'file', 'title': 'รูปหน้างาน-คอมเพรสเซอร์.jpg', 'subtitle': 'image/jpeg', 'created_at': _wall(const Duration(hours: -18))}]},
      ]},
      'GET /api/entity/case/7/related-mails': {'list': [
        {'message_external_id': 'm1', 'subject': 'แจ้งซ่อม: แอร์ห้องประชุมชั้น 3', 'from_name': 'วิภา ศรีสุข', 'link_kind': 'opened_from', 'sent_at': _wall(const Duration(hours: -20))},
      ]},
      'GET /api/field-service/case-sla/calendar': {'hours': {'weekdays': [0, 1, 2, 3, 4, 5, 6], 'start': '00:00', 'end': '23:59'}, 'holidays': [], 'matrix': {}},
      'GET /api/users': {'list': [
        {'user_id': 3, 'display_name': 'กมล ผู้จัดการ'},
        {'user_id': 21, 'display_name': 'สมชาย ช่างใหญ่'},
        {'user_id': 22, 'display_name': 'มานะ ใจดี'},
        {'user_id': 23, 'display_name': 'สดใส รักงาน'},
      ]},
      'GET /api/review/case/7': {'data': null},
      'GET /api/case-work-templates/categories': {'list': [
        {'code': 'onsite', 'name': 'งานซ่อมหน้างาน'},
        {'code': 'pm', 'name': 'บำรุงรักษา (PM)'},
      ]},
      'GET /api/case-work-templates': {'list': [
        {
          'id': 5,
          'name': 'ซ่อมแอร์หน้างาน (มาตรฐาน)',
          'description': 'ตรวจ → เปลี่ยนอะไหล่ → ทดสอบ → ปิดงาน',
          'category': 'onsite',
          'default_board_id': 3,
          'stats': {'epic': 1, 'task': 3, 'subtask': 2, 'checklist': 4},
          'tree': [
            {'key': 'e1', 'type': 'epic', 'title': '{{case_no}} · ซ่อมแอร์', 'children': [
              {'key': 't1', 'type': 'task', 'title': 'ตรวจหน้างาน', 'children': [
                {'key': 'c1', 'type': 'checklist', 'title': 'วัดแรงดันน้ำยา'},
                {'key': 'c2', 'type': 'checklist', 'title': 'ตรวจคาปาซิเตอร์'},
              ]},
              {'key': 't2', 'type': 'task', 'title': 'เปลี่ยนอะไหล่', 'children': [
                {'key': 's1', 'type': 'subtask', 'title': 'เบิกอะไหล่'},
                {'key': 's2', 'type': 'subtask', 'title': 'ทดสอบหลังเปลี่ยน'},
              ]},
              {'key': 't3', 'type': 'task', 'title': 'ปิดงานกับ {{customer_name}}'},
            ]},
          ],
        },
        {'id': 6, 'name': 'PM รายไตรมาส', 'category': 'pm', 'stats': {'epic': 1, 'task': 4}, 'tree': []},
        {'id': 7, 'name': 'ติดตั้งใหม่', 'category': 'onsite', 'stats': {'epic': 1, 'task': 5, 'checklist': 6}, 'tree': []},
      ]},
      'GET /api/boards': {'list': [{'id': 3, 'name': 'Service Desk', 'code': 'SV'}]},
      'GET /api/boards/3/statuses': {'list': [
        {'id': 1, 'name': 'todo', 'label_th': 'รอทำ', 'is_initial': 1, 'sequence': 1, 'color': '#94A3B8'},
        {'id': 2, 'name': 'doing', 'label_th': 'กำลังทำ', 'sequence': 2, 'color': '#3B82F6'},
        {'id': 3, 'name': 'review', 'label_th': 'รอตรวจ', 'sequence': 3, 'color': '#F59E0B'},
        {'id': 4, 'name': 'done', 'label_th': 'เสร็จ', 'is_done': 1, 'sequence': 4, 'color': '#10B981'},
      ]},
      'GET /api/entity/case': {'list': [
        {'id': 51, 'case_no': 'CS-2612-0050', 'case_name': 'ตรวจแอร์ห้องประชุมชั้น 2 เพิ่ม', 'case_status': 'เปิดเคส', 'parent_case_id': 7},
      ]},
    };

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => Directory.systemTemp.path,
    );
    await loadShotFonts();
  });

  Future<void> run(WidgetTester tester, Widget screen, String name, {bool dark = false, Size size = const Size(400, 860), Future<void> Function()? then}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final c = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    c.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', businessRole: 'admin', businessName: 'บริษัท เน็กซ์ เทรดดิ้ง', displayName: 'กมล', menusLoaded: true, menuKeys: ['case', 'workspace']));
    shotAdapter = FakeNextxAdapter(_replies());
    c.apiClient.debugSetHttpAdapter(shotAdapter);
    await tester.pumpWidget(shotApp(screen, c, dark: dark));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    if (then != null) await then();
    await shot(tester, name);
    await tester.pumpWidget(const SizedBox());
    await settleFrames(tester, 40, 100);
  }

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (var i = 0; i < n; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> scrollBy(WidgetTester tester, double dy) async {
    await tester.drag(find.byType(Scrollable).first, Offset(0, -dy));
    await frames(tester, 8);
  }

  Widget detail() => const EntityDetailScreen(module: 'case', row: {'id': 7});

  Future<void> toTab(WidgetTester tester, String id) async {
    final f = find.byKey(ValueKey('detail-tab-$id'));
    for (var n = 0; n < 6 && f.hitTestable().evaluate().isEmpty; n++) {
      await tester.drag(find.byType(TabBar).first, Offset(tester.getCenter(f).dx > 200 ? -120 : 120, 0));
      await frames(tester, 2);
    }
    await tester.tap(f.hitTestable().first);
    await frames(tester, 14);
  }

  testWidgets('case mobile shots', (tester) async {
    for (final dark in [false, true]) {
      final s = dark ? '_dark' : '';
      await run(tester, detail(), 'case_1_header_overview$s', dark: dark, size: const Size(400, 1100));
      await run(tester, detail(), 'case_2_overview_next$s', dark: dark, size: const Size(400, 1300), then: () => scrollBy(tester, 820));
      await run(tester, detail(), 'case_3_work_cards$s', dark: dark, size: const Size(400, 1300), then: () async {
        await toTab(tester, '2');
        await scrollBy(tester, 330);
      });
      await run(tester, detail(), 'case_4_work_subtasks_status$s', dark: dark, size: const Size(400, 1100), then: () async {
        await toTab(tester, '2');
        await scrollBy(tester, 330);
        await tester.tap(find.byKey(const ValueKey('case-work-sub-task-12')));
        await frames(tester, 6);
        await tester.tap(find.byKey(const ValueKey('case-work-status-task-16')));
        await frames(tester, 10);
      });
      await run(tester, detail(), 'case_5_work_swipe$s', dark: dark, size: const Size(400, 1100), then: () async {
        await toTab(tester, '2');
        await scrollBy(tester, 330);
        final g = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('case-work-row-task-16'))) - const Offset(120, 0));
        await g.moveBy(const Offset(60, 0));
        await tester.pump();
        await g.moveBy(const Offset(90, 0));
        await frames(tester, 3);
      });
      await run(tester, detail(), 'case_6_work_actions$s', dark: dark, size: const Size(400, 1100), then: () async {
        await toTab(tester, '2');
        await scrollBy(tester, 330);
        await tester.longPress(find.byKey(const ValueKey('case-work-row-task-12')));
        await frames(tester, 8);
      });
      await run(tester, detail(), 'case_7_work_create$s', dark: dark, size: const Size(400, 1100), then: () async {
        await toTab(tester, '2');
        await tester.tap(find.byKey(const ValueKey('case-work-create')));
        await frames(tester, 8);
      });
      await run(tester, detail(), 'case_8_work_quick_add$s', dark: dark, size: const Size(400, 1300), then: () async {
        await toTab(tester, '2');
        await scrollBy(tester, 600);
        await tester.tap(find.byKey(const ValueKey('case-work-quick-epic-1')));
        await frames(tester, 6);
        await tester.enterText(find.byKey(const ValueKey('case-work-quick-input-epic-1')), 'ล้างแผงคอยล์ร้อน');
        await frames(tester, 4);
      });
      await run(tester, const CaseWorkGenerateScreen(caseId: '7', row: {..._caseStatic}), 'case_9_template_preview$s', dark: dark, then: () async {
        await tester.tap(find.byKey(const ValueKey('case-work-tpl-5')));
        await frames(tester, 10);
      });
      await run(tester, detail(), 'case_10_related$s', dark: dark, size: const Size(400, 1300), then: () async {
        await toTab(tester, '3');
        await scrollBy(tester, 330);
      });
      Future<void> more(String id) async {
        await tester.tap(find.text('เพิ่มเติม').last);
        await frames(tester, 10);
        if (id.isEmpty) return;
        await tester.tap(find.byKey(ValueKey('dock-more-$id')));
        await frames(tester, 12);
      }

      await run(tester, detail(), 'case_12_more$s', dark: dark, then: () => more(''));
      await run(tester, detail(), 'case_13_follow$s', dark: dark, then: () => more('follow'));
      await run(tester, detail(), 'case_14_tags$s', dark: dark, then: () async {
        await more('tags');
        await tester.tap(find.byKey(const ValueKey('tag-chip-1')));
        await tester.tap(find.byKey(const ValueKey('tag-chip-3')));
        await frames(tester, 8);
      });
      await run(tester, detail(), 'case_15_share$s', dark: dark, then: () => more('share'));
      await run(tester, detail(), 'case_16_manday$s', dark: dark, then: () => more('manday'));
      await run(tester, detail(), 'case_11_detail_timelog$s', dark: dark, size: const Size(400, 1100), then: () async {
        await toTab(tester, '1');
        await tester.ensureVisible(find.byKey(const ValueKey('case-worklogs-fold')));
        await frames(tester, 4);
        await tester.tap(find.byKey(const ValueKey('case-worklogs-fold')));
        await frames(tester, 6);
        await scrollBy(tester, 280);
      });
    }
  });
}

const _caseStatic = <String, dynamic>{
  'id': 7,
  'case_no': 'CS-2612-0042',
  'case_name': 'แอร์ห้องประชุมชั้น 3 ไม่เย็น',
  'customer_name': 'คุณวิภา ศรีสุข',
  'smownerid': 21,
  'open_datetime': '2026-12-06 09:30',
  'due_datetime': '2026-12-08 17:00',
};
