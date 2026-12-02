import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_config.dart';
import '../../core/app_version.dart';
import '../../core/hub_selection.dart';
import '../../core/i18n.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/nx_page_route.dart';
import '../../screens/ai/web_session_screen.dart';
import '../../screens/doc_form/barcode_scan_sheet.dart' show scanProductBarcode;
import '../../screens/hub/package_picker_screen.dart' show kPackageHints;
import '../../screens/journey/job_sign_link.dart' show NxQrCode;
import '../../screens/spaces/space_switcher.dart' show SpaceAvatar, showSpaceEditor;
import '../../services/api_client.dart';
import '../app_bottom_sheet.dart';
import '../nx_icons.dart';
import 'profile_drawer.dart';

/// Result of the ＋ sheet that asks to sign in another account.
const kAddAccount = 'add-account';

/// Support contacts, set per build (`--dart-define=NX_SUPPORT_EMAIL=…`); rows without a value are hidden.
const kSupportEmail = String.fromEnvironment('NX_SUPPORT_EMAIL');
const kSupportPhone = String.fromEnvironment('NX_SUPPORT_PHONE');
const kSupportLine = String.fromEnvironment('NX_SUPPORT_LINE');
const kHelpUrl = String.fromEnvironment('NX_HELP_URL');

/// Opens links from the sheets (replaced in tests).
Future<bool> Function(Uri uri) drawerLauncher = (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

// ───────────────────────────── Status ─────────────────────────────

class StatusOption {
  const StatusOption(this.status, this.type, this.label, this.color, this.icon);
  final String status;
  final String? type;
  final String label;
  final Color color;
  final IconData icon;
  String get key => type ?? status;
}

/// Same choices as the web (CommunityChat status).
const kStatusOptions = [
  StatusOption('online', null, 'ออนไลน์', Color(0xFF16A34A), NxI.checkCircle),
  StatusOption('away', 'busy', 'ไม่ว่าง', Color(0xFFDC2626), NxI.xCircle),
  StatusOption('away', null, 'ไม่อยู่', Color(0xFFF59E0B), NxI.clock),
  StatusOption('away', 'sick_leave', 'ลาป่วย', Color(0xFF8B5CF6), NxI.warningCircle),
  StatusOption('away', 'on_leave', 'ลากิจ', Color(0xFF2563EB), NxI.calendarClock),
  StatusOption('away', 'vacation', 'ลาพักร้อน', Color(0xFF0D9488), NxI.sun),
];

StatusOption statusOptionOf(Map<String, dynamic>? p) {
  final type = (p?['status_type'] ?? '').toString();
  final status = (p?['status'] ?? 'online').toString();
  return kStatusOptions.firstWhere(
    (o) => type.isNotEmpty ? o.type == type : (o.status == status && o.type == null),
    orElse: () => kStatusOptions.first,
  );
}

/// Pick a status + short message. Returns the saved presence, or null.
Future<Map<String, dynamic>?> showStatusSheet(BuildContext context, {Map<String, dynamic>? current}) =>
    showAppBottomSheet<Map<String, dynamic>>(context: context, title: 'สถานะของฉัน', child: _StatusBody(current: current));

class _StatusBody extends StatefulWidget {
  const _StatusBody({this.current});
  final Map<String, dynamic>? current;
  @override
  State<_StatusBody> createState() => _StatusBodyState();
}

class _StatusBodyState extends State<_StatusBody> {
  late StatusOption _pick = statusOptionOf(widget.current);
  late final _msg = TextEditingController(text: (widget.current?['status_message'] ?? '').toString());
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  Future<void> _save({bool clear = false}) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final opt = clear ? kStatusOptions.first : _pick;
    final msg = clear ? null : (_msg.text.trim().isEmpty ? null : _msg.text.trim());
    try {
      await context.read<AppConfig>().apiClient.setMyPresence(status: opt.status, statusType: opt.type, message: msg);
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.pop(context, {'status': opt.status, 'status_type': opt.type, 'status_message': msg});
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = formatApiError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final o in kStatusOptions)
            ChoiceChip(
              key: ValueKey('status-${o.key}'),
              selected: _pick.key == o.key,
              onSelected: (_) {
                HapticFeedback.selectionClick();
                setState(() => _pick = o);
              },
              avatar: Container(width: 10, height: 10, decoration: BoxDecoration(color: o.color, shape: BoxShape.circle)),
              label: Text(tr(o.label)),
              showCheckmark: false,
            ),
        ]),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('status-message'),
          controller: _msg,
          maxLength: 255,
          decoration: InputDecoration(
            hintText: tr('ข้อความสั้น ๆ เช่น ทำงานที่บ้าน · ติดประชุมถึงบ่ายสาม'),
            prefixIcon: const Icon(NxI.chatCircle, size: 18),
            counterText: '',
          ),
        ),
        const SizedBox(height: 6),
        Text(tr('ทีมเห็นสถานะนี้ในแชทและรายชื่อ · ล้างเองหลัง 24 ชม.'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: cs.error))),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              key: const ValueKey('status-clear'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
              onPressed: _saving ? null : () => _save(clear: true),
              child: Text(tr('ล้างสถานะ'), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              key: const ValueKey('status-save'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
              onPressed: _saving ? null : _save,
              child: Text(tr(_saving ? 'กำลังบันทึก…' : 'บันทึก'), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ]),
      ]),
    );
  }
}

