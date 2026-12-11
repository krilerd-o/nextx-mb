// Phase 2 screenshots: team chat redesign (manual, not CI).
// SHOTS_DIR=/some/dir flutter test test_live/r60_p2_shots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/screens/chat/chat_activity_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_home_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_search_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_room_info_screen.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'shots_support.dart';

Map<String, dynamic> _room(int id, String name, String body,
        {String type = 'channel', int unread = 0, bool starred = false, bool muted = false, required Duration ago, int? peer, String? sender, String? emoji}) =>
    {
      'id': id,
      'name': name,
      'display_name': name,
      'room_type': type,
      'unread_count': unread,
      'starred': starred,
      'muted': muted,
      'member_count': type == 'dm' ? 2 : 6,
      'emoji': ?emoji,
      if (peer != null) 'peer': {'id': peer, 'name': name},
      'my_last_read_message_id': 1,
      'last_message_at': agoIso(ago),
      'last_message': {'id': id * 10, 'user_id': peer ?? 9, 'body': body, 'sender_name': sender},
    };

final _rooms = [
  _room(2, 'ทีมขาย', 'ใบเสนอราคา ABC ส่งแล้วนะ', unread: 3, starred: true, ago: const Duration(minutes: 2), sender: 'สมชาย', emoji: '💼'),
  _room(5, 'โปรเจกต์ติดตั้ง', 'ช่างเข้าหน้างานพรุ่งนี้ 9 โมง', starred: true, ago: const Duration(hours: 1), sender: 'วิภา', emoji: '🛠️'),
  _room(1, 'สดใส เย็นสบาย', 'พรุ่งนี้ประชุมกี่โมงครับ', type: 'dm', unread: 2, peer: 21, ago: const Duration(minutes: 8)),
  _room(3, 'มานะ ใจดี', 'ขอบคุณครับ 🙏', type: 'dm', peer: 22, ago: const Duration(minutes: 40)),
  _room(4, 'ฝ่ายบริการ', 'เคส #1024 ปิดแล้ว', muted: true, unread: 6, ago: const Duration(hours: 3), sender: 'อร'),
  _room(6, 'วิภา รักงาน', 'ได้เลยค่ะ', type: 'dm', peer: 23, ago: const Duration(days: 1)),
  _room(7, 'ประกาศบริษัท', 'วันหยุดปีใหม่ 31 ธ.ค. – 2 ม.ค.', ago: const Duration(days: 2), sender: 'HR', emoji: '📣'),
];

final _home = <String, Object?>{
  'GET /api/chat/rooms': _rooms,
  'GET /api/chat/mentions': [
    {'type': 'mention', 'message': {'id': 9, 'room_id': 2}},
  ],
  'GET /api/presence': {
    'presence': {
      '21': {'status': 'online'},
      '22': {'status': 'online'},
      '23': {'status': 'away', 'status_type': 'vacation'},
    },
  },
};

Map<String, dynamic> _msg(int id, int user, String name, String body, Duration ago) => {
      'id': id,
      'room_id': 2,
      'user_id': user,
      'first_name': name,
      'last_name': '',
      'body': body,
      'created_at': agoIso(ago),
      'attachments': <Map<String, dynamic>>[],
    };

final _roomReplies = <String, Object?>{
  ..._home,
  'GET /api/chat/rooms/2/messages': {
    'list': [
      _msg(1, 3, 'Me', 'เช้านี้ประชุมสรุปยอดขายเดือนนี้นะครับ', const Duration(minutes: 50)),
      _msg(2, 21, 'สดใส', 'รับทราบครับ เดี๋ยวเตรียมตัวเลขไป', const Duration(minutes: 45)),
      _msg(3, 3, 'Me', 'ขอบคุณครับ', const Duration(minutes: 44)),
      _msg(4, 22, 'มานะ', 'ลูกค้า ABC ตอบรับใบเสนอราคาแล้ว 🎉', const Duration(minutes: 6)),
      _msg(5, 22, 'มานะ', 'ต้องเปิดใบสั่งขายภายในวันนี้', const Duration(minutes: 5)),
      _msg(6, 21, 'สดใส', '@Me ช่วยตรวจราคาก่อนส่งได้ไหมครับ', const Duration(minutes: 3)),
    ],
    'read_receipts': {
      '3': [{'user_id': 21}, {'user_id': 22}],
    },
  },
  'GET /api/chat/rooms/2/pins': {'list': []},
  'GET /api/chat/rooms/2/members': {
    'list': [
      {'user_id': 3, 'role': 'admin', 'first_name': 'Me'},
      {'user_id': 21, 'role': 'member', 'first_name': 'สดใส', 'last_name': 'เย็นสบาย'},
      {'user_id': 22, 'role': 'member', 'first_name': 'มานะ', 'last_name': 'ใจดี'},
      {'user_id': 23, 'role': 'member', 'first_name': 'วิภา', 'last_name': 'รักงาน'},
    ],
  },
  'POST /api/chat/rooms/2/read': {'ok': true},
  'GET /api/chat/rooms/2/files': {'list': []},
  'GET /api/chat/unfurl': {},
};

