import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:markdown/markdown.dart' as md;

/// Web Canvas pages are TipTap HTML. The app reads them as Markdown (NxMarkdown) and
/// edits simple pages as Markdown, converting back to the same HTML shape the web editor uses.

/// Blocks only the web editor can change (the app keeps them read-only).
const _webOnlyAttrs = [
  'data-canvas-columns',
  'data-canvas-toggle',
  'data-canvas-embed',
  'data-canvas-gallery',
  'data-canvas-work',
  'data-canvas-board',
  'data-canvas-button',
  'data-canvas-date',
  'data-canvas-callout',
];

/// True when the page has only text blocks the app can edit without losing anything.
bool canvasEditableInApp(String html) {
  final h = html.toLowerCase();
  if (_webOnlyAttrs.any(h.contains)) return false;
  if (h.contains('<table') || h.contains('<img') || h.contains('<video') || h.contains('data-type="mention"') || h.contains('data-module=')) {
    return false;
  }
  return true;
}

String _esc(String s) => s.replaceAllMapped(RegExp(r'([*_`\[\]])'), (m) => '\\${m[1]}');

String _inline(dom.Node node) {
  final b = StringBuffer();
  for (final n in node.nodes) {
    if (n is dom.Text) {
      b.write(_esc(n.text));
      continue;
    }
    if (n is! dom.Element) continue;
    final tag = n.localName ?? '';
    final inner = _inline(n);
    switch (tag) {
      case 'strong':
      case 'b':
        b.write(inner.trim().isEmpty ? inner : '**$inner**');
      case 'em':
      case 'i':
        b.write(inner.trim().isEmpty ? inner : '_${inner}_');
      case 's':
      case 'del':
        b.write('~~$inner~~');
      case 'code':
        b.write('`${n.text}`');
      case 'a':
        final href = n.attributes['href'] ?? '';
        b.write('[${inner.isEmpty ? href : inner}]($href)');
      case 'br':
        b.write('  \n');
      case 'img':
        b.write('![](${n.attributes['src'] ?? ''})');
      default:
        if (n.attributes.containsKey('data-canvas-date')) {
          b.write('${n.attributes['data-kind'] == 'due' ? '⏰' : '📅'} ${n.attributes['data-canvas-date']}');
        } else {
          b.write(inner);
        }
    }
  }
  return b.toString();
}

String _list(dom.Element list, int depth) {
  final task = list.attributes['data-type'] == 'taskList';
  final ordered = list.localName == 'ol';
  final pad = '  ' * depth;
  final out = <String>[];
  var i = 1;
  for (final li in list.children) {
    final mark = task
        ? '- [${li.attributes['data-checked'] == 'true' ? 'x' : ' '}] '
        : ordered
        ? '${i++}. '
        : '- ';
    final first = <String>[];
    final nested = <String>[];
    void walk(dom.Element el) {
      for (final c in el.children) {
        final t = c.localName;
        if (t == 'ul' || t == 'ol') {
          nested.add(_list(c, depth + 1));
        } else if (t == 'label') {
          continue;
        } else if (t == 'div') {
          walk(c);
        } else {
          first.add(_inline(c).trim());
        }
      }
    }

    walk(li);
    out.add('$pad$mark${first.where((x) => x.isNotEmpty).join(' ')}');
    out.addAll(nested);
  }
  return out.join('\n');
}

