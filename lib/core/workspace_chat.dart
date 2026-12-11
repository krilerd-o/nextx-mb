import 'dart:async';

import 'workspace_models.dart' show wsLinkKey, wsTitle;

/// Workspace items (Task / Epic) in Camp chat — same rules as the web:
/// - sent as "Code & Link" (`KEY`, `[CODE]: title`, URL), ≤ 50 per message
/// - shown as cards; one shared store batches lookups (50 ms, ≤ 50 keys per call),
///   keeps 200 items for 60 s, and tells every card when an item changes.

const wsShareChunk = 50;
const wsPriorities = ['highest', 'high', 'medium', 'low', 'lowest'];

class WsShareItem {
  const WsShareItem({required this.key, required this.title, required this.url, this.boardCode = ''});
  final String key;
  final String title;
  final String url;
  final String boardCode;

  String get code => boardCode.isNotEmpty ? boardCode : key.replaceFirst(RegExp(r'-\d+$'), '');
}

/// Web link of an item (`https://host/workspace/CODE-12`) from the server address.
String wsWebUrl(String apiBase, String key) {
  final u = Uri.tryParse(apiBase);
  if (u == null || !u.hasScheme) return key;
  return u.replace(path: '/workspace/$key', query: null).toString();
}

/// Rows (board / list items) → what we send, skipping rows without a key.
List<WsShareItem> wsShareItemsFromRows(List<Map<String, dynamic>> rows, {required String apiBase, String? boardCode}) {
  final out = <WsShareItem>[];
  final seen = <String>{};
  for (final r in rows) {
    final key = wsLinkKey(r, boardCode: boardCode);
    if (key.startsWith('#') || !seen.add(key)) continue;
    final code = '${r['board_code'] ?? boardCode ?? ''}';
    out.add(WsShareItem(key: key, title: wsTitle(r), url: wsWebUrl(apiBase, key), boardCode: code));
  }
  return out;
}

/// "KEY\n[CODE]: title\nURL" — the web's "Copy Key & Link".
String wsCodeLinkText(WsShareItem it) {
  final t = it.title.trim();
  return [it.key.trim(), if (t.isNotEmpty) '[${it.code}]: $t', it.url.trim()].where((s) => s.isNotEmpty).join('\n');
}

/// Message bodies: ≤ 50 items each, the note on the first one.
List<String> wsShareBodies(List<WsShareItem> items, {String note = ''}) {
  final out = <String>[];
  for (var i = 0; i < items.length; i += wsShareChunk) {
    final part = items.skip(i).take(wsShareChunk).map(wsCodeLinkText).join('\n\n');
    out.add(i == 0 && note.trim().isNotEmpty ? '${note.trim()}\n\n$part' : part);
  }
  return out;
}

/// Rooms linked to the items' boards first, keeping the given order otherwise.
List<Map<String, dynamic>> wsSortRoomsForItems(List<Map<String, dynamic>> rooms, List<WsShareItem> items) {
  final codes = items.map((e) => e.code.toUpperCase()).toSet();
  bool linked(Map<String, dynamic> r) => codes.contains('${r['linked_board_code'] ?? ''}'.toUpperCase());
  final a = rooms.where(linked).toList();
  final b = rooms.where((r) => !linked(r)).toList();
  return [...a, ...b];
}

// ---- card helpers ---------------------------------------------------------------

({String th, String arrow, int tone})? wsPriorityLook(String? p) => switch ((p ?? '').toLowerCase()) {
      'highest' => (th: 'สูงสุด', arrow: '⇈', tone: 3),
      'high' => (th: 'สูง', arrow: '↑', tone: 2),
      'medium' => (th: 'ปานกลาง', arrow: '=', tone: 1),
      'low' => (th: 'ต่ำ', arrow: '↓', tone: 0),
      'lowest' => (th: 'ต่ำสุด', arrow: '⇊', tone: 0),
      _ => null,
    };

