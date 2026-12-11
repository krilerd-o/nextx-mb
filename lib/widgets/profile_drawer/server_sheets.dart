import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/account_servers.dart';
import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/server_profile.dart';
import '../../core/spaces.dart';
import '../../screens/spaces/add_space_sheet.dart';
import '../../services/api_client.dart';
import '../app_bottom_sheet.dart';
import '../nx_icons.dart';
import '../nx_logout.dart';

// ───────────────────────────── Server identity ─────────────────────────────

/// The account's entry for [url] (label / colour the user gave it), if any.
AccountServer? accountServerFor(AppConfig c, String url) {
  final u = normalizeServerUrl(url);
  for (final s in c.accountServers) {
    if (s.url == u) return s;
  }
  return null;
}

/// How a server is called on the rail: the user's name for it, else the
/// first part of its host (`bafc.moai-crm.com` → `bafc`).
String serverTitle(AppConfig c, String url, {String? spaceLabel}) {
  final a = accountServerFor(c, url);
  final l = a?.label?.trim() ?? '';
  if (l.isNotEmpty) return l;
  final sl = spaceLabel?.trim() ?? '';
  if (sl.isNotEmpty) return sl;
  return (a ?? AccountServer(url: normalizeServerUrl(url))).title;
}

Color serverColor(AppConfig c, String url, {int? spaceColor}) {
  final a = accountServerFor(c, url);
  if (a?.color != null) return Color(a!.colorValue);
  if (spaceColor != null) return Color(spaceColor);
  return Color(spaceColorFor(normalizeServerUrl(url)));
}

String _hexOf(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// Rounded server tile: initials on the server's colour.
class ServerTile extends StatelessWidget {
  const ServerTile({super.key, required this.title, required this.color, this.size = 44, this.active = false, this.badge = 0, this.marker});
  final String title;
  final Color color;
  final double size;
  final bool active;
  final int badge;

  /// Small letter at the bottom right (which account, when one server has two).
  final String? marker;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tile = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(active ? size * 0.32 : size * 0.5),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [color, Color.lerp(color, Colors.black, 0.18)!]),
        boxShadow: active ? [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 12, offset: const Offset(0, 4))] : null,
      ),
      child: Text(
        serverInitials(title),
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * 0.34, letterSpacing: 0.3),
      ),
    );
    if (badge <= 0 && marker == null) return tile;
    return Stack(clipBehavior: Clip.none, children: [
      tile,
      if (badge > 0)
        Positioned(
          top: -4,
          right: -6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            constraints: const BoxConstraints(minWidth: 18),
            decoration: BoxDecoration(color: cs.error, borderRadius: BorderRadius.circular(999), border: Border.all(color: cs.surface, width: 2)),
            child: Text(
              badge > 99 ? '99+' : '$badge',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(color: cs.onError, fontWeight: FontWeight.w800, fontSize: 10),
            ),
          ),
        ),
      if (marker != null)
        Positioned(
          bottom: -3,
          right: -3,
          child: Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: cs.surface, shape: BoxShape.circle, border: Border.all(color: cs.outlineVariant)),
            child: Text(marker!, style: theme.textTheme.labelSmall?.copyWith(fontSize: 9.5, fontWeight: FontWeight.w800)),
          ),
        ),
    ]);
  }
}

Widget _sectionLabel(BuildContext context, String text) {
  final theme = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
    child: Text(tr(text), style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
  );
}

Widget _actionRow(BuildContext context, {required Key key, required IconData icon, required String title, String? subtitle, Color? color, required VoidCallback? onTap}) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  final fg = color ?? cs.onSurface;
  return ListTile(
    key: key,
    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    leading: Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(color: (color ?? cs.primary).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
      child: Icon(icon, size: 19, color: color ?? cs.primary),
    ),
    title: Text(tr(title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: onTap == null ? cs.outline : fg)),
    subtitle: subtitle == null ? null : Text(tr(subtitle), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
    onTap: onTap,
  );
}

// ───────────────────────────── Add a server ─────────────────────────────

