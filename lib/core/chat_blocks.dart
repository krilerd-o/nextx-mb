/// Block Kit (`blocks` of a message: Slack, integrations, Camp web rich text) → data the
/// bubble draws. Pure functions: no Flutter imports.
library;

/// Room id → name, filled when a room list loads (`#channel` chips in rich text).
final Map<String, String> chatRoomNameCache = {};

void chatRememberRooms(Iterable<Map<String, dynamic>> rooms, String Function(Map<String, dynamic> room) title) {
  for (final r in rooms) {
    final id = r['id']?.toString();
    if (id != null) chatRoomNameCache[id] = title(r);
  }
}

/// `:shortcode:` → emoji (the common Slack names).
const chatEmojiShortcodes = <String, String>{
  'thumbsup': '👍', '+1': '👍', 'thumbsdown': '👎', '-1': '👎', 'ok_hand': '👌', 'clap': '👏', 'pray': '🙏', 'wave': '👋',
  'raised_hands': '🙌', 'muscle': '💪', 'point_up': '☝️', 'v': '✌️', 'handshake': '🤝', 'eyes': '👀', 'heart': '❤️',
  'orange_heart': '🧡', 'yellow_heart': '💛', 'green_heart': '💚', 'blue_heart': '💙', 'purple_heart': '💜', 'broken_heart': '💔',
  'smile': '😄', 'grin': '😁', 'joy': '😂', 'rofl': '🤣', 'slightly_smiling_face': '🙂', 'wink': '😉', 'blush': '😊',
  'heart_eyes': '😍', 'star_struck': '🤩', 'kissing_heart': '😘', 'yum': '😋', 'thinking_face': '🤔', 'thinking': '🤔',
  'neutral_face': '😐', 'expressionless': '😑', 'smirk': '😏', 'unamused': '😒', 'roll_eyes': '🙄', 'grimacing': '😬',
  'relieved': '😌', 'pensive': '😔', 'sleepy': '😪', 'sleeping': '😴', 'mask': '😷', 'sunglasses': '😎', 'nerd_face': '🤓',
  'confused': '😕', 'worried': '😟', 'open_mouth': '😮', 'astonished': '😲', 'flushed': '😳', 'pleading_face': '🥺',
  'cry': '😢', 'sob': '😭', 'scream': '😱', 'sweat': '😓', 'weary': '😩', 'rage': '😡', 'angry': '😠', 'partying_face': '🥳',
  'tada': '🎉', 'confetti_ball': '🎊', 'fire': '🔥', 'sparkles': '✨', 'star': '⭐', 'star2': '🌟', 'zap': '⚡', 'boom': '💥',
  '100': '💯', 'white_check_mark': '✅', 'heavy_check_mark': '✔️', 'x': '❌', 'warning': '⚠️', 'question': '❓',
  'exclamation': '❗', 'no_entry_sign': '🚫', 'rocket': '🚀', 'trophy': '🏆', 'dart': '🎯', 'bulb': '💡', 'memo': '📝',
  'pushpin': '📌', 'paperclip': '📎', 'calendar': '📅', 'chart_with_upwards_trend': '📈', 'bell': '🔔', 'mega': '📣',
  'phone': '📞', 'computer': '💻', 'coffee': '☕', 'beer': '🍺', 'pizza': '🍕', 'cake': '🍰', 'gift': '🎁', 'house': '🏠',
  'car': '🚗', 'alarm_clock': '⏰', 'hourglass': '⌛', 'lock': '🔒', 'key': '🔑', 'mag': '🔍', 'see_no_evil': '🙈',
  'dog': '🐶', 'cat': '🐱', 'sunny': '☀️', 'rainbow': '🌈', 'moneybag': '💰', 'saluting_face': '🫡', 'heart_hands': '🫶',
};

// ---- Block Kit ----------------------------------------------------------------------------

