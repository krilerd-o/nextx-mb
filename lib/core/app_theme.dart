import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../widgets/fields/nx_field_chrome.dart';
import '../widgets/nx_icons.dart';
import 'ui_font.dart';

/// Atmosphere tokens — Inbox lavender fill, floating cards, comfortable ink.
class AppTheme {
  AppTheme._();

  /// Default accent: the deep navy of the app icon — AppConfig.accentOptions[0].
  static const Color primary = Color(0xFF16137E);

  static const Color ink = Color(0xFF1C1C1E);
  static const Color inkSecondary = Color(0xFF6B7280);
  static const Color inkTertiary = Color(0xFF8E8E93);
  static const Color lightBg = Color(0xFFF6F7FB);
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color lightLine = Color(0x147C7C80);

  static const Color _darkSurface = Color(0xFF111114);
  static const Color _darkVariant = Color(0xFF1E1F28);
  static const Color _darkOn = Color(0xFFE7E7EA);
  static const Color _darkMuted = Color(0xFFA1A1AA);
  static const Color _darkOutline = Color(0xFF4E4E57);

  /// Default app font family (pubspec `fonts:`); the user can pick another
  /// one (see ui_font.dart) — read it from `Theme.of(context)`.
  static const String fontFamily = 'GoogleSans';

  static const double radius = 16;
  static const double cardRadius = 20;

  static ThemeData get dark => themed(brightness: Brightness.dark);
  static ThemeData get light => themed(brightness: Brightness.light);

  /// Built themes by (brightness, accent). Building a ThemeData is not free
  /// text themes, so rebuilding on every app notify caused visible hitches.
  static final Map<(Brightness, int, String), ThemeData> _cache = {};

  static ThemeData themed({required Brightness brightness, Color? accent, String family = fontFamily}) {
    final key = (brightness, (accent ?? primary).toARGB32(), family);
    return _cache[key] ??= _build(brightness: brightness, accent: accent, family: family);
  }

  /// Text / icon colour on a filled [bg]: white on deep colours; on light ones
  /// (pastel accents, yellow) a deep shade of [bg] itself, so the label matches
  /// the fill (brown on peach, green on mint) instead of flat black.
  static Color onColor(Color bg) {
    final white = contrast(bg, Colors.white);
    // White reads well down to ~3:1 on buttons (bold labels); below that a deep shade.
    if (white >= 3.0) return Colors.white;
    return deepShade(bg, 4.5);
  }

  /// [c] lightened (same hue, saturation kept — a clear blue, not lavender)
  /// until it reaches 3:1 against the dark page.
  static Color liftForDark(Color c) {
    if (contrast(c, _darkSurface) >= 3.0) return c;
    final hsl = HSLColor.fromColor(c);
    for (var l = hsl.lightness + 0.02; l < 0.9; l += 0.02) {
      final lifted = hsl.withLightness(l).toColor();
      if (contrast(lifted, _darkSurface) >= 3.0) return lifted;
    }
    return c;
  }

  /// [c] darkened just until it reaches [ratio] contrast against [c] itself.
  static Color deepShade(Color c, double ratio) {
    for (var t = 0.5; t < 0.95; t += 0.05) {
      final d = Color.lerp(c, Colors.black, t)!;
      if (contrast(d, c) >= ratio) return d;
    }
    return ink;
  }

