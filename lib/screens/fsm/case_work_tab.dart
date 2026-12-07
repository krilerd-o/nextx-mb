import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../core/workspace_models.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import '../workspace/task_detail_screen.dart';
import '../workspace/workspace_item_form.dart';
import 'case_work_cards.dart';
import 'case_work_generate_screen.dart';
import 'case_work_store.dart';
import 'case_work_tree.dart';
import 'service_more.dart' show pickWorkspaceBoard;

/// The case's Workspace work on a phone: a progress header, filter chips
/// (ทั้งหมด / ของฉัน / ยังไม่เสร็จ / เลยกำหนด), then one card per Epic with
/// its tasks (status circle, due chip, assignee; subtasks folded into a chip)
/// and "+ เพิ่มงาน" typed in place. Tap opens a task, swipe right marks it
/// done, long-press opens its actions. Same data and actions as the web's
/// work box (`CaseWorkRelationBox`): create / template / link / duplicate / unlink.
class CaseWorkPanel extends StatefulWidget {
  const CaseWorkPanel({
    super.key,
    required this.caseId,
    required this.row,
    required this.canEdit,
    this.store,
    this.initialFilter = 'all',
    this.now,
  });

  final String caseId;
  final Map<String, dynamic> row;
  final bool canEdit;

  /// The case page's copy of the work (shared with the overview / badge);
  /// without it the panel loads its own.
  final CaseWorkStore? store;

  /// all / mine / open / overdue (the KPI card opens "ยังไม่เสร็จ").
  final String initialFilter;

  /// Clock for the due chips (tests).
  final DateTime? now;

  @override
  State<CaseWorkPanel> createState() => CaseWorkPanelState();
}

class CaseWorkPanelState extends State<CaseWorkPanel> {
  CaseWorkStore? _own;
  late String _filter = widget.initialFilter;
  final _q = TextEditingController();
  bool _busy = false;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  CaseWorkStore get _store => widget.store ?? (_own ??= CaseWorkStore(api: _api, caseId: widget.caseId));
  List<CaseWorkRow> get _rows => _store.rows;
  List<Map<String, dynamic>> get _epics => _store.epics;
  List<Map<String, dynamic>> get _tasks => _store.tasks;
  Map<String, String> get _users => _store.users;
  String? get _me => context.read<AppConfig>().session.userId;

  @override
  void initState() {
    super.initState();
    _store.ensure();
  }

  @override
  void didUpdateWidget(CaseWorkPanel old) {
    super.didUpdateWidget(old);
    if (old.initialFilter != widget.initialFilter) _filter = widget.initialFilter;
  }

  @override
  void dispose() {
    _own?.dispose();
    _q.dispose();
    super.dispose();
  }

  Future<void> reload() => _store.reload();

