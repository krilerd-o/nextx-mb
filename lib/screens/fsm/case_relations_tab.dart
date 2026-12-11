import 'package:dio/dio.dart' show MultipartFile;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../services/file_open.dart';
import '../../widgets/fields/nx_entity_picker_sheet.dart';
import '../../widgets/fields/nx_pick_option.dart';
import '../../widgets/nx_attachments.dart' show openNxImageViewer;
import '../../widgets/nx_icons.dart';
import '../calendar/activity_form_screen.dart';
import '../crm/entity_create_screen.dart';
import '../crm/entity_detail_parts.dart' show pickAttachments;
import 'case_overview_tab.dart' show CaseCard, caseWallText;

/// One relation box of the web's `CASE_RELATION_BOXES` (work has its own tab;
/// job orders / quotations are "coming soon" on the web and left out).
class CaseRelationBox {
  const CaseRelationBox(this.key, this.kind, this.module, this.label, this.icon, this.color, {this.defaultOpen = false});
  final String key;
  final String kind;
  final String module;
  final String label;
  final IconData icon;
  final Color color;
  final bool defaultOpen;
}

const kCaseRelationBoxes = <CaseRelationBox>[
  CaseRelationBox('mails', 'mail', '', 'อีเมลที่เกี่ยวข้อง', NxI.envelope, Color(0xFFF59E0B), defaultOpen: true),
  CaseRelationBox('activities', 'activity', 'activity', 'กิจกรรม', NxI.calendarCheck, Color(0xFF8B5CF6), defaultOpen: true),
  CaseRelationBox('contracts', 'contract', 'service_contract', 'สัญญาบริการ', NxI.fileText, Color(0xFF0EA5E9)),
  CaseRelationBox('files', 'file', 'file', 'ไฟล์', NxI.paperclip, Color(0xFF64748B)),
  CaseRelationBox('leads', 'lead', 'lead', 'ผู้มุ่งหวัง', NxI.megaphone, Color(0xFFEC4899)),
  CaseRelationBox('accounts', 'account', 'account', 'บัญชีลูกค้า', NxI.buildings, Color(0xFF2563EB)),
  CaseRelationBox('contacts', 'contact', 'contact', 'ผู้ติดต่อ', NxI.user, Color(0xFF0891B2)),
];

const _mailLinkKind = {'opened_from': 'เปิดเคส', 'commented_from': 'ตอบเข้าเคส', 'child_of_thread': 'เคสลูก'};

/// Values a new related record starts with (`buildRelatedCreatePreset`).
Map<String, dynamic> caseRelatedCreatePreset(String kind, Map<String, dynamic> row, String caseId) {
  String s(String k) => '${row[k] ?? ''}'.trim();
  String? id(String k) {
    final v = s(k);
    return v.isEmpty || v == '0' || v == 'null' ? null : v;
  }

  final customer = s('customer_name');
  final account = s('account_name').isNotEmpty ? s('account_name') : customer;
  final parts = customer.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
  final first = parts.isEmpty ? '' : parts.first;
  final last = parts.length > 1 ? parts.sublist(1).join(' ') : '';
  final caseName = s('case_name').isNotEmpty ? s('case_name') : s('case_no');
  Map<String, dynamic> clean(Map<String, dynamic> m) => m..removeWhere((_, v) => v == null || (v is String && v.isEmpty));
  return switch (kind) {
    'lead' => clean({'lead_firstname': first, 'lead_lastname': last, 'lead_name': customer, 'mobile_1st': s('customer_mobile'), 'email_1st': s('customer_email'), 'company_name': account}),
    'account' => clean({'account_name': account, 'mobile_1st': s('customer_mobile'), 'email_1st': s('customer_email')}),
    'contact' => clean({'contact_firstname': first, 'contact_lastname': last, 'mobile_1st': s('customer_mobile'), 'email_1st': s('customer_email'), 'account_id': id('related_account_id')}),
    'activity' => clean({
        'subject': caseName.isNotEmpty ? caseName : customer,
        'related_module': 'case',
        'related_id': caseId,
        'customer_name': customer,
        'customer_mobile': s('customer_mobile'),
        'customer_email': s('customer_email'),
        'account_name': account,
      }),
    'contract' => clean({
        'related_case_id': caseId,
        'related_account_id': id('related_account_id'),
        'related_contact_id': id('related_contact_id'),
        'customer_name': customer.isNotEmpty ? customer : account,
        'contract_name': caseName,
      }),
    _ => <String, dynamic>{},
  };
}

