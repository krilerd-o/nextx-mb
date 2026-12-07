import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/workspace_models.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/review/review_summary_section.dart';
import '../journey/case_flows.dart';
import '../workspace/ws_detail_parts.dart' show showWsLogTimeSheet;
import 'case_manday.dart';
import 'case_relations_tab.dart';
import 'case_sla.dart';
import 'case_work_tab.dart';

/// Shared card shell of the case pages (rounded, hairline border).
class CaseCard extends StatelessWidget {
  const CaseCard({super.key, required this.child, this.title, this.icon, this.trailing, this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 14)});
  final Widget child;
  final String? title;
  final IconData? icon;
  final Widget? trailing;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: padding,
      decoration: BoxDecoration(color: theme.cardColor, borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null) ...[
          Row(children: [
            if (icon != null) ...[
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(9)),
                child: Icon(icon, size: 15, color: cs.primary),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(child: Text(title!, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
            ?trailing,
          ]),
          if (child is! SizedBox || (child as SizedBox).height != 0) const SizedBox(height: 10),
        ],
        child,
      ]),
    );
  }
}

/// Wall-clock case time (`2026-12-06 09:30`) → `06/12/2026 09:30`.
String caseWallText(Object? v, {bool time = true}) {
  final ms = caseWallMs(v);
  if (ms == null) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  String two(int n) => '$n'.padLeft(2, '0');
  final date = '${two(d.day)}/${two(d.month)}/${d.year}';
  return time && '$v'.length > 10 ? '$date ${two(d.hour)}:${two(d.minute)}' : date;
}

String _plain(Object? html) => '${html ?? ''}'
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</p>\s*<p[^>]*>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .trim();

String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

String _ownerId(Map<String, dynamic> row) {
  final v = '${row['smownerid'] ?? row['assign_to'] ?? ''}';
  return v == '0' || v == 'null' ? '' : v;
}

// ─────────────────────────────────────────────────────────── KPI strip

/// The web's `CaseKpiStrip`: การกระทำ · SLA / เวลาเปิด · ผู้รับผิดชอบ / เวลา · งานบนบอร์ด.
class CaseKpiStrip extends StatefulWidget {
  const CaseKpiStrip({
    super.key,
    required this.caseId,
    required this.row,
    required this.canEdit,
    required this.users,
    required this.onAction,
    required this.onGoWork,
    this.progress,
    this.loggedMinutes,
  });

  final String caseId;
  final Map<String, dynamic> row;
  final bool canEdit;
  final Map<String, String> users;
  final void Function(String action) onAction;
  final VoidCallback onGoWork;
  final Map<String, dynamic>? progress;
  final int? loggedMinutes;

  @override
  State<CaseKpiStrip> createState() => _CaseKpiStripState();
}

