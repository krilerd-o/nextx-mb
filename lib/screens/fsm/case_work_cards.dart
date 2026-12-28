import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../core/i18n.dart';
import '../../core/workspace_models.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_confirm_sheet.dart';
import '../../widgets/nx_icons.dart';
import '../workspace/ws_detail_parts.dart';
import 'case_work_store.dart';
import 'case_work_tree.dart';

// ───────────────────────────── status changes (shared by the work tab and the overview)

void _snack(BuildContext context, String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m)));

Map<String, dynamic> _withStatus(Map<String, dynamic> it, WsStatus s) => {
      ...it,
      'status_id': int.tryParse(s.id) ?? s.id,
      'status_is_done': s.isDone ? 1 : 0,
      'status_color': s.raw['color'],
      'status_label_th': firstText([s.raw['label_th'], s.raw['name']]),
      'status_label_en': firstText([s.raw['label_en'], s.raw['name']]),
      'status_name': s.name,
    };

/// Move a task to [target]: the web's confirm, the row changes at once, back
/// to how it was if the server says no; "เลิกทำ" puts the old status back.
Future<void> caseWorkSetStatus(BuildContext context, CaseWorkStore store, CaseWorkRow r, WsStatus target, {required List<WsStatus> statuses}) async {
  final before = r.item;
  if ('${before['status_id'] ?? ''}' == target.id) return;
  if (!await confirmWsStatus(context, item: before, statuses: statuses, to: target.id) || !context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final board = '${before['board_id'] ?? ''}';
  final kind = r.isEpic ? 'epic' : 'task';
  store.patch(r.key, _withStatus(before, target));
  try {
    await store.api.updateWorkspaceItem(board, kind, r.id, {'status_id': int.tryParse(target.id) ?? target.id});
    final prev = statuses.where((s) => s.id == '${before['status_id'] ?? ''}').firstOrNull;
    showNxStatusChangedSnack(
      messenger,
      label: target.label,
      undo: prev == null
          ? null
          : () async {
              store.patch(r.key, before);
              try {
                await store.api.updateWorkspaceItem(board, kind, r.id, {'status_id': int.tryParse(prev.id) ?? prev.id});
              } catch (e) {
                store.patch(r.key, _withStatus(before, target));
                messenger?.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
              }
              store.reload();
            },
    );
    store.reload();
  } catch (e) {
    store.patch(r.key, before);
    messenger?.showSnackBar(SnackBar(content: Text('${tr('เปลี่ยนสถานะไม่สำเร็จ')} · ${tr(formatApiError(e))}')));
  }
}

/// Tick / untick a checklist line (`is_completed`), at once, rolled back on error.
Future<void> caseWorkToggleChecklist(BuildContext context, CaseWorkStore store, CaseWorkRow r) async {
  final before = r.item;
  final next = !caseWorkDone(before);
  final messenger = ScaffoldMessenger.maybeOf(context);
  HapticFeedback.selectionClick();
  store.patch(r.key, {...before, 'is_completed': next ? 1 : 0});
  try {
    await store.api.updateWorkspaceItem('${before['board_id'] ?? ''}', 'task', r.id, {'is_completed': next ? 1 : 0});
    store.reload();
  } catch (e) {
    store.patch(r.key, before);
    messenger?.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
  }
}

/// Swipe / quick toggle: done → the board's first start status, else → its
/// first done status (checklists tick).
Future<void> caseWorkToggleDone(BuildContext context, CaseWorkStore store, CaseWorkRow r) async {
  if (r.type == 'checklist') return caseWorkToggleChecklist(context, store, r);
  try {
    final statuses = await store.statusesFor('${r.item['board_id'] ?? ''}');
    if (!context.mounted) return;
    final done = caseWorkDone(r.item);
    final target = done
        ? (statuses.where((s) => s.isInitial).firstOrNull ?? statuses.where((s) => !s.isTerminal).firstOrNull)
        : statuses.where((s) => s.isDone).firstOrNull;
    if (target == null) return;
    await caseWorkSetStatus(context, store, r, target, statuses: statuses);
  } catch (e) {
    if (context.mounted) _snack(context, tr(formatApiError(e)));
  }
}

/// The board's statuses in a sheet; picking one goes through [caseWorkSetStatus].
Future<void> showCaseWorkStatusSheet(BuildContext context, CaseWorkStore store, CaseWorkRow r) async {
  if (r.type == 'checklist') return caseWorkToggleChecklist(context, store, r);
  List<WsStatus> statuses;
  try {
    statuses = await store.statusesFor('${r.item['board_id'] ?? ''}');
  } catch (e) {
    if (context.mounted) _snack(context, tr(formatApiError(e)));
    return;
  }
  if (!context.mounted || statuses.isEmpty) return;
  final current = '${r.item['status_id'] ?? ''}';
  final picked = await showModalBottomSheet<WsStatus>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: ListView(
            key: const ValueKey('case-work-status-sheet'),
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('ย้ายไปที่'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                  Text('${r.item['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ]),
              ),
              for (final s in statuses)
                ListTile(
                  key: ValueKey('case-work-status-opt-${s.id}'),
                  leading: Icon(s.isDone ? NxI.checkCircleFill : NxI.circle, color: s.color, size: 22),
                  title: Text(s.label, style: TextStyle(fontWeight: s.id == current ? FontWeight.w800 : FontWeight.w500)),
                  trailing: s.id == current ? Icon(NxI.check, color: theme.colorScheme.primary, size: 20) : null,
                  onTap: () => Navigator.pop(ctx, s),
                ),
            ],
          ),
        ),
      );
    },
  );
  if (picked == null || !context.mounted) return;
  await caseWorkSetStatus(context, store, r, picked, statuses: statuses);
}

