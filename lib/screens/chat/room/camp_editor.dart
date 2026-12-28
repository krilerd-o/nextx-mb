// Camp rich composer for the app, the same editor as the web's CampComposer (TipTap):
// bold / italic / strike / code / link, numbered + bullet lists (nested), quote and code
// block; Slack-style live markdown (*b* _i_ ~s~ `c`, "- " "1. " "> " "```" at a line start);
// pasting a link over words makes them a link, pasting code makes a code block with its
// language; @person / @here / #channel are chips. What it stores is the web's mrkdwn
// (lib/core/camp_doc.dart + camp_quill.dart), so drafts and edits move between web and app.
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';

import '../../../core/camp_doc.dart';
import '../../../core/camp_quill.dart';
import '../../../core/i18n.dart';
import '../../../widgets/nx_icons.dart';
import '../../../core/ui_font.dart';

/// What the caret is typing: @person, #channel, :emoji or a /command at the start.
@immutable
class CampTrigger {
  const CampTrigger(this.kind, this.query, this.from, this.to);
  final String kind; // user | channel | emoji | slash
  final String query;
  final int from;
  final int to;

  @override
  bool operator ==(Object other) => other is CampTrigger && other.kind == kind && other.query == query && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(kind, query, from, to);
}

/// Formats the bar / selection menu can toggle.
enum CampFmt { bold, italic, strike, code, link, ordered, bullet, quote, codeBlock }

class CampEditorController extends ChangeNotifier {
  CampEditorController({String text = ''}) {
    quill = QuillController(
      document: Document.fromJson(campMrkdwnToDelta(text)),
      selection: const TextSelection.collapsed(offset: 0),
      config: QuillControllerConfig(clipboardConfig: QuillClipboardConfig(onClipboardPaste: _onClipboardPaste)),
    );
    quill.addListener(_onQuill);
    _listen();
    _md = mrkdwn;
  }

  late final QuillController quill;
  StreamSubscription<DocChange>? _sub;
  var _applying = false;
  CampTrigger? _trigger;
  String _md = '';

  /// Tests replace the clipboard.
  @visibleForTesting
  Future<String?> Function() readClipboard = () async => (await Clipboard.getData(Clipboard.kTextPlain))?.text;

  CampTrigger? get trigger => _trigger;

  /// The stored form (web mrkdwn): `*b*`, `[t](url)`, `@[id:name]`, lists, ``` blocks…
  String get mrkdwn => campDeltaToMrkdwn(quill.document.toDelta().toJson());

  bool get isBlank => mrkdwn.replaceAll(RegExp(r'[\s​]'), '').isEmpty;

  /// Replace the whole content (restoring a draft, editing a message, clearing).
  set mrkdwn(String text) {
    if (text == _md && text == mrkdwn) return;
    _applying = true;
    final doc = Document.fromJson(campMrkdwnToDelta(text));
    quill.document = doc;
    final end = (doc.length - 1).clamp(0, doc.length);
    quill.updateSelection(TextSelection.collapsed(offset: end), ChangeSource.local);
    _listen();
    _applying = false;
    _md = mrkdwn;
    _computeTrigger();
    notifyListeners();
  }

  void clear() => mrkdwn = '';

  void _listen() {
    _sub?.cancel();
    _sub = quill.document.changes.listen(_onDocChange);
  }

  @override
  void dispose() {
    _sub?.cancel();
    quill.removeListener(_onQuill);
    quill.dispose();
    super.dispose();
  }

  void _onQuill() {
    final md = mrkdwn;
    final changed = md != _md;
    _md = md;
    final trig = _computeTrigger();
    if (changed || trig) notifyListeners();
  }

  String get _plain => quill.document.toPlainText();

  Map<String, Attribute> _styleAt(int index) => quill.document.collectStyle(index, 0).attributes;

  bool _inCode(int index) {
    final a = _styleAt(index);
    return a.containsKey(Attribute.codeBlock.key) || a.containsKey(Attribute.inlineCode.key);
  }