class _CaseKpiStripState extends State<CaseKpiStrip> {
  Map<String, dynamic>? _calendar;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    context.read<AppConfig>().apiClient.getCaseSlaCalendar().then((c) => mounted ? setState(() => _calendar = c) : null).catchError((_) => null);
    // Live countdown, every minute like the web.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  static const _hints = {
    'open': ('รอรับเคส', 'กดรับเคสเพื่อเริ่มดำเนินการ'),
    'waiting': ('รอตอบรับ', 'ผู้รับผิดชอบต้องกดรับเคส'),
    'forwarded': ('ถูกส่งต่อ', 'ผู้รับคนใหม่ต้องกดรับเคส'),
    'accepted': ('รับแล้ว', 'เริ่มทำงาน หรือส่งต่อได้'),
    'in_progress': ('กำลังดำเนินการ', 'ปิดเคสเมื่อเสร็จ หรือส่งต่อ/ยกเลิก'),
    'closed': ('ปิดแล้ว', 'ไม่มีคำสั่งเพิ่มสำหรับสถานะนี้'),
    'cancelled': ('ยกเลิกแล้ว', 'ไม่มีคำสั่งเพิ่มสำหรับสถานะนี้'),
    'other': ('สถานะอื่น', 'เลือกคำสั่งด้านล่างตามสิทธิ์ของคุณ'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final row = widget.row;
    final kind = classifyCaseStatus(row['case_status']);
    final hint = _hints[kind] ?? _hints['other']!;
    // Shown to everyone like the web: the flow explains a missing permission.
    final actions = caseActions(row['case_status']);
    final sla = resolveCaseSla(row, calendar: _calendar);
    final owner = widget.users[_ownerId(row)] ?? '';
    final est = int.tryParse('${row['estimate_workday'] ?? row['original_estimate_minutes'] ?? ''}') ?? 0;
    final p = widget.progress;
    final total = int.tryParse('${p?['total'] ?? 0}') ?? 0;
    final done = int.tryParse('${p?['done'] ?? 0}') ?? 0;
    final pct = int.tryParse('${p?['percent'] ?? 0}') ?? 0;
    final workState = total == 0
        ? 'ยังไม่มีงาน'
        : done >= total
            ? 'เสร็จครบ'
            : done > 0
                ? 'กำลังทำ'
                : 'ยังไม่เริ่ม';

    Widget card(String key, String label, IconData icon, Color color, List<Widget> body, {VoidCallback? onTap, double? width = 216}) => Container(
          key: ValueKey('case-kpi-$key'),
          width: width,
          margin: EdgeInsets.only(right: width == null ? 0 : 10),
          decoration: BoxDecoration(color: theme.cardColor, borderRadius: BorderRadius.circular(18), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55))),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(icon, size: 15, color: color),
                    const SizedBox(width: 6),
                    Expanded(child: Text(tr(label), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700, letterSpacing: 0.3))),
                  ]),
                  const SizedBox(height: 8),
                  ...body,
                ]),
              ),
            ),
          ),
        );

    final slaColor = sla.tone(cs);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      card('actions', 'การกระทำ', NxI.lightning, cs.primary, width: null, [
        Text(tr(hint.$1), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        Text(tr(widget.canEdit ? hint.$2 : 'ไม่มีสิทธิ์ดำเนินการบนเคสนี้'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final a in actions)
              a == 'cancel'
                  ? OutlinedButton.icon(
                      key: ValueKey('case-btn-$a'),
                      style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFE11D48), visualDensity: VisualDensity.compact),
                      onPressed: () => widget.onAction(a),
                      icon: const Icon(NxI.x, size: 16),
                      label: Text(caseActionLabel(a)),
                    )
                  : (a == actions.first ? FilledButton.icon : FilledButton.tonalIcon)(
                      key: ValueKey('case-btn-$a'),
                      style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: () => widget.onAction(a),
                      icon: Icon(switch (a) { 'accept' => NxI.check, 'close' => NxI.flag, 'wait' => NxI.pause, 'resume' => NxI.play, _ => NxI.arrowRight }, size: 16),
                      label: Text(caseActionLabel(a)),
                    ),
          ]),
        ],
      ]),
      const SizedBox(height: 10),
      // Cards as tall as the tallest one (text scale safe), scrolled sideways.
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          card('sla', 'SLA / เวลาเปิด', NxI.clock, slaColor, [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: slaColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
              child: Text(tr(sla.status), style: theme.textTheme.labelSmall?.copyWith(color: slaColor, fontWeight: FontWeight.w800)),
            ),
            if (sla.countdown.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(tr(sla.countdown), key: const ValueKey('case-sla-countdown'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: sla.state == 'breached' || sla.state == 'due_soon' ? slaColor : null)),
            ],
            if (sla.state != 'closed')
              Text(
                [
                  if (sla.hoursOpen != null && sla.state != 'none') '${tr('เปิดมา')} ${caseSlaDurationText(sla.hoursOpen!)}',
                  if ('${row['due_datetime'] ?? ''}'.isNotEmpty) '${tr('กำหนด')} ${caseWallText(row['due_datetime'])}',
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            if (sla.progress != null && sla.state != 'closed' && sla.state != 'none') ...[
              const Spacer(),
              ClipRRect(borderRadius: BorderRadius.circular(99), child: LinearProgressIndicator(value: sla.progress! / 100, minHeight: 4, color: slaColor, backgroundColor: cs.surfaceContainerHighest)),
            ],
          ]),
          card('owner', 'ผู้รับผิดชอบ / เวลา', NxI.user, const Color(0xFF6366F1), [
            Row(children: [
              if (owner.isNotEmpty) ...[NxAvatar(label: owner, size: 26, imageUrl: nxUserPhotos[_ownerId(row)]), const SizedBox(width: 8)],
              Expanded(child: Text(owner.isEmpty ? tr('ไม่มีผู้รับผิดชอบ') : owner, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: 6),
            Text('${tr('ประมาณการ')} ${est > 0 ? formatMinutes(est) : '—'}', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            Text('${tr('ลงเวลาแล้ว')} ${formatMinutes(widget.loggedMinutes ?? 0).isEmpty ? '0m' : formatMinutes(widget.loggedMinutes ?? 0)}', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
          card('work', 'งานบนบอร์ด', NxI.kanban, const Color(0xFF10B981), [
            Text(tr(workState), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            Text(total == 0 ? tr('ยังไม่ผูกงานบนบอร์ดบริการ') : '${tr('เสร็จ')} $done/$total · $pct%', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            const Spacer(),
            if (total > 0)
              ClipRRect(borderRadius: BorderRadius.circular(99), child: LinearProgressIndicator(value: done / total, minHeight: 4, color: const Color(0xFF10B981), backgroundColor: cs.surfaceContainerHighest)),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(key: const ValueKey('case-kpi-open-work'), style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact), onPressed: widget.onGoWork, child: Text(tr('เปิดแท็บงาน'))),
            ),
          ], onTap: widget.onGoWork),
          ]),
        ),
      ),
    ]);
  }
}

