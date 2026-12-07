// Chat v4 screenshots: scheduled send, remind me, slash commands, record links
// (manual, not CI). SHOTS_DIR=/some/dir flutter test test_live/r61_v4_shots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/camp/camp_channel.dart';
import 'package:nextx_mobile/screens/camp/camp_home_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_v4.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import '../test/support/fake_api.dart';
import 'shots_support.dart';

Map<String, dynamic> _room(int id, String name, {String type = 'channel', int unread = 0, bool starred = false, int? peer, String? emoji, String? desc}) => {
      'id': id,
      'name': name,
      'display_name': name,
      'description': ?desc,
      'room_type': type,
      'visibility': 'public',
      'unread_count': unread,
      'starred': starred,
      'muted': false,
      'member_count': type == 'dm' ? 2 : 12,
      'icon_emoji': ?emoji,
      if (peer != null) 'peer': {'id': peer, 'name': name},
      'my_last_read_message_id': 1,
      'last_message_at': agoIso(Duration(minutes: id * 7)),
      'last_message': {'id': id * 10, 'user_id': peer ?? 9, 'body': 'x'},
    };

final _rooms = [
  _room(1, 'ทั่วไป', starred: true),
  _room(2, 'ทีมขาย', unread: 5, starred: true, emoji: '💼', desc: 'ยอดขาย ดีล และใบเสนอราคาประจำสัปดาห์'),
  _room(3, 'โปรเจกต์-ติดตั้ง-abc', unread: 2, emoji: '🛠️'),
  _room(4, 'ประกาศ', emoji: '📣'),
  _room(11, 'สดใส เย็นสบาย', type: 'dm', peer: 21, unread: 1),
];

String _in(Duration d) => DateTime.now().add(d).toUtc().toIso8601String();

Map<String, Object?> _replies() => {
      'GET /api/chat/rooms': _rooms,
      'GET /api/chat/mentions': [],
      'GET /api/presence': {'presence': {}},
      'GET /api/chat/rooms/2/messages': {
        'list': [
          {'id': 21, 'room_id': 2, 'user_id': 21, 'first_name': 'สดใส', 'body': 'ลูกค้า ABC ขอใบเสนอราคาใหม่ภายในวันศุกร์ครับ', 'created_at': agoIso(const Duration(minutes: 40)), 'attachments': []},
          {'id': 22, 'room_id': 2, 'user_id': 3, 'first_name': 'Me', 'body': '✅ มีงานใหม่: ทำใบเสนอราคา ABC. กดดูรายละเอียด: [activity:812]', 'created_at': agoIso(const Duration(minutes: 30)), 'attachments': []},
          {'id': 23, 'room_id': 2, 'user_id': 22, 'first_name': 'มานะ', 'body': '🎯 มีผู้มุ่งหวังใหม่: บริษัท สยามพลัส. กดดูรายละเอียด: [lead:3051]', 'created_at': agoIso(const Duration(minutes: 12)), 'attachments': []},
        ],
        'read_receipts': {},
      },
      'GET /api/chat/rooms/2/pins': {'list': []},
      'GET /api/chat/rooms/2/members': {'list': []},
      'POST /api/chat/rooms/2/read': {'ok': true},
      'GET /api/chat/rooms/2/bookmarks': {'list': []},
      'GET /api/chat/unfurl': {},
      'GET /api/chat/drafts': {'list': []},
      'GET /api/chat/file-token': {'token': '3.1.x', 'expires_at': _in(const Duration(hours: 12))},
      'GET /api/chat/scheduled': {
        'list': [
          {'id': 7, 'room_id': 2, 'body': 'อย่าลืมส่งรายงานยอดขายก่อนเที่ยงนะครับ', 'send_at': _in(const Duration(hours: 15)), 'status': 'pending'},
          {'id': 8, 'room_id': 2, 'body': 'สวัสดีวันจันทร์ ทีมขาย! วาระประชุมเช้านี้อยู่ใน Canvas', 'send_at': _in(const Duration(days: 3)), 'status': 'pending'},
          {'id': 9, 'room_id': 3, 'body': 'ทีมช่างเข้าหน้างาน 08:30 พร้อมอุปกรณ์ชุด B', 'send_at': agoIso(const Duration(minutes: 10)), 'status': 'failed'},
        ],
      },
      'GET /api/chat/reminders': {
        'list': [
          {'id': 4, 'room_id': 2, 'message_id': 21, 'preview': 'ลูกค้า ABC ขอใบเสนอราคาใหม่ภายในวันศุกร์ครับ', 'note': 'เช็กราคากับจัดซื้อ', 'remind_at': _in(const Duration(hours: 2))},
          {'id': 5, 'room_id': 11, 'message_id': 40, 'preview': 'ส่งไฟล์สัญญาฉบับแก้ไขให้หน่อยครับ', 'remind_at': _in(const Duration(hours: 20))},
        ],
      },
    };

