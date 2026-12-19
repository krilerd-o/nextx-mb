// Draws a message parsed by core/camp_mrkdwn.dart with the web's Camp look
// (features/camp/camp.css, components/chat/rich/chatRich.css): paragraphs keep
// their lines, bold / italic / strike, red inline code, link chips, @ chips,
// quotes, nested lists (1. a. i. / • ◦ ▪), headings, tables, dividers and code
// blocks with language, line numbers, wrap and copy.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/atom-one-light.dart';
import 'package:highlight/highlight.dart' show highlight, Node;

import '../../../core/camp_mrkdwn.dart';
import '../../../core/i18n.dart';
import '../../../widgets/nx_icons.dart';

/// Colours of the web's Camp message text, for light / dark and for text on my own coloured bubble.
class CampMdLook {
  const CampMdLook({
    required this.text,
    required this.muted,
    required this.link,
    required this.border,
    required this.softBg,
    required this.codeFg,
    required this.codeBg,
    required this.codeBorder,
    required this.mentionBg,
    required this.broadcastBg,
    required this.chipBg,
    required this.dark,
    required this.onBubble,
  });

  factory CampMdLook.of(BuildContext context, {required Color color, bool onBubble = false}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    if (onBubble) {
      return CampMdLook(
        text: color,
        muted: color.withValues(alpha: 0.9),
        link: color,
        border: color.withValues(alpha: 0.6),
        softBg: Colors.white.withValues(alpha: 0.12),
        codeFg: color,
        codeBg: Colors.white.withValues(alpha: 0.2),
        codeBorder: Colors.transparent,
        mentionBg: Colors.white.withValues(alpha: 0.25),
        broadcastBg: Colors.white.withValues(alpha: 0.25),
        chipBg: Colors.white.withValues(alpha: 0.2),
        dark: dark,
        onBubble: true,
      );
    }
    return CampMdLook(
      text: color,
      muted: cs.onSurfaceVariant,
      // --cx-link: primary 85% + on-surface; dark: #7dd3fc
      link: dark ? const Color(0xFF7DD3FC) : Color.lerp(cs.onSurface, cs.primary, 0.85)!,
      border: dark ? Colors.white.withValues(alpha: 0.14) : Colors.black.withValues(alpha: 0.12),
      softBg: dark ? cs.surfaceContainerHigh : const Color(0xFFF4F5F7),
      codeFg: dark ? const Color(0xFFF0789B) : const Color(0xFFC01343),
      codeBg: dark ? const Color(0xFFE8E8E8).withValues(alpha: 0.06) : const Color(0xFF1D1C1D).withValues(alpha: 0.04),
      codeBorder: dark ? const Color(0xFFE8E8E8).withValues(alpha: 0.14) : const Color(0xFF1D1C1D).withValues(alpha: 0.13),
      mentionBg: const Color(0xFF2563EB).withValues(alpha: 0.28),
      broadcastBg: const Color(0xFFE8B42A).withValues(alpha: 0.22),
      chipBg: const Color(0xFF1D9BD1).withValues(alpha: 0.12),
      dark: dark,
      onBubble: false,
    );
  }

  final Color text, muted, link, border, softBg, codeFg, codeBg, codeBorder, mentionBg, broadcastBg, chipBg;
  final bool dark, onBubble;
}

/// A Camp message body: [text] in mrkdwn, drawn like the web.
class CampMrkdwnView extends StatefulWidget {
  const CampMrkdwnView({
    super.key,
    required this.text,
    required this.color,
    this.onBubble = false,
    this.style,
    this.linkChip = true,
    this.onOpenUrl,
    this.onLongPressUrl,
    this.onMention,
    this.onEntity,
    this.inlineOnly = false,
  });

  /// One run of inline text, no blocks / mentions / chips (the web's Block Kit sections).
  final bool inlineOnly;

  final String text;
  final Color color;
  final bool onBubble;
  final TextStyle? style;

  /// Bare URLs as small chips (Camp); off = underlined links (bubble chat).
  final bool linkChip;
  final void Function(String url)? onOpenUrl;

  /// Long press on a link (url, the link's words): the app's link menu (copy, share…).
  final void Function(String url, String text)? onLongPressUrl;
  final void Function(String userId, String name)? onMention;
  final void Function(String module, String id)? onEntity;

