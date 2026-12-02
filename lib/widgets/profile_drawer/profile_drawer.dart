import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';
import '../../core/app_version.dart';
import '../../core/hub_selection.dart';
import '../../core/i18n.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/nx_page_route.dart';
import '../../core/spaces.dart';
import '../../screens/hub/package_picker_screen.dart' show kPackageHints;
import '../../screens/profile/my_signatures_screen.dart';
import '../../screens/profile/notification_prefs_screen.dart';
import '../../screens/profile/security_settings_screen.dart';
import '../../screens/profile/theme_settings_screen.dart';
import '../../screens/spaces/add_space_sheet.dart';
import '../../screens/spaces/space_switcher.dart' show runColorHandOff;
import '../../services/api_client.dart';
import '../../services/unread_service.dart';
import '../business_switch_guard.dart';
import '../nx_app_header.dart' show NxThemePill;
import '../nx_icons.dart';
import '../nx_logout.dart';
import 'drawer_sheets.dart';

/// Opens the profile drawer from the left: a rail of every Business of every
/// signed-in account, then the package switch, the profile card with status and
/// QR, the menus (mine / this phone / admin / help) and the footer.
Future<void> showProfileDrawer(BuildContext context) {
  HapticFeedback.selectionClick();
  final host = context;
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: tr('ปิด'),
    barrierColor: Colors.black.withValues(alpha: 0.38),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (ctx, _, _) => ProfileDrawer(host: host),
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return SlideTransition(position: Tween(begin: const Offset(-1, 0), end: Offset.zero).animate(curved), child: child);
    },
  );
}

/// The colour hand-off around a switch (tests run the action directly).
Future<void> Function(
  BuildContext context, {
  required Color color,
  required String badge,
  required String title,
  required String subtitle,
  Rect? origin,
  required Future<void> Function() action,
  bool goHome,
}) drawerHandOff = runColorHandOff;

/// One Business on the rail.
class DrawerBiz {
  DrawerBiz({required this.space, required this.id, required this.name, this.code, this.role, this.isDefault = false, this.raw = const {}});
  final Space? space;
  final String id;
  final String name;
  final String? code;
  final String? role;
  final bool isDefault;
  final Map<String, dynamic> raw;

  bool get isOwner => role == 'owner';
  String get initials {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    if (words.length == 1) return words.first.characters.take(2).toString().toUpperCase();
    return (words[0].characters.first + words[1].characters.first).toUpperCase();
  }

  Color color(Color fallback) => Color(spaceColorFor('${space?.baseUrl ?? ''}#$id'));

  static DrawerBiz from(Space? space, Map<String, dynamic> b) => DrawerBiz(
        space: space,
        id: '${b['id']}',
        name: '${b['business_name'] ?? b['name'] ?? 'ธุรกิจ'}',
        code: b['business_code']?.toString(),
        role: b['role']?.toString(),
        isDefault: b['is_default'] == true || b['is_default'] == 1,
        raw: b,
      );
}

/// One signed-in account and its Businesses.
class DrawerAccount {
  DrawerAccount({required this.space, required this.active, required this.businesses, this.unread = 0});
  final Space? space;
  final bool active;
  List<DrawerBiz> businesses;
  int unread;
}

/// Businesses of each account, kept for the next time the drawer opens.
final Map<String, List<Map<String, dynamic>>> _bizCache = {};

String _orderKey(Space? sp) => 'drawer_biz_order_${sp?.id ?? 'main'}';

/// [list] in the order saved for [sp] (new ones at the end).
Future<List<DrawerBiz>> applyBizOrder(Space? sp, List<DrawerBiz> list) async {
  try {
    final order = (await SharedPreferences.getInstance()).getStringList(_orderKey(sp)) ?? const [];
    if (order.isEmpty) return list;
    final pos = {for (var i = 0; i < order.length; i++) order[i]: i};
    return [...list]..sort((a, b) => (pos[a.id] ?? 1 << 20).compareTo(pos[b.id] ?? 1 << 20));
  } catch (_) {
    return list;
  }
}

