import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_format.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_attachments.dart';
import 'package:nextx_mobile/screens/chat/room/chat_composer.dart';
import 'package:nextx_mobile/screens/chat/room/chat_media.dart';
import 'package:nextx_mobile/screens/chat/room/chat_message_actions.dart';
import 'package:nextx_mobile/screens/chat/room/chat_message_bubble.dart';
import 'package:nextx_mobile/screens/chat/room/chat_rich.dart';

import 'support/fake_api.dart';
import 'support/chat_input.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

final _room = <String, dynamic>{'id': 2, 'name': 'ทีมขาย', 'room_type': 'channel', 'member_count': 3, 'unread_count': 0};

Map<String, dynamic> _msg(int id, String body, {int user = 21, String name = 'Alice', Duration ago = const Duration(minutes: 5), Map<String, dynamic> extra = const {}}) =>
    {'id': id, 'room_id': 2, 'user_id': user, 'first_name': name, 'body': body, 'created_at': _ago(ago), ...extra};

Future<AppConfig> _setup(WidgetTester tester, FakeNextxAdapter adapter, Widget home) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(adapter);
  config.debugSetServerInfo(MobileServerInfo(features: {'chat_v2', 'chat_v3'}));
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: home)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  return config;
}

void main() {
  setUp(debugClearChatRecordCache);

  group('room list preview', () {
    test('records, locations, code and links read nicely', () {
      expect(chatFriendlyPreview('✅ มีงานใหม่: ทำใบเสนอราคา ABC. กดดูรายละเอียด: [activity:812]'), '✅ มีงานใหม่: ทำใบเสนอราคา ABC');
      expect(chatFriendlyPreview('[lead:5]'), '🎯 ผู้มุ่งหวัง #5');
      expect(chatFriendlyPreview('ช่วยดู [case:5] ด่วน'), 'ช่วยดู 🎧เคส ด่วน');
      expect(chatFriendlyPreview('📍 ตำแหน่งของฉัน\nhttps://maps.google.com/?q=1,2'), '📍 ตำแหน่งของฉัน');
      expect(chatFriendlyPreview('ดูนี่\n```js\nx\n```'), 'ดูนี่ 💻 โค้ด js');
      expect(chatFriendlyPreview('https://www.example.com/a'), '🔗 example.com');
      expect(chatFriendlyPreview('สวัสดี'), 'สวัสดี');
      final room = {
        'room_type': 'channel',
        'last_message': {'user_id': 21, 'sender_name': 'Alice', 'body': '📌 ดีล: ติดตั้งแอร์. กดดูรายละเอียด: [deal:7]'},
      };
      expect(chatRoomPreview(room, '3'), 'Alice: 📌 ดีล: ติดตั้งแอร์');
    });

    test('shared record body becomes one record card', () {
      final body = chatShareRecordBody('lead', '9', 'Siam Plus');
      final p = parseChatRich(body);
      expect(p.records.single.module, 'lead');
      expect(p.records.single.title, 'Siam Plus');
      expect(p.text, isEmpty);
    });

    test('code files get a badge; others do not', () {
      expect(chatCodeFileLook('main.dart')!.$1, 'DART');
      expect(chatCodeFileLook('data.JSON')!.$1, 'JSON');
      expect(chatCodeFileLook('report.pdf'), isNull);
      expect(chatPickedIsMedia(ChatPickedFile(bytes: Uint8List(0), name: 'a.jpg')), isTrue);
      expect(chatPickedIsMedia(ChatPickedFile(bytes: Uint8List(0), name: 'clip.mp4')), isTrue);
      expect(chatPickedIsMedia(ChatPickedFile(bytes: Uint8List(0), name: 'a.pdf')), isFalse);
    });
  });

  group('Camp flat rows', () {
    testWidgets('flat row: name + time header, thread summary with participants', (tester) async {
      var opened = false;
      final m = _msg(1, 'เริ่มงานติดตั้งพรุ่งนี้', extra: {
        'thread_reply_count': 3,
        'thread_last_reply_at': _ago(const Duration(minutes: 4)),
        'thread_participant_ids': [21, 22],
        'reactions': [
          {'emoji': '👍', 'count': 2, 'me': true},
        ],
      });
      await _setup(
        tester,
        FakeNextxAdapter({}),
        Scaffold(
          body: ListView(children: [
            ChatMessageBubble(
              message: m,
              me: '3',
              showName: true,
              showAvatar: true,
              flat: true,
              onLongPress: () {},
              onAddReaction: () {},
              nameOf: (id) => id == '22' ? 'Bob' : 'Alice',
              onOpenThread: () => opened = true,
            ),
          ]),
        ),
      );
      expect(find.byKey(const ValueKey('chat-flat-1')), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('3 การตอบกลับ'), findsOneWidget);
      expect(find.text('ล่าสุด 4 นาทีที่แล้ว'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-add-reaction')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-thread-summary-1')));
      expect(opened, isTrue);
    });

    testWidgets('thread screen: root on top, replies divider, also-send to channel', (tester) async {
      final root = _msg(10, 'ใบเสนอราคาลูกค้า A', extra: {'thread_reply_count': 2});
      final adapter = FakeNextxAdapter({
        'GET /api/chat/rooms/2/messages': {
          'list': [
            root,
            _msg(11, 'ส่งแล้วครับ', user: 22, name: 'Bob', ago: const Duration(minutes: 3)),
            _msg(12, 'ขอบคุณ', ago: const Duration(minutes: 2)),
          ],
          'read_receipts': {},
        },
        'GET /api/chat/rooms/2/pins': {'list': []},
        'GET /api/chat/rooms/2/members': {'list': []},
        'POST /api/chat/rooms/2/read': {'ok': true},
        'POST /api/chat/rooms/2/messages': {'id': 99, 'room_id': 2, 'user_id': 3, 'body': 'รับทราบ', 'thread_root_id': 10, 'created_at': _ago(Duration.zero)},
        'GET /api/chat/unfurl': {},
      });
      await _setup(tester, adapter, ChatRoomScreen(room: _room, threadRoot: root, sourceUi: 'camp'));
      expect(find.text('เธรด'), findsOneWidget);
      expect(find.text('ใน #ทีมขาย'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-thread-divider')), findsOneWidget);
      expect(find.text('2 การตอบกลับ'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-flat-10')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-also-send')));
      await tester.pump();
      await enterChat(tester, 'รับทราบ');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      final post = adapter.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/chat/rooms/2/messages');
      final body = (post.data is String ? jsonDecode(post.data as String) : post.data) as Map;
      expect(body['thread_root_id'], 10);
      expect(body['also_broadcast_to_channel'], true);
      expect(body['source_ui'], 'camp');
    });
  });

  group('media + code', () {
    testWidgets('preview sheet: remove one, caption, send', (tester) async {
      final png = await tester.runAsync(() => File('test_live/assets_r62/news.png').readAsBytes());
      ChatMediaSend? out;
      await _setup(
        tester,
        FakeNextxAdapter({}),
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  out = await showChatMediaPreview(context, [
                    ChatPickedFile(bytes: png!, name: 'a.png'),
                    ChatPickedFile(bytes: png, name: 'b.png'),
                    ChatPickedFile(bytes: Uint8List(2048), name: 'clip.mp4'),
                  ], roomName: 'ทีมขาย');
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('3 รายการ'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-media-strip')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-media-remove')));
      await tester.pumpAndSettle();
      expect(find.text('2 รายการ'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('chat-media-caption')), 'หน้างานวันนี้');
      await tester.tap(find.byKey(const ValueKey('chat-media-send')));
      await tester.pumpAndSettle();
      expect(out!.files.map((f) => f.name), ['b.png', 'clip.mp4']);
      expect(out!.caption, 'หน้างานวันนี้');
    });

    testWidgets('composer: code block button wraps the selection in ```', (tester) async {
      final c = TextEditingController(text: 'ดูนี่ const a = 1;');
      await _setup(
        tester,
        FakeNextxAdapter({}),
        Scaffold(
          body: Column(children: [
            const Spacer(),
            ChatComposer(controller: c, draftKey: 'k', members: const [], sending: false, onSend: (_, _) async {}, onFiles: (_) async {}, onVoice: (_, _) async {}),
          ]),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('chat-format')));
      await tester.pump();
      c.selection = const TextSelection(baseOffset: 6, extentOffset: 18);
      await tester.tap(find.byKey(const ValueKey('chat-fmt-codeblock')));
      await tester.pump();
      expect(c.text, 'ดูนี่ \n```\nconst a = 1;\n```');
    });

    testWidgets('code file card opens a highlighted preview', (tester) async {
      await _setup(
        tester,
        FakeNextxAdapter({}),
        const Scaffold(
          body: ChatAttachments(attachments: [
            {'file_name': 'main.dart', 'file_path': 'chat/main.dart', 'mime_type': 'text/plain', 'file_size': 14},
            {'file_name': 'clip.mp4', 'file_path': 'chat/clip.mp4', 'mime_type': 'video/mp4', 'file_size': 3145728, 'thumb_path': 'chat/clip.mp4.thumb.jpg', 'duration_ms': 75400, 'width': 1080, 'height': 1920},
          ], mine: false),
        ),
      );
      expect(find.byKey(const ValueKey('chat-code-file')), findsOneWidget);
      expect(find.text('DART'), findsOneWidget);
      expect(find.text('3.0 MB'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-video-thumb')), findsOneWidget);
      expect(find.text('1:15'), findsOneWidget);
      expect(chatVideoAspect(1080, 1920), closeTo(0.75, 1e-9), reason: 'portrait capped at 3:4');
      expect(chatVideoAspect(1920, 1080), closeTo(16 / 9, 1e-9));
      expect(chatVideoAspect(null, 0), closeTo(1.6, 1e-9));
    });
  });
}