/// "+" on the rail: the account's servers that are not on this phone yet,
/// then a new server (address / QR).
Future<void> showAddServerSheet(BuildContext host) async {
  final config = host.read<AppConfig>();
  final missing = config.accountServersNotOnDevice;
  final pick = await showAppBottomSheet<Object>(
    context: host,
    title: tr('เพิ่มเซิร์ฟเวอร์'),
    child: Builder(builder: (ctx) {
      final theme = Theme.of(ctx);
      final cs = theme.colorScheme;
      return Column(key: const ValueKey('add-server-sheet'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (missing.isNotEmpty) ...[
          _sectionLabel(ctx, 'บัญชีของคุณใช้เซิร์ฟเวอร์เหล่านี้ด้วย'),
          for (final s in missing)
            ListTile(
              key: ValueKey('add-server-known-${s.host}'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: ServerTile(title: s.title, color: Color(s.colorValue), size: 40),
              title: Text(s.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(s.host),
              trailing: Icon(NxI.plusCircle, color: cs.primary),
              onTap: () => Navigator.pop(ctx, s),
            ),
          const Divider(height: 20),
        ],
        _actionRow(ctx,
            key: const ValueKey('add-server-new'),
            icon: NxI.globe,
            title: 'เซิร์ฟเวอร์อื่น',
            subtitle: 'ใส่ที่อยู่ หรือสแกน QR จากหน้าเว็บ',
            onTap: () => Navigator.pop(ctx, 'new')),
        const SizedBox(height: 4),
        Text(
          tr('เซิร์ฟเวอร์ที่เพิ่มจะจำไว้กับบัญชี เข้าเครื่องไหนก็เลือกได้'),
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ]);
    }),
  );
  if (!host.mounted || pick == null) return;
  if (pick is AccountServer) {
    await showAddSpaceSheet(host, baseUrl: pick.url, email: config.session.email);
  } else {
    await showAddSpaceSheet(host);
  }
}

// ───────────────────────────── One server ─────────────────────────────

/// Long-press a server: rename / colour, sign out of it here, remove it from the account.
Future<void> showServerActions(BuildContext host, Space space) async {
  final config = host.read<AppConfig>();
  final active = space.id == config.activeSpace?.id;
  final title = serverTitle(config, space.baseUrl, spaceLabel: space.label);
  final color = serverColor(config, space.baseUrl, spaceColor: space.colorValue);
  final pick = await showAppBottomSheet<String>(
    context: host,
    title: null,
    child: Builder(builder: (ctx) {
      final theme = Theme.of(ctx);
      final cs = theme.colorScheme;
      final danger = nxDangerColor(ctx);
      return Column(key: const ValueKey('server-actions'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          ServerTile(title: title, color: color, size: 48, active: true),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              Text([space.host, if ((space.email ?? '').isNotEmpty) space.email!].join(' · '), maxLines: 2, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          if (active)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
              child: Text(tr('ใช้อยู่'), style: theme.textTheme.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w800)),
            ),
        ]),
        const SizedBox(height: 12),
        if (!active) _actionRow(ctx, key: const ValueKey('server-open'), icon: NxI.arrowsLeftRight, title: 'สลับไปเซิร์ฟเวอร์นี้', onTap: () => Navigator.pop(ctx, 'open')),
        _actionRow(ctx, key: const ValueKey('server-rename'), icon: NxI.pencilSimple, title: 'เปลี่ยนชื่อและสี', subtitle: 'เห็นเหมือนกันทุกเครื่อง', onTap: () => Navigator.pop(ctx, 'rename')),
        _actionRow(ctx,
            key: const ValueKey('server-signout'),
            icon: NxI.signOut,
            title: 'ออกจากระบบบนเครื่องนี้',
            subtitle: 'ยังอยู่ในรายชื่อเซิร์ฟเวอร์ของบัญชี กลับมาเพิ่มได้',
            color: danger,
            onTap: () => Navigator.pop(ctx, 'signout')),
        if (!active)
          _actionRow(ctx,
              key: const ValueKey('server-forget'),
              icon: NxI.trash,
              title: 'ลบออกจากบัญชี',
              subtitle: 'ทุกเครื่องจะไม่เห็นเซิร์ฟเวอร์นี้อีก',
              color: danger,
              onTap: () => Navigator.pop(ctx, 'forget')),
      ]);
    }),
  );
  if (!host.mounted || pick == null) return;
  switch (pick) {
    case 'open':
      await config.switchSpace(space.id);
    case 'rename':
      await showRenameServerDialog(host, url: space.baseUrl, spaceId: space.id);
    case 'signout':
      if (active) {
        if (await confirmNxLogout(host, config)) await config.logout();
      } else if (await _confirm(host, 'ออกจาก $title บนเครื่องนี้?', 'เซิร์ฟเวอร์อื่นยังใช้งานได้ตามปกติ', 'ออกจากระบบ')) {
        await config.removeSpace(space.id);
      }
    case 'forget':
      if (await _confirm(host, 'ลบ $title ออกจากบัญชี?', 'ทุกเครื่องของคุณจะออกจากระบบเซิร์ฟเวอร์นี้และไม่แนะนำให้เพิ่มอีก ข้อมูลบนเซิร์ฟเวอร์ไม่ถูกลบ', 'ลบออก')) {
        await config.removeAccountServer(space.baseUrl);
      }
  }
}