// ───────────────────────────── My QR ─────────────────────────────

/// Contact card as a QR (MECARD): any phone camera can add me as a contact.
String myContactQr({required String name, String? email, String? org}) {
  String esc(String v) => v.replaceAllMapped(RegExp(r'([\\;,:])'), (m) => '\\${m[1]}');
  return 'MECARD:N:${esc(name)};${(email ?? '').isEmpty ? '' : 'EMAIL:${esc(email!)};'}${(org ?? '').isEmpty ? '' : 'ORG:${esc(org!)};'};';
}

Future<void> showMyQrSheet(BuildContext context) {
  final config = context.read<AppConfig>();
  final s = config.session;
  final name = s.displayName ?? s.email ?? '';
  final data = myContactQr(name: name, email: s.email, org: s.businessName);
  return showAppBottomSheet<void>(
    context: context,
    title: 'QR ของฉัน',
    child: Builder(builder: (context) {
      final theme = Theme.of(context);
      final cs = theme.colorScheme;
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(name, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          Text([s.businessName ?? '', s.email ?? ''].where((e) => e.isNotEmpty).join(' · '), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 16),
          KeyedSubtree(key: const ValueKey('my-qr'), child: NxQrCode(data: data, size: 210)),
          const SizedBox(height: 10),
          Text(tr('ให้อีกฝ่ายสแกนด้วยกล้องมือถือ เพื่อบันทึกเป็นรายชื่อติดต่อ'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              key: const ValueKey('my-qr-share'),
              onPressed: () => Share.share([name, s.email ?? '', s.businessName ?? ''].where((e) => e.isNotEmpty).join('\n')),
              icon: const Icon(NxI.shareNetwork, size: 18),
              label: Text(tr('แชร์ข้อมูลติดต่อ')),
            ),
          ),
        ]),
      );
    }),
  );
}

// ───────────────────────────── ＋ Business ─────────────────────────────

/// ＋ on the rail: create a business, join with a code, or sign in another account.
/// Returns the new [DrawerBiz] to enter, [kAddAccount], or null.
Future<Object?> showAddBusinessSheet(BuildContext context) =>
    showAppBottomSheet<Object>(context: context, title: 'เพิ่มธุรกิจ', child: const _AddBody());

class _AddBody extends StatefulWidget {
  const _AddBody();
  @override
  State<_AddBody> createState() => _AddBodyState();
}

