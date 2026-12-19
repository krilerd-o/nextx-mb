/// Omni Chat ↔ CRM (NEXTX #108): AI case suggestions, cases of the linked Account, member
/// profiles (nickname / picture / note / tags / CRM links) and LINE @mentions. Pure helpers.
library;

import 'omni.dart';

String? _s(dynamic v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty || s == 'null') ? null : s;
}

List<Map<String, dynamic>> _maps(dynamic v) => [for (final x in (v is List ? v : const [])) if (x is Map) Map<String, dynamic>.from(x)];

// ---------------------------------------------------------------- AI case suggestions

/// Reading window for `POST /api/ai/social-case-suggestions` (`range`).
const kOmniSuggestRanges = [('last_day', 'วันล่าสุด'), ('3d', '3 วัน'), ('7d', '7 วัน'), ('30d', '30 วัน'), ('all', 'ทั้งหมด'), ('custom', 'กำหนดเอง')];

/// What the AI reads (the web's scope options).
class OmniSuggestScope {
  const OmniSuggestScope({this.range = '3d', this.since, this.until, this.includeNotes = true, this.skipOpened = true, this.extra = ''});
  final String range;
  final DateTime? since;
  final DateTime? until;
  final bool includeNotes;
  final bool skipOpened;
  final String extra;

  OmniSuggestScope copyWith({String? range, DateTime? since, DateTime? until, bool? includeNotes, bool? skipOpened, String? extra}) => OmniSuggestScope(
        range: range ?? this.range,
        since: since ?? this.since,
        until: until ?? this.until,
        includeNotes: includeNotes ?? this.includeNotes,
        skipOpened: skipOpened ?? this.skipOpened,
        extra: extra ?? this.extra,
      );

  static String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Request body. Custom dates send both ends (a missing one = the other), like the web.
  Map<String, dynamic> body(String conversationId, {List<String> excludeTitles = const []}) {
    final custom = range == 'custom' && (since != null || until != null);
    final extraText = extra.replaceAll(RegExp(r'\s+'), ' ').trim();
    return {
      'conversation_id': int.tryParse(conversationId) ?? conversationId,
      'range': custom ? 'custom' : (range == 'custom' ? '3d' : range),
      if (custom) 'since': _ymd(since ?? until!),
      if (custom) 'until': _ymd(until ?? since!),
      'include_notes': includeNotes,
      if (extraText.isNotEmpty) 'extra_context': extraText.length > 500 ? extraText.substring(0, 500) : extraText,
      if (skipOpened && excludeTitles.isNotEmpty) 'exclude_titles': [for (final t in excludeTitles.take(10)) t.length > 120 ? t.substring(0, 120) : t],
    };
  }

  Map<String, dynamic> toJson() => {'range': range == 'custom' ? '3d' : range, 'includeNotes': includeNotes, 'skipOpened': skipOpened};
  static OmniSuggestScope fromJson(Map<String, dynamic>? j) => j == null
      ? const OmniSuggestScope()
      : OmniSuggestScope(
          range: kOmniSuggestRanges.any((r) => r.$1 == j['range'] && r.$1 != 'custom') ? '${j['range']}' : '3d',
          includeNotes: j['includeNotes'] != false,
          skipOpened: j['skipOpened'] != false,
        );
}

/// One field the AI filled: `{value, label?, confidence, source:'ai'|'context'}`.
typedef OmniSuggestField = ({dynamic value, String? label, String confidence, bool fromContext});

class OmniCaseSuggestion {
  OmniCaseSuggestion(this.raw);
  final Map<String, dynamic> raw;

  String get key => _s(raw['key']) ?? title;
  String get title => _s(raw['title']) ?? 'เรื่องที่ลูกค้าแจ้ง';
  String? get reason => _s(raw['reason']);

  /// `high` | `medium` | `low`.
  String get urgency => switch ((_s(raw['urgency']) ?? 'medium').toLowerCase()) { 'high' => 'high', 'low' => 'low', _ => 'medium' };
  List<String> get evidence => [for (final e in (raw['evidence'] is List ? raw['evidence'] as List : const [])) '$e'];

