import 'package:flutter/material.dart';

import '../core/nx_motion.dart';

/// How a menu / popover appears: fades in while growing a little from [alignment].
///
/// The card is laid out and painted once. While it moves, the finished picture is scaled
/// ([ScaleTransition.filterQuality]) — text is not drawn again at every size in between,
/// which made the letters shimmer and cost low-end phones frames.
class NxPopTransition extends StatefulWidget {
  const NxPopTransition({super.key, required this.animation, required this.child, this.alignment = Alignment.center});

  final Animation<double> animation;
  final Alignment alignment;
  final Widget child;

  @override
  State<NxPopTransition> createState() => _NxPopTransitionState();
}

class _NxPopTransitionState extends State<NxPopTransition> {
  late CurvedAnimation _curved = _curve();
  late Animation<double> _scale = _curved.drive(Tween(begin: NxMotion.popFrom, end: 1));

  CurvedAnimation _curve() => CurvedAnimation(parent: widget.animation, curve: NxMotion.settleCurve, reverseCurve: Curves.easeInCubic);

  @override
  void didUpdateWidget(NxPopTransition old) {
    super.didUpdateWidget(old);
    if (old.animation == widget.animation) return;
    _curved.dispose();
    _curved = _curve();
    _scale = _curved.drive(Tween(begin: NxMotion.popFrom, end: 1));
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _curved,
        child: ScaleTransition(
          scale: _scale,
          alignment: widget.alignment,
          filterQuality: FilterQuality.medium,
          child: RepaintBoundary(child: widget.child),
        ),
      );
}
