import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/room/chat_room_info_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_room_manage.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';

final _room = <String, dynamic>{'id': 2, 'name': 'ทีมขาย', 'room_type': 'channel', 'visibility': 'public', 'member_count': 2};

Map<String, Object?> _replies({bool admin = true, Map<String, dynamic> extra = const {}}) => {
      'GET /api/chat/rooms/2': {..._room, 'topic': 'เป้าเดือนนี้', 'can_manage': admin, ...extra},
      'GET /api/chat/rooms/2/members': {
        'list': [
          {'user_id': 3, 'first_name': 'Me', 'role': admin ? 'admin' : 'member'},
          {'user_id': 21, 'first_name': 'Alice', 'role': 'member'},
        ],
      },
      'GET /api/chat/rooms/2/files': {'list': []},
      'GET /api/chat/rooms/2/pins': {'list': []},
      'PUT /api/chat/rooms/2': {'id': 2},
      'POST /api/chat/rooms/2/archive': {'id': 2, 'archived_at': '2026-12-14T00:00:00Z'},
      'DELETE /api/chat/rooms/2': {'ok': true},
      'GET /api/chat/rooms/2/invite-link': {'link': null},
      'POST /api/chat/rooms/2/invite-link': {
        'link': {'id': 1, 'token': 'abc.def', 'uses': 0, 'max_uses': 10, 'expires_at': '2026-12-21T00:00:00Z', 'active': true},
      },
      'DELETE /api/chat/rooms/2/invite-link': {'revoked': 1},
      'POST /api/chat/rooms/2/duplicate': {'id': 9, 'name': 'ทีมขาย-copy', 'room_type': 'channel'},
      'GET /api/boards': [
        {'id': 5, 'name': 'งานขาย', 'code': 'SALE'},
      ],
      'PUT /api/chat/rooms/2/board-link': {
        'room': {'id': 2, 'linked_board_id': 5, 'linked_board_code': 'SALE'},
      },
      'GET /api/chat/rooms/2/webhooks': {
        'list': [
          {'id': 4, 'name': 'Grafana', 'enabled': true, 'token_prefix': 'hk_ab', 'call_count': 12},
        ],
      },
      'PATCH /api/chat/rooms/2/webhooks/4': {'id': 4, 'enabled': false},
      'GET /api/users': [
        {'id': 3, 'first_name': 'Me'},
        {'id': 21, 'first_name': 'Alice'},
        {'id': 22, 'first_name': 'Bob', 'email': 'bob@x.co'},
        {'id': 23, 'first_name': 'Carol'},
      ],
      'POST /api/chat/rooms/2/members/bulk': {'added': 2},
    };

Future<void> _pump(WidgetTester tester, Widget home, FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: home)));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Map _json(FakeNextxAdapter a, String method, String path) {
  final c = a.calls.lastWhere((c) => c.method == method && c.path == path);
  return (c.data is String ? jsonDecode(c.data as String) : c.data) as Map;
}

