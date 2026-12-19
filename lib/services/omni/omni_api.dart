part of '../api_client.dart';

/// Omni Chat — NEXTX `/api/social/*` (customer chats on LINE / Facebook / Telegram), the same
/// endpoints as the web `/social-platform`. Needs the `social-platform` menu on the server.
extension OmniApi on ApiClient {
  /// `GET /api/menu-counts` → `counts['social-platform']` (unread customer messages of this business).
  Future<int> getOmniUnreadCount() async {
    final d = _dataMap(await _send('GET', '/api/menu-counts'));
    final c = d['counts'] is Map ? d['counts'] as Map : d;
    final v = c['social-platform'];
    return v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
  }

  // ---- channels

  Future<List<Map<String, dynamic>>> getOmniChannels() async => extractMapList(_dataMap(await _send('GET', '/api/social/channels'))['list']);

  Future<Map<String, dynamic>> getOmniChannel(String id) async => _dataMap(await _send('GET', '/api/social/channels/$id'));

  /// `{total_conversations, unread…, messages…}` (whatever the server counts).
  Future<Map<String, dynamic>> getOmniChannelStats(String id) async => _dataMap(await _send('GET', '/api/social/channels/$id/stats'));

  /// `POST /channels/:id/sync-now` → `{ok, …}` (pulls profiles / members / missed messages).
  Future<Map<String, dynamic>> omniSyncNow(String id) async => _dataMap(await _send('POST', '/api/social/channels/$id/sync-now'));

  Future<Map<String, dynamic>> omniTestConnection(String id) async => _dataMap(await _send('POST', '/api/social/channels/$id/test-connection'));

  Future<Map<String, dynamic>> omniHealthCheck(String id) async => _dataMap(await _send('POST', '/api/social/channels/$id/health-check'));

  /// `POST /channels/:id/sync-history` — fetch older messages / media of the last [sinceDays] days.
  Future<Map<String, dynamic>> omniSyncHistory(String id, {int sinceDays = 14, String mode = 'media'}) async =>
      _dataMap(await _send('POST', '/api/social/channels/$id/sync-history', data: {'since_days': sinceDays, 'mode': mode}));

  /// Store coupons that can still be used (`GET /api/commercial/store-coupons`).
  Future<List<Map<String, dynamic>>> getOmniCoupons() async {
    final d = _dataMap(await _send('GET', '/api/commercial/store-coupons'));
    final now = DateTime.now();
    return [
      for (final c in extractMapList(d['list'] ?? d['items']))
        if (c['is_active'] != false && c['is_active'] != 0 && (DateTime.tryParse('${c['ends_at'] ?? ''}')?.isAfter(now) ?? true)) c,
    ];
  }

  Future<List<Map<String, dynamic>>> getOmniSyncLogs(String id, {int limit = 10}) async =>
      extractMapList(_dataMap(await _send('GET', '/api/social/channels/$id/sync-logs', query: {'limit': '$limit'}))['list']);

  /// `{display_name, picture_url, basic_id}` of the LINE OA / bot.
  Future<Map<String, dynamic>> getOmniBotProfile(String id, {bool refresh = false}) async =>
      _dataMap(await _send('GET', '/api/social/channels/$id/bot-profile', query: {if (refresh) 'refresh': '1'}));

  // ---- conversations

  /// [channelId] `all` or a channel id. [filter] `unread|mine|unassigned`; with any of the paging /
  /// filter params the server answers `{list, total, counts, next_offset}` (older servers ignore them
  /// and send the whole list — the app filters the same way locally).
  Future<Map<String, dynamic>> getOmniConversations({String channelId = 'all', String? filter, String? platform, bool pinned = false, String? q, int? limit, int? offset, String? status, String? label, bool overdue = false, String? crmModule, String? crmId}) async {
    final d = _dataMap(await _send('GET', '/api/social/conversations', query: {
      'channel_id': channelId,
      if (filter != null && filter != 'all') 'filter': filter,
      'platform': ?platform,
      if (pinned) 'pinned': '1',
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      if (limit != null) 'limit': '$limit',
      if (offset != null && offset > 0) 'offset': '$offset',
      'status': ?status,
      'label': ?label,
      if (overdue) 'sla': 'overdue',
      'crm_module': ?crmModule,
      'crm_id': ?crmId,
    }));
    return {...d, 'list': extractMapList(d['list'])};
  }

