// The app composer's mrkdwn ↔ document must match the web's campDoc.js / codePaste.js
// character for character (fixture written by NEXTX frontend/scripts/campMrkdwnCorpus.mjs).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/camp_doc.dart';

dynamic _norm(Object? v) => jsonDecode(jsonEncode(v));

void main() {
  final corpus = jsonDecode(File('test/fixtures/camp_doc_corpus.json').readAsStringSync()) as Map<String, dynamic>;

  for (final c in (corpus['doc'] as List).cast<Map<String, dynamic>>()) {
    final input = c['input'] as String;
    test('doc like web: ${input.split('\n').first}', () {
      final doc = campMrkdwnToDoc(input);
      expect(_norm(doc), c['doc'], reason: input);
      expect(campDocToMrkdwn(doc), c['back'], reason: input);
      // and the web's own document comes back out the same
      expect(campDocToMrkdwn(c['doc'] as Map), c['back']);
    });
  }

  for (final c in (corpus['paste'] as List).cast<Map<String, dynamic>>()) {
    final text = c['text'] as String;
    test('code paste like web: ${text.split('\n').first}', () {
      expect(campLooksLikeCode(text), c['looks'], reason: text);
      final r = campCodeFromClipboard(text: text);
      final want = c['clip'] as Map?;
      expect(r == null ? null : {'code': r.code, 'language': r.language}, want, reason: text);
    });
  }

  for (final c in (corpus['ide'] as List).cast<Map<String, dynamic>>()) {
    test('IDE paste like web: ${c['text']}', () {
      final r = campCodeFromClipboard(text: c['text'] as String, vscodeData: c['vscodeData'] as String);
      expect(r == null ? null : {'code': r.code, 'language': r.language}, c['clip']);
    });
  }

  test('web unit cases (campDoc.test.js)', () {
    Map<String, dynamic> txt(String t, [List<Map<String, dynamic>> marks = const []]) => {'type': 'text', 'text': t, if (marks.isNotEmpty) 'marks': marks};
    Map<String, dynamic> p(List<Map<String, dynamic>> c) => {'type': 'paragraph', if (c.isNotEmpty) 'content': c};
    Map<String, dynamic> doc(List<Map<String, dynamic>> c) => {'type': 'doc', 'content': c};
    const b = {'type': 'bold'}, i = {'type': 'italic'}, s = {'type': 'strike'}, code = {'type': 'code'};
    Map<String, dynamic> l(String h) => {'type': 'link', 'attrs': {'href': h}};
    expect(campDocToMrkdwn(doc([p([txt('hi '), txt('bold ', [b]), txt('and '), txt('it', [i]), txt(' '), txt('x', [s]), txt(' '), txt('a*b', [code])])])), 'hi *bold* and _it_ ~~x~~ `a*b`');
    expect(campDocToMrkdwn(doc([p([txt('a', [b]), txt('b', [b, i]), txt('c', [b])])])), '*a_b_c*');
    expect(campDocToMrkdwn(doc([p([txt('go', [l('https://z.io'), b])])])), '[*go*](https://z.io)');
    expect(campAsSingleUrl(' https://x.io/a?b '), 'https://x.io/a?b');
    expect(campAsSingleUrl('see https://x.io'), isNull);
    expect(campMentionIdsOf('@[3:a] @[4:b] @[3:a]'), [3, 4]);
    expect(campDetectTrigger('hi @so')?.query, 'so');
    expect(campDetectTrigger('mail a@b'), isNull);
    expect(campDetectTrigger('ok :thu')?.kind, 'emoji');
    expect(campDetectInlineFormat('make *this*')?.mark, 'bold');
    expect(campDetectInlineFormat('2*3*'), isNull);
    expect(campFuzzyScore('Somchai Sales', 'som'), greaterThan(campFuzzyScore('Ann Somchai', 'som')));
  });
}