Future<bool> _confirm(BuildContext context, String title, String body, String ok) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('server-confirm'),
      title: Text(tr(title)),
      content: Text(tr(body)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
        FilledButton(
          key: const ValueKey('server-confirm-ok'),
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error, foregroundColor: Theme.of(ctx).colorScheme.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr(ok)),
        ),
      ],
    ),
  );
  return r == true;
}

/// Name and colour of a server (saved on the account, and on the Space here).
Future<void> showRenameServerDialog(BuildContext context, {required String url, String? spaceId}) async {
  final config = context.read<AppConfig>();
  final current = serverTitle(config, url);
  final ctrl = TextEditingController(text: accountServerFor(config, url)?.label ?? '');
  var color = serverColor(config, url);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      final theme = Theme.of(ctx);
      return AlertDialog(
        key: const ValueKey('server-rename-dialog'),
        title: Text(tr('เปลี่ยนชื่อและสี')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            ServerTile(title: ctrl.text.trim().isEmpty ? current : ctrl.text.trim(), color: color, size: 44, active: true),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: const ValueKey('server-rename-field'),
                controller: ctrl,
                maxLength: 40,
                decoration: InputDecoration(labelText: tr('ชื่อเซิร์ฟเวอร์'), hintText: AccountServer(url: normalizeServerUrl(url)).title, counterText: ''),
                onChanged: (_) => set(() {}),
              ),
            ),
          ]),
          const SizedBox(height: 14),
          Text(tr('สี'), style: theme.textTheme.labelMedium),
          const SizedBox(height: 8),
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (final v in spacePalette)
              InkWell(
                key: ValueKey('server-color-${v.toRadixString(16)}'),
                customBorder: const CircleBorder(),
                onTap: () => set(() => color = Color(v)),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: Color(v),
                    shape: BoxShape.circle,
                    border: Border.all(color: color.toARGB32() == v ? theme.colorScheme.onSurface : Colors.transparent, width: 2.5),
                  ),
                  child: color.toARGB32() == v ? const Icon(NxI.check, size: 16, color: Colors.white) : null,
                ),
              ),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('server-rename-save'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('บันทึก'))),
        ],
      );
    }),
  );
  if (ok != true) return;
  final label = ctrl.text.trim();
  if (spaceId != null) await config.updateSpace(spaceId, label: label, colorValue: color.toARGB32());
  await config.updateAccountServer(url, label: label, color: _hexOf(color));
}

// ───────────────────────────── Manage servers ─────────────────────────────

/// "จัดการ" under the rail: order, rename, sign out here, remove from the account.
Future<void> showManageServersSheet(BuildContext host) =>
    showAppBottomSheet<void>(context: host, title: tr('เซิร์ฟเวอร์ของฉัน'), child: _ManageServers(host: host));