void main() {
  setUpAll(loadShotFonts);
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  Future<void> run(WidgetTester tester, Map<String, Object?> replies, Widget page, String name,
      {bool dark = false, Future<void> Function()? then, bool shell = true}) async {
    final c = await shotConfig(tester, replies);
    c.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3'}));
    await tester.pumpWidget(shotApp(shell ? shellLike(page) : page, c, dark: dark));
    await settleFrames(tester, 14);
    if (then != null) await then();
    await shot(tester, name);
    await tester.pumpWidget(const SizedBox());
    await settleFrames(tester, 4);
  }

  testWidgets('p2 chat list light/dark', (tester) async {
    await run(tester, _home, const ChatHomeScreen(), 'p2_1_list');
    await run(tester, _home, const ChatHomeScreen(), 'p2_2_list_dark', dark: true);
  });

  testWidgets('p2 chat list filtered + sheet', (tester) async {
    await run(tester, _home, const ChatHomeScreen(), 'p2_3_filter_unread', then: () async {
      await tester.tap(find.byKey(const ValueKey('chat-filter-unread')));
      await settleFrames(tester, 6);
    });
    await run(tester, _home, const ChatHomeScreen(), 'p2_4_filter_sheet', then: () async {
      await tester.tap(find.byKey(const ValueKey('chat-filter-sheet')));
      await settleFrames(tester, 12);
    });
  });

  testWidgets('p2 search', (tester) async {
    final replies = {
      ..._home,
      'GET /api/users': [
        {'id': 21, 'first_name': 'สดใส', 'last_name': 'ขายเก่ง'},
      ],
      'GET /api/chat/search': [
        {'id': 70, 'room_id': 2, 'user_id': 22, 'first_name': 'มานะ', 'body': 'ยอดขายเดือนนี้ดีมาก ปิดได้ 3 ดีล', 'created_at': agoIso(const Duration(hours: 1))},
        {'id': 71, 'room_id': 1, 'user_id': 21, 'first_name': 'สดใส', 'body': 'ส่งรายงานขายให้แล้วครับ', 'created_at': agoIso(const Duration(days: 1))},
      ],
    };
    await run(tester, replies, ChatSearchScreen(rooms: _rooms, initialQuery: 'ขาย'), 'p2_5_search', shell: false, then: () async {
      await settleFrames(tester, 8);
    });
  });

  testWidgets('p2 room', (tester) async {
    await run(tester, _roomReplies, ChatRoomScreen(room: _rooms.first), 'p2_6_room', shell: false);
    await run(tester, _roomReplies, ChatRoomScreen(room: {..._rooms.first, 'unread_count': 0}), 'p2_7_room_failed_dark', dark: true, shell: false, then: () async {
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'ส่งไฟล์สเปกให้ลูกค้าแล้วครับ');
      await tester.pumpAndSettle();
      // Network drops: the message stays with retry instead of being lost.
      shotAdapterOffline(tester, 'POST /api/chat/rooms/2/messages');
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await settleFrames(tester, 8);
    });
  });

  testWidgets('p2 room info + activity', (tester) async {
    await run(tester, _roomReplies, ChatRoomInfoScreen(room: _rooms.first), 'p2_8_room_info', shell: false);
    final act = {
      ..._home,
      'GET /api/chat/activity': [
        {'type': 'mention', 'at': agoIso(const Duration(minutes: 3)), 'room': _rooms.first, 'message': {'id': 6, 'room_id': 2, 'user_id': 21, 'sender': {'id': 21, 'name': 'สดใส เย็นสบาย'}, 'body': '@Me ช่วยตรวจราคาก่อนส่งได้ไหมครับ'}},
        {'type': 'reaction', 'emoji': '👍', 'at': agoIso(const Duration(minutes: 20)), 'room': _rooms[1], 'actor': {'id': 22, 'name': 'มานะ ใจดี'}, 'message': {'id': 3, 'room_id': 5, 'user_id': 3, 'body': 'แผนติดตั้งเสร็จแล้ว'}},
        {'type': 'thread_reply', 'at': agoIso(const Duration(hours: 2)), 'room': _rooms[4], 'message': {'id': 8, 'room_id': 4, 'user_id': 23, 'sender': {'id': 23, 'name': 'วิภา รักงาน'}, 'body': 'ลูกค้าโทรกลับมาแล้วค่ะ'}},
      ],
    };
    await run(tester, act, const ChatActivityScreen(), 'p2_9_activity', shell: false);
  });
}
