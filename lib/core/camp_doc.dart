// Camp composer document ↔ stored mrkdwn: a line-by-line port of the web's
// frontend/src/features/camp/composer/campDoc.js (and codePaste.js below), so a
// message typed on the app is stored with the same characters as on the web.
//
// The document is the web editor's JSON (ProseMirror shape) as plain maps:
//   {type: doc|paragraph|hardBreak|text|bulletList|orderedList|listItem|blockquote|
//          codeBlock|campMention|campBroadcast|campChannel, content?, text?, marks?, attrs?}
// test/fixtures/camp_doc_corpus.json is written by the web's own code
// (NEXTX frontend/scripts/campMrkdwnCorpus.mjs); test/camp_doc_test.dart checks every case.

import 'dart:convert';

import 'package:highlight/highlight.dart' show highlight;

typedef CampDocNode = Map<String, dynamic>;

const _markOrder = ['link', 'bold', 'italic', 'strike', 'code'];
const _marker = {'bold': '*', 'italic': '_', 'strike': '~~', 'code': '`'};

bool _sameMark(Map? a, Map? b) {
  if (a == null || b == null || a['type'] != b['type']) return false;
  if (a['type'] == 'link') return '${(a['attrs'] as Map?)?['href'] ?? ''}' == '${(b['attrs'] as Map?)?['href'] ?? ''}';
  return true;
}

List<Map> _sortedMarks(Map node) {
  final ms = [for (final m in (node['marks'] as List? ?? const [])) if (_markOrder.contains((m as Map)['type'])) m];
  // stable sort like Array.prototype.sort
  final idx = [for (var i = 0; i < ms.length; i++) i];
  idx.sort((x, y) {
    final d = _markOrder.indexOf(ms[x]['type']) - _markOrder.indexOf(ms[y]['type']);
    return d != 0 ? d : x - y;
  });
  return [for (final i in idx) ms[i]];
}

final _trailWs = RegExp(r'[ \t]*$');
final _leadWs = RegExp(r'^[ \t]*');

String _inlineToMrkdwn(List content) {
  var out = '';
  final stack = <({Map mark, int start})>[];

  void closeTo(int depth) {
    while (stack.length > depth) {
      final e = stack.removeLast();
      final trail = _trailWs.firstMatch(out)![0]!;
      out = out.substring(0, out.length - trail.length);
      if (e.mark['type'] == 'link') {
        final href = '${(e.mark['attrs'] as Map?)?['href'] ?? ''}';
        final inner = out.substring(e.start + 1);
        if (inner.trim().isEmpty) {
          out = out.substring(0, e.start) + inner;
        } else if (inner == href || inner == href.replaceFirst(RegExp(r'^https?://'), '')) {
          out = out.substring(0, e.start) + href;
        } else if (RegExp(r'^mailto:', caseSensitive: false).hasMatch(href) && inner == href.substring(7)) {
          out = out.substring(0, e.start) + inner; // e-mail stays bare; the viewer links it
        } else {
          out += ']($href)';
        }
      } else {
        final m = _marker[e.mark['type']]!;
        if (out.length == e.start + m.length) {
          out = out.substring(0, e.start);
        } else {
          out += m;
        }
      }
      out += trail;
    }
  }

  for (final raw in content) {
    if (raw is! Map) continue;
    final node = raw;
    final attrs = node['attrs'] as Map?;
    switch (node['type']) {
      case 'hardBreak':
        closeTo(0);
        out += '\n';
        continue;
      case 'campMention':
        closeTo(0);
        out += '@[${attrs?['id']}:${attrs?['name'] ?? ''}]';
        continue;
      case 'campBroadcast':
        closeTo(0);
        out += '@${attrs?['kind'] ?? 'here'}';
        continue;
      case 'campChannel':
        closeTo(0);
        out += '#${attrs?['name'] ?? ''}';
        continue;
      case 'text':
        break;
      default:
        continue;
    }
    final text = '${node['text'] ?? ''}'.replaceAll('​', '');
    if (text.isEmpty) continue;
    final marks = _sortedMarks(node);
    var keep = 0;
    while (keep < stack.length && keep < marks.length && _sameMark(stack[keep].mark, marks[keep])) {
      keep += 1;
    }
    closeTo(keep);
    var body = text;
    if (marks.length > keep) {
      final lead = _leadWs.firstMatch(body)![0]!;
      out += lead;
      body = body.substring(lead.length);
      if (body.isEmpty) continue;
      for (var i = keep; i < marks.length; i += 1) {
        final mark = marks[i];
        stack.add((mark: mark, start: out.length));
        out += mark['type'] == 'link' ? '[' : _marker[mark['type']]!;
      }
    }
    out += body;
  }
  closeTo(0);
  return out;
}

