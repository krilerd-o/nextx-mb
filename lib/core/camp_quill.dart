// Camp editor document (lib/core/camp_doc.dart, the web's ProseMirror JSON) ↔ Quill Delta ops,
// so the app's rich composer (flutter_quill) reads and writes the same mrkdwn as the web:
//   mrkdwn → campMrkdwnToDoc → campDocToDelta → editor → campDeltaToDoc → campDocToMrkdwn.
//
// Quill keeps formatting per character (bold/italic/strike/code/link) and per line
// (list: bullet|ordered + indent, blockquote, code-block: language|true). Mentions,
// @here/@channel and #channel are inline embeds (see campEmbed* keys below).
// An ordered list that does not start at 1 ("3. …") stays literal text so its numbers
// survive (Quill numbers every list from 1).

import 'dart:convert';

import 'camp_doc.dart';

const campEmbedMention = 'camp-mention';
const campEmbedBroadcast = 'camp-broadcast';
const campEmbedChannel = 'camp-channel';

typedef DeltaOp = Map<String, dynamic>;

Map<String, dynamic> _attrsOfMarks(List? marks) {
  final a = <String, dynamic>{};
  for (final m in marks ?? const []) {
    switch ((m as Map)['type']) {
      case 'bold':
        a['bold'] = true;
      case 'italic':
        a['italic'] = true;
      case 'strike':
        a['strike'] = true;
      case 'code':
        a['code'] = true;
      case 'link':
        a['link'] = '${(m['attrs'] as Map?)?['href'] ?? ''}';
    }
  }
  return a;
}

/// Editor document → Delta ops (always ends with a newline).
List<DeltaOp> campDocToDelta(Map doc) {
  final ops = <DeltaOp>[];
  void put(Object insert, [Map<String, dynamic>? attrs]) {
    ops.add({'insert': insert, if (attrs != null && attrs.isNotEmpty) 'attributes': attrs});
  }

  void nl(Map<String, dynamic> block) => put('\n', block.isEmpty ? null : Map.of(block));

  void inline(List content, Map<String, dynamic> block) {
    for (final raw in content) {
      final n = raw as Map;
      final a = n['attrs'] as Map?;
      switch (n['type']) {
        case 'text':
          final t = '${n['text'] ?? ''}';
          // a text node never holds a newline in a paragraph; code blocks are handled apart
          if (t.isNotEmpty) put(t, _attrsOfMarks(n['marks'] as List?));
        case 'hardBreak':
          nl(block);
        case 'campMention':
          put({campEmbedMention: jsonEncode({'id': '${a?['id'] ?? ''}', 'name': '${a?['name'] ?? ''}'})});
        case 'campBroadcast':
          put({campEmbedBroadcast: '${a?['kind'] ?? 'here'}'});
        case 'campChannel':
          put({campEmbedChannel: '${a?['name'] ?? ''}'});
      }
    }
  }

  void para(Map p, Map<String, dynamic> block) {
    inline((p['content'] as List?) ?? const [], block);
    nl(block);
  }

  void list(Map l, int depth) {
    final ordered = l['type'] == 'orderedList';
    final start = int.tryParse('${(l['attrs'] as Map?)?['start'] ?? 1}') ?? 1;
    final literal = ordered && start != 1;
    var n = start;
    for (final li in (l['content'] as List?) ?? const []) {
      final parts = ((li as Map)['content'] as List?) ?? const [];
      var first = true;
      for (final p in parts) {
        final pm = p as Map;
        if (pm['type'] == 'bulletList' || pm['type'] == 'orderedList') {
          list(pm, depth + 1);
          continue;
        }
        if (literal) {
          if (first) put('${'  ' * depth}$n. ');
          para(pm, const {});
        } else {
          para(pm, {'list': ordered ? 'ordered' : 'bullet', if (depth > 0) 'indent': depth});
        }
        first = false;
      }
      if (first) {
        // empty item
        if (literal) {
          put('${'  ' * depth}$n.');
          nl(const {});
        } else {
          nl({'list': ordered ? 'ordered' : 'bullet', if (depth > 0) 'indent': depth});
        }
      }
      n += 1;
    }
  }

  void block(Map b) {
    switch (b['type']) {
      case 'paragraph':
        para(b, const {});
      case 'blockquote':
        for (final p in (b['content'] as List?) ?? const []) {
          final pm = p as Map;
          if (pm['type'] == 'paragraph') {
            para(pm, const {'blockquote': true});
          } else {
            block(pm);
          }
        }
      case 'codeBlock':
        final code = ((b['content'] as List?) ?? const []).map((k) => '${(k as Map)['text'] ?? ''}').join();
        final lang = campCodeLangAttr((b['attrs'] as Map?)?['language']);
        final attrs = <String, dynamic>{'code-block': lang.isEmpty ? true : lang};
        for (final line in code.split('\n')) {
          if (line.isNotEmpty) put(line);
          nl(attrs);
        }
      case 'bulletList':
      case 'orderedList':
        list(b, 0);
      default:
        for (final k in (b['content'] as List?) ?? const []) {
          block(k as Map);
        }
    }
  }

  for (final b in (doc['content'] as List?) ?? const []) {
    block(b as Map);
  }
  if (ops.isEmpty) put('\n');
  return ops;
}

