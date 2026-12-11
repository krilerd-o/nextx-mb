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

// ───────────────────────────── mobile cards: filters, groups, next tasks

/// Today in Thailand (dates on the board are Thai calendar days).
DateTime caseWorkToday([DateTime? now]) {
  final t = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 7));
  return DateTime.utc(t.year, t.month, t.day);
}

DateTime? _day(Object? v) {
  final s = '${v ?? ''}'.trim();
  if (s.length < 10 || s == 'null') return null;
  final d = DateTime.tryParse(s.substring(0, 10));
  return d == null ? null : DateTime.utc(d.year, d.month, d.day);
}

/// The day a task is due: `due_date`, else its end date.
DateTime? caseWorkDueDay(Map<String, dynamic> item) => _day(item['due_date']) ?? _day(item['end_date']);

/// Due chip state: none / overdue (days late) / today / tomorrow / later.
({String kind, int days, DateTime? day}) caseWorkDue(Map<String, dynamic> item, {DateTime? now}) {
  final d = caseWorkDueDay(item);
  if (d == null) return (kind: 'none', days: 0, day: null);
  final diff = d.difference(caseWorkToday(now)).inDays;
  if (caseWorkDone(item)) return (kind: 'done', days: diff, day: d);
  if (diff < 0) return (kind: 'overdue', days: -diff, day: d);
  if (diff == 0) return (kind: 'today', days: 0, day: d);
  if (diff == 1) return (kind: 'tomorrow', days: 1, day: d);
  return (kind: 'later', days: diff, day: d);
}

/// High / highest get the flag (medium and below stay quiet on a phone).
bool caseWorkUrgent(Map<String, dynamic> item) {
  final p = '${item['priority'] ?? ''}'.toLowerCase();
  return p == 'high' || p == 'highest' || p == 'urgent';
}

/// Work filter chips: all / mine / open / overdue.
bool caseWorkMatches(Map<String, dynamic> item, String filter, {String? me, DateTime? now}) => switch (filter) {
      'mine' => me != null && me.isNotEmpty && '${item['assignee_id'] ?? ''}' == me,
      'open' => !caseWorkDone(item),
      'overdue' => caseWorkDue(item, now: now).kind == 'overdue',
      _ => true,
    };

bool caseWorkSearchHit(Map<String, dynamic> item, String q) {
  final s = q.trim().toLowerCase();
  if (s.isEmpty) return true;
  return '${item['title'] ?? ''}'.toLowerCase().contains(s) || '${item['item_no'] ?? ''}'.toLowerCase().contains(s);
}

/// One card of the work tab: an epic (or "งานอื่น" when [epic] is null) with
/// its top-level tasks; subtasks / checklists hang under each task.
class CaseWorkGroup {
  CaseWorkGroup({required this.epic, required this.tasks});
  final CaseWorkRow? epic;
  final List<CaseWorkRow> tasks;
  String get key => epic?.key ?? 'other';
}

/// Direct children of a row.
List<CaseWorkRow> caseWorkChildren(List<CaseWorkRow> rows, String key) => [for (final r in rows) if (r.parentKey == key) r];

/// Done / total of a row's direct children ("งานย่อย 1/2").
({int done, int total}) caseWorkChildCount(List<CaseWorkRow> rows, String key) {
  final c = caseWorkChildren(rows, key);
  return (done: c.where((r) => caseWorkDone(r.item)).length, total: c.length);
}

/// Groups by epic, then "งานอื่น" (tasks without an epic and orphans).
/// With a filter / search, a task stays when it or any row under it matches;
/// an epic card stays when one of its tasks does (or, with search only, its title).
List<CaseWorkGroup> caseWorkGroups(List<CaseWorkRow> rows, {String filter = 'all', String q = '', String? me, DateTime? now}) {
  bool hit(CaseWorkRow r) => caseWorkMatches(r.item, filter, me: me, now: now) && caseWorkSearchHit(r.item, q);
  final byParent = <String, List<CaseWorkRow>>{};
  for (final r in rows) {
    if (r.parentKey != null) byParent.putIfAbsent(r.parentKey!, () => []).add(r);
  }
  bool keep(CaseWorkRow r, [int guard = 0]) => hit(r) || (guard < 64 && (byParent[r.key] ?? const []).any((c) => keep(c, guard + 1)));
  final filtering = filter != 'all' || q.trim().isNotEmpty;
  final out = <CaseWorkGroup>[];
  final other = <CaseWorkRow>[];
  for (final r in rows) {
    if (r.parentKey != null) continue;
    if (r.isEpic) {
      final tasks = [for (final t in byParent[r.key] ?? const <CaseWorkRow>[]) if (!filtering || keep(t)) t];
      final epicHit = filter == 'all' && q.trim().isNotEmpty && caseWorkSearchHit(r.item, q);
      if (!filtering || tasks.isNotEmpty || epicHit) out.add(CaseWorkGroup(epic: r, tasks: epicHit && tasks.isEmpty ? (byParent[r.key] ?? const []) : tasks));
    } else if (!filtering || keep(r)) {
      other.add(r);
    }
  }
  if (other.isNotEmpty) out.add(CaseWorkGroup(epic: null, tasks: other));
  return out;
}

/// Done / total of an epic card (its tasks and everything under them, no checklists).
({int done, int total}) caseWorkGroupProgress(List<CaseWorkRow> rows, CaseWorkGroup g) {
  final byParent = <String, List<CaseWorkRow>>{};
  for (final r in rows) {
    if (r.parentKey != null) byParent.putIfAbsent(r.parentKey!, () => []).add(r);
  }
  var done = 0, total = 0;
  void walk(CaseWorkRow r, int guard) {
    if (r.type != 'checklist') {
      total++;
      if (caseWorkDone(r.item)) done++;
    }
    if (guard < 64) {
      for (final c in byParent[r.key] ?? const <CaseWorkRow>[]) {
        walk(c, guard + 1);
      }
    }
  }

  for (final t in g.tasks) {
    walk(t, 0);
  }
  return (done: done, total: total);
}

/// Work still to do (no epics, no checklist lines).
int caseWorkOpenCount(List<CaseWorkRow> rows) => rows.where((r) => !r.isEpic && r.type != 'checklist' && !caseWorkDone(r.item)).length;

const _prioRank = {'highest': 0, 'urgent': 0, 'high': 1, 'medium': 2, 'low': 3, 'lowest': 4};

/// "งานถัดไป": not done, nearest due first (no date last), then priority, then
/// board order. Epics and checklist lines are not tasks to pick up.
List<CaseWorkRow> caseWorkNext(List<CaseWorkRow> rows, {int count = 3}) {
  final open = [
    for (var i = 0; i < rows.length; i++)
      if (!rows[i].isEpic && rows[i].type != 'checklist' && !caseWorkDone(rows[i].item)) (i, rows[i]),
  ];
  open.sort((a, b) {
    final da = caseWorkDueDay(a.$2.item), db = caseWorkDueDay(b.$2.item);
    if (da != null && db != null && da != db) return da.compareTo(db);
    if ((da == null) != (db == null)) return da == null ? 1 : -1;
    final pa = _prioRank['${a.$2.item['priority'] ?? 'medium'}'] ?? 2, pb = _prioRank['${b.$2.item['priority'] ?? 'medium'}'] ?? 2;
    if (pa != pb) return pa.compareTo(pb);
    return a.$1.compareTo(b.$1);
  });
  return [for (final e in open.take(count)) e.$2];
}