class _AddBodyState extends State<_AddBody> {
  String? _mode; // create | join
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final v = _text.text.trim();
    if (v.isEmpty) return;
    final config = context.read<AppConfig>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      DrawerBiz biz;
      if (_mode == 'create') {
        final r = await config.apiClient.createBusiness(v);
        biz = DrawerBiz(space: config.activeSpace, id: '${r['id']}', name: '${r['business_name'] ?? v}', code: r['business_code']?.toString(), role: 'owner');
      } else {
        final r = await config.apiClient.joinBusiness(v);
        final id = '${r['business_id'] ?? ''}';
        final all = visibleBusinesses(await config.apiClient.getBusinesses());
        final row = all.where((b) => '${b['id']}' == id).firstOrNull;
        biz = row == null ? DrawerBiz(space: config.activeSpace, id: id, name: 'ธุรกิจ') : DrawerBiz.from(config.activeSpace, row);
      }
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.pop(context, biz);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = formatApiError(e);
        });
      }
    }
  }

  Future<void> _scan() async {
    final code = await scanProductBarcode(context);
    if (code == null || !mounted) return;
    // A join link (…?code=XXXX) or the bare code.
    final u = Uri.tryParse(code);
    _text.text = u?.queryParameters['code'] ?? u?.queryParameters['serial_key'] ?? code;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget card(String key, IconData icon, Color tint, String title, String sub, VoidCallback onTap) {
      final on = _mode == key;
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: on ? cs.primaryContainer : cs.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            key: ValueKey('add-biz-$key'),
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: tint.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(14)),
                  child: Icon(icon, color: tint),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr(title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: on ? cs.onPrimaryContainer : null)),
                    Text(tr(sub), style: theme.textTheme.bodySmall?.copyWith(color: on ? cs.onPrimaryContainer : cs.onSurfaceVariant)),
                  ]),
                ),
                Icon(NxI.caretRight, size: 18, color: cs.outline),
              ]),
            ),
          ),
        ),
      );
    }

    void choose(String m) {
      HapticFeedback.selectionClick();
      setState(() {
        _mode = m;
        _text.clear();
        _error = null;
      });
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        card('create', NxI.buildings, const Color(0xFF6366F1), 'สร้างธุรกิจใหม่', 'คุณเป็นเจ้าของ เชิญทีมได้ภายหลัง', () => choose('create')),
        card('join', NxI.userPlus, const Color(0xFF10B981), 'เข้าร่วมด้วยรหัส', 'รหัสหรือ QR จากผู้ดูแลทีม เข้าได้ทันที', () => choose('join')),
        card('account', NxI.userCircle, const Color(0xFF0EA5E9), 'เข้าสู่ระบบบัญชีอื่น', 'อีกอีเมล หรืออีกเซิร์ฟเวอร์ บัญชีนี้ยังอยู่', () => Navigator.pop(context, kAddAccount)),
        if (_mode != null) ...[
          const SizedBox(height: 4),
          TextField(
            key: const ValueKey('add-biz-field'),
            controller: _text,
            autofocus: true,
            textInputAction: TextInputAction.done,
            textCapitalization: _mode == 'join' ? TextCapitalization.characters : TextCapitalization.words,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: tr(_mode == 'create' ? 'ชื่อธุรกิจ' : 'รหัสเข้าร่วม'),
              suffixIcon: _mode == 'join'
                  ? IconButton(key: const ValueKey('add-biz-scan'), tooltip: tr('สแกน QR'), icon: const Icon(NxI.qrCode), onPressed: _scan)
                  : null,
            ),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, key: const ValueKey('add-biz-error'), style: TextStyle(color: cs.error))),
          const SizedBox(height: 12),
          FilledButton(
            key: const ValueKey('add-biz-submit'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _busy ? null : _submit,
            child: Text(tr(_busy ? 'กำลังดำเนินการ…' : (_mode == 'create' ? 'สร้างและเข้าใช้งาน' : 'เข้าร่วม'))),
          ),
        ],
      ]),
    );
  }
}

// ───────────────────────────── Manage one Business ─────────────────────────────