  /// WCAG contrast ratio of two colours (1–21).
  static double contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  static ThemeData _build({required Brightness brightness, Color? accent, required String family}) {
    final isDark = brightness == Brightness.dark;
    // Dark mode: a very deep accent (the default navy, slate) would vanish on the
    // near-black page — lift it toward white, same hue, until it stands out.
    final primaryColor = isDark ? liftForDark(accent ?? primary) : (accent ?? primary);
    final onPrimaryColor = onColor(primaryColor);
    final container = isDark
        ? Color.lerp(primaryColor, _darkVariant, 0.55)!
        : Color.lerp(primaryColor, Colors.white, 0.86)!;
    // Text on the tinted container: a deep shade in light mode, a pale tint in dark mode.
    final onContainer = isDark ? Color.lerp(primaryColor, Colors.white, 0.85)! : Color.lerp(primaryColor, Colors.black, 0.6)!;
    final scheme = isDark
        ? ColorScheme.dark(
            primary: primaryColor,
            onPrimary: onPrimaryColor,
            primaryContainer: container,
            onPrimaryContainer: onContainer,
            secondary: primaryColor,
            // ColorScheme.dark leaves these black: black text / icons on indigo or red.
            onSecondary: onPrimaryColor,
            secondaryContainer: container,
            onSecondaryContainer: onContainer,
            tertiary: primaryColor,
            onTertiary: onPrimaryColor,
            tertiaryContainer: container,
            onTertiaryContainer: onContainer,
            error: const Color(0xFFF87171),
            onError: ink,
            errorContainer: const Color(0xFF5C1A22),
            onErrorContainer: const Color(0xFFFFDAD9),
            surface: _darkSurface,
            onSurface: _darkOn,
            surfaceContainerHighest: _darkVariant,
            onSurfaceVariant: _darkMuted,
            outline: _darkOutline,
            outlineVariant: const Color(0xFF2A2A31),
          )
        : ColorScheme.light(
            primary: primaryColor,
            onPrimary: onPrimaryColor,
            primaryContainer: container,
            // ColorScheme.light defaults this to onPrimary (white) — unreadable
            // on the pale container (tip banners, avatar chips). Use a deep
            // shade of the accent instead.
            onPrimaryContainer: onContainer,
            secondary: primaryColor,
            onSecondary: onPrimaryColor,
            // Tonal buttons (IconButton.filledTonal, FilledButton.tonal) were solid accent
            // with a same-colour icon: the icon sank. A real pale container instead.
            secondaryContainer: container,
            onSecondaryContainer: onContainer,
            tertiary: primaryColor,
            onTertiary: onPrimaryColor,
            tertiaryContainer: container,
            onTertiaryContainer: onContainer,
            errorContainer: const Color(0xFFFDE8EA),
            onErrorContainer: const Color(0xFF8C0016),
            surface: lightCard,
            onSurface: ink,
            surfaceContainerHighest: lightBg,
            onSurfaceVariant: inkSecondary,
            outline: const Color(0xFFD1D1D6),
            outlineVariant: const Color(0xFFE5E7EB),
          );
    final scaffold = isDark ? _darkSurface : lightBg;
    final cardColor = isDark ? _darkVariant : lightCard;
    return _base(
      family: family,
      brightness: brightness,
      scheme: scheme,
      scaffold: scaffold,
      card: cardColor,
      cta: primaryColor,
      onCta: onPrimaryColor,
      atmosphere: NxAtmosphereTokens(top: scaffold, mid: scaffold, bottom: scaffold, cardElevated: cardColor),
    );
  }