  Map<String, OmniSuggestField> get fields {
    final f = raw['fields'];
    if (f is! Map) return const {};
    return {
      for (final e in f.entries)
        if (e.value is Map && (e.value as Map)['value'] != null && '${(e.value as Map)['value']}'.trim().isNotEmpty)
          '${e.key}': (
            value: (e.value as Map)['value'],
            label: _s((e.value as Map)['label']),
            confidence: _s((e.value as Map)['confidence']) ?? 'medium',
            fromContext: (e.value as Map)['source'] == 'context',
          ),
    };
  }

  List<({String field, String label})> get missingRequired => [
        for (final m in _maps(raw['missing_required'])) if (_s(m['field']) != null) (field: _s(m['field'])!, label: _s(m['label']) ?? _s(m['field'])!),
      ];

  /// Plain description (the server sends `<p>…</p>`).
  String? get description {
    final v = fields['case_description_open']?.value;
    if (v == null) return null;
    final t = '$v'.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').replaceAll(RegExp(r'</p>\s*<p>', caseSensitive: false), '\n').replaceAll(RegExp(r'<[^>]+>'), '').replaceAll('&nbsp;', ' ').replaceAll('&amp;', '&').trim();
    return t.isEmpty ? null : t;
  }

  /// Does this issue already have a case? (server: cases opened from this chat, or similar cases of
  /// the same customer). `null` = the server did not say (older server).
  OmniExistingCase? get existing => raw['existing'] is Map ? OmniExistingCase(Map<String, dynamic>.from(raw['existing'] as Map)) : null;

  /// Small chips: type, priority, phone.
  List<String> get facts => [
        for (final k in const ['case_type', 'case_priority', 'customer_phone'])
          if (fields[k] != null) fields[k]!.label ?? '${fields[k]!.value}',
      ];
}

/// `existing` of a suggestion: `opened` (this chat already has its case), `similar` (a case that looks
/// the same exists — check before opening another) or `new`.
class OmniExistingCase {
  OmniExistingCase(this.raw);
  final Map<String, dynamic> raw;
  String get status => switch ('${raw['status'] ?? 'new'}') { 'opened' => 'opened', 'similar' => 'similar', _ => 'new' };
  Map<String, dynamic> get _case => raw['case'] is Map ? Map<String, dynamic>.from(raw['case'] as Map) : const {};
  String? get caseId => _s(_case['id']);
  String? get caseNo => _s(_case['case_no']);
  String? get caseName => _s(_case['case_name']);
  String? get caseStatus => _s(_case['case_status']);
  int? get percent => raw['score'] is num ? ((raw['score'] as num) * 100).round() : null;
  bool get fromThisChat => raw['from_this_chat'] == true;
}

String omniUrgencyLabel(String u) => switch (u) { 'high' => 'ด่วน', 'low' => 'ไม่เร่งด่วน', _ => 'ปานกลาง' };

/// The answer of the suggestions endpoint.
class OmniCaseSuggestResult {
  OmniCaseSuggestResult(Map<String, dynamic> d)
      : suggestions = [for (final s in _maps(d['suggestions'])) OmniCaseSuggestion(s)],
        analyzed = (d['analyzed_messages'] as num?)?.toInt() ?? 0,
        window = d['window'] is Map ? Map<String, dynamic>.from(d['window'] as Map) : const {},
        linkedCases = _maps(d['linked_cases']);
  final List<OmniCaseSuggestion> suggestions;
  /// Cases already opened from this chat (`{id, case_no, case_name, case_status, message_ids}`).
  final List<Map<String, dynamic>> linkedCases;
  final int analyzed;
  final Map<String, dynamic> window;

  bool get truncated => window['truncated'] == true;
  int get excluded => (window['excluded'] as num?)?.toInt() ?? 0;
  String? get from => _s(window['first_at']) ?? _s(window['from']);
  String? get to => _s(window['last_at']) ?? _s(window['to']);
}