  Future<Map<String, dynamic>> getOmniConversation(String id) async => _dataMap(await _send('GET', '/api/social/conversations/$id'));

  /// pinned, assigned_user_id / assigned_user_name, crm_related_module / _id / _label,
  /// crm_display_name, crm_picture_url, chatbot_enabled, chatbot_provider.
  Future<Map<String, dynamic>> patchOmniConversation(String id, Map<String, dynamic> patch) async =>
      _dataMap(await _send('PATCH', '/api/social/conversations/$id', data: patch));

  // ---- messages

  /// Oldest first. Opening the newest page marks the conversation read on the server.
  /// → `{list, has_more, before_id, unread_divider_before_id}`.
  /// [peek]: read without marking the conversation read (inbox preview).
  Future<Map<String, dynamic>> getOmniMessages(String conversationId, {int limit = 40, String? beforeId, String? focusMessageId, bool peek = false}) async {
    final d = _dataMap(await _send('GET', '/api/social/conversations/$conversationId/messages', query: {
      'limit': '$limit',
      'before_id': ?beforeId,
      'focus_message_id': ?focusMessageId,
      if (peek) 'peek': '1',
    }));
    return {...d, 'list': extractMapList(d['list'])};
  }

  /// Sends to the customer. → `{message, delivered, platform_error?}`. 4xx while the chatbot answers.
  /// [mentions] `[{user_id: 'U…', name}]` — LINE groups only; each `@name` must be in [content].
  Future<Map<String, dynamic>> sendOmniMessage(String conversationId, {String? content, int? fileId, String? imageUrl, String? replyToId, String? stickerPackageId, String? stickerId, List<Map<String, String>>? mentions}) async =>
      _dataMap(await _send('POST', '/api/social/conversations/$conversationId/messages', data: {
        if (content != null && content.isNotEmpty) 'content': content,
        'file_id': ?fileId,
        'image_url': ?imageUrl,
        if (replyToId != null) 'reply_to_message_id': int.tryParse(replyToId) ?? replyToId,
        'sticker_package_id': ?stickerPackageId,
        'sticker_id': ?stickerId,
        if (mentions != null && mentions.isNotEmpty) 'mentions': mentions,
      }));

  /// Upload one file to File Manager → its `file_id` (then [sendOmniMessage] with it).
  Future<int?> uploadOmniFile(MultipartFile file, {ProgressCallback? onSendProgress}) async {
    final res = await uploadFiles([file], onSendProgress: onSendProgress);
    final rows = extractMapList(res['list'] ?? res['files'] ?? res);
    if (rows.isEmpty) return null;
    final id = rows.first['id'] ?? rows.first['file_id'];
    return id is num ? id.toInt() : int.tryParse('${id ?? ''}');
  }

  Future<List<Map<String, dynamic>>> searchOmniInConversation(String conversationId, String q, {int limit = 50}) async =>
      extractMapList(_dataMap(await _send('GET', '/api/social/conversations/$conversationId/messages/search', query: {'q': q, 'limit': '$limit'}))['list']);

  /// Messages across conversations (≥ 2 characters).
  Future<List<Map<String, dynamic>>> searchOmni(String q, {String channelId = 'all', int limit = 30}) async =>
      extractMapList(_dataMap(await _send('GET', '/api/social/search', query: {'q': q, 'channel_id': channelId, 'limit': '$limit'}))['list']);

