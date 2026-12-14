// Camp / Slack mrkdwn → display tree, ported line by line from the web
// (NEXTX frontend/src/components/camp/campMrkdwnBlocks.js + CampMrkdwn.jsx) so a
// message reads exactly the same in the app and on the web.
//
// test/camp_mrkdwn_corpus_test.dart checks every sample of
// test/fixtures/camp_mrkdwn_corpus.json, which the web generates from its own
// renderer (NEXTX frontend/scripts/campMrkdwnCorpus.mjs). When the web changes a
// rule, regenerate the corpus: the test then shows where the app differs.

import 'camp_emoji_shortcodes.g.dart';

// ── nodes ───────────────────────────────────────────────────────────────────

/// One piece of a message: a block (paragraph, list, code…) or inline (text, bold, link…).
sealed class CampNode {
  const CampNode();

  /// Same shape as the web corpus (see campMrkdwnCorpus.mjs).
  Object toJson();
}

/// Plain text (may hold "\n": paragraphs keep their line breaks).
class CampText extends CampNode {
  const CampText(this.text);
  final String text;
  @override
  Object toJson() => text;
}

/// `b` bold · `i` italic · `s` strike · `code` inline code.
class CampMark extends CampNode {
  const CampMark(this.mark, this.children);
  final String mark;
  final List<CampNode> children;
  @override
  Object toJson() => {'t': mark, 'c': campJson(children)};
}

/// A titled link: `<url|label>` or `[label](url)`.
class CampLink extends CampNode {
  const CampLink(this.href, this.children);
  final String href;
  final List<CampNode> children;
  @override
  Object toJson() => {'t': 'a', 'href': href, 'c': campJson(children)};
}

/// A bare URL, shown as a small chip (icon + host/path) like the web.
class CampLinkChip extends CampNode {
  const CampLinkChip(this.href);
  final String href;
  @override
  Object toJson() => {'t': 'chip', 'href': href};
}

/// `@channel` / `@here` / `@everyone` (also Slack's `<!channel>`).
class CampBroadcast extends CampNode {
  const CampBroadcast(this.kind);
  final String kind;
  @override
  Object toJson() => {'t': 'bc', 'kind': kind};
}

/// `@[id:name]`.
class CampMention extends CampNode {
  const CampMention(this.id, this.name);
  final String id;
  final String name;
  @override
  Object toJson() => {'t': 'mention', 'id': id, 'name': name};
}

/// `[lead:12]` left in the text: a record link ("ผู้มุ่งหวัง #12").
class CampEntity extends CampNode {
  const CampEntity(this.module, this.id);
  final String module;
  final String id;
  String get label => '${campEntityLabels[module] ?? module} #$id';
  @override
  Object toJson() => {'t': 'entity', 'label': label};
}

class CampParagraph extends CampNode {
  const CampParagraph(this.children);
  final List<CampNode> children;
  @override
  Object toJson() => {'t': 'p', 'c': campJson(children)};
}

class CampHeading extends CampNode {
  const CampHeading(this.level, this.children);
  final int level;
  final List<CampNode> children;
  @override
  Object toJson() => {'t': 'h', 'level': level, 'c': campJson(children)};
}

class CampQuote extends CampNode {
  const CampQuote(this.children);
  final List<CampNode> children;
  @override
  Object toJson() => {'t': 'quote', 'c': campJson(children)};
}

class CampListItem {
  const CampListItem(this.children, this.nested);
  final List<CampNode> children;
  final List<CampList> nested;
}

class CampList extends CampNode {
  const CampList({required this.ordered, this.start = 1, required this.items});
  final bool ordered;
  final int start;
  final List<CampListItem> items;
  @override
  Object toJson() => {
        't': ordered ? 'ol' : 'ul',
        if (ordered) 'start': start,
        'items': [
          for (final it in items) {'c': campJson(it.children), 'children': [for (final n in it.nested) n.toJson()]},
        ],
      };
}

