import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_format.dart';
import 'package:nextx_mobile/core/link_provider.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/room/chat_collapsible.dart';
import 'package:nextx_mobile/screens/chat/room/chat_message_bubble.dart';

import 'support/fake_api.dart';

String _ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

const _sheet = 'https://docs.google.com/spreadsheets/d/1SheetIdAbcdefgh/edit#gid=42';
const _doc = 'https://docs.google.com/document/d/1PrivateDocIdXyz123/edit';

Future<void> _pump(WidgetTester tester, Widget child, Object replies) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(replies is FakeNextxAdapter ? replies : FakeNextxAdapter(Map<String, Object?>.from(replies as Map)));
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: MaterialApp(theme: AppTheme.light, home: Scaffold(body: child)),
  ));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

Map<String, dynamic> _msg(int id, String body) => {'id': id, 'room_id': 7, 'user_id': 5, 'user_name': '[QA] Somchai', 'body': body, 'created_at': _ago(Duration(minutes: id))};

void main() {
  test('detectLinkProvider matches the server / web cases', () {
    final cases = jsonDecode(File('test/fixtures/link_provider_cases.json').readAsStringSync()) as List;
    expect(cases.length, greaterThan(15));
    for (final c in cases.cast<List>()) {
      final p = detectLinkProvider(c[0] as String);
      expect(p?.key, c[1], reason: '${c[0]}');
      if (p != null) {
        expect(p.fileId, c[2], reason: '${c[0]}');
        expect(p.sheetGid, c[3], reason: '${c[0]}');
      }
    }
  });

  test('chatRoomIsSelfDm', () {
    expect(chatRoomIsSelfDm({'room_type': 'dm', 'is_self_dm': true}), isTrue);
    expect(chatRoomIsSelfDm({'room_type': 'dm', 'self_dm': true}), isTrue);
    expect(chatRoomIsSelfDm({'room_type': 'dm', 'peer_user_id': 3}, '3'), isTrue);
    expect(chatRoomIsSelfDm({'room_type': 'dm', 'peer_user_id': 4}, '3'), isFalse);
    expect(chatRoomIsSelfDm({'room_type': 'channel', 'is_self_dm': true}), isFalse);
  });

  testWidgets('Google links: file card with the type, name and "access needed"', (tester) async {
    final adapter = FakeNextxAdapter({});
    adapter.onRequest = (o) {
      if (o.path != '/api/chat/unfurl') return;
      adapter.replies['GET /api/chat/unfurl'] = '${o.queryParameters['url']}'.contains('spreadsheets')
          ? {'url': _sheet, 'title': '[QA] งบประมาณ 2026', 'siteName': 'Google Sheets', 'sheet_gid': '42', 'provider': {'key': 'gsheet'}}
          : {'url': _doc, 'title': null, 'restricted': true, 'siteName': 'Google Docs', 'provider': {'key': 'gdoc'}};
    };
    await _pump(
      tester,
      ListView(children: [
        ChatMessageBubble(message: _msg(1, 'ตาราง $_sheet'), me: '3', showName: true, showAvatar: true, onLongPress: () {}, flat: true),
        ChatMessageBubble(message: _msg(2, 'สัญญา $_doc'), me: '3', showName: true, showAvatar: true, onLongPress: () {}, flat: true),
      ]),
      adapter,
    );
    expect(find.byKey(const ValueKey('chat-gfile-gsheet')), findsOneWidget);
    expect(find.text('[QA] งบประมาณ 2026'), findsOneWidget);
    expect(find.textContaining('gid 42', findRichText: true), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-gfile-gdoc')), findsOneWidget);
    expect(find.text('เอกสาร Google Docs'), findsOneWidget, reason: 'no title → the type name');
    expect(find.textContaining('ต้องมีสิทธิ์เข้าถึง', findRichText: true), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-link-card-d')), findsNothing, reason: 'not the generic card');
  });

  testWidgets('long message (> 12 lines): 8 lines, "แสดงเพิ่มเติม" opens, "แสดงน้อยลง" folds; ≤ 12 lines in full', (tester) async {
    final long = List.generate(16, (i) => 'บรรทัดที่ ${i + 1} ของข้อความยาว').join('\n');
    final twelve = List.generate(12, (i) => 'สิบสอง ${i + 1}').join('\n');
    await _pump(
      tester,
      ListView(children: [
        ChatMessageBubble(message: _msg(1, long), me: '3', showName: true, showAvatar: true, onLongPress: () {}, flat: true),
        ChatMessageBubble(message: _msg(2, 'สั้น ๆ\nสองบรรทัด'), me: '3', showName: true, showAvatar: true, onLongPress: () {}, flat: true),
        ChatMessageBubble(message: _msg(3, twelve), me: '3', showName: true, showAvatar: true, onLongPress: () {}, flat: true),
      ]),
      const {},
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('chat-more-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-more-2')), findsNothing, reason: 'short messages: no button');
    expect(find.byKey(const ValueKey('chat-more-3')), findsNothing, reason: '12 lines show in full');
    final box = find.byType(ChatCollapsible).first;
    final folded = tester.getSize(box).height;
    expect(find.text('แสดงเพิ่มเติม'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-more-1')));
    await tester.pump(const Duration(milliseconds: 50));
    final open = tester.getSize(box).height;
    expect(open, greaterThan(folded * 1.6));
    expect(find.text('แสดงน้อยลง'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-more-1')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getSize(box).height, folded);
  });

  testWidgets('the message someone jumped to is not folded', (tester) async {
    final long = List.generate(14, (i) => 'line ${i + 1}').join('\n');
    await _pump(
      tester,
      ListView(children: [
        ChatMessageBubble(message: _msg(1, long), me: '3', showName: true, showAvatar: true, onLongPress: () {}, flat: true, highlighted: true),
      ]),
      const {},
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('แสดงน้อยลง'), findsOneWidget);
    expect(find.textContaining('line 14', findRichText: true), findsWidgets);
  });
}