Future<void> saveBizOrder(Space? sp, List<DrawerBiz> list) async {
  try {
    await (await SharedPreferences.getInstance()).setStringList(_orderKey(sp), [for (final b in list) b.id]);
  } catch (_) {}
}

/// The API client of [acct] (the app's own for the active account).
Future<ApiClient?> accountApi(AppConfig config, DrawerAccount acct) async =>
    acct.active || acct.space == null ? config.apiClient : await config.spaceClient(acct.space!);

/// Every signed-in account with its Businesses (cached ones at once, then fresh).
Future<List<DrawerAccount>> loadDrawerAccounts(AppConfig config, {void Function(List<DrawerAccount>)? onCached}) async {
  final active = config.activeSpace;
  final spaces = config.spaces.isEmpty ? <Space?>[null] : <Space?>[...config.spaces];
  List<DrawerAccount> build(bool cachedOnly) => [
        for (final sp in spaces)
          DrawerAccount(
            space: sp,
            active: sp == null || sp.id == active?.id,
            businesses: [
              for (final b in _bizCache[sp?.id ?? 'main'] ?? const <Map<String, dynamic>>[]) DrawerBiz.from(sp, b),
            ],
          ),
      ];
  final cached = build(true);
  for (final a in cached) {
    if (a.businesses.isEmpty) a.businesses = _fallbackBiz(config, a);
    a.businesses = await applyBizOrder(a.space, a.businesses);
  }
  onCached?.call(cached);
  final fresh = build(false);
  await Future.wait([
    for (final a in fresh)
      () async {
        try {
          final api = await accountApi(config, a);
          if (api == null) throw StateError('signed out');
          final list = visibleBusinesses(await api.getBusinesses());
          _bizCache[a.space?.id ?? 'main'] = list;
          a.businesses = [for (final b in list) DrawerBiz.from(a.space, b)];
          if (!a.active) a.unread = parseUnreadSummary(await api.getNotificationSummary());
        } catch (_) {
          // Offline / older server: keep what we had.
        }
        if (a.businesses.isEmpty) a.businesses = _fallbackBiz(config, a);
        a.businesses = await applyBizOrder(a.space, a.businesses);
      }(),
  ]);
  return fresh;
}

/// Before the list arrives: the Business we know of (the session / the saved Space).
List<DrawerBiz> _fallbackBiz(AppConfig config, DrawerAccount a) {
  if (a.active) {
    final id = config.session.businessId;
    if (id == null || id.isEmpty) return const [];
    return [DrawerBiz(space: a.space, id: id, name: config.session.businessName ?? 'ธุรกิจ', role: config.session.businessRole)];
  }
  final sp = a.space!;
  final id = sp.bundle['session_business_id']?.toString() ?? '';
  return [DrawerBiz(space: sp, id: id.isEmpty ? sp.id : id, name: sp.businessName ?? sp.title)];
}

/// Enters [biz] (switching account first when it belongs to another one) in the
/// package used there last / the default one; without one, the package picker opens.
Future<void> enterBusiness(BuildContext host, AppConfig config, DrawerBiz biz, {Map<String, dynamic>? package}) async {
  final sameAccount = biz.space == null || biz.space!.id == config.activeSpace?.id;
  if (sameAccount && biz.id == config.session.businessId) return;
  if (!await confirmBusinessSwitch(host)) return;
  if (!host.mounted) return;

  Future<void> select() async {
    Map<String, dynamic>? pkg = package;
    if (pkg == null) {
      try {
        final list = visiblePackages(await config.apiClient.getPackagesFor(biz.id));
        pkg = autoPackage(
          list,
          lastCode: await config.lastPackageFor(biz.id),
          userDefaultId: biz.raw['user_default_package_id']?.toString(),
          businessDefaultId: biz.raw['default_package_id']?.toString(),
        );
      } catch (_) {}
    }
    await config.selectBusiness(
      businessId: biz.id,
      businessName: biz.name,
      packageCode: pkg?['code']?.toString(),
      packageId: pkg?['id']?.toString(),
    );
  }

  if (!sameAccount) {
    final sp = biz.space!;
    await drawerHandOff(host, color: sp.color, badge: sp.initials, title: sp.title, subtitle: sp.host, action: () async {
      await config.switchSpace(sp.id);
      if (config.session.businessId != biz.id) await select();
    });
    return;
  }
  await drawerHandOff(
    host,
    color: biz.color(Theme.of(host).colorScheme.primary),
    badge: biz.initials,
    title: tr('กำลังเปลี่ยนเป็น ${biz.name}'),
    subtitle: (package?['name'] ?? '').toString(),
    origin: null,
    action: select,
  );
}