// ───────────────────────────── pieces

Color caseWorkStatusColor(Map<String, dynamic> it, ColorScheme cs) {
  if (caseWorkDone(it)) return const Color(0xFF10B981);
  final hex = '${it['status_color'] ?? ''}'.replaceAll('#', '');
  final v = int.tryParse(hex, radix: 16);
  return hex.length == 6 && v != null ? Color(0xFF000000 | v) : cs.onSurfaceVariant;
}

String caseWorkStatusLabel(Map<String, dynamic> it) => '${(L10n.isEn ? it['status_label_en'] : it['status_label_th']) ?? it['status_label_th'] ?? it['status_name'] ?? ''}';

/// Status circle on the left of a row: ✓ when done, a ring in the status
/// colour otherwise (filled a quarter once work has started).
class CaseWorkStatusDot extends StatelessWidget {
  const CaseWorkStatusDot({super.key, required this.item, this.onTap, this.size = 24});
  final Map<String, dynamic> item;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final done = caseWorkDone(item);
    final checklist = '${item['type']}' == 'checklist';
    final c = caseWorkStatusColor(item, cs);
    final label = checklist ? tr(done ? 'ทำแล้ว' : 'ยังไม่ทำ') : caseWorkStatusLabel(item);
    final shape = checklist ? BoxShape.rectangle : BoxShape.circle;
    final dot = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: shape,
        borderRadius: checklist ? BorderRadius.circular(6) : null,
        color: done ? c : (checklist ? null : c.withValues(alpha: 0.10)),
        border: Border.all(color: done ? c : c.withValues(alpha: 0.85), width: 2),
      ),
      child: done ? Icon(NxI.check, size: size * 0.62, color: Colors.white) : null,
    );
    return Semantics(
      button: onTap != null,
      label: '${tr('สถานะ')} $label',
      child: Tooltip(
        message: label.isEmpty ? tr('สถานะ') : label,
        child: InkResponse(
          onTap: onTap,
          radius: size,
          // 44 px touch area around a small dot.
          child: SizedBox(width: size + 20, height: size + 20, child: Center(child: dot)),
        ),
      ),
    );
  }
}

