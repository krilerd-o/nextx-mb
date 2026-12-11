import 'package:dio/dio.dart' show MultipartFile;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/menu_access.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/nx_page_route.dart';
import '../../core/omni/omni.dart';
import '../../core/omni/omni_case.dart';
import '../../services/api_client.dart';
import '../../widgets/fields/nx_entity_picker_sheet.dart';
import '../../widgets/fields/nx_pick_option.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../crm/entity_create_screen.dart';
import 'omni_case_sheets.dart';

const _kModules = [('lead', 'ผู้มุ่งหวัง'), ('contact', 'ผู้ติดต่อ'), ('account', 'บัญชีลูกค้า')];

/// One person in the chat (a group member, or the customer of a 1:1 chat): what the chat says about
/// them, the team's name / picture / note / tags for them (LINE itself never changes), their CRM
/// Lead / Contact / Account, a case from them, and "only their messages".
///
/// [onChanged] runs after any save (reload messages / members). [onFilter] shows only their
/// messages (groups). [onConversationChanged] gets conversation patches (1:1 name / picture / link).
Future<void> showOmniMemberSheet(
  BuildContext context, {
  required OmniConversation conversation,
  required String memberId,
  String? name,
  String? picture,
  List<String> groupTags = const [],
  VoidCallback? onChanged,
  void Function(String memberId, String name)? onFilter,
  ValueChanged<String>? onOpenConversation,
  ValueChanged<Map<String, dynamic>>? onConversationChanged,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _MemberSheet(
        conversation: conversation,
        memberId: memberId,
        name: name,
        picture: picture,
        groupTags: groupTags,
        onChanged: onChanged,
        onFilter: onFilter,
        onOpenConversation: onOpenConversation,
        onConversationChanged: onConversationChanged,
      ),
    );

class _MemberSheet extends StatefulWidget {
  const _MemberSheet({
    required this.conversation,
    required this.memberId,
    this.name,
    this.picture,
    this.groupTags = const [],
    this.onChanged,
    this.onFilter,
    this.onOpenConversation,
    this.onConversationChanged,
  });
  final OmniConversation conversation;
  final String memberId;
  final String? name;
  final String? picture;
  final List<String> groupTags;
  final VoidCallback? onChanged;
  final void Function(String memberId, String name)? onFilter;
  final ValueChanged<String>? onOpenConversation;
  final ValueChanged<Map<String, dynamic>>? onConversationChanged;

  @override
  State<_MemberSheet> createState() => _MemberSheetState();
}

class _MemberSheetState extends State<_MemberSheet> {
  late OmniConversation _c = widget.conversation;
  OmniMemberProfile? _p;
  OmniMemberContact? _contact;
  bool _contactLoading = true;
  Object? _contactError;
  bool _busy = false;
  Object? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _group => _c.isGroup;
  bool get _line => _c.platformId == 'line';
  String get _name => _group ? (_p?.name ?? widget.name ?? widget.memberId) : _c.name;
  String? get _picture => _group ? (_p?.picture ?? widget.picture) : (_c.pictureUrl ?? widget.picture);

  @override
  void initState() {
    super.initState();
    _load();
    _api.getOmniMemberContact(_c.id, memberId: _group ? widget.memberId : null).then((d) {
      if (mounted) setState(() => _contact = OmniMemberContact(d));
    }).catchError((Object e) {
      if (mounted) setState(() => _contactError = e);
    }).whenComplete(() {
      if (mounted) setState(() => _contactLoading = false);
    });
  }

  Future<void> _load() async {
    try {
      final d = await _api.getOmniMemberProfile(_c.id, widget.memberId);
      if (mounted) setState(() => _p = OmniMemberProfile(d));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(t))));

  Future<bool> _save(Map<String, dynamic> patch, {String done = 'บันทึกข้อมูลสมาชิกแล้ว'}) async {
    setState(() => _busy = true);
    try {
      final d = await _api.patchOmniMemberProfile(_c.id, widget.memberId, patch);
      if (!mounted) return false;
      setState(() {
        _p = OmniMemberProfile(d.isEmpty ? {...?_p?.raw, ...patch} : d);
        _error = null;
      });
      HapticFeedback.lightImpact();
      _snack(done);
      widget.onChanged?.call();
      return true;
    } catch (e) {
      if (mounted) _snack(formatApiError(e));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 1:1 chats: name / picture / CRM link belong to the conversation.
  Future<void> _patchConversation(Map<String, dynamic> patch, {String? done}) async {
    setState(() => _busy = true);
    try {
      final saved = await _api.patchOmniConversation(_c.id, patch);
      if (!mounted) return;
      setState(() => _c = OmniConversation({..._c.raw, ...patch, ...saved}));
      widget.onConversationChanged?.call({...patch, ...saved});
      if (done != null) _snack(done);
    } catch (e) {
      if (mounted) _snack(formatApiError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _ask({required String title, String? initial, String? hint, String? helper, int maxLength = 64, int lines = 1}) {
    final ctrl = TextEditingController(text: initial ?? '');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(title)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: maxLength,
          minLines: lines,
          maxLines: lines == 1 ? 1 : lines + 2,
          decoration: InputDecoration(hintText: hint == null ? null : tr(hint), helperText: helper == null ? null : tr(helper)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(tr('บันทึก'))),
        ],
      ),
    );
  }

  Future<void> _rename() async {
    final v = await _ask(
      title: 'ตั้งชื่อเรียก',
      initial: _group ? _p?.nickname : _c.raw['crm_display_name']?.toString(),
      hint: _group ? _p?.lineName : _c.raw['customer_name']?.toString(),
      helper: 'ทีมเห็นคนเดียว — ชื่อใน LINE ไม่เปลี่ยน · เว้นว่างเพื่อใช้ชื่อเดิม',
    );
    if (v == null || !mounted) return;
    if (_group) {
      await _save({'nickname': v.isEmpty ? null : v});
    } else {
      await _patchConversation({'crm_display_name': v.isEmpty ? null : v}, done: 'บันทึกชื่อแล้ว');
    }
  }

  Future<void> _note() async {
    final v = await _ask(title: 'โน้ตเกี่ยวกับคนนี้', initial: _p?.note, hint: 'เช่น ดูแลเรื่องสั่งซื้อ ติดต่อช่วงบ่าย', maxLength: 1000, lines: 3);
    if (v == null || !mounted) return;
    await _save({'note': v.isEmpty ? null : v});
  }

  Future<void> _changePicture() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800, imageQuality: 85);
    if (x == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final res = await _api.uploadFiles([MultipartFile.fromBytes(await x.readAsBytes(), filename: x.name)]);
      final rows = extractMapList(res['list'] ?? res['files'] ?? res);
      final row = rows.isEmpty ? res : rows.first;
      final url = '${row['url'] ?? row['file_url'] ?? ''}'.trim().isNotEmpty
          ? '${row['url'] ?? row['file_url']}'
          : ('${row['storage_path'] ?? ''}'.isNotEmpty ? '/uploads/${row['storage_path']}' : '${row['file_path'] ?? ''}');
      if (url.isEmpty) throw Exception(tr('อัปโหลดรูปไม่สำเร็จ'));
      if (!mounted) return;
      setState(() => _busy = false);
      if (_group) {
        await _save({'custom_picture_url': url}, done: 'เปลี่ยนรูปแล้ว');
      } else {
        await _patchConversation({'crm_picture_url': url}, done: 'เปลี่ยนรูปแล้ว');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _snack(formatApiError(e));
      }
    }
  }

  Future<void> _tags() async {
    final current = [...?_p?.tags];
    final picked = await showModalBottomSheet<List<String>>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _TagEditor(current: current, groupTags: widget.groupTags),
    );
    if (picked == null || !mounted) return;
    await _save({'tags': omniNormalizeTags(picked)}, done: 'บันทึกป้ายกำกับแล้ว');
  }

  Future<void> _linkExisting([String? onlyModule]) async {
    final session = context.read<AppConfig>().session;
    final modules = [for (final m in _kModules) if ((onlyModule == null || m.$1 == onlyModule) && MenuAccess.allow(session, m.$1)) m];
    if (modules.isEmpty) return _snack('คุณไม่มีสิทธิ์เมนูลูกค้าใน CRM');
    final module = modules.length == 1
        ? modules.first
        : await showModalBottomSheet<(String, String)>(
            context: context,
            useRootNavigator: true,
            showDragHandle: true,
            builder: (ctx) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final m in modules)
                  ListTile(key: ValueKey('omni-member-link-${m.$1}'), leading: const Icon(NxI.link), title: Text('${omniCrmShort(m.$1)} · ${tr(m.$2)}'), onTap: () => Navigator.pop(ctx, m)),
              ]),
            ),
          );
    if (module == null || !mounted) return;
    final pick = await showNxEntityPickerSheet(
      context: context,
      title: '${tr('ผูก')} $_name ${tr('กับ')} ${omniCrmShort(module.$1)}',
      search: (q) async {
        final page = await _api.getEntityList(module.$1, limit: 8, q: q.trim().isEmpty ? null : q.trim());
        return [for (final r in page.items) NxPickOption(value: '${r['id']}', label: entityTitle(r, module: module.$1))];
      },
    );
    if (pick == null || !mounted) return;
    await _link(module.$1, pick.value, pick.label);
  }

  Future<void> _link(String module, String id, String label) async {
    final ok = await _save({'crm_link': {'module': module, 'id': int.tryParse(id) ?? id}}, done: '${tr('ผูกแล้ว')}: $label');
    // 1:1: the chat itself follows when it has no link yet (like the web).
    if (ok && !_group && _c.crmId == null && mounted) {
      await _patchConversation({'crm_related_module': module, 'crm_related_id': int.tryParse(id) ?? id, 'crm_related_label': label});
    }
  }

  Future<void> _create(String module) async {
    String? newId;
    Map<String, dynamic>? values;
    final ok = await nxPush<bool>(
      context,
      EntityCreateScreen(
        module: module,
        title: '${tr('สร้าง')} ${omniCrmShort(module)} ${tr('จากแชท')}',
        initialValues: omniMemberCrmPreset(module, _name, _contact),
        onCreated: (id, v) {
          newId = id;
          values = v;
        },
      ),
    );
    if (ok != true || newId == null || !mounted) return;
    final v = values ?? const {};
    final label = module == 'account'
        ? '${v['account_name'] ?? _name}'
        : [v['${module}_firstname'], v['${module}_lastname']].where((x) => x != null && '$x'.trim().isNotEmpty).join(' ');
    await _link(module, newId!, label.isEmpty ? _name : label);
  }

  Future<void> _createCase() async {
    final links = _p?.crmLinks ?? const [];
    final extra = <String, OmniSuggestField>{
      'customer_name': (value: _name, label: null, confidence: 'high', fromContext: true),
      for (final l in links) 'related_${l.module}_id': (value: l.id, label: l.label, confidence: 'high', fromContext: true),
      if (_contact?.phone != null) 'customer_phone': (value: _contact!.phone, label: _contact!.phoneDisplay, confidence: 'medium', fromContext: false),
      if (_contact?.email != null) 'customer_email': (value: _contact!.email, label: null, confidence: 'medium', fromContext: false),
    };
    await openOmniCaseCreate(context, _c, extra: extra, title: 'สร้างเคสจากคนนี้');
  }

  Future<void> _copy(String text, String done) async {
    await Clipboard.setData(ClipboardData(text: text));
    _snack(done);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final session = context.read<AppConfig>().session;
    final p = _p;
    final links = p?.crmLinks ?? const [];
    final dark = theme.brightness == Brightness.dark;
    // Cards sit a step above the sheet in both themes (in dark a darker
    // container would read as a hole).
    final card = dark ? Color.alphaBlend(Colors.white.withValues(alpha: 0.05), theme.bottomSheetTheme.backgroundColor ?? cs.surfaceContainerLow) : cs.surfaceContainerLow;
    final tProfile = _violetInk(dark);
    final tCrm = cs.accentInk;
    final tChat = dark ? const Color(0xFF5EEAD4) : const Color(0xFF0F766E);
    // Grouped card: a small caps label above a rounded surface holding rows.
    Widget group(String t, List<Widget> rows) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(tr(t), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700, letterSpacing: 0.3)),
            ),
            Material(
              color: card,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6))),
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) Divider(height: 1, indent: 64, color: cs.outlineVariant.withValues(alpha: 0.5)),
                  rows[i],
                ],
              ]),
            ),
          ]),
        );
    Widget item(String key, IconData icon, String title, {String? subtitle, VoidCallback? onTap, Color? tone, bool strong = false}) {
      final c = tone ?? cs.onSurfaceVariant;
      return ListTile(
        key: ValueKey('omni-member-$key'),
        contentPadding: const EdgeInsets.fromLTRB(12, 2, 10, 2),
        minVerticalPadding: 10,
        leading: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(color: c.withValues(alpha: dark ? 0.18 : 0.11), borderRadius: BorderRadius.circular(11)),
          child: Icon(icon, color: c, size: 19),
        ),
        title: Text(tr(title), style: theme.textTheme.bodyLarge?.copyWith(fontWeight: strong ? FontWeight.w700 : FontWeight.w500, color: strong ? c : cs.onSurface)),
        subtitle: subtitle == null ? null : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        trailing: Icon(NxI.caretRight, size: 16, color: cs.onSurfaceVariant.withValues(alpha: 0.7)),
        onTap: _busy ? null : onTap,
      );
    }
    final contact = _contact;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => ListView(controller: scroll, padding: const EdgeInsets.only(bottom: 24), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Row(children: [
            NxAvatar(label: omniAvatarLabel(_name), size: 56, imageUrl: _picture),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_name, key: const ValueKey('omni-member-name'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                if (_group && (p?.renamed ?? false)) Text('${_line ? 'LINE' : _c.platform.label}: ${p!.lineName}', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                if (p != null && p.tags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(spacing: 4, runSpacing: 4, children: [for (final t in p.tags) OmniTagChip(label: t)]),
                  ),
              ]),
            ),
          ]),
        ),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        if (_error != null && p == null)
          Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: Text(formatApiError(_error!), style: TextStyle(color: cs.error, fontSize: 12))),
        // what the chat says
        Container(
          key: const ValueKey('omni-member-found'),
          margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
          decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(18), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(NxI.sparkle, size: 14, color: cs.accentInk),
              const SizedBox(width: 6),
              Text(tr('พบในแชท'), style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
            ]),
            if (_contactLoading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 8),
                  Text(tr('กำลังหาเบอร์ / อีเมลในแชท…'), style: theme.textTheme.bodySmall),
                ]),
              )
            else if (_contactError != null)
              Padding(
                key: const ValueKey('omni-member-found-error'),
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Icon(NxI.warningCircle, size: 16, color: cs.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(child: Text(tr(omniAiErrorText(_contactError!)), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
                ]),
              )
            else if (contact == null || contact.isEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(tr('ยังไม่พบเบอร์หรืออีเมลที่คนนี้พิมพ์'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)))
            else ...[
              if (contact.phone != null)
                _foundRow(NxI.phone, contact.phoneDisplay!, () => _copy(contact.phone!, 'คัดลอกเบอร์แล้ว'), key: 'phone'),
              if (contact.email != null) _foundRow(NxI.envelope, contact.email!, () => _copy(contact.email!, 'คัดลอกอีเมลแล้ว'), key: 'email'),
              if (contact.company != null || contact.position != null)
                _foundRow(NxI.buildings, [contact.position, contact.company].whereType<String>().join(' · '), null, key: 'company'),
            ],
          ]),
        ),
        if (links.isNotEmpty || p?.note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final l in links)
                  InputChip(
                    key: ValueKey('omni-member-crm-${l.module}'),
                    avatar: Icon(NxI.link, size: 16, color: cs.accentInk),
                    label: Text('${omniCrmShort(l.module)} · ${l.label}', overflow: TextOverflow.ellipsis),
                    onPressed: () => context.push(AppRoutes.crmRecord(l.module, l.id)),
                    onDeleted: _busy ? null : () => _save({'crm_unlink': l.module}, done: 'เลิกผูกแล้ว'),
                    deleteButtonTooltipMessage: tr('เลิกผูก'),
                  ),
              ]),
              if (p?.note != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('📝 ${p!.note}', key: const ValueKey('omni-member-note-preview'), maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                ),
            ]),
          ),
        group('โปรไฟล์ในระบบ', [
        item('rename', NxI.pencilSimple, 'ตั้งชื่อเรียก', subtitle: tr('ทีมเห็นคนเดียว — ข้อมูลใน LINE ไม่เปลี่ยน'), onTap: _rename, tone: tProfile),
        item('picture', NxI.camera, 'เปลี่ยนรูปโปรไฟล์', onTap: _changePicture, tone: tProfile),
        if (_group && p?.customPicture != null)
          item('picture-reset', NxI.arrowCounterClockwise, _line ? 'ใช้รูปจาก LINE' : 'ใช้รูปเดิม', onTap: () => _save({'custom_picture_url': null}, done: 'กลับไปใช้รูปเดิมแล้ว'), tone: tProfile),
        item('note', NxI.note, p?.note == null ? 'เพิ่มโน้ต' : 'แก้โน้ต', onTap: _note, tone: tProfile),
        if (_group) item('tags', NxI.tag, 'ป้ายกำกับ', subtitle: p == null || p.tags.isEmpty ? tr('เช่น ผู้ตัดสินใจ ฝ่ายบัญชี') : p.tags.join(', '), onTap: _tags, tone: tProfile),
        ]),
        group('CRM', [
        for (final (m, label) in _kModules)
          if (MenuAccess.allow(session, m))
            if (links.any((l) => l.module == m))
              item('open-$m', NxI.arrowSquareOut, '${tr('เปิด')} ${omniCrmShort(m)}', subtitle: links.firstWhere((l) => l.module == m).label, tone: tCrm, onTap: () {
                final l = links.firstWhere((l) => l.module == m);
                context.push(AppRoutes.crmRecord(l.module, l.id));
              })
            else
              item('create-$m', NxI.plusCircle, '${tr('สร้าง')} ${omniCrmShort(m)}', subtitle: tr(label), onTap: () => _create(m), tone: tCrm, strong: m == 'lead'),
        item('link', NxI.link, 'ผูกกับรายการที่มีอยู่', onTap: _linkExisting, tone: tCrm),
        if (MenuAccess.allow(session, MenuAccess.caseKey)) item('case', NxI.lifeBuoy, 'สร้างเคสจากคนนี้', onTap: _createCase, tone: tCrm, strong: true),
        ]),
        group('ในแชท', [
        if (_group && widget.onFilter != null)
          item('filter', NxI.funnel, 'ดูเฉพาะข้อความของคนนี้', tone: tChat, onTap: () {
            Navigator.pop(context);
            widget.onFilter!(widget.memberId, _name);
          }),
        if (_group && _line && widget.onOpenConversation != null)
          item('dm', NxI.chatCircle, 'แชทส่วนตัว', tone: tChat, onTap: () async {
            try {
              final id = await _api.openOmniDm(_c.id, widget.memberId);
              if (id != null && mounted) {
                // ignore: use_build_context_synchronously
                Navigator.pop(context);
                widget.onOpenConversation!(id);
              }
            } catch (e) {
              _snack(formatApiError(e));
            }
          }),
        item('copy-id', NxI.copySimple, _line ? 'คัดลอก LINE ID' : 'คัดลอก ID', onTap: () => _copy(widget.memberId, 'คัดลอกแล้ว'), tone: tChat),
        ]),
      ]),
    );
  }

  Widget _foundRow(IconData icon, String text, VoidCallback? onCopy, {required String key}) => Row(children: [
        Icon(icon, size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(child: Text(text, key: ValueKey('omni-member-found-$key'))),
        if (onCopy != null) IconButton(visualDensity: VisualDensity.compact, tooltip: tr('คัดลอก'), icon: const Icon(NxI.copySimple, size: 16), onPressed: onCopy),
      ]);
}

