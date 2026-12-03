import 'dart:convert' show jsonDecode;
import 'dart:ui' show Color;

import '../thai_time.dart';

/// Omni Chat (NEXTX `/api/social/*`, web `/social-platform`): customer chats from LINE, Facebook
/// Messenger and Telegram. Pure helpers — models, filters, realtime merge, deep links. No Flutter widgets.

const kOmniMenuKey = 'social-platform';

/// Platforms the server can send to (others are read-only on the web too).
const kOmniSendPlatforms = {'line', 'facebook', 'telegram'};

class OmniPlatform {
  const OmniPlatform(this.id, this.label, this.color);
  final String id;
  final String label;
  final Color color;

  static const line = OmniPlatform('line', 'LINE', Color(0xFF06C755));
  static const facebook = OmniPlatform('facebook', 'Messenger', Color(0xFF0084FF));
  static const telegram = OmniPlatform('telegram', 'Telegram', Color(0xFF29A9EB));
  static const instagram = OmniPlatform('instagram', 'Instagram', Color(0xFFE1306C));
  static const whatsapp = OmniPlatform('whatsapp', 'WhatsApp', Color(0xFF25D366));
  static const other = OmniPlatform('other', 'Omni Chat', Color(0xFF8B5CF6));

  static const all = [line, facebook, telegram, instagram, whatsapp];

  static OmniPlatform of(String? id) {
    final k = (id ?? '').toLowerCase();
    for (final p in all) {
      if (p.id == k) return p;
    }
    return other;
  }
}

int _int(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
String? _str(dynamic v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty || s == 'null') ? null : s;
}

class OmniChannel {
  OmniChannel(this.raw);
  final Map<String, dynamic> raw;

