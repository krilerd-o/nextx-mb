import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/room/camp_composer_sheets.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';
import 'support/chat_input.dart';

final _room = <String, dynamic>{'id': 2, 'name': 'ทีมขาย', 'room_type': 'channel', 'member_count': 2, 'unread_count': 0};

Map<String, Object?> _replies() => {
      'GET /api/chat/rooms/2': _room,
      'GET /api/chat/rooms/2/messages': {
        'list': [
          {'id': 1, 'room_id': 2, 'user_id': 21, 'first_name': 'Alice', 'body': 'สวัสดี', 'created_at': '2026-12-10T02:01:00Z'},
        ],
        'read_receipts': {},
      },
      'GET /api/chat/rooms/2/pins': {'list': []},
      'GET /api/chat/rooms/2/members': {
        'list': [
          {'user_id': 3, 'first_name': 'Me', 'role': 'admin'},
          {'user_id': 21, 'first_name': 'Alice', 'last_name': 'Ant', 'role': 'member'},
        ],
      },
      'POST /api/chat/rooms/2/read': {'ok': true},
      'GET /api/chat/drafts': {'list': []},
      'GET /api/chat/unfurl': {},
      'GET /api/chat/canvases': {
        'list': [
          {'id': 7, 'title': 'บันทึกประชุม', 'room_id': 2, 'updated_at': '2026-12-14T01:00:00Z'},
        ],
      },
      'GET /api/chat/rooms/2/files': {
        'list': [
          {'id': 31, 'message_id': 12, 'file_name': 'ใบเสนอราคา.pdf', 'file_path': 'chat/q.pdf', 'mime_type': 'application/pdf', 'created_at': '2026-12-14T02:00:00Z'},
        ],
      },
    };

