import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/i18n.dart';

/// Star colour of every rating (amber reads on light and dark pages).
const kNxStarColor = Color(0xFFF5B700);

/// 1–[max] stars. Tap a star to set the value; [onChanged] null = read-only
/// (no tap targets, smaller gaps). Stars are painted (filled / outline), so
/// they need no icon font.
class NxStarRating extends StatelessWidget {
  const NxStarRating({
    super.key,
    required this.value,
    this.onChanged,
    this.max = 5,
    this.size = 28,
    this.spacing,
    this.color,
    this.keyPrefix = 'star',
  });

  final int value;
  final ValueChanged<int>? onChanged;
  final int max;
  final double size;

  /// Gap between stars (default: 18% of [size] when tappable, 6% read-only).
  final double? spacing;
  final Color? color;

  /// Each tappable star gets `ValueKey('$keyPrefix-$n')`.
  final String keyPrefix;

  bool get readOnly => onChanged == null;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final on = color ?? kNxStarColor;
    final off = cs.outline.withValues(alpha: 0.7);
    final gap = spacing ?? size * (readOnly ? 0.06 : 0.18);
    final stars = <Widget>[];
    for (var i = 1; i <= max; i++) {
      final star = CustomPaint(size: Size.square(size), painter: _StarPainter(filled: i <= value, color: i <= value ? on : off));
      if (readOnly) {
        stars.add(star);
      } else {
        stars.add(Semantics(
          button: true,
          selected: i == value,
          label: tr('$i ดาว'),
          child: InkResponse(
            key: ValueKey('$keyPrefix-$i'),
            radius: size * 0.75,
            onTap: () {
              HapticFeedback.selectionClick();
              onChanged!(i);
            },
            child: Padding(padding: EdgeInsets.all(size * 0.12), child: star),
          ),
        ));
      }
      if (i < max) stars.add(SizedBox(width: gap));
    }
    final row = Row(mainAxisSize: MainAxisSize.min, children: stars);
    return readOnly ? Semantics(label: tr('$value จาก $max ดาว'), child: ExcludeSemantics(child: row)) : row;
  }
}

class _StarPainter extends CustomPainter {
  _StarPainter({required this.filled, required this.color});
  final bool filled;
  final Color color;

  static Path star(Size s) {
    final c = Offset(s.width / 2, s.height / 2 + s.height * 0.03);
    final outer = s.width / 2;
    final inner = outer * 0.48;
    final p = Path();
    for (var i = 0; i < 10; i++) {
      final r = i.isEven ? outer : inner;
      final a = -math.pi / 2 + i * math.pi / 5;
      final pt = Offset(c.dx + r * math.cos(a), c.dy + r * math.sin(a));
      i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
    }
    return p..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = math.max(1.2, size.width * 0.07);
    final path = star(Size(size.width - stroke, size.height - stroke)).shift(Offset(stroke / 2, stroke / 2));
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = stroke
      ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke;
    canvas.drawPath(path, paint);
    if (filled) canvas.drawPath(path, paint..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_StarPainter old) => old.filled != filled || old.color != color;
}

/// Thai word for a 1–5 score.
String reviewScoreLabel(int? score) => switch (score) {
      1 => tr('แย่มาก'),
      2 => tr('ไม่ค่อยดี'),
      3 => tr('พอใช้'),
      4 => tr('ดี'),
      5 => tr('ดีมาก'),
      _ => tr('ยังไม่ให้คะแนน'),
    };