  @override
  State<CampMrkdwnView> createState() => _CampMrkdwnViewState();
}

class _CampMrkdwnViewState extends State<CampMrkdwnView> {
  final _recognizers = <GestureRecognizer>[];
  List<CampNode>? _blocks;
  String? _parsedFor;
  bool? _parsedChip;

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _clear() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _tap(VoidCallback f) {
    final r = TapGestureRecognizer()..onTap = f;
    _recognizers.add(r);
    return r;
  }

  /// Links: tap opens; with [CampMrkdwnView.onLongPressUrl], a long press opens the link menu
  /// (and wins over the message's own long press, whose timer starts after this one).
  GestureRecognizer _link(String href, String text) {
    final long = widget.onLongPressUrl;
    if (long == null) return _tap(() => widget.onOpenUrl?.call(href));
    final r = CampLinkPressRecognizer()
      // ใช้ { } — closure แบบ `=>` จะกลืน cascade `..onLongPress` ตัวถัดไปเข้าไปในตัว closure
      ..onTap = () {
        widget.onOpenUrl?.call(href);
      }
      ..onLongPress = () {
        long(href, text);
      };
    _recognizers.add(r);
    return r;
  }

  List<CampNode> get _parsed {
    if (_parsedFor != widget.text || _parsedChip != widget.linkChip) {
      _blocks = widget.inlineOnly
          ? [CampParagraph(campInline(widget.text, linkChip: false, mentions: false))]
          : campMrkdwn(widget.text, linkChip: widget.linkChip);
      _parsedFor = widget.text;
      _parsedChip = widget.linkChip;
    }
    return _blocks!;
  }