// ─────────────────────────────────────────────────────────── profile

/// The web's profile pane (`CrmMarketingDetailSidebar` for case): channel,
/// type, priority, owner, customer account + contact, "ดูรายละเอียดทั้งหมด".
class CaseProfileCard extends StatelessWidget {
  const CaseProfileCard({super.key, required this.row, required this.users, required this.related, required this.onOpen, required this.onAllDetails});
  final Map<String, dynamic> row;
  final Map<String, String> users;

  /// `/related` groups (accounts / contacts).
  final List<Map<String, dynamic>> related;
  final void Function(String module, String id) onOpen;
  final VoidCallback onAllDetails;

  List<Map<String, dynamic>> _items(String key) => extractMapList(related.where((g) => g['key'] == key).firstOrNull?['items']);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    String v(String k) => '${row[k] ?? ''}'.trim();
    final rows = <(String, String)>[
      if (v('case_received_on').isNotEmpty) ('ช่องทางรับเรื่อง', v('case_received_on')),
      if (v('case_type').isNotEmpty) ('ประเภทเคส', v('case_type')),
      if (v('case_priority').isNotEmpty) ('ความสำคัญ', v('case_priority')),
      if (users[_ownerId(row)] != null) ('ผู้รับผิดชอบ', users[_ownerId(row)]!),
      if (v('case_topic').isNotEmpty) ('หัวข้อ', v('case_topic')),
      if (v('open_datetime').isNotEmpty) ('วันเปิด', caseWallText(row['open_datetime'])),
    ];
    final accounts = _items('accounts');
    final contacts = _items('contacts');
    Widget party(String module, Map<String, dynamic> it, IconData icon, Color color) => InkWell(
          key: ValueKey('case-profile-$module-${it['id']}'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => onOpen('${it['module'] ?? module}', '${it['id']}'),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, size: 18, color: color),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${it['title'] ?? '—'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(
                    [tr(module == 'account' ? 'บัญชีลูกค้า' : 'ผู้ติดต่อ'), if ('${it['subtitle'] ?? ''}'.isNotEmpty) '${it['subtitle']}', if ('${it['role'] ?? ''}'.isNotEmpty) '${it['role']}'].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ]),
              ),
              Icon(NxI.caretRight, size: 16, color: cs.onSurfaceVariant),
            ]),
          ),
        );
    return CaseCard(
      key: const ValueKey('case-profile'),
      title: tr('ข้อมูลโปรไฟล์'),
      icon: NxI.idCard,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final a in accounts) party('account', a, NxI.buildings, const Color(0xFF2563EB)),
        for (final c in contacts) party('contact', c, NxI.user, const Color(0xFF0891B2)),
        if (accounts.isEmpty && contacts.isEmpty)
          Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(tr('ยังไม่ผูกลูกค้ากับเคสนี้'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
        if (rows.isNotEmpty) ...[
          Divider(height: 18, color: cs.outlineVariant.withValues(alpha: 0.5)),
          Wrap(runSpacing: 10, children: [
            for (final r in rows)
              FractionallySizedBox(
                widthFactor: 0.5,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr(r.$1), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 2),
                    Text(r.$2, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
          ]),
        ],
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(key: const ValueKey('case-profile-all'), onPressed: onAllDetails, icon: const Icon(NxI.caretRight, size: 16), label: Text(tr('ดูรายละเอียดทั้งหมด'))),
        ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────── descriptions

/// รายละเอียดเปิดเคส / ปิดเคส (`CaseDetailDescriptionBox`), editable.
class CaseDescriptionBox extends StatefulWidget {
  const CaseDescriptionBox({
    super.key,
    required this.caseId,
    required this.row,
    required this.field,
    required this.title,
    required this.canEdit,
    required this.onSaved,
    this.fallbackField,
    this.syncField,
    this.collapsed = false,
  });
  final String caseId;
  final Map<String, dynamic> row;
  final String field;
  final String title;
  final bool canEdit;
  final VoidCallback onSaved;
  final String? fallbackField;
  final String? syncField;
  final bool collapsed;

  @override
  State<CaseDescriptionBox> createState() => _CaseDescriptionBoxState();
}

class _CaseDescriptionBoxState extends State<CaseDescriptionBox> {
  late bool _open = !widget.collapsed;
  bool _more = false;

  String get _text {
    final t = _plain(widget.row[widget.field]);
    return t.isNotEmpty || widget.fallbackField == null ? t : _plain(widget.row[widget.fallbackField]);
  }

  Future<void> _edit() async {
    final ctrl = TextEditingController(text: _text);
    final next = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr(widget.title), style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          TextField(
            key: ValueKey('case-desc-input-${widget.field}'),
            controller: ctrl,
            autofocus: true,
            minLines: 5,
            maxLines: 12,
            decoration: InputDecoration(hintText: tr(widget.field == 'case_description_open' ? 'รายละเอียดการเปิดเคส…' : 'รายละเอียดการปิดเคส…'), border: OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
          ),
          const SizedBox(height: 10),
          FilledButton(key: ValueKey('case-desc-save-${widget.field}'), onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('บันทึก'))),
        ]),
      ),
    );
    if (next == null || !mounted || next.trim() == _text) return;
    final html = next.trim().isEmpty ? '' : '<p>${_esc(next.trim()).replaceAll('\n', '<br>')}</p>';
    try {
      await context.read<AppConfig>().apiClient.putEntity('case', widget.caseId, {widget.field: html, if (widget.syncField != null) widget.syncField!: html});
      HapticFeedback.lightImpact();
      widget.onSaved();
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final text = _text;
    return CaseCard(
      key: ValueKey('case-desc-${widget.field}'),
      title: tr(widget.title),
      icon: widget.field == 'case_description_open' ? NxI.fileText : NxI.flag,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (widget.canEdit && _open) IconButton(key: ValueKey('case-desc-edit-${widget.field}'), tooltip: tr('แก้ไข'), visualDensity: VisualDensity.compact, icon: const Icon(NxI.pencilSimple, size: 18), onPressed: _edit),
        IconButton(
          tooltip: tr(_open ? 'ย่อ' : 'ขยาย'),
          visualDensity: VisualDensity.compact,
          icon: AnimatedRotation(turns: _open ? 0.5 : 0, duration: const Duration(milliseconds: 160), child: const Icon(NxI.caretDown, size: 18)),
          onPressed: () => setState(() => _open = !_open),
        ),
      ]),
      child: !_open
          ? const SizedBox.shrink()
          : text.isEmpty
              ? InkWell(
                  onTap: widget.canEdit ? _edit : null,
                  child: Text(tr(widget.canEdit ? 'แตะเพื่อเพิ่มรายละเอียด' : 'ไม่มีรายละเอียด'), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                )
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _more ? SelectableText(text, style: theme.textTheme.bodyMedium?.copyWith(height: 1.5)) : Text(text, maxLines: 6, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(height: 1.5)),
                  if (!_more && ('\n'.allMatches(text).length > 5 || text.length > 320))
                    TextButton(style: TextButton.styleFrom(padding: EdgeInsets.zero), onPressed: () => setState(() => _more = true), child: Text(tr('ดูเพิ่ม'))),
                ]),
    );
  }
}

