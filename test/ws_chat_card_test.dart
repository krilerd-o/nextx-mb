import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/workspace_chat.dart';
import 'package:nextx_mobile/screens/chat/room/chat_message_bubble.dart';
import 'package:nextx_mobile/screens/chat/room/chat_rich.dart';
import 'package:nextx_mobile/screens/chat/room/chat_ws_card.dart';
import 'package:nextx_mobile/services/realtime_service.dart';

import 'support/fake_api.dart';

Map<String, dynamic> _item(String key, {String title = 'Kickoff meeting', int status = 1, String? due}) => {
      'key': key,
      'id': 1087,
      'kind': 'task',
      'type': 'task',
      'title': title,
      'board': {'id': 18, 'code': 'XYZCRM', 'name': 'XYZ CRM'},
      'status': {'id': status, 'name': 'todo', 'label_th': status == 1 ? 'รอทำ' : 'เสร็จแล้ว', 'color': '#2563eb', 'is_done': status != 1},
      'priority': 'medium',
      'assignee': {'id': 1, 'name': 'Admin System', 'image': null},
      'due_date': due ?? '2026-12-20',
      'epic': {'id': 1009, 'key': 'XYZCRM-1', 'title': 'Delivery'},
      'time_spent_minutes': 30,
      'estimate_minutes': 120,
      'labels': <String>[],
      'version': 4,
    };

