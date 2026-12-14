import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/camp/camp_clear_sheet.dart';
import 'package:nextx_mobile/screens/camp/camp_home_screen.dart' show CampRoomRow;
import 'package:nextx_mobile/screens/camp/camp_sidebar_model.dart';
import 'package:nextx_mobile/screens/chat/room/chat_message_bubble.dart';
import 'package:nextx_mobile/screens/chat/room/chat_rich.dart' show chatMeetCode;

import 'support/fake_api.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, dynamic> _room(int id, {double score = 0, int unread = 0, String type = 'channel', bool starred = false, bool muted = false}) => {
  'id': id,
  'name': 'ห้อง-${id.toString().padLeft(2, '0')}',
  'room_type': type,
  'visit_score': score,
  'unread_count': unread,
  'starred': starred,
  'muted': muted,
  'last_message_at': _ago(Duration(minutes: id)),
};

Future<FakeNextxAdapter> _pump(WidgetTester tester, Widget child, [Map<String, Object?> replies = const {}]) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '1', businessId: '1'));
  final adapter = FakeNextxAdapter(Map<String, Object?>.from(replies));
  config.apiClient.debugSetHttpAdapter(adapter);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: MaterialApp(theme: AppTheme.light, home: Scaffold(body: child)),
  ));
  await _settle(tester);
  return adapter;
}

