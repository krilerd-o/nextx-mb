import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_merge.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_search_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_attachments.dart';
import 'package:nextx_mobile/screens/chat/room/chat_composer.dart';
import 'package:nextx_mobile/screens/chat/room/chat_message_bubble.dart';
import 'package:nextx_mobile/screens/chat/room/chat_rich.dart';
import 'package:nextx_mobile/screens/chat/room/chat_v4.dart';
import 'package:nextx_mobile/widgets/nx_attachments.dart';

import 'support/fake_api.dart';

/// Parity with the web chat: thread unread, photo viewer caption, record card
/// quick actions, search kinds, link preview before send, quick-time presets.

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
  config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: home)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  return config;
}

void main() {
  setUp(debugClearChatRecordCache);

  group('thread unread', () {
    final root = <String, dynamic>{'id': 1, 'user_id': 3, 'body': 'root', 'thread_reply_count': 1, 'thread_participant_ids': [21]};

    test('a reply from someone else in my thread counts as new', () {
      final out = bumpChatThreadRoot([root], {'id': 9, 'user_id': 22, 'thread_root_id': 1, 'created_at': '2026-12-06T01:00:00Z'}, '3');
      expect(out.single['thread_reply_count'], 2);
      expect(out.single['thread_unread_count'], 1);
      expect(out.single['thread_participant_ids'], [22, 21]);
      expect(out.single['thread_last_reply_at'], '2026-12-06T01:00:00Z');
    });

    test('my own reply, or a thread I do not follow, adds no unread', () {
      expect(bumpChatThreadRoot([root], {'id': 9, 'user_id': 3, 'thread_root_id': 1}, '3').single['thread_unread_count'], isNull);
      final other = {...root, 'user_id': 50, 'thread_participant_ids': [21]};
      expect(bumpChatThreadRoot([other], {'id': 9, 'user_id': 22, 'thread_root_id': 1}, '3').single['thread_unread_count'], isNull);
    });

    test('opening the thread clears it', () {
      final out = clearChatThreadUnread([{...root, 'thread_unread_count': 4}], '1');
      expect(out.single['thread_unread_count'], 0);
    });

    testWidgets('thread summary shows "N ใหม่"', (tester) async {
      await _setup(
        tester,
        FakeNextxAdapter({}),
        const Scaffold(
          body: ChatThreadSummary(message: {'id': 7, 'thread_unread_count': 3, 'thread_participant_ids': [21]}, count: 5),
        ),
      );
      expect(find.byKey(const ValueKey('chat-thread-unread-7')), findsOneWidget);
      expect(find.text('3 ใหม่'), findsOneWidget);
    });
  });

  group('record card quick actions', () {
    test('activities and tasks only', () {
      expect(chatRecordQuickAction('activity', {'status': 'Planned'})?.value, 'Completed');
      expect(chatRecordQuickAction('task', {'status': 'Completed'})?.key, 'reopen');
      expect(chatRecordQuickAction('lead', {'status': 'New'}), isNull);
      expect(chatRecordQuickAction('activity', {'subject': 'x'}), isNull);
    });

    test('share link opens the record on the web', () {
      expect(chatRecordShareUrl('https://crm.example.com/', 'lead', '3051'), 'https://crm.example.com/modules/lead?open=3051');
      expect(chatRecordShareUrl('https://crm.example.com/api', 'activity', '9'), 'https://crm.example.com/calendar?open=9');
    });

    testWidgets('"ทำเสร็จแล้ว" saves the status and flips to reopen', (tester) async {
      final api = FakeNextxAdapter({
        'GET /api/entity/activity/812': {'id': 812, 'subject': 'ติดตั้งชุดที่ 2', 'status': 'Planned'},
        'PUT /api/entity/activity/812': {'id': 812},
      });
      await _setup(tester, api, const Scaffold(body: Center(child: ChatRecordCard(record: ChatRecordRef('activity', '812')))));
      await tester.pump(const Duration(milliseconds: 200));
      final quick = find.byKey(const ValueKey('chat-record-quick'));
      expect(quick, findsOneWidget);
      expect(find.text('ทำเสร็จแล้ว'), findsOneWidget);
      await tester.tap(quick);
      await tester.pump(const Duration(milliseconds: 200));
      final put = api.calls.where((c) => c.method == 'PUT' && c.path == '/api/entity/activity/812').toList();
      expect(put, hasLength(1));
      expect(put.single.data, {'status': 'Completed'});
      expect(find.text('เปิดงานอีกครั้ง'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('photo viewer: sender, time, strip and go to message', (tester) async {
    var jumped = false;
    await _setup(
      tester,
      FakeNextxAdapter({}),
      Scaffold(
        body: ChatAttachments(
          attachments: const [
            {'file_name': 'a.png', 'file_path': 'chat/a.png', 'mime_type': 'image/png'},
            {'file_name': 'b.png', 'file_path': 'chat/b.png', 'mime_type': 'image/png'},
          ],
          mine: false,
          caption: NxImageCaption(sender: 'มานะ', when: '6 ธ.ค. 09:15', onJump: () => jumped = true),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('chat-img-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('image-caption')), findsOneWidget);
    expect(find.text('มานะ'), findsOneWidget);
    expect(find.text('6 ธ.ค. 09:15 · 1/2'), findsOneWidget);
    expect(find.byKey(const ValueKey('image-strip')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('image-jump')));
    await tester.pumpAndSettle();
    expect(jumped, isTrue);
    expect(find.byKey(const ValueKey('image-caption')), findsNothing);
  });

  testWidgets('search: kind filter sends has=image', (tester) async {
    final api = FakeNextxAdapter({
      'GET /api/users': [
        {'id': 21, 'first_name': 'Alice'},
      ],
      'GET /api/chat/search': [
        {'id': 5, 'room_id': 2, 'user_id': 21, 'first_name': 'Alice', 'body': 'รูปหน้างาน', 'thread_root_id': 1, 'created_at': '2026-12-06T01:00:00Z',
         'attachments': [{'file_name': 'site.png'}]},
      ],
    });
    await _setup(tester, api, const ChatSearchScreen(rooms: [{'id': 2, 'name': 'ทีมขาย'}], roomId: '2'));
    await tester.tap(find.byKey(const ValueKey('chat-search-kind')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-search-kind-image')));
    await tester.pumpAndSettle();
    final search = api.calls.where((c) => c.path == '/api/chat/search').last;
    expect(search.queryParameters['has'], 'image');
    expect(search.queryParameters['room_id'], '2');
    expect(find.byKey(const ValueKey('chat-search-hit-5')), findsOneWidget);
    expect(find.text('ในเธรด'), findsOneWidget);
    expect(find.text('site.png'), findsOneWidget);
  });

  testWidgets('composer: link preview after typing pauses, can be closed', (tester) async {
    final c = TextEditingController();
    final api = FakeNextxAdapter({
      'GET /api/chat/unfurl': {'url': 'https://example.com/guide', 'title': 'คู่มือติดตั้ง', 'siteName': 'Example'},
    });
    await _setup(
      tester,
      api,
      Scaffold(
        body: Column(children: [
          const Spacer(),
          ChatComposer(controller: c, draftKey: 'k', members: const [], sending: false, onSend: (_, _) async {}, onFiles: (_) async {}, onVoice: (_, _) async {}),
        ]),
      ),
    );
    await tester.enterText(find.byType(TextField), 'อ่านนี่ https://example.com/guide ');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('chat-composer-link-preview')), findsNothing);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('chat-composer-link-preview')), findsOneWidget);
    expect(find.text('คู่มือติดตั้ง'), findsOneWidget);
    expect(api.calls.where((x) => x.path == '/api/chat/unfurl'), hasLength(1));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('chat-composer-link-preview')), matching: find.byType(IconButton)));
    await tester.pump();
    expect(find.byKey(const ValueKey('chat-composer-link-preview')), findsNothing);
  });

  test('quick times: no duplicate Monday on a Sunday', () {
    // Sun 6 Dec 2026 08:00 Thai time = 01:00Z
    final sunday = chatQuickTimes(now: DateTime.utc(2026, 12, 6, 1));
    expect(sunday.map((e) => e.key), isNot(contains('monday9')));
    final friday = chatQuickTimes(now: DateTime.utc(2026, 12, 4, 1));
    expect(friday.map((e) => e.key), contains('monday9'));
  });
}
