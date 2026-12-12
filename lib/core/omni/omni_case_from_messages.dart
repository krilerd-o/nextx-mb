/// Omni Chat — open a case from chat messages staff selected (the web's socialCaseFromMessages).
/// Range selection, the case title, the full transcript for "รายละเอียดเปิดเคส" (who, role, when, text,
/// attachment links, link back to the chat) and message → cases chips. Pure helpers.
library;

import 'omni.dart';
import 'omni_case.dart';

const kOmniMaxSelectedMessages = 100;

const _thMonths = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
const _platformLabel = {'line': 'LINE', 'facebook': 'Facebook Messenger', 'instagram': 'Instagram', 'telegram': 'Telegram', 'whatsapp': 'WhatsApp', 'tiktok': 'TikTok', 'webchat': 'Web chat'};
const _typeLabel = {'image': 'รูปภาพ', 'video': 'วิดีโอ', 'audio': 'ข้อความเสียง', 'file': 'ไฟล์', 'sticker': 'สติกเกอร์', 'location': 'ตำแหน่ง'};

String omniEscapeHtml(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// A real chat line (not an internal note, not a local echo still sending).
bool omniSelectableMessage(OmniMessage m) => m.id.isNotEmpty && !m.isNote && m.localState == null && int.tryParse(m.id) != null;

/// Message text without HTML / media placeholders.
String omniMessagePlain(OmniMessage m) => m.text
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&nbsp;', ' ')
    .trim();

/// Toggle [id]; with [range] select every selectable message between [anchorId] and [id] (chat order).
List<String> omniToggleSelection(List<OmniMessage> messages, List<String> selected, String id, {String? anchorId, bool range = false}) {
  final order = [for (final m in messages) if (omniSelectableMessage(m)) m.id];
  final cur = {...selected};
  if (range && anchorId != null && order.contains(anchorId) && order.contains(id)) {
    var a = order.indexOf(anchorId), b = order.indexOf(id);
    if (a > b) (a, b) = (b, a);
    for (var i = a; i <= b; i++) {
      cur.add(order[i]);
    }
  } else if (!cur.remove(id)) {
    cur.add(id);
  }
  return [for (final x in order) if (cur.contains(x)) x].take(kOmniMaxSelectedMessages).toList();
}

/// Selected ids → messages in chat order.
List<OmniMessage> omniPickSelected(List<OmniMessage> messages, Iterable<String> ids) {
  final set = ids.toSet();
  return [for (final m in messages) if (omniSelectableMessage(m) && set.contains(m.id)) m];
}

({String name, String role, bool staff}) omniMessageSender(OmniMessage m, OmniConversation c) =>
    m.outgoing ? (name: m.senderName ?? 'เจ้าหน้าที่', role: 'เจ้าหน้าที่', staff: true) : (name: m.senderName ?? c.name, role: 'ลูกค้า', staff: false);

/// "10 ธ.ค. 2569 09:04" (Bangkok wall time, Buddhist year) — the same text as the web transcript.
String omniMessageTime(OmniMessage m) {
  final d = m.at;
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.day} ${_thMonths[d.month - 1]} ${d.year + 543} ${two(d.hour)}:${two(d.minute)}';
}

/// Case title: the customer's first words in the selection.
String omniCaseTitleFromMessages(List<OmniMessage> list) {
  OmniMessage? first;
  for (final m in list) {
    if (!m.outgoing && omniMessagePlain(m).isNotEmpty) {
      first = m;
      break;
    }
  }
  first ??= list.where((m) => omniMessagePlain(m).isNotEmpty).firstOrNull;
  final t = first == null ? '' : omniMessagePlain(first).replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty) return 'เคสจากแชท';
  return t.length > 80 ? '${t.substring(0, 79).trimRight()}…' : t;
}

String? _absUrl(String? path, String origin) {
  if (path == null || path.isEmpty || path.startsWith('data:') || path.startsWith('blob:')) return null;
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(path)) return path;
  final o = origin.endsWith('/') ? origin.substring(0, origin.length - 1) : origin;
  final p = path.startsWith('/') ? path : '/$path';
  return o.isEmpty ? p : '$o${p.split('/').map((s) => s.isEmpty ? s : Uri.encodeComponent(Uri.decodeComponent(s))).join('/')}';
}