  // ── inline ──
  List<InlineSpan> _spans(List<CampNode> nodes, TextStyle style, CampMdLook look) {
    final out = <InlineSpan>[];
    for (final n in nodes) {
      switch (n) {
        case CampText():
          out.add(TextSpan(text: n.text, style: style));
        case CampMark():
          final s = switch (n.mark) {
            'b' => style.copyWith(fontWeight: FontWeight.w700),
            'i' => style.copyWith(fontStyle: FontStyle.italic),
            's' => style.copyWith(decoration: TextDecoration.lineThrough, decorationColor: style.color, color: style.color?.withValues(alpha: 0.9)),
            _ => style.copyWith(
                fontFamily: 'monospace',
                fontFamilyFallback: const ['Menlo', 'Courier'],
                fontSize: (style.fontSize ?? 14) * 0.86,
                color: look.codeFg,
                backgroundColor: look.codeBg,
              ),
          };
          if (n.mark == 'code') {
            // hair spaces stand in for the web's 3px padding
            out.add(TextSpan(text: ' ${(n.children.firstOrNull as CampText?)?.text ?? ''} ', style: s));
          } else {
            out.add(TextSpan(style: s, children: _spans(n.children, s, look)));
          }
        case CampLink():
          final s = style.copyWith(color: look.link, fontWeight: FontWeight.w600);
          final r = _link(n.href, campPlainText(n.children));
          out.add(TextSpan(
            style: s,
            recognizer: r,
            children: [
              for (final c in _spans(n.children, s, look))
                c is TextSpan ? TextSpan(text: c.text, style: c.style, children: c.children, recognizer: r) : c,
            ],
          ));
        case CampLinkChip():
          out.add(WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _LinkChip(
              url: n.href,
              look: look,
              style: style,
              onTap: () => widget.onOpenUrl?.call(n.href),
              onLongPress: widget.onLongPressUrl == null ? null : () => widget.onLongPressUrl!(n.href, ''),
            ),
          ));
        case CampBroadcast():
          out.add(_pill('@${n.kind}', look.broadcastBg, style, key: 'camp-md-broadcast'));
        case CampMention():
          out.add(_pill('@${n.name}', look.mentionBg, style,
              key: 'camp-md-mention', onTap: widget.onMention == null ? null : () => widget.onMention!(n.id, n.name)));
        case CampEntity():
          final s = style.copyWith(color: look.link, fontWeight: FontWeight.w600, decoration: TextDecoration.underline, decorationColor: look.link);
          out.add(TextSpan(text: tr(n.label), style: s, recognizer: widget.onEntity == null ? null : _tap(() => widget.onEntity!(n.module, n.id))));
        default:
          break;
      }
    }
    return out;
  }

  /// `@name` / `@channel` chip: rounded tinted pill like the web's
  /// `.camp-mention` (padding 0 3px, radius 4px, bold).
  InlineSpan _pill(String text, Color bg, TextStyle style, {required String key, VoidCallback? onTap}) {
    Widget chip = Container(
      key: ValueKey(key),
      margin: const EdgeInsets.symmetric(horizontal: 1),
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(text, style: style.copyWith(fontWeight: FontWeight.w700)),
    );
    if (onTap != null) chip = GestureDetector(onTap: onTap, child: chip);
    return WidgetSpan(alignment: PlaceholderAlignment.baseline, baseline: TextBaseline.alphabetic, child: chip);
  }

  Widget _rich(List<CampNode> nodes, TextStyle style, CampMdLook look, {TextAlign align = TextAlign.start}) =>
      Text.rich(TextSpan(style: style, children: _spans(nodes, style, look)), textAlign: align);

  // ── blocks ──
  Widget _block(CampNode b, TextStyle base, CampMdLook look, {int olDepth = 0, int ulDepth = 0}) {
    switch (b) {
      case CampParagraph():
        return Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: _rich(b.children, base, look));
      case CampHeading():
        final s = base.copyWith(
          fontSize: b.level == 1 ? 17 : (b.level == 2 ? 15 : 14),
          fontWeight: b.level == 3 ? FontWeight.w600 : FontWeight.w700,
          height: 1.3,
        );
        return Padding(padding: EdgeInsets.only(top: b.level == 3 ? 4 : 6, bottom: 2), child: _rich(b.children, s, look));
      case CampQuote():
        final s = base.copyWith(color: look.onBubble ? look.muted : look.muted);
        return Container(
          key: const ValueKey('camp-md-quote'),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(border: Border(left: BorderSide(color: look.onBubble ? look.border : look.border.withValues(alpha: 0.35), width: 4))),
          child: _rich(b.children, s, look),
        );
      case CampList():
        return _list(b, base, look, olDepth: olDepth, ulDepth: ulDepth);
      case CampRule():
        return Container(key: const ValueKey('camp-md-hr'), margin: const EdgeInsets.symmetric(vertical: 8), height: 1, color: look.border);
      case CampTable():
        return _table(b, base, look);
      case CampCodeBlock():
        return CampCodeBlockView(key: const ValueKey('camp-code-block'), code: b.text, lang: b.lang, onBubble: look.onBubble);
      default:
        return const SizedBox.shrink();
    }
  }

  static String _marker(bool ordered, int n, int depth) {
    if (!ordered) return const ['•', '◦', '▪'][depth % 3];
    switch (depth % 3) {
      case 1:
        // lower-alpha: a … z, aa …
        var k = n, s = '';
        while (k > 0) {
          k -= 1;
          s = String.fromCharCode(0x61 + k % 26) + s;
          k ~/= 26;
        }
        return '${s.isEmpty ? n : s}.';
      case 2:
        return '${_roman(n)}.';
      default:
        return '$n.';
    }
  }

  static String _roman(int n) {
    if (n <= 0 || n > 3999) return '$n';
    const v = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
    const r = ['m', 'cm', 'd', 'cd', 'c', 'xc', 'l', 'xl', 'x', 'ix', 'v', 'iv', 'i'];
    var s = '';
    for (var i = 0; i < v.length; i++) {
      while (n >= v[i]) {
        s += r[i];
        n -= v[i];
      }
    }
    return s;
  }

  /// Bullets are drawn (disc, circle, square — like the web's list-style) so
  /// they show on every device font; `◦` / `▪` glyphs are missing in some.
  Widget _bullet(int depth, TextStyle base) {
    final fs = base.fontSize ?? 14;
    final lineH = fs * (base.height ?? 1.4);
    final d = (fs * 0.36).clamp(4.0, 7.0);
    final c = base.color ?? Colors.black;
    final kind = depth % 3;
    return SizedBox(
      key: ValueKey('camp-md-bullet-$kind'),
      height: lineH,
      child: Align(
        alignment: Alignment.centerRight,
        child: Container(
          width: d,
          height: d,
          margin: const EdgeInsets.only(right: 3),
          decoration: BoxDecoration(
            color: kind == 1 ? null : c,
            border: kind == 1 ? Border.all(color: c, width: 1.2) : null,
            shape: kind == 2 ? BoxShape.rectangle : BoxShape.circle,
          ),
        ),
      ),
    );
  }

  Widget _list(CampList l, TextStyle base, CampMdLook look, {required int olDepth, required int ulDepth}) {
    final depth = l.ordered ? olDepth : ulDepth;
    return Padding(
      key: ValueKey(l.ordered ? 'camp-md-ol' : 'camp-md-ul'),
      padding: const EdgeInsets.only(top: 2, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < l.items.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 22,
                  child: l.ordered
                      ? Text(
                          _marker(true, l.start + i, depth),
                          textAlign: TextAlign.right,
                          style: base.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                        )
                      : _bullet(depth, base),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    _rich(l.items[i].children, base, look),
                    for (final (k, nested) in l.items[i].nested.indexed)
                      KeyedSubtree(key: ValueKey('camp-md-nested-$k'), child: _list(nested, base, look, olDepth: nested.ordered ? (l.ordered ? olDepth + 1 : olDepth) : olDepth, ulDepth: nested.ordered ? ulDepth : (l.ordered ? ulDepth : ulDepth + 1))),
                  ]),
                ),
              ]),
            ),
        ],
      ),
    );
  }

  Widget _table(CampTable t, TextStyle base, CampMdLook look) {
    TextAlign al(int i) => switch (i < t.align.length ? t.align[i] : null) {
          'center' => TextAlign.center,
          'right' => TextAlign.right,
          _ => TextAlign.left,
        };
    final cell = base.copyWith(fontSize: 14);
    Widget pad(Widget c) => Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), child: c);
    return Padding(
      key: const ValueKey('camp-md-table'),
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: look.border),
          defaultVerticalAlignment: TableCellVerticalAlignment.top,
          children: [
            TableRow(
              decoration: BoxDecoration(color: look.softBg),
              children: [for (var i = 0; i < t.head.length; i++) pad(_rich(t.head[i], cell.copyWith(fontWeight: FontWeight.w700), look, align: al(i)))],
            ),
            for (final r in t.rows) TableRow(children: [for (var i = 0; i < r.length; i++) pad(_rich(r[i], cell, look, align: al(i)))]),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final theme = Theme.of(context);
    final base = (widget.style ?? theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(color: widget.color);
    final look = CampMdLook.of(context, color: widget.color, onBubble: widget.onBubble);
    final blocks = _parsed;
    if (blocks.isEmpty) return const SizedBox.shrink();
    if (blocks.length == 1 && blocks.first is CampParagraph) {
      return _rich((blocks.first as CampParagraph).children, base, look);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      // Each block sits in its own keyed subtree so two code blocks (or tables,
      // quotes...) in one message don't become duplicate sibling keys.
      children: [for (var i = 0; i < blocks.length; i++) KeyedSubtree(key: ValueKey('camp-md-block-$i'), child: _block(blocks[i], base, look))],
    );
  }
}

