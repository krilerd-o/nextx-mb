import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_recent_searches.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/camp/camp_activity_tab.dart';
import 'package:nextx_mobile/screens/camp/camp_dms.dart';
import 'package:nextx_mobile/screens/camp/camp_home_parts.dart';
import 'package:nextx_mobile/screens/camp/camp_hub.dart';
import 'package:nextx_mobile/screens/camp/camp_recent_rooms.dart';
import 'package:nextx_mobile/screens/camp/camp_shell.dart';
import 'package:nextx_mobile/screens/chat/chat_search_screen.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_back_handler.dart';
import 'package:nextx_mobile/widgets/nx_chrome.dart';
import 'package:nextx_mobile/widgets/nx_shell_bar_override.dart';

import 'support/fake_api.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, dynamic> _msg(int id, int user, String body, {Duration ago = const Duration(minutes: 5)}) => {'id': id, 'user_id': user, 'body': body, 'created_at': _ago(ago)};

/// Channels 10 (CRM-linked) and 11 (5 unread); DMs 20 (peer wrote last, 2 unread), 21 (I wrote last), 22 (group DM).
List<Map<String, dynamic>> _rooms() => [
  {'id': 10, 'name': 'ทีมขาย', 'room_type': 'channel', 'unread_count': 0, 'visit_score': 9, 'crm_related_module': 'account', 'crm_related_id': 77, 'crm_related_label': 'บริษัทเอ', 'last_message': _msg(100, 3, 'สวัสดี', ago: const Duration(minutes: 30))},
  {'id': 11, 'name': 'ประกาศ', 'room_type': 'channel', 'unread_count': 5, 'visit_score': 3, 'last_message': _msg(110, 3, 'ข่าวใหม่', ago: const Duration(minutes: 3))},
  {'id': 20, 'name': 'สมชาย', 'room_type': 'dm', 'peer': {'id': 2, 'name': 'สมชาย'}, 'unread_count': 2, 'last_message': _msg(200, 2, 'ช่วยดูใบเสนอราคาหน่อย', ago: const Duration(hours: 2))},
  {'id': 21, 'name': 'สมหญิง', 'room_type': 'dm', 'peer': {'id': 4, 'name': 'สมหญิง'}, 'unread_count': 0, 'last_message': _msg(210, 1, 'ขอบคุณครับ', ago: const Duration(hours: 1))},
  {'id': 22, 'name': 'สมชาย, สมหญิง', 'room_type': 'mpim', 'unread_count': 0, 'last_message': _msg(220, 4, 'ประชุมบ่ายนี้', ago: const Duration(days: 1))},
];

List<Map<String, dynamic>> _activity() => [
  {'type': 'mention', 'key': 'mention:11:111::', 'unread': true, 'at': _ago(const Duration(minutes: 2)), 'room': {'id': 11, 'name': 'ประกาศ', 'room_type': 'channel'}, 'message': {'id': 111, 'room_id': 11, 'user_id': 3, 'body': '@ฉัน ช่วยตอบลูกค้า', 'sender': {'name': 'วิชัย'}}},
  {'type': 'dm', 'key': 'dm:20:200::', 'unread': true, 'at': _ago(const Duration(hours: 2)), 'room': {'id': 20, 'name': 'สมชาย', 'room_type': 'dm'}, 'message': {'id': 200, 'room_id': 20, 'user_id': 2, 'body': 'ช่วยดูใบเสนอราคาหน่อย', 'sender': {'name': 'สมชาย'}}},
  {'type': 'reaction', 'key': 'reaction:10:100:3:👍', 'unread': false, 'emoji': '👍', 'at': _ago(const Duration(days: 3)), 'room': {'id': 10, 'name': 'ทีมขาย', 'room_type': 'channel'}, 'message': {'id': 100, 'room_id': 10, 'user_id': 1, 'body': 'ส่งงานแล้ว'}, 'actor': {'name': 'วิชัย'}},
];