  static ThemeData _base({
    required String family,
    required Brightness brightness,
    required ColorScheme scheme,
    required Color scaffold,
    required Color card,
    required Color cta,
    required Color onCta,
    required NxAtmosphereTokens atmosphere,
  }) {
    final isDark = brightness == Brightness.dark;
    final text = _uiText(scheme, family);
    // Component styles (chips, snack bars, field labels) name the chosen font
    // too — otherwise they fall back to the system font.
    final fallback = uiFontFallback(family);
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      canvasColor: scaffold,
      scaffoldBackgroundColor: scaffold,
      fontFamily: family,
      fontFamilyFallback: uiFontFallback(family),
      // Pages opened by the router move like the ones [nxPush] opens (both used to be seen
      // side by side on Android, each with its own movement and timing).
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      }),
      dialogTheme: DialogThemeData(
        backgroundColor: card,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(cardRadius)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: card,
        elevation: 0,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      ),
      appBarTheme: AppBarTheme(
        centerTitle: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: card,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: text.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
          letterSpacing: -0.2,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: card,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(cardRadius)),
        clipBehavior: Clip.antiAlias,
      ),
      // Buttons read as buttons: one height (48), a rounded-rect shape, a soft
      // accent-tinted lift that sinks when pressed. No colours on FilledButton:
      // they would also apply to FilledButton.tonal (pale container).
      filledButtonTheme: FilledButtonThemeData(style: _filledStyle(scheme, isDark, family)),
      outlinedButtonTheme: OutlinedButtonThemeData(style: _outlinedStyle(scheme, card, isDark, family)),
      textButtonTheme: TextButtonThemeData(style: _textStyle(scheme, isDark, family)),
      elevatedButtonTheme: ElevatedButtonThemeData(style: _outlinedStyle(scheme, card, isDark, family)),
      segmentedButtonTheme: SegmentedButtonThemeData(style: _segmentedStyle(scheme, card, isDark, family)),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        elevation: 4,
        focusElevation: 4,
        hoverElevation: 6,
        highlightElevation: 1,
        backgroundColor: cta,
        foregroundColor: onCta,
        shape: const CircleBorder(),
      ),
      // Chips must read as "pills" on any surface (cards and sheets are
      // _darkVariant in dark mode): a lighter fill plus a hairline outline;
      // selected = solid accent with white text.
      // Explicit: ColorScheme.dark() without inversePrimary made the "เลิกทำ"
      // action white on a light bar.
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? const Color(0xFF2C2C34) : const Color(0xFF1F2937),
        contentTextStyle: TextStyle(
          fontFamily: family,
          fontFamilyFallback: fallback,
          color: Colors.white,
          fontSize: 14,
        ),
        actionTextColor: Color.lerp(scheme.primary, Colors.white, isDark ? 0.45 : 0.55),
        closeIconColor: Colors.white70,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      chipTheme: ChipThemeData(
        side: WidgetStateBorderSide.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? BorderSide(color: scheme.primary)
              : BorderSide(color: isDark ? const Color(0xFF3A3B46) : const Color(0xFFE2E2E8)),
        ),
        shape: const StadiumBorder(),
        backgroundColor: isDark ? const Color(0xFF2A2B36) : const Color(0xFFF2F2F7),
        selectedColor: scheme.primary,
        // White on deep accents, ink on pastels (the default peach included).
        checkmarkColor: scheme.onPrimary,
        // Selected chips sit on the accent fill: their label follows onPrimary
        // (FilterChip / InputChip read this, not secondaryLabelStyle).
        labelStyle: TextStyle(
          fontFamily: family,
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w500,
          color: WidgetStateColor.resolveWith((states) => states.contains(WidgetState.disabled)
              ? (isDark ? _darkOn : ink).withValues(alpha: 0.38)
              : states.contains(WidgetState.selected)
                  ? scheme.onPrimary
                  : (isDark ? _darkOn : ink)),
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: family,
          fontFamilyFallback: fallback,
          fontWeight: FontWeight.w500,
          color: scheme.onPrimary,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        elevation: 0,
        height: 64,
        indicatorColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: family,
            fontFamilyFallback: fallback,
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
      ),
      // One input look app-wide — the Lead / entity form box (see NxFieldStyle).
      inputDecorationTheme: NxFieldStyle.theme(scheme, fontFamily: family, fontFamilyFallback: fallback),
      textTheme: text,
      // Thin, soft lines + light-stroke icons in a muted colour (not pure black).
      dividerTheme: DividerThemeData(thickness: 0.6, space: 1, color: scheme.outlineVariant),
      iconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 22),
      // Built-in back / close / menu buttons use Lucide too (same as every other icon).
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) => const Icon(NxI.arrowLeft),
        closeButtonIconBuilder: (_) => const Icon(NxI.x),
        drawerButtonIconBuilder: (_) => const Icon(NxI.listBullets),
        endDrawerButtonIconBuilder: (_) => const Icon(NxI.listBullets),
      ),
      extensions: [atmosphere],
    );
  }

  /// Button corner radius (rounded rect, not a pill) and height.
  static const double buttonRadius = 14;
  static const double buttonHeight = 48;

  static const _buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(buttonRadius)));
  static const _buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 12);

  /// Lift that drops when the button is pressed or disabled.
  static WidgetStateProperty<double> _lift(double rest) => WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.disabled) || s.contains(WidgetState.pressed)) return 0;
        if (s.contains(WidgetState.hovered)) return rest + 1;
        return rest;
      });

  static TextStyle _label(String family) => TextStyle(
        fontFamily: family,
        fontFamilyFallback: uiFontFallback(family),
        fontSize: 15,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
      );

  static ButtonStyle _filledStyle(ColorScheme cs, bool isDark, String family) => ButtonStyle(
        // Disabled = a faded tint of the accent, not a flat grey slab.
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
            ? (isDark ? Color.lerp(cs.primary, _darkVariant, 0.84)! : Color.lerp(cs.primary, Colors.white, 0.8)!)
            : null),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
            ? (isDark ? Color.lerp(cs.primary, Colors.white, 0.5)!.withValues(alpha: 0.6) : cs.onPrimaryContainer.withValues(alpha: 0.55))
            : null),
        // Lit from above: a light sheen over whatever fill the button has.
        backgroundBuilder: _sheen,
        minimumSize: const WidgetStatePropertyAll(Size(64, buttonHeight)),
        padding: const WidgetStatePropertyAll(_buttonPadding),
        shape: const WidgetStatePropertyAll(_buttonShape),
        textStyle: WidgetStatePropertyAll(_label(family)),
        elevation: _lift(isDark ? 2 : 3),
        // Accent-tinted glow under the button instead of a grey drop shadow.
        shadowColor: WidgetStatePropertyAll(isDark ? Colors.black : cs.primary.withValues(alpha: 0.55)),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        animationDuration: const Duration(milliseconds: 120),
      );

  /// Secondary button: a raised surface faintly tinted with the accent, an
  /// accent-tinted border and a deep accent label, so it matches the theme.
  static ButtonStyle _outlinedStyle(ColorScheme cs, Color card, bool isDark, String family) {
    final border = isDark ? Color.lerp(cs.primary, _darkVariant, 0.55)! : Color.lerp(cs.primary, Colors.white, 0.6)!;
    final fill = isDark
        ? Color.alphaBlend(cs.primary.withValues(alpha: 0.10), const Color(0xFF262732))
        : Color.alphaBlend(cs.primary.withValues(alpha: 0.05), card);
    final label = _accentText(cs, isDark);
    final off = cs.onSurface.withValues(alpha: 0.38);
    return ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(64, buttonHeight)),
      padding: const WidgetStatePropertyAll(_buttonPadding),
      shape: const WidgetStatePropertyAll(_buttonShape),
      textStyle: WidgetStatePropertyAll(_label(family)),
      backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? fill.withValues(alpha: 0.6) : fill),
      foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? off : label),
      iconColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? off : label),
      side: WidgetStateProperty.resolveWith(
        (s) => BorderSide(color: s.contains(WidgetState.disabled) ? cs.outlineVariant : border),
      ),
      elevation: _lift(1),
      shadowColor: WidgetStatePropertyAll(isDark ? Colors.black.withValues(alpha: 0.6) : cs.primary.withValues(alpha: 0.25)),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      animationDuration: const Duration(milliseconds: 120),
    );
  }

  /// Link-style button: accent text deep enough to read on white (the pastel
  /// default accent alone is ~2:1 on white).
  static ButtonStyle _textStyle(ColorScheme cs, bool isDark, String family) => ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14, vertical: 8)),
        shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)))),
        textStyle: WidgetStatePropertyAll(_label(family)),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? cs.onSurface.withValues(alpha: 0.38) : _accentText(cs, isDark),
        ),
      );

  /// Selected segment = the pale accent container with a deep accent label
  /// (not a solid block); the others are plain with an accent-tinted border.
  static ButtonStyle _segmentedStyle(ColorScheme cs, Color card, bool isDark, String family) {
    final border = isDark ? Color.lerp(cs.primary, _darkVariant, 0.55)! : Color.lerp(cs.primary, Colors.white, 0.6)!;
    return ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 44)),
      shape: const WidgetStatePropertyAll(_buttonShape),
      textStyle: WidgetStatePropertyAll(_label(family).copyWith(fontSize: 14)),
      backgroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? cs.primaryContainer : (isDark ? const Color(0xFF262732) : card),
      ),
      foregroundColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.disabled)) return cs.onSurface.withValues(alpha: 0.38);
        return s.contains(WidgetState.selected) ? cs.onPrimaryContainer : cs.onSurfaceVariant;
      }),
      iconColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? cs.onPrimaryContainer : cs.onSurfaceVariant),
      side: WidgetStatePropertyAll(BorderSide(color: border)),
    );
  }

  /// Top-lit sheen for filled buttons; works on any fill colour (accent, tonal, red).
  static Widget _sheen(BuildContext context, Set<WidgetState> states, Widget? child) {
    if (states.contains(WidgetState.disabled)) return child ?? const SizedBox.shrink();
    final dark = Theme.of(context).brightness == Brightness.dark;
    // The button does not clip its background: cut the sheen to the button's own shape.
    final shape = context.findAncestorWidgetOfExactType<Material>()?.shape ?? _buttonShape;
    return ClipPath(
      clipper: ShapeBorderClipper(shape: shape, textDirection: Directionality.maybeOf(context)),
      child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.12 : 0.22),
            Colors.white.withValues(alpha: 0),
            Colors.black.withValues(alpha: dark ? 0.10 : 0.06),
          ],
          stops: const [0, 0.55, 1],
        ),
      ),
      child: child,
      ),
    );
  }

  /// Accent used as text on the page background: darkened in light mode when
  /// the accent itself is too pale to read on white.
  static Color _accentText(ColorScheme cs, bool isDark) {
    if (isDark) return Color.lerp(cs.primary, Colors.white, 0.15)!;
    var c = cs.primary;
    for (var t = 0.1; contrast(c, Colors.white) < 3.6 && t <= 0.6; t += 0.1) {
      c = Color.lerp(cs.primary, Colors.black, t)!;
    }
    return c;
  }

  static TextTheme _uiText(ColorScheme scheme, String family) {
    // Every style names its line height: Material's own (1.12–1.33 for titles) are made for
    // Latin and cut Thai tone marks off (see UiFont.lineHeight).
    final lh = uiLineHeight(family);
    double atLeast(double h) => h > lh ? h : lh;
    final base = TextTheme(
      displayLarge: TextStyle(
        fontSize: 44,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
        height: lh,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      displayMedium: TextStyle(fontSize: 32, fontWeight: FontWeight.w600, letterSpacing: -0.5, height: lh),
      displaySmall: TextStyle(height: lh),
      headlineLarge: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, letterSpacing: -0.5, height: lh),
      headlineMedium: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: -0.4, height: lh),
      headlineSmall: TextStyle(height: lh),
      titleLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, height: lh),
      titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: atLeast(1.5)),
      titleSmall: TextStyle(height: atLeast(1.43)),
      bodyLarge: TextStyle(fontSize: 16, fontWeight: FontWeight.w400, height: lh),
      bodyMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w400, height: lh),
      bodySmall: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, height: lh),
      labelLarge: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: atLeast(1.43)),
      labelMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, height: lh),
      labelSmall: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, height: atLeast(1.45)),
    );
    // The chosen font everywhere (bundled in assets/fonts — no network, no flicker).
    return base.apply(
      fontFamily: family,
      fontFamilyFallback: uiFontFallback(family),
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );
  }
}