/// Pick member tags: suggestions + those used in this group + a new one (≤ 10).
class _TagEditor extends StatefulWidget {
  const _TagEditor({required this.current, required this.groupTags});
  final List<String> current;
  final List<String> groupTags;

  @override
  State<_TagEditor> createState() => _TagEditorState();
}

class _TagEditorState extends State<_TagEditor> {
  late final List<String> _sel = [...widget.current];
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _add() {
    final t = omniNormalizeTags([_ctrl.text]).firstOrNull;
    if (t == null || _sel.length >= 10) return;
    setState(() {
      if (!_sel.any((s) => s.toLowerCase() == t.toLowerCase())) _sel.add(t);
      _ctrl.clear();
    });
  }

  void _toggle(String t) => setState(() {
        if (_sel.contains(t)) {
          _sel.remove(t);
        } else if (_sel.length < 10) {
          _sel.add(t);
        }
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final suggested = omniNormalizeTags(kOmniMemberTagSuggestions.map(tr).toList());
    final lower = {for (final t in suggested) t.toLowerCase()};
    final others = omniNormalizeTags([...widget.groupTags, ..._sel]).where((t) => !lower.contains(t.toLowerCase())).toList();
    final full = _sel.length >= 10;
    Widget section(String title, IconData icon, List<String> tags) => Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 14, color: cs.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(tr(title), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700, letterSpacing: 0.2)),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in tags)
                _TagPill(key: ValueKey('omni-tag-$t'), label: t, selected: _sel.contains(t), disabled: full && !_sel.contains(t), onTap: () => _toggle(t)),
            ]),
          ]),
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: _violet.withValues(alpha: dark ? 0.24 : 0.12), borderRadius: BorderRadius.circular(12)),
                child: Icon(NxI.tag, size: 20, color: _violetInk(dark)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('ป้ายกำกับสมาชิก'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(tr('แตะเพื่อเลือก · สูงสุด 10 ป้าย'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              Container(
                key: const ValueKey('omni-tags-count'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: full ? cs.errorContainer : cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text('${_sel.length}/10',
                    style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700, color: full ? cs.onErrorContainer : cs.onSurface)),
              ),
            ]),
            section('แนะนำ', NxI.sparkle, suggested),
            if (others.isNotEmpty) section('ใช้ในกลุ่มนี้ / ป้ายของคุณ', NxI.users, others),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('omni-tag-new'),
              controller: _ctrl,
              maxLength: 24,
              enabled: !full,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _add(),
              decoration: InputDecoration(
                hintText: tr('เพิ่มป้ายใหม่'),
                prefixIcon: const Icon(NxI.plus, size: 18),
                counterText: '',
                filled: true,
                fillColor: cs.surfaceContainerHighest.withValues(alpha: dark ? 0.6 : 0.7),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                suffixIcon: Padding(
                  padding: const EdgeInsets.all(6),
                  child: TextButton(onPressed: full ? null : _add, child: Text(tr('เพิ่ม'))),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tr('ยกเลิก')))),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  key: const ValueKey('omni-tags-save'),
                  onPressed: () => Navigator.pop(context, _sel),
                  icon: const Icon(NxI.check, size: 18),
                  label: Text(tr('บันทึก')),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

const _violet = Color(0xFF7C3AED);
Color _violetInk(bool dark) => dark ? const Color(0xFFC4B5FD) : const Color(0xFF6D28D9);

/// Selectable tag in the editor: tinted when off, solid violet with a check
/// when on — white text on violet reads in both themes.
class _TagPill extends StatelessWidget {
  const _TagPill({super.key, required this.label, required this.selected, required this.disabled, required this.onTap});
  final String label;
  final bool selected;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = _violetInk(dark);
    final fill = dark ? const Color(0xFF6D28D9) : _violet;
    return Opacity(
      opacity: disabled ? 0.45 : 1,
      child: Material(
        color: selected ? fill : _violet.withValues(alpha: dark ? 0.16 : 0.07),
        shape: StadiumBorder(side: BorderSide(color: selected ? fill : _violet.withValues(alpha: dark ? 0.45 : 0.28))),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: disabled ? null : onTap,
          child: AnimatedPadding(
            duration: const Duration(milliseconds: 150),
            padding: EdgeInsets.fromLTRB(selected ? 10 : 14, 8, 14, 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (selected) ...[const Icon(NxI.check, size: 14, color: Colors.white), const SizedBox(width: 6)],
              Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: selected ? Colors.white : ink)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Small rounded tag (member tags, bubble sender line).
class OmniTagChip extends StatelessWidget {
  const OmniTagChip({super.key, required this.label, this.selected = false, this.onTap, this.dense = false});
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const violet = Color(0xFF7C3AED);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = dark ? const Color(0xFFC4B5FD) : violet;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(99),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 8, vertical: dense ? 1 : 2),
        decoration: BoxDecoration(
          color: selected ? fg : violet.withValues(alpha: dark ? 0.22 : 0.1),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(label, style: TextStyle(fontSize: dense ? 10 : 11, fontWeight: FontWeight.w700, color: selected ? cs.surface : fg)),
      ),
    );
  }
}
