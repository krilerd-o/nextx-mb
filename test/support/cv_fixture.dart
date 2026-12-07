import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/crm/entity_list_screen.dart';

import 'fake_api.dart';

/// Lead list with three Custom Views (system "All", public "ลีดร้อน" with a
/// status condition + period, private "ของฉัน"), schema and CV meta.
Map<String, Object?> cvReplies() {
  Map<String, Object?> view(int id, String name, {bool system = false, bool def = false, String vis = 'public', List conds = const [], Map? period}) => {
        'id': id,
        'name': name,
        'is_system': system,
        'is_default': def,
        'visibility': vis,
        'conditions': conds,
        'period': period,
        'can_edit': true,
        'can_delete': !system,
        'can_duplicate': true,
      };
  return {
    'GET /api/customviews': {
      'list': [
        view(1, 'All', system: true, def: true),
        view(2, 'ลีดร้อน', conds: [
          {'field': 'leadstatus', 'operator': 'in', 'value': ['New', 'Contacted']},
          {'field': 'leadsource', 'operator': 'eq', 'value': 'Web'},
        ], period: {'field': 'createdtime', 'preset': 'thismonth'}),
        view(3, 'ของฉันเดือนนี้', vis: 'private', conds: [
          {'field': 'smownerid', 'operator': 'eq', 'value': '1'},
        ]),
        view(4, 'ทีมขายภาคเหนือ', vis: 'share'),
      ],
      'groups': [
        {'key': 'all', 'labelTh': 'ALL', 'items': [{'id': 1}]},
        {'key': 'public', 'labelTh': 'สาธารณะ', 'items': [{'id': 2}]},
        {'key': 'private', 'labelTh': 'ส่วนตัว', 'items': [{'id': 3}, {'id': 4}]},
      ],
      'default_id': '1',
    },
    'GET /api/customviews/meta': {
      'fields': [
        {'name': 'leadstatus', 'label_th': 'สถานะ', 'uitype': 15, 'operators': ['in', 'not_in', 'eq']},
        {'name': 'leadsource', 'label_th': 'แหล่งที่มา', 'uitype': 15, 'operators': ['in', 'eq']},
        {'name': 'smownerid', 'label_th': 'เจ้าของ', 'uitype': 53, 'operators': ['eq', 'neq']},
        {'name': 'lastname', 'label_th': 'นามสกุล', 'uitype': 1, 'operators': ['contains', 'eq', 'is_empty']},
        {'name': 'createdtime', 'label_th': 'วันที่สร้าง', 'uitype': 70, 'operators': ['eq']},
      ],
      'operators': [
        {'value': 'in', 'label_th': 'เป็นหนึ่งใน'},
        {'value': 'not_in', 'label_th': 'ไม่ใช่'},
        {'value': 'eq', 'label_th': 'เท่ากับ'},
        {'value': 'neq', 'label_th': 'ไม่เท่ากับ'},
        {'value': 'contains', 'label_th': 'มีคำว่า'},
        {'value': 'is_empty', 'label_th': 'ว่าง'},
      ],
      'date_fields': [
        {'name': 'createdtime', 'label_th': 'วันที่สร้าง'},
        {'name': 'modifiedtime', 'label_th': 'วันที่แก้ไข'},
      ],
      'period_presets': [
        for (final p in [
          ('today', 'วันนี้'),
          ('yesterday', 'เมื่อวาน'),
          ('thisweek', 'สัปดาห์นี้'),
          ('thismonth', 'เดือนนี้'),
          ('lastmonth', 'เดือนที่แล้ว'),
          ('thisquarter', 'ไตรมาสนี้'),
          ('thisyear', 'ปีนี้'),
          ('lastyear', 'ปีที่แล้ว'),
          ('last7days', '7 วันล่าสุด'),
          ('last30days', '30 วันล่าสุด'),
        ])
          {'value': p.$1, 'label_th': p.$2},
      ],
      'users': [
        {'id': 1, 'name': 'กฤษฎา'},
        {'id': 2, 'name': 'มาลี'},
      ],
      'roles': [
        {'id': 7, 'name': 'ฝ่ายขาย'},
      ],
    },
    'GET /api/fields/lead': {
      'list': [
        {'name': 'leadstatus', 'label_th': 'สถานะ', 'type': 'Picklist', 'uitype': 15},
        {'name': 'leadsource', 'label_th': 'แหล่งที่มา', 'type': 'Picklist', 'uitype': 15},
        {'name': 'lastname', 'label_th': 'นามสกุล', 'type': 'String', 'uitype': 1},
        {'name': 'smownerid', 'label_th': 'เจ้าของ', 'uitype': 53},
        {'name': 'industry', 'label_th': 'อุตสาหกรรม', 'type': 'Picklist', 'uitype': 15},
        {'name': 'rating', 'label_th': 'ระดับ', 'type': 'Picklist', 'uitype': 15},
      ],
      'picklists': {
        'leadstatus': [
          {'value': 'New', 'label_th': 'ใหม่'},
          {'value': 'Contacted', 'label_th': 'ติดต่อแล้ว'},
          {'value': 'Qualified', 'label_th': 'มีคุณสมบัติ'},
        ],
        'leadsource': [
          {'value': 'Web', 'label_th': 'เว็บไซต์'},
          {'value': 'Event', 'label_th': 'งานอีเวนต์'},
        ],
        'industry': [
          {'value': 'Retail', 'label_th': 'ค้าปลีก'},
          {'value': 'Bank', 'label_th': 'ธนาคาร'},
        ],
        'rating': [
          {'value': 'Hot', 'label_th': 'ร้อน'},
          {'value': 'Cold', 'label_th': 'เย็น'},
        ],
      },
    },
    'GET /api/entity/lead': {'list': [], 'total': 0},
    'GET /api/modules': <Object>[],
  };
}

Future<(AppConfig, FakeNextxAdapter)> pumpLeadList(
  WidgetTester tester, {
  Map<String, Object?>? replies,
  Size size = const Size(400, 900),
  Brightness brightness = Brightness.light,
  ThemeData? theme,
}) async {
  SharedPreferences.setMockInitialValues({});
  final adapter = FakeNextxAdapter({...cvReplies(), ...?replies});
  final config = AppConfig();
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '1', businessId: '1', menusLoaded: true, menuKeys: ['lead']));
  config.apiClient.debugSetHttpAdapter(adapter);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: MaterialApp(
      theme: theme ?? ThemeData(brightness: brightness, useMaterial3: true),
      home: const EntityListScreen(module: 'lead', title: 'ผู้มุ่งหวัง'),
    ),
  ));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
  return (config, adapter);
}
