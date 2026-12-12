import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/widgets/nx_color_wheel_sheet.dart';
import 'package:nextx_mobile/widgets/settings_tiles.dart';

Future<AppConfig> _config(WidgetTester tester, [Map<String, Object> prefs = const {}]) async {
  SharedPreferences.setMockInitialValues(prefs);
  FlutterSecureStorage.setMockInitialValues({});
  // Built in the real zone so its start-up health request doesn't leave a
  // fake timer behind.
  final config = await tester.runAsync(() async {
    final c = AppConfig();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return c;
  });
  return config!;
}

void main() {
  test('hex helpers', () {
    expect(nxColorHex(const Color(0xFF0F766E)), '#0F766E');
    expect(nxParseHex('#0f766e'), const Color(0xFF0F766E));
    expect(nxParseHex('0F766E'), const Color(0xFF0F766E));
    expect(nxParseHex('nope'), isNull);
    expect(nxParseHex(null), isNull);
  });

  testWidgets('custom colour is saved, used, and cleared by a preset', (tester) async {
    final config = await _config(tester);
    expect(config.accentIsCustom, isFalse);
    await tester.runAsync(() => config.setCustomAccent(const Color(0xFF0F766E)));
    expect(config.accentIsCustom, isTrue);
    expect(config.accentColor, const Color(0xFF0F766E));
    expect(config.customAccentRecent.first, '#0F766E');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('accent_key'), 'custom');
    expect(prefs.getString('accent_custom_hex'), '#0F766E');

    await tester.runAsync(() => config.setAccentIndex(0));
    expect(config.accentIsCustom, isFalse);
    expect(config.accentColor, AppConfig.accentOptions[0]);
    // The custom colour stays in recent for next time.
    expect(config.customAccentRecent, contains('#0F766E'));
  });

  testWidgets('a saved custom colour is restored on start', (tester) async {
    final config = await _config(tester, {'accent_key': 'custom', 'accent_custom_hex': '#C2410C'});
    expect(config.accentIsCustom, isTrue);
    expect(config.accentColor, const Color(0xFFC2410C));
  });

  testWidgets('custom key without a hex falls back to the default preset', (tester) async {
    final config = await _config(tester, {'accent_key': 'custom'});
    expect(config.accentIsCustom, isFalse);
  });

  testWidgets('wheel sheet: HEX sets RGB, apply returns the colour', (tester) async {
    Color? result;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (c) => TextButton(
            onPressed: () async => result = await showNxColorWheelSheet(c, initial: const Color(0xFF2563EB), recent: const ['#0F766E']),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nx-color-wheel')), findsOneWidget);
    expect(find.byKey(const ValueKey('nx-color-chip-#0F766E')), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('nx-color-hex')), '#C2410C');
    await tester.pump();
    TextField field(String k) => tester.widget<TextField>(find.byKey(ValueKey(k)));
    expect(field('nx-color-r').controller!.text, '194');
    expect(field('nx-color-g').controller!.text, '65');
    expect(field('nx-color-b').controller!.text, '12');

    // RGB edits update HEX.
    await tester.enterText(find.byKey(const ValueKey('nx-color-g')), '255');
    await tester.pump();
    expect(field('nx-color-hex').controller!.text, '#C2FF0C');

    // Dragging on the wheel changes the colour.
    const before = '#C2FF0C';
    final wheel = tester.getCenter(find.byKey(const ValueKey('nx-color-wheel')));
    await tester.dragFrom(wheel + const Offset(-80, 0), const Offset(0, 20));
    await tester.pump();
    final picked = field('nx-color-hex').controller!.text;
    expect(picked, isNot(before));

    await tester.ensureVisible(find.byKey(const ValueKey('nx-color-apply')));
    await tester.tap(find.byKey(const ValueKey('nx-color-apply')));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(nxColorHex(result!), picked);
  });

  testWidgets('palette shows the wheel swatch only with onCustom', (tester) async {
    final config = await _config(tester);
    var opened = 0;
    Widget app(VoidCallback? onCustom) => ChangeNotifierProvider.value(
          value: config,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AccentPalette(selected: 0, onSelect: (_) {}, onCustom: onCustom),
              ),
            ),
          ),
        );
    await tester.pumpWidget(app(null));
    expect(find.byKey(const ValueKey('accent-custom')), findsNothing);
    await tester.pumpWidget(app(() => opened++));
    await tester.tap(find.byKey(const ValueKey('accent-custom')));
    expect(opened, 1);
  });
}