/// The web's `CaseDetailRelations` (hideWork): one collapsible card per box,
/// link / create / upload / unlink, "only boxes with data" filter.
class CaseRelationsPanel extends StatefulWidget {
  const CaseRelationsPanel({
    super.key,
    required this.caseId,
    required this.row,
    required this.canEdit,
    required this.onOpen,
    this.includeKeys,
    this.showChrome = true,
    this.onChanged,
    this.reloadToken = 0,
    this.itemLimit,
    this.onSeeAll,
    this.onCounts,
  });

  final String caseId;
  final Map<String, dynamic> row;
  final bool canEdit;
  final void Function(String module, String id) onOpen;

  /// Only these box keys (overview: activities).
  final List<String>? includeKeys;
  final bool showChrome;
  final VoidCallback? onChanged;
  final int reloadToken;

  /// Overview: the first rows of each box, then "ดูทั้งหมด" ([onSeeAll]).
  final int? itemLimit;
  final VoidCallback? onSeeAll;

  /// Every linked record across the boxes (the tab badge).
  final void Function(int total)? onCounts;

  @override
  State<CaseRelationsPanel> createState() => _CaseRelationsPanelState();
}

class _CaseRelationsPanelState extends State<CaseRelationsPanel> {
  static bool _showAllPref = false;

