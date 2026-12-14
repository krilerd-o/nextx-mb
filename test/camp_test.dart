import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/menu_access.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/core/navigation/route_access.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/shell_tabs.dart';
import 'package:nextx_mobile/screens/camp/camp_channel.dart';
import 'package:nextx_mobile/screens/camp/camp_home_screen.dart';
import 'package:nextx_mobile/screens/camp/camp_lists.dart';
import 'package:nextx_mobile/screens/camp/camp_sheets.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';
import 'support/chat_input.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, dynamic> _room(int id, String name, {String type = 'channel', int unread = 0, bool starred = false, String vis = 'public', int? peer, String? emoji}) => {
      'id': id,
      'name': name,
      'display_name': name,
      'room_type': type,
      'visibility': vis,
      'unread_count': unread,
      'starred': starred,
      'muted': false,
      'member_count': 4,
      'icon_emoji': ?emoji,
      if (peer != null) 'peer': {'id': peer, 'name': name},
      'my_last_read_message_id': 1,
      'last_message_at': _ago(Duration(minutes: id)),
      'last_message': {'id': id * 10, 'user_id': 9, 'body': 'x'},
    };

final _rooms = [
  _room(1, '[QA] ทั่วไป', starred: true),
  _room(2, '[QA] ทีมขาย', unread: 3),
  _room(3, '[QA] ความลับ', vis: 'private'),
  _room(4, '[QA] Alice', type: 'dm', peer: 21, unread: 1),
  _room(5, '[QA] Bob', type: 'dm', peer: 22),
];

Map<String, Object?> _replies() => {
      'GET /api/chat/rooms': _rooms,
      'GET /api/chat/mentions': [
        {'type': 'mention', 'message': {'id': 25, 'room_id': 2}},
      ],
      'GET /api/presence': {
        'presence': {
          '21': {'status': 'online', 'status_type': 'busy', 'status_message': 'ประชุม'},
        },
      },
      'GET /api/chat/my-threads': {
        'list': [
          {'room_id': 2, 'thread_root_id': 7, 'last_activity_at': _ago(const Duration(minutes: 5)), 'root_message': {'id': 7, 'room_id': 2, 'user_id': 21, 'first_name': '[QA] Alice', 'body': 'เธรดราคาลูกค้า', 'reply_count': 4}},
        ],
      },
      'GET /api/chat/channels/browse': {
        'list': [
          {'id': 8, 'name': '[QA] การตลาด', 'description': 'แคมเปญ', 'member_count': 12, 'visibility': 'public'},
        ],
      },
      'POST /api/chat/rooms/8/join': {'ok': true},
      'POST /api/chat/rooms': {'id': 30, 'name': 'qa-ทีมใหม่'},
      'PUT /api/presence': {'ok': true},
    };