  void _snack(String m, {SnackBarAction? action}) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m), action: action));

  // ── create
  Future<void> _create(String kind) async {
    if (_busy) return;
    setState(() => _busy = true);
    Map<String, dynamic>? ensured;
    try {
      ensured = await _api.ensureCaseWork(widget.caseId);
    } catch (e) {
      if (e is! ApiEnvelopeException || e.errorCode != 'SERVICE_BOARD_DISABLED') {
        if (mounted) {
          setState(() => _busy = false);
          _snack(tr(formatApiError(e)));
        }
        return;
      }
    }
    if (!mounted) return;
    var boardId = '${ensured?['board_id'] ?? ''}';
    var boardName = '${ensured?['board_name'] ?? ''}';
    var boardCode = '${ensured?['board_code'] ?? ''}';
    if (boardId.isEmpty || boardId == 'null') {
      // No service board in this business: pick one, like the web's board field.
      setState(() => _busy = false);
      final b = await pickWorkspaceBoard(context, title: tr('เลือกบอร์ด'));
      if (b == null || !mounted) return;
      boardId = '${b.id}';
      boardName = b.name;
      boardCode = b.code;
      setState(() => _busy = true);
    }
    final epicId = ensured?['epic_id'];
    if (ensured?['created_epic'] == true || ensured?['created_board'] == true) await reload();
    if (!mounted) return;
    await _openForm(
      board: {'id': boardId, 'name': boardName, 'code': boardCode},
      kind: kind,
      initial: {if (kind != 'epic' && epicId != null) 'epic_id': '$epicId'},
    );
  }

  Future<void> _addChild(CaseWorkRow r) async {
    final type = caseWorkChildType(r.type);
    if (type == null) return;
    final board = {'id': '${r.item['board_id']}', 'name': r.item['board_name'], 'code': r.item['board_code']};
    if (r.isEpic) {
      await _openForm(board: board, kind: 'task', initial: {'epic_id': r.id, 'type': type});
    } else {
      await _openForm(board: board, kind: 'task', parent: r.item, initial: {'type': type});
    }
  }

  Future<void> _openForm({required Map<String, dynamic> board, required String kind, Map<String, dynamic>? parent, Map<String, dynamic> initial = const {}}) async {
    try {
      final statuses = await _store.statusesFor('${board['id']}');
      if (!mounted) return;
      setState(() => _busy = false);
      bool on(Map<String, dynamic> m) => '${m['board_id']}' == '${board['id']}';
      final saved = await nxPush<Map<String, dynamic>>(
        context,
        WorkspaceItemFormScreen(
          board: board,
          statuses: statuses,
          epics: [for (final e in _epics) if (on(e)) {...e, '_kind': 'epic'}],
          tasks: [for (final t in _tasks) if (on(t)) t],
          kind: kind,
          parent: parent,
          users: _users,
          initial: initial,
          extraBody: {'case_id': int.tryParse(widget.caseId) ?? widget.caseId},
        ),
      );
      if (saved != null && mounted) {
        HapticFeedback.mediumImpact();
        await reload();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _snack(tr(formatApiError(e)));
      }
    }
  }

  Future<void> _fromTemplate() async {
    final r = await nxPush<Map<String, dynamic>>(context, CaseWorkGenerateScreen(caseId: widget.caseId, row: widget.row));
    if (r != null && mounted) await reload();
  }

  // ── row actions
  Future<void> _open(CaseWorkRow r) async {
    await nxPush<void>(context, TaskDetailScreen(task: {...r.item, if (r.isEpic) '_kind': 'epic'}));
    if (mounted) await reload();
  }

  Future<void> _duplicate(CaseWorkRow r) async {
    final it = r.item;
    String? day(Object? v) => v == null || '$v'.isEmpty ? null : '$v'.substring(0, '$v'.length < 10 ? '$v'.length : 10);
    setState(() => _busy = true);
    try {
      var description = it['description'];
      // The lite tree has only a preview: copy the full description like the web.
      if (it['fields_lite'] == true || it['has_description'] == true || description == null) {
        final full = await _api.getWorkspaceItem('${it['board_id']}', 'task', r.id);
        description = full?['description'] ?? description ?? '';
      }
      await _api.createWorkspaceItem('${it['board_id']}', 'task', {
        'title': '${'${it['title'] ?? ''}'.trim()} ${tr('(สำเนา)')}',
        'description': description ?? '',
        'type': r.type,
        'epic_id': it['epic_id'],
        'parent_id': it['parent_id'],
        'status_id': it['status_id'],
        'priority': it['priority'] ?? 'medium',
        'assignee_id': it['assignee_id'],
        'reporter_id': it['reporter_id'],
        'start_date': day(it['start_date']),
        'end_date': day(it['end_date']),
        'due_date': day(it['due_date']),
        'case_id': int.tryParse(widget.caseId) ?? widget.caseId,
      });
      HapticFeedback.mediumImpact();
      await reload();
    } catch (e) {
      _snack('${tr('ทำซ้ำงานไม่สำเร็จ')} · ${tr(formatApiError(e))}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  int _descendants(CaseWorkRow r) {
    var n = 0;
    void walk(String key) {
      for (final c in _rows.where((x) => x.parentKey == key)) {
        n++;
        walk(c.key);
      }
    }

    walk(r.key);
    return n;
  }

  Future<void> _unlink(CaseWorkRow r, String scope) async {
    final title = '${r.item['title'] ?? ''}';
    final count = _descendants(r) + 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('case-work-unlink-dialog'),
        title: Text(tr('ยกเลิกการผูกกับเคส')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(scope == 'set'
              ? '${tr('ถอน')} «$title» ${tr('และงานย่อยใต้รายการนี้ รวม')} $count ${tr('รายการ ออกจากเคสนี้')}'
              : '${tr('ถอน')} «$title» ${tr('ออกจากเคสนี้ งานย่อยที่อยู่ใต้รายการนี้ยังผูกกับเคสอยู่')}'),
          const SizedBox(height: 8),
          Text(
            tr('งานใน Workspace ไม่ถูกลบ ผูกกลับได้ภายหลังจากปุ่ม «ผูกข้อมูล» · ชั่วโมงของรายการที่ถอนจะไม่นับในเวลาทำงานจริงของเคสนี้'),
            style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('case-work-unlink-ok'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ยกเลิกการผูก'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final res = await _api.unlinkCaseWork(widget.caseId, kind: r.isEpic ? 'epic' : 'task', id: r.id, scope: scope);
      final trash = [for (final t in (res['trash_ids'] is List ? res['trash_ids'] as List : const [])) '$t'];
      await reload();
      _snack(
        '${tr('ยกเลิกการผูกแล้ว')} · $title',
        action: trash.isEmpty
            ? null
            : SnackBarAction(
                label: tr('เลิกทำ'),
                onPressed: () async {
                  try {
                    await _api.restoreWorkspaceTrashBulk(trash);
                    await reload();
                  } catch (e) {
                    _snack(tr(formatApiError(e)));
                  }
                },
              ),
      );
    } catch (e) {
      _snack('${tr('ยกเลิกการผูกไม่สำเร็จ')} · ${tr(formatApiError(e))}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _link() async {
    final picked = await showModalBottomSheet<List<Map<String, dynamic>>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CaseWorkLinkSheet(
        linked: {for (final r in _rows) r.key},
        caseId: widget.caseId,
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() => _busy = true);
    var failed = 0;
    for (final it in picked) {
      try {
        await _api.linkWorkspaceItemToCase('${it['board_id']}', '${it['type']}' == 'epic' ? 'epic' : 'task', '${it['id']}', widget.caseId);
      } catch (_) {
        failed++;
      }
    }
    await reload();
    if (mounted) {
      setState(() => _busy = false);
      _snack(failed == 0 ? '${tr('ผูกงานแล้ว')} ${picked.length} ${tr('รายการ')}' : '${tr('ผูกไม่สำเร็จ')} $failed ${tr('รายการ')}');
    }
  }

  // ── quick add in an epic card
  Future<bool> _quickAdd(CaseWorkRow epic, String title) async {
    final board = '${epic.item['board_id'] ?? ''}';
    try {
      final statuses = await _store.statusesFor(board);
      final start = statuses.where((s) => s.isInitial).firstOrNull ?? statuses.where((s) => !s.isTerminal).firstOrNull ?? statuses.firstOrNull;
      if (start == null) throw StateError(tr('บอร์ดนี้ยังไม่มีสถานะ'));
      await _api.createWorkspaceItem(board, 'task', {
        ...wsQuickAddBody(title: title, statusId: start.id, me: _me),
        'epic_id': int.tryParse(epic.id) ?? epic.id,
        'case_id': int.tryParse(widget.caseId) ?? widget.caseId,
      });
      HapticFeedback.mediumImpact();
      await reload();
      return true;
    } catch (e) {
      _snack('${tr('เพิ่มงานไม่สำเร็จ')} · ${tr(formatApiError(e))}');
      return false;
    }
  }

  Future<void> _quickMore(CaseWorkRow epic, String title) async {
    setState(() => _busy = true);
    await _openForm(
      board: {'id': '${epic.item['board_id']}', 'name': epic.item['board_name'], 'code': epic.item['board_code']},
      kind: 'task',
      initial: {'epic_id': epic.id, if (title.isNotEmpty) 'title': title},
    );
    if (mounted && _busy) setState(() => _busy = false);
  }

  // ── long-press actions
  Future<void> _menu(CaseWorkRow r) async {
    final cs = Theme.of(context).colorScheme;
    final childType = caseWorkChildType(r.type);
    final it = r.item;
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          key: const ValueKey('case-work-actions'),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('${it['title'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            ),
            ListTile(key: const ValueKey('case-work-act-open'), leading: const Icon(NxI.pencilSimple), title: Text(tr('เปิดรายละเอียด / แก้ไข')), onTap: () => Navigator.pop(ctx, 'open')),
            if (childType != null)
              ListTile(key: const ValueKey('case-work-act-child'), leading: const Icon(NxI.plus), title: Text('${tr('เพิ่ม')} ${tr(wsTypeStyle(childType).label)}'), onTap: () => Navigator.pop(ctx, 'child')),
            if (!r.isEpic && '${it['board_id'] ?? ''}'.isNotEmpty)
              ListTile(key: const ValueKey('case-work-act-dup'), leading: const Icon(NxI.copySimple), title: Text(tr('ทำซ้ำ')), onTap: () => Navigator.pop(ctx, 'dup')),
            const Divider(height: 8),
            ListTile(
              key: const ValueKey('case-work-act-unlink'),
              leading: Icon(NxI.unlink, color: cs.error),
              title: Text(tr('ยกเลิกการผูกเฉพาะรายการนี้'), style: TextStyle(color: cs.error)),
              onTap: () => Navigator.pop(ctx, 'unlink'),
            ),
            if (r.hasChildren)
              ListTile(
                key: const ValueKey('case-work-act-unlink-set'),
                leading: Icon(NxI.unlink, color: cs.error),
                title: Text(tr('ยกเลิกการผูกทั้งชุด'), style: TextStyle(color: cs.error)),
                onTap: () => Navigator.pop(ctx, 'unlink-set'),
              ),
          ]),
        ),
      ),
    );
    if (!mounted) return;
    switch (v) {
      case 'open':
        await _open(r);
      case 'child':
        await _addChild(r);
      case 'dup':
        await _duplicate(r);
      case 'unlink':
        await _unlink(r, 'item');
      case 'unlink-set':
        await _unlink(r, 'set');
    }
  }

  // ── + สร้าง: Epic / Task / template / link, as big choices
  Future<void> _createSheet() async {
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final cs = theme.colorScheme;
        Widget opt(String key, String value, IconData icon, Color color, String title, String sub) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  key: ValueKey(key),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => Navigator.pop(ctx, value),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
                        child: Icon(icon, color: color, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(tr(title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                          Text(tr(sub), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
            );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.only(bottom: 12, left: 4), child: Text(tr('เพิ่มงานให้เคสนี้'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
              opt('case-work-create-task', 'task', NxI.checkSquare, const Color(0xFF3B82F6), 'สร้าง Task', 'งานหนึ่งชิ้น อยู่ใต้ Epic ของเคส'),
              opt('case-work-create-epic', 'epic', NxI.lightning, const Color(0xFF8B5CF6), 'สร้าง Epic', 'กลุ่มงานใหญ่ ที่มีหลาย Task'),
              opt('case-work-template', 'template', NxI.listChecks, const Color(0xFF14B8A6), 'สร้างจากเทมเพลท', 'สร้างชุดงานทั้งหมดในครั้งเดียว'),
              opt('case-work-link', 'link', NxI.link, const Color(0xFFF59E0B), 'ผูกงานที่มีอยู่', 'เลือกงานจากบอร์ดมาผูกกับเคสนี้'),
            ]),
          ),
        );
      },
    );
    if (!mounted) return;
    switch (v) {
      case 'task' || 'epic':
        await _create(v!);
      case 'template':
        await _fromTemplate();
      case 'link':
        await _link();
    }
  }

  // ── UI
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: _store, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = _store;
    final total = int.tryParse('${s.progress['total'] ?? 0}') ?? 0;
    final done = int.tryParse('${s.progress['done'] ?? 0}') ?? 0;
    final pct = int.tryParse('${s.progress['percent'] ?? 0}') ?? 0;
    final now = widget.now;
    final me = _me;
    final groups = caseWorkGroups(_rows, filter: _filter, q: _q.text, me: me, now: now);
    final work = [for (final r in _rows) if (!r.isEpic && r.type != 'checklist') r];
    int count(String f) => work.where((r) => caseWorkMatches(r.item, f, me: me, now: now)).length;
    final filtering = _filter != 'all' || _q.text.trim().isNotEmpty;

    final header = Container(
      key: const ValueKey('case-work'),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
      decoration: BoxDecoration(color: theme.cardColor, borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          // Progress ring: done / total of every task row (same count as the web).
          SizedBox(
            width: 46,
            height: 46,
            child: Stack(alignment: Alignment.center, children: [
              CircularProgressIndicator(value: total == 0 ? 0 : done / total, strokeWidth: 5, backgroundColor: cs.surfaceContainerHighest, color: const Color(0xFF10B981), strokeCap: StrokeCap.round),
              Text('$pct%', style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800)),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(tr('งาน'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                Container(
                  key: const ValueKey('case-work-count'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                  decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(99)),
                  child: Text(s.loading && !s.loaded ? '…' : '${work.length}', style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
              ]),
              Text(
                total == 0 ? tr('ยังไม่มีงาน') : '${tr('เสร็จ')} $done/$total · $pct%',
                key: const ValueKey('case-work-progress'),
                style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
              ),
            ]),
          ),
          if (_busy) const Padding(padding: EdgeInsets.only(right: 8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
          if (widget.canEdit)
            FilledButton.tonalIcon(
              key: const ValueKey('case-work-create'),
              onPressed: _busy ? null : _createSheet,
              style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 12)),
              icon: const Icon(NxI.plus, size: 18),
              label: Text(tr('สร้าง')),
            ),
        ]),
        if (s.loaded && work.isNotEmpty) ...[
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final f in const [('all', 'ทั้งหมด'), ('mine', 'ของฉัน'), ('open', 'ยังไม่เสร็จ'), ('overdue', 'เลยกำหนด')])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: ValueKey('case-work-filter-${f.$1}'),
                    label: Text('${tr(f.$2)} ${count(f.$1)}'),
                    selected: _filter == f.$1,
                    visualDensity: VisualDensity.compact,
                    selectedColor: f.$1 == 'overdue' ? const Color(0xFFE11D48).withValues(alpha: 0.16) : null,
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      setState(() => _filter = f.$1);
                    },
                  ),
                ),
            ]),
          ),
          if (work.length > 12) ...[
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('case-work-search'),
              controller: _q,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(NxI.magnifyingGlass, size: 18),
                hintText: tr('ค้นหางานในเคสนี้…'),
                suffixIcon: _q.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: tr('ล้าง'),
                        icon: const Icon(NxI.x, size: 16),
                        onPressed: () => setState(_q.clear),
                      ),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ],
      ]),
    );

    Widget body;
    if (s.loading && !s.loaded) {
      body = const Padding(padding: EdgeInsets.all(16), child: NxSkeletonRows(count: 4));
    } else if (s.error != null && !s.loaded) {
      body = _note(context, NxI.warningCircle, tr(formatApiError(s.error!)), action: TextButton(key: const ValueKey('case-work-retry'), onPressed: reload, child: Text(tr('ลองใหม่'))), error: true);
    } else if (_rows.isEmpty) {
      body = _note(
        context,
        NxI.kanban,
        tr('ยังไม่มีงานที่ผูกกับเคสนี้'),
        sub: widget.canEdit ? tr('สร้างงาน สร้างจากเทมเพลท หรือผูกงานที่มีอยู่') : null,
        action: widget.canEdit ? FilledButton.icon(key: const ValueKey('case-work-empty-create'), onPressed: _createSheet, icon: const Icon(NxI.plus, size: 18), label: Text(tr('เพิ่มงาน'))) : null,
      );
    } else if (groups.isEmpty) {
      body = _note(
        context,
        NxI.funnel,
        tr(_filter == 'overdue' ? 'ไม่มีงานที่เลยกำหนด' : (_filter == 'mine' ? 'ไม่มีงานของคุณในเคสนี้' : 'ไม่พบงานตามตัวกรอง')),
        action: TextButton(
          key: const ValueKey('case-work-filter-reset'),
          onPressed: () => setState(() {
            _filter = 'all';
            _q.clear();
          }),
          child: Text(tr('ดูทั้งหมด')),
        ),
      );
    } else {
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final g in groups)
          CaseWorkEpicCard(
            key: ValueKey('case-work-card-${g.key}'),
            store: s,
            group: g,
            canEdit: widget.canEdit,
            onOpen: _open,
            onMenu: _menu,
            onQuickAdd: _quickAdd,
            onMoreDetail: _quickMore,
            filtering: filtering,
            now: now,
          ),
        if (widget.canEdit)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              tr('แตะเพื่อเปิด · ปัดขวาเพื่อทำเสร็จ · กดค้างเพื่อดูคำสั่ง'),
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [header, const SizedBox(height: 12), body]);
  }

  Widget _note(BuildContext context, IconData icon, String text, {String? sub, Widget? action, bool error = false}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
      decoration: BoxDecoration(color: theme.cardColor, borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55))),
      child: Column(children: [
        Icon(icon, size: 28, color: error ? cs.error : cs.onSurfaceVariant),
        const SizedBox(height: 6),
        Text(text, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: error ? cs.error : cs.onSurfaceVariant)),
        if (sub != null) Text(sub, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        if (action != null) ...[const SizedBox(height: 8), action],
      ]),
    );
  }
}

