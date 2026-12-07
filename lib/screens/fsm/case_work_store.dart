import 'package:flutter/foundation.dart';

import '../../core/entity_display.dart';
import '../../core/workspace_models.dart';
import '../../services/api_client.dart';
import 'case_work_tree.dart';

/// A case's Workspace work, held by the case page so the overview (KPI, next
/// tasks), the work tab and the tab badge share one copy: switching tabs does
/// not load it again; pull-to-refresh and changes do.
class CaseWorkStore extends ChangeNotifier {
  CaseWorkStore({required this.api, required this.caseId});

  final ApiClient api;
  final String caseId;

  List<Map<String, dynamic>> epics = const [];
  List<Map<String, dynamic>> tasks = const [];
  List<CaseWorkRow> rows = const [];
  Map<String, dynamic> progress = const {};
  Map<String, String> users = const {};
  bool loading = true;
  bool loaded = false;
  Object? error;
  bool _disposed = false;
  Future<void>? _inFlight;

  /// Board statuses, per board (status sheet / swipe / tick).
  final Map<String, Future<List<WsStatus>>> _statuses = {};

  int get openCount => caseWorkOpenCount(rows);
  int get total => int.tryParse('${progress['total'] ?? ''}') ?? rows.where((r) => !r.isEpic).length;

  /// First load (no-op when already loaded or loading).
  Future<void> ensure() => loaded ? Future.value() : (_inFlight ?? reload());

  Future<void> reload() => _inFlight ??= _load().whenComplete(() => _inFlight = null);

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        api.getCaseWorkTree(caseId),
        users.isNotEmpty ? Future.value(const <Map<String, dynamic>>[]) : api.getUsersCached().catchError((_) => <Map<String, dynamic>>[]),
      ]);
      if (_disposed) return;
      final tree = r[0] as Map<String, dynamic>;
      final u = r[1] as List<Map<String, dynamic>>;
      epics = extractMapList(tree['epics']);
      tasks = extractMapList(tree['tasks']);
      rows = buildCaseWorkRows(epics, tasks);
      progress = tree['progress'] is Map ? Map<String, dynamic>.from(tree['progress'] as Map) : const {};
      if (u.isNotEmpty) users = {for (final x in u) '${x['id'] ?? x['user_id']}': userDisplayName(x)};
      error = null;
      loaded = true;
    } catch (e) {
      if (_disposed) return;
      // Keep what is on screen when a refresh fails; show the error only with nothing loaded.
      if (!loaded) error = e;
    }
    loading = false;
    _notify();
  }

  Future<List<WsStatus>> statusesFor(String boardId) => _statuses.putIfAbsent(
        boardId,
        () => api.getBoardStatuses(boardId).then(WsStatus.list).catchError((Object e) {
          _statuses.remove(boardId);
          throw e;
        }),
      );

  /// Replace one row's data (optimistic change / rollback: [next] is the
  /// whole item); progress follows locally until the next reload.
  void patch(String key, Map<String, dynamic> next) {
    final epic = key.startsWith('epic-');
    final id = '${next['id']}';
    if (epic) {
      epics = [for (final e in epics) '${e['id']}' == id ? next : e];
    } else {
      tasks = [for (final t in tasks) '${t['id']}' == id && caseWorkRowKey({...t, 'type': '${t['type'] ?? ''}'.isEmpty ? 'task' : t['type']}) == key ? next : t];
    }
    rows = buildCaseWorkRows(epics, tasks);
    // Same count as the server (`caseWorkGenerateService` progress): every task row, checklists included.
    if (tasks.isNotEmpty) {
      final done = tasks.where((t) => caseWorkDone({...t, 'type': t['type'] ?? 'task'})).length;
      progress = {...progress, 'total': tasks.length, 'done': done, 'percent': (done * 100 / tasks.length).round()};
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
