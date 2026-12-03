import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every IconButton needs a tooltip: it is what TalkBack / VoiceOver reads,
/// and what a long-press shows. An icon alone says nothing to a screen reader.
/// Opt out with a `// No tooltip: <why>` comment right above (then wrap it in Semantics).
void main() {
  test('every IconButton in lib/ has a tooltip', () {
    final start = RegExp(r'\bIconButton(?:\.(?:filled|filledTonal|outlined))?\(');
    final missing = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final s = f.readAsStringSync();
      for (final m in start.allMatches(s)) {
        var i = m.end;
        var depth = 1;
        while (depth > 0 && i < s.length) {
          final c = s[i];
          if (c == '(') depth++;
          if (c == ')') depth--;
          i++;
        }
        // `// No tooltip:` just above = on purpose (e.g. above the Navigator's Overlay, where a Tooltip throws).
        final before = s.substring((m.start - 300).clamp(0, m.start), m.start);
        if (!s.substring(m.end, i).contains('tooltip:') && !before.contains('// No tooltip:')) {
          final line = '\n'.allMatches(s.substring(0, m.start)).length + 1;
          missing.add('${f.path}:$line');
        }
      }
    }
    expect(missing, isEmpty, reason: 'Add tooltip: tr(...) to these IconButtons');
  });
}