class ProfileDrawer extends StatefulWidget {
  const ProfileDrawer({super.key, required this.host});

  /// The page under the drawer: switches, pages and sheets open from it.
  final BuildContext host;

  @override
  State<ProfileDrawer> createState() => _ProfileDrawerState();
}

class _ProfileDrawerState extends State<ProfileDrawer> {
  List<DrawerAccount> _accounts = const [];
  List<Map<String, dynamic>>? _packages;
  Map<String, dynamic>? _presence;
  int? _deviceCount;
  double _drag = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  AppConfig get _config => context.read<AppConfig>();

  Future<void> _load() async {
    final config = _config;
    unawaited(_loadPackages());
    unawaited(_loadPresence());
    unawaited(_loadDevices());
    final fresh = await loadDrawerAccounts(config, onCached: (c) {
      if (mounted) setState(() => _accounts = c);
    });
    if (mounted) setState(() => _accounts = fresh);
  }

  Future<void> _loadPackages() async {
    final bid = _config.session.businessId;
    if (bid == null || bid.isEmpty) return;
    try {
      final list = visiblePackages(await _config.apiClient.getPackagesFor(bid));
      if (mounted) setState(() => _packages = list);
    } catch (_) {}
  }

  Future<void> _loadPresence() async {
    final uid = _config.session.userId;
    if (uid == null) return;
    try {
      final p = await _config.apiClient.getMyPresence(uid);
      if (mounted) setState(() => _presence = p ?? const {});
    } catch (_) {}
  }

  Future<void> _loadDevices() async {
    try {
      final r = await _config.apiClient.getDeviceSessions();
      if (mounted && !r.unavailable) setState(() => _deviceCount = r.list.length);
    } catch (_) {}
  }

  /// Closes the drawer, then runs [then] on the page under it.
  void _closeThen(FutureOr<void> Function(BuildContext host) then) {
    Navigator.of(context).pop();
    final host = widget.host;
    if (host.mounted) then(host);
  }

  void _push(Widget page) => _closeThen((h) => nxPush<void>(h, page, root: true));
  void _route(String route) => _closeThen((h) => GoRouter.maybeOf(h)?.push(route));

  Future<void> _tapBiz(DrawerBiz biz) async {
    final config = _config;
    final same = (biz.space == null || biz.space!.id == config.activeSpace?.id) && biz.id == config.session.businessId;
    if (same) {
      HapticFeedback.selectionClick();
      return;
    }
    HapticFeedback.mediumImpact();
    _closeThen((h) => enterBusiness(h, config, biz));
  }

  Future<void> _switchPackage(Map<String, dynamic> p) async {
    final config = _config;
    final code = p['code']?.toString() ?? '';
    if (code == config.session.packageCode) return;
    HapticFeedback.mediumImpact();
    final name = p['name']?.toString() ?? code;
    _closeThen((h) => drawerHandOff(
          h,
          color: _hex(p['color']) ?? Theme.of(h).colorScheme.primary,
          badge: name.characters.take(2).toString().toUpperCase(),
          title: tr('กำลังเปลี่ยนเป็น $name'),
          subtitle: config.session.businessName ?? '',
          origin: null,
          action: () => config.selectPackage(code: code, packageId: p['id']?.toString()),
        ));
  }

  Future<void> _manageBiz(DrawerBiz biz) async {
    final acct = _accounts.firstWhere((a) => a.businesses.contains(biz), orElse: () => _accounts.first);
    final changed = await showBusinessActions(context, host: widget.host, account: acct, biz: biz);
    if (changed == true && mounted) await _load();
  }

