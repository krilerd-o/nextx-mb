part of 'api_client.dart';

/// Board codes, Camp rooms for boards, workspace cards in chat, HR attendance records
/// (NEXTX `feature/workspace-camp-hr`; every endpoint is additive).
extension WorkspaceCampApi on ApiClient {
  /// `GET /api/boards/code-availability` → `{available, normalized, suggestion}`.
  Future<Map<String, dynamic>> checkBoardCode(String code, {String? excludeId, String? base}) async =>
      _dataMap(await _send('GET', '/api/boards/code-availability', query: {
        'code': code,
        'exclude_id': ?excludeId,
        if (base != null && base.isNotEmpty) 'base': base,
      }));

  /// `GET /api/boards/:id/camp-room` → `{room|null, suggest_name}`.
  Future<Map<String, dynamic>> getBoardCampRoom(String boardId) async => _dataMap(await _send('GET', '/api/boards/$boardId/camp-room'));

  /// `POST /api/boards/:id/camp-room` — creates (or returns) the board's Camp room.
  /// [memberMode]: `selected` | `board` | `all`.
  Future<Map<String, dynamic>> createBoardCampRoom(String boardId, {String? name, String memberMode = 'board', List<int> memberIds = const []}) async =>
      _dataMap(await _send('POST', '/api/boards/$boardId/camp-room', data: {
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
        'member_mode': memberMode,
        'member_ids': memberIds,
      }));

  /// `GET /api/workspace/items/resolve?keys=` (≤ 50) → `{items: [...], statuses: {boardId: [...]}}`.
  Future<Map<String, dynamic>> resolveWorkspaceItems(List<String> keys) async =>
      _dataMap(await _send('GET', '/api/workspace/items/resolve', query: {'keys': keys.join(',')}));

  /// `GET /api/hr/attendance/records` → `{list, total, page, limit, summary, departments, date_from, date_to, today}`.
  Future<Map<String, dynamic>> getAttendanceRecords({
    required String from,
    required String to,
    String? status,
    String? department,
    List<String> userIds = const [],
    String? q,
    int page = 1,
    int limit = 50,
  }) async =>
      _dataMap(await _send('GET', '/api/hr/attendance/records', query: {
        'date_from': from,
        'date_to': to,
        if (status != null && status.isNotEmpty) 'status': status,
        if (department != null && department.isNotEmpty) 'department': department,
        if (userIds.isNotEmpty) 'user_ids': userIds.join(','),
        if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
        'page': '$page',
        'limit': '$limit',
      }));

  /// Excel/CSV of the same filters (all rows).
  Future<List<int>> downloadAttendanceRecords({
    required String from,
    required String to,
    String format = 'xlsx',
    String? status,
    String? department,
    String? q,
  }) {
    final query = Uri(queryParameters: {
      'format': format,
      'date_from': from,
      'date_to': to,
      if (status != null && status.isNotEmpty) 'status': status,
      if (department != null && department.isNotEmpty) 'department': department,
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
    }).query;
    return _downloadBytes('/api/hr/attendance/records/export?$query', receiveTimeout: const Duration(minutes: 2));
  }

  // ---- Camp 6Y: sidebar sections, files, clear room ----

  /// Thread read up to now (web "ทำเครื่องหมายว่าอ่านแล้ว" on a thread card).
  Future<void> markChatThreadRead(String roomId, String rootId) async => _send('POST', '/api/chat/rooms/$roomId/threads/$rootId/read');

  /// Follow / stop following a thread (no more reply notifications).
  Future<void> setChatThreadFollow(String roomId, String rootId, bool follow) async => _send(follow ? 'POST' : 'DELETE', '/api/chat/rooms/$roomId/threads/$rootId/follow');

  /// My sidebar config: `{sections:[{id,name,emoji,room_ids}], sort, expanded, collapsed_builtin, show_unreads}`.
  Future<Map<String, dynamic>> getChatSidebar() async => _dataMap(await _send('GET', '/api/chat/sidebar'));

  Future<Map<String, dynamic>> saveChatSidebar(Map<String, dynamic> cfg) async => _dataMap(await _send('PUT', '/api/chat/sidebar', data: cfg));

  /// Files across my conversations → `{list, next_cursor, total}`. Filters as the web Files page.
  Future<Map<String, dynamic>> listChatFiles({
    String? roomId,
    String? userId,
    bool mine = false,
    String kind = 'all',
    String q = '',
    String? from,
    String? to,
    String sort = 'new',
    String? cursor,
    int limit = 40,
  }) async =>
      _dataMap(await _send('GET', '/api/chat/files', query: {
        'room_id': ?roomId,
        'user_id': ?userId,
        if (mine) 'mine': '1',
        if (kind != 'all') 'kind': kind,
        if (q.trim().isNotEmpty) 'q': q.trim(),
        'from': ?from,
        'to': ?to,
        'sort': sort,
        'cursor': ?cursor,
        'limit': '$limit',
      }));

  /// What a clear would remove: `{messages, replies, files, pins, members, can_clear_all, room_type}`.
  Future<Map<String, dynamic>> chatClearPreview(String roomId, {String scope = 'me'}) async =>
      _dataMap(await _send('GET', '/api/chat/rooms/$roomId/clear-preview', query: {'scope': scope}));

