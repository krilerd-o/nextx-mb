// Every sample the web renders (NEXTX frontend/scripts/campMrkdwnCorpus.mjs) must
// come out of the app's parser as the same tree.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/camp_mrkdwn.dart';
import 'package:nextx_mobile/screens/chat/room/camp_mrkdwn_view.dart';

void main() {
  final corpus = jsonDecode(File('test/fixtures/camp_mrkdwn_corpus.json').readAsStringSync()) as Map<String, dynamic>;
  final cases = (corpus['cases'] as List).cast<Map<String, dynamic>>();

  test('corpus is there', () => expect(cases.length, greaterThan(60)));

  for (final c in cases) {
    final input = c['input'] as String;
    test('same as web: ${input.split('\n').first}', () {
      final got = jsonDecode(jsonEncode(campJson(campMrkdwn(input))));
      expect(got, c['blocks'], reason: input);
    });
  }

  testWidgets('every sample renders (no layout / duplicate-key errors)', (tester) async {
    final all = [
      for (final c in cases) c['input'] as String,
      'สองบล็อก\n```js\na()\n```\n```sql\nSELECT 1;\n```\n> q1\n\n> q2\n\n---\n\n---',
    ];
    for (final text in all) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: CampMrkdwnView(text: text, color: Colors.black))),
      ));
      expect(tester.takeException(), isNull, reason: text);
    }
  });

  test('link chip label (host + path, Thai readable)', () {
    expect(campLinkChipLabel('https://www.example.com/'), 'example.com');
    expect(campLinkChipLabel('https://th.wikipedia.org/wiki/%E0%B8%A0%E0%B8%B2%E0%B8%A9%E0%B8%B2'), 'th.wikipedia.org/wiki/ภาษา');
    expect(campLinkChipLabel('https://a.com/${'x' * 80}').length, 48);
  });

  test('code language like the web', () {
    expect(campCodeLang('JS'), 'javascript');
    expect(campCodeLang('text'), '');
    expect(campCodeLangLabel(campCodeLang('sql'), 'sql'), 'SQL');
    expect(campCodeLangLabel(campCodeLang('zig'), 'zig'), 'ZIG');
  });
}
