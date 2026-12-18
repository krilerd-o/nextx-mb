// Camp + chat on tablet / unfolded foldable: every Camp tab opens the room in
// the right pane, back closes it, folding to a phone carries the room over,
// and bot messages show the bot (not its owner).
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/camp/camp_shell.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_message_bubble.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_back_handler.dart';
import 'package:nextx_mobile/widgets/nx_chrome.dart';
import 'package:nextx_mobile/widgets/nx_icons.dart';
import 'package:nextx_mobile/widgets/nx_shell_bar_override.dart';
import 'package:nextx_mobile/widgets/nx_split_view.dart';

import 'support/fake_api.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, dynamic> _msg(int id, int user, String body, {Duration ago = const Duration(minutes: 5)}) => {'id': id, 'user_id': user, 'body': body, 'created_at': _ago(ago)};

List<Map<String, dynamic>> _rooms() => [
  {'id': 10, 'name': 'ทีมขาย', 'room_type': 'channel', 'unread_count': 0, 'visit_score': 9, 'last_message': _msg(100, 3, 'สวัสดี', ago: const Duration(minutes: 30))},
  {'id': 11, 'name': 'ประกาศ', 'room_type': 'channel', 'unread_count': 5, 'visit_score': 3, 'last_message': _msg(110, 3, 'ข่าวใหม่', ago: const Duration(minutes: 3))},
  {'id': 20, 'name': 'สมชาย', 'room_type': 'dm', 'peer': {'id': 2, 'name': 'สมชาย'}, 'unread_count': 2, 'last_message': _msg(200, 2, 'ช่วยดูใบเสนอราคาหน่อย', ago: const Duration(hours: 2))},
];

Map<String, Object?> _replies() => {
  'GET /api/chat/rooms': _rooms(),
  'GET /api/chat/sidebar': {'sections': <Object>[]},
  'GET /api/chat/mentions': <Object>[],
  'GET /api/chat/my-threads': <Object>[],
  'GET /api/chat/saved': {'list': <Object>[]},
  'GET /api/chat/badges': {'threads_unread': 0, 'activity_unread': 1},
  'GET /api/chat/activity': {
    'list': [
      {'type': 'mention', 'key': 'mention:11:111::', 'unread': true, 'at': _ago(const Duration(minutes: 2)), 'room': {'id': 11, 'name': 'ประกาศ', 'room_type': 'channel'}, 'message': {'id': 111, 'room_id': 11, 'user_id': 3, 'body': '@ฉัน ช่วยตอบลูกค้า', 'sender': {'name': 'วิชัย'}}},
    ],
    'last_seen_at': null,
  },
  'POST /api/chat/activity/read': {'read': 1},
  'POST /api/chat/activity/seen': {'last_seen_at': _ago(Duration.zero)},
  'GET /api/chat/rooms/10/messages': [
    _msg(301, 1, 'ฉันพิมพ์เอง', ago: const Duration(minutes: 3)),
    {..._msg(302, 1, 'deploy เสร็จแล้ว', ago: const Duration(minutes: 2)), 'app': {'kind': 'webhook', 'name': 'CI Bot', 'icon_emoji': '🤖', 'hook_id': 7}},
  ],
  'GET /api/users': <Object>[],
  'GET /api/chat/canvases': <Object>[],
};

const _hinge = DisplayFeature(bounds: Rect.fromLTWH(330, 0, 13, 841), type: DisplayFeatureType.hinge, state: DisplayFeatureState.postureFlat);

Future<void> _pump(WidgetTester tester, Size size, {List<DisplayFeature> features = const []}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.displayFeatures = features;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '1', businessId: '1'));
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3'}));
  config.apiClient.debugSetHttpAdapter(FakeNextxAdapter(_replies()));
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: MaterialApp(
      theme: AppTheme.light,
      home: NxShellTabScope(tabId: 'camp', child: const Scaffold(body: CampShellScreen())),
    ),
  ));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 31));
}

Finder _segment(IconData icon) => find.descendant(of: find.byKey(const ValueKey('camp-tabs-segmented')), matching: find.byIcon(icon));

/// The room shown in the right pane (null = empty pane).
String? _paneRoom(WidgetTester tester) {
  final rooms = find.byType(ChatRoomScreen);
  if (rooms.evaluate().isEmpty) return null;
  return '${tester.widget<ChatRoomScreen>(rooms.first).room['id']}';
}