  /// true when the trigger changed
  bool _computeTrigger() {
    CampTrigger? t;
    final sel = quill.selection;
    if (sel.isValid && sel.isCollapsed) {
      final plain = _plain;
      final idx = sel.baseOffset.clamp(0, plain.length);
      if (!_inCode(idx)) {
        final whole = plain.substring(0, idx);
        final sm = RegExp(r'^/([A-Za-z]*)$').firstMatch(whole);
        if (sm != null) {
          t = CampTrigger('slash', sm[1]!, 0, idx);
        } else {
          final lineStart = plain.lastIndexOf('\n', idx - 1 < 0 ? 0 : idx - 1) + 1;
          final before = idx > 0 && lineStart <= idx ? plain.substring(lineStart, idx) : '';
          final d = campDetectTrigger(before);
          if (d != null) t = CampTrigger(d.kind, d.query, lineStart + d.start, idx);
        }
      }
    }
    if (t == _trigger) return false;
    _trigger = t;
    return true;
  }

  // ── live markdown (web campEditorExtensions SlackMarks + StarterKit input rules) ──

  void _onDocChange(DocChange c) {
    if (_applying || c.source != ChangeSource.local) return;
    var at = 0;
    String? typed;
    for (final op in c.change.toList()) {
      if (op.isRetain) {
        at += op.length ?? 0;
      } else if (op.isInsert) {
        typed = op.data is String ? op.data as String : null;
        if (typed != null && typed.length != 1) typed = null;
        break;
      } else {
        return;
      }
    }
    if (typed == null) return;
    final ch = typed;
    final caret = at + 1;
    if (!' *_~`'.contains(ch)) return;
    scheduleMicrotask(() => _autoFormat(ch, caret));
  }

  void _autoFormat(String ch, int caret) {
    final plain = _plain;
    if (caret > plain.length) return;
    final lineStart = plain.lastIndexOf('\n', caret - 1 < 0 ? 0 : caret - 1) + 1;
    if (lineStart > caret) return;
    final before = plain.substring(lineStart, caret);
    final style = _styleAt(caret - 1 < 0 ? 0 : caret - 1);
    if (style.containsKey(Attribute.codeBlock.key)) return;
    _applying = true;
    try {
      final hasBlock = style.containsKey(Attribute.list.key) || style.containsKey(Attribute.blockQuote.key);
      if (ch == ' ' && !hasBlock) {
        Attribute? block;
        if (before == '- ' || before == '* ' || before == '• ') {
          block = Attribute.ul;
        } else if (RegExp(r'^\d+[.)] $').hasMatch(before)) {
          block = Attribute.ol;
        } else if (before == '> ') {
          block = Attribute.blockQuote;
        }
        if (block != null) {
          quill.replaceText(lineStart, before.length, '', TextSelection.collapsed(offset: lineStart));
          quill.formatText(lineStart, 0, block);
          return;
        }
      }
      if (ch == ' ' && !style.containsKey(Attribute.inlineCode.key) && !style.containsKey(Attribute.link.key)) {
        // autolink like the web composer: the word before the space is a URL, www. host or e-mail
        final m = RegExp(r'(\S+) $').firstMatch(before);
        final href = m == null ? null : campAutoLinkHref(m[1]!);
        if (href != null) {
          final word = m![1]!;
          final start = caret - 1 - word.length;
          quill.formatText(start, word.length, LinkAttribute(href));
          quill.formatText(caret - 1, 1, const LinkAttribute(null));
          return;
        }
      }
      if (ch == '`' && before == '```' && !hasBlock) {
        quill.replaceText(lineStart, 3, '', TextSelection.collapsed(offset: lineStart));
        quill.formatText(lineStart, 0, Attribute.codeBlock);
        return;
      }
      if (ch != ' ' && !style.containsKey(Attribute.inlineCode.key)) {
        final f = campDetectInlineFormat(before);
        if (f == null) return;
        final start = lineStart + f.start;
        final len = f.inner.length;
        final attr = _attrOf(f.mark);
        quill.replaceText(start + 1 + len, 1, '', null); // closing marker
        quill.replaceText(start, 1, '', null); // opening marker
        quill.formatText(start, len, attr);
        quill.updateSelection(TextSelection.collapsed(offset: start + len), ChangeSource.local);
        // what is typed next is plain again (like TipTap's input rule)
        quill.formatText(start + len, 0, Attribute.clone(attr, null));
      }
    } finally {
      _applying = false;
    }
  }

  static Attribute _attrOf(String mark) => switch (mark) {
        'bold' => Attribute.bold,
        'italic' => Attribute.italic,
        'strike' => Attribute.strikeThrough,
        _ => Attribute.inlineCode,
      };

  // ── commands ──

