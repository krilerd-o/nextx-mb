import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app's icons are Lucide (via `NxI` in lib/widgets/nx_icons.dart); brand
/// marks come from Simple Icons. Material / Cupertino icons are not used.
void main() {
  test('lib/ uses Lucide icons (NxI), not Material or Cupertino icons', () {
    final bad = <String>[];
    final pattern = RegExp(r'(?<![A-Za-z_])(Icons|CupertinoIcons)\.[a-z]');
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (line.trimLeft().startsWith('//')) continue;
        if (pattern.hasMatch(line.replaceAll(RegExp(r'(Lucide|Simple)Icons\w*\.'), ''))) bad.add('${f.path}:${i + 1}: ${line.trim()}');
      }
    }
    expect(bad, isEmpty, reason: 'Use NxI.* (Lucide). Add a new name to lib/widgets/nx_icons.dart if needed.');
  });
}