/// Due chip: red "เลย N วัน", amber วันนี้ / พรุ่งนี้, grey date.
class CaseWorkDueChip extends StatelessWidget {
  const CaseWorkDueChip({super.key, required this.item, this.now});
  final Map<String, dynamic> item;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final due = caseWorkDue(item, now: now);
    if (due.kind == 'none') return const SizedBox.shrink();
    const red = Color(0xFFE11D48), amber = Color(0xFFD97706);
    final (text, color) = switch (due.kind) {
      'overdue' => ('${tr('เลย')} ${due.days} ${tr('วัน')}', red),
      'today' => (tr('วันนี้'), amber),
      'tomorrow' => (tr('พรุ่งนี้'), amber),
      _ => ('${due.day!.day} ${kThaiMonthsShort[due.day!.month - 1]}', cs.onSurfaceVariant),
    };
    final strong = due.kind == 'overdue' || due.kind == 'today' || due.kind == 'tomorrow';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: strong ? color.withValues(alpha: 0.12) : null, borderRadius: BorderRadius.circular(6)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(NxI.calendarBlank, size: 12, color: color),
        const SizedBox(width: 3),
        Text(text, style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: strong ? FontWeight.w800 : FontWeight.w600)),
      ]),
    );
  }
}

const kThaiMonthsShort = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];

String _assigneeName(Map<String, dynamic> it, Map<String, String> users) {
  final n = [it['assignee_first_name'], it['assignee_last_name']].where((v) => v != null && '$v'.isNotEmpty && '$v' != 'null').join(' ');
  return n.isNotEmpty ? n : (users['${it['assignee_id'] ?? ''}'] ?? '');
}

/// Avatars side by side, overlapping (at most [max], then +N).
class CaseWorkAvatarStack extends StatelessWidget {
  const CaseWorkAvatarStack({super.key, required this.people, this.max = 3, this.size = 22});
  final List<(String id, String name)> people;
  final int max;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (people.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final shown = people.take(max).toList();
    final extra = people.length - shown.length;
    final step = size * 0.68;
    final n = shown.length + (extra > 0 ? 1 : 0);
    return Semantics(
      label: people.map((p) => p.$2).join(', '),
      child: SizedBox(
        width: step * (n - 1) + size,
        height: size,
        child: Stack(children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: step * i,
              child: Container(
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Theme.of(context).cardColor, width: 1.5)),
                child: NxAvatar(label: shown[i].$2, size: size - 3, imageUrl: nxUserPhotos[shown[i].$1]),
              ),
            ),
          if (extra > 0)
            Positioned(
              left: step * shown.length,
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle, color: cs.surfaceContainerHighest, border: Border.all(color: Theme.of(context).cardColor, width: 1.5)),
                child: Text('+$extra', style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.w800, color: cs.onSurfaceVariant)),
              ),
            ),
        ]),
      ),
    );
  }
}

// ───────────────────────────── task row

/// One task on a card: status circle · title (2 lines) · meta (no., due,
/// priority, type) · assignee. Tap opens it, swipe right toggles done,
/// long-press opens the actions; subtasks fold into "งานย่อย 1/2".
class CaseWorkTaskTile extends StatefulWidget {
  const CaseWorkTaskTile({
    super.key,
    required this.store,
    required this.row,
    required this.canEdit,
    required this.onOpen,
    this.onMenu,
    this.compact = false,
    this.showChildren = true,
    this.now,
  });

  final CaseWorkStore store;
  final CaseWorkRow row;
  final bool canEdit;
  final void Function(CaseWorkRow r) onOpen;
  final void Function(CaseWorkRow r)? onMenu;

  /// Subtask / checklist under a task: smaller, no swipe.
  final bool compact;
  final bool showChildren;
  final DateTime? now;

  @override
  State<CaseWorkTaskTile> createState() => _CaseWorkTaskTileState();
}

