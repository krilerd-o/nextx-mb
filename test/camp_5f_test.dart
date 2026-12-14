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
import 'package:nextx_mobile/screens/camp/camp_home_cards.dart';
import 'package:nextx_mobile/screens/camp/camp_home_screen.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, dynamic> _room(int id, String name, {String type = 'channel', int unread = 0, bool muted = false, int mentions = 0, int? peer, int ageMin = 0}) => {
      'id': id,
      'name': name,
      'display_name': name,
      'room_type': type,
      'visibility': 'public',
      'unread_count': unread,
      'mention_count': mentions,
      'starred': false,
      'muted': muted,
      'member_count': 4,
      if (peer != null) 'peer': {'id': peer, 'name': name},
      'last_message_at': _ago(Duration(minutes: ageMin == 0 ? id : ageMin)),
      'last_message': {'id': id * 10, 'user_id': 9, 'body': 'x'},
    };

final _rooms = [
  _room(1, '[QA] ทั่วไป'),
  _room(2, '[QA] ทีมขาย', unread: 3),
  _room(3, '[QA] เงียบ', unread: 9, muted: true),
  _room(4, '[QA] Alice', type: 'dm', peer: 21, unread: 1),
];

final _team = [
  {'id': 3, 'first_name': '[QA] ฉัน', 'last_name': '', 'email1': 'me@x.co', 'department': 'ขาย', 'title': 'ผู้จัดการ'},
  {'id': 21, 'first_name': '[QA] Alice', 'last_name': 'Ant', 'email1': 'alice@x.co', 'department': 'ขาย', 'title': 'Sales'},
  {'id': 22, 'first_name': '[QA] Bob', 'last_name': 'Bee', 'email1': 'bob@x.co', 'department': 'ไอที', 'title': 'Dev'},
  {'id': 24, 'first_name': '[QA] Dan', 'last_name': 'Dog', 'email1': 'dan@x.co', 'department': 'ขาย', 'title': 'Sales'},
  {'id': 23, 'first_name': '[QA] Carol', 'last_name': 'Cat', 'email1': 'carol@x.co', 'department': '', 'title': ''},
];

Map<String, Object?> _replies() => {
      'GET /api/chat/rooms': _rooms,
      'GET /api/chat/mentions': [
        {'type': 'mention', 'message': {'id': 25, 'room_id': 2}},
      ],
      'GET /api/presence': {'presence': {}},
      'GET /api/chat/my-threads': {'list': []},
      'GET /api/users': _team,
      'GET /api/chat/team': {'list': _team},
      'GET /api/chat/canvases': {
        'list': [
          {'id': 5, 'title': '[QA] แผนไตรมาส', 'room_id': 2, 'updated_at': _ago(const Duration(minutes: 3))},
          {'id': 6, 'title': '[QA] โน้ตส่วนตัว', 'room_id': null, 'updated_at': _ago(const Duration(hours: 2))},
        ],
      },
      'POST /api/chat/rooms/2/read': {'ok': true},
      'POST /api/chat/rooms/4/read': {'ok': true},
      'POST /api/chat/rooms/dm': <String, dynamic>{},
      'POST /api/chat/rooms/2/members/bulk': {'added': 2},
      'PUT /api/presence': {'ok': true},
    };

Future<void> _pump(WidgetTester tester, Widget screen, FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', businessName: '[QA] บริษัททดสอบ'));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3'}));
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: screen)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Map _json(FakeNextxAdapter a, String method, String path) {
  final c = a.calls.lastWhere((c) => c.method == method && c.path == path);
  return (c.data is String ? jsonDecode(c.data as String) : c.data) as Map;
}