void main() {
  setUp(() {
    NxChromeBus.reset();
    NxShellBarOverride.instance.resetForTest();
    ChatPresence.instance.debugReset();
  });

  for (final dev in [
    ('tablet landscape', const Size(1366, 1024), <DisplayFeature>[]),
    ('tablet portrait', const Size(800, 1280), <DisplayFeature>[]),
    ('foldable opened', const Size(673, 841), [_hinge]),
  ]) {
    testWidgets('${dev.$1}: home, DMs and activity all open in the right pane; back closes it', (tester) async {
      await _pump(tester, dev.$2, features: dev.$3);
      expect(find.byKey(const ValueKey('camp-split')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-pane-empty')), findsOneWidget);
      if (dev.$3.isNotEmpty) expect(find.byKey(const ValueKey('nx-hinge-split')), findsOneWidget, reason: 'split sits on the fold');

      // Home → channel
      await tester.tap(find.text('ทีมขาย').first);
      await _settle(tester);
      expect(_paneRoom(tester), '10');
      expect(find.byKey(const ValueKey('camp-pane-empty')), findsNothing);
      expect(find.byKey(const ValueKey('camp-tabs-segmented')), findsOneWidget, reason: 'list stays beside the room');

      // DMs tab → DM (used to do nothing on tablets)
      await tester.tap(_segment(NxI.chatsCircle));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('camp-dm-tile-20')));
      await _settle(tester);
      expect(_paneRoom(tester), '20');

      // Activity tab → mention opens its room at the message
      await tester.tap(_segment(NxI.bell));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('camp-act-mention:11:111::')));
      await _settle(tester);
      expect(_paneRoom(tester), '11');
      expect(tester.widget<ChatRoomScreen>(find.byType(ChatRoomScreen)).focusMessageId, '111');
      expect(tester.takeException(), isNull, reason: 'no overflow in the narrow list');

      // System back (the app shell asks the Camp tab) closes the pane first,
      // then leaves กิจกรรม for หน้าหลัก.
      expect(NxShellBack.instance.handle('camp'), isTrue);
      await _settle(tester, 4);
      expect(_paneRoom(tester), isNull);
      expect(find.byKey(const ValueKey('camp-pane-empty')), findsOneWidget);
      expect(NxShellBack.instance.handle('camp'), isTrue);
      await _settle(tester, 4);
      expect(find.byKey(const ValueKey('camp-act-mention:11:111::')).hitTestable(), findsNothing, reason: 'back on home tab');
      await _end(tester);
    });
  }

  testWidgets('narrow list pane: Camp tabs are icons with tooltips (no cut-off labels); phones keep labels', (tester) async {
    await _pump(tester, const Size(800, 1280));
    final seg = find.byKey(const ValueKey('camp-tabs-segmented'));
    expect(find.descendant(of: seg, matching: find.byType(Tooltip)), findsNWidgets(4));
    expect(find.descendant(of: seg, matching: find.text('ข้อความ')), findsNothing);
    await _end(tester);
  });

  testWidgets('folding to a phone moves the open room to a full page', (tester) async {
    await _pump(tester, const Size(1366, 1024));
    await tester.tap(find.text('ทีมขาย').first);
    await _settle(tester);
    expect(_paneRoom(tester), '10');
    tester.view.physicalSize = const Size(400, 860);
    await _settle(tester);
    expect(find.byKey(const ValueKey('camp-split')), findsNothing);
    expect(_paneRoom(tester), '10', reason: 'room carried over as a page');
    await _end(tester);
  });

  testWidgets('bot message: bot name, emoji avatar and แอป tag — not the owner, and not merged with the owner', (tester) async {
    await _pump(tester, const Size(1366, 1024));
    await tester.tap(find.text('ทีมขาย').first);
    await _settle(tester);
    expect(find.text('CI Bot'), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-app-tag-302')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-app-avatar-302')), findsOneWidget);
    expect(find.text('🤖'), findsOneWidget);
    await _end(tester);
  });

  test('sender helpers', () {
    final bot = {'user_id': 1, 'first_name': 'สมชาย', 'app': {'name': 'CI Bot', 'hook_id': 7}};
    expect(chatSenderName(bot), 'CI Bot');
    expect(chatSenderKey(bot), 'app:7');
    expect(chatSenderKey({'user_id': 1}), '1');
    expect(chatSenderName({'user_id': 1, 'first_name': 'สมชาย'}), 'สมชาย');
  });

  testWidgets('bot avatar turns Slack :shortcodes: into the emoji', (tester) async {
    Future<void> show(String icon) => tester.pumpWidget(MaterialApp(home: ChatSenderAvatar(m: {'id': 1, 'app': {'name': 'Mon', 'icon_emoji': icon}})));
    await show(':rotating_light:');
    expect(find.text('🚨'), findsOneWidget);
    await show(':no_such_code:');
    expect(find.byIcon(NxI.robot), findsOneWidget);
    await show('🧪');
    expect(find.text('🧪'), findsOneWidget);
  });

  test('NxPaneHost is exported for embedded panes', () {
    expect(const NxPaneHost(child: SizedBox()), isA<Widget>());
  });
}
