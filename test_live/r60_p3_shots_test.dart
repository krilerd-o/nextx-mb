// Phase 3 screenshots: Camp, the Slack-style workspace (manual, not CI).
// SHOTS_DIR=/some/dir flutter test test_live/r60_p3_shots_test.dart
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
import 'package:nextx_mobile/screens/camp/camp_lists.dart';
import 'package:nextx_mobile/screens/camp/camp_sheets.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import '../test/support/fake_api.dart';
import 'shots_support.dart';

Map<String, dynamic> _room(int id, String name,
        {String type = 'channel', int unread = 0, bool starred = false, bool muted = false, String vis = 'public', int? peer, String? emoji, String? desc, int members = 8}) =>
    {
      'id': id,
      'name': name,
      'display_name': name,
      'description': ?desc,
      'room_type': type,
      'visibility': vis,
      'unread_count': unread,
      'starred': starred,
      'muted': muted,
      'member_count': type == 'dm' ? 2 : members,
      'icon_emoji': ?emoji,
      if (peer != null) 'peer': {'id': peer, 'name': name},
      'my_last_read_message_id': 1,
      'last_message_at': agoIso(Duration(minutes: id * 7)),
      'last_message': {'id': id * 10, 'user_id': peer ?? 9, 'body': 'x'},
    };

final _rooms = [
  _room(1, 'ทั่วไป', starred: true, members: 42),
  _room(2, 'ทีมขาย', unread: 5, starred: true, emoji: '💼', desc: 'ยอดขาย ดีล และใบเสนอราคาประจำสัปดาห์', members: 12),
  _room(3, 'โปรเจกต์-ติดตั้ง-abc', unread: 2, emoji: '🛠️'),
  _room(4, 'ประกาศ', emoji: '📣', members: 42),
  _room(5, 'ผู้บริหาร', vis: 'private'),
  _room(6, 'การตลาด-q1'),
  _room(7, 'ฝ่ายบริการ', muted: true, unread: 9),
  _room(11, 'สดใส เย็นสบาย', type: 'dm', peer: 21, unread: 1),
  _room(12, 'มานะ ใจดี', type: 'dm', peer: 22),
  _room(13, 'วิภา รักงาน', type: 'dm', peer: 23),
];

final _replies = <String, Object?>{
  'GET /api/chat/rooms': _rooms,
  'GET /api/chat/mentions': [
    {'type': 'mention', 'message': {'id': 25, 'room_id': 2}},
    {'type': 'mention', 'message': {'id': 24, 'room_id': 2}},
  ],
  'GET /api/presence': {
    'presence': {
      '3': {'status': 'online', 'status_type': 'busy', 'status_message': 'ประชุมลูกค้า'},
      '21': {'status': 'online'},
      '22': {'status': 'online', 'status_type': 'busy', 'status_message': 'ออกหน้างาน'},
      '23': {'status': 'away', 'status_type': 'vacation'},
    },
  },
  'GET /api/chat/my-threads': {
    'list': [
      {'room_id': 2, 'thread_root_id': 7, 'last_activity_at': agoIso(const Duration(minutes: 5)), 'root_message': {'id': 7, 'room_id': 2, 'user_id': 21, 'sender': {'name': 'สดใส เย็นสบาย'}, 'body': 'ลูกค้า ABC ขอส่วนลดเพิ่ม 5% เราจะให้ได้ไหมครับ', 'reply_count': 6}},
      {'room_id': 3, 'thread_root_id': 9, 'last_activity_at': agoIso(const Duration(hours: 2)), 'root_message': {'id': 9, 'room_id': 3, 'user_id': 22, 'sender': {'name': 'มานะ ใจดี'}, 'body': 'แผนติดตั้งเฟส 2 รอยืนยันวันเข้าหน้างาน', 'reply_count': 3}},
    ],
  },
  'GET /api/chat/channels/browse': {
    'list': [
      {'id': 30, 'name': 'ไอเดียสินค้าใหม่', 'description': 'แชร์ไอเดียและฟีดแบ็กจากลูกค้า', 'member_count': 18, 'icon_emoji': '💡'},
      {'id': 31, 'name': 'สาขาเชียงใหม่', 'description': 'ประสานงานทีมภาคเหนือ', 'member_count': 9},
      {'id': 32, 'name': 'ไอที-แจ้งปัญหา', 'description': 'แจ้งปัญหาคอมพิวเตอร์ อีเมล และระบบ', 'member_count': 40, 'icon_emoji': '🧰'},
    ],
  },
  'GET /api/chat/rooms/2/messages': {
    'list': [
      {'id': 21, 'room_id': 2, 'user_id': 21, 'first_name': 'สดใส', 'body': 'สรุปยอดขายสัปดาห์นี้ 1.2 ล้าน เกินเป้า 8% 🎉', 'created_at': agoIso(const Duration(minutes: 40)), 'attachments': []},
      {'id': 22, 'room_id': 2, 'user_id': 22, 'first_name': 'มานะ', 'body': 'เยี่ยมเลย ลูกค้า ABC ปิดได้พรุ่งนี้ครับ', 'created_at': agoIso(const Duration(minutes: 30)), 'attachments': [], 'reply_count': 3},
      {'id': 23, 'room_id': 2, 'user_id': 3, 'first_name': 'Me', 'body': 'ขอบคุณทุกคนครับ เดี๋ยวสรุปลง Canvas ให้', 'created_at': agoIso(const Duration(minutes: 20)), 'attachments': []},
    ],
    'read_receipts': {},
  },
  'GET /api/chat/rooms/2/pins': {
    'list': [
      {'message': {'id': 21, 'body': 'เป้ายอดขายเดือนนี้ 5 ล้าน — อัปเดตทุกวันศุกร์'}},
    ],
  },
  'GET /api/chat/rooms/2/members': {'list': []},
  'POST /api/chat/rooms/2/read': {'ok': true},
  'GET /api/chat/rooms/2/bookmarks': {
    'list': [
      {'id': 1, 'title': 'ราคากลาง 2027', 'url': 'https://example.com/price'},
      {'id': 2, 'title': 'เป้าหมายรายไตรมาส', 'url': 'https://example.com/okr'},
      {'id': 3, 'title': 'สคริปต์โทรลูกค้า', 'url': 'https://example.com/script'},
    ],
  },
  'GET /api/chat/rooms/2/canvas': {
    'room_id': 2,
    'title': 'แผนขายไตรมาส 1',
    'body': '## เป้าหมาย\n- ยอดขาย **15 ล้าน**\n- ลูกค้าใหม่ 40 ราย\n\n## วาระประชุมทุกวันจันทร์\n1. อัปเดตดีลใหญ่\n2. ปัญหาที่ต้องช่วยกัน\n3. แผนสัปดาห์\n\n> ส่งใบเสนอราคาภายใน 24 ชม. หลังลูกค้าขอ',
  },
  'GET /api/chat/unfurl': {},
};