/// "ผูกงานที่มีอยู่": search Workspace items, pick several (web `CaseWorkLinkModal`).
class _CaseWorkLinkSheet extends StatefulWidget {
  const _CaseWorkLinkSheet({required this.linked, required this.caseId});
  final Set<String> linked;
  final String caseId;
  @override
  State<_CaseWorkLinkSheet> createState() => _CaseWorkLinkSheetState();
}

class _CaseWorkLinkSheetState extends State<_CaseWorkLinkSheet> {
  final _q = TextEditingController();
  String _type = '';
  List<Map<String, dynamic>>? _list;
  int? _total;
  final Map<String, Map<String, dynamic>> _picked = {};
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final seq = ++_seq;
    setState(() => _list = null);
    try {
      final r = await context.read<AppConfig>().apiClient.queryWorkspaceItems({
        'fields': 'lite',
        if (_q.text.trim().isNotEmpty) 'q': _q.text.trim(),
        if (_type.isNotEmpty) 'type': _type,
        'limit': '30',
        'offset': '0',
      });
      if (!mounted || seq != _seq) return;
      setState(() {
        _list = [
          for (final it in r.list)
            if (!widget.linked.contains(caseWorkRowKey(it)) && '${it['case_id'] ?? ''}' != widget.caseId) it,
        ];
        _total = r.total;
      });
    } catch (_) {
      if (mounted && seq == _seq) setState(() => _list = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const types = [('', 'ทั้งหมด'), ('epic', 'Epic'), ('task', 'Task'), ('bug', 'Bug'), ('story', 'Story')];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.82,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('ผูกงานที่มีอยู่'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(tr('ค้นหาและเลือกงานจากบอร์ดเพื่อผูกกับเคสนี้ — รองรับหลายรายการ'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('case-work-link-q'),
            controller: _q,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              prefixIcon: const Icon(NxI.magnifyingGlass, size: 18),
              hintText: tr('ค้นหารหัส ชื่อ บอร์ด…'),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final t in types)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: ValueKey('case-work-link-type-${t.$1.isEmpty ? 'all' : t.$1}'),
                    label: Text(tr(t.$2)),
                    selected: _type == t.$1,
                    onSelected: (_) {
                      setState(() => _type = t.$1);
                      _search();
                    },
                  ),
                ),
            ]),
          ),
          if (_total != null)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('${tr('พบ')} $_total', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant))),
          const SizedBox(height: 4),
          Expanded(
            child: _list == null
                ? const Center(child: CircularProgressIndicator())
                : _list!.isEmpty
                    ? Center(child: Text(tr('ไม่พบงาน'), style: TextStyle(color: cs.onSurfaceVariant)))
                    : ListView.builder(
                        itemCount: _list!.length,
                        itemBuilder: (_, i) {
                          final it = _list![i];
                          final key = caseWorkRowKey(it);
                          final s = wsTypeStyle('${it['type'] ?? 'task'}');
                          return CheckboxListTile(
                            key: ValueKey('case-work-link-item-$key'),
                            value: _picked.containsKey(key),
                            onChanged: (v) => setState(() => v == true ? _picked[key] = it : _picked.remove(key)),
                            secondary: Icon(s.icon, color: s.color, size: 20),
                            title: Text('${it['title'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
                            subtitle: Text([it['item_no'], it['board_name']].where((v) => v != null && '$v'.isNotEmpty).join(' · ')),
                            controlAffinity: ListTileControlAffinity.trailing,
                            dense: true,
                          );
                        },
                      ),
          ),
          FilledButton(
            key: const ValueKey('case-work-link-apply'),
            onPressed: _picked.isEmpty ? null : () => Navigator.pop(context, _picked.values.toList()),
            child: Text(_picked.isEmpty ? tr('ยังไม่ได้เลือกงาน') : '${tr('นำไปใช้')} (${_picked.length})'),
          ),
        ]),
      ),
    );
  }
}