class CampRule extends CampNode {
  const CampRule();
  @override
  Object toJson() => {'t': 'hr'};
}

class CampTable extends CampNode {
  const CampTable(this.align, this.head, this.rows);

  /// Per column: 'left' / 'center' / 'right' / null.
  final List<String?> align;
  final List<List<CampNode>> head;
  final List<List<List<CampNode>>> rows;
  @override
  Object toJson() => {
        't': 'table',
        'align': align,
        'head': [for (final c in head) campJson(c)],
        'rows': [
          for (final r in rows) [for (final c in r) campJson(c)],
        ],
      };
}

class CampCodeBlock extends CampNode {
  const CampCodeBlock(this.lang, this.text);

  /// As written after the fence ("js", "SQL"…), '' when none.
  final String lang;
  final String text;
  @override
  Object toJson() => {'t': 'codeblock', 'lang': lang, 'text': text};
}

/// Nodes → JSON with neighbouring text merged (the corpus shape).
List<Object> campJson(List<CampNode> nodes) {
  final out = <Object>[];
  for (final n in nodes) {
    final j = n.toJson();
    if (j is String) {
      if (j.isEmpty) continue;
      if (out.isNotEmpty && out.last is String) {
        out[out.length - 1] = '${out.last}$j';
      } else {
        out.add(j);
      }
    } else {
      out.add(j);
    }
  }
  return out;
}

const campEntityLabels = <String, String>{
  'activity': 'กิจกรรม',
  'task': 'งาน',
  'lead': 'ผู้มุ่งหวัง',
  'contact': 'ผู้ติดต่อ',
  'account': 'ลูกค้า',
  'case': 'เคส',
  'product': 'สินค้า',
  'service': 'บริการ',
};

// ── blocks (campMrkdwnBlocks.js) ────────────────────────────────────────────

/// "-----", "=====", "───", "***" … alone on a line (3+ of one character).
final campHrRe = RegExp(r'^\s*([-=_*─━])(?:\s*\1){2,}\s*$');

final _linkTokenRe = RegExp(r'<(?:https?://|mailto:)[^|>\s]+\|[^>\n]+>|<(?:https?://|mailto:)[^>\s]+>|\[[^\]\n]+\]\((?:https?://|mailto:)[^)\s]+\)');
final _maskRe = RegExp('\u0000(\\d+)\u0000');

({String masked, String Function(String) restore}) _maskLinks(String line) {
  final links = <String>[];
  final masked = line.replaceAllMapped(_linkTokenRe, (m) {
    links.add(m[0]!);
    return '\u0000${links.length - 1}\u0000';
  });
  return (
    masked: masked,
    restore: (t) => t.replaceAllMapped(_maskRe, (m) {
          final i = int.parse(m[1]!);
          return i < links.length ? links[i] : '';
        }),
  );
}

bool _hasPipe(String line) => _maskLinks(line).masked.contains('|');

List<String> _tableCells(String line) {
  final mk = _maskLinks(line);
  var s = mk.masked.trim();
  if (s.startsWith('|')) s = s.substring(1);
  if (s.endsWith('|') && !s.endsWith(r'\|')) s = s.substring(0, s.length - 1);
  return s.split(RegExp(r'(?<!\\)\|')).map((c) => mk.restore(c.trim().replaceAll(r'\|', '|'))).toList();
}