List<String> _blockLines(Map node, [int depth = 0]) {
  final lines = <String>[];
  final kids = (node['content'] as List?) ?? const [];
  switch (node['type']) {
    case 'doc':
      for (final k in kids) {
        lines.addAll(_blockLines(k as Map, depth));
      }
    case 'paragraph':
      lines.addAll(_inlineToMrkdwn(kids).split('\n'));
    case 'codeBlock':
      final code = kids.map((k) => '${(k as Map)['text'] ?? ''}').join().replaceFirst(RegExp(r'\n+$'), '');
      final lang = campCodeLangAttr((node['attrs'] as Map?)?['language']);
      lines
        ..add('```$lang')
        ..addAll(code.split('\n'))
        ..add('```');
    case 'blockquote':
      final inner = <String>[];
      for (final k in kids) {
        inner.addAll(_blockLines(k as Map, 0));
      }
      for (final l in inner) {
        lines.add(l.isNotEmpty ? '> $l' : '>');
      }
    case 'bulletList':
    case 'orderedList':
      final ordered = node['type'] == 'orderedList';
      var n = _num((node['attrs'] as Map?)?['start']) ?? 1;
      if (n == 0) n = 1;
      final pad = '  ' * depth;
      for (final li in kids) {
        if ((li as Map)['type'] != 'listItem') continue;
        final parts = (li['content'] as List?) ?? const [];
        final textParts = <String>[];
        final nested = <Map>[];
        for (final p in parts) {
          final pm = p as Map;
          if (pm['type'] == 'bulletList' || pm['type'] == 'orderedList') {
            nested.add(pm);
          } else {
            textParts.addAll(_blockLines(pm, 0));
          }
        }
        final head = textParts.where((l) => l != '').join(' ');
        lines.add('$pad${ordered ? '$n.' : '-'} $head'.replaceFirst(RegExp(r'\s+$'), ''));
        n += 1;
        for (final sub in nested) {
          lines.addAll(_blockLines(sub, depth + 1));
        }
      }
    default:
      if (kids.isNotEmpty) {
        for (final k in kids) {
          lines.addAll(_blockLines(k as Map, depth));
        }
      } else if (node['text'] != null && '${node['text']}'.isNotEmpty) {
        lines.add('${node['text']}');
      }
  }
  return lines;
}