  Future<void> _add() async {
    final config = _config;
    final r = await showAddBusinessSheet(context);
    if (!mounted || r == null) return;
    if (r is DrawerBiz) {
      _closeThen((h) => enterBusiness(h, config, r));
    } else if (r == kAddAccount) {
      _closeThen((h) => showAddSpaceSheet(h));
    }
  }

  Future<void> _manageAll() async {
    await showManageBusinessesSheet(context, host: widget.host, accounts: _accounts);
    if (mounted) await _load();
  }

  Future<void> _status() async {
    final p = await showStatusSheet(context, current: _presence);
    if (p != null && mounted) setState(() => _presence = p);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final width = (mq.size.width * 0.9).clamp(280.0, 440.0);
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        onHorizontalDragUpdate: (d) => setState(() => _drag = (_drag + d.delta.dx).clamp(-width, 0)),
        onHorizontalDragEnd: (d) {
          if (_drag < -width * 0.3 || (d.primaryVelocity ?? 0) < -500) {
            Navigator.of(context).pop();
          } else {
            setState(() => _drag = 0);
          }
        },
        child: Transform.translate(
          offset: Offset(_drag, 0),
          child: Material(
            key: const ValueKey('profile-drawer'),
            color: cs.surface,
            elevation: 12,
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(28)),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: width,
              height: mq.size.height,
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _Rail(
                  accounts: _accounts,
                  onTap: _tapBiz,
                  onLongPress: _manageBiz,
                  onAdd: _add,
                  onManage: _manageAll,
                ),
                Expanded(child: _panel(context)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    final s = config.session;
    final pkgs = _packages ?? const <Map<String, dynamic>>[];
    final pad = MediaQuery.paddingOf(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(14, pad.top + 14, 14, pad.bottom + 16),
      children: [
        // ── 1. Package of this Business (top, one tap).
        if (pkgs.length > 1) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(tr('แพ็กเกจ'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
          ),
          SizedBox(
            height: 40,
            child: ListView.separated(
              key: const ValueKey('drawer-packages'),
              scrollDirection: Axis.horizontal,
              itemCount: pkgs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, i) => _PackagePill(p: pkgs[i], selected: pkgs[i]['code']?.toString() == s.packageCode, onTap: () => _switchPackage(pkgs[i])),
            ),
          ),
          const SizedBox(height: 14),
        ],

        // ── 2. Profile card: photo + status dot, name, business · role, QR, status.
        _ProfileCard(
          presence: _presence,
          onOpen: () => _route(AppRoutes.profile),
          onQr: () => showMyQrSheet(context),
          onStatus: _status,
        ),
        const SizedBox(height: 14),

        // ── 3. Menus.
        _Section(title: 'ของฉัน', children: [
          _Item(key: const ValueKey('drawer-profile'), icon: NxI.userCircle, tint: const Color(0xFF6366F1), title: 'โปรไฟล์', onTap: () => _route(AppRoutes.profile)),
          _Item(key: const ValueKey('drawer-signatures'), icon: NxI.signature, tint: const Color(0xFFEC4899), title: 'ลายเซ็น', onTap: () => _push(const MySignaturesScreen())),
          _Item(key: const ValueKey('drawer-security'), icon: NxI.shieldCheck, tint: const Color(0xFF10B981), title: 'ความปลอดภัย', onTap: () => _push(const SecuritySettingsScreen())),
        ]),
        _Section(title: 'บนเครื่องนี้', children: [
          _Item(key: const ValueKey('drawer-theme'), icon: NxI.palette, tint: const Color(0xFF8B5CF6), title: 'ธีมและเมนู', onTap: () => _push(const ThemeSettingsScreen())),
          _Item(key: const ValueKey('drawer-notifications'), icon: NxI.bell, tint: const Color(0xFFF43F5E), title: 'การแจ้งเตือน', onTap: () => _push(const NotificationPrefsScreen())),
          _Item(
            key: const ValueKey('drawer-devices'),
            icon: NxI.monitorSmartphone,
            tint: const Color(0xFF0EA5E9),
            title: 'จัดการอุปกรณ์',
            trailing: _deviceCount == null ? null : '$_deviceCount',
            onTap: () => _route(AppRoutes.devices),
          ),
        ]),
        if (s.isBusinessAdmin)
          _Section(title: 'ผู้ดูแล', children: [
            _Item(
              key: const ValueKey('drawer-admin'),
              icon: NxI.slidersHorizontal,
              tint: const Color(0xFF2563EB),
              title: 'ชุดโปรแกรมผู้ดูแล',
              subtitle: 'รหัสเข้าร่วม ใครออนไลน์ แพ็กเกจ',
              onTap: () => showAdminToolsSheet(context, host: widget.host),
            ),
          ]),
        _Section(title: 'ช่วยเหลือ', children: [
          _Item(key: const ValueKey('drawer-help'), icon: NxI.headset, tint: const Color(0xFFEF4444), title: 'ติดต่อเรา', onTap: () => showHelpSheet(context, host: widget.host)),
          _Item(
            key: const ValueKey('drawer-whats-new'),
            icon: NxI.megaphone,
            tint: const Color(0xFFF59E0B),
            title: 'มีอะไรใหม่',
            trailing: 'v${AppVersion.value}',
            onTap: () => _route(AppRoutes.whatsNew),
          ),
        ]),

        // ── 4. Footer: language, light/dark, settings, sign out.
        const SizedBox(height: 6),
        Row(children: [
          _LangToggle(code: config.uiLocaleCode, onChanged: config.setUiLocaleCode),
          const Spacer(),
          NxThemePill(mode: config.themeMode, onChanged: config.setThemeMode),
          IconButton(
            key: const ValueKey('drawer-settings'),
            tooltip: tr('การตั้งค่า'),
            icon: const Icon(NxI.gear),
            onPressed: () => _route(AppRoutes.settings),
          ),
        ]),
        const SizedBox(height: 8),
        NxLogoutButton(
          key: const ValueKey('drawer-logout'),
          onPressed: () => _closeThen((h) async {
            final c = h.read<AppConfig>();
            if (await confirmNxLogout(h, c)) await c.logout();
          }),
        ),
      ],
    );
  }
}

Color? _hex(Object? v) {
  final s = v?.toString().replaceAll('#', '').trim() ?? '';
  if (s.length != 6) return null;
  final n = int.tryParse(s, radix: 16);
  return n == null ? null : Color(0xFF000000 | n);
}

// ───────────────────────────── Rail ─────────────────────────────

class _Rail extends StatelessWidget {
  const _Rail({required this.accounts, required this.onTap, required this.onLongPress, required this.onAdd, required this.onManage});
  final List<DrawerAccount> accounts;
  final ValueChanged<DrawerBiz> onTap;
  final ValueChanged<DrawerBiz> onLongPress;
  final VoidCallback onAdd;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    final pad = MediaQuery.paddingOf(context);
    final many = accounts.length > 1;
    return Container(
      key: const ValueKey('drawer-rail'),
      width: 76,
      color: cs.surfaceContainerHighest.withValues(alpha: theme.brightness == Brightness.dark ? 0.5 : 0.7),
      child: Column(children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.only(top: pad.top + 12, bottom: 8),
            children: [
              for (var i = 0; i < accounts.length; i++) ...[
                if (many && i > 0) _AccountDivider(space: accounts[i].space),
                if (many && i == 0) _AccountDivider(space: accounts[i].space, first: true),
                for (var j = 0; j < accounts[i].businesses.length; j++)
                  _RailTile(
                    biz: accounts[i].businesses[j],
                    active: accounts[i].active && accounts[i].businesses[j].id == config.session.businessId,
                    // Unread of another account: on its first Business.
                    badge: !accounts[i].active && j == 0
                        ? accounts[i].unread
                        : accounts[i].active && accounts[i].businesses[j].id == config.session.businessId
                            ? UnreadNotifications.instance.count
                            : 0,
                    onTap: () => onTap(accounts[i].businesses[j]),
                    onLongPress: () => onLongPress(accounts[i].businesses[j]),
                  ),
              ],
            ],
          ),
        ),
        _RailButton(key: const ValueKey('drawer-add-biz'), icon: NxI.plus, label: 'เพิ่ม', onTap: onAdd),
        _RailButton(key: const ValueKey('drawer-manage-biz'), icon: NxI.slidersHorizontal, label: 'จัดการ', onTap: onManage),
        SizedBox(height: pad.bottom + 10),
      ]),
    );
  }
}