  bool isActive(CampFmt f) {
    final a = quill.getSelectionStyle().attributes;
    return switch (f) {
      CampFmt.bold => a.containsKey(Attribute.bold.key),
      CampFmt.italic => a.containsKey(Attribute.italic.key),
      CampFmt.strike => a.containsKey(Attribute.strikeThrough.key),
      CampFmt.code => a.containsKey(Attribute.inlineCode.key),
      CampFmt.link => a.containsKey(Attribute.link.key),
      CampFmt.ordered => a[Attribute.list.key]?.value == 'ordered',
      CampFmt.bullet => a[Attribute.list.key]?.value == 'bullet',
      CampFmt.quote => a.containsKey(Attribute.blockQuote.key),
      CampFmt.codeBlock => a.containsKey(Attribute.codeBlock.key),
    };
  }

  /// Language of the code block at the caret ('' = none).
  String get codeLang {
    final v = quill.getSelectionStyle().attributes[Attribute.codeBlock.key]?.value;
    return v is String ? v : '';
  }

  void toggle(CampFmt f) {
    final on = isActive(f);
    Attribute attr = switch (f) {
      CampFmt.bold => Attribute.bold,
      CampFmt.italic => Attribute.italic,
      CampFmt.strike => Attribute.strikeThrough,
      CampFmt.code => Attribute.inlineCode,
      CampFmt.ordered => Attribute.ol,
      CampFmt.bullet => Attribute.ul,
      CampFmt.quote => Attribute.blockQuote,
      CampFmt.codeBlock => Attribute.codeBlock,
      CampFmt.link => Attribute.link,
    };
    if (f == CampFmt.link) return;
    if (on) {
      attr = Attribute.clone(attr, null);
    } else if (f == CampFmt.ordered || f == CampFmt.bullet || f == CampFmt.quote || f == CampFmt.codeBlock) {
      // one block kind at a time (a quote is not also a list)
      for (final other in <Attribute>[Attribute.list, Attribute.blockQuote, Attribute.codeBlock]) {
        if (other.key != attr.key) quill.formatSelection(Attribute.clone(other, null));
      }
    }
    quill.formatSelection(attr);
  }

  /// Selected text and the link under the caret, for the link sheet.
  ({String text, String href, bool hadSelection}) linkContext() {
    final sel = quill.selection;
    final plain = _plain;
    final href = '${quill.getSelectionStyle().attributes[Attribute.link.key]?.value ?? ''}';
    final s = sel.start.clamp(0, plain.length), e = sel.end.clamp(0, plain.length);
    return (text: plain.substring(s, e), href: href, hadSelection: e > s);
  }

  /// Web applyLink: the selected words become the link, or the label is inserted linked.
  void applyLink(String text, String rawHref) {
    final href = rawHref.trim();
    if (!RegExp(r'^(https?://|mailto:)\S+$', caseSensitive: false).hasMatch(href)) return;
    final label = text.trim().isEmpty ? href : text.trim();
    final sel = quill.selection;
    final plain = _plain;
    final s = sel.start.clamp(0, plain.length), e = sel.end.clamp(0, plain.length);
    if (e > s && plain.substring(s, e) == label) {
      quill.formatText(s, e - s, LinkAttribute(href));
      quill.updateSelection(TextSelection.collapsed(offset: e), ChangeSource.local);
      return;
    }
    quill.replaceText(s, e - s, label, null);
    quill.formatText(s, label.length, LinkAttribute(href));
    quill.replaceText(s + label.length, 0, ' ', TextSelection.collapsed(offset: s + label.length + 1));
    quill.formatText(s + label.length, 1, Attribute.clone(Attribute.link, null));
  }

  void removeLink() {
    final sel = quill.selection;
    if (sel.isCollapsed) {
      // the whole link run around the caret
      final plain = _plain;
      final href = quill.getSelectionStyle().attributes[Attribute.link.key]?.value;
      if (href == null) return;
      var s = sel.start, e = sel.start;
      while (s > 0 && quill.document.collectStyle(s - 1, 0).attributes[Attribute.link.key]?.value == href) {
        s--;
      }
      while (e < plain.length && quill.document.collectStyle(e, 0).attributes[Attribute.link.key]?.value == href) {
        e++;
      }
      quill.formatText(s, e - s, Attribute.clone(Attribute.link, null));
    } else {
      quill.formatSelection(Attribute.clone(Attribute.link, null));
    }
  }