int? _num(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

/// Editor document → mrkdwn (blank lines kept, at most one in a row; trimmed).
String campDocToMrkdwn(Map? doc) {
  if (doc == null) return '';
  return _blockLines(doc).join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').replaceAll(RegExp(r'^\n+|\s+$'), '');
}

// ── mrkdwn → document ──

final _urlRe = RegExp(r'''https?://[^\s<>"]+[^\s<>".,;:!?)\]'"]''');
// bare e-mail (web EMAIL_RE) → mailto: link mark
final _urlOrEmailRe = RegExp('''${_urlRe.pattern}|(?<![\\w.%+\\-@/])[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\\.[A-Za-z0-9-]+)*\\.[A-Za-z]{2,}(?![\\w-])''');
final _broadcastRe = RegExp(r'(^|[\s(])@(here|channel|everyone)(?![\w-])');

CampDocNode? _textNode(String text, List<Map>? marks) {
  if (text.isEmpty) return null;
  return marks != null && marks.isNotEmpty
      ? {'type': 'text', 'text': text, 'marks': [for (final m in marks) _copy(m)]}
      : {'type': 'text', 'text': text};
}

Map<String, dynamic> _copy(Map m) => {
      for (final e in m.entries) '${e.key}': e.value is Map ? _copy(e.value as Map) : e.value,
    };

void _pushText(List<CampDocNode?> out, String text, List<Map>? marks) {
  if (text.isEmpty) return;
  final hasLink = (marks ?? const []).any((m) => m['type'] == 'link');
  final hasCode = (marks ?? const []).any((m) => m['type'] == 'code');
  var last = 0;
  final pieces = <({String t, String? href})>[];
  if (!hasLink && !hasCode) {
    for (final m in _urlOrEmailRe.allMatches(text)) {
      if (m.start > last) pieces.add((t: text.substring(last, m.start), href: null));
      pieces.add((t: m[0]!, href: RegExp(r'^https?:', caseSensitive: false).hasMatch(m[0]!) ? m[0]! : 'mailto:${m[0]!}'));
      last = m.end;
    }
  }
  if (last < text.length) pieces.add((t: text.substring(last), href: null));
  for (final p in pieces) {
    if (p.href != null) {
      out.add(_textNode(p.t, [
        ...?marks,
        {'type': 'link', 'attrs': {'href': p.href}},
      ]));
      continue;
    }
    if (hasCode) {
      out.add(_textNode(p.t, marks));
      continue;
    }
    var l2 = 0;
    for (final b in _broadcastRe.allMatches(p.t)) {
      final at = b.start + b[1]!.length;
      if (at > l2) out.add(_textNode(p.t.substring(l2, at), marks));
      out.add({'type': 'campBroadcast', 'attrs': {'kind': b[2]}});
      l2 = b.end;
    }
    if (l2 < p.t.length) out.add(_textNode(p.t.substring(l2), marks));
  }
}

// emphasis: marker must not touch an ASCII letter/digit (snake_case, 2*3*4 stay text)
final _emph = [
  (re: RegExp(r'(^|[^A-Za-z0-9*])\*\*(?=\S)([^*\n]*?\S)\*\*(?![A-Za-z0-9*])'), type: 'bold'),
  (re: RegExp(r'(^|[^A-Za-z0-9*])\*(?=\S)([^*\n]*?\S)\*(?![A-Za-z0-9*])'), type: 'bold'),
  (re: RegExp(r'(^|[^A-Za-z0-9~])~~(?=\S)([^~\n]*?\S)~~(?![A-Za-z0-9~])'), type: 'strike'),
  (re: RegExp(r'(^|[^A-Za-z0-9~])~(?=\S)([^~\n]*?\S)~(?![A-Za-z0-9~])'), type: 'strike'),
  (re: RegExp(r'(^|[^A-Za-z0-9_])_(?=\S)([^_\n]*?\S)_(?![A-Za-z0-9_])'), type: 'italic'),
];

void _parseEmphasis(String text, List<Map> marks, List<CampDocNode?> out) {
  ({int start, int end, String inner, String type})? best;
  for (final e in _emph) {
    final m = e.re.firstMatch(text);
    if (m == null) continue;
    final start = m.start + m[1]!.length;
    if (best == null || start < best.start) best = (start: start, end: m.end, inner: m[2]!, type: e.type);
  }
  if (best == null || marks.any((x) => x['type'] == best!.type)) {
    _pushText(out, text, marks);
    return;
  }
  _pushText(out, text.substring(0, best.start), marks);
  _parseEmphasis(best.inner, [
    ...marks,
    {'type': best.type},
  ], out);
  _parseEmphasis(text.substring(best.end), marks, out);
}

final _inlineRe = RegExp(r'@\[(\d+):((?:[^[\]]|\[[^[\]]*\])+)\]|`([^`\n]+)`|\[([^\]\n]+)\]\(((?:https?://|mailto:)[^\s)]+)\)|<((?:https?://|mailto:)[^|>\s]+)(?:\|([^>\n]+))?>');

/// One mrkdwn line → inline nodes.
List<CampDocNode> campParseInline(String? line, [List<Map> marks = const []]) {
  final out = <CampDocNode?>[];
  final s = line ?? '';
  var last = 0;
  for (final m in _inlineRe.allMatches(s)) {
    if (m.start > last) _parseEmphasis(s.substring(last, m.start), marks, out);
    if (m[1] != null) {
      out.add({'type': 'campMention', 'attrs': {'id': m[1], 'name': m[2]}});
    } else if (m[3] != null) {
      out.add(_textNode(m[3]!, [
        ...marks,
        {'type': 'code'},
      ]));
    } else if (m[4] != null) {
      _parseEmphasis(m[4]!, [
        ...marks,
        {'type': 'link', 'attrs': {'href': m[5]}},
      ], out);
    } else {
      _parseEmphasis(m[7] ?? m[6]!.replaceFirst(RegExp(r'^mailto:', caseSensitive: false), ''), [
        ...marks,
        {'type': 'link', 'attrs': {'href': m[6]}},
      ], out);
    }
    last = m.end;
  }
  if (last < s.length) _parseEmphasis(s.substring(last), marks, out);
  return out.whereType<CampDocNode>().toList();
}

CampDocNode _paragraph(String line) {
  final content = campParseInline(line);
  return content.isNotEmpty ? {'type': 'paragraph', 'content': content} : {'type': 'paragraph'};
}

final _listRe = RegExp(r'^(\s*)([-•*]|\d+[.)])\s+(.*)$');

List<CampDocNode> _buildLists(List<({int depth, bool ordered, int num, String text})> items) {
  final root = <CampDocNode>[];
  final stack = <({int depth, CampDocNode list})>[];
  CampDocNode newList(String type, ({int depth, bool ordered, int num, String text}) it) => {
        'type': type,
        if (it.ordered && it.num != 1) 'attrs': {'start': it.num},
        'content': <CampDocNode>[],
      };
  for (final it in items) {
    while (stack.isNotEmpty && stack.last.depth > it.depth) {
      stack.removeLast();
    }
    var top = stack.isEmpty ? null : stack.last;
    final type = it.ordered ? 'orderedList' : 'bulletList';
    if (top == null || top.depth < it.depth) {
      final list = newList(type, it);
      if (top != null) {
        final items0 = top.list['content'] as List;
        if (items0.isNotEmpty) {
          ((items0.last as Map)['content'] as List).add(list);
        } else {
          root.add(list);
        }
      } else {
        root.add(list);
      }
      stack.add((depth: it.depth, list: list));
      top = stack.last;
    } else if (top.list['type'] != type) {
      final list = newList(type, it);
      stack.removeLast();
      final parent = stack.isEmpty ? null : stack.last;
      if (parent != null) {
        (((parent.list['content'] as List).last as Map)['content'] as List).add(list);
      } else {
        root.add(list);
      }
      stack.add((depth: it.depth, list: list));
      top = stack.last;
    }
    (top.list['content'] as List).add({
      'type': 'listItem',
      'content': [_paragraph(it.text)],
    });
  }
  return root;
}

/// A code block language as written after ``` ("sql", "c#"); '' when none / not a language.
String campCodeLangAttr(Object? raw) {
  final v = '${raw ?? ''}'.trim();
  return RegExp(r'^[\w+#-]{1,20}$').hasMatch(v) && !RegExp(r'^(null|plaintext|text)$', caseSensitive: false).hasMatch(v) ? v.toLowerCase() : '';
}

/// mrkdwn → editor document (editing a message, restoring a draft, pasting).
CampDocNode campMrkdwnToDoc(String? text) {
  final lines = (text ?? '').replaceAll('\r\n', '\n').split('\n');
  final content = <CampDocNode>[];
  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    if (line.trim().startsWith('```')) {
      final first = line.trim().substring(3);
      if (first.endsWith('```') && first.length >= 3) {
        final code = first.substring(0, first.length - 3);
        content.add(code.isNotEmpty
            ? {
                'type': 'codeBlock',
                'content': [
                  {'type': 'text', 'text': code},
                ],
              }
            : {'type': 'codeBlock'});
        i += 1;
        continue;
      }
      final lang = campCodeLangAttr(first);
      final buf = first.isNotEmpty && lang.isEmpty ? [first] : <String>[];
      i += 1;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        buf.add(lines[i]);
        i += 1;
      }
      if (i < lines.length) {
        final t = lines[i].trim();
        final tail = t.length >= 3 ? t.substring(0, t.length - 3) : '';
        if (t != '```' && tail.isNotEmpty) buf.add(tail);
      }
      i += 1;
      final code = buf.join('\n');
      content.add({
        'type': 'codeBlock',
        if (lang.isNotEmpty) 'attrs': {'language': lang},
        if (code.isNotEmpty)
          'content': [
            {'type': 'text', 'text': code},
          ],
      });
      continue;
    }
    if (line.startsWith('>')) {
      final buf = <String>[];
      while (i < lines.length && lines[i].startsWith('>')) {
        buf.add(lines[i].replaceFirst(RegExp(r'^>\s?'), ''));
        i += 1;
      }
      content.add({'type': 'blockquote', 'content': buf.map(_paragraph).toList()});
      continue;
    }
    if (_listRe.hasMatch(line)) {
      final items = <({int depth, bool ordered, int num, String text})>[];
      while (i < lines.length && _listRe.hasMatch(lines[i])) {
        final m = _listRe.firstMatch(lines[i])!;
        final indent = m[1]!.replaceAll('\t', '  ').length;
        final ordered = RegExp(r'\d').hasMatch(m[2]!);
        items.add((depth: indent ~/ 2, ordered: ordered, num: ordered ? int.parse(RegExp(r'\d+').firstMatch(m[2]!)![0]!) : 0, text: m[3]!));
        i += 1;
      }
      content.addAll(_buildLists(items));
      continue;
    }
    content.add(_paragraph(line));
    i += 1;
  }
  return {
    'type': 'doc',
    'content': content.isNotEmpty
        ? content
        : [
            {'type': 'paragraph'},
          ],
  };
}

