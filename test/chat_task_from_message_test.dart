import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/task_from_message.dart';
import 'package:nextx_mobile/screens/chat/room/chat_task_sheet.dart';

import 'support/fake_api.dart';

void main() {
  group('task from message (same as web taskFromMessage.js)', () {
    test('title = first line without markdown, max 120, file fallback', () {
      expect(taskTitleFromMessage({'body': '\n## **ลูกค้าขอ** ใบเสนอราคา\nรายละเอียดต่อ'}), 'ลูกค้าขอ ใบเสนอราคา');
      expect(taskTitleFromMessage({'body': '<p>1) โทรหา <b>คุณเอ</b></p>'}), 'โทรหา คุณเอ');
      final long = taskTitleFromMessage({'body': 'ก' * 200});
      expect(long.length, 120);
      expect(long.endsWith('…'), isTrue);
      expect(taskTitleFromMessage({'body': '', 'attachments': [{'file_name': 'spec.pdf'}]}), 'ไฟล์ spec.pdf');
      expect(taskTitleFromMessage({'body': ''}), 'งานจากแชท');
    });

    test('mentions become @name', () {
      expect(taskMessageText('ฝาก @[7:Somchai Dee] ดู <@8|Ann> ด้วย'), 'ฝาก @Somchai Dee ดู @Ann ด้วย');
    });

    test('description quotes the full message, files and source, escaped', () {
      final html = taskDescriptionFromMessage(
        msg: {
          'body': 'บรรทัด 1\nบรรทัด 2\n\nย่อหน้า 2 a<b',
          'attachments': [
            {'file_name': 'a.pdf', 'url': 'https://x.test/a.pdf'},
            {'name': 'b.png'},
          ],
        },
        sender: 'Owner',
        roomName: 'xyzcrm',
        link: 'https://app.test/camp?room=6&mid=9',
        atText: '11/12/2569 10:05',
      );
      expect(html, startsWith('<blockquote><p>บรรทัด 1<br>บรรทัด 2</p><p>ย่อหน้า 2 a&lt;b</p></blockquote>'));
      expect(html, contains('<li><a href="https://x.test/a.pdf">a.pdf</a></li><li>b.png</li>'));
      expect(html, endsWith('<p>จากแชท: #xyzcrm · Owner · 11/12/2569 10:05 — <a href="https://app.test/camp?room=6&amp;mid=9">เปิดข้อความ</a></p>'));
    });

    test('reply and default board', () {
      expect(taskCreatedReply(url: 'https://app.test/workspace/ABC-3'), '📝 สร้างงานจากข้อความนี้แล้ว\nhttps://app.test/workspace/ABC-3');
      final boards = [
        {'id': 1},
        {'id': 2},
        {'id': 3},
      ];
      expect(taskDefaultBoardId(boards, linkedBoardId: '3', lastUsedId: '2'), '3');
      expect(taskDefaultBoardId(boards, linkedBoardId: '99', lastUsedId: '2'), '2');
      expect(taskDefaultBoardId(boards), '1');
      expect(taskDefaultBoardId(const []), isNull);
    });
  });

  testWidgets('sheet: linked board preselected, creates the task and replies in the thread', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final config = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
    final adapter = FakeNextxAdapter({
      'GET /api/boards': [
        {'id': 5, 'name': 'Sales', 'code': 'SAL'},
        {'id': 18, 'name': 'XYZ CRM', 'code': 'XYZCRM'},
      ],
      'POST /api/boards/18/tasks': {'id': 1100, 'item_no': 9, 'title': 'ลูกค้าขอใบเสนอราคา', 'board_code': 'XYZCRM'},
      'POST /api/chat/rooms/6/messages': {'id': 80},
    });
    config.apiClient.debugSetHttpAdapter(adapter);
    ChatTaskCreated? result;
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: config,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async {
                result = await showChatCreateTaskSheet(
                  ctx,
                  room: {'id': 6, 'name': 'xyzcrm', 'linked_board_id': 18},
                  message: {'id': 42, 'body': 'ลูกค้าขอใบเสนอราคา\nภายในศุกร์นี้', 'sender_name': 'Owner', 'created_at': '2026-12-11T03:05:00Z'},
                  messageLink: 'https://app.test/camp?room=6&mid=42',
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const ValueKey('chat-task-sheet')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('chat-task-board')), matching: find.text('XYZ CRM')), findsOneWidget);
    expect(find.text('ลูกค้าขอใบเสนอราคา'), findsOneWidget, reason: 'title field = first line');
    expect(find.textContaining('ภายในศุกร์นี้'), findsOneWidget, reason: 'preview shows the full message');

    await tester.tap(find.byKey(const ValueKey('chat-task-create')));
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    final post = adapter.calls.firstWhere((c) => c.path == '/api/boards/18/tasks');
    final data = post.data is String ? jsonDecode(post.data as String) : post.data as Map;
    expect(data['title'], 'ลูกค้าขอใบเสนอราคา');
    expect(data['type'], 'task');
    expect('${data['description']}', contains('<p>ลูกค้าขอใบเสนอราคา<br>ภายในศุกร์นี้</p>'));
    expect('${data['description']}', contains('#xyzcrm · Owner · 11/12/2569 10:05'));
    final reply = adapter.calls.firstWhere((c) => c.path == '/api/chat/rooms/6/messages');
    final rd = reply.data is String ? jsonDecode(reply.data as String) : reply.data as Map;
    expect(rd['thread_root_id'], 42);
    expect('${rd['body']}', matches(RegExp(r'^📝 สร้างงานจากข้อความนี้แล้ว\nhttps?://[^/]+/workspace/XYZCRM-9$')));
    expect(result?.key, 'XYZCRM-9');
    expect(result?.replied, isTrue);
    expect((await SharedPreferences.getInstance()).getString('camp.taskFromMessage.board'), '18');
  });
}