/// Composer drafts are keyed by [AppConfig.businessScope]; `{scope}` in a
/// key is replaced with it.
Future<AppConfig> _pump(WidgetTester tester, Widget screen, FakeNextxAdapter adapter, {Map<String, String> drafts = const {}}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1', businessName: '[QA] บริษัททดสอบ'));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3'}));
  if (drafts.isNotEmpty) {
    final p = await SharedPreferences.getInstance();
    for (final e in drafts.entries) {
      await p.setString(e.key.replaceAll('{scope}', config.businessScope), e.value);
    }
  }
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: screen)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  return config;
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

  group('registration', () {
    test('menu key, tab, routes and deep links', () {
      expect(MenuAccess.camp, 'camp');
      expect(shellTabById('camp')?.anyMenu, [MenuAccess.camp]);
      expect(requiredMenusFor('/camp'), [MenuAccess.camp]);
      expect(requiredMenusFor('/camp/5'), [MenuAccess.camp, MenuAccess.chat]);
      expect(notificationDeepLink('/camp?room=5&mid=9'), '/camp/5?mid=9');
      expect(notificationDeepLink('/camp'), '/chat', reason: 'no room: Team Chat home (Camp home needs the Camp menu)');
      expect(notificationDeepLink('/community-chat?room=6'), '/chat/6');
    });
  });

  group('home', () {
    testWidgets('sections, private lock, unread + @ badges, collapse keeps unread', (tester) async {
      await _pump(tester, const CampHomeScreen(), FakeNextxAdapter(_replies()));
      expect(find.text('[QA] บริษัททดสอบ'), findsOneWidget);
      for (final id in [1, 2, 3, 4, 5]) {
        expect(find.byKey(ValueKey('camp-room-$id')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('camp-mention-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-unread-4')), findsOneWidget);
      // Starred first, then channels, then DMs.
      double y(int id) => tester.getTopLeft(find.byKey(ValueKey('camp-room-$id'))).dy;
      expect(y(1), lessThan(y(2)));
      expect(y(3), lessThan(y(4)));
      // DM shows the peer's status.
      expect(find.textContaining('ไม่ว่าง · ประชุม', findRichText: true), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('camp-sec-channels')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('camp-room-2')), findsOneWidget, reason: 'unread stays');
      expect(find.byKey(const ValueKey('camp-room-3')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('camp-view-unread')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('camp-room-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-room-4')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-room-5')), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('camp-view-mentions')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('camp-view-mentions')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('camp-room-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-room-4')), findsNothing);
    });

    testWidgets('threads shortcut lists my threads; drafts count from saved drafts', (tester) async {
      await _pump(tester, const CampHomeScreen(), FakeNextxAdapter(_replies()), drafts: {'chat_draft_{scope}_2': '[QA] ร่างข้อความ'});
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.descendant(of: find.byKey(const ValueKey('camp-short-drafts')), matching: find.text('1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-short-threads')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('camp-thread-7')), findsOneWidget);
      expect(find.text('เธรดราคาลูกค้า'), findsOneWidget);
    });

    testWidgets('browse channels → join', (tester) async {
      final a = FakeNextxAdapter({..._replies(), 'GET /api/chat/rooms/8/messages': {'list': []}, 'GET /api/chat/rooms/8/pins': {'list': []}, 'GET /api/chat/rooms/8/members': {'list': []}, 'GET /api/chat/rooms/8/bookmarks': {'list': []}});
      await _pump(tester, const CampBrowseChannelsScreen(), a);
      expect(find.byKey(const ValueKey('camp-browse-8')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-join-8')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(a.calls.where((c) => c.method == 'POST' && c.path == '/api/chat/rooms/8/join'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('create channel: slug name, private, emoji', (tester) async {
      final a = FakeNextxAdapter(_replies());
      await _pump(tester, Builder(builder: (ctx) => Scaffold(body: TextButton(onPressed: () => showCampCreateChannel(ctx), child: const Text('open')))), a);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('camp-new-name')), 'QA ทีมใหม่');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('camp-new-emoji-💼')));
      await tester.tap(find.text('ส่วนตัว'));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('camp-new-create')));
      await tester.tap(find.byKey(const ValueKey('camp-new-create')));
      await tester.pumpAndSettle();
      final body = _json(a, 'POST', '/api/chat/rooms');
      expect(body['name'], 'qa-ทีมใหม่');
      expect(body['visibility'], 'private');
      expect(body['room_type'], 'channel');
      expect(body['icon_emoji'], '💼');
    });

    testWidgets('status sheet saves message (+ default emoji) and keeps type', (tester) async {
      final a = FakeNextxAdapter(_replies());
      ChatPresence.instance.debugSet({'3': {'status': 'online', 'status_type': 'busy'}});
      await _pump(tester, Builder(builder: (ctx) => Scaffold(body: TextButton(onPressed: () => showCampStatusSheet(ctx), child: const Text('open')))), a);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('camp-status-msg')), '[QA] ประชุมลูกค้า');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('camp-status-save')));
      await tester.pumpAndSettle();
      final body = _json(a, 'PUT', '/api/presence');
      expect(body['status_type'], 'busy');
      expect(body['status_message'], '[QA] ประชุมลูกค้า');
      expect(body['status_emoji'], '💬');
      expect(ChatPresence.instance.label('3'), '💬 ไม่ว่าง · [QA] ประชุมลูกค้า');
    });
  });

  group('channel', () {
    Map<String, Object?> roomReplies() => {
          'GET /api/chat/rooms/2/messages': {'list': [], 'read_receipts': {}},
          'GET /api/chat/rooms/2/pins': {'list': []},
          'GET /api/chat/rooms/2/members': {'list': []},
          'POST /api/chat/rooms/2/read': {'ok': true},
          'GET /api/chat/rooms/2/bookmarks': {
            'list': [
              {'id': 1, 'title': '[QA] ราคากลาง', 'url': 'https://example.com/p'},
            ],
          },
          'POST /api/chat/rooms/2/bookmarks': {'id': 2},
          'GET /api/chat/rooms/2/canvases': {'list': []},
          'POST /api/chat/rooms/2/canvases': {
            'canvas': {'id': 7, 'title': '[QA] วาระ', 'html': '', 'version': 1, 'role': 'owner'},
          },
          'GET /api/chat/canvases/7': {
            'canvas': {'id': 7, 'title': '[QA] วาระ', 'html': '', 'version': 1, 'role': 'owner'},
          },
          'PATCH /api/chat/canvases/7': {
            'canvas': {'id': 7, 'title': '[QA] วาระ', 'html': '<h1>วาระ</h1>', 'version': 2, 'role': 'owner'},
          },
          'POST /api/chat/rooms/2/messages': {'id': 99, 'room_id': 2, 'user_id': 3, 'body': 'hi', 'created_at': _ago(Duration.zero)},
          'GET /api/chat/unfurl': {},
        };
    final room = {..._rooms[1], 'description': '[QA] คุยเรื่องยอดขาย', 'unread_count': 0};

    testWidgets('topic + tools strip; bookmark count; send is source_ui camp', (tester) async {
      final a = FakeNextxAdapter(roomReplies());
      await _pump(tester, CampChannelScreen(room: room), a);
      expect(find.byKey(const ValueKey('camp-topic')), findsOneWidget);
      for (final k in ['canvas', 'bookmarks', 'files', 'pins', 'summary', 'members']) {
        expect(find.byKey(ValueKey('camp-strip-$k')), findsOneWidget, reason: k);
      }
      expect(find.text('บุ๊กมาร์ก 1'), findsOneWidget);
      await enterChat(tester, 'hi');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_json(a, 'POST', '/api/chat/rooms/2/messages')['source_ui'], 'camp');
    });

    testWidgets('bookmarks sheet adds a link', (tester) async {
      final a = FakeNextxAdapter(roomReplies());
      await _pump(tester, CampChannelScreen(room: room), a);
      await tester.tap(find.byKey(const ValueKey('camp-strip-bookmarks')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('camp-bm-1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-bm-add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('camp-bm-url')), 'example.com/qa');
      await tester.enterText(find.byKey(const ValueKey('camp-bm-title')), '[QA] เอกสาร');
      await tester.tap(find.byKey(const ValueKey('camp-bm-save')));
      await tester.pumpAndSettle();
      final body = _json(a, 'POST', '/api/chat/rooms/2/bookmarks');
      expect(body['url'], 'https://example.com/qa');
      expect(body['title'], '[QA] เอกสาร');
      expect(find.text('[QA] เอกสาร'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('canvas: empty → create → write → save', (tester) async {
      final a = FakeNextxAdapter(roomReplies());
      await _pump(tester, CampCanvasScreen(room: room), a);
      expect(find.text('ยังไม่มี Canvas ของช่องนี้'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('camp-canvas-new')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('camp-canvas-new-title')), '[QA] วาระ');
      await tester.tap(find.byKey(const ValueKey('camp-canvas-new-create')));
      await tester.pumpAndSettle();
      expect(_json(a, 'POST', '/api/chat/rooms/2/canvases')['title'], '[QA] วาระ');
      await tester.enterText(find.byKey(const ValueKey('camp-canvas-body')), '# วาระ\n- [QA] ยอดขาย\n- [ ] ส่งรายงาน');
      await tester.tap(find.byKey(const ValueKey('camp-canvas-save')));
      await tester.pumpAndSettle();
      final body = _json(a, 'PATCH', '/api/chat/canvases/7');
      expect(body['html'], contains('<h1>วาระ</h1>'));
      expect(body['html'], contains('data-type="taskList"'));
      expect(body['base_version'], 1);
      expect(find.byKey(const ValueKey('camp-canvas-body')), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('canvas: viewer reads and can request edit', (tester) async {
      final a = FakeNextxAdapter({
        'GET /api/chat/canvases/8': {
          'canvas': {'id': 8, 'title': '[QA] คู่มือ', 'html': '<h2>ขั้นตอน</h2><p>อ่าน <strong>ก่อน</strong></p>', 'version': 3, 'role': 'viewer'},
        },
        'POST /api/chat/canvases/8/request-edit': {'sent': true},
      });
      await _pump(tester, const CampCanvasPageScreen(canvasId: '8'), a);
      await tester.pumpAndSettle();
      expect(find.text('ขั้นตอน'), findsOneWidget);
      expect(find.byKey(const ValueKey('camp-canvas-edit')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('camp-canvas-request-edit')));
      await tester.pumpAndSettle();
      expect(a.callKeys.contains('POST /api/chat/canvases/8/request-edit'), isTrue);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  testWidgets('drafts list reads composer drafts of this business', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, CampDraftsScreen(rooms: _rooms), a, drafts: {'chat_draft_{scope}_2': '[QA] ร่าง A', 'chat_draft_{scope}_4_t7': '[QA] ร่างในเธรด', 'chat_draft_other|b9_2': 'other business'});
    await tester.pumpAndSettle();
    expect(find.text('[QA] ร่าง A'), findsOneWidget);
    expect(find.text('[QA] ร่างในเธรด'), findsOneWidget);
    expect(find.text('other business'), findsNothing);
  });
}