/// Plain words of inline nodes (a link's label).
String campPlainText(List<CampNode> nodes) {
  final b = StringBuffer();
  void walk(List<CampNode> ns) {
    for (final n in ns) {
      switch (n) {
        case CampText():
          b.write(n.text);
        case CampMark():
          walk(n.children);
        case CampLink():
          walk(n.children);
        default:
          break;
      }
    }
  }

  walk(nodes);
  return b.toString();
}

/// Tap + long press on one text span (a [TextSpan] takes a single recognizer):
/// lifts before [kLongPressTimeout] → [onTap]; held → [onLongPress]. Moving away
/// (scroll) rejects it, like a tap.
///
/// It is a [TapGestureRecognizer] so the text's semantics expose the link as tappable
/// (RenderParagraph only accepts tap / double-tap / long-press recognizers); the long
/// press runs on its own timer.
class CampLinkPressRecognizer extends TapGestureRecognizer {
  CampLinkPressRecognizer({super.debugOwner});

  VoidCallback? onLongPress;
  bool _held = false;
  Timer? _longTimer;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _longTimer?.cancel();
    // Cancelled when the pointer is no longer tracked (lift, scroll, lost arena).
    _longTimer = Timer(kLongPressTimeout, () {
      _longTimer = null;
      _held = true;
      resolve(GestureDisposition.accepted);
      onLongPress?.call();
    });
  }

  @override
  void handlePrimaryPointer(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _longTimer?.cancel();
      _longTimer = null;
    }
    super.handlePrimaryPointer(event);
  }

  /// After a long press the lift is not a tap.
  @override
  void handleTapUp({required PointerDownEvent down, required PointerUpEvent up}) {
    if (_held) return;
    super.handleTapUp(down: down, up: up);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _longTimer?.cancel();
    _longTimer = null;
    _held = false;
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  void dispose() {
    _longTimer?.cancel();
    super.dispose();
  }

  @override
  String get debugDescription => 'camp link press';
}

