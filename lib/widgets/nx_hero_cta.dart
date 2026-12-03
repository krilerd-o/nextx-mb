import 'package:flutter/material.dart';

import 'nx_press_scale.dart';
import '../core/app_theme.dart';
import '../core/i18n.dart';

class NxHeroCta extends StatelessWidget {
  const NxHeroCta({
    super.key,
    required this.label,
    this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return NxPressScale(
      onTap: busy ? null : onPressed,
      child: SizedBox(
        width: double.infinity,
        height: 52,
        child: DecoratedBox(
          decoration: _decoration(theme, enabled: onPressed != null && !busy),
          child: Center(
            child: busy
                ? SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.onPrimary),
                  )
                : Text(
                    tr(label),
                    style: theme.textTheme.titleMedium?.copyWith(
                      // White on deep accents, dark ink on pastel ones (theme decides).
                      color: theme.colorScheme.onPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  /// A lit-from-above accent fill with a soft accent glow; flat when disabled.
  static BoxDecoration _decoration(ThemeData theme, {required bool enabled}) {
    final c = theme.colorScheme.primary;
    const radius = BorderRadius.all(Radius.circular(AppTheme.buttonRadius));
    if (!enabled) return BoxDecoration(color: c.withValues(alpha: 0.45), borderRadius: radius);
    final dark = theme.brightness == Brightness.dark;
    return BoxDecoration(
      borderRadius: radius,
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color.lerp(c, Colors.white, 0.14)!, c],
      ),
      border: Border.all(color: Colors.white.withValues(alpha: dark ? 0.08 : 0.18)),
      boxShadow: [
        BoxShadow(color: (dark ? Colors.black : c).withValues(alpha: dark ? 0.5 : 0.38), blurRadius: 14, offset: const Offset(0, 5)),
      ],
    );
  }
}
