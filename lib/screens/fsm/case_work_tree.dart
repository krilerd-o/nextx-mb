/// Rows of a case's Workspace work, same order and depth as the web
/// (`workspaceLevels.buildFlatListWithDepth`): epics at 0, their tasks at 1,
/// children by `parent_id` below at any depth; tasks with no epic are roots;
/// orphans (parent not in the list) also start at 0.
class CaseWorkRow {
  CaseWorkRow({required this.item, required this.depth, required this.key, this.parentKey, this.hasChildren = false});
  final Map<String, dynamic> item;
  final int depth;

  /// `epic-<id>` / `<type>-<id>` (epic and task ids can be the same number).
  final String key;
  final String? parentKey;
  bool hasChildren;

  bool get isEpic => item['type'] == 'epic';
  String get type => '${item['type'] ?? 'task'}';
  String get id => '${item['id']}';
}

int? _n(Object? v) => v == null || '$v'.isEmpty ? null : int.tryParse('$v');

bool _same(Object? a, Object? b) {
  final x = _n(a), y = _n(b);
  return x != null && y != null && x == y;
}

String caseWorkRowKey(Map<String, dynamic> item) {
  final epic = '${item['type'] ?? ''}'.toLowerCase() == 'epic';
  final type = epic ? 'epic' : ('${item['type'] ?? ''}'.isEmpty ? 'task' : '${item['type']}'.toLowerCase());
  return '$type-${item['id']}';
}

/// Flat list of every row (with depth and parent key), web order.
List<CaseWorkRow> buildCaseWorkRows(List<Map<String, dynamic>> epics, List<Map<String, dynamic>> tasks) {
  final out = <CaseWorkRow>[];
  final added = <String>{};
  bool mark(Object? id, String kind) {
    final n = _n(id);
    if (n == null || n <= 0) return false;
    return added.add('$kind:$n');
  }

  Map<String, dynamic> asTask(Map<String, dynamic> t) => {...t, 'type': '${t['type'] ?? ''}'.isEmpty ? 'task' : t['type']};

  void addChildren(Map<String, dynamic> parent, String parentKey, int depth) {
    for (final t in tasks.where((t) => _same(t['parent_id'], parent['id']))) {
      if (!mark(t['id'], 't')) continue;
      final item = asTask(t);
      final key = caseWorkRowKey(item);
      out.add(CaseWorkRow(item: item, depth: depth, key: key, parentKey: parentKey));
      addChildren(item, key, depth + 1);
    }
  }

  for (final e in epics) {
    if (!mark(e['id'], 'e')) continue;
    final epic = {...e, 'type': 'epic'};
    final ek = caseWorkRowKey(epic);
    out.add(CaseWorkRow(item: epic, depth: 0, key: ek));
    for (final t in tasks.where((t) => _n(t['parent_id']) == null && _same(t['epic_id'], e['id']))) {
      if (!mark(t['id'], 't')) continue;
      final item = asTask(t);
      final key = caseWorkRowKey(item);
      out.add(CaseWorkRow(item: item, depth: 1, key: key, parentKey: ek));
      addChildren(item, key, 2);
    }
  }
  for (final t in tasks.where((t) => _n(t['parent_id']) == null && _n(t['epic_id']) == null)) {
    if (!mark(t['id'], 't')) continue;
    final item = asTask(t);
    final key = caseWorkRowKey(item);
    out.add(CaseWorkRow(item: item, depth: 0, key: key));
    addChildren(item, key, 1);
  }
  for (final t in tasks) {
    if (!mark(t['id'], 't')) continue;
    final item = asTask(t);
    final key = caseWorkRowKey(item);
    out.add(CaseWorkRow(item: item, depth: 0, key: key));
    addChildren(item, key, 1);
  }
  final parents = {for (final r in out) if (r.parentKey != null) r.parentKey!};
  for (final r in out) {
    r.hasChildren = parents.contains(r.key);
  }
  return out;
}

/// Open by default like the web: epics and task / bug / story; subtask and
/// checklist rows start folded.
Set<String> caseWorkDefaultExpanded(List<CaseWorkRow> rows) => {
      for (final r in rows)
        if (r.hasChildren && r.type != 'subtask' && r.type != 'checklist') r.key,
    };

/// Rows to show: every ancestor must be open (the web checks only the
/// direct parent, so a folded epic still showed its tasks' subtasks).
List<CaseWorkRow> visibleCaseWorkRows(List<CaseWorkRow> rows, Set<String> expanded) {
  final byKey = {for (final r in rows) r.key: r};
  bool open(CaseWorkRow r) {
    var p = r.parentKey;
    var guard = 0;
    while (p != null && guard++ < 64) {
      if (!expanded.contains(p)) return false;
      p = byKey[p]?.parentKey;
    }
    return true;
  }

  return [for (final r in rows) if (open(r)) r];
}

/// The child type the web's "+" button creates under a row.
String? caseWorkChildType(String type) => switch (type) {
      'epic' => 'task',
      'task' || 'bug' || 'story' => 'subtask',
      'subtask' => 'checklist',
      _ => null,
    };

/// A row is done when its status is a done column (or a checklist ticked).
bool caseWorkDone(Map<String, dynamic> item) {
  bool t(Object? v) => v == true || v == 1 || '$v' == '1' || '$v' == 'true';
  if ('${item['type']}' == 'checklist') return t(item['is_completed']);
  return t(item['status_is_done']) || t(item['is_completed']);
}
