// Camp Slack-style rows, threads, media, code (manual, not CI).
// SHOTS_DIR=/some/dir flutter test test_live/r63_slack_shots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/chat_picked_file.dart';
import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_attachments.dart';
import 'package:nextx_mobile/screens/chat/room/chat_media.dart';
import 'package:nextx_mobile/screens/chat/room/chat_rich.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import '../test/support/fake_api.dart';
import 'shots_support.dart';

final _room = <String, dynamic>{'id': 2, 'name': 'ทีมติดตั้ง', 'room_type': 'channel', 'member_count': 12, 'unread_count': 0, 'my_last_read_message_id': 999};

Map<String, dynamic> _m(int id, int user, String name, String body, int minsAgo, {List<Map<String, dynamic>> atts = const [], Map<String, dynamic> extra = const {}}) =>
    {'id': id, 'room_id': 2, 'user_id': user, 'first_name': name, 'body': body, 'created_at': agoIso(Duration(minutes: minsAgo)), 'attachments': atts, ...extra};

Map<String, dynamic> _img(String n) => {'file_name': '$n.png', 'file_path': 'chat/$n.png', 'mime_type': 'image/png', 'file_size': 240000};

final _members = [
  {'user_id': 3, 'first_name': 'กมล'},
  {'user_id': 21, 'first_name': 'สดใส'},
  {'user_id': 22, 'first_name': 'มานะ'},
  {'user_id': 23, 'first_name': 'วิภา'},
];

final _channel = [
  _m(1, 22, 'มานะ', 'เช้านี้เข้าหน้างานโรงงานบางนาครับ ติดตั้งชุดแรกเสร็จแล้ว', 95, atts: [_img('site1'), _img('site2'), _img('site3')], extra: {
    'thread_reply_count': 4,
    'thread_last_reply_at': agoIso(const Duration(minutes: 12)),
    'thread_participant_ids': [21, 23, 3],
    'reactions': [
      {'emoji': '👍', 'count': 5, 'me': true},
      {'emoji': '🔥', 'count': 2},
    ],
  }),
  _m(2, 22, 'มานะ', 'คลิปทดสอบลมเย็นห้องประชุมครับ', 93, atts: [
    {'file_name': 'ทดสอบลมเย็น.mp4', 'file_path': 'chat/test.mp4', 'mime_type': 'video/mp4', 'file_size': 18400000, 'thumb_path': 'chat/site4.mp4.thumb.jpg', 'duration_ms': 47000, 'width': 1920, 'height': 1080},
  ]),
  _m(3, 21, 'สดใส', '🎯 มีผู้มุ่งหวังใหม่: บริษัท สยามพลัส. กดดูรายละเอียด: [lead:3051]', 40, extra: {
    'thread_reply_count': 2,
    'thread_last_reply_at': agoIso(const Duration(minutes: 30)),
    'thread_participant_ids': [3, 22],
  }),
  _m(4, 3, 'กมล', 'สรุปสคริปต์ sync ที่แก้แล้ว `#ทีมติดตั้ง`\n```js\nconst due = jobs.filter((j) => j.status === "open");\nawait notify(due, { channel: "camp" });\n```', 20, atts: [
    {'file_name': 'sync_jobs.dart', 'file_path': 'chat/sync_jobs.dart', 'mime_type': 'text/plain', 'file_size': 2300},
  ]),
];

final _thread = [
  _m(1, 22, 'มานะ', 'เช้านี้เข้าหน้างานโรงงานบางนาครับ ติดตั้งชุดแรกเสร็จแล้ว', 95, atts: [_img('site1'), _img('site2'), _img('site3')], extra: {'thread_reply_count': 4}),
  _m(5, 21, 'สดใส', 'เยี่ยมเลยค่ะ ลูกค้าถามว่าชุดที่สองเริ่มวันไหน', 60),
  _m(6, 22, 'มานะ', 'พรุ่งนี้ 9 โมงครับ เปิดงานไว้แล้ว\n✅ มีงานใหม่: ติดตั้งชุดที่ 2 โรงงานบางนา. กดดูรายละเอียด: [activity:812]', 58),
  _m(7, 23, 'วิภา', 'รับทราบ เดี๋ยวเตรียมอะไหล่ให้ค่ะ', 30),
  _m(8, 3, 'กมล', 'ขอบคุณทุกคนครับ', 12, extra: {
    'reactions': [
      {'emoji': '🙏', 'count': 3},
    ],
  }),
];

