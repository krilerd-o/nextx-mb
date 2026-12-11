import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/thai_time.dart';
import '../../core/workspace_models.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';

/// "สร้างจากเทมเพลท" of a case, like the web's `CaseWorkTemplatePicker`:
/// 1) pick a template (category filter, E/T/S/C counts), 2) preview its tree,
/// pick the board and set people / dates per node, then generate.
/// Pops with the server's result (`{created_count, board_id, …}`).
class CaseWorkGenerateScreen extends StatefulWidget {
  const CaseWorkGenerateScreen({super.key, required this.caseId, required this.row});
  final String caseId;
  final Map<String, dynamic> row;
  @override
  State<CaseWorkGenerateScreen> createState() => _CaseWorkGenerateScreenState();
}

/// `{{case_no}}`-style variables of a template title, filled from the case.
String interpolateCaseVars(String text, Map<String, dynamic> row) {
  String? date(Object? v) {
    final s = '${v ?? ''}';
    return RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(s) ? s.substring(0, 10) : null;
  }

  final sub = [row['case_subtopic_1st'], row['case_subtopic_2nd'], row['case_subtopic_3rd']].where((v) => v != null && '$v'.trim().isNotEmpty).join(' › ');
  final ctx = <String, Object?>{
    for (final k in ['case_no', 'case_code', 'case_name', 'case_topic', 'case_type', 'case_priority', 'case_status', 'case_received_on', 'customer_name', 'account_name', 'customer_mobile', 'customer_email', 'case_ref'])
      k: row[k],
    'case_subtopic': sub,
    'due_date': date(row['due_datetime']),
    'start_date': date(row['plan_datetime']) ?? date(row['open_datetime']),
  };
  return text.replaceAllMapped(RegExp(r'\{\{\s*([a-zA-Z0-9_]+)\s*\}\}'), (m) => '${ctx[m.group(1)!.toLowerCase()] ?? ''}');
}

class _CaseWorkGenerateScreenState extends State<CaseWorkGenerateScreen> {
  List<Map<String, dynamic>>? _templates;
  List<Map<String, dynamic>> _categories = const [];
  List<Map<String, dynamic>> _boards = const [];
  Map<String, String> _users = const {};
  String _category = 'all';
  Object? _error;
  Map<String, dynamic>? _selected;

