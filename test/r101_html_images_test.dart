// Pictures in rich text (task description, comments): every shape the web editor / Jira saves.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/widgets/nx_html_view.dart';

void main() {
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
  final cases = {
    'picture alone in a paragraph': '<p><img src="/uploads/boards/1/a.png"></p>',
    'picture with text': '<p>ดู <img class="moai-image" src="https://x.test/a.png" data-align="left"> ครับ</p>',
    'figure + caption': '<figure><img src="/uploads/b.png"><figcaption>cap</figcaption></figure>',
    'editor wrapper div': '<div data-editor-image-wrap=""><img src="/uploads/c.png"></div>',
    'inside a span (Jira)': '<p><span class="image-wrap"><img src="/uploads/d.png" width="300"></span></p>',
    'bare tag': '<img src=/uploads/e.png>',
    'inside a list item': '<ul><li>ข้อ <img src="/uploads/f.png"></li></ul>',
    'inside a quote': '<blockquote><img src="/uploads/h.png"></blockquote>',
    'inside bold': '<p><strong><img src="/uploads/j.png"></strong></p>',
    'inside a link': '<p><a href="/uploads/k.png"><img src="/uploads/k.png"></a></p>',
  };
  Finder imgs() => find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('html-img-'));

  for (final e in cases.entries) {
    testWidgets('shows the picture: ${e.key}', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: NxHtmlView(html: e.value, baseUrl: 'https://api.test')))));
      await tester.pump();
      expect(imgs(), findsOneWidget);
    });
  }

  testWidgets('relative upload paths get the API address', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NxHtmlView(html: '<p><img src="/uploads/boards/1/a.png"></p>', baseUrl: 'https://api.test'))));
    await tester.pump();
    expect(find.byKey(const ValueKey('html-img-https://api.test/uploads/boards/1/a.png')), findsOneWidget);
  });

  testWidgets('pasted base64 picture is drawn from memory', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NxHtmlView(html: '<p><img src="data:image/png;base64,$png"></p>', baseUrl: 'https://api.test'))));
    await tester.pump();
    expect(find.byKey(const ValueKey('html-img-inline')), findsOneWidget);
  });

  testWidgets('text around pictures keeps its order', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: NxHtmlView(html: '<p>ก่อน</p><p><span><img src="/uploads/a.png"></span></p><p>หลัง</p>', baseUrl: 'https://api.test'))),
    ));
    await tester.pump();
    final before = tester.getTopLeft(find.textContaining('ก่อน')).dy;
    final img = tester.getTopLeft(imgs()).dy;
    final after = tester.getTopLeft(find.textContaining('หลัง')).dy;
    expect(before < img && img < after, isTrue);
  });
}