class _ManageServers extends StatelessWidget {
  const _ManageServers({required this.host});
  final BuildContext host;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    final spaces = config.spaces;
    final missing = config.accountServersNotOnDevice;
    return Column(key: const ValueKey('manage-servers'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('รายชื่อนี้ผูกกับบัญชี ตามไปทุกเครื่องที่เข้าสู่ระบบ'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      const SizedBox(height: 10),
      _sectionLabel(context, 'บนเครื่องนี้'),
      for (var i = 0; i < spaces.length; i++)
        Builder(builder: (_) {
          final sp = spaces[i];
          final active = sp.id == config.activeSpace?.id;
          final title = serverTitle(config, sp.baseUrl, spaceLabel: sp.label);
          return ListTile(
            key: ValueKey('manage-server-${sp.id}'),
            contentPadding: const EdgeInsets.only(left: 4),
            leading: ServerTile(title: title, color: serverColor(config, sp.baseUrl, spaceColor: sp.colorValue), size: 40, active: active),
            title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text([sp.host, if ((sp.email ?? '').isNotEmpty) sp.email!, if (active) tr('ใช้อยู่')].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (spaces.length > 1) ...[
                IconButton(
                  key: ValueKey('manage-server-up-${sp.id}'),
                  tooltip: tr('เลื่อนขึ้น'),
                  visualDensity: VisualDensity.compact,
                  onPressed: i == 0 ? null : () => config.reorderSpaces(i, i - 1),
                  icon: const Icon(NxI.caretUp, size: 18),
                ),
                IconButton(
                  key: ValueKey('manage-server-down-${sp.id}'),
                  tooltip: tr('เลื่อนลง'),
                  visualDensity: VisualDensity.compact,
                  onPressed: i == spaces.length - 1 ? null : () => config.reorderSpaces(i, i + 2),
                  icon: const Icon(NxI.caretDown, size: 18),
                ),
              ],
              IconButton(
                key: ValueKey('manage-server-more-${sp.id}'),
                tooltip: tr('ตัวเลือก'),
                onPressed: () => showServerActions(context, sp),
                icon: const Icon(NxI.dotsThree),
              ),
            ]),
          );
        }),
      if (missing.isNotEmpty) ...[
        const SizedBox(height: 8),
        _sectionLabel(context, 'ยังไม่ได้เพิ่มบนเครื่องนี้'),
        for (final s in missing)
          ListTile(
            key: ValueKey('manage-missing-${s.host}'),
            contentPadding: const EdgeInsets.only(left: 4),
            leading: Opacity(opacity: 0.6, child: ServerTile(title: s.title, color: Color(s.colorValue), size: 40)),
            title: Text(s.title, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(s.host),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              TextButton(
                key: ValueKey('manage-missing-add-${s.host}'),
                onPressed: () => showAddSpaceSheet(context, baseUrl: s.url, email: config.session.email, background: true),
                child: Text(tr('เพิ่ม')),
              ),
              IconButton(
                key: ValueKey('manage-missing-forget-${s.host}'),
                tooltip: tr('ลบออกจากบัญชี'),
                onPressed: () async {
                  if (await _confirm(context, 'ลบ ${s.title} ออกจากบัญชี?', 'ทุกเครื่องของคุณจะไม่แนะนำเซิร์ฟเวอร์นี้อีก ข้อมูลบนเซิร์ฟเวอร์ไม่ถูกลบ', 'ลบออก')) {
                    await config.removeAccountServer(s.url);
                  }
                },
                icon: Icon(NxI.trash, size: 18, color: cs.error),
              ),
            ]),
          ),
      ],
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const ValueKey('manage-servers-add'),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
        onPressed: () => showAddSpaceSheet(context, background: true),
        icon: const Icon(NxI.plus, size: 18),
        label: Text(tr('เพิ่มเซิร์ฟเวอร์')),
      ),
    ]);
  }
}

// ───────────────────────────── After sign-in: other servers ─────────────────────────────

enum _OfferState { working, added, needsLogin }

/// "บัญชีนี้ใช้เซิร์ฟเวอร์อื่นด้วย": after signing in on a new phone (or a
/// reinstall), pick which of the account's other servers to add here. With
/// the password just typed they are signed in right away; where that does not
/// work (another password, 2FA, Google…) the row asks to sign in there.
Future<void> showServerOfferSheet(BuildContext context, List<AccountServer> servers) =>
    showAppBottomSheet<void>(context: context, title: tr('บัญชีนี้ใช้เซิร์ฟเวอร์อื่นด้วย'), child: _OfferBody(servers: servers));

class _OfferBody extends StatefulWidget {
  const _OfferBody({required this.servers});
  final List<AccountServer> servers;

  @override
  State<_OfferBody> createState() => _OfferBodyState();
}