void main() {
  group('Code & Link', () {
    test('share text matches the web, 50 items per message, note first', () {
      final items = [for (var i = 1; i <= 51; i++) WsShareItem(key: 'ABC-$i', title: 'Task $i', url: 'https://app.test/workspace/ABC-$i')];
      expect(wsCodeLinkText(items.first), 'ABC-1\n[ABC]: Task 1\nhttps://app.test/workspace/ABC-1');
      final bodies = wsShareBodies(items, note: 'ฝากดูครับ');
      expect(bodies, hasLength(2));
      expect(bodies.first.startsWith('ฝากดูครับ\n\nABC-1\n'), isTrue);
      final parts = parseChatRich(bodies.first, appHost: 'app.test');
      expect(parts.workspace, hasLength(50));
      expect(parts.workspace.first.key, 'ABC-1');
      expect(parts.text, 'ฝากดูครับ');
      expect(parseChatRich(bodies.last, appHost: 'app.test').workspace.single.key, 'ABC-51');
    });

    test('other hosts stay plain links; nested/all-space paths work', () {
      expect(parseChatRich('https://evil.test/workspace/ABC-1', appHost: 'app.test').workspace, isEmpty);
      final p = parseChatRich('ดู https://app.test/workspace/ABC/abc-7 และ https://app.test/workspace/all-space/XY-2?x=1', appHost: 'app.test');
      expect(p.workspace.map((w) => w.key), ['ABC-7', 'XY-2']);
      expect(p.link, isNull, reason: 'no OG card for workspace links');
    });

    test('board room first', () {
      final rooms = [
        {'id': 1, 'name': 'general'},
        {'id': 2, 'name': 'xyzcrm', 'linked_board_code': 'XYZCRM'},
      ];
      expect(wsSortRoomsForItems(rooms, const [WsShareItem(key: 'XYZCRM-2', title: '', url: '')]).map((r) => r['id']), [2, 1]);
    });
  });

  group('card helpers', () {
    test('edit body carries version + base, skips no-ops', () {
      final it = _item('XYZCRM-2');
      expect(wsEditBody(it, 'status', 3), {'status_id': 3, 'version': 4, 'base': {'status_id': 1}});
      expect(wsEditBody(it, 'status', '1'), isNull);
      expect(wsEditBody(it, 'due', '2026-12-19'), {'due_date': '2026-12-19', 'version': 4, 'base': {'due_date': '2026-12-20'}});
      expect(wsEditBody(it, 'assignee', null), {'assignee_id': null, 'version': 4, 'base': {'assignee_id': 1}});
      expect(wsEpicWorklogBody({'time_spent_minutes': 60, 'version': 2}, 30, ' x '), {
        'time_spent_minutes': 90, 'worklog_time_spent': '30m', 'work_description': 'x', 'version': 2,
      });
    });

    test('due tone, minutes, dates', () {
      expect(wsDueTone('2026-12-10', '2026-12-11'), 'overdue');
      expect(wsDueTone('2026-12-12', '2026-12-11'), 'soon');
      expect(wsDueTone('2026-12-30', '2026-12-11'), 'ok');
      expect(wsDueTone('2026-12-10', '2026-12-11', done: true), '');
      expect(wsFmtMinutes(95), '1 ชม. 35 นาที');
      expect(wsFmtYmd('2026-12-20'), '20 ธ.ค. 26');
    });
  });

  group('store', () {
    test('batches keys within the delay into one call; cache + put notify', () async {
      final calls = <List<String>>[];
      final s = WsItemStore(
        fetcher: (keys) async {
          calls.add(keys);
          return {
            'items': [for (final k in keys) if (k != 'NOPE-1') _item(k)],
            'statuses': {'18': [{'id': 1, 'name': 'todo'}, {'id': 2, 'name': 'done'}]},
          };
        },
        delay: const Duration(milliseconds: 5),
      );
      final r = await Future.wait([s.load('xyzcrm-2'), s.load('XYZCRM-3'), s.load('NOPE-1')]);
      expect(calls, hasLength(1));
      expect(calls.single, ['XYZCRM-2', 'XYZCRM-3', 'NOPE-1']);
      expect(r[2]['error'], 'not_found');
      expect(s.statusesOf(18), hasLength(2));
      await s.load('XYZCRM-2');
      expect(calls, hasLength(1), reason: 'fresh cache');
      var hits = 0;
      final off = s.subscribe('XYZCRM-2', () => hits++);
      s.put('XYZCRM-2', {'priority': 'high'});
      expect(hits, 1);
      expect(s.peek('XYZCRM-2')!['priority'], 'high');
      off();
    });

    test('more than 50 keys go in chunks of 50', () async {
      final sizes = <int>[];
      final s = WsItemStore(fetcher: (keys) async {
        sizes.add(keys.length);
        return {'items': const []};
      }, delay: const Duration(milliseconds: 1));
      await Future.wait([for (var i = 1; i <= 120; i++) s.load('A-$i')]);
      expect(sizes, [50, 50, 20]);
    });

    test('live board event refetches only shown items, marks others stale', () async {
      final calls = <List<String>>[];
      final s = WsItemStore(fetcher: (keys) async {
        calls.add(keys);
        return {'items': [for (final k in keys) {..._item(k), 'id': k == 'XYZCRM-3' ? 1088 : 1090}]};
      }, delay: const Duration(milliseconds: 1));
      await Future.wait([s.load('XYZCRM-3'), s.load('XYZCRM-5')]);
      expect(calls, hasLength(1));
      final off = s.subscribe('XYZCRM-3', () {});
      // other board / other kind / unrelated event → nothing
      expect(wsApplyLiveEvent(s, const RealtimeEvent('workspace:item_updated', {'boardId': 99, 'itemType': 'task', 'itemId': 1088})), isEmpty);
      expect(wsApplyLiveEvent(s, const RealtimeEvent('workspace:item_updated', {'boardId': 18, 'itemType': 'epic', 'itemId': 1088})), isEmpty);
      expect(wsApplyLiveEvent(s, const RealtimeEvent('chat:new_message', {'boardId': 18, 'itemId': 1088})), isEmpty);
      expect(wsApplyLiveEvent(s, const RealtimeEvent('workspace:item_updated', {'boardId': 18, 'itemType': 'task', 'itemId': 1088})), ['XYZCRM-3']);
      // not shown → stale only, no fetch
      expect(wsApplyLiveEvent(s, const RealtimeEvent('workspace:worklog_added', {'boardId': 18, 'itemType': 'task', 'itemId': 1090})), isEmpty);
      expect(s.isFresh('XYZCRM-5'), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(calls, hasLength(2));
      expect(calls.last, ['XYZCRM-3']);
      off();
    });
  });

  group('bubble', () {
    Future<(AppConfig, FakeNextxAdapter)> pump(WidgetTester tester, String body, Map<String, Object?> replies, {bool dark = false}) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      resetWsChatStore();
      final config = AppConfig();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
      final adapter = FakeNextxAdapter(replies);
      config.apiClient.debugSetHttpAdapter(adapter);
      final host = Uri.parse(config.apiBaseUrl).host;
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: config,
        child: MaterialApp(
          theme: dark ? AppTheme.dark : AppTheme.light,
          home: Scaffold(
            body: ListView(children: [
              ChatMessageBubble(
                message: {'id': 1, 'user_id': 7, 'sender_name': 'Owner', 'body': body.replaceAll('HOST', host), 'created_at': DateTime.now().toUtc().toIso8601String()},
                me: '3',
                showName: true,
                showAvatar: true,
                onLongPress: () {},
              ),
            ]),
          ),
        ),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 80));
      }
      return (config, adapter);
    }

    testWidgets('Code & Link message shows a compact item card with one resolve call', (tester) async {
      final (_, adapter) = await pump(tester, 'ฝากดูครับ\n\nXYZCRM-2\n[XYZCRM]: Kickoff meeting\nhttps://HOST/workspace/XYZCRM-2\n\nXYZCRM-9\n[XYZCRM]: Hidden\nhttps://HOST/workspace/XYZCRM-9', {
        'GET /api/workspace/items/resolve': {
          'items': [_item('XYZCRM-2'), {'key': 'XYZCRM-9', 'error': 'not_found'}],
          'statuses': {'18': [{'id': 1, 'name': 'todo', 'label_th': 'รอทำ'}, {'id': 2, 'name': 'done', 'label_th': 'เสร็จแล้ว', 'is_done': true}]},
        },
      });
      expect(find.byKey(const ValueKey('ws-item-card-XYZCRM-2')), findsOneWidget);
      expect(find.text('รอทำ'), findsOneWidget);
      expect(find.text('Admin System'), findsOneWidget);
      expect(find.text('20 ธ.ค. 26'), findsOneWidget);
      expect(find.textContaining('XYZCRM-1 · Delivery'), findsOneWidget);
      expect(find.text('ไม่สามารถเข้าถึงงานนี้'), findsOneWidget);
      expect(find.text('ฝากดูครับ'), findsOneWidget);
      expect(find.textContaining('[XYZCRM]:'), findsNothing);
      expect(adapter.callKeys.where((k) => k == 'GET /api/workspace/items/resolve'), hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('change status from the card sends PUT with version and base', (tester) async {
      final (_, adapter) = await pump(tester, 'https://HOST/workspace/XYZCRM-2', {
        'GET /api/workspace/items/resolve': {
          'items': [_item('XYZCRM-2')],
          'statuses': {'18': [{'id': 1, 'name': 'todo', 'label_th': 'รอทำ'}, {'id': 2, 'name': 'done', 'label_th': 'เสร็จแล้ว', 'is_done': true}]},
        },
        'PUT /api/boards/18/tasks/1087': {'id': 1087, 'status_id': 2, 'version': 5},
      });
      await tester.tap(find.byKey(const ValueKey('ws-chip-status')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ws-status-2')));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 80));
      }
      final put = adapter.calls.firstWhere((c) => c.method.toUpperCase() == 'PUT');
      expect(put.path, '/api/boards/18/tasks/1087');
      expect(put.data, containsPair('status_id', 2));
      expect(put.data, containsPair('version', 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('dark theme renders without overflow', (tester) async {
      await pump(tester, 'https://HOST/workspace/XYZCRM-2', {
        'GET /api/workspace/items/resolve': {'items': [_item('XYZCRM-2', title: 'A very long task title that needs to wrap across two lines on a phone screen', due: '2026-01-01')], 'statuses': {}},
      }, dark: true);
      expect(find.byKey(const ValueKey('ws-item-card-XYZCRM-2')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
