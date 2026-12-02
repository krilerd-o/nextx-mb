import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import 'nx_icons.dart';

/// Snackbar with one action ("เลิกทำ", "เปิด", …) that always goes away by itself:
/// a ring counts the seconds down, the action is a real button, ✕ closes it at once.
///
/// Flutter keeps snackbars with an action on screen until tapped; this one never does
/// (`persist: false`). Tapping the action closes it with [SnackBarClosedReason.action], so
/// code that waits on `.closed` keeps working.
SnackBar nxActionSnackBar({
  required String text,
  String? subtitle,
  required String actionLabel,
  required VoidCallback onAction,
  Duration duration = const Duration(seconds: 6),
  Key? key,
  EdgeInsetsGeometry? margin,
}) {
  return SnackBar(
    key: key,
    duration: duration,
    persist: false,
    behavior: SnackBarBehavior.floating,
    margin: margin,
    padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
    content: _ActionSnackBody(text: text, subtitle: subtitle, actionLabel: actionLabel, onAction: onAction, duration: duration),
  );
}

/// Shows [nxActionSnackBar] (replacing the current one) and returns its controller.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? showNxActionSnack(
  BuildContext context, {
  required String text,
  String? subtitle,
  String actionLabel = 'เลิกทำ',
  required VoidCallback onAction,
  Duration duration = const Duration(seconds: 6),
  Key? key,
  EdgeInsetsGeometry? margin,
}) {
  final m = ScaffoldMessenger.maybeOf(context);
  if (m == null) return null;
  m.hideCurrentSnackBar();
  return m.showSnackBar(nxActionSnackBar(
    text: text,
    subtitle: subtitle,
    actionLabel: actionLabel,
    onAction: onAction,
    duration: duration,
    key: key,
    margin: margin,
  ));
}

class _ActionSnackBody extends StatelessWidget {
  const _ActionSnackBody({required this.text, required this.actionLabel, required this.onAction, required this.duration, this.subtitle});
  final String text;
  final String? subtitle;
  final String actionLabel;
  final VoidCallback onAction;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Snackbars sit on an inverse surface.
    final fg = theme.snackBarTheme.contentTextStyle?.color ?? theme.colorScheme.onInverseSurface;
    final accent = theme.snackBarTheme.actionTextColor ?? theme.colorScheme.inversePrimary;
    return Row(children: [
      Expanded(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(color: fg, fontWeight: subtitle == null ? null : FontWeight.w700)),
          if (subtitle != null) Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: fg.withValues(alpha: 0.8))),
        ]),
      ),
      const SizedBox(width: 8),
      // Seconds left, shrinking ring.
      TweenAnimationBuilder<double>(
        key: const ValueKey('nx-snack-countdown'),
        tween: Tween(begin: 1, end: 0),
        duration: duration,
        builder: (_, v, _) => SizedBox(
          width: 26,
          height: 26,
          child: Stack(alignment: Alignment.center, children: [
            CircularProgressIndicator(value: v, strokeWidth: 2.4, color: accent, backgroundColor: fg.withValues(alpha: 0.18)),
            Text(
              '${(v * duration.inSeconds).ceil()}',
              style: theme.textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ]),
        ),
      ),
      TextButton(
        key: const ValueKey('nx-snack-action'),
        style: TextButton.styleFrom(foregroundColor: accent, padding: const EdgeInsets.symmetric(horizontal: 12), minimumSize: const Size(0, 40)),
        onPressed: () {
          HapticFeedback.selectionClick();
          ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar(reason: SnackBarClosedReason.action);
          onAction();
        },
        child: Text(tr(actionLabel), style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      IconButton(
        key: const ValueKey('nx-snack-close'),
        tooltip: tr('ปิด'),
        visualDensity: VisualDensity.compact,
        color: fg.withValues(alpha: 0.85),
        onPressed: () => ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar(reason: SnackBarClosedReason.dismiss),
        icon: const Icon(NxI.x, size: 18),
      ),
    ]);
  }
}
