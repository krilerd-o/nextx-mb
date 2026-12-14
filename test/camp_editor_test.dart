// The app's rich composer behaves like the web composer and stores the web's mrkdwn.
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/screens/chat/room/camp_editor.dart';

Future<void> _type(CampEditorController c, String text) async {
  for (final ch in text.split('')) {
    final at = c.quill.selection.baseOffset;
    c.quill.replaceText(at, 0, ch, TextSelection.collapsed(offset: at + 1));
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('live markdown: *bold* _italic_ ~strike~ `code` become formatting', () async {
    final c = CampEditorController();
    await _type(c, 'make *this* and _that_ ~x~ `y` ok');
    expect(c.mrkdwn, 'make *this* and _that_ ~~x~~ `y` ok');
    // the stars are formatting, not text
    expect(c.quill.document.toPlainText().trim(), 'make this and that x y ok');
  });

  test('2*3*4 and snake_case stay text', () async {
    final c = CampEditorController();
    await _type(c, 'a 2*3*4 snake_case_x');
    expect(c.quill.document.toPlainText().trim(), 'a 2*3*4 snake_case_x');
  });

  test('line shortcuts: "- " "1. " "> " "```"', () async {
    final c = CampEditorController();
    await _type(c, '- one');
    expect(c.isActive(CampFmt.bullet), isTrue);
    expect(c.mrkdwn, '- one');
    c.clear();
    await _type(c, '1. one');
    expect(c.mrkdwn, '1. one');
    c.clear();
    await _type(c, '> q');
    expect(c.mrkdwn, '> q');
    c.clear();
    await _type(c, '```');
    expect(c.isActive(CampFmt.codeBlock), isTrue);
    await _type(c, 'a *b*');
    expect(c.mrkdwn, '```\na *b*\n```');
  });

  test('toolbar toggles and nested lists', () async {
    final c = CampEditorController(text: 'x');
    c.quill.updateSelection(const TextSelection(baseOffset: 0, extentOffset: 1), ChangeSource.local);
    c.toggle(CampFmt.bold);
    expect(c.mrkdwn, '*x*');
    c.toggle(CampFmt.bold);
    expect(c.mrkdwn, 'x');
    c.mrkdwn = '1. a\n  - b\n2. c';
    expect(c.mrkdwn, '1. a\n  - b\n2. c');
    c.toggle(CampFmt.quote); // caret at the end: the last line becomes a quote, not also a list
    expect(c.mrkdwn, '1. a\n  - b\n> c');
  });

  test('paste: code → code block with its language; link over words; plain text keeps stars', () {
    final c = CampEditorController();
    expect(c.pasteText('SELECT id\nFROM users\nWHERE id = 1;'), isTrue);
    expect(c.mrkdwn, '```sql\nSELECT id\nFROM users\nWHERE id = 1;\n```');
    c.mrkdwn = 'see docs';
    c.quill.updateSelection(const TextSelection(baseOffset: 4, extentOffset: 8), ChangeSource.local);
    c.pasteText('https://x.io/a');
    expect(c.mrkdwn, 'see [docs](https://x.io/a)');
    c.mrkdwn = '';
    c.pasteText('price *5* https://y.io');
    expect(c.mrkdwn, 'price *5* https://y.io');
  });

  test('mention / broadcast chips from the @ trigger; emoji trigger', () async {
    final c = CampEditorController();
    await _type(c, 'hi @som');
    expect(c.trigger?.kind, 'user');
    expect(c.trigger?.query, 'som');
    c.insertMention('2', 'Somchai Sales');
    await _type(c, '@he');
    c.insertBroadcast('here');
    await _type(c, 'ok :thu');
    expect(c.trigger?.kind, 'emoji');
    c.insertEmojiForTrigger('👍');
    expect(c.mrkdwn, 'hi @[2:Somchai Sales] @here ok 👍');
    c.clear();
    await _type(c, '/rem');
    expect(c.trigger?.kind, 'slash');
  });

  test('link sheet: selected words or an inserted label', () async {
    final c = CampEditorController(text: 'go there');
    c.quill.updateSelection(const TextSelection(baseOffset: 3, extentOffset: 8), ChangeSource.local);
    c.applyLink('there', 'https://a.io');
    expect(c.mrkdwn, 'go [there](https://a.io)');
    await _type(c, ' now');
    expect(c.mrkdwn, 'go [there](https://a.io) now');
    c.mrkdwn = 'x ';
    c.applyLink('ดูเอกสาร', 'https://b.io');
    expect(c.mrkdwn, 'x [ดูเอกสาร](https://b.io)');
    c.applyLink('bad', 'javascript:alert(1)');
    expect(c.mrkdwn, 'x [ดูเอกสาร](https://b.io)');
  });

  test('edit a message: everything the web stores comes back the same', () {
    const md = 'สวัสดี @[3:สมชาย ใจดี]\n\n*งาน*\n1. ตรวจ [เอกสาร](https://d.io/a)\n2. ส่ง _วันนี้_ ~~พรุ่งนี้~~\n  - แนบ `a.pdf`\n> หมายเหตุ\n```js\nconst a = 1;\n```\n3. ต่อ';
    final c = CampEditorController(text: md);
    expect(c.mrkdwn, md);
  });

  testWidgets('editor and bar render; chips show names', (tester) async {
    final c = CampEditorController(text: 'hi @[2:Ann] @channel *b*');
    final f = FocusNode();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Column(children: [CampFormatBar(controller: c, onLink: () {}), CampEditor(controller: c, focusNode: f, placeholder: 'พิมพ์')])),
    ));
    await tester.pump();
    expect(find.text('@Ann'), findsOneWidget);
    expect(find.text('@channel'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('camp-fmt-bullet')));
    await tester.pump();
    expect(c.mrkdwn, '- hi @[2:Ann] @channel *b*');
  });
}