  /// Download media the platform keeps only for a while (LINE content API) into File Manager.
  Future<Map<String, dynamic>> hydrateOmniMedia(String conversationId, String messageId) async =>
      _dataMap(await _send('POST', '/api/social/conversations/$conversationId/messages/$messageId/hydrate-media'));

  Future<Map<String, dynamic>> hydrateOmniMediaBatch(String conversationId, List<String> messageIds) async =>
      _dataMap(await _send('POST', '/api/social/conversations/$conversationId/hydrate-media-batch', data: {
        'message_ids': [for (final id in messageIds) int.tryParse(id) ?? id],
        'limit': messageIds.length.clamp(1, 20),
      }));

  // ---- LINE groups

  Future<Map<String, dynamic>> getOmniMembers(String conversationId, {bool sync = false}) async {
    final d = _dataMap(await _send('GET', '/api/social/conversations/$conversationId/members', query: {if (sync) 'sync': '1'}));
    return {...d, 'list': extractMapList(d['list'])};
  }

  Future<void> setOmniMemberNickname(String conversationId, String lineUserId, String? nickname) async {
    final path = '/api/social/conversations/$conversationId/members/${Uri.encodeComponent(lineUserId)}/nickname';
    if (nickname == null || nickname.trim().isEmpty) {
      await _send('DELETE', path);
    } else {
      await _send('PATCH', path, data: {'nickname': nickname.trim()});
    }
  }

  /// 1:1 chat with one group member → the conversation id.
  Future<String?> openOmniDm(String conversationId, String lineUserId) async {
    final d = _dataMap(await _send('POST', '/api/social/conversations/$conversationId/open-dm', data: {'line_user_id': lineUserId}));
    final id = d['conversation_id'] ?? (d['conversation'] is Map ? (d['conversation'] as Map)['id'] : null);
    return id?.toString();
  }

  // ---- help desk

  /// Internal note (team only) with @mentions (user ids) → the note message.
  Future<Map<String, dynamic>> addOmniNote(String conversationId, String content, {List<String> mentions = const []}) async {
    final d = _dataMap(await _send('POST', '/api/social/conversations/$conversationId/notes', data: {
      'content': content,
      'mentions': [for (final m in mentions) int.tryParse(m) ?? m],
    }));
    return asStringKeyedMap(d['message']) ?? d;
  }

  Future<Map<String, dynamic>> getOmniSettings() async {
    final d = _dataMap(await _send('GET', '/api/social/settings'));
    return asStringKeyedMap(d['settings']) ?? d;
  }

  /// Owner / admin only. Any of `labels`, `auto_assign {enabled, member_ids}`, `sla {enabled, first_reply_minutes}`.
  Future<Map<String, dynamic>> saveOmniSettings(Map<String, dynamic> patch) async {
    final d = _dataMap(await _send('PUT', '/api/social/settings', data: patch));
    return asStringKeyedMap(d['settings']) ?? d;
  }

  /// Customer chats linked to one CRM record (Lead / Contact / Account page).
  Future<List<Map<String, dynamic>>> getOmniConversationsForRecord(String module, String id) async {
    final d = await getOmniConversations(crmModule: module, crmId: id, status: 'all', limit: 20);
    // Older servers ignore crm_*: keep only rows that really point at this record.
    return [
      for (final c in d['list'] as List<Map<String, dynamic>>)
        // `crm_via_member`: a group chat where a member linked to this record wrote.
        if (c['crm_via_member'] == true || ('${c['crm_related_module'] ?? ''}' == module && '${c['crm_related_id'] ?? ''}' == id)) c,
    ];
  }

  /// Help desk report → `{totals, agents, channels, close_reasons, per_day, sla_minutes}`.
  Future<Map<String, dynamic>> getOmniReport({int days = 7, String? channelId}) async =>
      _dataMap(await _send('GET', '/api/social/reports', query: {'days': '$days', if (channelId != null && channelId != 'all') 'channel_id': channelId}));

