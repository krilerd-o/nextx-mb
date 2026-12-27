import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A shell tab that stays built while another one is on screen.
///
/// While [hidden] its animations stand still and it keeps the size and insets it had:
/// without this every open tab was laid out again on each frame of the keyboard sliding
/// in, unseen. State and scroll positions are untouched; the tab catches up in the frame
/// it is shown again. Text size and the like still pass through while hidden.
class NxHiddenTab extends StatefulWidget {
  const NxHiddenTab({super.key, required this.hidden, required this.child});

  final bool hidden;
  final Widget child;

  @override
  State<NxHiddenTab> createState() => _NxHiddenTabState();
}

class _NxHiddenTabState extends State<NxHiddenTab> {
  MediaQueryData? _held;

  @override
  Widget build(BuildContext context) {
    final now = MediaQuery.of(context);
    final held = _held;
    final data = widget.hidden && held != null
        ? now.copyWith(
            size: held.size,
            padding: held.padding,
            viewPadding: held.viewPadding,
            viewInsets: held.viewInsets,
            systemGestureInsets: held.systemGestureInsets,
            displayFeatures: held.displayFeatures,
          )
        : now;
    _held = data;
    return TickerMode(
      enabled: !widget.hidden,
      child: MediaQuery(
        data: data,
        child: _HeldSize(hold: widget.hidden, child: widget.child),
      ),
    );
  }
}

class _HeldSize extends SingleChildRenderObjectWidget {
  const _HeldSize({required this.hold, super.child});
  final bool hold;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHeldSize(hold);

  @override
  void updateRenderObject(BuildContext context, _RenderHeldSize renderObject) => renderObject.hold = hold;
}

class _RenderHeldSize extends RenderProxyBox {
  _RenderHeldSize(this._hold);

  bool _hold;
  set hold(bool v) {
    if (v == _hold) return;
    _hold = v;
    if (!v) markNeedsLayout();
  }

  BoxConstraints? _last;

  @override
  void performLayout() {
    final c = _hold ? (_last ?? constraints) : constraints;
    _last = c;
    final box = child;
    if (box == null) {
      size = constraints.smallest;
      return;
    }
    box.layout(c, parentUsesSize: true);
    size = constraints.constrain(box.size);
  }
}