  /// Clear a room: `me` hides the history for me, `all` (room admins) removes it for everyone.
  /// [confirm] is the room name (or "ล้าง" for a DM) — the server checks it too.
  Future<Map<String, dynamic>> clearChatRoom(String roomId, {required String scope, required String confirm}) async =>
      _dataMap(await _send('POST', '/api/chat/rooms/$roomId/clear', data: {'scope': scope, 'confirm': confirm}));
}

/// Calendar Sync (Google Calendar / Outlook) — `/api/calendar-sync`.
/// The app signs in through the system browser; the server sends it back to
/// `moainext://app/calendar-sync?setup=<id>` (or `?calendar_oauth_error=`).
extension CalendarSyncApi on ApiClient {
  /// `{google:{configured}, outlook:{configured}, enabled, is_admin, realtime_available}`.
  Future<Map<String, dynamic>> calendarSyncConfig() async => _dataMap(await _send('GET', '/api/calendar-sync/config'));

  /// My connected calendar accounts.
  Future<List<Map<String, dynamic>>> calendarSyncList() async {
    final d = _dataMap(await _send('GET', '/api/calendar-sync'));
    final list = d['list'];
    return list is List ? [for (final e in list) ?asStringKeyedMap(e)] : const [];
  }

  Future<Map<String, dynamic>> calendarSyncGet(String id) async => _dataMap(await _send('GET', '/api/calendar-sync/$id'));

  /// Starts sign-in for [provider] (`google` | `outlook`) → `{authUrl}`; `app: true` = come back to the app.
  /// [appCallback] `'session'` = signing in inside the app (returns to `moainext://calendar-oauth`).
  Future<Map<String, dynamic>> calendarSyncAuthStart(String provider, {String? reconnectId, String? loginHint, String? appCallback}) async =>
      _dataMap(await _send('POST', '/api/calendar-sync/$provider/auth-start', data: {
        'app': true,
        'connectionId': ?reconnectId,
        'loginHint': ?loginHint,
        'app_callback': ?appCallback,
      }));

  /// `PUT /:id/setup` — first save turns the account on and starts the import.
  Future<Map<String, dynamic>> calendarSyncSetup(String id, {required Map<String, dynamic> settings, required List<Map<String, dynamic>> sources}) async =>
      _dataMap(await _send('PUT', '/api/calendar-sync/$id/setup', data: {'settings': settings, 'sources': sources}));

  Future<Map<String, dynamic>> calendarSyncNow(String id) async => _dataMap(await _send('POST', '/api/calendar-sync/$id/sync-now'));
  Future<Map<String, dynamic>> calendarSyncPause(String id) async => _dataMap(await _send('POST', '/api/calendar-sync/$id/pause'));
  Future<Map<String, dynamic>> calendarSyncResume(String id) async => _dataMap(await _send('POST', '/api/calendar-sync/$id/resume'));

  /// Disconnects; [deleteActivities] also removes the activities that came from this calendar.
  Future<Map<String, dynamic>> calendarSyncDisconnect(String id, {bool deleteActivities = false}) async =>
      _dataMap(await _send('POST', '/api/calendar-sync/$id/disconnect', data: {'delete_activities': deleteActivities}));

  /// Events pulled beyond the account's range (endless recurring events): `{count, kept, until, sample}`.
  Future<Map<String, dynamic>> calendarSyncOutOfRange(String id) async => _dataMap(await _send('GET', '/api/calendar-sync/$id/out-of-range'));

  /// Removes them (only untouched ones that came from the calendar — restorable): `{removed, kept, until}`.
  Future<Map<String, dynamic>> calendarSyncPruneOutOfRange(String id) async => _dataMap(await _send('POST', '/api/calendar-sync/$id/prune-out-of-range'));

  /// `POST /:id/resync` — `refresh` re-applies the rules, `rebuild` re-imports from scratch.
  Future<Map<String, dynamic>> calendarSyncResync(String id, {String mode = 'refresh'}) async =>
      _dataMap(await _send('POST', '/api/calendar-sync/$id/resync', data: {'mode': mode}));

  /// Who did what to this account (owner or admin).
  Future<List<Map<String, dynamic>>> calendarSyncHistory(String id) async {
    final list = _dataMap(await _send('GET', '/api/calendar-sync/$id/history'))['list'];
    return list is List ? [for (final e in list) ?asStringKeyedMap(e)] : const [];
  }

  /// Admin: ask the owner to reconnect (429 when asked within the last hour).
  Future<Map<String, dynamic>> calendarSyncRemind(String id) async => _dataMap(await _send('POST', '/api/calendar-sync/$id/remind-reconnect'));

  /// Admin: every account in the business — `{list, total, summary}`; [status] `all|active|error|pending_setup|paused|syncing`.
  Future<Map<String, dynamic>> calendarSyncListAdmin({String? q, String? status, String? provider, int limit = 30, int offset = 0}) async =>
      _dataMap(await _send('GET', '/api/calendar-sync', query: {
        'all': '1',
        if ((q ?? '').trim().isNotEmpty) 'q': q!.trim(),
        if (status != null && status != 'all') 'status': status,
        if (provider != null && provider != 'all') 'provider': provider,
        'limit': '$limit',
        'offset': '$offset',
      }));

  /// Admin: turn calendar sync on / off for the whole business.
  Future<Map<String, dynamic>> calendarSyncSetBusinessEnabled(bool enabled) async =>
      _dataMap(await _send('PUT', '/api/calendar-sync/business-settings', data: {'enabled': enabled}));
}