/// Delta ops → editor document (what campDocToMrkdwn stores).
Map<String, dynamic> campDeltaToDoc(List ops) {
  // split into lines: inline nodes + the line's block attributes
  final lines = <({List<Map<String, dynamic>> nodes, Map attrs})>[];
  var cur = <Map<String, dynamic>>[];
  for (final raw in ops) {
    final op = raw as Map;
    final ins = op['insert'];
    final attrs = (op['attributes'] as Map?) ?? const {};
    if (ins is String) {
      final parts = ins.split('\n');
      for (var i = 0; i < parts.length; i++) {
        final t = parts[i];
        if (t.isNotEmpty) {
          final marks = <Map<String, dynamic>>[
            if (attrs['link'] != null) {'type': 'link', 'attrs': {'href': '${attrs['link']}'}},
            if (attrs['bold'] == true) {'type': 'bold'},
            if (attrs['italic'] == true) {'type': 'italic'},
            if (attrs['strike'] == true) {'type': 'strike'},
            if (attrs['code'] == true) {'type': 'code'},
          ];
          cur.add({'type': 'text', 'text': t, if (marks.isNotEmpty) 'marks': marks});
        }
        if (i < parts.length - 1) {
          lines.add((nodes: cur, attrs: attrs));
          cur = [];
        }
      }
    } else if (ins is Map) {
      if (ins.containsKey(campEmbedMention)) {
        Map j;
        try {
          j = jsonDecode('${ins[campEmbedMention]}') as Map;
        } catch (_) {
          j = const {};
        }
        cur.add({'type': 'campMention', 'attrs': {'id': '${j['id'] ?? ''}', 'name': '${j['name'] ?? ''}'}});
      } else if (ins.containsKey(campEmbedBroadcast)) {
        cur.add({'type': 'campBroadcast', 'attrs': {'kind': '${ins[campEmbedBroadcast]}'}});
      } else if (ins.containsKey(campEmbedChannel)) {
        cur.add({'type': 'campChannel', 'attrs': {'name': '${ins[campEmbedChannel]}'}});
      }
    }
  }
  if (cur.isNotEmpty) lines.add((nodes: cur, attrs: const {}));

  final content = <Map<String, dynamic>>[];
  Map<String, dynamic> para(List<Map<String, dynamic>> nodes) => {'type': 'paragraph', if (nodes.isNotEmpty) 'content': nodes};
  String plain(List<Map<String, dynamic>> nodes) => nodes.map((n) => n['type'] == 'text' ? n['text'] : '').join();

  var i = 0;
  while (i < lines.length) {
    final l = lines[i];
    final cb = l.attrs['code-block'];
    if (cb != null) {
      final buf = <String>[];
      while (i < lines.length && lines[i].attrs['code-block'] == cb) {
        buf.add(plain(lines[i].nodes));
        i += 1;
      }
      final code = buf.join('\n');
      final lang = cb is String ? campCodeLangAttr(cb) : '';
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
    if (l.attrs['blockquote'] == true) {
      final ps = <Map<String, dynamic>>[];
      while (i < lines.length && lines[i].attrs['blockquote'] == true) {
        ps.add(para(lines[i].nodes));
        i += 1;
      }
      content.add({'type': 'blockquote', 'content': ps});
      continue;
    }
    if (l.attrs['list'] != null) {
      final items = <({int depth, bool ordered, List<Map<String, dynamic>> nodes})>[];
      while (i < lines.length && lines[i].attrs['list'] != null) {
        final a = lines[i].attrs;
        items.add((depth: int.tryParse('${a['indent'] ?? 0}') ?? 0, ordered: a['list'] == 'ordered', nodes: lines[i].nodes));
        i += 1;
      }
      content.addAll(_lists(items, para));
      continue;
    }
    content.add(para(l.nodes));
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

List<Map<String, dynamic>> _lists(
  List<({int depth, bool ordered, List<Map<String, dynamic>> nodes})> items,
  Map<String, dynamic> Function(List<Map<String, dynamic>>) para,
) {
  final root = <Map<String, dynamic>>[];
  final stack = <({int depth, Map<String, dynamic> list})>[];
  for (final it in items) {
    while (stack.isNotEmpty && stack.last.depth > it.depth) {
      stack.removeLast();
    }
    var top = stack.isEmpty ? null : stack.last;
    final type = it.ordered ? 'orderedList' : 'bulletList';
    if (top == null || top.depth < it.depth) {
      final list = <String, dynamic>{'type': type, 'content': <Map<String, dynamic>>[]};
      final items0 = top?.list['content'] as List?;
      if (items0 != null && items0.isNotEmpty) {
        ((items0.last as Map)['content'] as List).add(list);
      } else {
        root.add(list);
      }
      stack.add((depth: it.depth, list: list));
      top = stack.last;
    } else if (top.list['type'] != type) {
      final list = <String, dynamic>{'type': type, 'content': <Map<String, dynamic>>[]};
      stack.removeLast();
      final parent = stack.isEmpty ? null : stack.last;
      final pItems = parent?.list['content'] as List?;
      if (pItems != null && pItems.isNotEmpty) {
        ((pItems.last as Map)['content'] as List).add(list);
      } else {
        root.add(list);
      }
      stack.add((depth: it.depth, list: list));
      top = stack.last;
    }
    (top.list['content'] as List).add({
      'type': 'listItem',
      'content': [para(it.nodes)],
    });
  }
  return root;
}

/// mrkdwn → Delta ops for the editor.
List<DeltaOp> campMrkdwnToDelta(String? text) => campDocToDelta(campMrkdwnToDoc(text));

/// Delta ops from the editor → stored mrkdwn.
String campDeltaToMrkdwn(List ops) => campDocToMrkdwn(campDeltaToDoc(ops));
