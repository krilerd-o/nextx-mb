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
}