final _tableSepRe = RegExp(r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$');

bool _isTableStart(List<String> lines, int i) =>
    _hasPipe(lines[i]) && _tableSepRe.hasMatch(i + 1 < lines.length ? lines[i + 1] : '') && _tableCells(lines[i]).length >= 2;

final _listRe = RegExp(r'^(\s*)([-*•]|\d+[.)])\s+(.*)$');

int _indentOf(String s) => s.replaceAll('\t', '  ').length;

class _RawItem {
  _RawItem(this.indent, this.ordered, this.num, this.text);
  final int indent;
  final bool ordered;
  final int num;
  String text;
}

class _RawList {
  _RawList(this.ordered, this.start);
  final bool ordered;
  final int start;
  final items = <({String text, List<_RawList> children})>[];
}

List<_RawList> _buildList(List<_RawItem> items) {
  final root = <_RawList>[];
  final stack = <({int indent, _RawList block})>[];
  for (final it in items) {
    while (stack.isNotEmpty && stack.last.indent > it.indent) {
      stack.removeLast();
    }
    var top = stack.isEmpty ? null : stack.last;
    ({int indent, _RawList block}) open() {
      final block = _RawList(it.ordered, it.ordered ? it.num : 0);
      final parent = stack.isEmpty ? null : stack.last;
      if (parent != null && parent.indent < it.indent) {
        parent.block.items.last.children.add(block);
      } else {
        root.add(block);
      }
      stack.add((indent: it.indent, block: block));
      return stack.last;
    }

    if (top == null || top.indent < it.indent) {
      top = open();
    } else if (top.block.ordered != it.ordered) {
      stack.removeLast();
      top = open();
    }
    top.block.items.add((text: it.text, children: <_RawList>[]));
  }
  return root;
}

/// Raw blocks with their text still in mrkdwn (inline parsing happens in [campMrkdwn]).
sealed class _Raw {}

class _RawPara extends _Raw {
  _RawPara(this.text);
  final String text;
}

class _RawCode extends _Raw {
  _RawCode(this.lang, this.text);
  final String lang, text;
}

class _RawHr extends _Raw {}

class _RawTable extends _Raw {
  _RawTable(this.head, this.align, this.rows);
  final List<String> head;
  final List<String?> align;
  final List<List<String>> rows;
}

class _RawHeading extends _Raw {
  _RawHeading(this.level, this.text);
  final int level;
  final String text;
}

class _RawQuote extends _Raw {
  _RawQuote(this.text);
  final String text;
}

class _RawListBlock extends _Raw {
  _RawListBlock(this.list);
  final _RawList list;
}

final _fenceStartRe = RegExp(r'^\s*```');
final _fenceEndRe = RegExp(r'```\s*$');

List<_Raw> _splitBlocks(String text) {
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  final blocks = <_Raw>[];
  var i = 0;
  var para = <String>[];

  void flushPara() {
    if (para.isEmpty) return;
    final t = para.join('\n').trimRight();
    if (t.isNotEmpty) blocks.add(_RawPara(t));
    para = [];
  }

  while (i < lines.length) {
    final line = lines[i];

    if (_fenceStartRe.hasMatch(line)) {
      flushPara();
      final first = line.trim().substring(3);
      if (first.length >= 3 && first.endsWith('```')) {
        blocks.add(_RawCode('', first.substring(0, first.length - 3)));
        i += 1;
        continue;
      }
      // "```js" = language; "```some code" = code on the fence line
      final lang = RegExp(r'^[\w+#-]{1,20}$').hasMatch(first) ? first : '';
      final buf = first.isNotEmpty && lang.isEmpty ? [first] : <String>[];
      i += 1;
      while (i < lines.length && !_fenceStartRe.hasMatch(lines[i]) && !_fenceEndRe.hasMatch(lines[i])) {
        buf.add(lines[i]);
        i += 1;
      }
      if (i < lines.length) {
        final tail = lines[i].replaceFirst(_fenceEndRe, '');
        if (!_fenceStartRe.hasMatch(lines[i]) && tail.isNotEmpty) buf.add(tail);
        i += 1;
      }
      blocks.add(_RawCode(lang, buf.join('\n')));
      continue;
    }

    if (campHrRe.hasMatch(line)) {
      flushPara();
      blocks.add(_RawHr());
      i += 1;
      continue;
    }

    if (_isTableStart(lines, i)) {
      flushPara();
      final piped = lines[i].trim().startsWith('|');
      final head = _tableCells(lines[i]);
      final align = _tableCells(lines[i + 1])
          .map((c) => c.startsWith(':') && c.endsWith(':')
              ? 'center'
              : c.endsWith(':')
                  ? 'right'
                  : c.startsWith(':')
                      ? 'left'
                      : null)
          .toList();
      i += 2;
      final rows = <List<String>>[];
      while (i < lines.length && lines[i].trim() != '' && _hasPipe(lines[i]) && (!piped || lines[i].trim().startsWith('|'))) {
        final cells = _tableCells(lines[i]);
        rows.add([for (var ci = 0; ci < head.length; ci++) ci < cells.length ? cells[ci] : '']);
        i += 1;
      }
      blocks.add(_RawTable(head, align, rows));
      continue;
    }

    final heading = RegExp(r'^(#{1,3})\s+(.+)$').firstMatch(line);
    if (heading != null) {
      flushPara();
      blocks.add(_RawHeading(heading[1]!.length, heading[2]!));
      i += 1;
      continue;
    }

    if (line.startsWith('>') || line.startsWith('&gt;')) {
      flushPara();
      final buf = <String>[];
      while (i < lines.length && (lines[i].startsWith('>') || lines[i].startsWith('&gt;'))) {
        buf.add(lines[i].replaceFirst(RegExp(r'^(?:>|&gt;)\s?'), ''));
        i += 1;
      }
      blocks.add(_RawQuote(buf.join('\n')));
      continue;
    }

    if (_listRe.hasMatch(line)) {
      flushPara();
      final items = <_RawItem>[];
      while (i < lines.length) {
        final m = _listRe.firstMatch(lines[i]);
        if (m != null) {
          final ordered = RegExp(r'\d').hasMatch(m[2]!);
          items.add(_RawItem(_indentOf(m[1]!), ordered, ordered ? int.parse(RegExp(r'\d+').firstMatch(m[2]!)![0]!) : 0, m[3]!));
          i += 1;
          continue;
        }
        // an indented line right under an item continues it
        if (items.isNotEmpty && RegExp(r'^\s{2,}\S').hasMatch(lines[i])) {
          items.last.text += '\n${lines[i].trim()}';
          i += 1;
          continue;
        }
        break;
      }
      blocks.addAll(_buildList(items).map(_RawListBlock.new));
      continue;
    }

    if (line.trim() == '') {
      flushPara();
      i += 1;
      continue;
    }

    para.add(line);
    i += 1;
  }
  flushPara();
  return blocks;
}

/// Short label for a bare link chip: host + path, without protocol / "www.".
String campLinkChipLabel(String url, {int max = 48}) {
  var s = url;
  final u = Uri.tryParse(url);
  if (u != null && u.hasScheme && u.host.isNotEmpty) {
    final host = '${u.host.replaceFirst(RegExp(r'^www\.'), '')}${u.hasPort ? ':${u.port}' : ''}';
    final path = u.path == '/' || u.path.isEmpty ? '' : u.path;
    s = '$host$path${u.hasQuery && u.query.isNotEmpty ? '?${u.query}' : ''}${u.hasFragment && u.fragment.isNotEmpty ? '#${u.fragment}' : ''}';
    try {
      s = Uri.decodeFull(s); // show Thai / other scripts as letters, not %E0%B8…
    } catch (_) {}
  } else {
    s = s.replaceFirst(RegExp(r'^https?://'), '');
  }
  return s.length > max ? '${s.substring(0, max - 1)}…' : s;
}

/// Bold / italic / strike that wrap a link, e.g. n8n's `_Automated with this <url|n8n workflow>_`.
({String before, String mark, String inner, String after})? campFindLinkWrappedSpan(String s) {
  if (!RegExp(r'[*_~]').hasMatch(s) || !RegExp(r'<(?:https?|mailto):|\]\((?:https?|mailto):').hasMatch(s)) return null;
  final links = <String>[];
  final masked = s.replaceAllMapped(_linkTokenRe, (m) {
    links.add(m[0]!);
    return '\u0000${links.length - 1}\u0000';
  });
  if (links.isEmpty) return null;
  final re = RegExp('(^|[\\s(])([*_~])(?=\\S)([^\\n]*?\u0000\\d+\u0000[^\\n]*?)(?<=\\S)\\2(?=\$|[\\s.,!?:;)])');
  final m = re.firstMatch(masked);
  if (m == null) return null;
  String unmask(String x) => x.replaceAllMapped(_maskRe, (mm) => links[int.parse(mm[1]!)]);
  final start = m.start + m[1]!.length;
  return (
    before: unmask(masked.substring(0, start)),
    mark: m[2]!,
    inner: unmask(m[3]!),
    after: unmask(masked.substring(m.end)),
  );
}

// ── inline (CampMrkdwn.jsx) ─────────────────────────────────────────────────

final _colonRe = RegExp(r':([a-z0-9_+\-]+):', caseSensitive: false);

/// `:white_check_mark:` → ✅ (the web's emoji-mart table); unknown names stay as typed.
String campReplaceShortcodes(String text) =>
    text.replaceAllMapped(_colonRe, (m) => campEmojiShortcodes[m[1]!.toLowerCase()] ?? m[0]!);

const _wrapMark = {'*': 'b', '_': 'i', '~': 's'};

final _entityRe = RegExp(
  r'\[(activity|task|lead|contact|account|case|product|service):(\d+)\]'
  r'|@?@\[(\d+):((?:[^\[\]]|\[[^\[\]]*\])+)\]'
  r'|\[([^\]\n]+)\]\(((?:https?://|mailto:)[^)\s]+)\)'
  r'|<((?:https?://|mailto:)[^|>\s]+)\|([^>\n]+)>'
  r'|<(mailto:[^|>\s]+)>',
);

/// Without mentions (Block Kit sections on the web): `@[id:name]` stays text.
final _entityNoMentionRe = RegExp(
  r'\[(activity|task|lead|contact|account|case|product|service):(\d+)\]()()'
  r'|\[([^\]\n]+)\]\(((?:https?://|mailto:)[^)\s]+)\)'
  r'|<((?:https?://|mailto:)[^|>\s]+)\|([^>\n]+)>'
  r'|<(mailto:[^|>\s]+)>',
);

/// Bare e-mail (web PLAIN_EMAIL_RE): not inside a word, URL or @mention.
const _plainEmail = r'(?<![\w.%+\-@/])[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}(?![\w-])';
final _urlOrEmailRe = RegExp('(https?://[^\\s<]+)|($_plainEmail)', caseSensitive: false);

/// splitCommentPlainWithUrls: text / url pieces (trailing ")" "." … stay text).
List<({bool url, String value, bool email})> _splitUrls(String text) {
  if (text.isEmpty) return const [];
  final out = <({bool url, String value, bool email})>[];
  var last = 0;
  for (final m in _urlOrEmailRe.allMatches(text)) {
    if (m.start > last) out.add((url: false, value: text.substring(last, m.start), email: false));
    if (m[1] == null) {
      out.add((url: false, value: m[0]!, email: true));
      last = m.end;
      continue;
    }
    var url = m[0]!;
    var trailing = '';
    while (url.length > 8 && RegExp(r'[),.;:!?\]]$').hasMatch(url)) {
      trailing = url.substring(url.length - 1) + trailing;
      url = url.substring(0, url.length - 1);
    }
    if (url.isNotEmpty) out.add((url: true, value: url, email: false));
    if (trailing.isNotEmpty) out.add((url: false, value: trailing, email: false));
    last = m.end;
  }
  if (last < text.length) out.add((url: false, value: text.substring(last), email: false));
  return out.isEmpty ? [(url: false, value: text, email: false)] : out;
}

/// Inline nodes of one block's text: renderCampInline (mentions + link chips on, as in Camp).
List<CampNode> campInline(String? text, {bool linkChip = true, bool mentions = true}) {
  if (text == null || text.isEmpty) return const [];
  final span = campFindLinkWrappedSpan(text);
  if (span != null) {
    return [
      ...campInline(span.before, linkChip: linkChip, mentions: mentions),
      CampMark(_wrapMark[span.mark]!, campInline(span.inner, linkChip: linkChip, mentions: mentions)),
      ...campInline(span.after, linkChip: linkChip, mentions: mentions),
    ];
  }
  final raw = campReplaceShortcodes(text);
  final out = <CampNode>[];
  var last = 0;
  void plain(String value) {
    for (final part in _splitUrls(value)) {
      if (part.email) {
        out.add(CampLink('mailto:${part.value}', [CampText(part.value)]));
      } else if (part.url) {
        out.add(linkChip ? CampLinkChip(part.value) : CampLink(part.value, [CampText(part.value)]));
      } else {
        out.addAll(_inlineMarkdown(part.value));
      }
    }
  }

  for (final em in (mentions ? _entityRe : _entityNoMentionRe).allMatches(raw)) {
    if (em.start > last) plain(raw.substring(last, em.start));
    if (em[3] != null && em[3]!.isNotEmpty) {
      out.add(CampMention(em[3]!, em[4]!));
    } else if (em[6] != null) {
      out.add(CampLink(em[6]!, _inlineMarkdown(em[5]!)));
    } else if (em[7] != null) {
      out.add(CampLink(em[7]!, _inlineMarkdown(em[8]!)));
    } else if (em[9] != null) {
      out.add(CampLink(em[9]!, [CampText(em[9]!.substring(7))]));
    } else {
      out.add(CampEntity(em[1]!, em[2]!));
    }
    last = em.end;
  }
  if (last < raw.length) plain(raw.substring(last));
  return out;
}

final _broadcastRe = RegExp(r'<!(channel|here|everyone)>|(^|[\s])@(channel|here|everyone)(?![\w-])');

void _pushTextWithBroadcasts(List<CampNode> out, String text) {
  if (text.isEmpty) return;
  var last = 0;
  for (final m in _broadcastRe.allMatches(text)) {
    if (m.start > last) out.add(CampText(text.substring(last, m.start)));
    if (m[1] != null) {
      out.add(CampBroadcast(m[1]!));
    } else {
      if (m[2]!.isNotEmpty) out.add(CampText(m[2]!));
      out.add(CampBroadcast(m[3]!));
    }
    last = m.end;
  }
  if (last < text.length) out.add(CampText(text.substring(last)));
}

final _combinedRe = RegExp(
  r'\[([^\]]+)\]\(((?:https?://|mailto:)[^)\s]+)\)'
  r'|~~([^~]+)~~'
  r'|\*\*([^*]+)\*\*'
  r'|\*([^*\n]+)\*'
  r'|`([^`]+)`'
  r'|(?<![A-Za-z0-9_À-ɏ฀-๿\\])_([^_\n]+)_(?![A-Za-z0-9_À-ɏ฀-๿])',
);

/// renderInlineMarkdown: *bold* **bold** _italic_ `code` ~~strike~~ [label](url) + broadcasts.
List<CampNode> _inlineMarkdown(String text) {
  if (text.isEmpty) return const [];
  final out = <CampNode>[];
  var last = 0;
  for (final m in _combinedRe.allMatches(text)) {
    if (m.start > last) _pushTextWithBroadcasts(out, text.substring(last, m.start));
    if (m[1] != null && m[2] != null) {
      out.add(CampLink(m[2]!, [CampText(m[1]!)]));
    } else if (m[3] != null) {
      out.add(CampMark('s', [CampText(m[3]!)]));
    } else if (m[4] != null) {
      out.add(CampMark('b', [CampText(m[4]!)]));
    } else if (m[5] != null) {
      out.add(CampMark('b', [CampText(m[5]!)]));
    } else if (m[6] != null) {
      out.add(CampMark('code', [CampText(m[6]!)]));
    } else if (m[7] != null) {
      out.add(CampMark('i', [CampText(m[7]!)]));
    }
    last = m.end;
  }
  if (last < text.length) _pushTextWithBroadcasts(out, text.substring(last));
  return out;
}

CampList _list(_RawList l, bool linkChip) => CampList(
      ordered: l.ordered,
      start: l.ordered ? l.start : 1,
      items: [
        for (final it in l.items) CampListItem(campInline(it.text, linkChip: linkChip), [for (final c in it.children) _list(c, linkChip)]),
      ],
    );

/// A message's text → blocks, as the web shows it (renderCampMarkdownBlocks).
/// [linkChip]: bare URLs as chips (Camp); off = plain underlined links (bubble chat).
List<CampNode> campMrkdwn(String text, {bool linkChip = true}) => [
      for (final b in _splitBlocks(text))
        switch (b) {
          _RawCode() => CampCodeBlock(b.lang, b.text),
          _RawHr() => const CampRule(),
          _RawTable() => CampTable(
              b.align,
              [for (final c in b.head) campInline(c, linkChip: linkChip)],
              [
                for (final r in b.rows) [for (final c in r) campInline(c, linkChip: linkChip)],
              ],
            ),
          _RawHeading() => CampHeading(b.level, campInline(b.text, linkChip: linkChip)),
          _RawQuote() => CampQuote(campInline(b.text, linkChip: linkChip)),
          _RawListBlock() => _list(b.list, linkChip),
          _RawPara() => CampParagraph(campInline(b.text, linkChip: linkChip)),
        },
    ];

// ── code block helpers (CampCodeBlock.jsx) ──────────────────────────────────

const _codeAliases = {
  'js': 'javascript',
  'ts': 'typescript',
  'py': 'python',
  'sh': 'bash',
  'shell': 'bash',
  'yml': 'yaml',
  'md': 'markdown',
  'c#': 'csharp',
  'cs': 'csharp',
  'c++': 'cpp',
  'html': 'xml',
  'vue': 'xml',
};

/// Language id for highlighting ('' = plain: no guessing, like the web).
String campCodeLang(String lang) {
  final l = lang.trim().toLowerCase();
  if (l.isEmpty || l == 'text' || l == 'plain' || l == 'plaintext') return '';
  return _codeAliases[l] ?? l;
}

/// Label shown on the block (the web's CODE_BLOCK_LANGUAGES labels).
String campCodeLangLabel(String lang, String raw) {
  if (lang.isEmpty) return '';
  return _codeLabels[lang] ?? raw.toUpperCase();
}

const _codeLabels = {
  'json': 'JSON',
  'javascript': 'JavaScript',
  'typescript': 'TypeScript',
  'sql': 'SQL',
  'php': 'PHP',
  'dart': 'Dart',
  'python': 'Python',
  'java': 'Java',
  'csharp': 'C#',
  'cpp': 'C++',
  'c': 'C',
  'go': 'Go',
  'rust': 'Rust',
  'ruby': 'Ruby',
  'swift': 'Swift',
  'kotlin': 'Kotlin',
  'html': 'HTML',
  'css': 'CSS',
  'scss': 'SCSS',
  'xml': 'XML',
  'yaml': 'YAML',
  'markdown': 'Markdown',
  'bash': 'Bash',
  'shell': 'Shell',
  'powershell': 'PowerShell',
  'dockerfile': 'Dockerfile',
  'graphql': 'GraphQL',
  'lua': 'Lua',
  'perl': 'Perl',
  'r': 'R',
};
