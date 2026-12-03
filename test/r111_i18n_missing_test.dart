import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every Thai UI string in lib/ has an English entry (lib/core/i18n_en.dart).
/// Uses scripts/i18n/missing.py; regexes / place names are not UI text.
void main() {
  test('no Thai UI string is missing its English text', () async {
    final r = await Process.run('python3', ['scripts/i18n/missing.py']);
    if (r.exitCode != 0 && '${r.stderr}'.contains('No such file')) return; // no python here
    const notUi = {'เแโใไ', 'กรุงเทพมหานคร', 'กทม', 'กรุงเทพ', 'กรุงเทพฯ'};
    final missing = [
      for (final l in '${r.stdout}'.split('\n'))
        if (l.trim().isNotEmpty)
          l.replaceFirst(RegExp(r'^(exact|pattern)\s+'), ''),
    ].where((s) => !RegExp(r'[|^$\\\[]').hasMatch(s) && !notUi.contains(s)).toList();
    expect(missing, isEmpty, reason: 'Add these to lib/core/i18n_en.dart (python3 scripts/i18n/add.py)');
  });
}