class _LinkChip extends StatelessWidget {
  const _LinkChip({required this.url, required this.look, required this.style, required this.onTap, this.onLongPress});
  final String url;
  final CampMdLook look;
  final TextStyle style;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final s = style.copyWith(color: look.link, fontWeight: FontWeight.w500);
    return GestureDetector(
      key: const ValueKey('camp-link-chip'),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 1),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(color: look.chipBg, borderRadius: BorderRadius.circular(4)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(NxI.link2, size: 13, color: look.link.withValues(alpha: 0.8)),
          const SizedBox(width: 3),
          Flexible(child: Text(campLinkChipLabel(url), maxLines: 1, overflow: TextOverflow.ellipsis, style: s)),
        ]),
      ),
    );
  }
}

/// Code block like the web's CampCodeBlock: grey surface, line numbers (unwrapped),
/// syntax colours for a named language, wrap toggle, copy, long code folded at 18 lines.
class CampCodeBlockView extends StatefulWidget {
  const CampCodeBlockView({super.key, required this.code, this.lang = '', this.onBubble = false});
  final String code;
  final String lang;
  final bool onBubble;

  @override
  State<CampCodeBlockView> createState() => _CampCodeBlockViewState();
}

class _CampCodeBlockViewState extends State<CampCodeBlockView> {
  static const _collapseLines = 18;
  static const _wrapAt = 120;
  static const _maxHighlight = 30000;
  static const _lineH = 24.0;

  late bool _wrap;
  bool _copied = false;
  late bool _open;

  String get _text => widget.code.replaceFirst(RegExp(r'\n+$'), '');
  List<String> get _rows => _text.isEmpty ? const [''] : _text.split('\n');

  @override
  void initState() {
    super.initState();
    final rows = _rows;
    // Slack wraps alert one-liners (long INSERT / JSON); multi-line code stays unwrapped
    _wrap = rows.length == 1 || rows.any((r) => r.length > _wrapAt);
    _open = rows.length <= _collapseLines;
  }

