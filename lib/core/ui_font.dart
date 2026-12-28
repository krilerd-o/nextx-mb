/// App fonts — the same choices as the web (frontend/src/constants/uiFonts.js).
/// All are bundled in assets/fonts (no network). Thai text falls back to
/// IBM Plex Sans Thai / Noto Sans Thai, like the web font stack.
class UiFont {
  const UiFont(this.id, this.family, this.label, this.lineHeight);

  /// Stored id (same ids as the web).
  final String id;

  /// pubspec `fonts:` family.
  final String family;

  /// Name shown in the picker.
  final String label;

  /// Smallest line height (× font size) that holds a tone mark stacked on an upper vowel
  /// ("ที่", "ฟื้น"). Flutter clips an ellipsized text to its line boxes, so with less than
  /// this the top of those marks is cut off. Measured on the bundled files
  /// (test/r120_smooth_ui_test.dart checks them) and kept as small as that allows, so lists stay compact.
  final double lineHeight;
}

/// Default font — Google Sans, same as the web (covers Latin and Thai; IBM Plex Sans Thai as fallback).
const String kDefaultUiFontId = 'google_sans';

const List<UiFont> kUiFonts = [
  UiFont('google_sans', 'GoogleSans', 'Google Sans', 1.42),
  UiFont('ibm_plex_sans_thai', 'IBMPlexSansThai', 'IBM Plex Sans Thai', 1.6),
  UiFont('noto_sans_thai', 'NotoSansThai', 'Noto Sans Thai', 1.46),
  UiFont('sarabun', 'Sarabun', 'Sarabun', 1.6),
  UiFont('bai_jamjuree', 'BaiJamjuree', 'Bai Jamjuree', 1.6),
  UiFont('maitree', 'Maitree', 'Maitree', 1.6),
  UiFont('kanit', 'Kanit', 'Kanit', 1.4),
  UiFont('noto_sans_thai_looped', 'NotoSansThaiLooped', 'Noto Sans Thai Looped', 1.46),
  UiFont('playpen_sans_thai', 'PlaypenSansThai', 'Playpen Sans Thai', 1.7),
];

/// Known id or the default (Google Sans).
String resolveUiFontId(String? id) =>
    kUiFonts.any((f) => f.id == id) ? id! : kDefaultUiFontId;

UiFont uiFontById(String? id) {
  final r = resolveUiFontId(id);
  return kUiFonts.firstWhere((f) => f.id == r);
}

/// Line height for text in [family] (see [UiFont.lineHeight]).
double uiLineHeight(String family) {
  for (final f in kUiFonts) {
    if (f.family == family) return f.lineHeight;
  }
  return kUiFonts.first.lineHeight;
}

/// Code / links in a fixed-width face. 'monospace' is an Android name: iOS has no such
/// family and needs Menlo named, or it draws code in the first (proportional) fallback.
const String kCodeFont = 'monospace';
const List<String> kCodeFontFallback = ['Menlo', 'Courier', 'IBMPlexSansThai', 'NotoSansThai'];

/// Fallback chain for glyphs a font lacks (Thai first).
List<String> uiFontFallback(String family) => [
  if (family != 'IBMPlexSansThai') 'IBMPlexSansThai',
  if (family != 'NotoSansThai') 'NotoSansThai',
  'Leelawadee UI',
  'Tahoma',
  'sans-serif',
];

/// Screen scale steps (Settings → ขนาดจอ). Default 90%.
const List<double> kUiScales = [0.8, 0.85, 0.9, 0.95, 1.0, 1.05, 1.1];
const double kDefaultUiScale = 0.9;

double resolveUiScale(double? v) {
  if (v == null) return kDefaultUiScale;
  for (final s in kUiScales) {
    if ((s - v).abs() < 0.001) return s;
  }
  return kDefaultUiScale;
}
