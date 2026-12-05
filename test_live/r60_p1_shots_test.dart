// Phase 1 screenshots: team chat search keeps the keyboard (manual, not CI).
// SHOTS_DIR=/some/dir flutter test test_live/r60_p1_shots_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/screens/chat/chat_home_screen.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'shots_support.dart';

void main() {
  setUpAll(loadShotFonts);
  setUp(NxChromeBus.reset);

  final rooms = [
    {'id': 3, 'name': '[QA] ทีมขาย', 'room_type': 'channel', 'starred': true, 'member_count': 4, 'unread_count': 0, 'last_message_at': agoIso(const Duration(minutes: 2)), 'last_message': {'id': 1, 'user_id': 4, 'body': 'ปิดดีลลูกค้า ABC ได้แล้วครับ', 'sender_name': '[QA] Third'}},
    {'id': 1, 'name': 'x', 'room_type': 'dm', 'display_name': '[QA] สดใส เย็นสบาย', 'unread_count': 3, 'last_message_at': agoIso(const Duration(minutes: 12)), 'last_message': {'id': 2, 'user_id': 2, 'body': 'พรุ่งนี้ประชุมกี่โมงครับ'}},
    {'id': 4, 'name': '[QA] ฝ่ายบริการ', 'room_type': 'channel', 'member_count': 8, 'unread_count': 0, 'last_message_at': agoIso(const Duration(hours: 3)), 'last_message': {'id': 3, 'user_id': 3, 'body': 'สรุปงานวันนี้'}},
  ];

  testWidgets('p1 chat search with keyboard', (tester) async {
    final c = await shotConfig(tester, {'GET /api/chat/rooms': rooms});
    addTearDown(tester.view.resetViewInsets);
    for (final dark in [false, true]) {
      tester.view.resetViewInsets();
      await tester.pumpWidget(shotApp(shellLike(const ChatHomeScreen()), c, dark: dark));
      await settleFrames(tester);
      await tester.tap(find.byKey(const ValueKey('chat-search-input')));
      await tester.pump();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await settleFrames(tester, 6);
      await tester.enterText(find.byKey(const ValueKey('chat-search-input')), 'สดใส');
      await settleFrames(tester, 6);
      final focused = tester.widget<EditableText>(find.byType(EditableText).first).focusNode.hasFocus;
      expect(focused, isTrue);
      await shot(tester, 'p1_chat_search_keyboard${dark ? '_dark' : ''}');
      await tester.pumpWidget(const SizedBox());
      await settleFrames(tester, 4);
    }
  });
}