class _CaseWorkTaskTileState extends State<CaseWorkTaskTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final r = widget.row;
    final it = r.item;
    final done = caseWorkDone(it);
    final checklist = r.type == 'checklist';
    final style = wsTypeStyle(r.type);
    final name = _assigneeName(it, widget.store.users);
    final assignee = '${it['assignee_id'] ?? ''}';
    final children = widget.showChildren ? caseWorkChildren(widget.store.rows, r.key) : const <CaseWorkRow>[];
    final count = caseWorkChildCount(widget.store.rows, r.key);
    final itemNo = '${it['item_no'] ?? ''}';
    final showType = r.type == 'bug' || r.type == 'story';
    final canEdit = widget.canEdit;

    final meta = <Widget>[
      if (itemNo.isNotEmpty && itemNo != 'null')
        Text(itemNo, style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFF0284C7), fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()])),
      if (!checklist) CaseWorkDueChip(item: it, now: widget.now),
      if (caseWorkUrgent(it))
        Tooltip(
          message: '${tr('ความสำคัญ')} ${tr(wsPriorityStyle('${it['priority']}').label)}',
          child: Icon(NxI.flag, key: ValueKey('case-work-urgent-${r.key}'), size: 13, color: wsPriorityStyle('${it['priority']}').color),
        ),
      if (showType)
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(style.icon, size: 12, color: style.color),
          const SizedBox(width: 2),
          Text(tr(style.label), style: theme.textTheme.labelSmall?.copyWith(color: style.color, fontWeight: FontWeight.w700)),
        ]),
      if (children.isNotEmpty)
        InkWell(
          key: ValueKey('case-work-sub-${r.key}'),
          borderRadius: BorderRadius.circular(99),
          onTap: () => setState(() => _open = !_open),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(99)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(children.first.type == 'checklist' ? NxI.listChecks : NxI.subtask, size: 12, color: cs.onSurfaceVariant),
              const SizedBox(width: 3),
              Text('${tr(children.first.type == 'checklist' ? 'เช็คลิสต์' : 'งานย่อย')} ${count.done}/${count.total}', style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700)),
              AnimatedRotation(turns: _open ? 0.25 : 0, duration: const Duration(milliseconds: 160), child: Icon(NxI.caretRight, size: 12, color: cs.onSurfaceVariant)),
            ]),
          ),
        ),
    ];

    Widget tile = InkWell(
      key: ValueKey('case-work-row-${r.key}'),
      onTap: checklist ? (canEdit ? () => caseWorkToggleChecklist(context, widget.store, r) : null) : () => widget.onOpen(r),
      onLongPress: canEdit && widget.onMenu != null
          ? () {
              HapticFeedback.mediumImpact();
              widget.onMenu!(r);
            }
          : null,
      child: Padding(
        padding: EdgeInsets.fromLTRB(widget.compact ? 2 : 4, widget.compact ? 0 : 2, 12, widget.compact ? 0 : 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          CaseWorkStatusDot(
            key: ValueKey('case-work-status-${r.key}'),
            item: it,
            size: widget.compact ? 18 : 22,
            onTap: canEdit ? () => showCaseWorkStatusSheet(context, widget.store, r) : null,
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: widget.compact ? 6 : 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  '${it['title'] ?? ''}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: (widget.compact ? theme.textTheme.bodySmall : theme.textTheme.bodyMedium)?.copyWith(
                    fontWeight: widget.compact ? FontWeight.w500 : FontWeight.w600,
                    color: done ? cs.onSurfaceVariant : null,
                    decoration: done ? TextDecoration.lineThrough : null,
                    decorationColor: cs.onSurfaceVariant,
                  ),
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: meta),
                ],
              ]),
            ),
          ),
          if (name.isNotEmpty && !checklist) ...[
            const SizedBox(width: 8),
            Tooltip(message: name, child: NxAvatar(label: name, size: widget.compact ? 22 : 26, imageUrl: nxUserPhotos[assignee])),
          ],
        ]),
      ),
    );

    // Screen readers: the long-press actions and the toggle as actions.
    tile = Semantics(
      customSemanticsActions: {
        if (canEdit && widget.onMenu != null) CustomSemanticsAction(label: tr('ตัวเลือกเพิ่มเติม')): () => widget.onMenu!(r),
        if (canEdit) CustomSemanticsAction(label: tr(done ? 'ย้อนเป็นยังไม่เสร็จ' : 'ทำเสร็จแล้ว')): () => caseWorkToggleDone(context, widget.store, r),
      },
      child: tile,
    );

    if (canEdit && !widget.compact && !checklist) {
      tile = Dismissible(
        key: ValueKey('case-work-swipe-${r.key}'),
        direction: DismissDirection.startToEnd,
        dismissThresholds: const {DismissDirection.startToEnd: 0.32},
        // The row never leaves: the swipe only toggles done.
        confirmDismiss: (_) async {
          HapticFeedback.lightImpact();
          await caseWorkToggleDone(context, widget.store, r);
          return false;
        },
        background: Container(
          color: done ? cs.surfaceContainerHighest : const Color(0xFF10B981),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.only(left: 20),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(done ? NxI.arrowCounterClockwise : NxI.check, color: done ? cs.onSurface : Colors.white, size: 20),
            const SizedBox(width: 8),
            Text(tr(done ? 'ย้อนเป็นยังไม่เสร็จ' : 'ทำเสร็จแล้ว'), style: TextStyle(color: done ? cs.onSurface : Colors.white, fontWeight: FontWeight.w800)),
          ]),
        ),
        child: tile,
      );
    }

    if (children.isEmpty || !_open) return tile;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      tile,
      Container(
        margin: EdgeInsets.only(left: widget.compact ? 14 : 20, bottom: 4),
        padding: const EdgeInsets.only(left: 6),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.outlineVariant, width: 2))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final c in children)
            CaseWorkTaskTile(
              key: ValueKey('case-work-tile-${c.key}'),
              store: widget.store,
              row: c,
              canEdit: widget.canEdit,
              onOpen: widget.onOpen,
              onMenu: widget.onMenu,
              compact: true,
              now: widget.now,
            ),
        ]),
      ),
    ]);
  }
}