  void _replaceTrigger(Object data, {String after = ' '}) {
    final t = _trigger;
    final sel = quill.selection;
    final from = t?.from ?? sel.start;
    final to = t?.to ?? sel.end;
    _applying = true;
    try {
      quill.replaceText(from, to - from, data, null);
      final len = data is String ? data.length : 1;
      quill.replaceText(from + len, 0, after, TextSelection.collapsed(offset: from + len + after.length));
    } finally {
      _applying = false;
    }
    _trigger = null;
    _onQuill();
  }

  void insertMention(String id, String name) => _replaceTrigger(Embeddable(campEmbedMention, jsonEncode({'id': id, 'name': name})));
  void insertBroadcast(String kind) => _replaceTrigger(Embeddable(campEmbedBroadcast, kind));
  void insertChannel(String name) => _replaceTrigger(Embeddable(campEmbedChannel, name));
  void insertEmojiForTrigger(String native) => _replaceTrigger(native, after: '');

  /// "/remind " after picking a command that takes text.
  void setSlash(String key) {
    mrkdwn = '';
    quill.replaceText(0, 0, '/$key ', TextSelection.collapsed(offset: key.length + 2));
  }

  /// Insert at the caret (emoji button, @ button).
  void insertText(String text) {
    final sel = quill.selection;
    final s = sel.isValid ? sel.start : quill.document.length - 1;
    final e = sel.isValid ? sel.end : s;
    quill.replaceText(s, e - s, text, TextSelection.collapsed(offset: s + text.length));
  }

  // ── paste (web pasteRef) ──

  Future<bool> _onClipboardPaste() async {
    final text = await readClipboard();
    if (text == null || text.isEmpty) return false;
    return pasteText(text);
  }

  /// Handles a paste like the web composer; false = let the editor paste plain text.
  bool pasteText(String text, {String? vscodeData}) {
    final sel = quill.selection;
    final s = sel.isValid ? sel.start : 0;
    final e = sel.isValid ? sel.end : 0;
    if (_inCode(s)) return false;
    final asCode = campCodeFromClipboard(text: text, vscodeData: vscodeData);
    if (asCode != null) {
      final plain = _plain;
      final lineStart = plain.lastIndexOf('\n', s - 1 < 0 ? 0 : s - 1) + 1;
      final d = Delta()..retain(s);
      if (e > s) d.delete(e - s);
      if (s > lineStart) d.insert('\n');
      final attrs = {Attribute.codeBlock.key: (asCode.language ?? '').isNotEmpty ? asCode.language : true};
      var added = s > lineStart ? 1 : 0;
      for (final line in asCode.code.split('\n')) {
        if (line.isNotEmpty) d.insert(line);
        d.insert('\n', attrs);
        added += line.length + 1;
      }
      quill.compose(d, TextSelection.collapsed(offset: s + added), ChangeSource.local);
      return true;
    }
    final url = campAsSingleUrl(text);
    if (url != null && e > s) {
      quill.formatText(s, e - s, LinkAttribute(url));
      quill.updateSelection(TextSelection.collapsed(offset: e), ChangeSource.local);
      return true;
    }
    final ops = campDocToDelta({'type': 'doc', 'content': campPlainTextToNodes(text)});
    if (ops.isNotEmpty && ops.last['insert'] == '\n' && ops.last['attributes'] == null) ops.removeLast();
    final d = Delta()..retain(s);
    if (e > s) d.delete(e - s);
    var added = 0;
    for (final op in ops) {
      final ins = op['insert'];
      d.insert(ins, op['attributes'] as Map<String, dynamic>?);
      added += ins is String ? ins.length : 1;
    }
    quill.compose(d, TextSelection.collapsed(offset: s + added), ChangeSource.local);
    return true;
  }
}

/// The editor box (no border: ChatComposer draws the pill around it).
class CampEditor extends StatelessWidget {
  const CampEditor({
    super.key,
    required this.controller,
    required this.focusNode,
    this.placeholder,
    this.maxHeight = 168,
    this.onLink,
  });

  final CampEditorController controller;
  final FocusNode focusNode;
  final String? placeholder;
  final double maxHeight;

