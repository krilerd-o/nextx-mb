// The rich composer (flutter_quill) must store exactly what the web composer stores:
// mrkdwn → editor → mrkdwn is the same as the web's campDoc round trip for every sample.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/camp_doc.dart';
import 'package:nextx_mobile/core/camp_quill.dart';

void main() {
  final docCorpus = jsonDecode(File('test/fixtures/camp_doc_corpus.json').readAsStringSync()) as Map<String, dynamic>;
  final mdCorpus = jsonDecode(File('test/fixtures/camp_mrkdwn_corpus.json').readAsStringSync()) as Map<String, dynamic>;
  final inputs = {
    for (final c in docCorpus['doc'] as List) (c as Map)['input'] as String,
    for (final c in mdCorpus['cases'] as List) (c as Map)['input'] as String,
  };

  for (final input in inputs) {
    test('editor round trip: ${input.split('\n').first}', () {
      final want = campDocToMrkdwn(campMrkdwnToDoc(input));
      final ops = campMrkdwnToDelta(input);
      expect(campDeltaToMrkdwn(ops), want, reason: input);
      // through a real Quill document (it merges / normalises ops)
      final doc = Document.fromJson(ops);
      expect(campDeltaToMrkdwn(doc.toDelta().toJson()), want, reason: input);
    });
  }

  test('code block language and mention chips survive', () {
    final ops = campMrkdwnToDelta('hi @[7:Ann B] @here\n```sql\nSELECT 1;\n```');
    expect(ops.any((o) => o['insert'] is Map && (o['insert'] as Map).containsKey(campEmbedMention)), isTrue);
    expect(ops.any((o) => (o['attributes'] as Map?)?['code-block'] == 'sql'), isTrue);
  });
}