void main() {
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  group('helpers', () {
    test('catch-up: muted only with mentions, mentions then DMs then newest', () {
      final rooms = [
        _room(1, 'a', unread: 2, ageMin: 1),
        _room(2, 'b', unread: 1, ageMin: 50),
        _room(3, 'muted', unread: 9, muted: true),
        _room(4, 'muted-mention', unread: 1, muted: true, mentions: 1, ageMin: 90),
        _room(5, 'dm', type: 'dm', unread: 1, ageMin: 40),
        _room(6, 'read'),
      ];
      final r = campCatchUpRooms(rooms, limit: 3);
      expect(r.total, 4);
      expect([for (final x in r.list) x['id']], [4, 5, 1]);
      final m = campCatchUpRooms(rooms, mentionCounts: {'2': 1});
      expect(m.list.first['id'], 2, reason: 'among mentions, newest first');
      expect([for (final x in m.list) x['id']].take(2).toSet(), {2, 4});
    });

    test('team grouped by department (no department last) and searched by every word', () {
      final g = campGroupByDepartment(_team.map((e) => Map<String, dynamic>.from(e)).toList());
      expect([for (final x in g) x.department], ['ขาย', 'ไอที', '']);
      expect(g.first.people.length, 3);
      final bob = Map<String, dynamic>.from(_team[2]);
      expect(campPersonMatches(bob, 'bob dev'), isTrue);
      expect(campPersonMatches(bob, 'ไอที'), isTrue);
      expect(campPersonMatches(bob, 'bob sales'), isFalse);
      expect(campPersonMatches(bob, '  '), isTrue);
    });
  });

  group('home cards', () {
    testWidgets('catch-up card lists unread rooms and marks them read', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, const CampHomeScreen(), a);
      expect(find.byKey(const ValueKey('camp-home-catchup')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-home-unread-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-home-unread-4')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-home-unread-3')), findsNothing, reason: 'muted without a mention');
      await tester.tap(find.byKey(const ValueKey('camp-home-read-2')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_json(a, 'POST', '/api/chat/rooms/2/read')['message_id'], '20');
      expect(find.byKey(const ValueKey('camp-home-unread-2')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('camp-home-mark-all')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(a.callKeys, contains('POST /api/chat/rooms/4/read'));
      expect(find.byKey(const ValueKey('camp-home-catchup')), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('online strip shows online people (not me) and starts a DM', (tester) async {
      ChatPresence.instance.debugSet({
        '3': {'status': 'online'},
        '22': {'status': 'online'},
      });
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, const CampHomeScreen(), a);
      expect(find.byKey(const ValueKey('camp-home-online')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-home-person-22')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-home-person-3')), findsNothing);
      expect(find.byKey(const ValueKey('camp-home-person-21')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('camp-home-person-22')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_json(a, 'POST', '/api/chat/rooms/dm')['user_id'], '22');
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('recent canvases card shows titles and room', (tester) async {
      await _pump(tester, const CampHomeScreen(), FakeNextxAdapter(_replies()));
      final card = find.byKey(const ValueKey('camp-home-canvases'));
      expect(card, findsOneWidget);
      expect(find.byKey(const ValueKey('camp-home-canvas-5')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.textContaining('แผนไตรมาส')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.textContaining('ทีมขาย')), findsWidgets);
      expect(find.byKey(const ValueKey('camp-short-team')), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('team screen', () {
    testWidgets('groups, search, online filter, DM and add to a room', (tester) async {
      ChatPresence.instance.debugSet({'22': {'status': 'online'}});
      final a = FakeNextxAdapter({
        ..._replies(),
        'POST /api/chat/rooms/dm': {'id': 40, 'name': 'dm'},
      });
      final opened = <Object?>[];
      await _pump(
        tester,
        CampTeamScreen(rooms: _rooms, onOpenRoom: (r) async => opened.add(r['id'])),
        a,
      );
      expect(find.byKey(const ValueKey('camp-team-list')), findsOneWidget);
      expect(find.textContaining('ไม่ระบุแผนก'), findsOneWidget);
      for (final id in [3, 21, 22, 23]) {
        expect(find.byKey(ValueKey('camp-team-person-$id')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('camp-team-dm-3')), findsOneWidget, reason: 'DM myself (my notes), like Slack');
      expect(find.byKey(const ValueKey('camp-team-add-3')), findsNothing, reason: 'not added to rooms from here');

      await tester.enterText(find.byKey(const ValueKey('camp-team-q')), 'dev');
      await tester.pump();
      expect(find.byKey(const ValueKey('camp-team-person-22')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-team-person-21')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('camp-team-q')), '');
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('camp-team-online')));
      await tester.pump();
      expect(find.byKey(const ValueKey('camp-team-person-22')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-team-person-21')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('camp-team-online')));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('camp-team-dm-22')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(opened, [40]);

      await tester.tap(find.byKey(const ValueKey('camp-team-add-dept-ขาย')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('camp-team-room-4')), findsNothing, reason: 'no DMs in the picker');
      await tester.enterText(find.byKey(const ValueKey('camp-team-room-q')), 'ขาย');
      await tester.pump();
      expect(find.byKey(const ValueKey('camp-team-room-1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('camp-team-room-2')));
      await tester.pumpAndSettle();
      expect(_json(a, 'POST', '/api/chat/rooms/2/members/bulk')['user_ids'], [21, 24]);
      expect(find.textContaining('(2 คน)'), findsOneWidget);
    });
  });
}