  /// Opens the link sheet (selection menu "ลิงก์", tapping a link).
  final VoidCallback? onLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final base = theme.textTheme.bodyLarge!.copyWith(fontSize: 15, height: 1.4, color: cs.onSurface);
    const vs = VerticalSpacing(0, 0);
    final codeFg = dark ? const Color(0xFFF0789B) : const Color(0xFFC01343);
    final styles = DefaultStyles(
      paragraph: DefaultTextBlockStyle(base, const HorizontalSpacing(0, 0), vs, vs, null),
      placeHolder: DefaultTextBlockStyle(base.copyWith(color: cs.onSurfaceVariant), const HorizontalSpacing(0, 0), vs, vs, null),
      bold: const TextStyle(fontWeight: FontWeight.w700),
      italic: const TextStyle(fontStyle: FontStyle.italic),
      strikeThrough: const TextStyle(decoration: TextDecoration.lineThrough),
      link: TextStyle(color: dark ? const Color(0xFF7DD3FC) : Color.lerp(cs.onSurface, cs.primary, 0.85), decoration: TextDecoration.underline),
      inlineCode: InlineCodeStyle(
        style: TextStyle(fontFamily: kCodeFont, fontFamilyFallback: kCodeFontFallback, fontSize: 13.5, color: codeFg),
        backgroundColor: dark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFF4F4F5),
        radius: const Radius.circular(4),
      ),
      quote: DefaultTextBlockStyle(
        base.copyWith(color: cs.onSurfaceVariant),
        const HorizontalSpacing(0, 0),
        const VerticalSpacing(2, 2),
        vs,
        BoxDecoration(border: Border(left: BorderSide(color: cs.outlineVariant, width: 4))),
      ),
      code: DefaultTextBlockStyle(
        base.copyWith(fontFamily: kCodeFont, fontFamilyFallback: kCodeFontFallback, fontSize: 13.5, height: 1.45),
        const HorizontalSpacing(0, 0),
        const VerticalSpacing(4, 4),
        vs,
        BoxDecoration(
          color: dark ? const Color(0xFF1E2230) : const Color(0xFFF1F4F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: dark ? Colors.white12 : const Color(0xFFD6DCE6)),
        ),
      ),
      lists: DefaultListBlockStyle(base, const HorizontalSpacing(0, 0), const VerticalSpacing(1, 1), vs, null, null),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: QuillEditor.basic(
        key: const ValueKey('camp-editor'),
        controller: controller.quill,
        focusNode: focusNode,
        config: QuillEditorConfig(
          placeholder: placeholder,
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
          customStyles: styles,
          showCodeBlockLineNumbers: false,
          textCapitalization: TextCapitalization.sentences,
          embedBuilders: [
            _ChipEmbed(campEmbedMention, (d) {
              try {
                return '@${(jsonDecode('$d') as Map)['name']}';
              } catch (_) {
                return '@';
              }
            }, const Color(0xFF2563EB).withValues(alpha: 0.18), fg: dark ? const Color(0xFF93C5FD) : const Color(0xFF1E3A8A)),
            _ChipEmbed(campEmbedBroadcast, (d) => '@$d', const Color(0xFFE8B42A).withValues(alpha: 0.22)),
            _ChipEmbed(campEmbedChannel, (d) => '#$d', cs.primary.withValues(alpha: 0.12)),
          ],
          // no Quill link popup (it needs its own localizations); our sheet instead
          linkActionPickerDelegate: (context, link, node) async {
            onLink?.call();
            return LinkMenuAction.none;
          },
          contextMenuBuilder: (context, rawEditor) {
            final buttons = [
              ...rawEditor.contextMenuButtonItems,
              if (!rawEditor.textEditingValue.selection.isCollapsed) ...[
                ContextMenuButtonItem(label: tr('ตัวหนา'), onPressed: () => _fmt(rawEditor, CampFmt.bold)),
                ContextMenuButtonItem(label: tr('ตัวเอียง'), onPressed: () => _fmt(rawEditor, CampFmt.italic)),
                ContextMenuButtonItem(label: tr('ขีดฆ่า'), onPressed: () => _fmt(rawEditor, CampFmt.strike)),
                ContextMenuButtonItem(label: tr('โค้ด'), onPressed: () => _fmt(rawEditor, CampFmt.code)),
                ContextMenuButtonItem(
                  label: tr('ลิงก์'),
                  onPressed: () {
                    rawEditor.hideToolbar();
                    onLink?.call();
                  },
                ),
              ],
            ];
            return AdaptiveTextSelectionToolbar.buttonItems(anchors: rawEditor.contextMenuAnchors, buttonItems: buttons);
          },
        ),
      ),
    );
  }

  void _fmt(QuillRawEditorState s, CampFmt f) {
    s.hideToolbar();
    controller.toggle(f);
  }
}