  List<Map<String, dynamic>> _groups = const [];
  List<Map<String, dynamic>> _mails = const [];
  bool _loading = true;
  bool _busy = false;
  late bool _showAll = widget.showChrome ? _showAllPref : true;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CaseRelationsPanel old) {
    super.didUpdateWidget(old);
    if (old.reloadToken != widget.reloadToken || old.caseId != widget.caseId) _load(quiet: true);
  }

  bool _has(String key) => widget.includeKeys == null || widget.includeKeys!.contains(key);

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => _loading = true);
    try {
      final d = await _api.getEntityRelated('case', widget.caseId);
      _groups = extractMapList(d['groups']);
    } catch (_) {
      _groups = const [];
    }
    if (_has('mails')) {
      try {
        _mails = await _api.getCaseRelatedMails(widget.caseId);
      } catch (_) {
        _mails = const [];
      }
    }
    if (mounted) {
      setState(() => _loading = false);
      widget.onCounts?.call(kCaseRelationBoxes.where((b) => _has(b.key)).fold<int>(0, (n, b) => n + _items(b).length));
    }
  }

  List<Map<String, dynamic>> _items(CaseRelationBox b) => b.key == 'mails' ? _mails : extractMapList(_groups.where((g) => g['key'] == b.key).firstOrNull?['items']);

  Future<void> _run(Future<void> Function() op, String failText) async {
    setState(() => _busy = true);
    try {
      await op();
      HapticFeedback.lightImpact();
      await _load(quiet: true);
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('${tr(failText)}: ${tr(formatApiError(e))}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _linkTo(CaseRelationBox b, String targetId) => _run(() async {
        if (b.kind == 'lead') {
          await _api.putEntity('case', widget.caseId, {'related_lead_id': targetId});
        } else if (b.kind == 'activity') {
          await _api.putEntity('activity', targetId, {'related_module': 'case', 'related_id': widget.caseId});
        } else {
          await _api.addCaseRelation(widget.caseId, b.kind, {'id': targetId});
        }
      }, 'ผูกข้อมูลไม่สำเร็จ');

  Future<void> _link(CaseRelationBox b) async {
    final exclude = {for (final it in _items(b)) '${it['id']}'};
    final accountId = '${widget.row['related_account_id'] ?? ''}';
    final opt = await showNxEntityPickerSheet(
      context: context,
      title: '${tr('ผูกข้อมูล')} · ${tr(b.label)}',
      search: (q) async {
        final page = await _api.getEntityList(
          b.module,
          q: q,
          limit: 40,
          extra: b.kind == 'contact' && accountId.isNotEmpty && accountId != '0' && accountId != 'null' ? {'account_id_any': accountId} : null,
        );
        return [
          for (final r in page.items)
            if (!exclude.contains(strId(r['id']))) NxPickOption(value: strId(r['id']), label: entityTitle(r, module: b.module)),
        ];
      },
    );
    if (opt == null || !mounted) return;
    await _linkTo(b, opt.value);
  }

  Future<void> _create(CaseRelationBox b) async {
    if (b.kind == 'activity') {
      // The app's own activity form (type, time, people, location), linked to this case.
      final row = widget.row;
      String v(String k) => '${row[k] ?? ''}'.trim();
      final title = [v('case_no'), v('case_name')].where((e) => e.isNotEmpty).join(' ');
      final saved = await nxPush<bool>(
        context,
        ActivityFormScreen(
          title: 'สร้างกิจกรรม',
          initial: {
            'related_module': 'case',
            'related_id': int.tryParse(widget.caseId) ?? widget.caseId,
            'subject': title,
            if (v('customer_name').isNotEmpty) 'customer_name': v('customer_name'),
            if (v('customer_email').isNotEmpty) 'customer_email': v('customer_email'),
            if (v('customer_mobile').isNotEmpty) 'customer_mobile': v('customer_mobile'),
            if (v('account_name').isNotEmpty) 'account_name': v('account_name'),
          },
        ),
        root: true,
      );
      if (!mounted) return;
      await _load(quiet: true);
      if (saved == true) widget.onChanged?.call();
      return;
    }
    String? newId;
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => EntityCreateScreen(
        module: b.module,
        title: '${tr('สร้าง')}${tr(b.label)}',
        initialValues: caseRelatedCreatePreset(b.kind, widget.row, widget.caseId),
        genericForm: true,
        onCreated: (id, _) => newId = id,
      ),
    ));
    if (!mounted) return;
    if (newId != null && newId!.isNotEmpty) {
      await _linkTo(b, newId!);
    } else if (saved == true) {
      await _load(quiet: true);
    }
  }

  Future<void> _upload() async {
    final List<MultipartFile> files = await pickAttachments(context);
    if (files.isEmpty || !mounted) return;
    await _run(() async {
      final res = await _api.uploadFiles(files);
      for (final f in extractMapList(res['list'] ?? res['files'] ?? res['items'])) {
        final fid = int.tryParse('${f['id']}') ?? 0;
        if (fid > 0) await _api.addCaseRelation(widget.caseId, 'file', {'file_id': fid});
      }
    }, 'อัปโหลดไม่สำเร็จ');
  }

  Future<void> _unlink(CaseRelationBox b, Map<String, dynamic> it) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('case-rel-unlink-dialog'),
        title: Text(tr('ยกเลิกลิงก์')),
        content: Text(tr('ต้องการยกเลิกการผูกรายการนี้กับเคสหรือไม่?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('case-rel-unlink-ok'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ยกเลิกลิงก์'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final id = '${it['id']}';
    await _run(() async {
      if (b.kind == 'lead') {
        await _api.putEntity('case', widget.caseId, {'related_lead_id': null});
      } else if (b.kind == 'activity') {
        await _api.putEntity('activity', id, {'related_module': null, 'related_id': null});
      } else {
        await _api.removeCaseRelation(widget.caseId, b.kind, id);
      }
    }, 'ยกเลิกลิงก์ไม่สำเร็จ');
  }

  void _tapItem(CaseRelationBox b, Map<String, dynamic> it) {
    if (b.kind == 'mail') return;
    if (b.kind == 'file') {
      final path = '${it['storage_path'] ?? ''}'.trim();
      if (path.isEmpty) return;
      final url = RegExp(r'^https?://').hasMatch(path) ? path : _api.absoluteUrl('/uploads/${path.replaceFirst(RegExp(r'^/+'), '').replaceFirst(RegExp(r'^uploads/'), '')}');
      _openFile(it, url);
      return;
    }
    widget.onOpen('${it['module'] ?? b.module}', '${it['id']}');
  }

  /// Files open inside the app: pictures in the viewer, the rest downloaded
  /// and handed to the phone's viewer (like a mail attachment).
  Future<void> _openFile(Map<String, dynamic> it, String url) async {
    final mime = '${it['subtitle'] ?? it['mime_type'] ?? ''}'.toLowerCase();
    final name = '${it['title'] ?? it['original_name'] ?? 'file'}';
    final image = mime.startsWith('image/') || RegExp(r'\.(png|jpe?g|gif|webp|heic)$', caseSensitive: false).hasMatch(url);
    if (image) {
      await openNxImageViewer(context, [url], 0, names: [name]);
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(content: Text(tr('กำลังเปิดไฟล์…')), duration: const Duration(seconds: 2)));
    try {
      final bytes = await _api.downloadFileBytes(url);
      await openFileBytes(bytes, name);
      messenger?.hideCurrentSnackBar();
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('${tr('เปิดไฟล์ไม่สำเร็จ')} · ${tr(formatApiError(e))}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final boxes = kCaseRelationBoxes.where((b) => _has(b.key)).toList();
    final visible = [
      for (final b in boxes)
        if (_showAll || _items(b).isNotEmpty) b,
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.showChrome)
        Padding(
          padding: const EdgeInsets.only(bottom: 8, left: 4),
          child: Row(children: [
            Expanded(child: Text(tr('ความสัมพันธ์'), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant))),
            SegmentedButton<bool>(
              key: const ValueKey('case-rel-filter'),
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(visualDensity: VisualDensity.compact, textStyle: theme.textTheme.labelSmall),
              segments: [
                ButtonSegment(value: false, label: Text(tr('มีข้อมูล'), key: const ValueKey('case-rel-filter-filled'))),
                ButtonSegment(value: true, label: Text(tr('ทั้งหมด'), key: const ValueKey('case-rel-filter-all'))),
              ],
              selected: {_showAll},
              onSelectionChanged: (s) => setState(() => _showAll = _showAllPref = s.first),
            ),
          ]),
        ),
      if (_busy) const LinearProgressIndicator(minHeight: 2),
      if (_loading)
        const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
      else if (visible.isEmpty)
        CaseCard(
          child: Column(children: [
            Icon(NxI.link, color: cs.onSurfaceVariant),
            const SizedBox(height: 6),
            Text(tr('ยังไม่มีข้อมูลที่ผูกกับเคสนี้'), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            TextButton(key: const ValueKey('case-rel-show-all'), onPressed: () => setState(() => _showAll = _showAllPref = true), child: Text(tr('แสดงทุกกล่องความสัมพันธ์'))),
          ]),
        )
      else
        for (final b in visible) ...[
          _RelationBoxCard(
            box: b,
            items: _items(b),
            limit: widget.itemLimit,
            onSeeAll: widget.onSeeAll,
            canEdit: widget.canEdit && !_busy && b.kind != 'mail',
            onTap: (it) => _tapItem(b, it),
            onLink: b.kind == 'file' ? _upload : () => _link(b),
            onCreate: b.kind == 'file' || b.kind == 'mail' ? null : () => _create(b),
            onUnlink: (it) => _unlink(b, it),
          ),
          const SizedBox(height: 10),
        ],
    ]);
  }
}

