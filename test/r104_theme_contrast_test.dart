// Every accent, light and dark: text / icons on filled colours must stay readable
// (no icon sinking into a same-colour button, no black text on dark fills).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/widgets/nx_icon_button_style.dart';
import 'package:nextx_mobile/widgets/nx_icons.dart';

void main() {
  final accents = [AppTheme.primary, ...AppConfig.accentOptions];
  for (final b in Brightness.values) {
    test('$b: readable pairs for all ${accents.length} accents', () {
      for (final a in accents) {
        final s = AppTheme.themed(brightness: b, accent: a).colorScheme;
        final pairs = {
          'primary': (s.primary, s.onPrimary, 3.0),
          'secondary': (s.secondary, s.onSecondary, 3.0),
          'tertiary': (s.tertiary, s.onTertiary, 3.0),
          'primaryContainer': (s.primaryContainer, s.onPrimaryContainer, 4.5),
          'secondaryContainer (tonal buttons)': (s.secondaryContainer, s.onSecondaryContainer, 4.5),
          'tertiaryContainer': (s.tertiaryContainer, s.onTertiaryContainer, 4.5),
          'error': (s.error, s.onError, 4.5),
          'errorContainer': (s.errorContainer, s.onErrorContainer, 4.5),
          'surface': (s.surface, s.onSurface, 7.0),
          'inverseSurface (snackbars)': (s.inverseSurface, s.onInverseSurface, 4.5),
        };
        pairs.forEach((name, p) {
          final r = AppTheme.contrast(p.$1, p.$2);
          expect(r, greaterThanOrEqualTo(p.$3), reason: '$b accent ${a.toARGB32().toRadixString(16)} $name: ${r.toStringAsFixed(2)}');
        });
        // Tonal = a pale tint in light mode, not the solid accent.
        expect(s.secondaryContainer == s.primary, isFalse, reason: 'tonal fill must differ from the solid accent');
        // Dark mode: no black text on a dark / saturated fill.
        if (b == Brightness.dark) {
          for (final p in [(s.primaryContainer, s.onPrimaryContainer), (s.secondaryContainer, s.onSecondaryContainer), (s.errorContainer, s.onErrorContainer)]) {
            expect(p.$1.computeLuminance() < 0.2 && p.$2.computeLuminance() < 0.05, isFalse, reason: 'dark text on a dark fill');
          }
        }
      }
    });
  }

  test('pastel accents get a deep shade of themselves on filled buttons, deep accents white', () {
    for (final pastel in const [Color(0xFFFACC15), Color(0xFF34D399), Color(0xFFFB923C)]) {
      final on = AppTheme.onColor(pastel);
      expect(on, isNot(AppTheme.ink), reason: 'not flat black');
      expect(on, isNot(Colors.white));
      expect(AppTheme.contrast(on, pastel), greaterThanOrEqualTo(4.5));
      // Same hue family: the red/green/blue proportions follow the fill.
      expect(HSLColor.fromColor(on).hue, closeTo(HSLColor.fromColor(pastel).hue, 8));
    }
    expect(AppTheme.onColor(const Color(0xFF4F46E5)), Colors.white, reason: 'indigo');
    expect(AppTheme.onColor(const Color(0xFF0253CD)), Colors.white, reason: 'blue');
  });

  for (final b in Brightness.values) {
    testWidgets('$b: icons on filled / tonal buttons use the fill\'s colour; tonal buttons are pale', (tester) async {
      final theme = AppTheme.themed(brightness: b);
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Material(
          child: Builder(
            builder: (context) => Row(children: [
              IconButton.filled(key: const ValueKey('f'), style: nxFilledIconStyle(context), onPressed: () {}, icon: const Icon(NxI.plus)),
              IconButton.filledTonal(key: const ValueKey('t'), style: nxFilledIconStyle(context, tonal: true), onPressed: () {}, icon: const Icon(NxI.plus)),
              FilledButton.tonal(key: const ValueKey('ft'), onPressed: () {}, child: const Text('x')),
            ]),
          ),
        ),
      ));
      Color iconOf(String k) => IconTheme.of(tester.element(find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(Icon)))).color!;
      final cs = theme.colorScheme;
      expect(iconOf('f'), cs.onPrimary);
      expect(iconOf('t'), cs.onSecondaryContainer);
      expect(AppTheme.contrast(iconOf('f'), cs.primary), greaterThanOrEqualTo(3.0));
      final mat = tester.widget<Material>(find.descendant(of: find.byKey(const ValueKey('ft')), matching: find.byType(Material)).first);
      expect(mat.color, cs.secondaryContainer, reason: 'FilledButton.tonal is not forced to the solid accent');
    });
  }
}