void main() {
  setUpAll(loadShotFonts);
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  Future<void> run(WidgetTester tester, Widget page, String name, {bool dark = false, Future<void> Function()? then}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    final c = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    c.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', businessName: 'บริษัท เน็กซ์ เทรดดิ้ง', displayName: 'กมล'));
    shotAdapter = FakeNextxAdapter(_replies());
    c.apiClient.debugSetHttpAdapter(shotAdapter);
    c.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
    await tester.pumpWidget(shotApp(page, c, dark: dark));
    await settleFrames(tester, 14);
    if (then != null) await then();
    await shot(tester, name);
    await tester.pumpWidget(const SizedBox());
    await settleFrames(tester, 30, 100);
  }

  final names = {for (final r in _rooms) '${r['id']}': '#${r['name']}'};

  testWidgets('v4 schedule sheet + strip + record links', (tester) async {
    await run(tester, CampChannelScreen(room: _rooms[1]), 'r61_1_schedule_sheet', then: () async {
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'สรุปยอดขายประจำวันครับ 📊');
      await tester.pumpAndSettle();
      await tester.longPress(find.byKey(const ValueKey('chat-send')));
      await settleFrames(tester, 10);
    });
    await run(tester, CampChannelScreen(room: _rooms[1]), 'r61_2_room_links_strip');
    await run(tester, ChatRoomScreen(room: _rooms[1]), 'r61_3_slash_list_dark', dark: true, then: () async {
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '/');
      await settleFrames(tester, 6);
    });
  });

  testWidgets('v4 slash form + remind sheet', (tester) async {
    await run(tester, CampChannelScreen(room: _rooms[1]), 'r61_4_slash_form', then: () async {
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '/ta');
      await settleFrames(tester, 4);
      await tester.tap(find.byKey(const ValueKey('chat-slash-task')));
      await settleFrames(tester, 8);
      await tester.enterText(find.byKey(const ValueKey('slash-subject')), 'โทรติดตามใบเสนอราคา ABC');
      await settleFrames(tester, 6);
    });
    await run(tester, CampChannelScreen(room: _rooms[1]), 'r61_5_remind_sheet', then: () async {
      await tester.longPress(find.textContaining('ใบเสนอราคาใหม่ภายในวันศุกร์'));
      await settleFrames(tester, 8);
      await tester.tap(find.byKey(const ValueKey('chat-act-remind')));
      await settleFrames(tester, 8);
      await tester.enterText(find.byKey(const ValueKey('chat-when-note')), 'เช็กราคากับจัดซื้อ');
      await settleFrames(tester, 4);
    });
  });

  testWidgets('v4 lists + camp shortcuts', (tester) async {
    await run(tester, ChatScheduledScreen(roomNames: names), 'r61_6_scheduled');
    await run(tester, ChatRemindersScreen(roomNames: names), 'r61_7_reminders_dark', dark: true);
    await run(tester, const CampHomeScreen(), 'r61_8_camp_shortcuts', then: () async {
      await tester.drag(find.byKey(const ValueKey('camp-shortcuts-scroll')), const Offset(-200, 0));
      await settleFrames(tester, 6);
    });
  });
}
