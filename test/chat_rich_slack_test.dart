import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/screens/chat/room/chat_rich.dart';

/// Text of every RichText under [finder], joined (spans flattened).
String _plain(WidgetTester tester) => tester.widgetList<RichText>(find.byType(RichText)).map((r) => r.text.toPlainText()).join('\n');

/// The TextSpan holding [text] exactly, or null.
TextSpan? _span(WidgetTester tester, String text) {
  TextSpan? hit;
  for (final r in tester.widgetList<RichText>(find.byType(RichText))) {
    r.text.visitChildren((s) {
      if (s is TextSpan && s.text == text) hit = s;
      return hit == null;
    });
  }
  return hit;
}

Future<void> _pump(WidgetTester tester, String text) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(body: ChatRichText(text: text, color: Colors.black, onBubble: false, me: '3')),
  ));
}

void main() {
  testWidgets('Slack mrkdwn from the web composer: *bold*, links, numbered and nested lists', (tester) async {
    await _pump(
      tester,
      'สรุปงาน *สำคัญ* ครับ\n1. ตรวจ [เอกสารสเปก](https://docs.example.com/spec) ให้ครบ\n2. ดู <https://t.example.com/1|บอร์ดงาน>\n  - งานย่อย _ด่วน_ ~~ยกเลิก~~\n3. ส่ง snake_case_name 2*3*4',
    );
    final text = _plain(tester);
    // list markers sit in their own column (like the web's ol), text beside them; a bullet list
    // inside a numbered one is the first bullet level (•), as in the web's CSS
    expect(find.byKey(const ValueKey('camp-md-bullet-0')), findsWidgets);
    for (final s in ['1.', '2.', '3.', 'ตรวจ เอกสารสเปก ให้ครบ', 'ดู บอร์ดงาน', 'งานย่อย ด่วน ยกเลิก']) {
      expect(text, contains(s));
    }
    expect(text, contains('ส่ง snake_case_name 234'), reason: 'snake_case stays; 2*3*4 → 3 bold, as on the web');
    expect(_span(tester, '3')!.style!.fontWeight, FontWeight.w700);
    expect(_span(tester, 'สำคัญ')!.style!.fontWeight, FontWeight.w700);
    expect(_span(tester, 'เอกสารสเปก')!.recognizer, isNotNull, reason: 'titled link is tappable');
    expect(_span(tester, 'บอร์ดงาน')!.recognizer, isNotNull);
    expect(_span(tester, 'ด่วน')!.style!.fontStyle, FontStyle.italic);
    expect(_span(tester, 'ยกเลิก')!.style!.decoration, TextDecoration.lineThrough);
  });

  testWidgets('numbered list keeps its first number', (tester) async {
    await _pump(tester, '4. สี่\n5) ห้า');
    final text = _plain(tester);
    expect(text, contains('4.'));
    expect(text, contains('5.'));
    expect(text, contains('สี่'));
    expect(text, contains('ห้า'));
    expect(text, isNot(contains('5)')));
  });

  test('list markers by depth', () {
    expect(chatListMarker('-', 0), '•');
    expect(chatListMarker('*', 1), '◦');
    expect(chatListMarker('2.', 0), '2.');
    expect(chatListMarker('2.', 1), 'b.');
    expect(chatListMarker('3)', 2), 'iii.');
  });
}