/// Picklist value of `case_received_on` for this platform (else the first chat / social option).
String? omniReceivedOnFor(String platformId, List<Map<String, dynamic>> options) {
  String v(Map<String, dynamic> o) => '${o['value'] ?? o['label'] ?? ''}';
  String all(Map<String, dynamic> o) => '${o['value'] ?? ''} ${o['label'] ?? ''} ${o['label_th'] ?? ''} ${o['label_en'] ?? ''}'.toLowerCase();
  final words = switch (platformId) {
    'line' => const ['line', 'ไลน์'],
    'facebook' => const ['facebook', 'messenger', 'เฟส'],
    'instagram' => const ['instagram'],
    'telegram' => const ['telegram'],
    'whatsapp' => const ['whatsapp'],
    'tiktok' => const ['tiktok'],
    _ => const <String>[],
  };
  for (final o in options) {
    if (words.any(all(o).contains)) return v(o);
  }
  for (final o in options) {
    if (RegExp(r'chat|social|แชท|โซเชียล').hasMatch(all(o))) return v(o);
  }
  return null;
}

/// Values for the new-case form opened from a chat (the web's SocialCaseCreateModal rules):
/// the suggestion's fields, title → case_name, received-on = the platform, and the chat's CRM link.
/// No owner here: the form defaults it to whoever creates the case (manual or AI suggestion). Returns the values and the fields the AI filled.
({Map<String, dynamic> values, List<String> aiFilled}) omniCasePrefill(
  OmniConversation c, {
  OmniCaseSuggestion? suggestion,
  Map<String, OmniSuggestField> extra = const {},
  List<Map<String, dynamic>> receivedOnOptions = const [],
}) {
  final values = <String, dynamic>{};
  final ai = <String>[];
  final fields = {...?suggestion?.fields, ...extra};
  fields.forEach((k, f) {
    final isRef = k.startsWith('related_') && k.endsWith('_id');
    values[k] = isRef ? {'id': '${f.value}', 'label': f.label ?? '${f.value}'} : f.value;
    if (!f.fromContext) ai.add(k);
  });
  if (suggestion != null && _s(values['case_name']) == null) values['case_name'] = suggestion.title;
  values.remove('smownerid');
  ai.remove('smownerid');
  final received = omniReceivedOnFor(c.platformId, receivedOnOptions);
  if (received != null) values['case_received_on'] = received;
  final m = c.crmModule, id = c.crmId;
  if (m != null && id != null && const {'lead', 'contact', 'account'}.contains(m)) {
    values.putIfAbsent('related_${m}_id', () => {'id': id, 'label': c.crmLabel ?? '#$id'});
    if (m == 'account' && c.crmLabel != null) values.putIfAbsent('account_name', () => c.crmLabel);
  }
  return (values: values, aiFilled: ai);
}

// ---------------------------------------------------------------- cases of the linked Account

/// classifyCaseStatus (web): "เปิดเคส" contains "ปิดเคส", so open is matched first.
String omniCaseStatusClass(String? value) {
  final s = (value ?? '').trim();
  if (s.isEmpty) return 'open';
  bool m(String re) => RegExp(re, caseSensitive: false).hasMatch(s);
  if (m(r'ยกเลิก|cancel')) return 'cancelled';
  if (m(r'เปิดเคส|เปิดงาน|^open$')) return 'open';
  if (m(r'กำลังดำเนินการ|in\s*progress')) return 'in_progress';
  if (m(r'รอการตอบรับ|waiting|pending')) return 'waiting';
  if (m(r'ส่งต่อ')) return 'forwarded';
  if (m(r'รับเคส|รับงาน|^accepted$')) return 'accepted';
  if (m(r'ปิดเคส|ปิดงาน|^closed$')) return 'closed';
  return 'other';
}

/// Tabs of the "ลูกค้า & เคส" list.
const kOmniCaseTabs = [('all', 'ทั้งหมด'), ('open', 'เปิด'), ('active', 'กำลังดำเนินการ'), ('done', 'เสร็จสิ้น'), ('cancelled', 'ยกเลิก')];