  List<TextSpan> _highlighted(String text, String lang, Map<String, TextStyle> theme) {
    try {
      final nodes = highlight.parse(text, language: lang).nodes ?? const <Node>[];
      List<TextSpan> walk(List<Node> ns) => [
            for (final n in ns)
              if (n.value != null)
                TextSpan(text: n.value, style: n.className == null ? null : theme[n.className!])
              else
                TextSpan(style: n.className == null ? null : theme[n.className!], children: walk(n.children ?? const [])),
          ];
      return walk(nodes);
    } catch (_) {
      return [TextSpan(text: text)];
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final text = _text;
    final rows = _rows;
    final lang = campCodeLang(widget.lang);
    final label = campCodeLangLabel(lang, widget.lang);
    final long = rows.length > _collapseLines;
    final surface = dark ? const Color(0xFF1E293B).withValues(alpha: 0.9) : const Color(0xFFF1F5F9);
    final border = dark ? const Color(0xFF475569).withValues(alpha: 0.8) : const Color(0xFFCBD5E1).withValues(alpha: 0.8);
    final codeStyle = TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['Menlo', 'Courier'],
      fontSize: 13,
      height: _lineH / 13,
      color: dark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
    );
    final hlTheme = dark ? atomOneDarkTheme : atomOneLightTheme;
    final spans = lang.isNotEmpty && text.length <= _maxHighlight ? _highlighted(text, lang, hlTheme) : [TextSpan(text: text)];
    final code = Text.rich(TextSpan(style: codeStyle, children: spans), softWrap: _wrap, key: const ValueKey('camp-code-text'));
    final gutter = !_wrap && rows.length > 1
        ? Container(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
            constraints: const BoxConstraints(minWidth: 36),
            decoration: BoxDecoration(
              color: dark ? const Color(0xFF0F172A).withValues(alpha: 0.4) : const Color(0xFFE2E8F0).withValues(alpha: 0.4),
              border: Border(right: BorderSide(color: dark ? const Color(0xFF475569).withValues(alpha: 0.6) : const Color(0xFFCBD5E1).withValues(alpha: 0.7))),
            ),
            child: Text(
              [for (var i = 1; i <= rows.length; i++) '$i'].join('\n'),
              textAlign: TextAlign.right,
              style: codeStyle.copyWith(fontSize: 12, height: _lineH / 12, color: dark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
            ),
          )
        : null;
    // room on the right for the language label + buttons (the web's 5.5rem)
    const codePad = EdgeInsets.fromLTRB(12, 12, 12, 12);
    final body = _wrap
        ? Padding(padding: codePad.copyWith(right: 12), child: code)
        : SingleChildScrollView(scrollDirection: Axis.horizontal, child: Padding(padding: codePad, child: code));
    final btnBorder = dark ? const Color(0xFF475569) : const Color(0xFFE2E8F0);
    final btnBg = dark ? const Color(0xFF1E293B) : Colors.white;
    final btnFg = dark ? const Color(0xFFCBD5E1) : const Color(0xFF475569);
    Widget btn({required Key key, required IconData icon, required String tip, required VoidCallback onTap, bool on = false, Color? iconColor}) => Tooltip(
          message: tip,
          child: InkWell(
            key: key,
            onTap: onTap,
            borderRadius: BorderRadius.circular(5),
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? const Color(0xFFEFF6FF) : btnBg,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: on ? const Color(0xFF93C5FD) : btnBorder),
              ),
              child: Icon(icon, size: 14, color: iconColor ?? (on ? const Color(0xFF2563EB) : btnFg)),
            ),
          ),
        );
    const collapsedH = _collapseLines * _lineH + _lineH;
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Container(
          decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(8), border: Border.all(color: border)),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            // label + buttons above the code (no hover on phones; the web shows them on touch too)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 6, 0),
              child: Row(children: [
                if (label.isNotEmpty)
                  Text(label, key: const ValueKey('camp-code-lang'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
                const Spacer(),
                btn(
                  key: const ValueKey('camp-code-wrap'),
                  icon: NxI.wrapText,
                  tip: tr('ตัดบรรทัดอัตโนมัติ'),
                  on: _wrap,
                  onTap: () => setState(() => _wrap = !_wrap),
                ),
                const SizedBox(width: 4),
                btn(
                  key: const ValueKey('camp-code-copy'),
                  icon: _copied ? NxI.check : NxI.copySimple,
                  tip: tr('คัดลอก'),
                  iconColor: _copied ? const Color(0xFF059669) : null,
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    HapticFeedback.selectionClick();
                    if (!mounted) return;
                    setState(() => _copied = true);
                    Future.delayed(const Duration(milliseconds: 1500), () {
                      if (mounted) setState(() => _copied = false);
                    });
                  },
                ),
              ]),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: long && !_open ? collapsedH : double.infinity),
              child: ClipRect(
                child: Stack(children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (gutter != null) Padding(padding: const EdgeInsets.only(top: 0), child: gutter),
                    Expanded(child: body),
                  ]),
                  if (long && !_open)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 48,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [surface.withValues(alpha: 0), surface]),
                          ),
                        ),
                      ),
                    ),
                ]),
              ),
            ),
          ]),
        ),
        if (long)
          InkWell(
            key: const ValueKey('camp-code-more'),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(_open ? NxI.caretUp : NxI.caretDown, size: 14, color: CampMdLook.of(context, color: Colors.black).link),
                const SizedBox(width: 4),
                Text(
                  _open ? tr('ย่อ') : tr('ดูทั้งหมด (${rows.length} บรรทัด)'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: CampMdLook.of(context, color: Colors.black).link),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}