  /// Same change for many chats: status, close_reason, assigned_user_id / _name, labels_add / labels_remove, read.
  Future<int> bulkOmniConversations(List<String> ids, Map<String, dynamic> patch) async {
    final d = _dataMap(await _send('POST', '/api/social/conversations/bulk', data: {'ids': [for (final i in ids) int.tryParse(i) ?? i], ...patch}));
    return (d['updated'] as num?)?.toInt() ?? 0;
  }

  /// All messages (every channel) of the chats linked to one CRM record, newest first.
  Future<Map<String, dynamic>> getOmniCrmTimeline(String module, String id, {int limit = 50, String? before}) async {
    final d = _dataMap(await _send('GET', '/api/social/crm-timeline', query: {'crm_module': module, 'crm_id': id, 'limit': '$limit', 'before': ?before}));
    return {...d, 'list': extractMapList(d['list'])};
  }

  // ---- quick replies (AI knowledge `social_reply`; owner / admin edit)

  Future<Map<String, dynamic>> createOmniQuickReply(String title, String content) async =>
      _dataMap(await _send('POST', '/api/ai/knowledge', data: {'type': 'social_reply', 'title': title, 'content': content, 'is_active': true}));

  Future<Map<String, dynamic>> updateOmniQuickReply(String id, {String? title, String? content, bool? active}) async =>
      _dataMap(await _send('PUT', '/api/ai/knowledge/$id', data: {'title': ?title, 'content': ?content, 'is_active': ?active, 'type': 'social_reply'}));

  Future<void> deleteOmniQuickReply(String id) async => _send('DELETE', '/api/ai/knowledge/$id');

  // ---- AI and quick replies

  /// Ready replies the business keeps in AI knowledge (`type=social_reply`): `{id, title, content}`.
  Future<List<Map<String, dynamic>>> getOmniQuickReplies() async {
    final d = _dataMap(await _send('GET', '/api/ai/knowledge', query: {'type': 'social_reply'}));
    return [for (final r in extractMapList(d['items'] ?? d['list'])) if (r['is_active'] != false && r['is_active'] != 0) r];
  }

  /// Every quick reply, the turned-off ones too (management screen).
  Future<List<Map<String, dynamic>>> getOmniKnowledgeAll() async {
    final d = _dataMap(await _send('GET', '/api/ai/knowledge', query: {'type': 'social_reply'}));
    return extractMapList(d['items'] ?? d['list']);
  }

  /// One AI draft reply from the chat [context] (uses the business's `social_reply` guidance).
  Future<String> suggestOmniReply(String context, {String tone = 'professional', String language = 'th', String? instruction}) async {
    final d = _dataMap(await _send('POST', '/api/ai/suggest-reply', data: {
      'context': context,
      'tone': tone,
      'language': language,
      if (instruction != null && instruction.trim().isNotEmpty) 'instruction': instruction.trim(),
      'auto': true,
    }));
    return (d['reply'] ?? '').toString().trim();
  }

  /// 2–4 sentence summary of [text].
  Future<String> summarizeOmni(String text) async {
    final d = _dataMap(await _send('POST', '/api/ai/summarize', data: {'text': text, 'auto': true}));
    return (d['summary'] ?? '').toString().trim();
  }

  // ---- chat ↔ CRM (cases, member profiles)

  /// AI reads the chat and suggests cases to open. Needs AI "ขั้นตอนถัดไป" (`ai_next_action`);
  /// 403 when it is off, 402 out of credits. → `{suggestions, analyzed_messages, window}`.
  Future<Map<String, dynamic>> getOmniCaseSuggestions(Map<String, dynamic> body) async =>
      _dataMap(await _send('POST', '/api/ai/social-case-suggestions', data: body, options: Options(receiveTimeout: const Duration(seconds: 90))));

