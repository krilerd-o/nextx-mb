import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../core/workspace_models.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import '../workspace/task_detail_screen.dart';
import '../workspace/workspace_item_form.dart';
import 'case_work_generate_screen.dart';
import 'case_work_tree.dart';
import 'service_more.dart' show pickWorkspaceBoard;

/// The case's Workspace work, like the web's work box (`CaseWorkRelationBox`):
/// progress, every level of the tree, สร้าง ▾ (Epic / Task / from template),
/// ผูกข้อมูล, and per row: open / edit, + child, duplicate, unlink.
class CaseWorkPanel extends StatefulWidget {
  const CaseWorkPanel({
    super.key,
    required this.caseId,
    required this.row,
    required this.canEdit,
    this.limit,
    this.onSeeAll,
    this.onChanged,
  });

  final String caseId;
  final Map<String, dynamic> row;
  final bool canEdit;

  /// Overview: only the first rows, with "ดูทั้งหมด".
  final int? limit;
  final VoidCallback? onSeeAll;

  /// After a change (count / progress in the overview KPI).
  final void Function(Map<String, dynamic> progress)? onChanged;

  @override
  State<CaseWorkPanel> createState() => CaseWorkPanelState();
}

class CaseWorkPanelState extends State<CaseWorkPanel> {
  List<Map<String, dynamic>> _epics = const [];
  List<Map<String, dynamic>> _tasks = const [];
  Map<String, dynamic> _progress = const {};
  List<CaseWorkRow> _rows = const [];
  Set<String>? _expanded;
  Map<String, String> _users = const {};
  bool _loading = true;
  Object? _error;
  bool _busy = false;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final r = await Future.wait([
        _api.getCaseWorkTree(widget.caseId),
        _api.getUsersCached().catchError((_) => <Map<String, dynamic>>[]),
      ]);
      if (!mounted) return;
      final tree = r[0] as Map<String, dynamic>;
      final users = r[1] as List<Map<String, dynamic>>;
      final epics = extractMapList(tree['epics']);
      final tasks = extractMapList(tree['tasks']);
      final rows = buildCaseWorkRows(epics, tasks);
      setState(() {
        _epics = epics;
        _tasks = tasks;
        _rows = rows;
        _progress = tree['progress'] is Map ? Map<String, dynamic>.from(tree['progress'] as Map) : const {};
        // Keep what the user opened / folded across reloads; new parents follow the default.
        final def = caseWorkDefaultExpanded(rows);
        _expanded = _expanded == null ? def : {..._expanded!.where((k) => rows.any((r) => r.key == k)), ...def.where((k) => !_seen.contains(k))};
        _seen.addAll(rows.map((r) => r.key));
        _users = {for (final u in users) '${u['id'] ?? u['user_id']}': userDisplayName(u)};
        _loading = false;
        _error = null;
      });
      widget.onChanged?.call(_progress);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e;
        });
      }
    }
  }

  final Set<String> _seen = {};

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
      final statuses = WsStatus.list(await _api.getBoardStatuses('${board['id']}'));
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

  // ── UI
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final total = int.tryParse('${_progress['total'] ?? 0}') ?? 0;
    final done = int.tryParse('${_progress['done'] ?? 0}') ?? 0;
    final pct = int.tryParse('${_progress['percent'] ?? 0}') ?? 0;
    final visible = visibleCaseWorkRows(_rows, _expanded ?? const {});
    final shown = widget.limit == null ? visible : visible.take(widget.limit!).toList();
    return Container(
      key: const ValueKey('case-work'),
      decoration: BoxDecoration(color: theme.cardColor, borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55))),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(children: [
            Text(tr('งาน'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(width: 8),
            Container(
              key: const ValueKey('case-work-count'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(99)),
              child: Text(_loading ? '…' : '${_rows.length}', style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
            const Spacer(),
            if (_busy) const Padding(padding: EdgeInsets.only(right: 8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
            if (widget.canEdit) ...[
              PopupMenuButton<String>(
                key: const ValueKey('case-work-create'),
                enabled: !_busy,
                tooltip: tr('สร้าง'),
                onSelected: (v) => v == 'template' ? _fromTemplate() : _create(v),
                itemBuilder: (_) => [
                  PopupMenuItem(key: const ValueKey('case-work-create-epic'), value: 'epic', child: _menuRow(NxI.lightning, tr('สร้าง Epic'))),
                  PopupMenuItem(key: const ValueKey('case-work-create-task'), value: 'task', child: _menuRow(NxI.checkSquare, tr('สร้าง Task'))),
                  PopupMenuItem(key: const ValueKey('case-work-template'), value: 'template', child: _menuRow(NxI.listChecks, tr('สร้างจากเทมเพลท'))),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(NxI.plus, size: 16, color: cs.primary),
                    const SizedBox(width: 4),
                    Text(tr('สร้าง'), style: theme.textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
                    Icon(NxI.caretDown, size: 14, color: cs.primary),
                  ]),
                ),
              ),
              TextButton(key: const ValueKey('case-work-link'), onPressed: _busy ? null : _link, child: Text(tr('ผูกข้อมูล'))),
            ],
          ]),
        ),
        if (!_loading && _error == null && total > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Text(tr('ความคืบหน้า'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                const Spacer(),
                Text('${tr('เสร็จ')} $done/$total · $pct%', key: const ValueKey('case-work-progress'), style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(value: total == 0 ? 0 : done / total, minHeight: 6, backgroundColor: cs.surfaceContainerHighest, color: const Color(0xFF10B981)),
              ),
            ]),
          ),
        Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
        if (_loading)
          const Padding(padding: EdgeInsets.all(16), child: NxSkeletonRows(count: 3))
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              Text(tr(formatApiError(_error!)), style: TextStyle(color: cs.error)),
              TextButton(onPressed: reload, child: Text(tr('ลองใหม่'))),
            ]),
          )
        else if (_rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
            child: Column(children: [
              Icon(NxI.kanban, size: 28, color: cs.onSurfaceVariant),
              const SizedBox(height: 6),
              Text(tr('ยังไม่มีงานที่ผูกกับเคสนี้'), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          )
        else ...[
          for (final r in shown) _row(context, r),
          if (widget.limit != null && visible.length > shown.length)
            TextButton(
              key: const ValueKey('case-work-see-all'),
              onPressed: widget.onSeeAll,
              child: Text('${tr('ดูทั้งหมด')} (${_rows.length})'),
            ),
        ],
        const SizedBox(height: 4),
      ]),
    );
  }

  Widget _menuRow(IconData i, String label, {Color? color}) => Row(children: [
        Icon(i, size: 18, color: color),
        const SizedBox(width: 10),
        Expanded(child: Text(label, style: color == null ? null : TextStyle(color: color))),
      ]);

  Widget _row(BuildContext context, CaseWorkRow r) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final it = r.item;
    final style = wsTypeStyle(r.type);
    final open = _expanded?.contains(r.key) ?? false;
    final done = caseWorkDone(it);
    final assignee = '${it['assignee_id'] ?? ''}';
    final assigneeName = [it['assignee_first_name'], it['assignee_last_name']].where((v) => v != null && '$v'.isNotEmpty).join(' ');
    final name = assigneeName.isNotEmpty ? assigneeName : (_users[assignee] ?? '');
    final childType = caseWorkChildType(r.type);
    final descendants = r.hasChildren;
    return InkWell(
      key: ValueKey('case-work-row-${r.key}'),
      onTap: () => _open(r),
      child: Opacity(
        opacity: done ? 0.6 : 1,
        child: Padding(
          padding: EdgeInsets.fromLTRB(8 + 16.0 * r.depth, 4, 4, 4),
          child: Row(children: [
            SizedBox(
              width: 28,
              child: r.hasChildren
                  ? IconButton(
                      key: ValueKey('case-work-fold-${r.key}'),
                      tooltip: tr(open ? 'ย่อ' : 'ขยาย'),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      iconSize: 18,
                      icon: AnimatedRotation(turns: open ? 0.25 : 0, duration: const Duration(milliseconds: 160), child: const Icon(NxI.caretRight)),
                      onPressed: () => setState(() {
                        final e = {...?_expanded};
                        open ? e.remove(r.key) : e.add(r.key);
                        _expanded = e;
                      }),
                    )
                  : null,
            ),
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(color: style.color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
              child: Icon(style.icon, size: 15, color: style.color),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if ('${it['item_no'] ?? ''}'.isNotEmpty)
                  Text('${it['item_no']}', style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFF0284C7), fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()])),
                Text(
                  '${it['title'] ?? ''}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: r.depth == 0 ? FontWeight.w700 : FontWeight.w500, decoration: done ? TextDecoration.lineThrough : null),
                ),
              ]),
            ),
            const SizedBox(width: 6),
            if (name.isNotEmpty) ...[
              Tooltip(message: name, child: NxAvatar(label: name, size: 24, imageUrl: nxUserPhotos[assignee])),
              const SizedBox(width: 6),
            ],
            _statusPill(context, it),
            if (widget.canEdit)
              PopupMenuButton<String>(
                key: ValueKey('case-work-menu-${r.key}'),
                tooltip: tr('ตัวเลือกเพิ่มเติม'),
                icon: Icon(NxI.dotsThree, size: 20, color: cs.onSurfaceVariant),
                onSelected: (v) => switch (v) {
                  'open' => _open(r),
                  'child' => _addChild(r),
                  'dup' => _duplicate(r),
                  'unlink' => _unlink(r, 'item'),
                  'unlink-set' => _unlink(r, 'set'),
                  _ => null,
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'open', child: _menuRow(NxI.pencilSimple, tr('เปิดรายละเอียด / แก้ไข'))),
                  if (childType != null) PopupMenuItem(key: const ValueKey('case-work-act-child'), value: 'child', child: _menuRow(NxI.plus, '${tr('เพิ่ม')} ${tr(wsTypeStyle(childType).label)}')),
                  if (!r.isEpic && '${it['board_id'] ?? ''}'.isNotEmpty) PopupMenuItem(key: const ValueKey('case-work-act-dup'), value: 'dup', child: _menuRow(NxI.copySimple, tr('ทำซ้ำ'))),
                  PopupMenuItem(key: const ValueKey('case-work-act-unlink'), value: 'unlink', child: _menuRow(NxI.unlink, tr('ยกเลิกการผูกเฉพาะรายการนี้'), color: cs.error)),
                  if (descendants) PopupMenuItem(key: const ValueKey('case-work-act-unlink-set'), value: 'unlink-set', child: _menuRow(NxI.unlink, tr('ยกเลิกการผูกทั้งชุด'), color: cs.error)),
                ],
              )
            else
              const SizedBox(width: 8),
          ]),
        ),
      ),
    );
  }

  Widget _statusPill(BuildContext context, Map<String, dynamic> it) {
    final theme = Theme.of(context);
    final label = '${(L10n.isEn ? it['status_label_en'] : it['status_label_th']) ?? it['status_label_th'] ?? it['status_name'] ?? ''}';
    if (label.isEmpty) return const SizedBox.shrink();
    final hex = '${it['status_color'] ?? ''}'.replaceAll('#', '');
    final v = int.tryParse(hex, radix: 16);
    final c = hex.length == 6 && v != null ? Color(0xFF000000 | v) : (caseWorkDone(it) ? const Color(0xFF10B981) : theme.colorScheme.onSurfaceVariant);
    return Container(
      constraints: const BoxConstraints(maxWidth: 96),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: c, fontWeight: FontWeight.w700)),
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