/// HTML for the case's opening description: a header (channel, customer, count, time span) then
/// every selected message with sender, role, time, text and attachment links.
String omniCaseTranscriptHtml(List<OmniMessage> list, OmniConversation c, {String origin = '', String chatLink = ''}) {
  if (list.isEmpty) return '';
  final first = omniMessageTime(list.first), last = omniMessageTime(list.last);
  final channel = _platformLabel[c.platformId] ?? c.platformId;
  final span = first.isEmpty ? '' : ' · ${omniEscapeHtml(first == last ? first : '$first – $last')}';
  final head = '<p><strong>ข้อความจากแชท ${omniEscapeHtml(channel)}</strong> · ${omniEscapeHtml(c.name)} · ${list.length} ข้อความ$span</p>';
  final rows = <String>[];
  for (final m in list) {
    final s = omniMessageSender(m, c);
    final parts = ['<strong>${omniEscapeHtml(s.name)}</strong> <em>(${s.role})</em> · ${omniEscapeHtml(omniMessageTime(m))}'];
    final reply = m.replyTo?['preview'];
    if (reply != null && '$reply'.trim().isNotEmpty) {
      final r = '$reply';
      parts.add('↪ ${omniEscapeHtml(r.length > 120 ? r.substring(0, 120) : r)}');
    }
    final text = omniMessagePlain(m);
    if (text.isNotEmpty) parts.add(omniEscapeHtml(text).replaceAll('\n', '<br>'));
    final atts = m.attachments;
    if (atts.isEmpty && m.type != 'text') {
      final loc = m.location;
      if (loc != null) {
        parts.add('<a href="https://maps.google.com/?q=${loc.lat},${loc.lng}" target="_blank" rel="noopener noreferrer">📍 ${omniEscapeHtml(loc.title ?? 'ตำแหน่ง')}</a>');
      } else {
        parts.add('[${_typeLabel[m.type] ?? m.type}]');
      }
    }
    for (final a in atts.take(10)) {
      final url = _absUrl(a.path, origin);
      parts.add(url == null ? omniEscapeHtml('📎 ${a.name}') : '<a href="${omniEscapeHtml(url)}" target="_blank" rel="noopener noreferrer">${omniEscapeHtml('📎 ${a.name}')}</a>');
    }
    rows.add('<li><p>${parts.join('<br>')}</p></li>');
  }
  final link = chatLink.isEmpty ? '' : '<p><a href="${omniEscapeHtml(chatLink)}" target="_blank" rel="noopener noreferrer">เปิดแชทต้นทาง</a></p>';
  return '$head<ul>${rows.join()}</ul>$link';
}

/// Prefill fields (not AI) for the case form opened from a selection.
Map<String, OmniSuggestField> omniSelectionCaseFields(List<OmniMessage> list, OmniConversation c, {String origin = '', String chatLink = ''}) => {
      'case_name': (value: omniCaseTitleFromMessages(list), label: null, confidence: 'high', fromContext: true),
      'case_description_open': (value: omniCaseTranscriptHtml(list, c, origin: origin, chatLink: chatLink), label: null, confidence: 'high', fromContext: true),
    };

/// One case opened from this chat (`GET /social/conversations/:id/cases`).
class OmniLinkedCase {
  OmniLinkedCase(this.raw);
  final Map<String, dynamic> raw;
  String get id => '${raw['id'] ?? ''}';
  String get caseNo => '${raw['case_no'] ?? ''}'.trim().isEmpty ? '#$id' : '${raw['case_no']}';
  String? get name => raw['case_name']?.toString();
  String? get status => raw['case_status']?.toString();
  List<String> get messageIds => [for (final x in (raw['message_ids'] is List ? raw['message_ids'] as List : const [])) '$x'];
}

/// message id → the cases opened from it (chips under the bubble).
Map<String, List<OmniLinkedCase>> omniCasesByMessage(List<OmniLinkedCase> cases) {
  final out = <String, List<OmniLinkedCase>>{};
  for (final c in cases) {
    for (final id in c.messageIds) {
      (out[id] ??= []).add(c);
    }
  }
  return out;
}