/// Slack mrkdwn → the composer's markdown: *bold* → **bold**, ~strike~ → ~~strike~~, `<url|text>` → `text (url)`.
String chatMrkdwnToMarkdown(String text) {
  var s = text;
  s = s.replaceAllMapped(RegExp(r'<(https?://[^|>]+)\|([^>]+)>'), (m) => '${m[2]} (${m[1]})');
  s = s.replaceAllMapped(RegExp(r'<(https?://[^>]+)>'), (m) => m[1]!);
  s = s.replaceAllMapped(RegExp(r'<@([A-Z0-9]+)>'), (m) => '@${m[1]}');
  s = s.replaceAllMapped(RegExp(r'<!(here|channel|everyone)>'), (m) => '@${m[1]}');
  s = s.replaceAllMapped(RegExp(r'(^|[\s(])\*(\S(?:[^*\n]*\S)?)\*(?=$|[\s).,!?:])', multiLine: true), (m) => '${m[1]}**${m[2]}**');
  s = s.replaceAllMapped(RegExp(r'(^|[\s(])~(\S(?:[^~\n]*\S)?)~(?=$|[\s).,!?:])', multiLine: true), (m) => '${m[1]}~~${m[2]}~~');
  return s.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');
}

/// The parts of Block Kit the app shows: section (text + fields), context, divider, image, header,
/// buttons as links, and rich_text (see [chatRichTextParagraphs]). Unknown blocks are skipped.
List<Map<String, dynamic>> chatParseBlocks(dynamic blocks, {String? Function(String userId)? userName}) {
  if (blocks is! List) return const [];
  String text(dynamic t) {
    if (t is Map) {
      final s = '${t['text'] ?? ''}';
      return t['type'] == 'mrkdwn' ? chatMrkdwnToMarkdown(s) : s;
    }
    return t is String ? t : '';
  }

  final out = <Map<String, dynamic>>[];
  for (final b in blocks.whereType<Map>()) {
    switch (b['type']) {
      case 'header':
        out.add({'type': 'header', 'text': text(b['text'])});
      case 'section':
        final fields = b['fields'] is List ? [for (final f in b['fields'] as List) text(f)] : const <String>[];
        final acc = b['accessory'];
        out.add({
          'type': 'section',
          'text': text(b['text']),
          if (fields.isNotEmpty) 'fields': fields,
          if (acc is Map && acc['type'] == 'button' && acc['url'] != null) 'button': {'text': text(acc['text']), 'url': '${acc['url']}'},
          if (acc is Map && acc['type'] == 'image' && acc['image_url'] != null) 'image': '${acc['image_url']}',
        });
      case 'context':
        final parts = b['elements'] is List ? [for (final e in b['elements'] as List) if (e is Map && e['type'] != 'image') text(e)] : const <String>[];
        if (parts.isNotEmpty) out.add({'type': 'context', 'text': parts.join(' · ')});
      case 'divider':
        out.add({'type': 'divider'});
      case 'image':
        if (b['image_url'] != null) out.add({'type': 'image', 'url': '${b['image_url']}', 'alt': '${b['alt_text'] ?? ''}', 'title': text(b['title'])});
      case 'actions':
        final buttons = b['elements'] is List
            ? [
                for (final e in b['elements'] as List)
                  if (e is Map && e['type'] == 'button' && e['url'] != null) {'text': text(e['text']), 'url': '${e['url']}'},
              ]
            : const <Map<String, String>>[];
        if (buttons.isNotEmpty) out.add({'type': 'actions', 'buttons': buttons});
      case 'rich_text':
        final paras = chatRichTextParagraphs(b, userName: userName);
        if (paras.isNotEmpty) out.add({'type': 'rich_text', 'paragraphs': paras, 'plain': chatRichTextPlain(paras)});
    }
  }
  return out;
}

// ---- Block Kit rich_text ------------------------------------------------------------

/// One styled piece of rich text: plain text, a link, or a mention / emoji chip.
class ChatRichRun {
  const ChatRichRun(this.text, {this.bold = false, this.italic = false, this.strike = false, this.code = false, this.url, this.mention = false});
  final String text;
  final bool bold;
  final bool italic;
  final bool strike;
  final bool code;

  /// A link (tap opens it).
  final String? url;

  /// `@user`, `#channel`, `@here` — shown as a highlighted chip, left out of [chatRichTextPlain].
  final bool mention;

  @override
  bool operator ==(Object other) =>
      other is ChatRichRun &&
      other.text == text &&
      other.bold == bold &&
      other.italic == italic &&
      other.strike == strike &&
      other.code == code &&
      other.url == url &&
      other.mention == mention;

  @override
  int get hashCode => Object.hash(text, bold, italic, strike, code, url, mention);