/// Long-press a Business: default, leave, delete (owner), account name / colour, sign the account out here.
/// Returns true when something changed.
Future<bool?> showBusinessActions(BuildContext context, {required BuildContext host, required DrawerAccount account, required DrawerBiz biz}) async {
  final config = context.read<AppConfig>();
  final cs = Theme.of(context).colorScheme;
  final pick = await showAppBottomSheet<String>(
    context: context,
    title: biz.name,
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      if (!biz.isDefault)
        ListTile(key: const ValueKey('biz-act-default'), leading: const Icon(NxI.star), title: Text(tr('ตั้งเป็นธุรกิจหลัก')), subtitle: Text(tr('เปิดธุรกิจนี้ก่อนเมื่อเข้าสู่ระบบ')), onTap: () => Navigator.pop(context, 'default')),
      if (account.space != null)
        ListTile(key: const ValueKey('biz-act-account'), leading: const Icon(NxI.pencilSimple), title: Text(tr('ชื่อและสีของบัญชี')), subtitle: Text(account.space!.email ?? account.space!.host), onTap: () => Navigator.pop(context, 'account')),
      ListTile(
        key: const ValueKey('biz-act-leave'),
        leading: Icon(NxI.signOut, color: cs.error),
        title: Text(tr('ออกจากธุรกิจนี้'), style: TextStyle(color: cs.error)),
        subtitle: Text(tr('เข้าได้อีกครั้งเมื่อได้รับเชิญหรือมีรหัส')),
        onTap: () => Navigator.pop(context, 'leave'),
      ),
      if (biz.isOwner)
        ListTile(
          key: const ValueKey('biz-act-delete'),
          leading: Icon(NxI.trash, color: cs.error),
          title: Text(tr('ลบธุรกิจถาวร'), style: TextStyle(color: cs.error, fontWeight: FontWeight.w700)),
          subtitle: Text(tr('เฉพาะเจ้าของ · ข้อมูลทั้งหมดของธุรกิจจะถูกลบ')),
          onTap: () => Navigator.pop(context, 'delete'),
        ),
      if (account.space != null && config.spaces.length > 1)
        ListTile(
          key: const ValueKey('biz-act-signout'),
          leading: const Icon(NxI.deviceMobile),
          title: Text(tr('เอาบัญชีนี้ออกจากเครื่อง')),
          subtitle: Text(tr('ออกจากระบบ ${account.space!.email ?? account.space!.title} บนเครื่องนี้')),
          onTap: () => Navigator.pop(context, 'signout'),
        ),
      const SizedBox(height: 8),
    ]),
  );
  if (pick == null || !context.mounted) return false;
  final messenger = ScaffoldMessenger.maybeOf(host);
  final api = await accountApi(config, account);
  if (api == null || !context.mounted) return false;
  final current = account.active && biz.id == config.session.businessId;
  try {
    switch (pick) {
      case 'default':
        await api.setDefaultBusiness(biz.id);
        messenger?.showSnackBar(SnackBar(content: Text(tr('ตั้ง ${biz.name} เป็นธุรกิจหลักแล้ว'))));
        return true;
      case 'account':
        await showSpaceEditor(context, account.space!);
        return true;
      case 'leave':
        if (!await _confirm(context, 'ออกจาก ${biz.name}?', 'คุณจะไม่เห็นงานและข้อมูลของธุรกิจนี้อีก จนกว่าจะเข้าร่วมใหม่', 'ออกจากธุรกิจ')) return false;
        await api.leaveBusiness(biz.id);
        messenger?.showSnackBar(SnackBar(content: Text(tr('ออกจาก ${biz.name} แล้ว'))));
        if (current) await config.clearBusiness();
        return true;
      case 'delete':
        if (!context.mounted || !await _confirmDelete(context, biz.name)) return false;
        await api.deleteBusiness(biz.id);
        messenger?.showSnackBar(SnackBar(content: Text(tr('ลบ ${biz.name} แล้ว'))));
        if (current) await config.clearBusiness();
        return true;
      case 'signout':
        if (!await _confirm(context, 'เอาบัญชีนี้ออกจากเครื่อง?', 'ข้อมูลบนเซิร์ฟเวอร์ไม่ถูกลบ เพิ่มกลับได้ด้วยการเข้าสู่ระบบอีกครั้ง', 'เอาออก')) return false;
        await config.removeSpace(account.space!.id);
        return true;
    }
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
  }
  return false;
}

Future<bool> _confirm(BuildContext context, String title, String body, String ok) async {
  if (!context.mounted) return false;
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr(title)),
      content: Text(tr(body)),
      actions: [
        TextButton(key: const ValueKey('biz-confirm-cancel'), onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
        FilledButton(
          key: const ValueKey('biz-confirm-ok'),
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error, foregroundColor: Theme.of(ctx).colorScheme.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr(ok)),
        ),
      ],
    ),
  );
  return r == true;
}

/// Delete: type the business name to unlock the red button.
Future<bool> _confirmDelete(BuildContext context, String name) async =>
    await showDialog<bool>(context: context, builder: (_) => _DeleteDialog(name: name)) == true;