Map<String, Object?> _replies() => {
  'GET /api/chat/rooms': _rooms(),
  'GET /api/chat/sidebar': {'sections': <Object>[]},
  'GET /api/chat/mentions': <Object>[],
  'GET /api/chat/my-threads': [
    {'room_id': 10, 'thread_root_id': 100, 'unread_count': 2},
    {'room_id': 11, 'thread_root_id': 110, 'unread_count': 0},
  ],
  'GET /api/chat/saved': {'list': [{'message_id': 1}, {'message_id': 2}, {'message_id': 3}]},
  'GET /api/comm-ai/settings': {'available': true},
  'GET /api/chat/rooms/10/cases': {'list': [{'id': 9, 'case_status': 'เปิดเคส'}, {'id': 8, 'case_status': 'ปิดเคส'}], 'related': <Object>[], 'hidden_count': 0},
  'GET /api/chat/badges': {'threads_unread': 1, 'activity_unread': 4},
  'GET /api/chat/activity': {'list': _activity(), 'last_seen_at': null},
  'POST /api/chat/activity/read': {'read': 1},
  'POST /api/chat/activity/seen': {'last_seen_at': _ago(Duration.zero)},
  'POST /api/chat/rooms/11/read': {'ok': true},
  'POST /api/chat/rooms/20/read': {'ok': true},
  'PATCH /api/chat/rooms/21/me': {'hidden': true},
  'POST /api/chat/stars/22': {'starred': true},
  'POST /api/chat/rooms/11/messages/111/reactions': {'ok': true},
  'POST /api/chat/rooms/11/messages': {'id': 999, 'room_id': 11},
  'GET /api/chat/files': {'list': [{'id': 5, 'room_id': 10, 'message_id': 100, 'file_name': 'quote.pdf', 'mime_type': 'application/pdf'}]},
  'GET /api/entity/account': {'list': [{'id': 77, 'account_name': 'บริษัทเอ จำกัด'}]},
  'GET /api/entity/contact': <Object>[],
  'GET /api/entity/case': <Object>[],
  'GET /api/users': <Object>[],
  'GET /api/chat/canvases': <Object>[],
};

Future<FakeNextxAdapter> _pump(WidgetTester tester, Widget child, {Map<String, Object?>? replies, Map<String, Object> prefs = const {}, Future<void> Function(AppConfig config)? setup}) async {
  SharedPreferences.setMockInitialValues(prefs);
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '1', businessId: '1'));
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3'}));
  final adapter = FakeNextxAdapter(replies ?? _replies());
  config.apiClient.debugSetHttpAdapter(adapter);
  if (setup != null) await tester.runAsync(() => setup(config));
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: MaterialApp(theme: AppTheme.light, home: child),
  ));
  await _settle(tester);
  return adapter;
}