// ───────────────────────────── epic card

/// An epic (or "งานอื่น") card: header with progress and people, its tasks,
/// and "+ เพิ่มงาน" typed in place.
class CaseWorkEpicCard extends StatefulWidget {
  const CaseWorkEpicCard({
    super.key,
    required this.store,
    required this.group,
    required this.canEdit,
    required this.onOpen,
    required this.onMenu,
    this.onQuickAdd,
    this.onMoreDetail,
    this.filtering = false,
    this.now,
  });

  final CaseWorkStore store;
  final CaseWorkGroup group;
  final bool canEdit;
  final void Function(CaseWorkRow r) onOpen;
  final void Function(CaseWorkRow r) onMenu;

  /// Create a task under this epic from its title; false = keep the text.
  final Future<bool> Function(CaseWorkRow epic, String title)? onQuickAdd;
  final void Function(CaseWorkRow epic, String title)? onMoreDetail;
  final bool filtering;
  final DateTime? now;

  @override
  State<CaseWorkEpicCard> createState() => _CaseWorkEpicCardState();
}

class _CaseWorkEpicCardState extends State<CaseWorkEpicCard> {
  bool _folded = false;
  bool _adding = false;
  bool _saving = false;
  final _ctrl = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final epic = widget.group.epic;
    final t = _ctrl.text.trim();
    if (epic == null || t.isEmpty || _saving || widget.onQuickAdd == null) return;
    setState(() => _saving = true);
    final ok = await widget.onQuickAdd!(epic, t);
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      _ctrl.clear();
      _focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final g = widget.group;
    final epic = g.epic;
    final p = caseWorkGroupProgress(widget.store.rows, g);
    final style = wsTypeStyle(epic == null ? 'task' : 'epic');
    final people = <String, String>{};
    for (final t in g.tasks) {
      final id = '${t.item['assignee_id'] ?? ''}';
      final n = _assigneeName(t.item, widget.store.users);
      if (id.isNotEmpty && id != 'null' && n.isNotEmpty) people[id] = n;
    }
    final title = epic == null ? tr('งานอื่น') : '${epic.item['title'] ?? ''}';
    final itemNo = epic == null ? '' : '${epic.item['item_no'] ?? ''}';
    final folded = _folded && !widget.filtering;