Future<void> _settle(WidgetTester tester, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  group('sidebar: 10 most used + show more', () {
    final rooms = [for (var i = 1; i <= 14; i++) _room(i, score: i == 14 ? 50 : i.toDouble())];

    test('top 10 by visit score, the rest hidden', () {
      final v = campSectionRooms(rooms);
      expect(v.shown.length, 10);
      expect(v.hidden, 4);
      expect(v.shown.first['id'], 14, reason: 'most used first');
      expect([for (final r in v.shown) r['id']], [14, 13, 12, 11, 10, 9, 8, 7, 6, 5]);
    });

    test('unread and the open room stay visible while folded', () {
      final list = [...rooms]..[0] = _room(1, score: 1, unread: 3);
      final v = campSectionRooms(list, selectedId: '2');
      expect([for (final r in v.shown) r['id']], containsAll([1, 2]));
      expect(v.hidden, 2);
    });

    test('a muted unread room does not stay out of the fold', () {
      final list = [...rooms]..[0] = _room(1, score: 1, unread: 3, muted: true);
      expect(campSectionRooms(list).hidden, 4);
    });

    test('expanded shows everything; 10 or fewer never folds', () {
      expect(campSectionRooms(rooms, expanded: true).shown.length, 14);
      final few = campSectionRooms(rooms.take(10).toList());
      expect(few.hidden, 0);
      expect(few.shown.length, 10);
    });
  });

  group('custom sections', () {
    test('a room lives in one section; a starred room stays under Starred', () {
      final cfg = CampSidebarConfig({
        'sort': 'frequent',
        'show_unreads': true,
        'sections': [
          {'id': 'vip', 'name': 'ลูกค้า VIP', 'emoji': '⭐', 'room_ids': [1, 2]},
          {'id': 'ops', 'name': 'งานภายใน', 'room_ids': [3]},
        ],
      });
      cfg.placeRooms(cfg.sections[1], ['2']);
      expect(cfg.sections[0].roomIds, ['1']);
      expect(cfg.sections[1].roomIds, ['3', '2']);
      final g = campGroupRooms([_room(1), _room(2), _room(3, starred: true), _room(4), _room(5, type: 'dm')], cfg);
      expect([for (final r in g.custom[0].$2) r['id']], [1]);
      expect([for (final r in g.custom[1].$2) r['id']], [2]);
      expect([for (final r in g.starred) r['id']], [3]);
      expect([for (final r in g.channels) r['id']], [4]);
      expect([for (final r in g.dms) r['id']], [5]);
      // settings the app does not know about are kept when it saves
      final json = cfg.toJson(expanded: {'channels'});
      expect(json['show_unreads'], isTrue);
      expect(json['expanded'], ['channels']);
      expect((json['sections'] as List).first, containsPair('room_ids', [1]));
    });

    test('new section ids pass the server rule', () {
      expect(RegExp(r'^[a-z0-9_-]{1,40}$', caseSensitive: false).hasMatch(CampSidebarConfig.newId()), isTrue);
    });
  });

  test('clear confirm word: room name, or "ล้าง" for a DM', () {
    final ch = {'id': 1, 'name': 'ทีมขาย', 'room_type': 'channel'};
    final dm = {'id': 2, 'name': 'x', 'room_type': 'dm'};
    expect(campClearConfirmWord(ch), 'ทีมขาย');
    expect(campClearConfirmOk(ch, 'ทีมขาย '), isTrue);
    expect(campClearConfirmOk(ch, 'ทีม'), isFalse);
    expect(campClearConfirmWord(dm), 'ล้าง');
    expect(campClearConfirmOk(dm, 'clear'), isTrue);
    expect(campClearConfirmOk(dm, 'x'), isFalse);
  });

  test('sent bubble is a light tint of the theme colour, not the solid colour', () {
    final cs = AppTheme.light.colorScheme;
    final c = chatMineBubbleColor(cs, true);
    expect(c, isNot(cs.primary));
    expect(c.computeLuminance(), greaterThan(0.75));
    final dark = AppTheme.dark.colorScheme;
    expect(chatMineBubbleColor(dark, false).computeLuminance(), lessThan(0.2));
  });

  test('Meet code goes on the subtitle line', () {
    expect(chatMeetCode('https://meet.google.com/abc-defg-hij'), 'abc-defg-hij');
    expect(chatMeetCode('https://meet.google.com/abc-defg-hij?authuser=0'), 'abc-defg-hij');
    expect(chatMeetCode('https://meet.google.com/landing'), isNull);
  });

  testWidgets('room row: bold + red dot when unread; @ badge for mentions; count for a DM', (tester) async {
    await _pump(
      tester,
      Column(children: [
        CampRoomRow(room: _room(1, unread: 4), onTap: () {}),
        CampRoomRow(room: _room(2, unread: 2), mentions: 1, onTap: () {}),
        CampRoomRow(room: {..._room(3, unread: 5, type: 'dm'), 'peer': {'id': 9, 'name': 'Somchai'}}, onTap: () {}),
        CampRoomRow(room: _room(4), onTap: () {}),
        CampRoomRow(room: _room(5, unread: 1, muted: true), onTap: () {}),
      ]),
    );
    expect(find.byKey(const ValueKey('camp-room-dot-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-unread-1')), findsNothing, reason: 'a channel shows the dot, not a number');
    expect(find.byKey(const ValueKey('camp-room-dot-2')), findsNothing);
    expect(find.byKey(const ValueKey('camp-mention-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-unread-3')), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-room-dot-4')), findsNothing);
    final muted = tester.widget<Container>(find.byKey(const ValueKey('camp-room-dot-5')));
    expect((muted.decoration! as BoxDecoration).color, isNot(const Color(0xFFE5484D)), reason: 'muted: grey dot');
  });

  testWidgets('forwarded message: source card with author, room and "view original"', (tester) async {
    Map<String, dynamic>? opened;
    await _pump(
      tester,
      ChatMessageBubble(
        message: {
          'id': 30,
          'room_id': 7,
          'user_id': 1,
          'user_name': 'Admin System',
          'body': 'ข้อความต้นฉบับจากทีมขาย',
          'created_at': _ago(const Duration(minutes: 2)),
          'forwarded_from': {'message_id': 11, 'room_id': 5, 'room_name': 'ทีมขาย', 'room_type': 'channel', 'user_id': 2, 'user_name': 'Somchai Sales', 'created_at': _ago(const Duration(hours: 1))},
        },
        me: '1',
        showName: true,
        showAvatar: true,
        onLongPress: () {},
        flat: true,
        onOpenForwardSource: (f) => opened = f,
      ),
    );
    expect(find.byKey(const ValueKey('chat-forwarded')), findsOneWidget);
    expect(find.textContaining('Somchai Sales', findRichText: true), findsWidgets);
    expect(find.textContaining('ทีมขาย', findRichText: true), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('chat-forwarded-open')));
    expect(opened?['message_id'], 11);
  });

  testWidgets('clear sheet: real counts, OK only after typing the room name, then clears', (tester) async {
    final room = {'id': 7, 'name': 'ทีมขาย', 'room_type': 'channel'};
    var result = false;
    final a = await _pump(
      tester,
      Builder(builder: (ctx) => TextButton(onPressed: () async => result = await showCampClearSheet(ctx, room), child: const Text('open'))),
      {
        'GET /api/chat/rooms/7/clear-preview': {'scope': 'me', 'messages': 12, 'thread_replies': 3, 'files': 2, 'pins': 0, 'members': 4, 'can_clear_all': false, 'room_type': 'channel'},
        'POST /api/chat/rooms/7/clear': {'scope': 'me', 'before_id': 40},
      },
    );
    await tester.tap(find.text('open'));
    await _settle(tester, 12);
    expect(find.byKey(const ValueKey('camp-clear')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('camp-clear-n-messages'))).data, '12');
    expect(tester.widget<Text>(find.byKey(const ValueKey('camp-clear-n-files'))).data, '2');
    // not a room admin: "for everyone" is off
    await tester.tap(find.byKey(const ValueKey('camp-clear-scope-all')));
    await _settle(tester, 2);
    FilledButton ok() => tester.widget<FilledButton>(find.byKey(const ValueKey('camp-clear-ok')));
    expect(ok().onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('camp-clear-type')), 'ทีม');
    await _settle(tester, 2);
    expect(ok().onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('camp-clear-type')), 'ทีมขาย');
    await _settle(tester, 2);
    expect(ok().onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('camp-clear-ok')));
    await _settle(tester, 12);
    final post = a.calls.where((o) => o.method == 'POST' && o.path == '/api/chat/rooms/7/clear').toList();
    expect(post, hasLength(1));
    expect(post.single.data, {'scope': 'me', 'confirm': 'ทีมขาย'});
    expect(result, isTrue);
  });
}