  /// Cases opened from this chat (that the user can see) with the chat messages each came from
  /// → `{list: [{id, case_no, case_name, case_status, message_ids, …}], hidden_count}`.
  Future<Map<String, dynamic>> getOmniConversationCases(String conversationId) async =>
      _dataMap(await _send('GET', '/api/social/conversations/$conversationId/cases'));

  /// Remember that [caseId] was opened from this chat (and from which messages). Idempotent.
  Future<Map<String, dynamic>> linkOmniConversationCase(String conversationId, String caseId, {List<String> messageIds = const [], String? suggestionKey, String? title}) async =>
      _dataMap(await _send('POST', '/api/social/conversations/$conversationId/cases', data: {
        'case_id': int.tryParse(caseId) ?? caseId,
        'message_ids': [for (final m in messageIds) int.tryParse(m) ?? m],
        'suggestion_key': ?suggestionKey,
        'title': ?title,
      }));

  /// Case opened from this chat with no contact picked → the server finds or creates the customer's
  /// Contact (+ Account), links them to the case and remembers them on the chat / member.
  /// → `{contact_id, contact_name, contact_created, account_id, account_name, account_created, conversation_linked}` or `{skipped}`.
  /// Account / Contact already bound to the chat (or to the sender of the chosen group messages).
  Future<Map<String, dynamic>> getOmniCaseCustomer(String conversationId, {List<String> messageIds = const []}) async =>
      _dataMap(await _send('GET', '/api/social/conversations/$conversationId/case-customer',
          query: messageIds.isEmpty ? null : {'message_ids': messageIds.join(',')}));

  Future<Map<String, dynamic>> ensureOmniCaseContact(String conversationId, String caseId, {List<String> messageIds = const []}) async =>
      _dataMap(await _send('POST', '/api/social/conversations/$conversationId/case-contact', data: {
        'case_id': int.tryParse(caseId) ?? caseId,
        'message_ids': [for (final m in messageIds) int.tryParse(m) ?? m],
      }));

  /// Phone / e-mail / company / position this person typed in the chat (pattern match + AI).
  Future<Map<String, dynamic>> getOmniMemberContact(String conversationId, {String? memberId}) async => _dataMap(await _send('POST', '/api/ai/social-member-contact',
      data: {'conversation_id': int.tryParse(conversationId) ?? conversationId, 'member_id': ?memberId}, options: Options(receiveTimeout: const Duration(seconds: 60))));

  /// CRM-side profile of one member (per channel): nickname, picture, note, tags, crm_links.
  Future<Map<String, dynamic>> getOmniMemberProfile(String conversationId, String memberId) async =>
      _dataMap(await _send('GET', '/api/social/conversations/$conversationId/members/${Uri.encodeComponent(memberId)}/profile'));

  /// Only the keys sent change: `nickname`, `custom_picture_url`, `note`, `tags`, `crm_link {module,id}`, `crm_unlink`.
  Future<Map<String, dynamic>> patchOmniMemberProfile(String conversationId, String memberId, Map<String, dynamic> patch) async =>
      _dataMap(await _send('PATCH', '/api/social/conversations/$conversationId/members/${Uri.encodeComponent(memberId)}/profile', data: patch));

  /// Newest cases of one Account → `(list, total)`.
  Future<({List<Map<String, dynamic>> list, int total})> getOmniAccountCases(String accountId, {int limit = 100}) async {
    final env = await _send('GET', '/api/entity/case', query: {
      'filter[related_account_id]': accountId,
      'sort': 'createdtime',
      'order': 'desc',
      'limit': '$limit',
      'omit_long_text': '1',
    });
    final data = env['data'];
    final list = extractMapList(data);
    final meta = data is Map && data['meta'] is Map ? data['meta'] as Map : const {};
    return (list: list, total: (meta['total'] as num?)?.toInt() ?? list.length);
  }
}