Future<void> _pump(WidgetTester tester, Widget home, FakeNextxAdapter adapter, {Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', isSuperadmin: true, menusLoaded: true));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: home)));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _focus(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('camp-editor')));
  await _settle(tester, 4);
}

void main() {
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  test('emoji search by shortcode', () {
    expect(campEmojiSearch('fire'), contains('🔥'));
    expect(campEmojiSearch(':fire').first, '🔥');
    expect(campEmojiSearch('+1').first, '👍');
    expect(campEmojiSearch('  '), isEmpty);
  });

  testWidgets('collapsed: one row with + · "ข้อความถึง #ห้อง" · mic; send once there is text', (tester) async {
    await _pump(tester, ChatRoomScreen(room: _room), FakeNextxAdapter(_replies()));
    expect(find.byKey(const ValueKey('chat-composer-collapsed')), findsOneWidget);
    expect(find.textContaining('ข้อความถึง #ทีมขาย', findRichText: true), findsWidgets);
    expect(find.byKey(const ValueKey('chat-mic')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-format')), findsNothing);
    await enterChat(tester, 'ร่างไว้');
    await _settle(tester, 3);
    expect(find.byKey(const ValueKey('chat-send')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-mic')), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('focused: tool row, Aa swaps in the format bar, drag handle goes full screen and back', (tester) async {
    await _pump(tester, ChatRoomScreen(room: _room), FakeNextxAdapter(_replies()));
    await _focus(tester);
    expect(find.byKey(const ValueKey('chat-composer-open')), findsOneWidget);
    for (final k in ['chat-plus', 'chat-format', 'chat-emoji', 'chat-at', 'chat-slash-btn', 'chat-send', 'chat-drag']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    final before = tester.getSize(find.byKey(const ValueKey('chat-input'))).height;

    await tester.tap(find.byKey(const ValueKey('chat-format')));
    await _settle(tester, 3);
    expect(find.byKey(const ValueKey('camp-format-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-format-close')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-plus')), findsNothing);
    expect(find.byKey(const ValueKey('chat-send')), findsOneWidget, reason: 'send stays on the right');
    await tester.tap(find.byKey(const ValueKey('chat-format-close')));
    await _settle(tester, 3);
    expect(find.byKey(const ValueKey('camp-format-bar')), findsNothing);

    await tester.drag(find.byKey(const ValueKey('chat-drag')), const Offset(0, -200));
    await _settle(tester, 3);
    final full = tester.getSize(find.byKey(const ValueKey('chat-input'))).height;
    expect(full, greaterThan(before + 300));
    await tester.drag(find.byKey(const ValueKey('chat-drag')), const Offset(0, 200));
    await _settle(tester, 3);
    expect(tester.getSize(find.byKey(const ValueKey('chat-input'))).height, lessThan(full));

    await tester.tap(find.byKey(const ValueKey('chat-slash-btn')));
    await _settle(tester, 3);
    expect(chatInputText(tester), '/');
    expect(find.byKey(const ValueKey('chat-slash-list')), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('+ sheet: recent canvas and recent file go in as links', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, ChatRoomScreen(room: _room), a);
    await tester.tap(find.byKey(const ValueKey('chat-plus')));
    await _settle(tester, 6);
    expect(find.byKey(const ValueKey('chat-plus-sheet')), findsOneWidget);
    for (final k in ['camera', 'video', 'gallery', 'voice', 'video-clip', 'file', 'canvases', 'files', 'schedule']) {
      expect(find.byKey(ValueKey('chat-attach-$k')), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const ValueKey('chat-attach-canvases')));
    await _settle(tester, 8);
    await tester.tap(find.byKey(const ValueKey('chat-pick-7')));
    await _settle(tester, 6);
    expect(chatInputText(tester), matches(RegExp(r'^\[บันทึกประชุม\]\(https?://\S+/camp\?view=canvases&canvas=7&m=1\)')));

    await tester.tap(find.byKey(const ValueKey('chat-plus')));
    await _settle(tester, 6);
    await tester.tap(find.byKey(const ValueKey('chat-attach-files')));
    await _settle(tester, 8);
    expect(find.text('ใบเสนอราคา.pdf'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-pick-31')));
    await _settle(tester, 6);
    expect(chatInputText(tester), contains('[ใบเสนอราคา.pdf]('));
    expect(chatInputText(tester), contains('/camp?room=2&mid=12)'));
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('emoji sheet: search, pick, then it is in "ใช้บ่อย"', (tester) async {
    await _pump(tester, ChatRoomScreen(room: _room), FakeNextxAdapter(_replies()));
    await _focus(tester);
    await tester.tap(find.byKey(const ValueKey('chat-emoji')));
    await _settle(tester, 8);
    expect(find.byKey(const ValueKey('camp-emoji-sheet')), findsOneWidget);
    expect(find.text('ใช้บ่อย'), findsNothing);
    expect(find.byKey(const ValueKey('camp-emoji-tab-0')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('camp-emoji-search')), 'fire');
    await _settle(tester, 3);
    await tester.tap(find.byKey(const ValueKey('camp-emoji-🔥')));
    await _settle(tester, 8);
    expect(chatInputText(tester), '🔥');
    expect((await SharedPreferences.getInstance()).getStringList('camp_emoji_recent'), ['🔥']);
    await _focus(tester);
    await tester.tap(find.byKey(const ValueKey('chat-emoji')));
    await _settle(tester, 8);
    expect(find.text('ใช้บ่อย'), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-emoji-tab-recent')), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('@ list fills the space above and shows @channel first with its note on the same line', (tester) async {
    await _pump(tester, ChatRoomScreen(room: _room), FakeNextxAdapter(_replies()));
    await _focus(tester);
    await tester.tap(find.byKey(const ValueKey('chat-at')));
    await _settle(tester, 6);
    final list = find.byKey(const ValueKey('chat-mention-list'));
    expect(list, findsOneWidget);
    expect(find.byKey(const ValueKey('chat-mention-channel')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('chat-mention-channel')), matching: find.textContaining('แจ้งเตือนทุกคนในห้องนี้', findRichText: true)), findsOneWidget);
    expect(tester.widget<Container>(list).constraints!.maxHeight, greaterThan(300), reason: "room to grow up to the header");
    await tester.pump(const Duration(seconds: 6));
  });
}
