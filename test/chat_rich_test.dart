import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/room/chat_message_bubble.dart';
import 'package:nextx_mobile/screens/chat/room/chat_rich.dart';

import 'support/fake_api.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Future<void> _pump(WidgetTester tester, List<Map<String, dynamic>> messages, Map<String, Object?> replies, {bool dark = false}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(FakeNextxAdapter(replies));
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: MaterialApp(
      theme: dark ? AppTheme.dark : AppTheme.light,
      home: Scaffold(
        body: ListView(children: [
          for (final m in messages) ChatMessageBubble(message: m, me: '3', showName: true, showAvatar: true, onLongPress: () {}),
        ]),
      ),
    ),
  ));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

Map<String, dynamic> _msg(int id, String body, {int user = 21}) =>
    {'id': id, 'room_id': 2, 'user_id': user, 'first_name': '[QA] Alice', 'body': body, 'created_at': _ago(const Duration(minutes: 5))};

void main() {
  setUp(debugClearChatRecordCache);

  group('parse', () {
    test('/ command message becomes one card with headline and title', () {
      final p = parseChatRich('✅ มีงานใหม่: ทำใบเสนอราคา ABC. กดดูรายละเอียด: [activity:812]');
      expect(p.text, isEmpty);
      expect(p.records.single.module, 'activity');
      expect(p.records.single.id, '812');
      expect(p.records.single.headline, '✅ มีงานใหม่');
      expect(p.records.single.title, 'ทำใบเสนอราคา ABC');
      final en = parseChatRich('🎯 New lead: Siam Plus. View details: [lead:9]');
      expect(en.records.single.title, 'Siam Plus');
    });

    test('tokens inside text, app links and other hosts', () {
      final p = parseChatRich('ช่วยดูเคสนี้ [case:5] ด่วนนะ', appHost: 'crm.example.com');
      expect(p.text, 'ช่วยดูเคสนี้ ด่วนนะ');
      expect(p.records.map((r) => '${r.module}:${r.id}'), ['case:5']);
      final a = parseChatRich('ดีลนี้ https://crm.example.com/modules/deal/77?tab=1', appHost: 'crm.example.com');
      expect(a.records.single.module, 'deal');
      expect(a.text, 'ดีลนี้');
      expect(a.link, isNull);
      final b = parseChatRich('https://other.com/modules/deal/77', appHost: 'crm.example.com');
      expect(b.records, isEmpty);
      expect(b.link, 'https://other.com/modules/deal/77');
      expect(b.text, isEmpty, reason: 'a link alone shows only its card');
    });

    test('location, link, big emoji', () {
      final g = parseChatRich('📍 ตำแหน่งของฉัน\nhttps://maps.google.com/?q=13.756331,100.501762');
      expect(g.geo!.lat, closeTo(13.756331, 1e-9));
      expect(g.geo!.label, 'ตำแหน่งของฉัน');
      expect(g.text, isEmpty);
      final l = parseChatRich('ดูนี่ https://youtu.be/abc123 สนุกมาก');
      expect(l.link, 'https://youtu.be/abc123');
      expect(l.text, contains('สนุกมาก'));
      expect(parseChatRich('👍').jumbo, 1);
      expect(parseChatRich('😂😂😂').jumbo, 3);
      expect(parseChatRich('❤️').jumbo, 1);
      expect(parseChatRich('👨‍👩‍👧 🎉').jumbo, 2);
      expect(parseChatRich('😂😂😂😂').jumbo, 0);
      expect(parseChatRich('👍 ok').jumbo, 0);
      expect(parseChatRich('123').jumbo, 0);
    });

    test('youtube ids', () {
      expect(chatYoutubeId('https://www.youtube.com/watch?v=dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
      expect(chatYoutubeId('https://youtu.be/abc'), 'abc');
      expect(chatYoutubeId('https://youtube.com/shorts/xyz'), 'xyz');
      expect(chatYoutubeId('https://vimeo.com/1'), isNull);
    });

    test('record facts', () {
      final f = chatRecordFacts('deal', {'amount': '125000', 'owner_name': 'กมล', 'status': 'Won', 'expected_close_date': '2026-12-20'});
      expect(f.amount, '฿125,000');
      expect(f.owner, 'กมล');
      expect(f.status, isNotEmpty);
      expect(f.when, '20/12/2026');
      expect(chatRecordFacts('lead', {'owner': 12}).owner, isEmpty, reason: 'ids are not names');
    });
  });

  group('bubble', () {
    testWidgets('record card loads the record; tap target is the card', (tester) async {
      await _pump(tester, [_msg(1, '🎯 มีผู้มุ่งหวังใหม่: สมชาย. กดดูรายละเอียด: [lead:55]')], {
        'GET /api/entity/lead/55': {'id': 55, 'lead_firstname': 'สมชาย', 'lead_lastname': 'ใจดี', 'lead_status': 'New', 'owner_name': 'กมล'},
      });
      expect(find.byKey(const ValueKey('chat-record-lead-55')), findsOneWidget);
      expect(find.text('สมชาย ใจดี'), findsOneWidget);
      expect(find.text('🎯 มีผู้มุ่งหวังใหม่'), findsOneWidget);
      expect(find.text('กมล'), findsOneWidget);
      expect(find.text('ผู้มุ่งหวัง · #55'), findsOneWidget);
      expect(find.textContaining('[lead:55]'), findsNothing);
    });

    testWidgets('record card without access keeps the title from the message', (tester) async {
      await _pump(tester, [_msg(1, '✅ มีงานใหม่: โทรหาลูกค้า. กดดูรายละเอียด: [activity:8]')], {});
      expect(find.text('โทรหาลูกค้า'), findsOneWidget);
      expect(find.text('เปิดกิจกรรม'), findsOneWidget);
    });

    testWidgets('link card shows the site title; plain URL text is hidden', (tester) async {
      await _pump(tester, [_msg(1, 'https://example.com/pricing')], {
        'GET /api/chat/unfurl': {'title': 'ราคาแพ็กเกจ 2027', 'description': 'เลือกแพ็กเกจที่เหมาะกับทีม', 'siteName': 'Example'},
      });
      expect(find.text('ราคาแพ็กเกจ 2027'), findsOneWidget);
      expect(find.text('Example'), findsOneWidget);
      expect(find.text('https://example.com/pricing'), findsNothing);
    });

    testWidgets('big emoji, location, mention, code block, quote', (tester) async {
      await _pump(tester, [
        _msg(1, '🎉'),
        _msg(2, '📍 ตำแหน่งของฉัน\nhttps://maps.google.com/?q=13.7,100.5'),
        _msg(3, 'สวัสดี @[3:กมล] ดูโค้ดนี้\n```js\nconst a = 1;\n```\n> อ้างอิงจากลูกค้า\n- ข้อแรก'),
        _msg(4, 'โทร 081-234-5678 หรือ mail a@b.co'),
      ], {});
      expect(find.byKey(const ValueKey('chat-jumbo')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-geo-card')), findsOneWidget);
      expect(find.text('ตำแหน่งของฉัน'), findsOneWidget);
      expect(find.textContaining('@กมล', findRichText: true), findsOneWidget);
      expect(find.textContaining('const a = 1;', findRichText: true), findsWidgets);
      expect(find.textContaining('อ้างอิงจากลูกค้า', findRichText: true), findsOneWidget);
      expect(find.textContaining('ข้อแรก', findRichText: true), findsOneWidget);
      expect(find.text('โทร 081-234-5678 หรือ mail a@b.co', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dark theme and my own bubble render cards without overflow', (tester) async {
      await _pump(tester, [
        _msg(1, 'ดีลใหม่ [deal:7] และ https://example.com', user: 3),
      ], {
        'GET /api/entity/deal/7': {'id': 7, 'deal_name': 'ติดตั้งแอร์ 40 เครื่อง', 'amount': 480000, 'sales_stage': 'Negotiation'},
        'GET /api/chat/unfurl': {},
      }, dark: true);
      expect(find.byKey(const ValueKey('chat-record-deal-7')), findsOneWidget);
      expect(find.text('฿480,000'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
