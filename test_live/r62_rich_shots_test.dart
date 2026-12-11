// Rich chat message screenshots: link cards, record cards, emoji, location,
// code (manual, not CI). SHOTS_DIR=/some/dir flutter test test_live/r62_rich_shots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_rich.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import '../test/support/fake_api.dart';
import 'shots_support.dart';

final _room = <String, dynamic>{'id': 2, 'name': 'ทีมขาย', 'room_type': 'channel', 'member_count': 12, 'unread_count': 0, 'my_last_read_message_id': 999};

Map<String, dynamic> _m(int id, int user, String name, String body, int minsAgo) =>
    {'id': id, 'room_id': 2, 'user_id': user, 'first_name': name, 'body': body, 'created_at': agoIso(Duration(minutes: minsAgo)), 'attachments': []};

String _in(Duration d) => DateTime.now().add(d).toUtc().toIso8601String();

final _sets = <String, List<Map<String, dynamic>>>{
  'a': [
    _m(1, 21, 'สดใส', 'ทีม ดูคลิปสอนติดตั้งรุ่นใหม่ก่อนเข้าหน้างานนะคะ https://www.youtube.com/watch?v=nx2027', 50),
    _m(2, 3, 'Me', '🎯 มีผู้มุ่งหวังใหม่: บริษัท สยามพลัส. กดดูรายละเอียด: [lead:3051]', 40),
    _m(3, 22, 'มานะ', '✅ มีงานใหม่: ส่งใบเสนอราคา ABC. กดดูรายละเอียด: [activity:812]', 30),
  ],
  'b': [
    _m(11, 21, 'สดใส', 'ช่วยสรุปดีลนี้ให้หน่อยค่ะ @[3:กมล] https://moainext.moai-crm.com/modules/deal/77', 45),
    _m(12, 3, 'Me', '🎉', 40),
    _m(13, 22, 'มานะ', '📍 หน้างานลูกค้า ABC\nhttps://maps.google.com/?q=13.746330,100.539870', 30),
    _m(14, 3, 'Me', 'ถึงแล้วโทร **081-234-5678** ได้เลย หรือส่งไฟล์มาที่ sales@nextx.co', 20),
  ],
  'c': [
    _m(21, 22, 'มานะ', 'สรุปประชุมเช้านี้ครับ `#ทีมขาย`\n> ลูกค้าขอให้แจ้งเตือนทันทีที่ปิดดีล\n- ทดสอบบน **staging** ก่อน\n- แล้วค่อยเปิดจริงวันจันทร์', 50),
    _m(22, 21, 'สดใส', 'บทความน่าอ่าน ~~ยาว~~ สั้นๆ 5 นาที https://blog.nextx.co/ai-sales-2027', 40),
    _m(23, 3, 'Me', 'เปิดเคสให้แล้วครับ [case:5120] _ด่วน_ ภายในวันนี้', 30),
  ],
};

Map<String, Object?> _replies(String set) => {
      'GET /api/chat/rooms/2/messages': {'list': _sets[set], 'read_receipts': {}},
      'GET /api/chat/rooms/2/pins': {'list': []},
      'GET /api/chat/rooms/2/members': {'list': []},
      'POST /api/chat/rooms/2/read': {'ok': true},
      'GET /api/chat/scheduled': {'list': []},
      'GET /api/chat/drafts': {'list': []},
      'GET /api/entity/lead/3051': {'id': 3051, 'lead_name': 'บริษัท สยามพลัส จำกัด', 'lead_status': 'Contacted', 'owner_name': 'กมล ศรีสุข'},
      'GET /api/entity/activity/812': {'id': 812, 'subject': 'ส่งใบเสนอราคา ABC', 'activitystatus': 'Planned', 'date_start': _in(const Duration(days: 1)), 'owner_name': 'มานะ ใจดี'},
      'GET /api/entity/deal/77': {'id': 77, 'deal_name': 'ติดตั้งแอร์ 40 เครื่อง โรงงานบางนา', 'amount': 1480000, 'sales_stage': 'Negotiation', 'expected_close_date': '2026-12-28'},
      'GET /api/entity/case/5120': {'id': 5120, 'case_name': 'แอร์ไม่เย็น ห้องประชุมชั้น 3', 'case_status': 'In Progress', 'owner_name': 'วิภา รักงาน'},
      'GET /api/chat/unfurl': {},
    };

const _unfurls = {
  'https://www.youtube.com/watch?v=nx2027': {'title': 'สอนติดตั้งแอร์ Inverter รุ่น 2027 แบบมืออาชีพ', 'siteName': 'YouTube', 'image': 'yt'},
  'https://blog.nextx.co/ai-sales-2027': {'title': '5 วิธีใช้ AI ช่วยทีมขายปิดดีลเร็วขึ้น', 'description': 'เทคนิคที่ทีมขายชั้นนำใช้จริงในปี 2027 ตั้งแต่คัดกรองลูกค้าจนถึงติดตามผล', 'siteName': 'NEXTX Blog', 'image': 'news'},
};

void main() {
  setUpAll(loadShotFonts);
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
    debugClearChatRecordCache();
  });
  final images = {
    'yt': MemoryImage(File('test_live/assets_r62/yt.png').readAsBytesSync()),
    'news': MemoryImage(File('test_live/assets_r62/news.png').readAsBytesSync()),
  };
  ChatLinkCard.debugImage = (url) => images[url] ?? images['news']!;

  Future<void> run(WidgetTester tester, String set, String name, {bool dark = false}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    final c = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    c.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', businessName: 'บริษัท เน็กซ์ เทรดดิ้ง', displayName: 'กมล'));
    final r = _replies(set);
    shotAdapter = FakeNextxAdapter(r);
    shotAdapter.onRequest = (o) {
      if (o.path == '/api/chat/unfurl') r['GET /api/chat/unfurl'] = _unfurls[o.queryParameters['url']] ?? {};
    };
    c.apiClient.debugSetHttpAdapter(shotAdapter);
    c.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
    await tester.pumpWidget(shotApp(ChatRoomScreen(room: _room), c, dark: dark));
    await settleFrames(tester, 12);
    for (final i in images.values) {
      await tester.runAsync(() => precacheImage(i, tester.element(find.byType(ChatRoomScreen))));
    }
    await settleFrames(tester, 10);
    await shot(tester, name);
    await tester.pumpWidget(const SizedBox());
    await settleFrames(tester, 30, 100);
  }

  testWidgets('rich messages', (tester) async {
    await run(tester, 'a', 'r62_1_youtube_records');
    await run(tester, 'b', 'r62_2_deal_emoji_location');
    await run(tester, 'c', 'r62_3_code_article_case');
    await run(tester, 'a', 'r62_4_dark', dark: true);
    await run(tester, 'b', 'r62_5_dark', dark: true);
  });
}
