import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/menu_access.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/omni/omni.dart';
import '../../core/omni/omni_case.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/fields/nx_entity_picker_sheet.dart';
import '../../widgets/fields/nx_pick_option.dart';
import '../../widgets/nx_icons.dart';
import '../crm/entity_create_screen.dart';
import 'omni_case_sheets.dart';
import 'omni_member_sheet.dart';
import 'omni_pickers.dart';
import 'omni_widgets.dart';

/// CRM modules a customer chat can be linked to.
const kOmniCrmModules = [('lead', 'ผู้มุ่งหวัง'), ('contact', 'ผู้ติดต่อ'), ('account', 'บัญชีลูกค้า')];

/// Customer info: pin, assignee, CRM link (pick / open / create a Lead from the chat), nickname,
/// chatbot, and for LINE groups the members (nickname, 1:1 chat).
Future<void> showOmniConversationInfo(
  BuildContext context, {
  required OmniConversation conversation,
  required ValueChanged<Map<String, dynamic>> onChanged,
  required ValueChanged<String> onOpenConversation,
  required String Function() transcript,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _InfoSheet(conversation: conversation, onChanged: onChanged, onOpenConversation: onOpenConversation, transcript: transcript),
    );

class _InfoSheet extends StatefulWidget {
  const _InfoSheet({required this.conversation, required this.onChanged, required this.onOpenConversation, required this.transcript});
  final OmniConversation conversation;
  final ValueChanged<Map<String, dynamic>> onChanged;
  final ValueChanged<String> onOpenConversation;
  final String Function() transcript;

  @override
  State<_InfoSheet> createState() => _InfoSheetState();
}

class _InfoSheetState extends State<_InfoSheet> {
  late OmniConversation _c = widget.conversation;
  bool _busy = false;
  Map<String, dynamic>? _members;
  bool _membersLoading = false;
  OmniDeskSettings? _desk;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    if (_c.isGroup && _c.platformId == 'line') _loadMembers();
    _api.getOmniSettings().then((d) {
      if (mounted) setState(() => _desk = OmniDeskSettings(d));
    }).catchError((_) {});
  }

  Future<void> _toggleLabel(String label) async {
    final next = [..._c.labels];
    next.contains(label) ? next.remove(label) : next.add(label);
    await _patch({'labels': next});
  }

  Future<void> _addLabel() async {
    final ctrl = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ป้ายกำกับใหม่')),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 32, decoration: InputDecoration(hintText: tr('เช่น สนใจ, รอชำระ, VIP'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(tr('เพิ่ม'))),
        ],
      ),
    );
    if (v == null || v.isEmpty || !mounted || _c.labels.contains(v)) return;
    await _patch({'labels': [..._c.labels, v]});
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(t))));

  Future<void> _patch(Map<String, dynamic> patch, {Map<String, dynamic>? local, String? done}) async {
    final before = _c;
    setState(() {
      _busy = true;
      _c = OmniConversation({..._c.raw, ...(local ?? patch)});
    });
    widget.onChanged(local ?? patch);
    try {
      final saved = await _api.patchOmniConversation(_c.id, patch);
      if (!mounted) return;
      if (saved.isNotEmpty) {
        setState(() => _c = OmniConversation({..._c.raw, ...saved}));
        widget.onChanged(saved);
      }
      HapticFeedback.lightImpact();
      if (done != null) _snack(done);
    } catch (e) {
      if (!mounted) return;
      setState(() => _c = before);
      widget.onChanged(before.raw);
      _snack(formatApiError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _assign() async {
    final me = context.read<AppConfig>().session;
    final pick = await showNxEntityPickerSheet(
      context: context,
      title: tr('มอบหมายแชทให้'),
      users: true,
      search: (q) async {
        final users = await _api.getUsers(q: q.trim().isEmpty ? null : q.trim(), limit: 50);
        return [
          NxPickOption(value: '', label: tr('ไม่มีผู้รับผิดชอบ')),
          if (me.userId != null) NxPickOption(value: me.userId!, label: '${tr('ฉันเอง')} (${me.displayName ?? ''})'),
          for (final u in users)
            if ('${u['id']}' != me.userId) NxPickOption(value: '${u['id']}', label: userDisplayName(u), subtitle: u['email1']?.toString() ?? u['email']?.toString()),
        ];
      },
    );
    if (pick == null || !mounted) return;
    if (pick.value.isEmpty) {
      await _patch({'assigned_user_id': null, 'assigned_user_name': null}, done: 'ยกเลิกผู้รับผิดชอบแล้ว');
    } else {
      final name = pick.value == me.userId ? me.displayName : pick.label;
      await _patch({'assigned_user_id': int.tryParse(pick.value) ?? pick.value, 'assigned_user_name': name}, done: '${tr('มอบหมายแล้ว')}: $name');
    }
  }

  Future<void> _linkCrm() async {
    final session = context.read<AppConfig>().session;
    final modules = [for (final m in kOmniCrmModules) if (MenuAccess.allow(session, m.$1)) m];
    if (modules.isEmpty) {
      _snack('คุณไม่มีสิทธิ์เมนูลูกค้าใน CRM');
      return;
    }
    final module = modules.length == 1
        ? modules.first
        : await showModalBottomSheet<(String, String)>(
            context: context,
            useRootNavigator: true,
            showDragHandle: true,
            builder: (ctx) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final m in modules)
                  ListTile(key: ValueKey('omni-link-${m.$1}'), leading: const Icon(NxI.link), title: Text(tr(m.$2)), onTap: () => Navigator.pop(ctx, m)),
              ]),
            ),
          );
    if (module == null || !mounted) return;
    final pick = await showNxEntityPickerSheet(
      context: context,
      title: '${tr('ผูกกับ')} ${tr(module.$2)}',
      search: (q) async {
        final page = await _api.getEntityList(module.$1, limit: 20, q: q.trim().isEmpty ? null : q.trim());
        return [for (final r in page.items) NxPickOption(value: '${r['id']}', label: entityTitle(r, module: module.$1))];
      },
    );
    if (pick == null || !mounted) return;
    await _patch({'crm_related_module': module.$1, 'crm_related_id': int.tryParse(pick.value) ?? pick.value, 'crm_related_label': pick.label}, done: '${tr('ผูกแล้ว')}: ${pick.label}');
  }

  Future<void> _createLead() async {
    final c = _c;
    String? newId;
    Map<String, dynamic>? values;
    final ok = await nxPush<bool>(
      context,
      EntityCreateScreen(
        module: 'lead',
        title: tr('สร้างผู้มุ่งหวังจากแชท'),
        initialValues: {
          'lastname': c.name,
          'description': 'Omni Chat (${c.platform.label}${c.channelName == null ? '' : ' · ${c.channelName}'})',
        },
        // ไอแซคอ่านแชท แล้วกรอกเบอร์ อีเมล บริษัท ความต้องการ ให้
        aiFillText: widget.transcript(),
        onCreated: (id, v) {
          newId = id;
          values = v;
        },
      ),
    );
    if (ok != true || newId == null || !mounted) return;
    final label = [values?['firstname'], values?['lastname']].where((x) => x != null && '$x'.trim().isNotEmpty).join(' ');
    await _patch(
      {'crm_related_module': 'lead', 'crm_related_id': int.tryParse(newId!) ?? newId, 'crm_related_label': label.isEmpty ? c.name : label},
      done: 'สร้างผู้มุ่งหวังและผูกกับแชทแล้ว',
    );
  }

  Future<void> _rename() async {
    final ctrl = TextEditingController(text: _c.raw['crm_display_name']?.toString() ?? '');
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ชื่อที่ทีมเห็น')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(hintText: _c.raw['customer_name']?.toString() ?? '', helperText: tr('เว้นว่างเพื่อใช้ชื่อจากแพลตฟอร์ม')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(tr('บันทึก'))),
        ],
      ),
    );
    if (v == null || !mounted) return;
    await _patch({'crm_display_name': v.isEmpty ? null : v});
  }

  Future<void> _loadMembers({bool sync = false}) async {
    setState(() => _membersLoading = true);
    try {
      final m = await _api.getOmniMembers(_c.id, sync: sync);
      if (mounted) setState(() => _members = m);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _membersLoading = false);
    }
  }

  Future<void> _memberActions(Map<String, dynamic> m) async {
    final uid = '${m['line_user_id'] ?? m['user_id'] ?? ''}';
    if (uid.isEmpty) return;
    await showOmniMemberSheet(
      context,
      conversation: _c,
      memberId: uid,
      name: '${m['display_name_resolved'] ?? m['nickname'] ?? m['display_name'] ?? uid}',
      picture: m['picture_url']?.toString(),
      groupTags: omniNormalizeTags([for (final x in extractMapList(_members?['list'])) ...OmniMemberProfile(x).tags]),
      onChanged: _loadMembers,
      onOpenConversation: (id) {
        Navigator.pop(context);
        widget.onOpenConversation(id);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = _c;
    final me = context.read<AppConfig>().session.userId;
    final members = _members == null ? const <Map<String, dynamic>>[] : extractMapList(_members!['list']);
    Widget section(String t) => Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 6), child: Text(tr(t), style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant)));
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => ListView(controller: scroll, padding: const EdgeInsets.only(bottom: 24), children: [
        Center(child: OmniAvatar(conversation: c, size: 76)),
        const SizedBox(height: 10),
        Center(child: Text(c.name, style: theme.textTheme.titleLarge, textAlign: TextAlign.center)),
        const SizedBox(height: 4),
        Center(
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            OmniPlatformBadge(platform: c.platform, size: 16),
            const SizedBox(width: 6),
            Text([c.platform.label, ?c.channelName, if (c.isGroup) tr('กลุ่ม')].join(' · '), style: theme.textTheme.bodySmall),
          ]),
        ),
        if (c.unfollowed)
          Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Chip(avatar: Icon(NxI.warningCircle, size: 16, color: cs.error), label: Text(tr('ลูกค้าบล็อก/เลิกติดตามแล้ว'))),
            ),
          ),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator(minHeight: 2)),
        section('สถานะเรื่อง'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 8, children: [
            for (final (k, l) in kOmniStatuses)
              ChoiceChip(
                key: ValueKey('omni-info-status-$k'),
                label: Text(tr(l)),
                selected: c.status == k,
                onSelected: _busy
                    ? null
                    : (_) async {
                        if (k != 'closed') return _patch({'status': k});
                        final reason = await showOmniCloseReasonPicker(context, _desk?.closeReasons ?? const ['ขายได้', 'ไม่สนใจ', 'แก้ปัญหาแล้ว', 'อื่น ๆ']);
                        if (reason == null || !mounted) return;
                        await _patch({'status': 'closed', if (reason.isNotEmpty) 'close_reason': reason});
                      },
              ),
          ]),
        ),
        section('ป้ายกำกับ'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 8, runSpacing: 6, children: [
            for (final name in {...?_desk?.labels.map((l) => l.name), ...c.labels})
              FilterChip(
                key: ValueKey('omni-info-label-$name'),
                label: Text(name),
                selected: c.labels.contains(name),
                selectedColor: (_desk?.colorOf(name) ?? cs.accentInk).withValues(alpha: 0.18),
                checkmarkColor: _desk?.colorOf(name) ?? cs.accentInk,
                onSelected: _busy ? null : (_) => _toggleLabel(name),
              ),
            ActionChip(key: const ValueKey('omni-info-label-add'), avatar: const Icon(NxI.plus, size: 16), label: Text(tr('เพิ่มป้าย')), onPressed: _busy ? null : _addLabel),
          ]),
        ),
        section('การดูแล'),
        ListTile(
          key: const ValueKey('omni-info-assign'),
          leading: const Icon(NxI.userCheck),
          title: Text(tr('ผู้รับผิดชอบ')),
          subtitle: Text(c.assignedUserId == null ? tr('ยังไม่มี') : (c.isMine(me) ? tr('คุณ') : (c.assignedUserName ?? '#${c.assignedUserId}'))),
          trailing: const Icon(NxI.caretRight),
          onTap: _busy ? null : _assign,
        ),
        SwitchListTile(
          key: const ValueKey('omni-info-mute'),
          secondary: Icon(c.isMutedBy(me) ? NxI.bellSlash : NxI.bell),
          title: Text(tr('ปิดแจ้งเตือนแชทนี้')),
          subtitle: Text(tr('เฉพาะคุณ — ยังเห็นตัวเลขยังไม่อ่าน')),
          value: c.isMutedBy(me),
          onChanged: _busy
              ? null
              : (v) => _patch({'muted': v}, local: {
                    'muted_by': v ? [...{...((c.raw['muted_by'] as List?) ?? const []).map((e) => '$e'), me}] : [for (final x in ((c.raw['muted_by'] as List?) ?? const [])) if ('$x' != me) x],
                  }),
        ),
        SwitchListTile(
          key: const ValueKey('omni-info-pin'),
          secondary: const Icon(NxI.pushPin),
          title: Text(tr('ปักหมุดไว้บนสุด')),
          value: c.pinned,
          onChanged: _busy ? null : (v) => _patch({'pinned': v}, local: {'pinned': v, 'pinned_at': v ? DateTime.now().toIso8601String() : null}),
        ),
        SwitchListTile(
          key: const ValueKey('omni-info-bot'),
          secondary: const Icon(NxI.robot),
          title: Text(tr('ให้บอทตอบอัตโนมัติ')),
          subtitle: Text(tr(c.chatbotOn ? 'บอทตอบอยู่ — ทีมพิมพ์ตอบไม่ได้จนกว่าจะปิด' : 'ทีมตอบลูกค้าเอง')),
          value: c.chatbotOn,
          onChanged: _busy ? null : (v) => _patch({'chatbot_enabled': v}, local: {'chatbot_enabled': v, 'chatbot_active': v}),
        ),
        if (c.chatbotOn)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Wrap(spacing: 8, runSpacing: 6, children: [
              for (final (k, l) in omniBotProviders(c.platformId))
                ChoiceChip(
                  key: ValueKey('omni-bot-provider-$k'),
                  label: Text(tr(l)),
                  selected: c.chatbotProviderEffective == k,
                  onSelected: _busy ? null : (_) => _patch({'chatbot_provider': k}, local: {'chatbot_provider': k, 'chatbot_provider_effective': k}),
                ),
            ]),
          ),
        section('ลูกค้าใน CRM'),
        if (c.crmId != null && c.crmModule != null)
          ListTile(
            key: const ValueKey('omni-info-crm-open'),
            leading: Icon(NxI.link, color: cs.accentInk),
            title: Text(c.crmLabel ?? '#${c.crmId}'),
            subtitle: Text(tr(kOmniCrmModules.where((m) => m.$1 == c.crmModule).firstOrNull?.$2 ?? c.crmModule!)),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: tr('เลิกผูก'),
                icon: const Icon(NxI.x, size: 18),
                onPressed: _busy ? null : () => _patch({'crm_related_module': null, 'crm_related_id': null, 'crm_related_label': null}),
              ),
              const Icon(NxI.caretRight),
            ]),
            onTap: () {
              Navigator.pop(context);
              context.push(AppRoutes.crmRecord(c.crmModule!, c.crmId!));
            },
          )
        else ...[
          ListTile(key: const ValueKey('omni-info-crm-link'), leading: const Icon(NxI.link), title: Text(tr('ผูกกับลูกค้าที่มีอยู่')), onTap: _busy ? null : _linkCrm),
          if (MenuAccess.allow(context.read<AppConfig>().session, 'lead'))
            ListTile(
              key: const ValueKey('omni-info-create-lead'),
              leading: Icon(NxI.sparkle, color: cs.accentInk),
              title: Text(tr('สร้างผู้มุ่งหวังจากแชท')),
              subtitle: Text(tr('ไอแซคอ่านแชทแล้วกรอกข้อมูลให้')),
              onTap: _busy ? null : _createLead,
            ),
        ],
        ListTile(
          key: const ValueKey('omni-info-cases'),
          leading: Icon(NxI.buildings, color: cs.accentInk),
          title: Text(tr('ลูกค้า & เคส')),
          subtitle: Text(tr(c.crmModule == 'account' ? 'เคสทั้งหมดของ Account นี้' : 'ผูก Account แล้วดูเคสที่ผ่านมา')),
          trailing: const Icon(NxI.caretRight),
          onTap: () => showOmniAccountCases(context, conversation: _c, onChanged: (patch) {
            if (!mounted) return;
            setState(() => _c = OmniConversation({..._c.raw, ...patch}));
            widget.onChanged(patch);
          }),
        ),
        if (!c.isGroup && '${c.raw['customer_external_id'] ?? ''}'.isNotEmpty)
          ListTile(
            key: const ValueKey('omni-info-person'),
            leading: const Icon(NxI.userCircle),
            title: Text(tr('ข้อมูลคนนี้')),
            subtitle: Text(tr('โน้ต ลิงก์ Lead / Contact / Account เบอร์ที่พบในแชท')),
            trailing: const Icon(NxI.caretRight),
            onTap: () => showOmniMemberSheet(
              context,
              conversation: _c,
              memberId: '${c.raw['customer_external_id']}',
              name: c.name,
              onConversationChanged: (patch) {
                if (!mounted) return;
                setState(() => _c = OmniConversation({..._c.raw, ...patch}));
                widget.onChanged(patch);
              },
            ),
          ),
        ListTile(
          key: const ValueKey('omni-info-rename'),
          leading: const Icon(NxI.pencilSimple),
          title: Text(tr('ชื่อที่ทีมเห็น')),
          subtitle: Text(c.raw['crm_display_name']?.toString() ?? tr('ใช้ชื่อจากแพลตฟอร์ม')),
          onTap: _busy ? null : _rename,
        ),
        if (c.isGroup && c.platformId == 'line') ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 8, 6),
            child: Row(children: [
              Expanded(child: Text('${tr('สมาชิกกลุ่ม')}${members.isEmpty ? '' : ' (${members.length})'}', style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant))),
              TextButton.icon(
                key: const ValueKey('omni-members-sync'),
                onPressed: _membersLoading ? null : () => _loadMembers(sync: true),
                icon: _membersLoading ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.arrowsClockwise, size: 16),
                label: Text(tr('ดึงล่าสุด')),
              ),
            ]),
          ),
          for (final m in members)
            ListTile(
              dense: true,
              leading: CircleAvatar(
                radius: 16,
                backgroundImage: (m['picture_url']?.toString() ?? '').startsWith('http') ? NetworkImage(m['picture_url'].toString()) : null,
                child: (m['picture_url']?.toString() ?? '').startsWith('http') ? null : const Icon(NxI.user, size: 16),
              ),
              title: Text('${m['display_name_resolved'] ?? m['nickname'] ?? m['display_name'] ?? m['line_user_id']}'),
              subtitle: () {
                final pr = OmniMemberProfile(m);
                final chips = [
                  for (final l in pr.crmLinks) Text(omniCrmShort(l.module), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: cs.accentInk)),
                  for (final t in pr.tags.take(3)) OmniTagChip(label: t, dense: true),
                ];
                final line = m['nickname'] != null && m['display_name'] != null ? Text('${m['display_name']}') : null;
                if (chips.isEmpty) return line;
                return Wrap(spacing: 4, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [?line, ...chips]);
              }(),
              trailing: m['presence'] == 'active' ? const Icon(Icons.circle, size: 10, color: Color(0xFF16A34A)) : null,
              onTap: () => _memberActions(m),
            ),
          if (!_membersLoading && members.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text(tr('ยังไม่มีรายชื่อสมาชิก — กด "ดึงล่าสุด"'), style: theme.textTheme.bodySmall)),
        ],
      ]),
    );
  }
}