// ─────────────────────────────────────────────────────────── time log

/// บันทึกวันเวลา / ลงเวลาและประวัติสถานะ (`CaseDetailProgressTab` logs):
/// dates, owner, estimate, actual (+อัปเดต), logged (+ลงเวลา), worklog and
/// status history.
class CaseTimeLogCard extends StatefulWidget {
  const CaseTimeLogCard({super.key, required this.caseId, required this.row, required this.canEdit, required this.users, required this.onChanged, this.title = 'บันทึกวันเวลา', this.statusHistory = false});
  final String caseId;
  final Map<String, dynamic> row;
  final bool canEdit;
  final Map<String, String> users;
  final VoidCallback onChanged;
  final String title;

  /// The detail tab's card also lists status changes.
  final bool statusHistory;

  @override
  State<CaseTimeLogCard> createState() => CaseTimeLogCardState();
}

class CaseTimeLogCardState extends State<CaseTimeLogCard> {
  List<Map<String, dynamic>>? _logs;
  List<Map<String, dynamic>>? _events;
  bool _logsOpen = false;
  bool _eventsOpen = false;
  bool _recomputing = false;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  int get loggedMinutes => (_logs ?? const []).fold(0, (s, w) => s + (int.tryParse('${w['time_spent_minutes'] ?? 0}') ?? 0));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await _api.getCaseWorklogs(widget.caseId);
      if (mounted) setState(() => _logs = l);
    } catch (_) {
      if (mounted) setState(() => _logs = const []);
    }
    if (widget.statusHistory) {
      try {
        final e = await _api.getCaseStatusEvents(widget.caseId);
        if (mounted) setState(() => _events = e);
      } catch (_) {
        if (mounted) setState(() => _events = const []);
      }
    }
  }

  Future<void> _logTime() async {
    final r = await showWsLogTimeSheet(context, logged: loggedMinutes, estimate: int.tryParse('${widget.row['estimate_workday'] ?? ''}'));
    if (r == null || !mounted) return;
    try {
      await _api.addCaseWorklog(widget.caseId, {
        'time_spent_minutes': r.minutes,
        if (r.remaining != null) 'time_remaining_minutes': r.remaining,
        if ((r.description ?? '').trim().isNotEmpty) 'work_description': r.description!.trim(),
        if (r.startedAt != null) 'started_at': r.startedAt,
      });
      HapticFeedback.mediumImpact();
      setState(() => _logsOpen = true);
      await _load();
      widget.onChanged();
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  Future<void> _recompute() async {
    setState(() => _recomputing = true);
    try {
      await _api.recomputeCaseActualWorkday(widget.caseId);
      widget.onChanged();
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    } finally {
      if (mounted) setState(() => _recomputing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final row = widget.row;
    String mins(Object? v) {
      final n = int.tryParse('${v ?? ''}') ?? 0;
      final s = formatMinutes(n);
      return s.isEmpty ? '0m' : s;
    }

    final est = int.tryParse('${row['estimate_workday'] ?? row['original_estimate_minutes'] ?? ''}') ?? 0;
    final meta = <(String, String, Widget?)>[
      ('วันเปิด', caseWallText(row['open_datetime']), null),
      ('รับงาน', caseWallText(row['acknowledge_datetime']), null),
      ('กำหนดส่ง', caseWallText(row['due_datetime']), null),
      ('ผู้รับผิดชอบ', widget.users[_ownerId(row)] ?? '—', null),
      ('เวลางานเคส', est > 0 ? formatMinutes(est) : '—', null),
      (
        'เวลาทำงานจริง',
        mins(row['actual_workday']),
        widget.canEdit ? _chip(context, _recomputing ? 'กำลังอัปเดต…' : 'อัปเดต', _recomputing ? null : _recompute, const ValueKey('case-actual-update')) : null,
      ),
      ('ลงเวลารวม', _logs == null ? '…' : mins(loggedMinutes), widget.canEdit ? _chip(context, 'ลงเวลา', _logTime, const ValueKey('case-log-time')) : null),
    ];
    Widget fold(String label, int? count, bool open, VoidCallback onTap, Key key) => InkWell(
          key: key,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              AnimatedRotation(turns: open ? 0 : -0.25, duration: const Duration(milliseconds: 160), child: Icon(NxI.caretDown, size: 16, color: cs.onSurfaceVariant)),
              const SizedBox(width: 6),
              Expanded(child: Text(tr(label), style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant))),
              Text(count == null ? '…' : '$count', style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
            ]),
          ),
        );
    return CaseCard(
      key: const ValueKey('case-time-log'),
      title: tr(widget.title),
      icon: NxI.clock,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(runSpacing: 12, children: [
          for (final m in meta)
            FractionallySizedBox(
              widthFactor: 0.5,
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr(m.$1), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 2),
                  Row(children: [
                    Flexible(child: Text(m.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700))),
                    if (m.$3 != null) ...[const SizedBox(width: 6), m.$3!],
                  ]),
                ]),
              ),
            ),
        ]),
        Divider(height: 22, color: cs.outlineVariant.withValues(alpha: 0.5)),
        fold('ประวัติลงเวลา', _logs?.length, _logsOpen, () => setState(() => _logsOpen = !_logsOpen), const ValueKey('case-worklogs-fold')),
        if (_logsOpen)
          if ((_logs ?? const []).isEmpty)
            Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(tr('ยังไม่มีประวัติลงเวลาบนเคสนี้'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)))
          else
            for (final w in _logs!) _worklog(context, w),
        if (widget.statusHistory) ...[
          fold('ประวัติการปรับสถานะ', _events?.length, _eventsOpen, () => setState(() => _eventsOpen = !_eventsOpen), const ValueKey('case-status-events-fold')),
          if (_eventsOpen)
            if ((_events ?? const []).isEmpty)
              Text(tr('ยังไม่มีประวัติเปลี่ยนสถานะ'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))
            else
              for (final e in _events!)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: '${caseWallText(e['at'])}${'${e['user_name'] ?? ''}'.isEmpty ? '' : ' · ${e['user_name']}'}\n', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                    TextSpan(text: '${caseActionLabel('${e['action'] ?? ''}')}  ', style: const TextStyle(fontWeight: FontWeight.w700)),
                    TextSpan(text: '${e['from_status'] ?? tr('(ว่าง)')} → ${e['to_status'] ?? '—'}'),
                  ])),
                ),
        ],
      ]),
    );
  }

  Widget _chip(BuildContext context, String label, VoidCallback? onTap, Key key) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(8)),
        child: Text(tr(label), style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700, color: onTap == null ? cs.onSurfaceVariant : cs.primary)),
      ),
    );
  }

  Widget _worklog(BuildContext context, Map<String, dynamic> w) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final m = int.tryParse('${w['time_spent_minutes'] ?? 0}') ?? 0;
    final who = '${w['user_name'] ?? ''}'.trim().isNotEmpty ? '${w['user_name']}' : (widget.users['${w['user_id']}'] ?? '—');
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: const Color(0xFF0EA5E9).withValues(alpha: 0.07), borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 46,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(color: const Color(0xFF0EA5E9).withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
          child: Text(formatMinutes(m).isEmpty ? '${m}m' : formatMinutes(m), textAlign: TextAlign.center, style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w800, color: const Color(0xFF0369A1))),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(who, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
            Text(caseWallText(w['started_at'] ?? w['created_at']), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            if ('${w['work_description'] ?? ''}'.trim().isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 3), child: Text('${w['work_description']}', maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall)),
          ]),
        ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────── overview tab