class _OfferBodyState extends State<_OfferBody> {
  late final Set<String> _on = {for (final s in widget.servers) s.url};
  final Map<String, _OfferState> _state = {};
  final Map<String, String> _error = {};
  bool _busy = false;

  late final AppConfig _config = context.read<AppConfig>();

  @override
  void initState() {
    super.initState();
    _config; // read while the element is active; dispose uses it.
  }


  @override
  void dispose() {
    _config.clearOfferCredentials();
    super.dispose();
  }

  Future<void> _add() async {
    final config = context.read<AppConfig>();
    final creds = config.offerCredentials;
    setState(() => _busy = true);
    for (final s in widget.servers) {
      if (!_on.contains(s.url) || _state[s.url] == _OfferState.added) continue;
      if (creds == null) {
        setState(() => _state[s.url] = _OfferState.needsLogin);
        continue;
      }
      setState(() => _state[s.url] = _OfferState.working);
      try {
        final data = await config.loginOnServer(s.url, email: creds.email, password: creds.password);
        await config.addSpaceInBackground(baseUrl: s.url, data: data, email: creds.email);
        if (mounted) setState(() => _state[s.url] = _OfferState.added);
      } catch (e) {
        if (mounted) {
          setState(() {
            _state[s.url] = _OfferState.needsLogin;
            _error[s.url] = e is ApiException && e.statusCode == 0 ? tr('เชื่อมต่อไม่ได้') : tr('รหัสผ่านไม่ตรงกับเซิร์ฟเวอร์นี้ หรือต้องยืนยันเพิ่ม');
          });
        }
      }
    }
    HapticFeedback.mediumImpact();
    if (mounted) setState(() => _busy = false);
    final skipped = [for (final s in widget.servers) if (!_on.contains(s.url)) s.url];
    if (skipped.isNotEmpty) await config.skipServerOffer(skipped);
  }

  Future<void> _login(AccountServer s) async {
    final config = context.read<AppConfig>();
    final ok = await showAddSpaceSheet(context, baseUrl: s.url, email: config.offerCredentials?.email ?? config.session.email, background: true);
    if (ok && mounted) setState(() => _state[s.url] = _OfferState.added);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final started = _state.isNotEmpty;
    return Column(key: const ValueKey('server-offer'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
        tr('เลือกเซิร์ฟเวอร์ที่จะใช้บนเครื่องนี้ด้วย สลับไปมาได้จากรูปโปรไฟล์'),
        style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
      ),
      const SizedBox(height: 12),
      for (final s in widget.servers)
        Container(
          key: ValueKey('server-offer-${s.host}'),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _on.contains(s.url) ? cs.primary.withValues(alpha: 0.5) : Colors.transparent),
          ),
          child: Row(children: [
            ServerTile(title: s.title, color: Color(s.colorValue), size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                Text(s.host, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                if (_error[s.url] != null && _state[s.url] == _OfferState.needsLogin)
                  Text(_error[s.url]!, style: theme.textTheme.bodySmall?.copyWith(color: cs.error)),
              ]),
            ),
            switch (_state[s.url]) {
              _OfferState.working => const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
              _OfferState.added => Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(NxI.checkCircle, color: Color(0xFF10B981), size: 20),
                    const SizedBox(width: 4),
                    Text(tr('เพิ่มแล้ว'), key: ValueKey('server-offer-added-${s.host}'), style: theme.textTheme.labelMedium?.copyWith(color: const Color(0xFF10B981), fontWeight: FontWeight.w800)),
                  ]),
                ),
              _OfferState.needsLogin => TextButton(key: ValueKey('server-offer-login-${s.host}'), onPressed: () => _login(s), child: Text(tr('เข้าสู่ระบบ'))),
              _ => Checkbox(
                  key: ValueKey('server-offer-check-${s.host}'),
                  value: _on.contains(s.url),
                  onChanged: _busy ? null : (v) => setState(() => v == true ? _on.add(s.url) : _on.remove(s.url)),
                ),
            },
          ]),
        ),
      const SizedBox(height: 8),
      if (!started || _busy)
        FilledButton(
          key: const ValueKey('server-offer-add'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _busy || _on.isEmpty || started ? null : _add,
          child: Text(_busy ? tr('กำลังเชื่อมต่อ…') : '${tr('เพิ่มบนเครื่องนี้')} (${_on.length})'),
        ),
      TextButton(
        key: const ValueKey('server-offer-close'),
        onPressed: () async {
          if (!started) await context.read<AppConfig>().skipServerOffer([for (final s in widget.servers) s.url]);
          if (context.mounted) Navigator.pop(context);
        },
        child: Text(tr(started ? 'เสร็จ' : 'ข้ามไปก่อน')),
      ),
    ]);
  }
}