  String get id => '${raw['id']}';
  String get platformId => (_str(raw['platform']) ?? 'other').toLowerCase();
  OmniPlatform get platform => OmniPlatform.of(platformId);
  Map<String, dynamic> get settings {
    final v = raw['settings'];
    if (v is Map) return Map<String, dynamic>.from(v);
    if (v is String && v.trim().startsWith('{')) {
      try {
        final d = jsonDecode(v);
        if (d is Map) return Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    return const {};
  }

  /// Team nickname for the channel, then the platform name (web getChannelDisplayName;
  /// the bot profile name comes in through [displayName]).
  String get name => _str(settings['nickname']) ?? _str(raw['name']) ?? platform.label;
  String displayName(Map<String, dynamic>? botProfile) => _str(settings['nickname']) ?? _str(botProfile?['display_name']) ?? _str(raw['name']) ?? platform.label;

  /// Page / bot picture: LINE & Telegram bot profile, cached settings, or the public FB page picture.
  String? pictureUrl(Map<String, dynamic>? botProfile) {
    final p = _str(botProfile?['picture_url']) ?? _str(settings['bot_picture_url']);
    if (p != null) return p;
    final ext = _str(raw['external_id']);
    if (platformId == 'facebook' && ext != null && RegExp(r'^\d{5,}$').hasMatch(ext)) return 'https://graph.facebook.com/$ext/picture?type=large';
    return null;
  }

  /// Connection: error (red) / online (green) / other (amber).
  String get connection => status == 'error' ? 'error' : (status == 'active' || status == 'connected' ? 'online' : 'other');
  bool get hasBotProfile => platformId == 'line' || platformId == 'telegram';
  String get status => (_str(raw['status']) ?? 'active').toLowerCase();
  bool get active => status == 'active' || status == 'connected';
  int get unreadConversations => _int(raw['unread_conversations']);
  int get unreadMessages => _int(raw['unread_messages']);
  DateTime? get lastSyncAt => parseThai(raw['last_sync_at']);
  bool get canSend => kOmniSendPlatforms.contains(platformId);
}

class OmniConversation {
  OmniConversation(this.raw);
  final Map<String, dynamic> raw;

  String get id => '${raw['id']}';
  String get channelId => '${raw['channel_id'] ?? ''}';
  String get platformId => (_str(raw['platform']) ?? 'other').toLowerCase();
  OmniPlatform get platform => OmniPlatform.of(platformId);
  String? get channelName => _str(raw['channel_name']);

  /// CRM nickname first (set by the team), then the platform display name.
  String get name => _str(raw['crm_display_name']) ?? _str(raw['customer_name']) ?? 'ลูกค้า';
  String? get pictureUrl => _str(raw['crm_picture_url']) ?? _str(raw['customer_picture_url']);
  String get preview => _str(raw['last_message_preview']) ?? '';
  String? get thumb => _str(raw['last_message_thumb']);
  DateTime? get lastAt => parseThai(raw['last_message_at'] ?? raw['updated_at']);
  int get unread => _int(raw['unread_count']);
  bool get pinned => raw['pinned_at'] != null && '${raw['pinned_at']}'.isNotEmpty;
  String? get assignedUserId => _str(raw['assigned_user_id']);
  String? get assignedUserName => _str(raw['assigned_user_name']);

  /// When the current owner got the chat (server sets it on every assign).
  DateTime? get assignedAt => parseThai(raw['assigned_at']);
  /// The bot answers this conversation now (`chatbot_active`, else `chatbot_enabled`); staff cannot send.
  bool get chatbotOn => raw.containsKey('chatbot_active') ? raw['chatbot_active'] == true : raw['chatbot_enabled'] == true;
  String? get chatbotProvider => _str(raw['chatbot_provider']);
  bool get unfollowed => raw['unfollowed_at'] != null;

  /// `user` (1:1), `group`, `room` (LINE) — from the server's addThreadType.
  String get threadType => (_str(raw['thread_type']) ?? _str(raw['source_type']) ?? 'user').toLowerCase();
  bool get isGroup => threadType == 'group' || threadType == 'room' || threadType == 'supergroup';

  /// Web tab: `friend` | `group` | `official` | `openchat` (server `conversation_category`).
  String get category => (_str(raw['conversation_category']) ?? (isGroup ? 'group' : 'friend')).toLowerCase();

  /// Bot used when the chatbot is on: `line_oa` | `platform_native` | `kati`.
  String get chatbotProviderEffective => (_str(raw['chatbot_provider_effective']) ?? chatbotProvider ?? (platformId == 'line' ? 'line_oa' : 'platform_native')).toLowerCase();
  String? get crmModule => _str(raw['crm_related_module']);
  String? get crmId => _str(raw['crm_related_id']);
  String? get crmLabel => _str(raw['crm_related_label']);
  bool get canSend => kOmniSendPlatforms.contains(platformId);

  /// Help desk: `open` | `pending` | `closed` (no value = open).
  String get status => switch ((_str(raw['status']) ?? 'open').toLowerCase()) { 'pending' => 'pending', 'closed' => 'closed', _ => 'open' };
  bool get isClosed => status == 'closed';
  List<String> get labels => [for (final l in (raw['labels'] is List ? raw['labels'] as List : const [])) if ('$l'.trim().isNotEmpty) '$l'];

  /// The customer has waited longer than the business's first-reply time (server flag).
  bool get slaOverdue => raw['sla_overdue'] == true && !isClosed;

  bool isMine(String? me) => me != null && assignedUserId == me;

  String? get closeReason => _str(raw['close_reason']);
  int? get csatScore => raw['csat_score'] is num ? (raw['csat_score'] as num).toInt() : int.tryParse('${raw['csat_score'] ?? ''}');

  /// This person turned off alerts for the chat (per person, `muted_by`).
  bool isMutedBy(String? me) => me != null && (raw['muted_by'] is List ? (raw['muted_by'] as List).map((e) => '$e').contains(me) : false);
}

/// Inbox chips. `all` | `unread` | `mine` | `unassigned` — same names as the server's `filter`.
enum OmniFilter { all, unread, mine, unassigned }

extension OmniFilterLabel on OmniFilter {
  String get label => switch (this) {
        OmniFilter.all => 'ทั้งหมด',
        OmniFilter.unread => 'ยังไม่อ่าน',
        OmniFilter.mine => 'ของฉัน',
        OmniFilter.unassigned => 'ยังไม่มีผู้รับ',
      };
}

bool omniMatches(OmniConversation c, OmniFilter f, String? me) => switch (f) {
      OmniFilter.all => true,
      OmniFilter.unread => c.unread > 0,
      OmniFilter.mine => c.isMine(me),
      OmniFilter.unassigned => c.assignedUserId == null,
    };

/// Extra filters from the filter sheet.
class OmniListOptions {
  const OmniListOptions({this.platform, this.threadType, this.pinnedOnly = false, this.chatbotOnly = false, this.hideUnfollowed = false, this.status = 'active', this.label, this.overdueOnly = false});
  final String? platform;

  /// Chat category: `friend` (1:1) | `group` | `official` | `openchat`. (`user` = friend.)
  final String? threadType;
  final bool pinnedOnly;
  final bool chatbotOnly;
  final bool hideUnfollowed;

  /// `active` (open + pending, default) | `closed` | `all` — also sent to the server.
  final String status;
  final String? label;
  final bool overdueOnly;

  bool get isDefault => platform == null && threadType == null && !pinnedOnly && !chatbotOnly && !hideUnfollowed && label == null;
  int get activeCount => [platform != null, threadType != null, pinnedOnly, chatbotOnly, hideUnfollowed, label != null].where((x) => x).length;

  OmniListOptions copyWith({String? platform, bool clearPlatform = false, String? threadType, bool clearThread = false, bool? pinnedOnly, bool? chatbotOnly, bool? hideUnfollowed, String? status, String? label, bool clearLabel = false, bool? overdueOnly}) =>
      OmniListOptions(
        platform: clearPlatform ? null : (platform ?? this.platform),
        threadType: clearThread ? null : (threadType ?? this.threadType),
        pinnedOnly: pinnedOnly ?? this.pinnedOnly,
        chatbotOnly: chatbotOnly ?? this.chatbotOnly,
        hideUnfollowed: hideUnfollowed ?? this.hideUnfollowed,
        status: status ?? this.status,
        label: clearLabel ? null : (label ?? this.label),
        overdueOnly: overdueOnly ?? this.overdueOnly,
      );

  bool accepts(OmniConversation c) {
    if (platform != null && c.platformId != platform) return false;
    if (threadType != null) {
      final want = threadType == 'user' ? 'friend' : threadType;
      if (c.category != want) return false;
    }
    if (pinnedOnly && !c.pinned) return false;
    if (chatbotOnly && !c.chatbotOn) return false;
    if (hideUnfollowed && c.unfollowed) return false;
    if (status == 'active' && c.isClosed) return false;
    if (status == 'closed' && !c.isClosed) return false;
    if (label != null && !c.labels.contains(label)) return false;
    if (overdueOnly && !c.slaOverdue) return false;
    return true;
  }
}

/// Text search on the list (name, preview, CRM link, channel).
bool omniTextMatch(OmniConversation c, String q) {
  final s = q.trim().toLowerCase();
  if (s.isEmpty) return true;
  return [c.name, c.preview, c.crmLabel, c.channelName, c.raw['customer_name']].whereType<Object>().any((v) => '$v'.toLowerCase().contains(s));
}

/// Pinned first, then newest message — the server's order, kept after realtime updates.
int omniCompare(OmniConversation a, OmniConversation b) {
  if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
  final ta = a.lastAt, tb = b.lastAt;
  if (ta == null && tb == null) return 0;
  if (ta == null) return 1;
  if (tb == null) return -1;
  return tb.compareTo(ta);
}

/// Counts for the chips.
Map<OmniFilter, int> omniCounts(Iterable<OmniConversation> list, String? me) => {
      for (final f in OmniFilter.values) f: list.where((c) => omniMatches(c, f, me)).length,
    };

int omniTotalUnread(Iterable<OmniConversation> list) => list.fold(0, (s, c) => s + (c.unread > 0 ? 1 : 0));

/// Applies `social:conversation_updated` to the list: updates the row (or adds it at the top),
/// counts one more unread unless that conversation is open, and keeps the order.
/// Returns the new list (the input is not changed).
List<OmniConversation> omniApplyConversationUpdate(List<OmniConversation> list, Map<String, dynamic> event, {String? openConversationId, bool incoming = true}) {
  // ignore: parameter_assignments
  final conv = event['conversation'];
  if (conv is! Map) return list;
  final patch = Map<String, dynamic>.from(conv);
  final id = '${patch['id'] ?? ''}';
  if (id.isEmpty) return list;
  final out = [...list];
  final i = out.indexWhere((c) => c.id == id);
  final isOpen = openConversationId == id;
  // Status / labels / assignee changes (PATCH broadcast) carry no message: no unread, no new row.
  final isMessage = patch.containsKey('last_message_at') || patch.containsKey('last_message_preview');
  incoming = incoming && isMessage;
  if (i < 0 && !isMessage) return list;
  if (i >= 0) {
    final merged = {...out[i].raw, ...patch..removeWhere((_, v) => v == null)};
    if (incoming && !isOpen) merged['unread_count'] = out[i].unread + 1;
    // The server reopens a closed conversation when the customer writes again.
    if (incoming && merged['status'] == 'closed' && !patch.containsKey('status')) merged['status'] = 'open';
    if (isOpen) merged['unread_count'] = 0;
    out[i] = OmniConversation(merged);
  } else {
    out.add(OmniConversation({
      ...patch,
      'channel_id': patch['channel_id'] ?? event['channel_id'],
      'unread_count': incoming && !isOpen ? 1 : 0,
    }));
  }
  out.sort(omniCompare);
  return out;
}

// ---------------------------------------------------------------- messages

class OmniAttachment {
  OmniAttachment(this.raw);
  final Map<String, dynamic> raw;

  /// `/uploads/...`, an absolute URL, or the storage path.
  String? get path => _str(raw['url']) ?? (_str(raw['storage_path']) != null ? '/uploads/${raw['storage_path']}' : null);
  String get name => _str(raw['file_name']) ?? _str(raw['name']) ?? 'ไฟล์';
  String get mime => _str(raw['mime_type']) ?? '';
  String get kind {
    final k = (_str(raw['kind']) ?? '').toLowerCase();
    if (k.isNotEmpty && k != 'file') return k;
    final m = mime.toLowerCase();
    final ext = name.split('.').last.toLowerCase();
    if (m.startsWith('image/') || const ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'].contains(ext)) return 'image';
    if (m.startsWith('video/') || const ['mp4', 'mov', 'm4v'].contains(ext)) return 'video';
    if (m.startsWith('audio/') || const ['m4a', 'aac', 'mp3', 'wav', 'ogg', 'opus'].contains(ext)) return 'audio';
    return 'file';
  }

  /// The shape the team-chat attachment widgets read (`file_path`, `file_name`, `mime_type`, `file_size`).
  Map<String, dynamic> get asChatAttachment => {
        'file_path': path,
        'file_name': name,
        'mime_type': mime.isNotEmpty ? mime : switch (kind) { 'image' || 'sticker' => 'image/png', 'video' => 'video/mp4', 'audio' => 'audio/m4a', _ => '' },
        'file_size': raw['file_size'],
      };
}

class OmniMessage {
  OmniMessage(this.raw);
  final Map<String, dynamic> raw;

  String get id => '${raw['id'] ?? raw['client_id'] ?? ''}';
  bool get outgoing => raw['direction'] == 'out';

  /// Sent by the system (out-of-hours reply, satisfaction survey), not a person.
  bool get isSystem => raw['metadata'] is Map && (raw['metadata'] as Map)['system'] != null && (raw['metadata'] as Map)['system'] != false;

  /// Internal note: only the team sees it (never sent to the customer).
  bool get isNote => raw['direction'] == 'note' || raw['message_type'] == 'note';
  String get type => (_str(raw['message_type']) ?? 'text').toLowerCase();
  String get text {
    final c = _str(raw['content']) ?? '';
    // "[รูปภาพ]"-style placeholders the server stores for media.
    if (type != 'text' && RegExp(r'^\[[^\]]{1,24}\]$').hasMatch(c)) return '';
    return c;
  }

  DateTime? get at => parseThai(raw['sent_at'] ?? raw['created_at']);
  List<OmniAttachment> get attachments =>
      [for (final a in (raw['attachments'] is List ? raw['attachments'] as List : const [])) if (a is Map) OmniAttachment(Map<String, dynamic>.from(a))];
  bool get unsent => raw['metadata'] is Map && (raw['metadata'] as Map)['unsend'] == true;

  /// In a group: the customer who wrote it. Outgoing: the team member who sent it.
  String? get senderName => outgoing || isNote
      ? (_str(raw['sent_by_display_name']) ?? (raw['metadata'] is Map && (raw['metadata'] as Map)['outbound'] is Map && ((raw['metadata'] as Map)['outbound'] as Map)['agent'] is Map ? _str((((raw['metadata'] as Map)['outbound'] as Map)['agent'] as Map)['display_name']) : null))
      : _str(raw['sender_display_name']);
  String? get senderPicture => _str(raw['sender_picture_url']);

  /// The customer / group member who wrote it (LINE `U…`, Telegram id…).
  String? get senderId => _str(raw['sender_external_id']);

  /// CRM records the team linked this member to: `[{module, id, label}]` (only when any).
  List<Map<String, dynamic>> get senderCrmLinks => [for (final l in (raw['sender_crm_links'] is List ? raw['sender_crm_links'] as List : const [])) if (l is Map) Map<String, dynamic>.from(l)];
  List<String> get senderTags => [for (final t in (raw['sender_tags'] is List ? raw['sender_tags'] as List : const [])) if ('$t'.trim().isNotEmpty) '$t'];
  Map<String, dynamic>? get replyTo => raw['reply_to'] is Map ? Map<String, dynamic>.from(raw['reply_to'] as Map) : null;

  /// Local send state: `sending` | `queued` | `failed` | null (on the server).
  String? get localState => _str(raw['_state']);
  bool get failed => localState == 'failed';
  bool get pending => localState == 'sending';

  /// Typed offline: waits on the phone until the network is back (OmniSendQueue).
  bool get queued => localState == 'queued';

  /// Upload progress 0..1 while a file is being sent.
  double? get progress => raw['_progress'] is num ? (raw['_progress'] as num).toDouble() : null;

  /// The picked file of a bubble that is still being sent (local preview).
  Object? get localFile => raw['_file'];

  /// Server said it was saved but the platform refused it.
  bool get notDelivered => raw['_delivered'] == false;
  String? get platformError => _str(raw['_platform_error']);

  /// Location: `metadata.latitude/longitude` (LINE / Telegram).
  ({double lat, double lng, String? title})? get location {
    final meta = raw['metadata'];
    if (meta is! Map) return null;
    for (final m in [meta, meta['line'], meta['telegram'], meta['facebook'], meta['location']]) {
      if (m is! Map) continue;
      final lat = double.tryParse('${m['latitude'] ?? m['lat'] ?? ''}');
      final lng = double.tryParse('${m['longitude'] ?? m['lng'] ?? m['long'] ?? ''}');
      if (lat != null && lng != null) return (lat: lat, lng: lng, title: _str(m['title']) ?? _str(m['address']));
    }
    return null;
  }
}

/// Chat categories shown in the filter sheet (the web's tabs).
const kOmniCategories = [('friend', 'แชทส่วนตัว'), ('group', 'กลุ่ม'), ('official', 'บัญชีทางการ'), ('openchat', 'OpenChat')];

/// Bots a platform can use (NEXTX `allowedChatbotProviders`).
List<(String, String)> omniBotProviders(String platformId) => platformId == 'line'
    ? const [('line_oa', 'LINE OA (ตอบอัตโนมัติใน LINE OA Manager)'), ('kati', 'KATI Bot')]
    : const [('platform_native', 'บอทของแพลตฟอร์ม'), ('kati', 'KATI Bot')];

/// Label for a message kind without a body of its own (list preview, reply quote).
String omniKindLabel(String type) => switch (type) {
      'image' => '🖼️ รูปภาพ',
      'video' => '🎬 วิดีโอ',
      'audio' => '🎵 เสียง',
      'file' => '📎 ไฟล์',
      'sticker' => '😊 สติกเกอร์',
      'location' => '📍 ตำแหน่ง',
      'flex' || 'template' || 'imagemap' => '📋 การ์ดข้อความ',
      'coupon' => '🎟️ คูปอง',
      'postback' => '🔘 กดปุ่ม',
      _ => '💬 ข้อความ',
    };

/// Merges a page of messages (or one realtime message) into [current], keyed by id, oldest first.
/// A server copy replaces the optimistic one with the same `client_id`.
List<OmniMessage> omniMergeMessages(List<OmniMessage> current, Iterable<Map<String, dynamic>> incoming) {
  final byId = <String, OmniMessage>{for (final m in current) m.id: m};
  for (final raw in incoming) {
    final m = OmniMessage(raw);
    final cid = _str(raw['client_id']);
    if (cid != null) byId.remove(cid);
    if (m.id.isEmpty) continue;
    byId[m.id] = OmniMessage({...?byId[m.id]?.raw, ...raw});
  }
  final out = byId.values.toList()
    ..sort((a, b) {
      // Local (not yet sent) last.
      if (a.localState != null && b.localState == null) return 1;
      if (b.localState != null && a.localState == null) return -1;
      final ia = int.tryParse(a.id), ib = int.tryParse(b.id);
      if (ia != null && ib != null) return ia.compareTo(ib);
      final ta = a.at, tb = b.at;
      if (ta != null && tb != null) return ta.compareTo(tb);
      return 0;
    });
  return out;
}

// ---------------------------------------------------------------- routes / deep links

/// App routes (see `core/navigation/app_routes.dart`).
const kOmniRoute = '/omni-chat';
const kOmniChannelsRoute = '/omni-chat/channels';
String omniConversationRoute(String id, {String? focusMessageId}) =>
    focusMessageId == null ? '$kOmniRoute/${Uri.encodeComponent(id)}' : '$kOmniRoute/${Uri.encodeComponent(id)}?m=${Uri.encodeQueryComponent(focusMessageId)}';

/// Web link (`/social-platform?ch=&cv=` or the AI tools' `?channel=&conversation=`) → app route.
String omniRouteFromWeb(Uri uri, {String? linkId}) {
  final q = uri.queryParameters;
  final cv = _str(q['cv']) ?? _str(q['conversation']) ?? _str(q['conversation_id']) ?? (linkId != null && RegExp(r'^\d+$').hasMatch(linkId) ? linkId : null);
  if (cv != null) return omniConversationRoute(cv);
  final ch = _str(q['ch']) ?? _str(q['channel']);
  if (ch != null && ch != 'all') return Uri(path: kOmniRoute, queryParameters: {'ch': ch}).toString();
  return kOmniRoute;
}

/// Push data `{event: social_message, id: <conversation>}` → conversation id, or null.
String? omniPushConversation(Map<String, dynamic> data) {
  final event = '${data['event'] ?? ''}';
  final url = '${data['url'] ?? data['link_path'] ?? ''}';
  if (event != 'social_message' && !url.contains('social-platform')) return null;
  final u = Uri.tryParse(url.startsWith('/') ? 'http://x$url' : url);
  return _str(u?.queryParameters['cv']) ?? _str(data['link_id']) ?? _str(data['id']);
}

/// Omni pushes that are about the team, not a new customer message
/// (assigned to you, @mention in a note, SLA): their own notification slot,
/// and shown even while that chat is open.
const kOmniAlertEvents = {'social_assigned', 'social_note_mention', 'social_sla'};

bool omniPushIsAlert(Map<String, dynamic> data) {
  for (final k in const ['event', 'notify_event', 'link_extra', 'kind']) {
    if (kOmniAlertEvents.contains('${data[k] ?? ''}'.trim())) return true;
  }
  return false;
}

/// The conversation open on screen right now (the push banner for it is not shown).
class OmniOpenConversation {
  OmniOpenConversation._();
  static String? id;
}


// ---------------------------------------------------------------- help desk

const kOmniStatuses = [('open', 'เปิด'), ('pending', 'รอดำเนินการ'), ('closed', 'ปิดแล้ว')];

String omniStatusLabel(String status) => kOmniStatuses.firstWhere((s) => s.$1 == status, orElse: () => kOmniStatuses.first).$2;

/// Business help-desk settings (`GET /api/social/settings`).
class OmniDeskSettings {
  OmniDeskSettings(Map<String, dynamic> raw)
      : labels = [
          for (final l in (raw['labels'] is List ? raw['labels'] as List : const []))
            if (l is Map && '${l['name'] ?? ''}'.isNotEmpty) (name: '${l['name']}', color: _hex(l['color']))
            else if (l is String && l.isNotEmpty) (name: l, color: null),
        ],
        autoAssign = raw['auto_assign'] is Map && (raw['auto_assign'] as Map)['enabled'] == true,
        memberIds = [for (final m in (raw['auto_assign'] is Map && (raw['auto_assign'] as Map)['member_ids'] is List ? (raw['auto_assign'] as Map)['member_ids'] as List : const [])) '$m'],
        slaOn = raw['sla'] is Map && (raw['sla'] as Map)['enabled'] == true,
        slaMinutes = raw['sla'] is Map ? (int.tryParse('${(raw['sla'] as Map)['first_reply_minutes'] ?? ''}') ?? 15) : 15,
        closeReasons = [for (final r in (raw['close_reasons'] is List ? raw['close_reasons'] as List : const ['ขายได้', 'ไม่สนใจ', 'แก้ปัญหาแล้ว', 'อื่น ๆ'])) if ('$r'.trim().isNotEmpty) '$r'],
        hours = raw['business_hours'] is Map ? Map<String, dynamic>.from(raw['business_hours'] as Map) : const {},
        csat = raw['csat'] is Map ? Map<String, dynamic>.from(raw['csat'] as Map) : const {};

  final List<({String name, Color? color})> labels;
  final bool autoAssign;
  final List<String> memberIds;
  final bool slaOn;
  final int slaMinutes;
  final List<String> closeReasons;

  /// `{enabled, days:[1..7], start:'HH:MM', end:'HH:MM', message}`
  final Map<String, dynamic> hours;

  /// `{enabled, message, thanks}`
  final Map<String, dynamic> csat;

  Color? colorOf(String label) => labels.where((l) => l.name == label).firstOrNull?.color;

  static Color? _hex(dynamic v) {
    final s = '${v ?? ''}'.replaceFirst('#', '');
    final n = int.tryParse(s, radix: 16);
    return s.length == 6 && n != null ? Color(0xFF000000 | n) : null;
  }
}

/// Default label colours (the settings screen offers these).
const kOmniLabelColors = ['#EF4444', '#F59E0B', '#10B981', '#0EA5E9', '#6366F1', '#EC4899', '#64748B'];