class _ChipEmbed extends EmbedBuilder {
  const _ChipEmbed(this.key, this.label, this.bg, {this.fg});
  @override
  final String key;
  final String Function(Object? data) label;
  final Color bg;
  final Color? fg;

  @override
  bool get expanded => false;

  @override
  String toPlainText(Embed node) => label(node.value.data);

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final style = embedContext.textStyle;
    return Container(
      key: ValueKey('camp-chip-$key'),
      margin: const EdgeInsets.symmetric(horizontal: 1),
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(label(embedContext.node.value.data), style: style.copyWith(fontWeight: FontWeight.w700, color: fg)),
    );
  }
}

/// Formatting bar like the web's (B I S | link | 1. • | quote, code, code block).
class CampFormatBar extends StatelessWidget {
  const CampFormatBar({super.key, required this.controller, required this.onLink, this.compact = false});
  final CampEditorController controller;
  final VoidCallback onLink;

  /// Inside the composer's tool row (Slack Aa): no separators, no side padding.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: controller.quill,
      builder: (context, _) {
        Widget btn(CampFmt f, IconData icon, String tip) {
          final on = controller.isActive(f);
          return IconButton(
            key: ValueKey('camp-fmt-${f.name}'),
            tooltip: tr(tip),
            isSelected: on,
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(
              backgroundColor: on ? cs.primary.withValues(alpha: 0.12) : null,
              foregroundColor: on ? cs.primary : cs.onSurfaceVariant,
            ),
            icon: Icon(icon, size: 20),
            onPressed: f == CampFmt.link ? onLink : () => controller.toggle(f),
          );
        }

        Widget sep() => compact ? const SizedBox(width: 2) : Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 4), color: cs.outlineVariant);
        return SizedBox(
          key: const ValueKey('camp-format-bar'),
          height: 42,
          child: ListView(scrollDirection: Axis.horizontal, padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 8), children: [
            btn(CampFmt.bold, NxI.textB, 'ตัวหนา'),
            btn(CampFmt.italic, NxI.textItalic, 'ตัวเอียง'),
            btn(CampFmt.strike, NxI.textStrikethrough, 'ขีดฆ่า'),
            sep(),
            btn(CampFmt.link, NxI.link, 'ลิงก์'),
            sep(),
            btn(CampFmt.ordered, NxI.listNumbers, 'รายการลำดับเลข'),
            btn(CampFmt.bullet, NxI.listBullets, 'รายการ'),
            sep(),
            btn(CampFmt.quote, NxI.quote, 'อ้างอิง'),
            btn(CampFmt.code, NxI.code, 'โค้ด'),
            btn(CampFmt.codeBlock, NxI.fileCode, 'บล็อกโค้ด'),
          ]),
        );
      },
    );
  }
}

/// Link sheet: text + URL (web link editor); returns null when cancelled,
/// `(text, '')` when the link is removed.
Future<({String text, String href})?> showCampLinkSheet(BuildContext context, {required String text, required String href, required bool editing}) {
  final textC = TextEditingController(text: text);
  final urlC = TextEditingController(text: href.isEmpty ? 'https://' : href);
  return showModalBottomSheet<({String text, String href})>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr(editing ? 'แก้ไขลิงก์' : 'เพิ่มลิงก์'), style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          TextField(key: const ValueKey('camp-link-text'), controller: textC, decoration: InputDecoration(labelText: tr('ข้อความ'), border: const OutlineInputBorder())),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('camp-link-url'),
            controller: urlC,
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: tr('ลิงก์ (URL)'), border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 14),
          Row(children: [
            if (editing)
              TextButton(
                key: const ValueKey('camp-link-remove'),
                onPressed: () => Navigator.pop(ctx, (text: textC.text, href: '')),
                style: TextButton.styleFrom(foregroundColor: cs.error),
                child: Text(tr('เอาลิงก์ออก')),
              ),
            const Spacer(),
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก'))),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('camp-link-save'),
              onPressed: () => Navigator.pop(ctx, (text: textC.text, href: urlC.text.trim())),
              child: Text(tr('บันทึก')),
            ),
          ]),
        ]),
      );
    },
  );
}