/// Plain pasted text → paragraphs, URLs linked, no markdown.
List<CampDocNode> campPlainTextToNodes(String? text) => [
      for (final line in (text ?? '').replaceAll('\r\n', '\n').split('\n'))
        () {
          final content = <CampDocNode?>[];
          _pushText(content, line, const []);
          final c = content.whereType<CampDocNode>().toList();
          return c.isNotEmpty ? <String, dynamic>{'type': 'paragraph', 'content': c} : <String, dynamic>{'type': 'paragraph'};
        }(),
    ];

/// A single http(s) URL (pasting it on a selection makes a link).
String? campAsSingleUrl(String? text) {
  final s = (text ?? '').trim();
  return RegExp(r'^https?://[^\s<>"]+$', caseSensitive: false).hasMatch(s) ? s : null;
}

/// `@[id:name]` ids in the text (sent as mention_user_ids).
List<int> campMentionIdsOf(String? text) {
  final ids = <int>{};
  for (final m in RegExp(r'@\[(\d+):').allMatches(text ?? '')) {
    ids.add(int.parse(m[1]!));
  }
  return ids.toList();
}

/// What the caret is typing (web composerModel.detectTrigger): @user, #channel or :emoji.
({String kind, String query, int start})? campDetectTrigger(String before) {
  var m = RegExp(r'(^|[\s(])@([^\s@]{0,30})$').firstMatch(before);
  if (m != null) return (kind: 'user', query: m[2]!, start: before.length - m[2]!.length - 1);
  m = RegExp(r'(^|[\s(])#([^\s#]{0,40})$').firstMatch(before);
  if (m != null) return (kind: 'channel', query: m[2]!, start: before.length - m[2]!.length - 1);
  m = RegExp(r'(^|[\s(]):([a-z0-9_+-]{2,30})$', caseSensitive: false).firstMatch(before);
  if (m != null) return (kind: 'emoji', query: m[2]!, start: before.length - m[2]!.length - 1);
  return null;
}