Map<String, Object?> _replies(List<Map<String, dynamic>> list) => {
      'GET /api/chat/rooms/2/messages': {'list': list, 'read_receipts': {}},
      'GET /api/chat/rooms/2/pins': {'list': []},
      'GET /api/chat/rooms/2/members': {'list': _members},
      'POST /api/chat/rooms/2/read': {'ok': true},
      'GET /api/chat/scheduled': {'list': []},
      'GET /api/chat/drafts': {'list': []},
      'GET /api/entity/lead/3051': {'id': 3051, 'lead_name': 'บริษัท สยามพลัส จำกัด', 'lead_status': 'Contacted', 'owner_name': 'กมล ศรีสุข'},
      'GET /api/entity/activity/812': {'id': 812, 'subject': 'ติดตั้งชุดที่ 2 โรงงานบางนา', 'activitystatus': 'Planned', 'date_start': DateTime.now().add(const Duration(days: 1)).toUtc().toIso8601String(), 'owner_name': 'มานะ ใจดี'},
      'GET /api/chat/unfurl': {},
    };

void main() {
  setUpAll(loadShotFonts);
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
    debugClearChatRecordCache();
  });
  final pics = {for (final n in ['site1', 'site2', 'site3', 'site4']) n: MemoryImage(File('test_live/assets_r63/$n.png').readAsBytesSync())};
  ChatNetworkImage.debugImage = (url) => pics.entries.firstWhere((e) => url.contains(e.key), orElse: () => pics.entries.first).value;

  Future<void> run(WidgetTester tester, Widget screen, List<Map<String, dynamic>> list, String name, {bool dark = false, Future<void> Function()? then}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    final c = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    c.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', businessName: 'บริษัท เน็กซ์ เทรดดิ้ง', displayName: 'กมล'));
    shotAdapter = FakeNextxAdapter(_replies(list));
    c.apiClient.debugSetHttpAdapter(shotAdapter);
    c.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
    await tester.pumpWidget(shotApp(screen, c, dark: dark));
    await settleFrames(tester, 12);
    for (final i in pics.values) {
      await tester.runAsync(() => precacheImage(i, tester.element(find.byWidget(screen))));
    }
    await settleFrames(tester, 10);
    if (then != null) await then();
    await shot(tester, name);
    await tester.pumpWidget(const SizedBox());
    await settleFrames(tester, 30, 100);
  }

  testWidgets('camp slack style', (tester) async {
    await run(tester, ChatRoomScreen(room: _room, sourceUi: 'camp'), _channel, 'r63_1_camp_channel');
    await run(tester, ChatRoomScreen(room: _room, sourceUi: 'camp'), _channel, 'r63_2_camp_channel_bottom', then: () async {
      await tester.drag(find.byKey(const ValueKey('chat-messages')), const Offset(0, 420));
      await settleFrames(tester, 12);
    });
    await run(tester, ChatRoomScreen(room: _room, threadRoot: _thread.first, sourceUi: 'camp'), _thread, 'r63_3_thread', then: () async {
      await tester.tap(find.byKey(const ValueKey('chat-also-send')));
      await settleFrames(tester, 6);
    });
    await run(tester, ChatRoomScreen(room: _room, sourceUi: 'camp'), _channel, 'r63_4_dark', dark: true);
    await run(tester, ChatRoomScreen(room: _room), _channel, 'r63_5_teamchat_bubbles');
  });

  testWidgets('media preview + code file', (tester) async {
    final bytes = [for (final n in ['site1', 'site4', 'site2']) File('test_live/assets_r63/$n.png').readAsBytesSync()];
    final screen = ChatRoomScreen(room: _room, sourceUi: 'camp');
    await run(tester, screen, _channel, 'r63_6_media_preview', then: () async {
      final ctx = tester.element(find.byType(ChatRoomScreen));
      // ignore: unawaited_futures
      showChatMediaPreview(ctx, [
        ChatPickedFile(bytes: bytes[0], name: 'site1.png'),
        ChatPickedFile(bytes: bytes[1], name: 'site4.png'),
        ChatPickedFile(bytes: bytes[2], name: 'site2.png'),
        ChatPickedFile(bytes: Uint8List(9400000), name: 'ทดสอบระบบ.mp4'),
      ], roomName: '#ทีมติดตั้ง');
      await settleFrames(tester, 20);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await settleFrames(tester, 10);
    });
  });
}