@immutable
class NxAtmosphereTokens extends ThemeExtension<NxAtmosphereTokens> {
  const NxAtmosphereTokens({required this.top, required this.mid, required this.bottom, required this.cardElevated});

  final Color top;
  final Color mid;
  final Color bottom;
  final Color cardElevated;

  Color get atmosphereTop => top;

  static NxAtmosphereTokens of(BuildContext context) {
    return Theme.of(context).extension<NxAtmosphereTokens>() ??
        const NxAtmosphereTokens(
          top: AppTheme.lightBg,
          mid: AppTheme.lightBg,
          bottom: AppTheme.lightBg,
          cardElevated: Colors.white,
        );
  }

  @override
  NxAtmosphereTokens copyWith({Color? top, Color? mid, Color? bottom, Color? cardElevated}) {
    return NxAtmosphereTokens(
      top: top ?? this.top,
      mid: mid ?? this.mid,
      bottom: bottom ?? this.bottom,
      cardElevated: cardElevated ?? this.cardElevated,
    );
  }

  @override
  NxAtmosphereTokens lerp(ThemeExtension<NxAtmosphereTokens>? other, double t) {
    if (other is! NxAtmosphereTokens) return this;
    return NxAtmosphereTokens(
      top: Color.lerp(top, other.top, t)!,
      mid: Color.lerp(mid, other.mid, t)!,
      bottom: Color.lerp(bottom, other.bottom, t)!,
      cardElevated: Color.lerp(cardElevated, other.cardElevated, t)!,
    );
  }
}

/// The accent as text / icon on the page or a card: lightened in dark mode
/// (a deep navy would sink into the near-black surface) and darkened in light
/// mode for pale accents, until it reads at [ratio]:1.
extension NxAccentInk on ColorScheme {
  // Dark mode aims higher (6:1) so it still reads on raised cards / bubbles.
  Color get accentInk => accentOn(surface, ratio: brightness == Brightness.dark ? 6.0 : 4.5);

  Color accentOn(Color bg, {double ratio = 4.5}) {
    var c = primary;
    final dark = brightness == Brightness.dark;
    for (var t = 0.1; AppTheme.contrast(c, bg) < ratio && t <= 0.8; t += 0.1) {
      c = Color.lerp(primary, dark ? Colors.white : Colors.black, t)!;
    }
    return c;
  }
}
