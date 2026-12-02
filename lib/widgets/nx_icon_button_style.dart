import 'package:flutter/material.dart';

/// Icon colour for filled / tonal icon buttons.
///
/// The app's `ThemeData.iconTheme` is a soft grey for plain icons; Flutter hands that
/// colour to every IconButton, so on `IconButton.filled` / `filledTonal` the icon came out
/// grey on the accent fill and sank. These buttons must use their fill's "on" colour.
ButtonStyle nxFilledIconStyle(BuildContext context, {bool tonal = false, ButtonStyle? style}) {
  final cs = Theme.of(context).colorScheme;
  final base = IconButton.styleFrom(
    foregroundColor: tonal ? cs.onSecondaryContainer : cs.onPrimary,
    disabledForegroundColor: cs.onSurface.withValues(alpha: 0.38),
  );
  // Anything the call site set itself still wins.
  return style == null ? base : style.merge(base);
}