Future<void> _settle(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Map _body(FakeNextxAdapter a, String method, String path) {
  final c = a.calls.lastWhere((c) => c.method == method && c.path == path);
  return (c.data is String ? jsonDecode(c.data as String) : c.data) as Map;
}

/// The app shell in miniature: the Camp tab, and its bar in place of the app bar.
class _Shell extends StatelessWidget {
  const _Shell();

  @override
  Widget build(BuildContext context) => NxShellTabScope(
    tabId: 'camp',
    child: Scaffold(
      body: const CampShellScreen(),
      bottomNavigationBar: ListenableBuilder(
        listenable: NxShellBarOverride.instance,
        builder: (context, _) {
          final own = NxShellBarOverride.instance.barFor('camp');
          return own == null ? const SizedBox(key: ValueKey('app-bar'), height: 60, child: Text('app bar')) : Builder(builder: own);
        },
      ),
    ),
  );
}

/// A hub with rooms and recorded actions (tabs used on their own).
CampHub _hub({List<String>? opened, List<String>? calls}) {
  final hub = CampHub()..rooms = _rooms();
  hub
    ..open = ((r, {String? focus}) async => opened?.add('${r['id']}${focus == null ? '' : '#$focus'}'))
    ..newDm = (() async => calls?.add('newDm'))
    ..compose = (() async => calls?.add('compose'))
    ..reload = (() => calls?.add('reload'));
  return hub;
}

void main() {
  setUp(() {
    NxChromeBus.reset();
    NxShellBarOverride.instance.resetForTest();
    ChatPresence.instance.debugReset();
  });

  group('floating bar', () {
    testWidgets('Camp bar replaces the app bar; แอป brings the app bar back; the tab brings Camp back', (tester) async {
      await _pump(tester, const _Shell());
      expect(find.byKey(const ValueKey('camp-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('app-bar')), findsNothing);
      for (final k in ['apps', 'home', 'dms', 'activity', 'search']) {
        expect(find.byKey(ValueKey('camp-bar-$k')), findsOneWidget, reason: k);
      }
      await tester.tap(find.byKey(const ValueKey('camp-bar-apps')));
      await _settle(tester, 3);
      expect(find.byKey(const ValueKey('app-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-bar')), findsNothing);
      // choosing แคมป์ in the app bar (app_shell onSelect → showTabBar)
      NxShellBarOverride.instance.showTabBar('camp');
      await _settle(tester, 3);
      expect(find.byKey(const ValueKey('camp-bar')), findsOneWidget);
    });

    testWidgets('tabs switch and keep state; back: sub-tab → หน้าหลัก → app bar', (tester) async {
      await _pump(tester, const _Shell());
      await tester.tap(find.byKey(const ValueKey('camp-bar-dms')));
      await _settle(tester);
      expect(find.byType(CampDmsScreen), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-bar-activity')));
      await _settle(tester);
      expect(find.byType(CampActivityTab), findsOneWidget);
      expect(find.byType(CampDmsScreen, skipOffstage: false), findsOneWidget, reason: 'built tabs stay (IndexedStack)');
      await tester.tap(find.byKey(const ValueKey('camp-bar-search')));
      await _settle(tester);
      expect(find.byType(ChatSearchScreen), findsOneWidget);
      // system back
      expect(NxShellBack.instance.handle('camp'), isTrue);
      await _settle(tester, 3);
      expect(find.byKey(const ValueKey('camp-tab-home')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-greeting')), findsOneWidget);
      expect(NxShellBack.instance.handle('camp'), isTrue, reason: 'home → app bar');
      await _settle(tester, 3);
      expect(find.byKey(const ValueKey('app-bar')), findsOneWidget);
      expect(NxShellBack.instance.handle('camp'), isFalse, reason: 'then the shell decides');
    });

    testWidgets('badges: DM unread on ข้อความ, server activity count on กิจกรรม, dot on หน้าหลัก', (tester) async {
      final a = await _pump(tester, const _Shell());
      expect(a.callKeys, contains('GET /api/chat/badges'));
      final dms = find.byKey(const ValueKey('camp-bar-dms'));
      expect(find.descendant(of: dms, matching: find.text('2')), findsOneWidget, reason: 'DM 20 has 2 unread');
      expect(find.descendant(of: find.byKey(const ValueKey('camp-bar-activity')), matching: find.text('4')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('camp-bar-home')), matching: find.byKey(const ValueKey('nx-tab-dot'))), findsOneWidget, reason: 'channel 11 unread');
    });
  });

  group('home', () {
    testWidgets('cards carry real counts; DMs are not on home; CRM chip with open cases', (tester) async {
      final a = await _pump(tester, const _Shell());
      expect(a.callKeys, containsAll(['GET /api/chat/my-threads', 'GET /api/chat/saved', 'GET /api/comm-ai/settings', 'GET /api/chat/rooms/10/cases']));
      expect(_q(a, 'GET', '/api/chat/saved')['state'], 'open');
      expect(find.descendant(of: find.byKey(const ValueKey('camp-short-threads')), matching: find.text('1 ใหม่')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('camp-short-saved')), matching: find.text('3 รายการ')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('camp-short-catchup')), matching: find.text('2 ห้องใหม่')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-room-11')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-room-20')), findsNothing, reason: 'DMs live on their tab');
      expect(find.byKey(const ValueKey('camp-ai-catchup')), findsOneWidget, reason: 'AI on + room 11 has 5 unread');
      final chip = find.byKey(const ValueKey('camp-room-crm-10'));
      expect(chip, findsOneWidget);
      expect(find.descendant(of: chip, matching: find.textContaining('1 เคส')), findsOneWidget, reason: 'one open, one closed');
    });

    testWidgets('unread toggle, fold, section page, workspace › read all', (tester) async {
      final a = await _pump(tester, const _Shell());
      await tester.tap(find.byKey(const ValueKey('camp-unread-toggle')));
      await _settle(tester, 4);
      expect(find.byKey(const ValueKey('camp-room-11')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-room-10')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('camp-unread-toggle')));
      await _settle(tester, 4);
      // fold channels: read rooms hide, unread stay
      await tester.tap(find.byKey(const ValueKey('camp-fold-channels')));
      await _settle(tester, 4);
      expect(find.byKey(const ValueKey('camp-room-10')), findsNothing);
      expect(find.byKey(const ValueKey('camp-room-11')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-fold-channels')));
      await _settle(tester, 4);
      // "ช่อง ›" opens the whole section
      await tester.tap(find.byKey(const ValueKey('camp-sec-channels')));
      await _settle(tester);
      expect(find.byKey(const ValueKey('camp-section-page-list')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const ValueKey('camp-section-page-list')))).pop();
      await _settle(tester);
      // workspace name ▾ › mark all read
      await tester.tap(find.text('แคมป์'));
      await _settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('camp-ws-read-all')));
      await _settle(tester);
      expect(_body(a, 'POST', '/api/chat/rooms/11/read')['message_id'], '110');
    });

    testWidgets('compose FAB opens the new-message menu', (tester) async {
      await _pump(tester, const _Shell());
      await tester.tap(find.byKey(const ValueKey('camp-compose')));
      await _settle(tester, 4);
      expect(find.byKey(const ValueKey('camp-new-dm')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-new-channel')), findsOneWidget);
    });
  });

  group('DMs tab', () {
    testWidgets('people strip, filters (unread / waiting / groups), pinned on top', (tester) async {
      final opened = <String>[];
      await _pump(tester, Scaffold(body: CampDmsScreen(hub: _hub(opened: opened))));
      expect(find.byKey(const ValueKey('camp-dms-person-20')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-dms-person-20')));
      await _settle(tester, 3);
      expect(opened, ['20']);
      await tester.ensureVisible(find.byKey(const ValueKey('camp-dms-filter-waiting')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('camp-dms-filter-waiting')));
      await _settle(tester, 3);
      expect(find.byKey(const ValueKey('camp-dm-tile-20')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-dm-tile-21')), findsNothing, reason: 'I wrote last');
      expect(find.byKey(const ValueKey('camp-dm-waiting-20')), findsOneWidget);
      expect(find.text('รอ 2 ชม.'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('camp-dms-filter-groups')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('camp-dms-filter-groups')));
      await _settle(tester, 3);
      expect(find.byKey(const ValueKey('camp-dm-tile-22')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-dm-tile-20')), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('camp-dms-filter-unread')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('camp-dms-filter-unread')));
      await _settle(tester, 3);
      // DM 20 was opened above, so it is read now
      expect(find.byKey(const ValueKey('camp-dm-tile-20')), findsNothing);
      expect(find.text('อ่านครบแล้ว'), findsOneWidget);
    });

    testWidgets('swipe right = read, swipe left = close (hidden), long-press star; FAB = new DM', (tester) async {
      final calls = <String>[];
      final a = await _pump(tester, Scaffold(body: CampDmsScreen(hub: _hub(calls: calls))));
      await tester.drag(find.byKey(const ValueKey('camp-dm-tile-20')), const Offset(500, 0));
      await _settle(tester);
      expect(_body(a, 'POST', '/api/chat/rooms/20/read')['message_id'], '200');
      expect(find.byKey(const ValueKey('camp-dm-unread-20')), findsNothing);
      await tester.drag(find.byKey(const ValueKey('camp-dm-tile-21')), const Offset(-500, 0));
      await _settle(tester);
      expect(_body(a, 'PATCH', '/api/chat/rooms/21/me'), {'hidden': true});
      expect(find.byKey(const ValueKey('camp-dm-tile-21')), findsNothing);
      await tester.longPress(find.byKey(const ValueKey('camp-dm-tile-22')));
      await _settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('camp-dm-menu-star')));
      await _settle(tester);
      expect(a.callKeys, contains('POST /api/chat/stars/22'));
      expect(find.text('ปักหมุด'), findsOneWidget, reason: 'starred DM is pinned on top');
      ScaffoldMessenger.of(tester.element(find.byType(CampDmsScreen))).clearSnackBars();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      await tester.tap(find.byKey(const ValueKey('camp-dms-new')));
      await _settle(tester, 2);
      expect(calls, contains('newDm'));
    });

    test('waiting label and view', () {
      final now = DateTime(2026, 12, 14, 12);
      expect(campWaitLabel(now.subtract(const Duration(minutes: 9)), now: now), 'รอ 9 นาที');
      expect(campWaitLabel(now.subtract(const Duration(days: 2)), now: now), 'รอ 2 วัน');
      final hidden = [..._rooms()]..[3] = {..._rooms()[3], 'hidden': true};
      expect([for (final r in campDmView([for (final r in hidden) if (CampHub.isDm(r)) r], CampDmFilter.all, '1')) r['id']], isNot(contains(21)));
    });
  });

  group('activity tab', () {
    testWidgets('asks for DMs too, groups by day, filters, unread badge from the list', (tester) async {
      final hub = _hub();
      final a = await _pump(tester, Scaffold(body: CampActivityTab(hub: hub)));
      final get = a.calls.lastWhere((c) => c.path == '/api/chat/activity');
      expect(get.queryParameters['include'], 'dm');
      expect(find.text('วันนี้'), findsOneWidget);
      expect(find.text('สัปดาห์นี้'), findsOneWidget);
      expect(hub.activityUnread, 1, reason: 'the DM item counts on the DM tab, not here');
      await tester.ensureVisible(find.byKey(const ValueKey('camp-act-filter-dm')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('camp-act-filter-dm')));
      await _settle(tester, 3);
      expect(find.byKey(const ValueKey('camp-act-dm:20:200::')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-act-mention:11:111::')), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('camp-act-filter-all')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('camp-act-filter-all')));
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('camp-act-unread')));
      await _settle(tester, 3);
      expect(find.byKey(const ValueKey('camp-act-reaction:10:100:3:👍')), findsNothing, reason: 'already read');
    });

    testWidgets('swipe right marks the item read; react and reply on the card; read all', (tester) async {
      final hub = _hub();
      final a = await _pump(tester, Scaffold(body: CampActivityTab(hub: hub)));
      const k = 'mention:11:111::';
      expect(find.byKey(const ValueKey('camp-act-dot-$k')), findsOneWidget);
      await tester.drag(find.byKey(const ValueKey('camp-act-$k')), const Offset(500, 0));
      await _settle(tester);
      expect(_body(a, 'POST', '/api/chat/activity/read'), {'keys': [k]});
      expect(find.byKey(const ValueKey('camp-act-dot-$k')), findsNothing);
      expect(hub.activityUnread, 0);
      await tester.tap(find.byKey(const ValueKey('camp-act-react-$k-👍')));
      await _settle(tester, 4);
      expect(_body(a, 'POST', '/api/chat/rooms/11/messages/111/reactions')['emoji'], '👍');
      await tester.tap(find.byKey(const ValueKey('camp-act-reply-$k')));
      await _settle(tester, 4);
      await tester.enterText(find.byKey(const ValueKey('camp-act-reply-field')), 'รับทราบครับ');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('camp-act-reply-send')));
      await _settle(tester);
      final sent = _body(a, 'POST', '/api/chat/rooms/11/messages');
      expect(sent['body'], 'รับทราบครับ');
      expect(sent['thread_root_id'], 111, reason: 'a channel message is answered in its thread');
      await tester.tap(find.byTooltip('อ่านทั้งหมด'));
      await _settle(tester);
      expect(a.callKeys, contains('POST /api/chat/activity/seen'));
    });

    testWidgets('long-press offers task / case / remind', (tester) async {
      await _pump(tester, Scaffold(body: CampActivityTab(hub: _hub())));
      await tester.longPress(find.byKey(const ValueKey('camp-act-mention:11:111::')));
      await _settle(tester, 4);
      expect(find.byKey(const ValueKey('camp-act-menu-task')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-act-menu-case')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-act-menu-remind')), findsOneWidget);
    });

    test('day groups', () {
      final now = DateTime(2026, 12, 14, 12);
      expect(campActivityDay('2026-12-14T08:00:00+07:00', now: now), 'วันนี้');
      expect(campActivityDay('2026-12-13T08:00:00+07:00', now: now), 'เมื่อวาน');
      expect(campActivityDay('2026-12-10T08:00:00+07:00', now: now), 'สัปดาห์นี้');
      expect(campActivityDay('2026-11-01T08:00:00+07:00', now: now), 'ก่อนหน้านี้');
    });
  });

  group('search tab', () {
    testWidgets('landing: recent searches (delete one), recent files, rooms opened lately', (tester) async {
      final opened = <String>[];
      var scope = '';
      final a = await _pump(
        tester,
        ChatSearchScreen(
          rooms: _rooms(),
          campLanding: true,
          autofocus: false,
          title: 'ค้นหา',
          loadRecentRooms: () async => CampRecentRooms.order(_rooms(), ['21', '10'], limit: 5),
          onOpenRoom: (_, r, f) => opened.add('${r['id']}${f == null ? '' : '#$f'}'),
        ),
        setup: (c) async {
          scope = c.businessScope;
          await ChatRecentSearches(scope).save(['ใบเสนอราคา', 'ประชุม']);
        },
      );
      expect(find.byKey(const ValueKey('chat-search-recent-0')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-search-recent-del-0')));
      await _settle(tester, 4);
      expect(find.text('ใบเสนอราคา'), findsNothing);
      final left = await tester.runAsync(() => ChatRecentSearches(scope).load());
      expect(left, ['ประชุม']);
      expect(a.callKeys, contains('GET /api/chat/files'));
      await tester.tap(find.byKey(const ValueKey('chat-search-file-5')));
      await _settle(tester, 3);
      expect(opened.last, '10#100');
      expect(find.byKey(const ValueKey('chat-search-recent-room-21')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-search-recent-room-21')));
      await _settle(tester, 3);
      expect(opened.last, '21');
    });

    testWidgets('typing also searches CRM (customers, contacts, cases)', (tester) async {
      final a = await _pump(tester, ChatSearchScreen(rooms: _rooms(), campLanding: true, autofocus: false, onOpenRoom: (_, _, _) {}));
      await tester.enterText(find.byType(TextField).first, 'บริษัท');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _settle(tester);
      final crm = a.calls.where((c) => c.path == '/api/entity/account').toList();
      expect(crm, isNotEmpty);
      expect(crm.last.queryParameters['q'], 'บริษัท');
      expect(find.byKey(const ValueKey('chat-search-crm-account-77')), findsOneWidget);
    });
  });

  test('recent rooms: newest first, then most used', () {
    expect(CampRecentRooms.push(['a', 'b', 'c'], 'b'), ['b', 'a', 'c']);
    final order = CampRecentRooms.order(_rooms(), ['20'], limit: 3);
    expect([for (final r in order) r['id']], [20, 10, 11]);
  });

  test('hub: DM unread and channel dot', () {
    final hub = CampHub()..rooms = _rooms();
    expect(hub.dmUnread, 2);
    expect(hub.channelUnread, isTrue);
    expect(campGreeting(DateTime(2026, 1, 1, 8)), 'สวัสดีตอนเช้า');
  });
}

Map<String, dynamic> _q(FakeNextxAdapter a, String method, String path) => a.calls.lastWhere((c) => c.method == method && c.path == path).queryParameters;