String omniCaseTab(String? status) => switch (omniCaseStatusClass(status)) { 'open' => 'open', 'closed' => 'done', 'cancelled' => 'cancelled', _ => 'active' };

// ---------------------------------------------------------------- members

/// CRM-side profile of one chat member (`GET …/members/:memberId/profile`). LINE data is never changed.
class OmniMemberProfile {
  OmniMemberProfile(this.raw);
  final Map<String, dynamic> raw;

  String get id => _s(raw['line_user_id']) ?? _s(raw['user_id']) ?? _s(raw['member_id']) ?? '';
  String? get lineName => _s(raw['line_display_name']) ?? _s(raw['display_name']);
  String? get nickname => _s(raw['nickname']);
  String get name => _s(raw['display_name_resolved']) ?? nickname ?? lineName ?? id;
  String? get picture => _s(raw['picture_url']) ?? _s(raw['custom_picture_url']) ?? _s(raw['line_picture_url']);
  String? get customPicture => _s(raw['custom_picture_url']);
  String? get note => _s(raw['note']);
  List<String> get tags => [for (final t in (raw['tags'] is List ? raw['tags'] as List : const [])) if ('$t'.trim().isNotEmpty) '$t'];

  /// One link per module: `{module, id, label}`.
  List<({String module, String id, String label})> get crmLinks => omniCrmLinks(raw['crm_links']);
  ({String module, String id, String label})? link(String module) => crmLinks.where((l) => l.module == module).firstOrNull;
  bool get renamed => nickname != null && lineName != null && nickname != lineName;
}

/// `[{module,id,label}]` (API) or `{lead:{id,label}}` (stored doc) → list.
List<({String module, String id, String label})> omniCrmLinks(dynamic v) {
  final out = <({String module, String id, String label})>[];
  if (v is List) {
    for (final l in v) {
      if (l is Map && _s(l['module']) != null && _s(l['id']) != null) out.add((module: _s(l['module'])!, id: _s(l['id'])!, label: _s(l['label']) ?? '#${l['id']}'));
    }
  } else if (v is Map) {
    v.forEach((k, l) {
      if (l is Map && _s(l['id']) != null) out.add((module: '$k', id: _s(l['id'])!, label: _s(l['label']) ?? '#${l['id']}'));
    });
  }
  const order = ['lead', 'contact', 'account'];
  out.sort((a, b) => order.indexOf(a.module).compareTo(order.indexOf(b.module)));
  return out;
}

String omniCrmShort(String module) => switch (module) { 'lead' => 'Lead', 'contact' => 'Contact', 'account' => 'Account', _ => module };

/// Suggested member tags (plus those already used in the group).
const kOmniMemberTagSuggestions = ['ผู้ตัดสินใจ', 'ฝ่ายบัญชี', 'ฝ่ายจัดซื้อ', 'ฝ่ายเทคนิค', 'VIP'];

/// Server rules: ≤ 10 unique (case-insensitive), each ≤ 24 characters.
List<String> omniNormalizeTags(Iterable<String> tags) {
  final seen = <String>{};
  final out = <String>[];
  for (final t in tags) {
    var s = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.isEmpty) continue;
    if (s.length > 24) s = s.substring(0, 24);
    if (seen.add(s.toLowerCase())) out.add(s);
    if (out.length == 10) break;
  }
  return out;
}

/// What the chat says about the person (`POST /api/ai/social-member-contact`).
class OmniMemberContact {
  OmniMemberContact(this.raw);
  final Map<String, dynamic> raw;
  String? get phone => _s(raw['phone']);
  String? get phoneDisplay => _s(raw['phone_display']) ?? phone;
  String? get email => _s(raw['email']);
  String? get company => _s(raw['company']);
  String? get position => _s(raw['position']);
  bool get isEmpty => phone == null && email == null && company == null && position == null;
}

