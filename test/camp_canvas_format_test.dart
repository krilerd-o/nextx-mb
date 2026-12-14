import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/canvas_format.dart';

void main() {
  test('simple pages are editable in app, rich blocks are not', () {
    expect(canvasEditableInApp('<h1>Hi</h1><p>text <strong>b</strong></p><ul><li><p>a</p></li></ul>'), isTrue);
    expect(canvasEditableInApp('<div data-canvas-callout="info"><p>x</p></div>'), isFalse);
    expect(canvasEditableInApp('<table><tr><td>x</td></tr></table>'), isFalse);
    expect(canvasEditableInApp('<p><img src="/a.png"></p>'), isFalse);
  });

  test('html → markdown keeps headings, marks, links, lists and tasks', () {
    final md = canvasHtmlToMarkdown(
      '<h2>Agenda</h2><p>Go <strong>now</strong> <a href="https://x.io">site</a></p>'
      '<ol><li><p>one</p></li><li><p>two</p></li></ol>'
      '<ul data-type="taskList"><li data-type="taskItem" data-checked="true"><p>done</p></li></ul>',
    );
    expect(md, contains('## Agenda'));
    expect(md, contains('**now**'));
    expect(md, contains('[site](https://x.io)'));
    expect(md, contains('1. one'));
    expect(md, contains('2. two'));
    expect(md, contains('[x] done'));
  });

  test('markdown → html makes TipTap task lists and wraps list items', () {
    final html = canvasMarkdownToHtml('# T\n\n- a\n- [ ] todo\n- [x] ok\n');
    expect(html, contains('<h1>T</h1>'));
    expect(html, contains('data-type="taskList"'));
    expect(html, contains('data-checked="false"'));
    expect(html, contains('data-checked="true"'));
    expect(canvasMarkdownToHtml('- a\n'), contains('<li><p>a</p></li>'));
  });

  test('round trip keeps simple content', () {
    const md = '## Head\n\nHello **bold** and *it*\n\n- one\n- two';
    final back = canvasHtmlToMarkdown(canvasMarkdownToHtml(md));
    expect(back, contains('## Head'));
    expect(back, contains('**bold**'));
    expect(back, contains('- one'));
  });
}
