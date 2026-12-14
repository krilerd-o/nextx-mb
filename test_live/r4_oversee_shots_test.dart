// Round 4 (app): superadmin oversight of a Camp channel + e-mail/URL links — manual, not CI.
// SHOTS_DIR=/some/dir flutter test test_live/r4_oversee_shots_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';

import '../test/support/fake_api.dart';
import 'shots_support.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, Object?> _replies({required bool overseen}) => {
      'GET /api/chat/rooms/49': {'id': 49, 'name': 'ฝ่ายบัญชี-ลับ', 'room_type': 'channel', 'visibility': 'private', 'can_manage': true, if (overseen) 'overseen': true},
      'GET /api/chat/rooms/49/messages': {
        'list': [
          {'id': 131, 'room_id': 49, 'user_id': 6, 'first_name': 'Other', 'last_name': 'Biz', 'body': 'สรุปยอดเดือนนี้ส่งที่ finance@example.com นะครับ', 'created_at': _ago(const Duration(minutes: 9))},
          {'id': 132, 'room_id': 49, 'user_id': 6, 'first_name': 'Other', 'last_name': 'Biz', 'body': 'ข้อความทดสอบที่ Super Admin จะลบ', 'created_at': _ago(const Duration(minutes: 8))},
          if (!overseen)
            {'id': 140, 'room_id': 49, 'user_id': 20, 'first_name': 'Super', 'last_name': 'Admin', 'body': 'ติดต่อ sales@example.com หรือ <https://www.example.com|www.example.com> และ https://nextx.example.com/docs', 'created_at': _ago(const Duration(minutes: 1)), 'unfurl_hidden': true},
        ],
        'read_receipts': {},
      },
      'GET /api/chat/rooms/49/pins': {'list': []},
      'GET /api/chat/rooms/49/members': {'list': [{'user_id': 1, 'role': 'admin'}, {'user_id': 6, 'role': 'member'}]},
      'POST /api/chat/rooms/49/read': {'ok': true},
      'GET /api/chat/scheduled': {'list': []},
      'PUT /api/presence': {'ok': true},
      'GET /api/chat/drafts': {'list': []},
      'GET /api/chat/unfurl': {},
      'PATCH /api/notifications/read-by-link': {'ok': true},
    };

void main() {
  setUpAll(loadShotFonts);

  Future<void> open(WidgetTester tester, {required bool overseen}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    final c = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    c.debugOverrideSession(const SessionState(accessToken: 't', userId: '20', businessId: '3', businessName: 'บริษัท ทดสอบ บี', displayName: 'Super Admin', isSuperadmin: true));
    c.apiClient.debugSetHttpAdapter(FakeNextxAdapter(_replies(overseen: overseen)));
    c.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
    final room = <String, dynamic>{'id': 49, 'name': 'ฝ่ายบัญชี-ลับ', 'room_type': 'channel', 'visibility': 'private', 'member_count': 2, 'unread_count': 0, if (overseen) 'overseen': true};
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: c,
      child: RepaintBoundary(key: const ValueKey('shot'), child: MaterialApp(theme: AppTheme.light, debugShowCheckedModeBanner: false, home: ChatRoomScreen(room: room, sourceUi: 'camp'))),
    ));
    for (var i = 0; i < 24; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('r4 oversee shots', (tester) async {
    await open(tester, overseen: true);
    await shot(tester, 'r4_app_1_overseen_room');
    await tester.longPress(find.text('ข้อความทดสอบที่ Super Admin จะลบ'));
    await settleFrames(tester, 10, 60);
    await shot(tester, 'r4_app_2_delete_others');
    await tester.pumpWidget(const SizedBox());
    await settleFrames(tester, 40, 100);
    await open(tester, overseen: false);
    await shot(tester, 'r4_app_3_joined_links');
    await tester.pumpWidget(const SizedBox());
    await settleFrames(tester, 40, 100);
  });
}