/// Live markdown (web detectInlineFormat): the text before the caret ends with a
/// closed pair *bold* _italic_ ~strike~ `code` → the mark and where it starts.
({String mark, String inner, int start})? campDetectInlineFormat(String before) {
  final m = RegExp(r'(^|[\s(])(\*|_|~|`)([^*_~`\s](?:[^*_~`\n]*[^*_~`\s])?)\2$').firstMatch(before);
  if (m == null) return null;
  const marks = {'*': 'bold', '_': 'italic', '~': 'strike', '`': 'code'};
  return (mark: marks[m[2]]!, inner: m[3]!, start: before.length - m[3]!.length - 2);
}

/// Web campModel.fuzzyScore: prefix > word prefix > contains > in-order letters.
int campFuzzyScore(String? label, String? query) {
  final a = (label ?? '').toLowerCase();
  final q = (query ?? '').toLowerCase().trim();
  if (q.isEmpty) return 1;
  if (a.startsWith(q)) return 100 - (a.length - q.length).clamp(0, 50);
  if (a.split(RegExp(r'[\s\-_.#@]+')).any((w) => w.startsWith(q))) return 60;
  if (a.contains(q)) return 40;
  var i = 0;
  for (final ch in a.split('')) {
    if (i < q.length && ch == q[i]) i += 1;
  }
  return i == q.length ? 10 : 0;
}

// ── code paste (codePaste.js) ──

const _vscodeModes = {
  'javascriptreact': 'javascript',
  'typescriptreact': 'typescript',
  'shellscript': 'bash',
  'jsonc': 'json',
  'html': 'xml',
  'vue': 'xml',
  'plaintext': '',
  'c#': 'csharp',
};

const campGuessLangs = ['javascript', 'typescript', 'json', 'sql', 'css', 'scss', 'xml', 'python', 'php', 'java', 'dart', 'bash', 'yaml', 'go', 'cs'];