class _RelationBoxCard extends StatefulWidget {
  const _RelationBoxCard({required this.box, required this.items, required this.canEdit, required this.onTap, required this.onLink, required this.onUnlink, this.onCreate, this.limit, this.onSeeAll});
  final CaseRelationBox box;
  final int? limit;
  final VoidCallback? onSeeAll;
  final List<Map<String, dynamic>> items;
  final bool canEdit;
  final void Function(Map<String, dynamic>) onTap;
  final VoidCallback onLink;
  final VoidCallback? onCreate;
  final void Function(Map<String, dynamic>) onUnlink;

  @override
  State<_RelationBoxCard> createState() => _RelationBoxCardState();
}

class _RelationBoxCardState extends State<_RelationBoxCard> {
  late bool _open = widget.box.defaultOpen || widget.items.isNotEmpty;

  (String, String?, String?) _cols(Map<String, dynamic> it) {
    String d(Object? v) => v == null || '$v'.isEmpty ? '' : '$v';
    switch (widget.box.kind) {
      case 'mail':
        return (
          d(it['subject']).isEmpty ? tr('(ไม่มีหัวข้อ)') : d(it['subject']),
          [d(it['from_name']).isNotEmpty ? d(it['from_name']) : d(it['from_email']), if (d(it['sent_at']).isNotEmpty) caseWallText(it['sent_at'])].where((e) => e.isNotEmpty).join(' · '),
          _mailLinkKind[d(it['link_kind'])] ?? (d(it['link_kind']).isEmpty ? null : d(it['link_kind'])),
        );
      case 'activity':
        return (
          d(it['title']).isNotEmpty ? d(it['title']) : d(it['subject']),
          [d(it['activitytype']).isNotEmpty ? d(it['activitytype']) : d(it['subtitle']), if (d(it['date_start']).isNotEmpty) caseWallText(it['date_start'])].where((e) => e.isNotEmpty).join(' · '),
          d(it['status']).isEmpty ? null : d(it['status']),
        );
      case 'file':
        final mime = d(it['subtitle']);
        return (d(it['title']).isEmpty ? '—' : d(it['title']), [if (mime.isNotEmpty) mime.split('/').last.toUpperCase(), if (d(it['created_at']).isNotEmpty) caseWallText(it['created_at'])].join(' · '), null);
      case 'contact':
        return (d(it['title']).isEmpty ? '—' : d(it['title']), [d(it['subtitle']), d(it['role'])].where((e) => e.isNotEmpty).join(' · '), null);
      default:
        return (d(it['title']).isEmpty ? '—' : d(it['title']), d(it['subtitle']).isEmpty ? null : d(it['subtitle']), d(it['status']).isEmpty ? null : d(it['status']));
    }
  }