Future<void> _open(WidgetTester tester, String item) async {
  await tester.tap(find.byKey(const ValueKey('room-info-manage')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('room-manage-$item')));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  test('invite link url and info', () {
    expect(chatInviteLinkUrl('https://moainext.moai-crm.com/', 'a.b'), 'https://moainext.moai-crm.com/camp?join=a.b');
    expect(chatInviteLinkInfo({'uses': 3, 'max_uses': 10, 'expires_at': '2026-12-21T00:00:00Z'}), 'ใช้ไป 3/10 · หมดอายุ 21/12/2026');
    expect(chatInviteLinkInfo({'uses': 0, 'active': false}), 'ใช้ไป 0 ครั้ง · ไม่หมดอายุ · ใช้ไม่ได้แล้ว');
  });

  testWidgets('topic shows and is set from the manage sheet', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomInfoScreen(room: {..._room}), a);
    expect(find.byKey(const ValueKey('room-info-topic')), findsOneWidget);
    expect(find.textContaining('เป้าเดือนนี้'), findsOneWidget);
    await _open(tester, 'topic');
    await tester.enterText(find.byKey(const ValueKey('room-topic-input')), 'ปิดยอด Q4');
    await tester.tap(find.byKey(const ValueKey('room-text-save')));
    await _settle(tester);
    expect(_json(a, 'PUT', '/api/chat/rooms/2'), {'topic': 'ปิดยอด Q4'});
    expect(find.textContaining('ปิดยอด Q4'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('members see topic only; admins see everything', (tester) async {
    final a = FakeNextxAdapter(_replies(admin: false));
    await _pump(tester, ChatRoomInfoScreen(room: {..._room}), a);
    await tester.tap(find.byKey(const ValueKey('room-info-manage')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('room-manage-topic')), findsOneWidget);
    expect(find.byKey(const ValueKey('room-manage-duplicate')), findsOneWidget);
    for (final k in ['visibility', 'invite', 'board', 'webhooks', 'archive', 'delete']) {
      expect(find.byKey(ValueKey('room-manage-$k')), findsNothing, reason: k);
    }
  });

  testWidgets('public → private asks first', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomInfoScreen(room: {..._room}), a);
    await _open(tester, 'visibility');
    await tester.tap(find.byKey(const ValueKey('room-manage-confirm')));
    await _settle(tester);
    expect(_json(a, 'PUT', '/api/chat/rooms/2'), {'visibility': 'private'});
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('invite link: create with options, then revoke', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomInfoScreen(room: {..._room}), a);
    await _open(tester, 'invite');
    await _settle(tester);
    expect(find.text('ยังไม่มีลิงก์เชิญ'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('invite-uses-10')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('invite-link-create')));
    await _settle(tester);
    expect(_json(a, 'POST', '/api/chat/rooms/2/invite-link'), {'expires_in_days': 7, 'max_uses': 10});
    expect(find.textContaining('/camp?join=abc.def'), findsOneWidget);
    expect(find.text('ใช้ไป 0/10 · หมดอายุ 21/12/2026'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('invite-link-revoke')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('room-manage-confirm')));
    await _settle(tester);
    expect(a.callKeys, contains('DELETE /api/chat/rooms/2/invite-link'));
    expect(find.text('ยังไม่มีลิงก์เชิญ'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('duplicate sends name, visibility and what to copy, then opens the new room', (tester) async {
    final a = FakeNextxAdapter(_replies());
    Object? popped;
    await _pump(
      tester,
      Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            onPressed: () async => popped = await Navigator.of(ctx).push<Object?>(MaterialPageRoute(builder: (_) => ChatRoomInfoScreen(room: {..._room}))),
            child: const Text('open'),
          ),
        ),
      ),
      a,
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    await tester.pumpAndSettle();
    await _open(tester, 'duplicate');
    await tester.tap(find.byKey(const ValueKey('dup-copy-canvas')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('dup-save')));
    await _settle(tester);
    await tester.pumpAndSettle();
    expect(_json(a, 'POST', '/api/chat/rooms/2/duplicate'), {
      'name': 'ทีมขาย-copy',
      'visibility': 'public',
      'copy': {'members': true, 'settings': true, 'bookmarks': true, 'canvas': false},
    });
    expect((popped as Map)['id'], 9);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('board link, webhooks on/off', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomInfoScreen(room: {..._room}), a);
    await _open(tester, 'board');
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('board-pick-5')));
    await _settle(tester);
    expect(_json(a, 'PUT', '/api/chat/rooms/2/board-link'), {'board_id': 5});
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.byKey(const ValueKey('room-info-manage')));
    await tester.pumpAndSettle();
    expect(find.text('ผูกกับ SALE'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('room-manage-webhooks')));
    await _settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('Grafana'), findsOneWidget);
    expect(find.text('hk_ab… · ส่งแล้ว 12 ครั้ง'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await _settle(tester);
    expect(_json(a, 'PATCH', '/api/chat/rooms/2/webhooks/4'), {'enabled': false});
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('archive and delete', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomInfoScreen(room: {..._room}), a);
    await _open(tester, 'archive');
    await tester.tap(find.byKey(const ValueKey('room-manage-confirm')));
    await _settle(tester);
    expect(a.callKeys, contains('POST /api/chat/rooms/2/archive'));
    expect(find.byKey(const ValueKey('room-info-archived')), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await _open(tester, 'delete');
    await tester.tap(find.byKey(const ValueKey('room-manage-confirm')));
    await _settle(tester);
    expect(a.callKeys, contains('DELETE /api/chat/rooms/2'));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('add many people at once', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomInfoScreen(room: {..._room}), a);
    await tester.tap(find.text('เพิ่มสมาชิก'));
    await _settle(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bulk-user-21')), findsNothing, reason: 'already in the room');
    await tester.tap(find.byKey(const ValueKey('bulk-user-22')));
    await tester.tap(find.byKey(const ValueKey('bulk-user-23')));
    await tester.pump();
    expect(find.text('เพิ่ม 2 คน'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bulk-add')));
    await _settle(tester);
    expect(_json(a, 'POST', '/api/chat/rooms/2/members/bulk'), {'user_ids': [22, 23]});
    expect(find.text('เพิ่ม 2 คนเข้าห้องแล้ว'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });
}