/// Several lines and most of them look like code (not prose with a colon or two).
bool campLooksLikeCode(String? text) {
  final t0 = text ?? '';
  final lines = t0.replaceAll('\r\n', '\n').split('\n').where((l) => l.trim().isNotEmpty).toList();
  if (lines.length < 3) return false;
  if (RegExp(r'^\s*```').hasMatch(t0)) return false;
  var hits = 0;
  for (final l in lines) {
    final t = l.trim();
    if (RegExp(r'[;{}]$').hasMatch(t) ||
        RegExp(r'^[}\])]').hasMatch(t) ||
        RegExp(r'^</?[a-zA-Z][\w-]*[\s>/]').hasMatch(t) ||
        RegExp(r'^(import|export|const|let|var|function|class|def|return|if|for|while|SELECT|INSERT|UPDATE|DELETE|FROM|WHERE|CREATE|ALTER)\b').hasMatch(t) ||
        RegExp(r'^[.#]?[\w-]+\s*\{$').hasMatch(t) ||
        RegExp(r'^[\w-]+\s*:\s*[^:]+;$').hasMatch(t) ||
        (RegExp(r'^\s{2,}\S').hasMatch(l) && RegExp(r'[=(){};<>]').hasMatch(t)) ||
        RegExp(r'=>|::|\+\+|&&|\|\|').hasMatch(t)) {
      hits += 1;
    }
  }
  return hits / lines.length >= 0.6;
}

/// Language of pasted code: the web's sure signs first, then auto-detect among common ones.
String? campGuessLanguage(String? code) {
  final s = (code ?? '').trim();
  if (RegExp(r'^[\[{]').hasMatch(s)) {
    try {
      jsonDecode(s);
      return 'json';
    } catch (_) {}
  }
  if (RegExp(r'^(SELECT|INSERT|UPDATE|DELETE|CREATE|ALTER|WITH)\s', caseSensitive: false).hasMatch(s)) return 'sql';
  if (RegExp(r'^\s*(def|class)\s+\w+.*:\s*$', multiLine: true).hasMatch(s) ||
      (RegExp(r'^\s*(from\s+\S+\s+)?import\s+\w+(\s+as\s+\w+)?\s*$', multiLine: true).hasMatch(s) && !RegExp(r';\s*$', multiLine: true).hasMatch(s))) {
    return 'python';
  }
  if (RegExp(r'^<(!doctype|html|div|[a-z]+[\s>])', caseSensitive: false).hasMatch(s)) return 'xml';
  try {
    String? best;
    var score = 0;
    for (final l in campGuessLangs) {
      final r = highlight.parse(s, language: l);
      final rel = r.relevance ?? 0;
      if (rel > score) {
        score = rel;
        best = l;
      }
    }
    if (best == null || score < 4) return null;
    return best == 'cs' ? 'csharp' : best;
  } catch (_) {
    return null;
  }
}

/// VS Code's clipboard "vscode-editor-data" {"mode": "..."} → language ('' = none, null = not VS Code).
String? campVscodeLanguage(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  String mode;
  try {
    final j = jsonDecode(raw);
    mode = '${j is Map ? j['mode'] ?? '' : ''}'.toLowerCase();
  } catch (_) {
    return null;
  }
  if (mode.isEmpty) return null;
  return _vscodeModes[mode] ?? mode;
}

/// → (code, language) to paste as a code block, or null to paste as text.
({String code, String? language})? campCodeFromClipboard({required String? text, String? vscodeData}) {
  final code = (text ?? '').replaceAll('\r\n', '\n').replaceFirst(RegExp(r'\n+$'), '');
  if (code.trim().isEmpty) return null;
  final fromIde = campVscodeLanguage(vscodeData);
  if (fromIde != null) {
    if (!code.contains('\n')) return null;
    return (code: code, language: fromIde.isNotEmpty ? fromIde : campGuessLanguage(code));
  }
  if (!campLooksLikeCode(code)) return null;
  return (code: code, language: campGuessLanguage(code));
}


/// Href for a word typed in the composer (autolink on space), or null:
/// `https://…` stays, `www.…` gets https://, an e-mail gets mailto: (same as the web composer).
String? campAutoLinkHref(String word) {
  final w = word.replaceFirst(RegExp(r'[.,;:!?)\]]+$'), '');
  if (w != word) return null; // trailing punctuation: leave as typed
  if (RegExp(r'^https?://[^\s<>"]+\.[^\s<>"]+$', caseSensitive: false).hasMatch(w)) return w;
  if (RegExp(r'^www\.[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+(?:/[^\s<>"]*)?$', caseSensitive: false).hasMatch(w)) return 'https://$w';
  if (RegExp(r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$').hasMatch(w)) return 'mailto:$w';
  return null;
}