class _DeleteDialog extends StatefulWidget {
  const _DeleteDialog({required this.name});
  final String name;
  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ok = _ctrl.text.trim() == widget.name.trim();
    return AlertDialog(
      icon: Icon(NxI.warning, color: cs.error),
      title: Text(tr('ลบ ${widget.name} ถาวร?')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('งาน ลูกค้า เอกสาร และสมาชิกทั้งหมดของธุรกิจนี้จะถูกลบ ย้อนกลับไม่ได้')),
          const SizedBox(height: 12),
          Text(tr('พิมพ์ชื่อธุรกิจเพื่อยืนยัน'), style: Theme.of(context).textTheme.labelMedium),
          TextField(key: const ValueKey('biz-delete-field'), controller: _ctrl, autofocus: true, onChanged: (_) => setState(() {}), decoration: InputDecoration(hintText: widget.name)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('ยกเลิก'))),
        FilledButton(
          key: const ValueKey('biz-delete-ok'),
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          onPressed: ok ? () => Navigator.pop(context, true) : null,
          child: Text(tr('ลบถาวร')),
        ),
      ],
    );
  }
}

// ───────────────────────────── Manage all ─────────────────────────────

/// "จัดการ" on the rail: every account with its Businesses; drag to reorder, ⋮ for actions.
Future<void> showManageBusinessesSheet(BuildContext context, {required BuildContext host, required List<DrawerAccount> accounts}) =>
    showAppBottomSheet<void>(context: context, title: 'จัดการธุรกิจและบัญชี', child: _ManageBody(host: host, accounts: accounts));

class _ManageBody extends StatefulWidget {
  const _ManageBody({required this.host, required this.accounts});
  final BuildContext host;
  final List<DrawerAccount> accounts;
  @override
  State<_ManageBody> createState() => _ManageBodyState();
}

class _ManageBodyState extends State<_ManageBody> {
  late List<DrawerAccount> _accounts = widget.accounts;

  Future<void> _moveAccount(int i, int d) async {
    final config = context.read<AppConfig>();
    final sp = _accounts[i].space;
    final from = config.spaces.indexWhere((s) => s.id == sp?.id);
    if (from < 0) return;
    final to = (from + d).clamp(0, config.spaces.length - 1);
    await config.reorderSpaces(from, d > 0 ? to + 1 : to);
    setState(() {
      final list = [..._accounts];
      final a = list.removeAt(i);
      list.insert((i + d).clamp(0, list.length), a);
      _accounts = list;
    });
  }

  Future<void> _reload() async {
    final fresh = await loadDrawerAccounts(context.read<AppConfig>());
    if (mounted) setState(() => _accounts = fresh);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('ลากเพื่อเรียงธุรกิจบนแถบซ้าย · แตะ ⋯ เพื่อตั้งเป็นหลัก ออก หรือลบ'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 10),
        for (var i = 0; i < _accounts.length; i++)
          Container(
            key: ValueKey('manage-acct-${_accounts[i].space?.id ?? 'main'}'),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(18)),
            child: Column(children: [
              if (_accounts[i].space != null)
                ListTile(
                  leading: SpaceAvatar(space: _accounts[i].space!, size: 36),
                  title: Text(_accounts[i].space!.email ?? _accounts[i].space!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(_accounts[i].space!.host + (_accounts[i].active ? ' · ${tr('ใช้อยู่')}' : '')),
                  trailing: _accounts.length > 1
                      ? Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(tooltip: tr('เลื่อนขึ้น'), visualDensity: VisualDensity.compact, onPressed: i == 0 ? null : () => _moveAccount(i, -1), icon: const Icon(NxI.caretUp, size: 18)),
                          IconButton(tooltip: tr('เลื่อนลง'), visualDensity: VisualDensity.compact, onPressed: i == _accounts.length - 1 ? null : () => _moveAccount(i, 1), icon: const Icon(NxI.caretDown, size: 18)),
                        ])
                      : null,
                ),
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorderItem: (from, to) {
                  final list = [..._accounts[i].businesses];
                  final b = list.removeAt(from);
                  list.insert(to, b);
                  setState(() => _accounts[i].businesses = list);
                  saveBizOrder(_accounts[i].space, list);
                },
                children: [
                  for (var j = 0; j < _accounts[i].businesses.length; j++)
                    _ManageRow(
                      key: ValueKey('manage-biz-${_accounts[i].businesses[j].id}'),
                      index: j,
                      biz: _accounts[i].businesses[j],
                      current: _accounts[i].active && _accounts[i].businesses[j].id == config.session.businessId,
                      onMore: () async {
                        final changed = await showBusinessActions(context, host: widget.host, account: _accounts[i], biz: _accounts[i].businesses[j]);
                        if (changed == true) await _reload();
                      },
                    ),
                ],
              ),
            ]),
          ),
      ]),
    );
  }
}

