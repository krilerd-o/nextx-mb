import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/i18n.dart';
import '../../../widgets/nx_icons.dart';

/// Messages up to this many lines always show in full (same as the web).
const chatCollapseMaxLines = 12;

/// A longer message folds to this many lines before "Show more" (same as the web).
const chatCollapseLines = 8;

/// A long message, Slack style: more than [maxLines] lines → the first [lines] lines, faded out, then "แสดงเพิ่มเติม";
/// open, "แสดงน้อยลง" folds it back. Short messages render as they are (no button).
///
/// The open / folded choice is kept in the page's [PageStorage] under [storageId], so
/// scrolling the message away and back does not fold it again.
class ChatCollapsible extends StatefulWidget {
  const ChatCollapsible({
    super.key,
    required this.child,
    required this.lineHeight,
    this.storageId,
    this.lines = chatCollapseLines,
    this.maxLines = chatCollapseMaxLines,
    this.forceOpen = false,
    this.linkColor,
  });

  final Widget child;

  /// Height of one line of the message text (font size × line height).
  final double lineHeight;
  final String? storageId;
  final int lines;

  /// Taller than this many lines → folded (12 lines or fewer show in full).
  final int maxLines;

  /// The message someone jumped to shows in full.
  final bool forceOpen;
  final Color? linkColor;

  @override
  State<ChatCollapsible> createState() => _ChatCollapsibleState();
}

class _ChatCollapsibleState extends State<ChatCollapsible> {
  bool _long = false;
  late bool _open = widget.forceOpen;

  String? get _key => widget.storageId == null ? null : 'chat-more-${widget.storageId}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final k = _key;
    if (k != null) {
      final saved = PageStorage.maybeOf(context)?.readState(context, identifier: k);
      if (saved is bool) _open = saved || widget.forceOpen;
    }
  }

  @override
  void didUpdateWidget(ChatCollapsible old) {
    super.didUpdateWidget(old);
    if (widget.forceOpen && !old.forceOpen) _open = true;
  }

  void _toggle() {
    setState(() => _open = !_open);
    final k = _key;
    if (k != null) PageStorage.maybeOf(context)?.writeState(context, _open, identifier: k);
  }

  void _onMeasured(bool long) {
    if (long == _long || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && long != _long) setState(() => _long = long);
    });
  }

  @override
  Widget build(BuildContext context) {
    final maxH = widget.lineHeight * widget.lines;
    final folded = _long && !_open;
    Widget body = _FoldBox(
      maxHeight: maxH,
      // ≤ maxLines show in full; half a line of slack so rounding never adds a button
      threshold: widget.lineHeight * widget.maxLines + widget.lineHeight * 0.5,
      folded: !_open,
      onMeasured: _onMeasured,
      child: widget.child,
    );
    if (folded) {
      body = ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Colors.black, Colors.black, Colors.transparent],
          stops: [0, ((r.height - widget.lineHeight * 1.3) / r.height).clamp(0.0, 1.0), 1],
        ).createShader(r),
        child: body,
      );
    }
    if (!_long) return body;
    final color = widget.linkColor ?? const Color(0xFF1264A3);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      body,
      InkWell(
        key: ValueKey('chat-more-${widget.storageId ?? ''}'),
        onTap: _toggle,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 4, 6, 2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(_open ? tr('แสดงน้อยลง') : tr('แสดงเพิ่มเติม'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
            const SizedBox(width: 2),
            Icon(_open ? NxI.caretUp : NxI.caretDown, size: 14, color: color),
          ]),
        ),
      ),
    ]);
  }
}

/// Lays its child out at full height, tells whether it is taller than [threshold],
/// and when [folded] takes only [maxHeight] (the rest clipped).
class _FoldBox extends SingleChildRenderObjectWidget {
  const _FoldBox({required this.maxHeight, required this.threshold, required this.folded, required this.onMeasured, required super.child});
  final double maxHeight;
  final double threshold;
  final bool folded;
  final ValueChanged<bool> onMeasured;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFold(maxHeight, threshold, folded, onMeasured);

  @override
  void updateRenderObject(BuildContext context, _RenderFold r) {
    r
      ..maxH = maxHeight
      ..threshold = threshold
      ..folded = folded
      ..onMeasured = onMeasured;
  }
}

class _RenderFold extends RenderProxyBox {
  _RenderFold(this._maxH, this._threshold, this._folded, this.onMeasured);
  double _maxH;
  double _threshold;
  bool _folded;
  ValueChanged<bool> onMeasured;
  bool _over = false;

  set maxH(double v) {
    if (v == _maxH) return;
    _maxH = v;
    markNeedsLayout();
  }

  set threshold(double v) {
    if (v == _threshold) return;
    _threshold = v;
    markNeedsLayout();
  }

  set folded(bool v) {
    if (v == _folded) return;
    _folded = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    c.layout(constraints.copyWith(minHeight: 0, maxHeight: double.infinity), parentUsesSize: true);
    final full = c.size.height;
    _over = full > _threshold;
    onMeasured(_over);
    size = constraints.constrain(Size(c.size.width, _over && _folded ? _maxH : full));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    if (_over && _folded) {
      layer = context.pushClipRect(needsCompositing, offset, Offset.zero & size, super.paint, oldLayer: layer as ClipRectLayer?);
    } else {
      layer = null;
      super.paint(context, offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (_over && _folded && !(Offset.zero & size).contains(position)) return false;
    return super.hitTestChildren(result, position: position);
  }
}
