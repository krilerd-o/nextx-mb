import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/ui_font.dart';
import 'package:nextx_mobile/widgets/nx_ui_scale.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stacked marks above (่ on ี / ื, ้ on ื) and below (ู, ญ) the letters.
const _thai = 'ปู่ ที่ ฟื้น ญี่ปุ่น ฐานข้อมูล';
const _big = 100.0;

Future<void> _loadFonts() async {
  for (final f in kUiFonts) {
    final loader = FontLoader(f.family);
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/${f.family}-$w.ttf').readAsBytesSync())));
    }
    await loader.load();
  }
}

/// How far the ink of [_thai] goes outside its line box (top, bottom), as a part of the font size.
Future<(double, double)> _overflow(TextStyle style) async {
  const pad = 80.0;
  final tp = TextPainter(text: TextSpan(text: _thai, style: style), textDirection: TextDirection.ltr)..layout();
  final rec = ui.PictureRecorder();
  tp.paint(Canvas(rec), const Offset(8, pad));
  final img = await rec.endRecording().toImage(tp.width.ceil() + 16, (tp.height + pad * 2).ceil());
  final data = (await img.toByteData())!;
  var first = -1, last = 0;
  for (var y = 0; y < img.height; y++) {
    for (var x = 0; x < img.width; x++) {
      if (data.getUint8((y * img.width + x) * 4 + 3) > 40) {
        if (first < 0) first = y;
        last = y;
        break;
      }
    }
  }
  final size = style.fontSize!;
  return ((pad - first) / size, (last + 1 - pad - tp.height) / size);
}

void main() {
  group('fonts', () {
    test('the saved look is in place before the first frame', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({'ui_font': 'kanit', 'ui_scale': 1.1, 'theme_mode': 2});
      final prefs = await SharedPreferences.getInstance();
      final config = AppConfig(prefs: prefs);
      // Nothing awaited since the constructor: this is what the first build reads.
      expect(config.isReady, isFalse);
      expect(config.uiFontId, 'kanit');
      expect(config.uiScale, 1.1);
      expect(config.themeMode, ThemeMode.dark);
    });

    testWidgets('tone marks stay inside the line box in every font and text style', (tester) async {
      await tester.runAsync(() async {
        await _loadFonts();
        for (final f in kUiFonts) {
          final t = AppTheme.themed(brightness: Brightness.light, family: f.family).textTheme;
          for (final (name, s) in [
            ('displayMedium', t.displayMedium!),
            ('headlineMedium', t.headlineMedium!),
            ('titleLarge', t.titleLarge!),
            ('titleMedium', t.titleMedium!),
            ('titleSmall', t.titleSmall!),
            ('bodyMedium', t.bodyMedium!),
            ('bodySmall', t.bodySmall!),
            ('labelMedium', t.labelMedium!),
          ]) {
            expect(s.height, isNotNull, reason: '${f.family} $name');
            final (top, bottom) = await _overflow(TextStyle(
              fontFamily: f.family,
              fontSize: _big,
              fontWeight: s.fontWeight,
              height: s.height,
              leadingDistribution: TextLeadingDistribution.even,
              color: Colors.black,
            ));
            // 0.06 of the font size is under a pixel at body size.
            expect(top, lessThanOrEqualTo(0.06), reason: '${f.family} $name: marks cut at the top');
            expect(bottom, lessThanOrEqualTo(0.06), reason: '${f.family} $name: vowels cut at the bottom');
          }
        }
      });
    });

    test('text scaler keeps small text readable and follows the phone', () {
      const s = NxTextScaler(TextScaler.noScaling, 0.8);
      expect(s.scale(20), 16);
      expect(s.scale(11), 10, reason: 'never shrunk under 10 px');
      expect(s.scale(9), 9, reason: 'a size already under 10 px is left as designed');
      expect(s.scale(1), closeTo(0.8, 1e-9), reason: 'scale(1) still reads the ratio');
      expect(const NxTextScaler(TextScaler.linear(1.3), 0.9).scale(20), closeTo(23.4, 1e-9));
      expect(const NxTextScaler(TextScaler.noScaling, 1.1).scale(10), closeTo(11, 1e-9));
    });

    test('no weight heavier than the font files, no code font without an iOS name', () {
      final bad = <String>[];
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final src = f.readAsStringSync();
        if (src.contains('FontWeight.w900') || src.contains('FontWeight.black')) bad.add('${f.path}: w900 is drawn as fake bold');
        if (src.contains("fontFamily: 'monospace'")) bad.add('${f.path}: use kCodeFont + kCodeFontFallback');
      }
      expect(bad, isEmpty);
    });
  });
}
