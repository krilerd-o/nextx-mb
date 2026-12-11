import 'chat_format.dart' show chatPlainText;

/// Camp › "สร้างงานจากข้อความ" — task title / description from a chat message.
/// Same output as the web (`features/camp/taskFromMessage.js`), so a task
/// looks the same whichever app created it.

const _maxTitle = 120;

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

/// Message body → plain text (HTML, `@[id:name]` and `<@id|name>` mentions removed).
String taskMessageText(String? body) {
  // `<@id|name>` first: it looks like an HTML tag to the plain-text pass.
  final raw = (body ?? '').replaceAllMapped(RegExp(r'<@(\d+)\|([^>]+)>'), (m) => '@${m[2]}').replaceAllMapped(RegExp(r'<@(\d+)>'), (m) => '@${m[1]}');
  final s = chatPlainText(raw).replaceAll('&#39;', "'");
  return s.replaceAll('\r\n', '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

String? _attName(dynamic a) {
  if (a is! Map) return null;
  for (final k in const ['file_name', 'original_name', 'name', 'filename']) {
    final v = a[k]?.toString().trim() ?? '';
    if (v.isNotEmpty) return v;
  }
  return null;
}

List<dynamic> _atts(Map<String, dynamic> msg) => msg['attachments'] is List ? msg['attachments'] as List : const [];

/// First line with content (markdown prefixes removed), ≤ 120 chars; a file
/// name when the message is only an attachment.
String taskTitleFromMessage(Map<String, dynamic> msg, {String fallback = 'งานจากแชท'}) {
  final lines = taskMessageText(msg['body']?.toString()).split('\n').map((l) => l
      .replaceFirst(RegExp(r'^\s*(?:[#>*\-•]+|\d+[.)])\s*'), '')
      .replaceAll(RegExp(r'[*_~`]+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim());
  final line = lines.firstWhere((l) => l.isNotEmpty, orElse: () => '');
  final att = _atts(msg).map(_attName).whereType<String>().firstOrNull;
  final t = line.isNotEmpty ? line : (att != null ? 'ไฟล์ $att' : fallback);
  return t.length > _maxTitle ? '${t.substring(0, _maxTitle - 1).trimRight()}…' : t;
}

/// Task description (HTML, as the board editor stores it): the full message,
/// attachments, and where it came from (room · sender · time — link back).
String taskDescriptionFromMessage({
  required Map<String, dynamic> msg,
  String sender = '',
  String roomName = '',
  String link = '',
  bool isThai = true,
  String atText = '',
}) {
  final text = taskMessageText(msg['body']?.toString());
  final paras = text.isEmpty
      ? ''
      : text.split(RegExp(r'\n{2,}')).map((p) => '<p>${_esc(p).replaceAll('\n', '<br>')}</p>').join();
  final files = <(String, String)>[
    for (final a in _atts(msg))
      if (_attName(a) case final n?) (n, (a as Map)['url']?.toString() ?? a['file_url']?.toString() ?? ''),
  ];
  final fileHtml = files.isEmpty
      ? ''
      : '<p><strong>${isThai ? 'ไฟล์แนบ' : 'Attachments'}</strong></p><ul>${files.map((f) => '<li>${RegExp(r'^https?://').hasMatch(f.$2) ? '<a href="${_esc(f.$2)}">${_esc(f.$1)}</a>' : _esc(f.$1)}</li>').join()}</ul>';
  final from = [roomName.isNotEmpty ? '#$roomName' : '', sender, atText].where((s) => s.isNotEmpty).map(_esc).join(' · ');
  final src = '<p>${isThai ? 'จากแชท' : 'From chat'}${from.isNotEmpty ? ': $from' : ''}'
      '${link.isNotEmpty ? ' — <a href="${_esc(link)}">${isThai ? 'เปิดข้อความ' : 'Open message'}</a>' : ''}</p>';
  return '${paras.isNotEmpty ? '<blockquote>$paras</blockquote>' : ''}$fileHtml$src';
}

/// Thread reply: one task link, shown as a task card in chat.
String taskCreatedReply({String url = '', String key = '', String title = '', bool isThai = true}) {
  final head = isThai ? '📝 สร้างงานจากข้อความนี้แล้ว' : '📝 Created a task from this message';
  return url.isNotEmpty ? '$head\n$url' : '$head: $key $title'.trim();
}

/// Default board: the room's linked board, then the last one used, then the first.
String? taskDefaultBoardId(List<Map<String, dynamic>> boards, {String? linkedBoardId, String? lastUsedId}) {
  bool has(String? id) => id != null && id.isNotEmpty && boards.any((b) => '${b['id']}' == id);
  if (has(linkedBoardId)) return linkedBoardId;
  if (has(lastUsedId)) return lastUsedId;
  return boards.isEmpty ? null : '${boards.first['id']}';
}
