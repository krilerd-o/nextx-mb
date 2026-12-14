import 'dart:convert';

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
import 'package:nextx_mobile/screens/camp/camp_canvas.dart';
import 'package:nextx_mobile/screens/camp/camp_canvas_tools.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';

Future<void> _pump(WidgetTester tester, Widget home, FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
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

Map _json(FakeNextxAdapter a, String method, String path) {
  final c = a.calls.lastWhere((c) => c.method == method && c.path == path);
  return (c.data is String ? jsonDecode(c.data as String) : c.data) as Map;
}


String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, dynamic> _canvas({String role = 'owner', bool pinned = false, String? archived, Map<String, dynamic>? share}) => {
      'id': 7,
      'room_id': 2,
      'title': 'บันทึกประชุม',
      'icon': '📝',
      'html': '<h2>วาระ</h2><p>สอง</p>',
      'version': 3,
      'pinned': pinned,
      'archived_at': archived,
      'role': role,
      'updated_at': _ago(const Duration(minutes: 5)),
      'share': share ?? {'mode': 'room', 'default_role': 'editor', 'users': [], 'roles': [], 'link_enabled': false, 'link_role': 'viewer'},
    };

Map<String, Object?> _replies({String role = 'owner'}) => {
      'GET /api/chat/canvases': {
        'list': [
          {..._canvas(pinned: true), 'excerpt': 'วาระ\nสอง'},
          {'id': 8, 'room_id': null, 'title': 'โน้ตส่วนตัว', 'icon': '📄', 'role': 'owner', 'updated_at': _ago(const Duration(hours: 2))},
          {'id': 9, 'room_id': 5, 'title': 'คู่มือทีม', 'role': 'viewer', 'updated_at': _ago(const Duration(minutes: 30))},
        ],
      },
      'POST /api/chat/canvases': {'canvas': {'id': 10, 'room_id': null, 'title': 'ใหม่', 'html': '<p></p>', 'version': 1, 'role': 'owner'}},
      'GET /api/chat/canvases/10': {'canvas': {'id': 10, 'room_id': null, 'title': 'ใหม่', 'html': '<p></p>', 'version': 1, 'role': 'owner'}},
      'GET /api/chat/canvases/7': {'canvas': _canvas(role: role)},
      'POST /api/chat/canvases/7/pin': {'canvas': _canvas(pinned: true)},
      'POST /api/chat/canvases/7/archive': {'canvas': _canvas(archived: '2026-12-14T00:00:00Z')},
      'POST /api/chat/canvases/7/unarchive': {'canvas': _canvas()},
      'POST /api/chat/canvases/7/duplicate': {'canvas': {'id': 11, 'room_id': 2, 'title': 'บันทึกประชุม (สำเนา)', 'html': '<p>x</p>', 'version': 1, 'role': 'owner'}},
      'GET /api/chat/canvases/11': {'canvas': {'id': 11, 'room_id': 2, 'title': 'บันทึกประชุม (สำเนา)', 'html': '<p>x</p>', 'version': 1, 'role': 'owner'}},
      'GET /api/chat/canvases/7/versions': {
        'list': [
          {'id': 'v3', 'version': 3, 'by': 3, 'by_name': 'Me', 'at': _ago(const Duration(minutes: 5))},
          {'id': 'v2', 'version': 2, 'by': 3, 'by_name': 'Me', 'at': _ago(const Duration(hours: 1)), 'note': 'before_restore'},
          {'id': 'v1', 'version': 1, 'by': 3, 'by_name': 'Me', 'at': _ago(const Duration(hours: 3)), 'note': 'created'},
        ],
      },
      'GET /api/chat/canvases/7/versions/v1': {'version': {'id': 'v1', 'version': 1, 'title': 'บันทึกประชุม', 'html': '<h2>วาระ</h2><p>หนึ่ง</p>'}},
      'POST /api/chat/canvases/7/versions/v1/restore': {'canvas': {..._canvas(), 'html': '<h2>วาระ</h2><p>หนึ่ง</p>', 'version': 4}},
      'PUT /api/chat/canvases/7/share': {
        'canvas': _canvas(share: {'mode': 'business', 'default_role': 'viewer', 'users': [{'user_id': 22, 'role': 'editor'}], 'roles': [], 'link_enabled': true, 'link_role': 'viewer', 'link_token': 'tok123'}),
      },
      'GET /api/users': [
        {'id': 3, 'first_name': 'Me'},
        {'id': 22, 'first_name': 'Bob', 'email': 'bob@x.co'},
      ],
      'GET /api/roles': [
        {'id': 4, 'name': 'ฝ่ายขาย'},
      ],
    };

Future<void> _menu(WidgetTester tester, String item) async {
  await tester.tap(find.byKey(const ValueKey('camp-canvas-more')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('camp-canvas-menu-$item')));
  await _settle(tester);
}

void main() {
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  test('links and subtitles', () {
    expect(campCanvasLinkUrl('https://a.co/', 'x y'), 'https://a.co/camp?view=canvases&canvas_link=x%20y&m=1');
    expect(campCanvasInternalLink('https://a.co', 7), 'https://a.co/camp?view=canvases&canvas=7&m=1');
    final now = {'updated_at': DateTime.now().toUtc().toIso8601String(), 'role': 'viewer'};
    expect(campCanvasSubtitle({...now, 'room_id': 2}, allRooms: true, roomNames: {'2': '# ทีมขาย'}), '# ทีมขาย · เมื่อสักครู่ · ดูได้');
    expect(campCanvasSubtitle({...now, 'room_id': null, 'role': 'owner'}, allRooms: true), 'เดี่ยว · เมื่อสักครู่');
  });

  testWidgets('all canvases: rooms, standalone, search, archived, new standalone', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, const CampCanvasScreen(roomNames: {'2': '# ทีมขาย'}), a);
    expect(find.text('Canvas ทั้งหมด'), findsOneWidget);
    expect(find.textContaining('# ทีมขาย · 5 นาทีที่แล้ว'), findsOneWidget);
    expect(find.textContaining('เดี่ยว · 2 ชม.ที่แล้ว'), findsOneWidget);
    expect(find.textContaining('ดูได้'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('camp-canvas-search')), 'คู่มือ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    expect(a.calls.last.queryParameters['q'], 'คู่มือ');
    await tester.tap(find.byKey(const ValueKey('camp-canvas-archived')));
    await _settle(tester);
    expect(a.calls.lastWhere((c) => c.path == '/api/chat/canvases').queryParameters['archived'], '1');
    expect(find.byKey(const ValueKey('camp-canvas-new')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('camp-canvas-archived')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('camp-canvas-new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('camp-canvas-new-title')), 'ใหม่');
    await tester.tap(find.byKey(const ValueKey('camp-canvas-new-create')));
    await _settle(tester);
    expect(_json(a, 'POST', '/api/chat/canvases')['title'], 'ใหม่');
  });

  testWidgets('owner menu: pin, duplicate, archive then unarchive', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, const CampCanvasPageScreen(canvasId: '7'), a);
    expect(find.byKey(const ValueKey('camp-canvas-share')), findsOneWidget);
    await _menu(tester, 'pin');
    expect(_json(a, 'POST', '/api/chat/canvases/7/pin')['pinned'], true);
    expect(find.text('ปักหมุดแล้ว'), findsOneWidget);
    await _menu(tester, 'archive');
    expect(a.calls.any((c) => c.path == '/api/chat/canvases/7/archive'), isTrue);
    expect(find.text('Canvas นี้อยู่ในที่เก็บถาวร'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('camp-canvas-unarchive')));
    await _settle(tester);
    expect(a.calls.any((c) => c.path == '/api/chat/canvases/7/unarchive'), isTrue);
    await _menu(tester, 'duplicate');
    await _settle(tester);
    expect(find.text('บันทึกประชุม (สำเนา)'), findsWidgets);
    await _settle(tester, 60);
  });

  testWidgets('viewer: no share, no pin, no archive', (tester) async {
    final a = FakeNextxAdapter(_replies(role: 'viewer'));
    await _pump(tester, const CampCanvasPageScreen(canvasId: '7'), a);
    expect(find.byKey(const ValueKey('camp-canvas-share')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('camp-canvas-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('camp-canvas-menu-history')), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-canvas-menu-duplicate')), findsOneWidget);
    expect(find.byKey(const ValueKey('camp-canvas-menu-pin')), findsNothing);
    expect(find.byKey(const ValueKey('camp-canvas-menu-archive')), findsNothing);
  });

  testWidgets('history: read an old version and restore it', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, const CampCanvasPageScreen(canvasId: '7'), a);
    await _menu(tester, 'history');
    expect(find.byKey(const ValueKey('canvas-version-v3')), findsOneWidget);
    expect(find.textContaining('ฉบับปัจจุบัน'), findsOneWidget);
    expect(find.textContaining('สร้าง'), findsWidgets);
    expect(find.textContaining('ก่อนย้อนกลับ'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('canvas-version-v1')));
    await _settle(tester);
    expect(find.text('หนึ่ง'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('canvas-restore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('canvas-restore-confirm')));
    await _settle(tester, 15);
    expect(a.calls.any((c) => c.method == 'POST' && c.path == '/api/chat/canvases/7/versions/v1/restore'), isTrue);
    expect(find.byKey(const ValueKey('canvas-versions')), findsNothing);
    await _settle(tester, 60);
  });

  testWidgets('share: whole business can view, add a person and a role, turn on the link', (tester) async {
    final a = FakeNextxAdapter(_replies());
    await _pump(tester, const CampCanvasPageScreen(canvasId: '7'), a);
    await tester.tap(find.byKey(const ValueKey('camp-canvas-share')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('canvas-share-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ทุกคนในธุรกิจ').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('canvas-share-default')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ดูได้').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('canvas-share-add-person')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('canvas-share-pick-22')));
    await tester.pumpAndSettle();
    expect(find.text('Bob'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('canvas-share-add-role')));
    await tester.tap(find.byKey(const ValueKey('canvas-share-add-role')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ฝ่ายขาย').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('canvas-share-link')));
    await tester.tap(find.byKey(const ValueKey('canvas-share-link')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('canvas-share-save')));
    await tester.tap(find.byKey(const ValueKey('canvas-share-save')));
    await _settle(tester);
    final body = _json(a, 'PUT', '/api/chat/canvases/7/share');
    expect(body['mode'], 'business');
    expect(body['default_role'], 'viewer');
    expect(body['users'], [{'user_id': 22, 'role': 'editor'}]);
    expect(body['roles'], [{'role_id': 4, 'role': 'viewer'}]);
    expect(body['link_enabled'], true);
    expect(body['rotate_link'], false);
    expect(find.byKey(const ValueKey('canvas-share')), findsNothing);
    await _settle(tester, 60);
  });
}