    return Container(
      key: ValueKey('case-work-group-${g.key}'),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(color: theme.cardColor, borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55))),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          expanded: !folded,
          child: InkWell(
            key: ValueKey('case-work-fold-${g.key}'),
            onTap: () => setState(() => _folded = !_folded),
            onLongPress: epic != null && widget.canEdit
                ? () {
                    HapticFeedback.mediumImpact();
                    widget.onMenu(epic);
                  }
                : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(color: style.color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(9)),
                    child: Icon(epic == null ? NxI.listChecks : style.icon, size: 16, color: epic == null ? cs.onSurfaceVariant : style.color),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (itemNo.isNotEmpty && itemNo != 'null')
                        Text(itemNo, style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFF0284C7), fontWeight: FontWeight.w700)),
                      Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  CaseWorkAvatarStack(people: [for (final e in people.entries) (e.key, e.value)]),
                  if (epic != null)
                    IconButton(
                      key: ValueKey('case-work-open-${g.key}'),
                      tooltip: tr('เปิดรายละเอียด'),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(NxI.arrowSquareOut, size: 18, color: cs.onSurfaceVariant),
                      onPressed: () => widget.onOpen(epic),
                    ),
                  AnimatedRotation(
                    turns: folded ? 0 : 0.25,
                    duration: const Duration(milliseconds: 160),
                    child: Icon(NxI.caretRight, size: 18, color: cs.onSurfaceVariant),
                  ),
                ]),
                if (p.total > 0) ...[
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(value: p.done / p.total, minHeight: 5, backgroundColor: cs.surfaceContainerHighest, color: const Color(0xFF10B981)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text('${p.done}/${p.total}', style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant)),
                  ]),
                ],
              ]),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: folded
              ? const SizedBox(width: double.infinity)
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.45)),
                  if (g.tasks.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(tr('ยังไม่มีงานใน Epic นี้'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ),
                  for (var i = 0; i < g.tasks.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 48, color: cs.outlineVariant.withValues(alpha: 0.35)),
                    CaseWorkTaskTile(
                      key: ValueKey('case-work-tile-${g.tasks[i].key}'),
                      store: widget.store,
                      row: g.tasks[i],
                      canEdit: widget.canEdit,
                      onOpen: widget.onOpen,
                      onMenu: widget.onMenu,
                      now: widget.now,
                    ),
                  ],
                  if (epic != null && widget.canEdit && widget.onQuickAdd != null) _quickAdd(context, epic),
                  const SizedBox(height: 4),
                ]),
        ),
      ]),
    );
  }

  Widget _quickAdd(BuildContext context, CaseWorkRow epic) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (!_adding) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: 6, top: 2),
          child: TextButton.icon(
            key: ValueKey('case-work-quick-${epic.key}'),
            onPressed: () {
              setState(() => _adding = true);
              WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
            },
            icon: const Icon(NxI.plus, size: 16),
            label: Text(tr('เพิ่มงาน')),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          key: ValueKey('case-work-quick-input-${epic.key}'),
          controller: _ctrl,
          focusNode: _focus,
          enabled: !_saving,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            isDense: true,
            hintText: tr('ชื่องาน แล้วกด Enter'),
            prefixIcon: const Icon(NxI.checkSquare, size: 18),
            suffixIcon: _saving
                ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                : IconButton(key: ValueKey('case-work-quick-send-${epic.key}'), tooltip: tr('เพิ่ม'), icon: Icon(NxI.check, color: cs.primary), onPressed: _submit),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        Row(children: [
          if (widget.onMoreDetail != null)
            TextButton(
              key: ValueKey('case-work-quick-more-${epic.key}'),
              onPressed: _saving
                  ? null
                  : () {
                      final t = _ctrl.text.trim();
                      _ctrl.clear();
                      setState(() => _adding = false);
                      widget.onMoreDetail!(epic, t);
                    },
              child: Text(tr('เพิ่มรายละเอียด')),
            ),
          const Spacer(),
          TextButton(
            onPressed: _saving
                ? null
                : () {
                    _ctrl.clear();
                    setState(() => _adding = false);
                  },
            child: Text(tr('ปิด')),
          ),
        ]),
      ]),
    );
  }
}