// ───────────────────────────── Login screen: pick a server ─────────────────────────────

/// The server pill of the login screen: servers this phone knows (from any
/// account) to pick from, or another one.
Future<void> showLoginServerPicker(BuildContext context) async {
  final config = context.read<AppConfig>();
  final here = normalizeServerUrl(config.apiBaseUrl);
  final known = <AccountServer>[
    for (final s in config.knownServers) s,
    for (final u in config.recentServers)
      if (!config.knownServers.any((k) => k.url == normalizeServerUrl(u)) && normalizeServerUrl(u).isNotEmpty) AccountServer(url: normalizeServerUrl(u)),
  ];
  if (!known.any((k) => k.url == here)) known.insert(0, AccountServer(url: here));
  if (known.length <= 1) {
    await config.resetServerChoice();
    if (context.mounted) context.go(AppRoutes.server);
    return;
  }
  final pick = await showAppBottomSheet<String>(
    context: context,
    title: tr('เลือกเซิร์ฟเวอร์'),
    child: Builder(builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return Column(key: const ValueKey('login-server-picker'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final s in known)
          ListTile(
            key: ValueKey('login-server-${s.host}'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: ServerTile(title: s.title, color: Color(s.colorValue), size: 40, active: s.url == here),
            title: Text(s.title, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(s.host),
            trailing: s.url == here ? Icon(NxI.checkCircle, color: cs.primary) : null,
            onTap: () => Navigator.pop(ctx, s.url),
          ),
        const Divider(height: 16),
        _actionRow(ctx, key: const ValueKey('login-server-other'), icon: NxI.globe, title: 'เซิร์ฟเวอร์อื่น', subtitle: 'ใส่ที่อยู่เซิร์ฟเวอร์', onTap: () => Navigator.pop(ctx, '')),
      ]);
    }),
  );
  if (pick == null || !context.mounted) return;
  if (pick.isEmpty) {
    await config.resetServerChoice();
    if (context.mounted) context.go(AppRoutes.server);
  } else if (pick != here) {
    HapticFeedback.selectionClick();
    await config.selectServer(pick);
  }
}

// ───────────────────────────── Sign out ─────────────────────────────

/// Sign out: of this server only, or of every server on this phone.
Future<void> runLogout(BuildContext host) async {
  final config = host.read<AppConfig>();
  if (config.spaces.length <= 1) {
    if (await confirmNxLogout(host, config)) await config.logout();
    return;
  }
  final title = serverTitle(config, config.apiBaseUrl, spaceLabel: config.activeSpace?.label);
  final pick = await showAppBottomSheet<String>(
    context: host,
    title: tr('ออกจากระบบ'),
    child: Builder(builder: (ctx) {
      final danger = nxDangerColor(ctx);
      return Column(key: const ValueKey('logout-choice'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _actionRow(ctx,
            key: const ValueKey('logout-this'),
            icon: NxI.signOut,
            title: '${tr('ออกจาก')} $title',
            subtitle: 'สลับไปเซิร์ฟเวอร์อื่นที่ยังเข้าอยู่',
            color: danger,
            onTap: () => Navigator.pop(ctx, 'this')),
        _actionRow(ctx,
            key: const ValueKey('logout-all'),
            icon: NxI.signOut,
            title: 'ออกจากทุกเซิร์ฟเวอร์ (${config.spaces.length})',
            subtitle: 'เข้าสู่ระบบใหม่ได้ทุกเมื่อ รายชื่อเซิร์ฟเวอร์ยังจำไว้',
            color: danger,
            onTap: () => Navigator.pop(ctx, 'all')),
        const SizedBox(height: 4),
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก'))),
      ]);
    }),
  );
  if (pick == null || !host.mounted) return;
  HapticFeedback.mediumImpact();
  if (pick == 'all') {
    await config.logoutAll();
  } else {
    await config.logout();
  }
}
