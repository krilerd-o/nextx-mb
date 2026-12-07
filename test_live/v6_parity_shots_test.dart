// Chat parity with the web: thread unread, record quick action, photo caption,
// search kinds, composer link preview, share to chat (manual, not CI).
// SHOTS_DIR=/some/dir flutter test test_live/v6_parity_shots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_search_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_attachments.dart';
import 'package:nextx_mobile/screens/chat/room/chat_rich.dart';
import 'package:nextx_mobile/screens/crm/entity_row_action_sheet.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_attachments.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import '../test/support/fake_api.dart';
import 'shots_support.dart';

final _room = <String, dynamic>{'id': 2, 'name': 'ทีมติดตั้ง', 'room_type': 'channel', 'member_count': 12, 'unread_count': 0, 'my_last_read_message_id': 999};

Map<String, dynamic> _m(int id, int user, String name, String body, int minsAgo, {List<Map<String, dynamic>> atts = const [], Map<String, dynamic> extra = const {}}) =>
    {'id': id, 'room_id': 2, 'user_id': user, 'first_name': name, 'body': body, 'created_at': agoIso(Duration(minutes: minsAgo)), 'attachments': atts, ...extra};

Map<String, dynamic> _img(String n) => {'file_name': '$n.png', 'file_path': 'chat/$n.png', 'mime_type': 'image/png', 'file_size': 240000};

final _channel = [
  _m(1, 22, 'มานะ', 'เช้านี้เข้าหน้างานโรงงานบางนาครับ ติดตั้งชุดแรกเสร็จแล้ว', 95, atts: [_img('site1'), _img('site2'), _img('site3')], extra: {
    'thread_reply_count': 4,
    'thread_unread_count': 2,
    'thread_last_reply_at': agoIso(const Duration(minutes: 12)),
    'thread_participant_ids': [21, 23, 3],
  }),
  _m(2, 21, 'สดใส', '✅ มีงานใหม่: ติดตั้งชุดที่ 2 โรงงานบางนา. กดดูรายละเอียด: [activity:812]', 40),
  _m(3, 23, 'วิภา', 'อะไหล่ชุดที่สองพร้อมแล้วค่ะ', 20),
];

Map<String, Object?> _replies() => {
      'GET /api/chat/rooms/2/messages': {'list': _channel, 'read_receipts': {}},
      'GET /api/chat/rooms/2/pins': {'list': []},
      'GET /api/chat/rooms/2/members': {'list': []},
      'POST /api/chat/rooms/2/read': {'ok': true},
      'GET /api/chat/scheduled': {'list': []},
      'GET /api/chat/drafts': {'list': []},
      'GET /api/entity/activity/812': {'id': 812, 'subject': 'ติดตั้งชุดที่ 2 โรงงานบางนา', 'status': 'Planned', 'date_start': DateTime.now().add(const Duration(days: 1)).toUtc().toIso8601String(), 'owner_name': 'มานะ ใจดี'},
      'PUT /api/entity/activity/812': {'id': 812},
      'GET /api/chat/unfurl': {'url': 'https://example.com/guide', 'title': 'คู่มือติดตั้งเครื่องปรับอากาศ', 'description': 'ขั้นตอนติดตั้งและทดสอบระบบ', 'siteName': 'Example'},
      'GET /api/users': [
        {'id': 21, 'first_name': 'สดใส'},
        {'id': 22, 'first_name': 'มานะ'},
      ],
      'GET /api/chat/search': [
        {'id': 1, 'room_id': 2, 'user_id': 22, 'first_name': 'มานะ', 'body': 'รูปหน้างานโรงงานบางนา', 'created_at': agoIso(const Duration(minutes: 95)), 'attachments': [_img('site1'), _img('site2')]},
        {'id': 9, 'room_id': 2, 'user_id': 21, 'first_name': 'สดใส', 'body': 'รูปหลังติดตั้ง', 'thread_root_id': 1, 'created_at': agoIso(const Duration(minutes: 50)), 'attachments': [_img('site3')]},
      ],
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
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
    debugClearChatRecordCache();
  });
  final pics = {for (final n in ['site1', 'site2', 'site3', 'site4']) n: MemoryImage(File('test_live/assets_r63/$n.png').readAsBytesSync())};
  debugNxViewerImage = (url) => pics.entries.firstWhere((e) => url.contains(e.key), orElse: () => pics.entries.first).value;
  ChatNetworkImage.debugImage = (url) => pics.entries.firstWhere((e) => url.contains(e.key), orElse: () => pics.entries.first).value;

  Future<void> run(WidgetTester tester, Widget screen, String name, {bool dark = false, Future<void> Function()? then}) async {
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
    await tester.pumpWidget(shotApp(screen, c, dark: dark));
    await settleFrames(tester, 12);
    for (final i in pics.values) {
      await tester.runAsync(() => precacheImage(i, tester.element(find.byWidget(screen))));
    }
    await settleFrames(tester, 10);
    if (then != null) await then();
    await shot(tester, name);
    await tester.pumpWidget(const SizedBox());
    await settleFrames(tester, 40, 100);
  }

  Widget room() => ChatRoomScreen(room: _room, sourceUi: 'camp');

  testWidgets('parity shots', (tester) async {
    await run(tester, room(), 'v6_1_thread_unread_record', then: () async {
      await settleFrames(tester, 10);
    });
    await run(tester, room(), 'v6_2_record_done', then: () async {
      await tester.tap(find.byKey(const ValueKey('chat-record-quick')));
      await settleFrames(tester, 8);
    });
    await run(tester, room(), 'v6_3_dark', dark: true);
    await run(tester, room(), 'v6_4_photo_caption', then: () async {
      await tester.tap(find.byKey(const ValueKey('chat-img-0')).first);
      await settleFrames(tester, 14);
    });
    await run(tester, room(), 'v6_5_link_preview', then: () async {
      await tester.enterText(find.byType(TextField).last, 'คู่มือ https://example.com/guide ');
      await settleFrames(tester, 14, 100);
    });
    await run(tester, const ChatSearchScreen(rooms: [{'id': 2, 'name': 'ทีมติดตั้ง'}], roomId: '2', initialQuery: 'รูป'), 'v6_6_search_kind', then: () async {
      await tester.tap(find.byKey(const ValueKey('chat-search-kind')));
      await settleFrames(tester, 8);
      await tester.tap(find.byKey(const ValueKey('chat-search-kind-image')));
      await settleFrames(tester, 12);
    });
    await run(tester, const ChatSearchScreen(rooms: [{'id': 2, 'name': 'ทีมติดตั้ง'}], roomId: '2', initialQuery: 'รูป'), 'v6_7_search_kind_sheet', dark: true, then: () async {
      await tester.tap(find.byKey(const ValueKey('chat-search-kind')));
      await settleFrames(tester, 10);
    });
    final row = <String, dynamic>{'id': 3051, 'lead_name': 'บริษัท สยามพลัส จำกัด'};
    await run(
      tester,
      Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: FilledButton(
              key: const ValueKey('open-sheet'),
              onPressed: () => showEntityRowActionSheet(ctx, module: 'lead', moduleLabel: 'บริษัท สยามพลัส จำกัด', row: row),
              child: const Text('เปิด'),
            ),
          ),
        ),
      ),
      'v6_8_row_share_to_chat',
      then: () async {
        await tester.tap(find.byKey(const ValueKey('open-sheet')));
        await settleFrames(tester, 12);
      },
    );
  });
}