  @override
  String toString() => 'ChatRichRun($text${bold ? ' b' : ''}${italic ? ' i' : ''}${strike ? ' s' : ''}${code ? ' c' : ''}${url != null ? ' →$url' : ''}${mention ? ' @' : ''})';
}

/// One line-level piece of a rich_text block: a paragraph, a list item, a quote or a code block.
class ChatRichParagraph {
  const ChatRichParagraph(this.kind, this.runs, {this.indent = 0, this.marker});

  /// `section` | `item` | `quote` | `pre`.
  final String kind;
  final List<ChatRichRun> runs;

  /// List nesting (0 = top level).
  final int indent;

  /// `•`, `◦`, `1.`, `a.` … for list items.
  final String? marker;

  String get text => runs.map((r) => r.text).join();
}

String _alpha(int n) {
  var s = '';
  var x = n;
  while (x > 0) {
    x--;
    s = String.fromCharCode(97 + x % 26) + s;
    x ~/= 26;
  }
  return s;
}

String _roman(int n) {
  const vals = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
  const syms = ['m', 'cm', 'd', 'cd', 'c', 'xc', 'l', 'xl', 'x', 'ix', 'v', 'iv', 'i'];
  var x = n, s = '';
  for (var i = 0; i < vals.length; i++) {
    while (x >= vals[i]) {
      s += syms[i];
      x -= vals[i];
    }
  }
  return s;
}

/// List marker like Slack: bullets • ◦ ▪ and numbers 1. a. i. by nesting level.
String chatRichListMarker(String style, int indent, int number) {
  if (style == 'ordered') {
    return switch (indent % 3) { 0 => '$number.', 1 => '${_alpha(number)}.', _ => '${_roman(number)}.' };
  }
  return const ['•', '◦', '▪'][indent % 3];
}

/// Runs of one `rich_text_section` / quote / preformatted element list.
/// [userName] resolves `user` mentions (id → name); channels use [chatRoomNameCache].
List<ChatRichRun> chatRichRuns(dynamic elements, {String? Function(String userId)? userName, bool code = false}) {
  if (elements is! List) return const [];
  final out = <ChatRichRun>[];
  for (final e in elements.whereType<Map>()) {
    final st = e['style'] is Map ? e['style'] as Map : const {};
    bool f(String k) => st[k] == true;
    switch (e['type']) {
      case 'text':
        final t = '${e['text'] ?? ''}';
        if (t.isNotEmpty) out.add(ChatRichRun(t, bold: f('bold'), italic: f('italic'), strike: f('strike'), code: code || f('code')));
      case 'link':
        final url = '${e['url'] ?? ''}';
        final t = '${e['text'] ?? ''}'.isEmpty ? url : '${e['text']}';
        if (t.isNotEmpty) out.add(ChatRichRun(t, bold: f('bold'), italic: f('italic'), strike: f('strike'), code: code || f('code'), url: url.isEmpty ? null : url));
      case 'user':
        final id = '${e['user_id'] ?? ''}';
        out.add(ChatRichRun('@${userName?.call(id) ?? id}', bold: f('bold'), mention: true));
      case 'usergroup':
        out.add(ChatRichRun('@${e['usergroup_id'] ?? ''}', mention: true));
      case 'channel':
        final id = '${e['channel_id'] ?? ''}';
        out.add(ChatRichRun('#${chatRoomNameCache[id] ?? id}', mention: true));
      case 'broadcast':
        out.add(ChatRichRun('@${e['range'] ?? 'here'}', mention: true));
      case 'emoji':
        final uni = '${e['unicode'] ?? ''}';
        String? fromHex;
        if (uni.isNotEmpty) {
          final cps = [for (final h in uni.split('-')) int.tryParse(h, radix: 16)];
          if (cps.every((c) => c != null && c <= 0x10FFFF)) fromHex = String.fromCharCodes(cps.cast<int>());
        }
        out.add(ChatRichRun(fromHex ?? chatEmojiShortcodes['${e['name']}'] ?? ':${e['name']}:'));
      case 'date':
        final t = '${e['fallback'] ?? ''}';
        if (t.isNotEmpty) out.add(ChatRichRun(t));
    }
  }
  return out;
}