class _AccountDivider extends StatelessWidget {
  const _AccountDivider({required this.space, this.first = false});
  final Space? space;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sp = space;
    return Padding(
      padding: EdgeInsets.fromLTRB(10, first ? 0 : 6, 10, 8),
      child: Row(children: [
        if (!first) Expanded(child: Divider(height: 1, color: cs.outlineVariant)),
        if (sp != null)
          Tooltip(
            message: '${sp.title}\n${sp.email ?? sp.host}',
            child: Container(
              margin: EdgeInsets.symmetric(horizontal: first ? 0 : 4),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: sp.color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
              child: Text(
                (sp.email ?? sp.title).characters.take(1).toString().toUpperCase(),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        if (first) Expanded(child: Divider(height: 1, indent: 4, color: cs.outlineVariant)),
        if (!first) Expanded(child: Divider(height: 1, color: cs.outlineVariant)),
      ]),
    );
  }
}

class _RailTile extends StatelessWidget {
  const _RailTile({required this.biz, required this.active, required this.badge, required this.onTap, required this.onLongPress});
  final DrawerBiz biz;
  final bool active;
  final int badge;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final color = biz.color(cs.primary);
    return Tooltip(
      message: biz.name,
      child: InkWell(
        key: ValueKey('drawer-biz-${biz.space?.id ?? 'main'}-${biz.id}'),
        onTap: onTap,
        onLongPress: () {
          HapticFeedback.mediumImpact();
          onLongPress();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            // Active marker.
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 4,
              height: active ? 36 : 0,
              decoration: BoxDecoration(color: cs.primary, borderRadius: const BorderRadius.horizontal(right: Radius.circular(4))),
            ),
            Expanded(
              child: Column(children: [
                Stack(clipBehavior: Clip.none, children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(active ? 16 : 24),
                      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [color, Color.lerp(color, Colors.black, 0.2)!]),
                      boxShadow: active ? [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 12, offset: const Offset(0, 4))] : null,
                    ),
                    child: Text(
                      biz.initials,
                      style: theme.textTheme.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800),
                    ),
                  ),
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
                ]),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    biz.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10.5,
                      color: active ? cs.onSurface : cs.onSurfaceVariant,
                      fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                    ),
                  ),
                ),
              ]),
            ),
            const SizedBox(width: 4),
          ]),
        ),
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({super.key, required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Icon(icon, size: 20, color: cs.primary),
          ),
          const SizedBox(height: 3),
          Text(tr(label), style: theme.textTheme.labelSmall?.copyWith(fontSize: 10.5, color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

// ───────────────────────────── Panel parts ─────────────────────────────

class _PackagePill extends StatelessWidget {
  const _PackagePill({required this.p, required this.selected, required this.onTap});
  final Map<String, dynamic> p;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final code = p['code']?.toString() ?? '';
    final color = _hex(p['color']) ?? cs.primary;
    final fg = selected ? (ThemeData.estimateBrightnessForColor(color) == Brightness.dark ? Colors.white : const Color(0xFF1C1C1E)) : cs.onSurface;
    return Material(
      color: selected ? color : cs.surfaceContainerHighest.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        key: ValueKey('drawer-pkg-$code'),
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(kPackageHints[code]?.$2 ?? NxI.package, size: 16, color: selected ? fg : color),
            const SizedBox(width: 6),
            Text(
              tr(p['name']?.toString() ?? code.toUpperCase()),
              style: theme.textTheme.labelLarge?.copyWith(color: fg, fontWeight: selected ? FontWeight.w800 : FontWeight.w600),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.presence, required this.onOpen, required this.onQr, required this.onStatus});
  final Map<String, dynamic>? presence;
  final VoidCallback onOpen;
  final VoidCallback onQr;
  final VoidCallback onStatus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    final s = config.session;
    final name = s.displayName ?? s.email ?? '';
    final image = config.profileAvatarImage;
    final st = statusOptionOf(presence);
    final msg = (presence?['status_message'] ?? '').toString();
    final role = switch (s.businessRole) { 'owner' => 'เจ้าของ', 'admin' => 'ผู้ดูแล', _ => null };
    return Container(
      key: const ValueKey('drawer-profile-card'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.alphaBlend(cs.primary.withValues(alpha: 0.14), cs.surfaceContainerHighest), cs.surfaceContainerHighest.withValues(alpha: 0.6)],
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 6, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Stack(clipBehavior: Clip.none, children: [
                  CircleAvatar(
                    radius: 30,
                    backgroundColor: cs.primary.withValues(alpha: 0.16),
                    backgroundImage: image,
                    onBackgroundImageError: image == null ? null : (_, _) {},
                    child: image == null
                        ? Text(name.characters.take(1).toString().toUpperCase(), style: theme.textTheme.titleLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w800))
                        : null,
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      key: const ValueKey('drawer-presence-dot'),
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(color: st.color, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 3)),
                    ),
                  ),
                ]),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    Text(
                      [s.businessName ?? '', if (role != null) tr(role)].where((e) => e.isNotEmpty).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    if ((s.email ?? '').isNotEmpty && s.email != name)
                      Text(s.email!, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
                IconButton(
                  key: const ValueKey('drawer-qr'),
                  tooltip: tr('QR ของฉัน'),
                  icon: const Icon(NxI.qrCode),
                  onPressed: onQr,
                ),
              ]),
              const SizedBox(height: 10),
              // Status: tap to change.
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Material(
                  color: cs.surface.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    key: const ValueKey('drawer-status'),
                    borderRadius: BorderRadius.circular(14),
                    onTap: onStatus,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(children: [
                        Container(width: 10, height: 10, decoration: BoxDecoration(color: st.color, shape: BoxShape.circle)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            presence == null || presence!.isEmpty
                                ? tr('บอกทีมว่าตอนนี้เป็นอย่างไร…')
                                : [tr(st.label), if (msg.isNotEmpty) msg].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(color: presence == null || presence!.isEmpty ? cs.onSurfaceVariant : cs.onSurface),
                          ),
                        ),
                        Icon(NxI.pencilSimple, size: 16, color: cs.onSurfaceVariant),
                      ]),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 2),
          child: Text(tr(title), style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
        ),
        ...children,
      ]),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({super.key, required this.icon, required this.tint, required this.title, required this.onTap, this.subtitle, this.trailing});
  final IconData icon;
  final Color tint;
  final String title;
  final String? subtitle;
  final String? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: tint.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(11)),
            child: Icon(icon, size: 19, color: tint),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr(title), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
              if (subtitle != null)
                Text(tr(subtitle!), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          if (trailing != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(999)),
              child: Text(trailing!, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
            ),
          const SizedBox(width: 4),
          Icon(NxI.caretRight, size: 16, color: cs.outline),
        ]),
      ),
    );
  }
}

class _LangToggle extends StatelessWidget {
  const _LangToggle({required this.code, required this.onChanged});
  final String code;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget seg(String c, String label) {
      final on = code == c;
      return InkWell(
        key: ValueKey('drawer-lang-$c'),
        borderRadius: BorderRadius.circular(999),
        onTap: on ? null : () => onChanged(c),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(color: on ? cs.primary : Colors.transparent, borderRadius: BorderRadius.circular(999)),
          child: Text(label, style: theme.textTheme.labelLarge?.copyWith(color: on ? cs.onPrimary : cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [seg('th', 'TH'), seg('en', 'EN')]),
    );
  }
}