String wsStatusLabel(Map<String, dynamic>? s) {
  if (s == null) return '';
  final th = '${s['label_th'] ?? ''}'.trim();
  return th.isNotEmpty ? th : '${s['name'] ?? ''}';
}

/// 'overdue' | 'soon' (≤ 2 days) | 'ok' | '' (no due / done).
String wsDueTone(String? due, String todayYmd, {bool done = false}) {
  if (due == null || due.length < 10 || done) return '';
  final d = DateTime.tryParse(due.substring(0, 10));
  final t = DateTime.tryParse(todayYmd.substring(0, 10));
  if (d == null || t == null) return '';
  final days = d.difference(t).inDays;
  if (days < 0) return 'overdue';
  if (days <= 2) return 'soon';
  return 'ok';
}

String wsFmtMinutes(num? min) {
  if (min == null) return '';
  final v = min.round().clamp(0, 1 << 31);
  final h = v ~/ 60, m = v % 60;
  return [if (h > 0) '$h ชม.', if (m > 0 || h == 0) '$m นาที'].join(' ');
}

const _thMonths = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];

/// "2026-12-20" → "20 ธ.ค. 26"
String wsFmtYmd(String? ymd) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(ymd ?? '');
  if (m == null) return ymd ?? '';
  return '${int.parse(m[3]!)} ${_thMonths[int.parse(m[2]!) - 1]} ${m[1]!.substring(2)}';
}

/// PUT body for one change (field → API name), with version + base like the board views.
/// [field]: status | priority | assignee | due. Null when nothing changes.
Map<String, dynamic>? wsEditBody(Map<String, dynamic> item, String field, Object? value) {
  final api = const {'status': 'status_id', 'priority': 'priority', 'assignee': 'assignee_id', 'due': 'due_date'}[field];
  if (api == null) return null;
  final Object? cur = switch (field) {
    'status' => (item['status'] as Map?)?['id'],
    'assignee' => (item['assignee'] as Map?)?['id'],
    'priority' => item['priority'],
    _ => item['due_date'],
  };
  Object? norm(Object? v) {
    if (v == null || v == '') return null;
    if (field == 'status' || field == 'assignee') return int.tryParse('$v');
    return '$v';
  }

  if (norm(cur) == norm(value)) return null;
  return {
    api: norm(value),
    if (item['version'] != null) 'version': item['version'],
    'base': {api: cur},
  };
}

/// Epic time logging goes through PUT epic (like the web); tasks POST a worklog.
Map<String, dynamic> wsEpicWorklogBody(Map<String, dynamic> item, int minutes, String note) => {
      'time_spent_minutes': ((item['time_spent_minutes'] as num?) ?? 0).toInt() + minutes,
      'worklog_time_spent': '${minutes}m',
      'work_description': note.trim(),
      if (item['version'] != null) 'version': item['version'],
    };

// ---- shared store ------------------------------------------------------------------

typedef WsFetcher = Future<Map<String, dynamic>> Function(List<String> keys);

class WsItemStore {
  WsItemStore({required this.fetcher, DateTime Function()? now, this.delay = const Duration(milliseconds: 50)}) : _now = now ?? DateTime.now;

  static const maxItems = 200;
  static const ttl = Duration(seconds: 60);

  final WsFetcher fetcher;
  final Duration delay;
  final DateTime Function() _now;
  final _cache = <String, ({Map<String, dynamic> item, DateTime at})>{}; // insertion-ordered → LRU
  final _statuses = <int, List<Map<String, dynamic>>>{};
  final _listeners = <String, Set<void Function()>>{};
  var _queue = <String, List<Completer<Map<String, dynamic>>>>{};
  Timer? _timer;

  Map<String, dynamic>? peek(String key) => _cache[key.toUpperCase()]?.item;