/// A Block Kit `rich_text` block → paragraphs to draw (sections, lists, quotes, code).
List<ChatRichParagraph> chatRichTextParagraphs(Map<dynamic, dynamic> block, {String? Function(String userId)? userName}) {
  final els = block['elements'];
  if (els is! List) return const [];
  final out = <ChatRichParagraph>[];
  for (final e in els.whereType<Map>()) {
    switch (e['type']) {
      case 'rich_text_section':
        final runs = chatRichRuns(e['elements'], userName: userName);
        if (runs.isNotEmpty) out.add(ChatRichParagraph('section', runs));
      case 'rich_text_quote':
        final runs = chatRichRuns(e['elements'], userName: userName);
        if (runs.isNotEmpty) out.add(ChatRichParagraph('quote', runs));
      case 'rich_text_preformatted':
        final runs = chatRichRuns(e['elements'], userName: userName, code: true);
        if (runs.isNotEmpty) out.add(ChatRichParagraph('pre', runs));
      case 'rich_text_list':
        final indent = int.tryParse('${e['indent'] ?? 0}') ?? 0;
        final offset = int.tryParse('${e['offset'] ?? 0}') ?? 0;
        final style = '${e['style'] ?? 'bullet'}';
        final items = e['elements'] is List ? (e['elements'] as List).whereType<Map>().toList() : const <Map>[];
        for (var i = 0; i < items.length; i++) {
          final runs = chatRichRuns(items[i]['elements'], userName: userName);
          out.add(ChatRichParagraph('item', runs, indent: indent, marker: chatRichListMarker(style, indent, offset + i + 1)));
        }
    }
  }
  return out;
}

/// The words of rich text without mentions (for comparing with the message body).
String chatRichTextPlain(List<ChatRichParagraph> paras) =>
    paras.map((p) => p.runs.where((r) => !r.mention).map((r) => r.text).join()).join('\n');

// Both sides go through the same rules: a link keeps its label (or its URL when bare),
// a Slack date keeps its fallback text, mentions/emoji/markup are dropped.
String _dupKey(String s) => s
    .replaceAllMapped(RegExp(r'<!date\^[^|>]*\|([^>]*)>'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\((https?://[^)\s]+)\)'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'<(https?://[^|>]+)>'), (m) => m[1]!)
    .replaceAll(RegExp(r'<[@#!][^>]*>'), ' ')
    .replaceAll(RegExp(r'@\[\d+:[^\]]*\]'), ' ')
    .replaceAll(RegExp(r':[a-z0-9_+-]{1,40}:'), ' ')
    .replaceAllMapped(RegExp(r'<(https?://[^|>]+)\|([^>]+)>'), (m) => m[2]!)
    .replaceAll(RegExp(r'<[^>]+>'), ' ')
    .replaceAll(RegExp(r'&[a-z]+;'), ' ')
    .replaceAll(RegExp(r'@\S+'), ' ')
    .replaceAll(RegExp(r'#\S+'), ' ')
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// Which blocks to show next to a message body (same rule as the web's CampMessageBody).
/// - No body: show every block.
/// - Web/app/API messages (no raw_slack): the web composer also sends blocks made from the body
///   (paragraphs as `section`, lists as `rich_text`), so the body wins and the blocks are hidden —
///   otherwise the text shows twice.
/// - Slack imports (raw_slack): keep their blocks; [dup] says the body only repeats them.
({List<Map<String, dynamic>> blocks, bool dup}) chatBlocksBesideBody({
  required String body,
  required List<Map<String, dynamic>> parsed,
  required bool fromSlack,
  required bool edited,
}) {
  if (body.trim().isEmpty) return (blocks: parsed, dup: false);
  if (!fromSlack) return (blocks: const <Map<String, dynamic>>[], dup: false);
  final dup = chatBodyDuplicatesRichText(body, parsed);
  // Edited after the blocks were set: the body is the current text, the rich_text is stale.
  final blocks = edited && !dup ? [for (final b in parsed) if (b['type'] != 'rich_text') b] : parsed;
  return (blocks: blocks, dup: dup);
}

/// The message body only repeats its rich_text blocks (Slack sends both) → show the blocks only.
bool chatBodyDuplicatesRichText(String? body, List<Map<String, dynamic>> blocks) {
  final rich = [for (final b in blocks) if (b['type'] == 'rich_text') '${b['plain'] ?? ''}'];
  if (rich.isEmpty) return false;
  final a = _dupKey(body ?? '');
  final r = _dupKey(rich.join('\n'));
  return a == r;
}
