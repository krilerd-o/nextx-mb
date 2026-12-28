import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/chat_blocks.dart';
import 'camp_mrkdwn_view.dart';
import 'chat_press_menus.dart';
import '../../../core/ui_font.dart';
import '../../../widgets/nx_net_image.dart';

/// Block Kit content of an integration message (header, sections, fields, context, images, buttons).
class ChatBlocks extends StatelessWidget {
  const ChatBlocks({super.key, required this.blocks, required this.fg, this.onOpenUrl});
  final List<Map<String, dynamic>> blocks;
  final Color fg;
  final Future<void> Function(String url)? onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyMedium?.copyWith(color: fg);
    // mrkdwn sections like the web's CampBlockKit (renderCampInline)
    Widget md(String text, {TextStyle? style}) => CampMrkdwnView(
          text: text,
          color: (style ?? body)?.color ?? fg,
          style: style ?? body,
          inlineOnly: true,
          onOpenUrl: onOpenUrl == null ? null : (u) => onOpenUrl!(u),
          onLongPressUrl: onOpenUrl == null ? null : (u, words) => showChatLinkMenu(context, href: u, text: words, onOpen: () => onOpenUrl!(u)),
        );
    Widget button(Map b) => Padding(
          padding: const EdgeInsets.only(right: 6, top: 4),
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: fg, side: BorderSide(color: fg.withValues(alpha: 0.4)), visualDensity: VisualDensity.compact),
            onPressed: onOpenUrl == null ? null : () => onOpenUrl!('${b['url']}'),
            child: Text('${b['text']}'),
          ),
        );
    return Column(key: const ValueKey('chat-blocks'), crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      for (final b in blocks)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: switch (b['type']) {
            'header' => Text('${b['text']}', style: theme.textTheme.titleSmall?.copyWith(color: fg, fontWeight: FontWeight.w700)),
            'divider' => Divider(height: 8, color: fg.withValues(alpha: 0.25)),
            'context' => md('${b['text']}', style: theme.textTheme.labelSmall?.copyWith(color: fg.withValues(alpha: 0.75))),
            'image' => ClipRRect(borderRadius: BorderRadius.circular(8), child: NxNetImage('${b['url']}', fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink())),
            'actions' => Wrap(children: [for (final x in (b['buttons'] as List).whereType<Map>()) button(x)]),
            'rich_text' => ChatRichTextView(paragraphs: (b['paragraphs'] as List).cast<ChatRichParagraph>(), fg: fg, onOpenUrl: onOpenUrl),
            _ => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                if ('${b['text'] ?? ''}'.isNotEmpty) md('${b['text']}'),
                if (b['fields'] is List)
                  Wrap(spacing: 12, runSpacing: 4, children: [for (final f in b['fields'] as List) SizedBox(width: 140, child: md('$f'))]),
                if (b['button'] is Map) button(b['button'] as Map),
              ]),
          },
        ),
    ]);
  }
}

/// A Block Kit rich_text block: styled text, links, mention chips, lists, quotes and code.
class ChatRichTextView extends StatefulWidget {
  const ChatRichTextView({super.key, required this.paragraphs, required this.fg, this.onOpenUrl});
  final List<ChatRichParagraph> paragraphs;
  final Color fg;
  final Future<void> Function(String url)? onOpenUrl;

  @override
  State<ChatRichTextView> createState() => _ChatRichTextViewState();
}

class _ChatRichTextViewState extends State<ChatRichTextView> {
  // One recognizer per link URL, kept across rebuilds: a rebuild between pointer down and up
  // (typing, scroll checks) must not dispose the recognizer that is tracking the tap.
  final Map<String, TapGestureRecognizer> _taps = {};

  @override
  void didUpdateWidget(covariant ChatRichTextView old) {
    super.didUpdateWidget(old);
    final urls = {for (final p in widget.paragraphs) for (final r in p.runs) if (r.url != null) r.url!};
    _taps.removeWhere((url, t) {
      if (urls.contains(url)) return false;
      t.dispose();
      return true;
    });
  }

  @override
  void dispose() {
    for (final t in _taps.values) {
      t.dispose();
    }
    _taps.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fg = widget.fg;
    // On my own (accent) bubble the text colour is onPrimary: links and chips follow it.
    final onAccent = fg == cs.onPrimary;
    final accent = onAccent ? fg : cs.primary;
    final base = theme.textTheme.bodyMedium?.copyWith(color: fg) ?? TextStyle(color: fg);

    InlineSpan span(ChatRichRun r) {
      var st = base.copyWith(
        fontWeight: r.bold ? FontWeight.w700 : null,
        fontStyle: r.italic ? FontStyle.italic : null,
        decoration: r.strike ? TextDecoration.lineThrough : null,
      );
      if (r.code) st = st.copyWith(fontFamily: kCodeFont, fontFamilyFallback: kCodeFontFallback, fontSize: (base.fontSize ?? 15) - 1.5, backgroundColor: fg.withValues(alpha: 0.10));
      if (r.mention) st = st.copyWith(color: accent, fontWeight: FontWeight.w600, backgroundColor: accent.withValues(alpha: onAccent ? 0.18 : 0.10));
      TapGestureRecognizer? tap;
      if (r.url != null) {
        st = st.copyWith(color: accent, decoration: TextDecoration.underline, decorationColor: accent.withValues(alpha: 0.6));
        if (widget.onOpenUrl != null) {
          final url = r.url!;
          tap = _taps.putIfAbsent(url, TapGestureRecognizer.new)..onTap = () => widget.onOpenUrl!(url);
        }
      }
      return TextSpan(text: r.text, style: st, recognizer: tap);
    }

    Widget rich(List<ChatRichRun> runs) => Text.rich(TextSpan(children: [for (final r in runs) span(r)]));

    return Column(key: const ValueKey('chat-rich-text'), crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      for (final p in widget.paragraphs)
        switch (p.kind) {
          'item' => Padding(
              padding: EdgeInsets.only(left: 4.0 + p.indent * 16, bottom: 2),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: p.marker != null && p.marker!.length > 2 ? 28 : 20, child: Text(p.marker ?? '•', style: base)),
                Flexible(child: rich(p.runs)),
              ]),
            ),
          'quote' => Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.only(left: 10),
              decoration: BoxDecoration(border: Border(left: BorderSide(color: fg.withValues(alpha: 0.35), width: 3))),
              child: rich(p.runs),
            ),
          'pre' => Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.all(10),
              width: double.infinity,
              decoration: BoxDecoration(
                color: fg.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: fg.withValues(alpha: 0.12)),
              ),
              child: Text(p.text, style: base.copyWith(fontFamily: kCodeFont, fontFamilyFallback: kCodeFontFallback, fontSize: (base.fontSize ?? 15) - 1.5, height: 1.4)),
            ),
          _ => Padding(padding: const EdgeInsets.only(bottom: 2), child: rich(p.runs)),
        },
    ]);
  }
}