class _ManageRow extends StatelessWidget {
  const _ManageRow({super.key, required this.index, required this.biz, required this.current, required this.onMore});
  final int index;
  final DrawerBiz biz;
  final bool current;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final color = biz.color(cs.primary);
    final tags = [
      if (biz.isOwner) 'เจ้าของ' else if (biz.role == 'admin') 'ผู้ดูแล',
      if (biz.isDefault) 'หลัก',
      if (current) 'ใช้อยู่',
    ];
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
        child: Row(children: [
          ReorderableDragStartListener(
            index: index,
            child: Padding(padding: const EdgeInsets.all(8), child: Icon(NxI.dotsSixVertical, size: 18, color: cs.outline)),
          ),
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(11)),
            child: Text(biz.initials, style: theme.textTheme.labelLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(biz.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (tags.isNotEmpty) Text(tags.map(tr).join(' · '), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          IconButton(key: ValueKey('manage-more-${biz.id}'), tooltip: tr('ตัวเลือก'), onPressed: onMore, icon: const Icon(NxI.dotsThree)),
        ]),
      ),
    );
  }
}

// ───────────────────────────── Admin tools ─────────────────────────────

Future<void> showAdminToolsSheet(BuildContext context, {required BuildContext host}) =>
    showAppBottomSheet<void>(context: context, title: 'ชุดโปรแกรมผู้ดูแล', child: _AdminBody(host: host));

class _AdminBody extends StatefulWidget {
  const _AdminBody({required this.host});
  final BuildContext host;
  @override
  State<_AdminBody> createState() => _AdminBodyState();
}

class _AdminBodyState extends State<_AdminBody> {
  List<Map<String, dynamic>>? _codes;
  Map<String, dynamic>? _online;
  List<Map<String, dynamic>>? _packages;

  @override
  void initState() {
    super.initState();
    final config = context.read<AppConfig>();
    final bid = config.session.businessId ?? '';
    final api = config.apiClient;
    api.getJoinCodes(bid).then((v) {
      if (mounted) setState(() => _codes = [for (final c in v) if (c['revoked_at'] == null) c]);
    }).catchError((_) {
      if (mounted) setState(() => _codes = const []);
    });
    api.getBusinessOnline(bid).then((v) {
      if (mounted) setState(() => _online = v);
    }).catchError((_) {
      if (mounted) setState(() => _online = const {});
    });
    api.getPackagesFor(bid).then((v) {
      if (mounted) setState(() => _packages = visiblePackages(v));
    }).catchError((_) {
      if (mounted) setState(() => _packages = const []);
    });
  }