/// Create-form values for a Lead / Contact / Account from a chat name and what the chat says
/// (the web's memberCrmPreset): "คุณแพร (ผู้ประสานงาน) ใจดี" → first "แพร", last "ใจดี".
Map<String, dynamic> omniMemberCrmPreset(String module, String? name, [OmniMemberContact? contact]) {
  final out = <String, dynamic>{};
  final clean = (name ?? '')
      .replaceAll(RegExp(r'[(（\[][^)）\]]*[)）\]]'), ' ')
      .replaceFirst(RegExp(r'^\s*(คุณ|Khun|K\.)\s*', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (clean.isNotEmpty) {
    if (module == 'account') {
      out['account_name'] = contact?.company ?? clean;
    } else {
      final parts = clean.split(' ');
      final pre = module == 'lead' ? 'lead' : 'contact';
      out['${pre}_firstname'] = parts.first;
      if (parts.length > 1) out['${pre}_lastname'] = parts.skip(1).join(' ');
    }
  }
  if (contact?.phone != null) out['mobile_1st'] = contact!.phone;
  if (contact?.email != null) out['email_1st'] = contact!.email;
  if (module == 'lead' && contact?.company != null) out['company_name'] = contact!.company;
  if ((module == 'lead' || module == 'contact') && contact?.position != null) out['position'] = contact!.position;
  return out;
}

// ---------------------------------------------------------------- LINE @mentions

final kLineUserIdRe = RegExp(r'^U[0-9a-f]{32}$');

/// Any platform's member id the member-profile API accepts (server MEMBER_ID_RE).
final kOmniMemberIdRe = RegExp(r'^[A-Za-z0-9_.:-]{1,128}$');

/// A LINE group / room (mentions work only there; `C…` group, `R…` room).
bool omniIsLineGroup(OmniConversation c) {
  if (c.platformId != 'line') return false;
  final ext = '${c.raw['customer_external_id'] ?? c.raw['external_thread_id'] ?? ''}';
  return c.isGroup || ext.startsWith('C') || ext.startsWith('R');
}

/// Members someone can @mention: still in the group, with a real LINE user id. Shape for the
/// composer: `{user_id, name, nickname, picture_url}`.
List<Map<String, dynamic>> omniMentionCandidates(Iterable<Map<String, dynamic>> members) => [
      for (final m in members)
        if (m['left_at'] == null && m['is_left'] != true && kLineUserIdRe.hasMatch('${m['line_user_id'] ?? ''}'))
          {
            'user_id': '${m['line_user_id']}',
            'name': _s(m['line_display_name']) ?? _s(m['display_name']) ?? _s(m['display_name_resolved']) ?? _s(m['nickname']) ?? '${m['line_user_id']}',
            // The composer's list reads `sender_name`.
            'sender_name': _s(m['line_display_name']) ?? _s(m['display_name']) ?? _s(m['display_name_resolved']) ?? _s(m['nickname']) ?? '${m['line_user_id']}',
            'nickname': _s(m['nickname']),
            'picture_url': _s(m['picture_url']),
          },
    ];

/// Mentions still in the text (the server drops the rest too). [picked]: name → LINE user id.
List<Map<String, String>> omniMentionsFor(String text, Map<String, String> picked) => [
      for (final e in picked.entries)
        if (kLineUserIdRe.hasMatch(e.value) && text.contains('@${e.key}')) {'user_id': e.value, 'name': e.key.length > 80 ? e.key.substring(0, 80) : e.key},
    ];

/// `metadata.mentions` of a sent message → the names to highlight.
List<String> omniMessageMentions(Map<String, dynamic> raw) {
  final meta = raw['metadata'];
  if (meta is! Map || meta['mentions'] is! List) return const [];
  return [for (final m in meta['mentions'] as List) if (m is Map && _s(m['name']) != null) _s(m['name'])!];
}

// ---------------------------------------------------------------- group members panel

/// Every tag used in a group with how many members carry it (most used first).
List<(String, int)> omniMemberTagCounts(List<Map<String, dynamic>> members) {
  final counts = <String, int>{};
  for (final m in members) {
    for (final t in OmniMemberProfile(m).tags) {
      counts[t] = (counts[t] ?? 0) + 1;
    }
  }
  final out = [for (final e in counts.entries) (e.key, e.value)];
  out.sort((a, b) => b.$2 != a.$2 ? b.$2.compareTo(a.$2) : a.$1.compareTo(b.$1));
  return out;
}

/// Members matching a search (name, LINE name, nickname, id, tags, CRM labels)
/// and an optional tag.
List<Map<String, dynamic>> omniFilterMembers(List<Map<String, dynamic>> members, {String query = '', String? tag}) {
  final q = query.trim().toLowerCase();
  return [
    for (final m in members)
      if (tag == null || OmniMemberProfile(m).tags.contains(tag))
        if (q.isEmpty ||
            [
              m['line_display_name'],
              m['nickname'],
              m['line_user_id'],
              m['display_name_resolved'],
              m['display_name'],
              ...OmniMemberProfile(m).tags,
              for (final l in OmniMemberProfile(m).crmLinks) l.label,
            ].where((x) => x != null).join(' ').toLowerCase().contains(q))
          m,
  ];
}

/// What the members API says about how complete the list is (port of the web
/// panel's roster / activity / error logic).
class OmniMembersStatus {
  OmniMembersStatus(Map<String, dynamic>? d) : _d = d ?? const {};
  final Map<String, dynamic> _d;

  List<Map<String, dynamic>> get list => [for (final m in (_d['list'] as List? ?? const [])) if (m is Map) Map<String, dynamic>.from(m)];
  Map<String, dynamic> get _meta => _d['sync_meta'] is Map ? Map<String, dynamic>.from(_d['sync_meta'] as Map) : const {};
  Map<String, dynamic> get _sync => _d['sync'] is Map ? Map<String, dynamic>.from(_d['sync'] as Map) : const {};
  bool get openchatLimited => _d['openchat_limited'] == true;
  String get capability {
    final c = _d['roster_capability'];
    if (c is Map) return '${c['capability'] ?? 'unknown'}';
    return 'unknown';
  }

  String? get syncMode => _sync['mode']?.toString();
  String? get syncError {
    if (_sync.isEmpty) return null;
    if (_sync['ok'] == false) return '${_sync['error'] ?? 'sync_failed'}';
    if (_sync['mode'] == 'activity' || _sync['roster_unavailable'] == true) return 'activity_mode';
    return null;
  }

  int get rosterCount => (_meta['roster_count'] as num?)?.toInt() ?? list.length;
  int get senderCount => (_meta['sender_count'] as num?)?.toInt() ?? list.where((m) => m['has_sent_message'] == true).length;
  int get activeCount => list.where((m) => m['presence'] == 'active').length;
  /// Server timestamp of the last member sync (as sent).
  String? get syncedAt => _meta['group_members_synced_at']?.toString();
  bool get rosterComplete => syncMode == 'roster' || (capability == 'available' && ((_meta['roster_count'] as num?) ?? 0) > 0);
  bool get activityMode => syncError == 'activity_mode' || syncMode == 'activity' || (capability == 'unavailable' && !rosterComplete);
  bool get hardError => syncError != null && syncError != 'activity_mode';

  /// One notice under the header: (tone, text) — tone is warn / info / ok / error.
  (String, String)? get notice {
    if (openchatLimited) return ('warn', 'โอเพ่นแชทแสดงได้เฉพาะสมาชิกที่เคยส่งข้อความ');
    if (hardError) return ('error', 'ซิงก์สมาชิกจาก LINE ไม่สำเร็จ');
    if (capability == 'unavailable') return ('warn', 'ต้องใช้บัญชี LINE OA แบบ Verified หรือ Premium — แผนปัจจุบันยังดึงสมาชิกทั้งกลุ่มไม่ได้');
    if (activityMode) return ('info', 'รายชื่อจากการสังเกตข้อความ — อาจไม่ครบผู้ที่เงียบในกลุ่ม');
    if (rosterComplete) return ('ok', 'ดึงสมาชิกครบจาก LINE (รวมคนที่ไม่เคยทัก)');
    if (capability == 'available') return ('ok', 'บัญชีนี้ดึงสมาชิกทั้งกลุ่มได้ — กดดึงล่าสุดเพื่อซิงก์ให้ครบ');
    return null;
  }
}

/// Images sent in the loaded part of a chat, newest first (not stickers,
/// notes or files still on the phone).
List<({OmniMessage message, OmniAttachment image})> omniChatImages(List<OmniMessage> messages) => [
      for (final m in messages.reversed)
        if (!m.isNote)
          for (final a in m.attachments)
            if (a.kind == 'image' && a.path != null) (message: m, image: a),
    ];

/// Store link that ties orders to this chat (web: "คัดลอกลิงก์ร้าน (ผูกแชทนี้)"),
/// or null when the business has no public store.
String? omniStoreLink(String webOrigin, Map<String, dynamic>? business, String conversationId) {
  if (business == null || business['store_enabled'] != true && business['store_enabled'] != 1) return null;
  final slug = '${business['store_public_slug'] ?? ''}'.trim().toLowerCase();
  if (slug.isEmpty || slug == 'null') return null;
  final tok = '${business['store_public_token'] ?? ''}'.trim();
  return Uri.parse('$webOrigin/${Uri.encodeComponent(slug)}').replace(queryParameters: {
    if (tok.isNotEmpty && tok != 'null') 'token': tok,
    'conversation': conversationId,
  }).toString();
}

/// Name for avatar initials: no "(…)" / "[…]" parts and no leading "คุณ".
String omniAvatarLabel(String name) {
  final s = name.replaceAll(RegExp(r'[(（\[][^)）\]]*[)）\]]'), '').replaceFirst(RegExp(r'^\s*คุณ\s*'), '').trim();
  return s.isEmpty ? name : s;
}

/// True when the saved case form has a contact chosen (value may be an id or `{id, label}`).
bool omniCaseHasContact(Map<String, dynamic> values) {
  final c = values['related_contact_id'];
  final id = c is Map ? c['id'] : c;
  return (int.tryParse('${id ?? ''}') ?? 0) > 0;
}

/// Snackbar text for the contact / account the server found or created (`null` when skipped).
String? omniCaseContactNote(Map<String, dynamic> r) {
  final c = '${r['contact_name'] ?? ''}'.trim();
  if (c.isEmpty) return null;
  final a = '${r['account_name'] ?? ''}'.trim();
  final contact = '${r['contact_created'] == true ? 'สร้างผู้ติดต่อ' : 'ผู้ติดต่อ'} $c';
  if (a.isEmpty) return contact;
  return '$contact · ${r['account_created'] == true ? 'สร้างบัญชี' : 'บัญชี'} $a';
}

/// Puts the customer already bound to the chat (GET …/case-customer: `{account, contact}` with
/// `{id, label}`) into the new-case form, without replacing what is already chosen.
void omniCaseApplyCustomer(Map<String, dynamic> values, Map<String, dynamic>? customer) {
  if (customer == null) return;
  bool has(String k) {
    final v = values[k];
    final id = v is Map ? v['id'] : v;
    return (int.tryParse('${id ?? ''}') ?? 0) > 0;
  }

  final acc = customer['account'], con = customer['contact'];
  if (acc is Map && acc['id'] != null && !has('related_account_id')) {
    values['related_account_id'] = {'id': '${acc['id']}', 'label': '${acc['label'] ?? '#${acc['id']}'}'};
    if (acc['label'] != null) values.putIfAbsent('account_name', () => '${acc['label']}');
  }
  if (con is Map && con['id'] != null && !has('related_contact_id')) {
    values['related_contact_id'] = {'id': '${con['id']}', 'label': '${con['label'] ?? '#${con['id']}'}'};
    if (con['label'] != null) values.putIfAbsent('customer_name', () => '${con['label']}');
  }
}
