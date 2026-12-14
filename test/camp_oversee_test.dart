// Camp superadmin oversight on the app: a channel I have not joined opens read-only with a
// "join to post" bar (no composer); can_manage lets me delete other people's messages, never edit them.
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

import 'support/fake_api.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, Object?> _replies({required bool overseen, required bool canManage}) => {
      'GET /api/chat/rooms/2': {'id': 2, 'name': 'ลับ', 'room_type': 'channel', 'visibility': 'private', 'can_manage': canManage, if (overseen) 'overseen': true},
      'GET /api/chat/rooms/2/messages': {
        'list': [
          {'id': 50, 'room_id': 2, 'user_id': 21, 'first_name': 'Alice', 'body': 'ข้อความของ Alice', 'created_at': _ago(const Duration(minutes: 3))},
        ],
        'read_receipts': {},
      },
      'GET /api/chat/rooms/2/pins': {'list': []},
      'GET /api/chat/rooms/2/members': {'list': []},
      'POST /api/chat/rooms/2/read': {'ok': true},
      'POST /api/chat/rooms/2/join': {'ok': true},
      'GET /api/chat/scheduled': {'list': []},
      'PUT /api/presence': {'ok': true},
      'GET /api/chat/drafts': {'list': []},
      'GET /api/chat/unfurl': {},
    };

Future<FakeNextxAdapter> _pump(WidgetTester tester, {required bool overseen, required bool canManage}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final adapter = FakeNextxAdapter(_replies(overseen: overseen, canManage: canManage));
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', isSuperadmin: true));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
  final room = <String, dynamic>{'id': 2, 'name': 'ลับ', 'room_type': 'channel', 'member_count': 4, 'unread_count': 0, if (overseen) 'overseen': true};
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: ChatRoomScreen(room: room))));
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 60));
  }
  return adapter;
}

void main() {
  testWidgets('overseen channel: reads messages, join bar instead of the composer; join → composer', (tester) async {
    final a = await _pump(tester, overseen: true, canManage: true);
    expect(find.text('ข้อความของ Alice'), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-overseen')), findsOneWidget);
    expect(find.text('คุณกำลังดูในฐานะ Super Admin · เข้าร่วมเพื่อพิมพ์'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-overseen-join')));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(a.calls.any((c) => c.method == 'POST' && c.path == '/api/chat/rooms/2/join'), isTrue);
    expect(find.byKey(const ValueKey('chat-overseen')), findsNothing);
  });

  testWidgets('can_manage: delete (not edit) another person\'s message', (tester) async {
    await _pump(tester, overseen: false, canManage: true);
    await tester.longPress(find.text('ข้อความของ Alice'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('chat-act-delete')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-act-edit')), findsNothing);
  });

  testWidgets('plain member: no delete on another person\'s message', (tester) async {
    await _pump(tester, overseen: false, canManage: false);
    await tester.longPress(find.text('ข้อความของ Alice'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('chat-act-delete')), findsNothing);
    expect(find.byKey(const ValueKey('chat-overseen')), findsNothing);
  });
}