  void _web(String path, String title) {
    final host = widget.host;
    Navigator.of(context).popUntil((r) => r.isFirst || r is PageRoute);
    if (host.mounted) nxPush<void>(host, WebSessionScreen(path: path, title: title), root: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    final bid = config.session.businessId ?? '';
    final sessions = (_online?['sessions'] is List) ? (_online!['sessions'] as List).whereType<Map>().toList() : const <Map>[];
    final people = {for (final s in sessions) '${s['user_id']}': '${s['user_name'] ?? ''}'};
    final code = _codes?.firstOrNull?['serial_key']?.toString();
    Widget label(String t) => Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 6),
          child: Text(tr(t), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800)),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(config.session.businessName ?? '', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        // Join code: copy / QR / share.
        label('รหัสเข้าร่วมทีม'),
        if (_codes == null)
          const LinearProgressIndicator()
        else if (code == null)
          Text(tr('ยังไม่มีรหัสเข้าร่วม — สร้างได้ที่ตั้งค่าธุรกิจ'), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant))
        else
          Container(
            key: const ValueKey('admin-join-code'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              NxQrCode(data: code, size: 74),
              const SizedBox(width: 12),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: SelectableText(code, maxLines: 1, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 1)),
                ),
              ),
              IconButton(
                key: const ValueKey('admin-copy-code'),
                tooltip: tr('คัดลอก'),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: code));
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('คัดลอกรหัสแล้ว'))));
                },
                icon: const Icon(NxI.copySimple),
              ),
              IconButton(
                tooltip: tr('แชร์'),
                onPressed: () => Share.share(tr('เข้าร่วม ${config.session.businessName ?? ''} บน MOAI NEXT ด้วยรหัส $code')),
                icon: const Icon(NxI.shareNetwork),
              ),
            ]),
          ),
        // Who is online now.
        label('ออนไลน์ตอนนี้'),
        if (_online == null)
          const LinearProgressIndicator()
        else
          Text(
            people.isEmpty ? tr('ไม่มีใครออนไลน์ หรือดูไม่ได้') : '${people.length} ${tr('คน')} · ${people.values.where((n) => n.isNotEmpty).take(6).join(', ')}',
            key: const ValueKey('admin-online'),
            style: theme.textTheme.bodyMedium,
          ),
        // Packages of this business.
        label('แพ็กเกจที่เปิดใช้'),
        if (_packages == null)
          const LinearProgressIndicator()
        else
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final p in _packages!)
              Chip(
                avatar: Icon(kPackageHints[p['code']]?.$2 ?? NxI.package, size: 16),
                label: Text(tr(p['name']?.toString() ?? '${p['code']}')),
                visualDensity: VisualDensity.compact,
              ),
          ]),
        const SizedBox(height: 18),
        FilledButton.tonalIcon(
          key: const ValueKey('admin-open-web'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          onPressed: bid.isEmpty ? null : () => _web('/business/$bid', 'ตั้งค่าธุรกิจ'),
          icon: const Icon(NxI.slidersHorizontal, size: 18),
          label: Text(tr('สมาชิก บทบาท และตั้งค่าธุรกิจ (เว็บ)')),
        ),
      ]),
    );
  }
}

// ───────────────────────────── Help ─────────────────────────────

Future<void> showHelpSheet(BuildContext context, {required BuildContext host}) {
  void go(BuildContext ctx, String route) {
    Navigator.of(ctx).popUntil((r) => r is PageRoute);
    if (host.mounted) GoRouter.maybeOf(host)?.push(route);
  }

  return showAppBottomSheet<void>(
    context: context,
    title: 'ติดต่อเราและช่วยเหลือ',
    child: Builder(builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      Widget row(String key, IconData icon, Color tint, String title, String sub, VoidCallback onTap) => ListTile(
            key: ValueKey('help-$key'),
            leading: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: tint.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: tint, size: 20),
            ),
            title: Text(tr(title), style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(tr(sub)),
            trailing: Icon(NxI.caretRight, size: 16, color: cs.outline),
            onTap: onTap,
          );
      return Column(mainAxisSize: MainAxisSize.min, children: [
        if (kSupportLine.isNotEmpty)
          row('line', NxI.chatCircle, const Color(0xFF06C755), 'แชท LINE กับทีมงาน', kSupportLine, () => drawerLauncher(Uri.parse(kSupportLine.startsWith('http') ? kSupportLine : 'https://line.me/R/ti/p/$kSupportLine'))),
        if (kSupportEmail.isNotEmpty)
          row('email', NxI.envelope, const Color(0xFF2563EB), 'อีเมลทีมงาน', kSupportEmail,
              () => drawerLauncher(Uri(scheme: 'mailto', path: kSupportEmail, query: 'subject=${Uri.encodeComponent('MOAI NEXT app ${AppVersion.value}')}'))),
        if (kSupportPhone.isNotEmpty) row('phone', NxI.phone, const Color(0xFF10B981), 'โทรหาทีมงาน', kSupportPhone, () => drawerLauncher(Uri(scheme: 'tel', path: kSupportPhone))),
        if (kHelpUrl.isNotEmpty) row('guide', NxI.question, const Color(0xFF8B5CF6), 'คู่มือการใช้งาน', 'วิธีใช้แต่ละเมนู', () => drawerLauncher(Uri.parse(kHelpUrl))),
        row('report', NxI.bug, const Color(0xFFEF4444), 'แจ้งปัญหา', 'ส่งบันทึกจากเครื่องนี้ให้ทีมพัฒนา', () => go(ctx, AppRoutes.diagnostics)),
        row('whats-new', NxI.megaphone, const Color(0xFFF59E0B), 'มีอะไรใหม่', '${tr('เวอร์ชัน')} ${AppVersion.value}', () => go(ctx, AppRoutes.whatsNew)),
        const SizedBox(height: 8),
      ]);
    }),
  );
}