  /// null = the case's service board (automatic).
  String? _boardId;
  final Map<String, Map<String, dynamic>> _overrides = {};
  bool _busy = false;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _api.getCaseWorkTemplateCategories().then((c) => mounted ? setState(() => _categories = c) : null).catchError((_) => null);
    _api.getBoards().then((b) => mounted ? setState(() => _boards = b) : null).catchError((_) => null);
    _api.getUsersCached().then((u) => mounted ? setState(() => _users = {for (final x in u) '${x['id'] ?? x['user_id']}': userDisplayName(x)}) : null).catchError((_) => null);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _templates = null;
      _error = null;
    });
    try {
      final l = await _api.getCaseWorkTemplates(category: _category);
      if (mounted) setState(() => _templates = l);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<Map<String, dynamic>> _children(Object? v) => extractMapList(v);

  Iterable<Map<String, dynamic>> _flat(List<Map<String, dynamic>> nodes) sync* {
    for (final n in nodes) {
      yield n;
      yield* _flat(_children(n['children']));
    }
  }

  String? _date(Object? v) {
    final s = '${v ?? ''}';
    return RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(s) ? s.substring(0, 10) : null;
  }

  /// Prefill like the web: assignee = case owner, reporter = me,
  /// start = plan / open date, end + due = due date. Checklists take none.
  void _select(Map<String, dynamic> t) {
    final row = widget.row;
    final me = context.read<AppConfig>().session.userId;
    final owner = '${row['smownerid'] ?? ''}';
    final start = _date(row['plan_datetime']) ?? _date(row['open_datetime']);
    final due = _date(row['due_datetime']);
    _overrides.clear();
    for (final n in _flat(_children(t['tree']))) {
      if ('${n['type']}'.toLowerCase() == 'checklist') continue;
      _overrides['${n['key']}'] = {
        'assignee_id': owner.isEmpty || owner == '0' ? null : int.tryParse(owner) ?? owner,
        'reporter_id': me == null ? null : int.tryParse(me) ?? me,
        'start_date': start,
        'end_date': due,
        'due_date': due,
      };
    }
    setState(() {
      _selected = t;
      _boardId = t['default_board_id'] == null || '${t['default_board_id']}'.isEmpty ? null : '${t['default_board_id']}';
    });
  }

  Future<void> _generate() async {
    final t = _selected;
    if (t == null || _busy) return;
    setState(() => _busy = true);
    try {
      final r = await _api.generateCaseWork(widget.caseId, {
        'template_id': int.tryParse('${t['id']}') ?? t['id'],
        'board_id': _boardId == null ? null : int.tryParse(_boardId!) ?? _boardId,
        'overrides': _overrides,
        'include_case_context': true,
        'locale': L10n.isEn ? 'en' : 'th',
      });
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('${tr('สร้างงานแล้ว')} ${r['created_count'] ?? 0} ${tr('รายการ')} · ${r['board_name'] ?? r['board_code'] ?? ''}')));
      Navigator.pop(context, r);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('${tr('สร้างงานไม่สำเร็จ')} · ${tr(formatApiError(e))}')));
    }
  }

  String _catLabel(Map<String, dynamic> c) {
    final th = '${c['name'] ?? ''}', en = '${c['name_en'] ?? ''}';
    return L10n.isEn ? (en.isNotEmpty ? en : th) : (th.isNotEmpty ? th : en.isNotEmpty ? en : '${c['code']}');
  }

  @override
  Widget build(BuildContext context) {
    final picking = _selected == null;
    return PopScope(
      canPop: picking,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _selected = null);
      },
      child: Scaffold(
        appBar: NxAppHeader(title: picking ? tr('สร้างงานจากเทมเพลต') : '${_selected!['name'] ?? ''}', subtitle: picking ? tr('เลือกเทมเพลต') : tr('โครงสร้างงาน')),
        body: picking ? _picker(context) : _preview(context),
        bottomNavigationBar: picking
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: FilledButton.icon(
                    key: const ValueKey('case-work-generate'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                    onPressed: _busy ? null : _generate,
                    icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.sparkle, size: 18),
                    label: Text(_busy ? tr('กำลังสร้าง...') : '${tr('สร้างงาน')} (${_flat(_children(_selected!['tree'])).length})'),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _picker(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          children: [
            for (final c in [{'code': 'all', 'name': tr('ทั้งหมด'), 'name_en': 'All'}, ..._categories])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  key: ValueKey('case-work-cat-${c['code']}'),
                  label: Text(_catLabel(c)),
                  selected: _category == '${c['code']}',
                  onSelected: (_) {
                    setState(() => _category = '${c['code']}');
                    _load();
                  },
                ),
              ),
          ],
        ),
      ),
      Expanded(
        child: _error != null
            ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Text(tr(formatApiError(_error!)), style: TextStyle(color: cs.error)), TextButton(onPressed: _load, child: Text(tr('ลองใหม่')))]))
            : _templates == null
                ? const Padding(padding: EdgeInsets.all(16), child: NxSkeletonRows(count: 4))
                : _templates!.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(tr('ยังไม่มีเทมเพลต — ตั้งค่าเทมเพลตงานเคสได้บนเว็บ'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: _templates!.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (_, i) => _templateCard(context, _templates![i]),
                      ),
      ),
    ]);
  }

  Widget _templateCard(BuildContext context, Map<String, dynamic> t) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final stats = t['stats'] is Map ? t['stats'] as Map : const {};
    final cat = _categories.where((c) => '${c['code']}' == '${t['category']}').firstOrNull;
    final name = L10n.isEn && '${t['name_en'] ?? ''}'.isNotEmpty ? '${t['name_en']}' : '${t['name'] ?? ''}';
    return Material(
      color: theme.cardColor,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: ValueKey('case-work-tpl-${t['id']}'),
        borderRadius: BorderRadius.circular(18),
        onTap: () => _select(t),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                child: Icon(NxI.treeStructure, size: 18, color: cs.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                  if (cat != null || '${t['category'] ?? ''}'.isNotEmpty)
                    Text(cat != null ? _catLabel(cat) : '${t['category']}', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              Icon(NxI.caretRight, size: 18, color: cs.onSurfaceVariant),
            ]),
            if ('${t['description'] ?? ''}'.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('${t['description']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ],
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final k in ['epic', 'task', 'bug', 'story', 'subtask', 'checklist'])
                if ((int.tryParse('${stats[k] ?? 0}') ?? 0) > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: wsTypeStyle(k).color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
                    child: Text('${tr(wsTypeStyle(k).label)} ${stats[k]}', style: theme.textTheme.labelSmall?.copyWith(color: wsTypeStyle(k).color, fontWeight: FontWeight.w700)),
                  ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _preview(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final nodes = _children(_selected!['tree']);
    final boardName = _boardId == null
        ? tr('บอร์ดบริการของเคส (อัตโนมัติ)')
        : '${_boards.where((b) => '${b['id']}' == _boardId).firstOrNull?['name'] ?? '#$_boardId'}';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(tr('บอร์ดปลายทาง'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        Material(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(14),
          child: ListTile(
            key: const ValueKey('case-work-board'),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6))),
            leading: Icon(NxI.kanban, color: cs.primary),
            title: Text(boardName, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: const Icon(NxI.caretDown, size: 18),
            onTap: _pickBoard,
          ),
        ),
        const SizedBox(height: 16),
        Text(tr('โครงสร้างงาน'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        if (nodes.isEmpty) Text(tr('ยังไม่มีโหนด'), style: TextStyle(color: cs.onSurfaceVariant)),
        for (final n in nodes) _node(context, n, 0),
      ],
    );
  }

  Widget _node(BuildContext context, Map<String, dynamic> n, int depth) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final type = '${n['type'] ?? 'task'}'.toLowerCase();
    final s = wsTypeStyle(type);
    final key = '${n['key']}';
    final ov = _overrides[key];
    final kids = _children(n['children']);
    String person(Object? id) => id == null || '$id'.isEmpty ? '—' : (_users['$id'] ?? '#$id');
    String day(Object? v) => v == null || '$v'.isEmpty ? '—' : thaiDate('$v');
    return Padding(
      padding: EdgeInsets.only(left: depth == 0 ? 0 : 14, top: 8),
      child: Container(
        decoration: depth == 0 ? null : BoxDecoration(border: Border(left: BorderSide(color: cs.outlineVariant, width: 2))),
        padding: EdgeInsets.only(left: depth == 0 ? 0 : 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Material(
            color: depth == 0 ? theme.cardColor : cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              key: ValueKey('case-work-node-$key'),
              borderRadius: BorderRadius.circular(14),
              onTap: ov == null ? null : () => _editNode(n),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: s.color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(6)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(s.icon, size: 12, color: s.color),
                        const SizedBox(width: 3),
                        Text(tr(s.label), style: theme.textTheme.labelSmall?.copyWith(color: s.color, fontWeight: FontWeight.w700)),
                      ]),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        interpolateCaseVars('${n['title'] ?? ''}', widget.row).trim().isEmpty ? '${n['title'] ?? ''}' : interpolateCaseVars('${n['title'] ?? ''}', widget.row),
                        style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (ov != null) Icon(NxI.pencilSimple, size: 16, color: cs.onSurfaceVariant),
                  ]),
                  if (ov != null) ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 10, runSpacing: 4, children: [
                      _meta(context, NxI.user, person(ov['assignee_id'])),
                      _meta(context, NxI.megaphone, person(ov['reporter_id'])),
                      _meta(context, NxI.calendarBlank, '${day(ov['start_date'])} → ${day(ov['end_date'])}'),
                      _meta(context, NxI.flag, day(ov['due_date'])),
                    ]),
                  ],
                ]),
              ),
            ),
          ),
          for (final c in kids) _node(context, c, depth + 1),
        ]),
      ),
    );
  }

  Widget _meta(BuildContext context, IconData i, String text) {
    final cs = Theme.of(context).colorScheme;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(i, size: 13, color: cs.onSurfaceVariant),
      const SizedBox(width: 3),
      Text(text, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
    ]);
  }

  Future<void> _pickBoard() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.6,
        child: ListView(children: [
          ListTile(
            key: const ValueKey('case-work-board-auto'),
            leading: const Icon(NxI.sparkle),
            title: Text(tr('บอร์ดบริการของเคส (อัตโนมัติ)')),
            selected: _boardId == null,
            onTap: () => Navigator.pop(ctx, ''),
          ),
          for (final b in _boards)
            ListTile(
              key: ValueKey('case-work-board-${b['id']}'),
              leading: const Icon(NxI.kanban),
              title: Text('${b['name'] ?? b['code'] ?? '#${b['id']}'}'),
              subtitle: '${b['code'] ?? ''}'.isEmpty ? null : Text('${b['code']}'),
              selected: _boardId == '${b['id']}',
              onTap: () => Navigator.pop(ctx, '${b['id']}'),
            ),
        ]),
      ),
    );
    if (picked != null && mounted) setState(() => _boardId = picked.isEmpty ? null : picked);
  }

  /// Per node: ผู้รับผิดชอบ, ผู้รายงาน, วันเริ่ม, วันสิ้นสุด, กำหนดส่ง (same as the web).
  Future<void> _editNode(Map<String, dynamic> n) async {
    final key = '${n['key']}';
    final draft = Map<String, dynamic>.from(_overrides[key] ?? const {});
    final saved = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final theme = Theme.of(ctx);
        Future<void> pickUser(String field) async {
          final id = await _pickUser(ctx, draft[field]);
          if (id != null) setSheet(() => draft[field] = id.isEmpty ? null : int.tryParse(id) ?? id);
        }

        Future<void> pickDate(String field) async {
          final cur = DateTime.tryParse('${draft[field] ?? ''}') ?? DateTime.now();
          final d = await showDatePicker(context: ctx, initialDate: cur, firstDate: DateTime(2000), lastDate: DateTime(2100));
          if (d != null) setSheet(() => draft[field] = '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}');
        }

        Widget field(String k, String label, IconData icon, {required bool date}) => ListTile(
              key: ValueKey('case-work-ov-$k'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon),
              title: Text(tr(label)),
              subtitle: Text(date
                  ? (draft[k] == null ? '—' : thaiDate('${draft[k]}'))
                  : (draft[k] == null ? '—' : (_users['${draft[k]}'] ?? '#${draft[k]}'))),
              trailing: draft[k] == null ? const Icon(NxI.caretRight, size: 16) : IconButton(tooltip: tr('ล้าง'), icon: const Icon(NxI.x, size: 16), onPressed: () => setSheet(() => draft[k] = null)),
              onTap: () => date ? pickDate(k) : pickUser(k),
            );

        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.paddingOf(ctx).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(interpolateCaseVars('${n['title'] ?? ''}', widget.row), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            field('assignee_id', 'ผู้รับผิดชอบ', NxI.user, date: false),
            field('reporter_id', 'ผู้รายงาน', NxI.megaphone, date: false),
            field('start_date', 'วันเริ่ม', NxI.calendarBlank, date: true),
            field('end_date', 'วันสิ้นสุด', NxI.calendarCheck, date: true),
            field('due_date', 'กำหนดส่ง', NxI.flag, date: true),
            const SizedBox(height: 8),
            FilledButton(key: const ValueKey('case-work-ov-save'), onPressed: () => Navigator.pop(ctx, draft), child: Text(tr('บันทึก'))),
          ]),
        );
      }),
    );
    if (saved != null && mounted) setState(() => _overrides[key] = saved);
  }

  Future<String?> _pickUser(BuildContext ctx, Object? current) {
    final q = ValueNotifier('');
    return showModalBottomSheet<String>(
      context: ctx,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SizedBox(
        height: MediaQuery.sizeOf(c).height * 0.7,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              autofocus: false,
              onChanged: (v) => q.value = v.trim().toLowerCase(),
              decoration: InputDecoration(prefixIcon: const Icon(NxI.magnifyingGlass, size: 18), hintText: tr('ค้นหา'), isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
            ),
          ),
          Expanded(
            child: ValueListenableBuilder<String>(
              valueListenable: q,
              builder: (_, s, _) {
                final list = _users.entries.where((e) => s.isEmpty || e.value.toLowerCase().contains(s)).toList();
                return ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) => ListTile(
                    key: ValueKey('case-work-user-${list[i].key}'),
                    leading: NxAvatar(label: list[i].value, size: 32, imageUrl: nxUserPhotos[list[i].key]),
                    title: Text(list[i].value),
                    selected: '$current' == list[i].key,
                    onTap: () => Navigator.pop(c, list[i].key),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