void main() {
  setUpAll(loadShotFonts);
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  Future<void> run(WidgetTester tester, Widget page, String name, {bool dark = false, bool shell = true, Future<void> Function()? then, Map<String, String> drafts = const {}}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    final c = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    c.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', businessName: 'บริษัท เน็กซ์ เทรดดิ้ง', displayName: 'กมล'));
    shotAdapter = FakeNextxAdapter(_replies);
    c.apiClient.debugSetHttpAdapter(shotAdapter);
    c.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3'}));
    final p = await SharedPreferences.getInstance();
    for (final e in drafts.entries) {
      await p.setString(e.key.replaceAll('{scope}', c.businessScope), e.value);
    }
    await tester.pumpWidget(shotApp(shell ? shellLike(page) : page, c, dark: dark));
    await settleFrames(tester, 14);
    if (then != null) await then();
    await shot(tester, name);
    await tester.pumpWidget(const SizedBox());
    await settleFrames(tester, 8);
  }

  Widget opener(void Function(BuildContext) open) => Builder(builder: (ctx) {
        WidgetsBinding.instance.addPostFrameCallback((_) => open(ctx));
        return const Scaffold(body: SizedBox());
      });

  testWidgets('p3 camp home light/dark + unread', (tester) async {
    await run(tester, const CampHomeScreen(), 'p3_1_home', drafts: {'chat_draft_{scope}_3': 'ร่างแผนติดตั้ง'});
    await run(tester, const CampHomeScreen(), 'p3_2_home_dark', dark: true);
    await run(tester, const CampHomeScreen(), 'p3_3_unread', then: () async {
      await tester.tap(find.byKey(const ValueKey('camp-view-unread')));
      await settleFrames(tester, 6);
    });
  });

  testWidgets('p3 channel + canvas + bookmarks', (tester) async {
    await run(tester, CampChannelScreen(room: _rooms[1]), 'p3_4_channel', shell: false);
    await run(tester, CampCanvasScreen(room: _rooms[1]), 'p3_5_canvas', shell: false);
    await run(tester, CampChannelScreen(room: _rooms[1]), 'p3_6_bookmarks_dark', dark: true, shell: false, then: () async {
      await tester.tap(find.byKey(const ValueKey('camp-strip-bookmarks')));
      await settleFrames(tester, 12);
    });
  });

  testWidgets('p3 threads, browse, create, status', (tester) async {
    await run(tester, CampThreadsScreen(rooms: _rooms), 'p3_7_threads', shell: false);
    await run(tester, const CampBrowseChannelsScreen(), 'p3_8_browse', shell: false);
    await run(tester, opener((c) => showCampCreateChannel(c)), 'p3_9_create', shell: false, then: () async {
      await settleFrames(tester, 8);
      await tester.enterText(find.byKey(const ValueKey('camp-new-name')), 'ทีมขาย ภาคเหนือ');
      await tester.tap(find.byKey(const ValueKey('camp-new-emoji-🎯')));
      await settleFrames(tester, 6);
      FocusManager.instance.primaryFocus?.unfocus();
      await settleFrames(tester, 6);
    });
    await run(tester, opener((c) => showCampStatusSheet(c)), 'p3_10_status', shell: false, then: () async {
      await settleFrames(tester, 10);
      FocusManager.instance.primaryFocus?.unfocus();
      await settleFrames(tester, 6);
    });
  });
}