  IconData _fileIcon(String mime) => mime.startsWith('image/') ? NxI.images : (mime.contains('pdf') ? NxI.fileText : NxI.paperclip);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final b = widget.box;
    final items = widget.items;
    return Container(
      key: ValueKey('case-rel-${b.key}'),
      decoration: BoxDecoration(color: theme.cardColor, borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          key: ValueKey('case-rel-head-${b.key}'),
          borderRadius: BorderRadius.circular(20),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
            child: Row(children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: b.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                child: Icon(b.icon, size: 16, color: b.color),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(tr(b.label), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(99)),
                child: Text('${items.length}', key: ValueKey('case-rel-count-${b.key}'), style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800)),
              ),
              if (widget.canEdit && widget.onCreate != null)
                IconButton(key: ValueKey('case-rel-create-${b.key}'), tooltip: tr('สร้าง'), visualDensity: VisualDensity.compact, icon: const Icon(NxI.plus, size: 18), onPressed: widget.onCreate),
              if (widget.canEdit)
                IconButton(
                  key: ValueKey('case-rel-add-${b.key}'),
                  tooltip: tr(b.kind == 'file' ? 'อัปโหลด' : 'ผูกข้อมูล'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(b.kind == 'file' ? NxI.uploadSimple : NxI.link, size: 18),
                  onPressed: widget.onLink,
                ),
              AnimatedRotation(turns: _open ? 0.5 : 0, duration: const Duration(milliseconds: 160), child: Icon(NxI.caretDown, size: 18, color: cs.onSurfaceVariant)),
              const SizedBox(width: 6),
            ]),
          ),
        ),
        if (_open) ...[
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Text(tr(b.kind == 'mail' ? 'ไม่มีอีเมลที่ผูกกับเคสนี้' : 'ว่าง'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            )
          else ...[
            for (final it in widget.limit == null ? items : items.take(widget.limit!)) _row(context, it),
            if (widget.limit != null && items.length > widget.limit! && widget.onSeeAll != null)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: TextButton(key: ValueKey('case-rel-see-all-${b.key}'), onPressed: widget.onSeeAll, child: Text('${tr('ดูทั้งหมด')} (${items.length})')),
                ),
              ),
          ],
          const SizedBox(height: 6),
        ],
      ]),
    );
  }

  Widget _row(BuildContext context, Map<String, dynamic> it) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final b = widget.box;
    final (title, sub, pill) = _cols(it);
    return InkWell(
      key: ValueKey('case-rel-item-${b.key}-${it['id'] ?? it['message_external_id']}'),
      onTap: b.kind == 'mail' ? null : () => widget.onTap(it),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 7, 4, 7),
        child: Row(children: [
          if (b.kind == 'file') ...[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
              child: Icon(_fileIcon('${it['subtitle'] ?? ''}'.toLowerCase()), size: 15, color: cs.onSurfaceVariant),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: b.kind == 'mail' ? null : cs.primary)),
              if ((sub ?? '').isNotEmpty) Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          if (pill != null)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(color: (b.kind == 'mail' ? const Color(0xFFF59E0B) : cs.primary).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(99)),
              child: Text(tr(pill), style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700, color: b.kind == 'mail' ? const Color(0xFFB45309) : cs.primary)),
            ),
          if (widget.canEdit)
            IconButton(
              key: ValueKey('case-rel-unlink-${b.key}-${it['id']}'),
              tooltip: tr('ยกเลิกลิงก์'),
              visualDensity: VisualDensity.compact,
              icon: Icon(NxI.unlink, size: 16, color: cs.onSurfaceVariant),
              onPressed: () => widget.onUnlink(it),
            )
          else
            const SizedBox(width: 12),
        ]),
      ),
    );
  }
}

/// Everything linked to a case across the boxes (the related tab's badge);
/// null when it cannot be read.
Future<int?> caseRelationsTotal(ApiClient api, String caseId) async {
  try {
    final d = await api.getEntityRelated('case', caseId);
    final groups = extractMapList(d['groups']);
    var n = 0;
    for (final b in kCaseRelationBoxes) {
      if (b.key == 'mails') continue;
      n += extractMapList(groups.where((g) => g['key'] == b.key).firstOrNull?['items']).length;
    }
    try {
      n += (await api.getCaseRelatedMails(caseId)).length;
    } catch (_) {}
    return n;
  } catch (_) {
    return null;
  }
}