/// Users of the business: id → display name.
Future<Map<String, String>> caseUserNames(ApiClient api) async {
  try {
    final list = await api.getUsersCached();
    return {for (final u in list) '${u['id'] ?? u['user_id']}': userDisplayName(u)};
  } catch (_) {
    return const {};
  }
}

/// ภาพรวม (the web's `CaseOverviewDashboard`): KPI strip, profile, the open /
/// close descriptions, work, activities, review, contract manday and the
/// time log.
class CaseOverviewTab extends StatefulWidget {
  const CaseOverviewTab({
    super.key,
    required this.caseId,
    required this.row,
    required this.canEdit,
    required this.onAction,
    required this.onGoTab,
    required this.onOpen,
    required this.onChanged,
    this.reviewAnchor,
    this.mandayAnchor,
  });

  final String caseId;
  final Map<String, dynamic> row;
  final bool canEdit;
  final void Function(String action) onAction;
  final void Function(String tab) onGoTab;
  final void Function(String module, String id) onOpen;

  /// The case record changed (description / worklog): reload it.
  final VoidCallback onChanged;
  final GlobalKey? reviewAnchor;
  final GlobalKey? mandayAnchor;

  @override
  State<CaseOverviewTab> createState() => _CaseOverviewTabState();
}

class _CaseOverviewTabState extends State<CaseOverviewTab> {
  Map<String, String> _users = const {};
  List<Map<String, dynamic>> _related = const [];
  Map<String, dynamic>? _progress;
  int? _logged;
  int _tick = 0;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    caseUserNames(_api).then((u) => mounted ? setState(() => _users = u) : null);
    _api.getEntityRelated('case', widget.caseId).then((d) => mounted ? setState(() => _related = extractMapList(d['groups'])) : null).catchError((_) => null);
    _loadLogged();
  }

  Future<void> _loadLogged() async {
    try {
      final l = await _api.getCaseWorklogs(widget.caseId);
      final sum = l.fold<int>(0, (s, w) => s + (int.tryParse('${w['time_spent_minutes'] ?? 0}') ?? 0));
      if (mounted) setState(() => _logged = sum);
    } catch (_) {}
  }

  void _changed() {
    setState(() => _tick++);
    _loadLogged();
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final closed = classifyCaseStatus(row['case_status']) == 'closed';
    const gap = SizedBox(height: 12);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      CaseKpiStrip(
        caseId: widget.caseId,
        row: row,
        canEdit: widget.canEdit,
        users: _users,
        onAction: widget.onAction,
        onGoWork: () => widget.onGoTab('work'),
        progress: _progress,
        loggedMinutes: _logged,
      ),
      gap,
      CaseProfileCard(row: row, users: _users, related: _related, onOpen: widget.onOpen, onAllDetails: () => widget.onGoTab('info')),
      gap,
      CaseDescriptionBox(caseId: widget.caseId, row: row, field: 'case_description_open', title: 'รายละเอียดเปิดเคส', canEdit: widget.canEdit, onSaved: widget.onChanged),
      gap,
      CaseDescriptionBox(
        caseId: widget.caseId,
        row: row,
        field: 'case_description_closed',
        fallbackField: 'case_solution_answer',
        syncField: 'case_solution_answer',
        title: 'รายละเอียดปิดเคส',
        canEdit: widget.canEdit,
        collapsed: !closed,
        onSaved: widget.onChanged,
      ),
      gap,
      CaseWorkPanel(
        caseId: widget.caseId,
        row: row,
        canEdit: widget.canEdit,
        limit: 6,
        onSeeAll: () => widget.onGoTab('work'),
        onChanged: (p) => setState(() => _progress = p),
      ),
      gap,
      CaseRelationsPanel(caseId: widget.caseId, row: row, canEdit: widget.canEdit, onOpen: widget.onOpen, includeKeys: const ['activities'], showChrome: false, reloadToken: _tick),
      KeyedSubtree(
        key: widget.reviewAnchor,
        child: ReviewSummarySection(module: 'case', id: widget.caseId, reloadToken: row['modifiedtime'], canEdit: widget.canEdit, margin: const EdgeInsets.only(bottom: 12)),
      ),
      KeyedSubtree(key: widget.mandayAnchor, child: CaseMandayPanel(id: widget.caseId, row: row, canEdit: widget.canEdit)),
      gap,
      CaseTimeLogCard(key: ValueKey('case-time-log-$_tick'), caseId: widget.caseId, row: row, canEdit: widget.canEdit, users: _users, onChanged: _changed),
    ]);
  }
}