  bool isFresh(String key) {
    final e = _cache[key.toUpperCase()];
    return e != null && _now().difference(e.at) < ttl;
  }

  List<Map<String, dynamic>> statusesOf(Object? boardId) => _statuses[int.tryParse('$boardId') ?? -1] ?? const [];

  Future<Map<String, dynamic>> load(String key, {bool force = false}) {
    final k = key.toUpperCase();
    if (!force && isFresh(k)) return Future.value(_cache[k]!.item);
    final c = Completer<Map<String, dynamic>>();
    (_queue[k] ??= []).add(c);
    _timer ??= Timer(delay, _flush);
    return c.future;
  }

  /// Realtime board event → refetch the item if a card shows it (batched with others);
  /// otherwise only mark it stale. Returns the keys refetched.
  List<String> refreshRef({Object? boardId, String? kind, Object? id}) {
    final iid = int.tryParse('${id ?? ''}');
    if (iid == null) return const [];
    final bid = int.tryParse('${boardId ?? ''}');
    final want = kind == 'epic' ? 'epic' : 'task';
    final hits = <String>[];
    _cache.forEach((k, e) {
      final it = e.item;
      if (int.tryParse('${it['id'] ?? ''}') != iid) return;
      final b = it['board'];
      if (bid != null && b is Map && int.tryParse('${b['id'] ?? ''}') != bid) return;
      final ik = it['kind']?.toString();
      if (kind != null && ik != null && ik != want) return;
      hits.add(k);
    });
    final loaded = <String>[];
    for (final k in hits) {
      if (_listeners[k]?.isNotEmpty ?? false) {
        loaded.add(k);
        load(k, force: true).catchError((_) => <String, dynamic>{});
      } else {
        final e = _cache[k]!;
        _cache[k] = (item: e.item, at: DateTime.fromMillisecondsSinceEpoch(0));
      }
    }
    return loaded;
  }

  void put(String key, Map<String, dynamic> patch) {
    final k = key.toUpperCase();
    _touch(k, {...?_cache[k]?.item, ...patch});
    _emit(k);
  }

  VoidCallback0 subscribe(String key, void Function() fn) {
    final k = key.toUpperCase();
    (_listeners[k] ??= {}).add(fn);
    return () => _listeners[k]?.remove(fn);
  }

  void clear() {
    _cache.clear();
    _statuses.clear();
  }

  void _touch(String k, Map<String, dynamic> item) {
    _cache.remove(k);
    _cache[k] = (item: item, at: _now());
    while (_cache.length > maxItems) {
      _cache.remove(_cache.keys.first);
    }
  }

  void _emit(String k) {
    for (final fn in [...?_listeners[k]]) {
      fn();
    }
  }

  Future<void> _flush() async {
    _timer = null;
    final batch = _queue;
    _queue = {};
    final keys = batch.keys.toList();
    for (var i = 0; i < keys.length; i += wsShareChunk) {
      final part = keys.skip(i).take(wsShareChunk).toList();
      try {
        final res = await fetcher(part);
        final st = res['statuses'];
        if (st is Map) {
          st.forEach((bid, list) {
            final id = int.tryParse('$bid');
            if (id != null && list is List) _statuses[id] = list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          });
        }
        final byKey = <String, Map<String, dynamic>>{};
        for (final it in (res['items'] as List? ?? const [])) {
          if (it is Map) byKey['${it['key']}'.toUpperCase()] = Map<String, dynamic>.from(it);
        }
        for (final k in part) {
          final item = byKey[k] ?? {'key': k, 'error': 'not_found'};
          _touch(k, item);
          for (final c in batch[k]!) {
            if (!c.isCompleted) c.complete(item);
          }
          _emit(k);
        }
      } catch (e) {
        for (final k in part) {
          for (final c in batch[k]!) {
            if (!c.isCompleted) c.completeError(e);
          }
        }
      }
    }
  }
}

typedef VoidCallback0 = void Function();