String _blocks(dom.Element parent) {
  final out = <String>[];
  for (final n in parent.children) {
    final tag = n.localName ?? '';
    final a = n.attributes;
    if (RegExp(r'^h[1-6]$').hasMatch(tag)) {
      out.add('${'#' * int.parse(tag.substring(1))} ${_inline(n).trim()}');
    } else if (tag == 'p') {
      out.add(_inline(n));
    } else if (tag == 'hr') {
      out.add('---');
    } else if (tag == 'pre') {
      final code = n.querySelector('code');
      final lang = RegExp(r'language-([\w-]+)').firstMatch(code?.className ?? '')?.group(1) ?? '';
      out.add('```$lang\n${(code ?? n).text.replaceFirst(RegExp(r'\n$'), '')}\n```');
    } else if (tag == 'blockquote') {
      out.add(_blocks(n).split('\n').map((l) => '> $l').join('\n'));
    } else if (tag == 'ul' || tag == 'ol') {
      out.add(_list(n, 0));
    } else if (tag == 'table') {
      final rows = n.querySelectorAll('tr').map((tr) => tr.children.map((c) => _inline(c).trim().replaceAll('|', r'\|')).toList()).toList();
      if (rows.isNotEmpty) {
        final w = rows.map((r) => r.length).reduce((x, y) => x > y ? x : y);
        String fill(List<String> r) => '| ${[...r, ...List.filled(w - r.length, '')].join(' | ')} |';
        out.add([fill(rows.first), '| ${List.filled(w, '---').join(' | ')} |', ...rows.skip(1).map(fill)].join('\n'));
      }
    } else if (a.containsKey('data-canvas-callout')) {
      final lines = _blocks(n).split('\n');
      out.add([for (var i = 0; i < lines.length; i++) '> ${i == 0 ? '${a['data-emoji'] ?? '💡'} ' : ''}${lines[i]}'].join('\n'));
    } else if (a.containsKey('data-canvas-toggle')) {
      final kids = n.children.toList();
      if (kids.isNotEmpty) out.add('**▸ ${_inline(kids.first).trim().replaceAll('**', '')}**');
      final rest = dom.Element.tag('div')..nodes.addAll(kids.skip(1).map((e) => e.clone(true)));
      final body = _blocks(rest);
      if (body.isNotEmpty) out.add(body);
    } else if (a.containsKey('data-canvas-columns')) {
      for (final col in n.children) {
        out.add(_blocks(col));
      }
    } else if (a.containsKey('data-canvas-gallery')) {
      out.add(n.querySelectorAll('img').map((i) => '![](${i.attributes['src'] ?? ''})').join(' '));
    } else if (a.containsKey('data-canvas-work')) {
      final key = a['data-canvas-work'] ?? '';
      out.add('✅ [$key](/workspace/$key)');
    } else if (a.containsKey('data-canvas-board')) {
      out.add('📋 [${a['data-board-name'] ?? 'Board'}](/workspace?board=${a['data-board-id'] ?? ''})');
    } else if (a.containsKey('data-canvas-embed')) {
      final src = a['data-src'] ?? '';
      final t = (a['data-title'] ?? '').trim();
      out.add('▶ [${t.isEmpty ? src : t}]($src)');
    } else if (a.containsKey('data-canvas-button')) {
      final link = n.querySelector('a');
      if (link != null) out.add('👉 **[${link.text}](${link.attributes['href'] ?? ''})**');
    } else if (tag == 'img') {
      out.add('![](${a['src'] ?? ''})');
    } else if (tag == 'div') {
      out.add(_blocks(n));
    } else {
      out.add(_inline(n));
    }
  }
  return out.where((x) => x.trim().isNotEmpty).join('\n\n');
}

/// Canvas HTML → Markdown for reading in the app.
String canvasHtmlToMarkdown(String html) {
  final doc = html_parser.parseFragment('<div>${html.trim()}</div>');
  final root = doc.children.isEmpty ? dom.Element.tag('div') : doc.children.first;
  return _blocks(root).replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// Markdown typed in the app → HTML in the web editor's shape (task lists as TipTap taskList / taskItem).
String canvasMarkdownToHtml(String markdown) {
  final raw = md.markdownToHtml(markdown, extensionSet: md.ExtensionSet.gitHubFlavored);
  final frag = html_parser.parseFragment('<div>$raw</div>');
  final root = frag.children.first;
  // list items hold paragraphs in the web editor
  for (final li in root.querySelectorAll('li')) {
    final checkbox = li.querySelector('input[type="checkbox"]');
    if (checkbox != null) {
      final checked = checkbox.attributes.containsKey('checked');
      checkbox.remove();
      li.attributes
        ..remove('class')
        ..['data-type'] = 'taskItem'
        ..['data-checked'] = checked ? 'true' : 'false';
      final list = li.parent;
      if (list != null) {
        list.attributes
          ..remove('class')
          ..['data-type'] = 'taskList';
      }
    }
    final hasBlock = li.children.any((c) => ['p', 'ul', 'ol', 'pre', 'blockquote'].contains(c.localName));
    if (!hasBlock) {
      final p = dom.Element.tag('p');
      for (final n in li.nodes.toList()) {
        p.append(n);
      }
      li.append(p);
    } else {
      // leading inline text before a nested list → its own paragraph
      final lead = li.nodes.takeWhile((n) => n is dom.Text || (n is dom.Element && !['p', 'ul', 'ol', 'pre', 'blockquote'].contains(n.localName))).toList();
      if (lead.any((n) => n.text?.trim().isNotEmpty ?? false)) {
        final p = dom.Element.tag('p');
        for (final n in lead) {
          p.append(n);
        }
        li.insertBefore(p, li.nodes.isEmpty ? null : li.nodes.first);
      }
    }
    // trim whitespace text inside the paragraph
    final p = li.querySelector('p');
    if (p != null && p.nodes.isNotEmpty && p.nodes.first is dom.Text) {
      final t = p.nodes.first as dom.Text;
      t.text = t.text.replaceFirst(RegExp(r'^\s+'), '');
    }
  }
  return root.innerHtml.replaceAll(RegExp(r'>\s*\n\s*<'), '><').trim();
}
