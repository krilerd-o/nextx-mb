import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';
import '../../core/effects.dart';
import '../../core/nx_motion.dart';
import '../../core/ui_font.dart' show kUiScales;
import '../../core/account_servers.dart';
import '../../core/app_version.dart';
import '../../core/hub_selection.dart';
import '../nx_avatar.dart' show nxPhotoUrl, nxAvatarImage;
import '../../core/i18n.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/nx_page_route.dart';
import '../../core/server_profile.dart';
import '../../core/spaces.dart';
import '../../screens/app_launcher/app_launcher_drawer_section.dart';
import '../../screens/app_launcher/app_launcher_open.dart' show openLauncherItem;
import '../../screens/app_launcher/app_launcher_screen.dart' show AppLauncherScreen;
import '../../screens/hub/package_picker_screen.dart' show kPackageHints;
import '../../screens/profile/my_signatures_screen.dart';
import '../../screens/profile/notification_prefs_screen.dart';
import '../../screens/profile/theme_settings_screen.dart';
import '../../screens/spaces/add_space_sheet.dart';
import '../../screens/spaces/space_switcher.dart' show runColorHandOff;
import '../../services/api_client.dart';
import '../../services/api_exceptions.dart';
import '../../services/unread_service.dart';
import '../app_bottom_sheet.dart';
import '../business_switch_guard.dart';
import '../nx_color_wheel_sheet.dart';
import '../nx_icons.dart';
import '../nx_logout.dart';
import '../settings_tiles.dart';
import 'drawer_sheets.dart';
import 'server_sheets.dart';

/// Opens the profile drawer from the left: a rail of the servers on this phone
/// (tap to switch, + to add, the account's list follows it to every phone),
/// then who (profile card with status and QR), where (business · package on
/// this server, one tap to switch), two short menu groups and sign out.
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

class _ProfileDrawerState extends State<ProfileDrawer> with SingleTickerProviderStateMixin {
  Map<String, dynamic>? _presence;
  int? _deviceCount;
  final Map<String, int> _unread = {};

  /// Spaces whose sign-in ended (token gone or refused): tap signs in again.
  final Set<String> _expired = {};

  /// How far the drawer is dragged off (px, ≤ 0). Only the drawer's position follows it:
  /// the content is not rebuilt while the finger moves.
  late final AnimationController _drag = AnimationController.unbounded(vsync: this, value: 0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  AppConfig get _config => context.read<AppConfig>();

  Future<void> _load() async {
    unawaited(_loadPresence());
    unawaited(_loadDevices());
    unawaited(_loadUnread());
    unawaited(_config.syncAccountServers());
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

  /// Unread of the other servers (the active one comes from the live count).
  Future<void> _loadUnread() async {
    final config = _config;
    await Future.wait([
      for (final sp in config.spaces)
        if (sp.id != config.activeSpace?.id)
          () async {
            try {
              final api = await config.spaceClient(sp);
              if (api == null) {
                if (mounted) setState(() => _expired.add(sp.id));
                return;
              }
              final n = parseUnreadSummary(await api.getNotificationSummary());
              if (mounted) setState(() => _unread[sp.id] = n);
            } catch (e) {
              final code = switch (e) {
                ApiException(:final statusCode) => statusCode,
                ApiEnvelopeException(:final statusCode) => statusCode,
                DioException(:final response) => response?.statusCode,
                _ => null,
              };
              if (code == 401 && mounted) setState(() => _expired.add(sp.id));
            }
          }(),
    ]);
  }

  /// Closes the drawer, then runs [then] on the page under it.
  void _closeThen(FutureOr<void> Function(BuildContext host) then) {
    Navigator.of(context).pop();
    final host = widget.host;
    if (host.mounted) then(host);
  }

  void _push(Widget page) => _closeThen((h) => nxPush<void>(h, page, root: true));
  void _route(String route) => _closeThen((h) => GoRouter.maybeOf(h)?.push(route));

  void _tapSpace(Space sp) {
    final config = _config;
    if (sp.id == config.activeSpace?.id || sp.id == _kHere) {
      HapticFeedback.selectionClick();
      return;
    }
    HapticFeedback.mediumImpact();
    final title = serverTitle(config, sp.baseUrl, spaceLabel: sp.label);
    if (_expired.contains(sp.id)) {
      // Sign in there again (same Space, new token), then open it.
      _closeThen((h) async {
        final ok = await showAddSpaceSheet(h, baseUrl: sp.baseUrl, email: sp.email, background: true);
        if (!ok || !h.mounted) return;
        final fresh = config.spaces.where((s) => normalizeServerUrl(s.baseUrl) == normalizeServerUrl(sp.baseUrl) && s.email == sp.email).firstOrNull ?? sp;
        await drawerHandOff(
          h,
          color: serverColor(config, sp.baseUrl, spaceColor: sp.colorValue),
          badge: serverInitials(title),
          title: tr('กำลังสลับไป $title'),
          subtitle: sp.email ?? sp.host,
          action: () => config.switchSpace(fresh.id),
        );
      });
      return;
    }
    _closeThen((h) => drawerHandOff(
          h,
          color: serverColor(config, sp.baseUrl, spaceColor: sp.colorValue),
          badge: serverInitials(title),
          title: tr('กำลังสลับไป $title'),
          subtitle: sp.email ?? sp.host,
          action: () => config.switchSpace(sp.id),
        ));
  }

  void _longSpace(Space sp) {
    if (sp.id == _kHere) return;
    HapticFeedback.mediumImpact();
    _closeThen((h) => showServerActions(h, sp));
  }

  Future<void> _workspace() async {
    final r = await showWorkspaceSheet(context, host: widget.host);
    if (!mounted || r == null) return;
    final config = _config;
    switch (r) {
      case DrawerBiz biz:
        _closeThen((h) => enterBusiness(h, config, biz));
      case Map<String, dynamic> pkg:
        _switchPackage(pkg);
      case kAddAccount:
        _closeThen((h) => showAddServerSheet(h));
    }
  }

  void _switchPackage(Map<String, dynamic> p) {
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

  Future<void> _status() async {
    final p = await showStatusSheet(context, current: _presence);
    if (p != null && mounted) setState(() => _presence = p);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final width = (mq.size.width * 0.9).clamp(280.0, 420.0);
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        onHorizontalDragUpdate: (d) => _drag.value = (_drag.value + d.delta.dx).clamp(-width, 0.0),
        onHorizontalDragEnd: (d) {
          if (_drag.value < -width * 0.3 || (d.primaryVelocity ?? 0) < -500) {
            Navigator.of(context).pop();
          } else {
            _drag.animateTo(0, duration: NxMotion.duration(context, NxMotion.springBackMs), curve: NxMotion.settleCurve);
          }
        },
        child: AnimatedBuilder(
          animation: _drag,
          builder: (context, child) => Transform.translate(offset: Offset(_drag.value, 0), child: child),
          child: RepaintBoundary(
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
                  unread: _unread,
                  expired: _expired,
                  onTap: _tapSpace,
                  onLongPress: _longSpace,
                  onAdd: () => _closeThen((h) => showAddServerSheet(h)),
                  onManage: () => _closeThen((h) => showManageServersSheet(h)),
                ),
                Expanded(child: _panel(context)),
              ]),
            ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel(BuildContext context) {
    final config = context.watch<AppConfig>();
    final s = config.session;
    final pad = MediaQuery.paddingOf(context);
    final server = serverTitle(config, config.apiBaseUrl, spaceLabel: config.activeSpace?.label);
    // Sign out stays pinned under the list so it never needs a scroll.
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(
      padding: EdgeInsets.fromLTRB(14, pad.top + 14, 14, 12),
      children: [
        // ── 1. Who: photo + status, name, QR.
        _ProfileCard(
          presence: _presence,
          onOpen: () => _route(AppRoutes.profile),
          onQr: () => showMyQrSheet(context),
          onStatus: _status,
        ),
        const SizedBox(height: 10),

        // ── 2. Where: business · package on this server (tap to switch).
        _ContextCard(server: server, onTap: _workspace),
        const SizedBox(height: 12),

        // ── 3. Quick settings: one tap, no page to open.
        const _QuickSettings(),
        const SizedBox(height: 14),

        // ── 4. Menus.
        const _Heading('บัญชีของฉัน'),
        _Group(children: [
          _Item(key: const ValueKey('drawer-profile'), icon: NxI.userCircle, tint: const Color(0xFF6366F1), title: 'โปรไฟล์', subtitle: 'รหัสผ่านและความปลอดภัย', onTap: () => _route(AppRoutes.profile)),
          _Item(key: const ValueKey('drawer-signatures'), icon: NxI.signature, tint: const Color(0xFFEC4899), title: 'ลายเซ็น', onTap: () => _push(const MySignaturesScreen())),
          _Item(key: const ValueKey('drawer-notifications'), icon: NxI.bell, tint: const Color(0xFFF97316), title: 'การแจ้งเตือน', onTap: () => _push(const NotificationPrefsScreen())),
          _Item(
            key: const ValueKey('drawer-devices'),
            icon: NxI.monitorSmartphone,
            tint: const Color(0xFF0EA5E9),
            title: 'อุปกรณ์ที่เข้าใช้',
            trailing: _deviceCount == null ? null : '$_deviceCount',
            onTap: () => _route(AppRoutes.devices),
          ),
        ]),
        const SizedBox(height: 14),
        // ── ระบบอื่น (ตารางไอคอนแบบ Google — แอปของบริษัท + ของฉัน)
        AppLauncherDrawerSection(
          onOpenItem: (item) => _closeThen((h) => openLauncherItem(h, item)),
          onOpenAll: () => _push(const AppLauncherScreen()),
        ),
        const SizedBox(height: 14),
        const _Heading('แอปและช่วยเหลือ'),
        _Group(children: [
          if (s.isBusinessAdmin)
            _Item(
              key: const ValueKey('drawer-admin'),
              icon: NxI.slidersHorizontal,
              tint: const Color(0xFF4F46E5),
              title: 'ชุดโปรแกรมผู้ดูแล',
              subtitle: 'รหัสเข้าร่วม ใครออนไลน์ และอื่น ๆ',
              onTap: () => showAdminToolsSheet(context, host: widget.host),
            ),
          _Item(key: const ValueKey('drawer-theme'), icon: NxI.palette, tint: const Color(0xFF8B5CF6), title: 'ธีม สี และเมนู', onTap: () => _push(const ThemeSettingsScreen())),
          _Item(key: const ValueKey('drawer-settings'), icon: NxI.gear, tint: const Color(0xFF64748B), title: 'การตั้งค่าทั้งหมด', onTap: () => _route(AppRoutes.settings)),
          _Item(
            key: const ValueKey('drawer-help'),
            icon: NxI.headset,
            tint: const Color(0xFF10B981),
            title: 'ช่วยเหลือ',
            subtitle: 'ติดต่อเรา · มีอะไรใหม่',
            trailing: 'v${AppVersion.value}',
            onTap: () => showHelpSheet(context, host: widget.host),
          ),
        ]),
      ],
        ),
      ),

      // ── 5. Sign out (of this server, or all of them).
      DecoratedBox(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5)))),
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, 10, 14, pad.bottom + 12),
          child: NxLogoutButton(
            key: const ValueKey('drawer-logout'),
            subtitle: config.spaces.length > 1 ? server : null,
            onPressed: () => _closeThen(runLogout),
          ),
        ),
      ),
    ]);
  }
}

Color? _hex(Object? v) {
  final s = v?.toString().replaceAll('#', '').trim() ?? '';
  if (s.length != 6) return null;
  final n = int.tryParse(s, radix: 16);
  return n == null ? null : Color(0xFF000000 | n);
}

/// Id of the stand-in tile when the signed-in session has no Space yet.
const _kHere = '__here__';

// ───────────────────────────── Rail: one tile per server ─────────────────────────────

class _Rail extends StatelessWidget {
  const _Rail({required this.unread, required this.expired, required this.onTap, required this.onLongPress, required this.onAdd, required this.onManage});
  final Map<String, int> unread;
  final Set<String> expired;
  final ValueChanged<Space> onTap;
  final ValueChanged<Space> onLongPress;
  final VoidCallback onAdd;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    final pad = MediaQuery.paddingOf(context);
    final active = config.activeSpace;
    final spaces = config.spaces.isEmpty || active == null && config.session.isLoggedIn
        ? [...config.spaces, Space(id: _kHere, baseUrl: config.apiBaseUrl, email: config.session.email)]
        : config.spaces;
    // Same server twice (two accounts): mark each with its account's letter.
    final perUrl = <String, int>{};
    for (final sp in spaces) {
      perUrl[normalizeServerUrl(sp.baseUrl)] = (perUrl[normalizeServerUrl(sp.baseUrl)] ?? 0) + 1;
    }
    return Container(
      key: const ValueKey('drawer-rail'),
      width: 74,
      color: cs.surfaceContainerHighest.withValues(alpha: theme.brightness == Brightness.dark ? 0.45 : 0.6),
      child: Column(children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.only(top: pad.top + 14, bottom: 8),
            children: [
              for (final sp in spaces)
                _RailTile(
                  space: sp,
                  active: sp.id == _kHere || sp.id == active?.id,
                  badge: sp.id == _kHere || sp.id == active?.id ? UnreadNotifications.instance.count : (unread[sp.id] ?? 0),
                  expired: expired.contains(sp.id),
                  marker: (perUrl[normalizeServerUrl(sp.baseUrl)] ?? 0) > 1 ? (sp.email ?? '?').characters.first.toUpperCase() : null,
                  onTap: () => onTap(sp),
                  onLongPress: () => onLongPress(sp),
                ),
            ],
          ),
        ),
        _RailButton(key: const ValueKey('drawer-add-server'), icon: NxI.plus, label: 'เพิ่ม', onTap: onAdd),
        _RailButton(key: const ValueKey('drawer-manage-servers'), icon: NxI.slidersHorizontal, label: 'จัดการ', onTap: onManage),
        SizedBox(height: pad.bottom + 10),
      ]),
    );
  }
}

class _RailTile extends StatelessWidget {
  const _RailTile({required this.space, required this.active, required this.badge, required this.onTap, required this.onLongPress, this.marker, this.expired = false});
  final Space space;
  final bool active;

  /// Its sign-in ended: dimmed, with a lock, and "sign in" under it.
  final bool expired;
  final int badge;
  final String? marker;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    final title = serverTitle(config, space.baseUrl, spaceLabel: space.label);
    final color = serverColor(config, space.baseUrl, spaceColor: space.colorValue);
    return Tooltip(
      message: expired ? '$title\n${tr('ต้องเข้าสู่ระบบใหม่')}' : '$title\n${space.email ?? space.host}',
      child: InkWell(
        key: ValueKey('drawer-space-${space.id == _kHere ? 'main' : space.id}'),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 4,
              height: active ? 34 : 0,
              decoration: BoxDecoration(color: cs.onSurface, borderRadius: const BorderRadius.horizontal(right: Radius.circular(4))),
            ),
            Expanded(
              child: Column(children: [
                Stack(clipBehavior: Clip.none, children: [
                  Opacity(
                    opacity: expired ? 0.45 : 1,
                    child: ServerTile(title: title, color: color, size: 46, active: active, badge: expired ? 0 : badge, marker: marker),
                  ),
                  if (expired)
                    Positioned(
                      bottom: -3,
                      right: -3,
                      child: Container(
                        key: ValueKey('drawer-space-expired-${space.id}'),
                        width: 20,
                        height: 20,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: cs.errorContainer, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)),
                        child: Icon(NxI.lockKeyhole, size: 11, color: cs.onErrorContainer),
                      ),
                    ),
                ]),
                const SizedBox(height: 5),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    expired ? tr('เข้าสู่ระบบ') : title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10.5,
                      color: expired ? cs.error : (active ? cs.onSurface : cs.onSurfaceVariant),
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
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(21), border: Border.all(color: cs.outlineVariant)),
            child: Icon(icon, size: 19, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 3),
          Text(tr(label), style: theme.textTheme.labelSmall?.copyWith(fontSize: 10.5, color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

// ───────────────────────────── Panel parts ─────────────────────────────

/// Packages per server + business (`<base>#<bid>`), shared by the context card and
/// the business · package sheet, so the card shows the package's name and image.
final Map<String, List<Map<String, dynamic>>> _pkgCache = {};
String _pkgKey(AppConfig c, String bid) => '${c.activeSpace?.baseUrl ?? ''}#$bid';

/// The current package row ({code, name, image_url}) when it is known.
Map<String, dynamic>? _currentPackage(AppConfig c) {
  final bid = c.session.businessId ?? '';
  final code = (c.session.packageCode ?? '').toLowerCase();
  if (bid.isEmpty || code.isEmpty) return null;
  for (final p in _pkgCache[_pkgKey(c, bid)] ?? const <Map<String, dynamic>>[]) {
    if ('${p['code'] ?? ''}'.toLowerCase() == code) return p;
  }
  return null;
}

/// Package label for people: its name (e.g. "NEXTX"), not the code ("next_x").
String drawerPackageLabel(Map<String, dynamic>? pkg, String? code) {
  final name = '${pkg?['name'] ?? ''}'.trim();
  if (name.isNotEmpty && name != 'null') return name;
  return (code ?? '').toUpperCase();
}

/// "บริษัท · แพ็กเกจ ⇅" on this server: one tap opens the switch sheet. The badge is the
/// package's image (set in the CRM) when it has one, otherwise the business initials.
class _ContextCard extends StatefulWidget {
  const _ContextCard({required this.server, required this.onTap});
  final String server;
  final VoidCallback onTap;

  @override
  State<_ContextCard> createState() => _ContextCardState();
}

class _ContextCardState extends State<_ContextCard> {
  String? _loadedFor;

  void _ensurePackages(AppConfig config) {
    final bid = config.session.businessId ?? '';
    if (bid.isEmpty) return;
    final key = _pkgKey(config, bid);
    if (_loadedFor == key) return;
    _loadedFor = key;
    () async {
      try {
        final list = visiblePackages(await config.apiClient.getPackagesFor(bid));
        _pkgCache[key] = list;
        if (mounted) setState(() {});
      } catch (_) {}
    }();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    _ensurePackages(config);
    final s = config.session;
    final biz = (s.businessName ?? '').trim().isEmpty ? tr('เลือกธุรกิจ') : s.businessName!.trim();
    final pkgRow = _currentPackage(config);
    final pkg = drawerPackageLabel(pkgRow, s.packageCode);
    final image = nxPhotoUrl(pkgRow?['image_url']?.toString());
    final color = Color(spaceColorFor('${config.activeSpace?.baseUrl ?? ''}#${s.businessId ?? ''}'));
    final initials = DrawerBiz(space: null, id: '', name: biz).initials;
    final badge = Container(
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
      child: Text(initials, style: theme.textTheme.labelLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
    );
    return Material(
      color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: const ValueKey('drawer-context'),
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: Row(children: [
            if (image == null)
              badge
            else
              ClipRRect(
                key: const ValueKey('drawer-context-package-image'),
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 38,
                  height: 38,
                  child: Image(
                    image: nxAvatarImage(context, image, 38),
                    fit: BoxFit.cover,
                    // No photo / not loaded: the initials badge, as before.
                    frameBuilder: (_, child, frame, sync) => frame == null && !sync ? badge : child,
                    errorBuilder: (_, _, _) => badge,
                  ),
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(biz, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 1),
                Text(
                  [if (pkg.isNotEmpty) pkg, widget.server].join(' · '),
                  key: const ValueKey('drawer-context-subtitle'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ]),
            ),
            Icon(NxI.caretUpDown, size: 20, color: cs.onSurfaceVariant),
          ]),
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(height: 1, indent: 48, color: cs.outlineVariant.withValues(alpha: 0.5)),
          children[i],
        ],
      ]),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({super.key, required this.icon, required this.title, required this.onTap, required this.tint, this.subtitle, this.trailing});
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
    final dark = theme.brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
        child: Row(children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: tint.withValues(alpha: dark ? 0.22 : 0.13), borderRadius: BorderRadius.circular(11)),
            child: Icon(icon, size: 18, color: dark ? Color.lerp(tint, Colors.white, 0.35) : tint),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(tr(title), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
              if (subtitle != null)
                Text(tr(subtitle!), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          if (trailing != null)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(999)),
              child: Text(trailing!, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
            ),
          const SizedBox(width: 4),
          Icon(NxI.caretRight, size: 15, color: cs.outline),
        ]),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
      child: Text(
        tr(text),
        style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700, letterSpacing: 0.2),
      ),
    );
  }
}

// ───────────────────────────── Quick settings ─────────────────────────────

/// Language, light / dark, screen size and effects — the switches people
/// flip often, right in the drawer (the full set stays in "ธีม สี และเมนู").
class _QuickSettings extends StatelessWidget {
  const _QuickSettings();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    final scaleIdx = kUiScales.indexOf(config.uiScale);
    Widget row(IconData icon, String label, Widget control) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            Icon(icon, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(child: Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
            control,
          ]),
        );
    return Container(
      key: const ValueKey('drawer-quick'),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: theme.brightness == Brightness.dark ? 0.35 : 0.45),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(children: [
        row(
          NxI.languages,
          'ภาษา',
          _Segmented<String>(
            value: config.uiLocaleCode,
            keyPrefix: 'drawer-lang',
            items: const [('th', 'TH', null), ('en', 'EN', null)],
            onChanged: (c) {
              HapticFeedback.selectionClick();
              config.setUiLocaleCode(c);
            },
          ),
        ),
        row(
          NxI.sunMoon,
          'ธีม',
          _Segmented<ThemeMode>(
            value: config.themeMode,
            keyPrefix: 'drawer-theme-mode',
            items: const [(ThemeMode.system, null, NxI.deviceMobile), (ThemeMode.light, null, NxI.sun), (ThemeMode.dark, null, NxI.moon)],
            onChanged: (m) {
              HapticFeedback.selectionClick();
              config.setThemeMode(m);
            },
          ),
        ),
        const Padding(padding: EdgeInsets.symmetric(vertical: 5), child: _AccentStrip()),
        row(
          NxI.textSize,
          'ขนาดจอ',
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(999)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              _RoundIcon(
                key: const ValueKey('drawer-scale-down'),
                icon: NxI.minus,
                onTap: scaleIdx <= 0 ? null : () => config.setUiScale(kUiScales[scaleIdx - 1]),
              ),
              SizedBox(
                width: 44,
                child: Text(
                  '${(config.uiScale * 100).round()}%',
                  key: const ValueKey('drawer-scale-value'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              _RoundIcon(
                key: const ValueKey('drawer-scale-up'),
                icon: NxI.plus,
                onTap: scaleIdx < 0 || scaleIdx >= kUiScales.length - 1 ? null : () => config.setUiScale(kUiScales[scaleIdx + 1]),
              ),
            ]),
          ),
        ),
        ValueListenableBuilder<EffectsPreference>(
          valueListenable: Effects.preference,
          builder: (context, pref, _) {
            final light = pref == EffectsPreference.lite || pref == EffectsPreference.off;
            return row(
              NxI.lightning,
              'โหมดลื่น',
              SizedBox(
                height: 32,
                child: FittedBox(
                  child: Switch(
                    key: const ValueKey('drawer-effects-lite'),
                    value: light,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      Effects.setPreference(v ? EffectsPreference.lite : EffectsPreference.auto);
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ]),
    );
  }
}

/// Theme colours in one row: two colours (the chosen one first) and one
/// palette button that opens every colour and the colour wheel.
class _AccentStrip extends StatelessWidget {
  const _AccentStrip();

  Future<void> _wheel(BuildContext context, AppConfig config) async {
    final picked = await showNxColorWheelSheet(context, initial: config.accentColor, recent: config.customAccentRecent);
    if (picked != null) {
      HapticFeedback.selectionClick();
      await config.setCustomAccent(picked);
    }
  }

  void _more(BuildContext context, AppConfig config) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => ChangeNotifierProvider.value(
        value: config,
        child: Consumer<AppConfig>(
          builder: (c, cfg, _) => SingleChildScrollView(
            key: const ValueKey('drawer-accent-sheet'),
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('สีธีม'), style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              AccentPalette(
                selected: cfg.accentIsCustom ? -1 : cfg.accentIndex,
                onSelect: (i) {
                  HapticFeedback.selectionClick();
                  cfg.setAccentIndex(i);
                },
                customColor: cfg.customAccent,
                customSelected: cfg.accentIsCustom,
                onCustom: () => _wheel(c, cfg),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    const size = 26.0;
    const gap = 6.0;
    // Two colours + one palette ("ชุดสี") so the row never crowds the label: the chosen
    // colour first (or the custom one), then one more preset; the palette opens every
    // colour and the wheel.
    final sel = config.accentIsCustom ? -1 : config.accentIndex;
    final shown = sel >= 0 ? [sel, sel == 0 ? 1 : 0] : [0];
      Widget dot(int i) {
        final on = i == sel;
        final c = AppConfig.accentOptions[i];
        return Semantics(
          button: true,
          selected: on,
          label: tr(AppConfig.accentNames[i]),
          child: GestureDetector(
            key: ValueKey('drawer-accent-${AppConfig.accentKeys[i]}'),
            onTap: () {
              HapticFeedback.selectionClick();
              config.setAccentIndex(i);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: size,
              height: size,
              padding: EdgeInsets.all(on ? 2.5 : 0),
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? c : Colors.transparent, width: 2)),
              child: DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, color: c),
                child: on ? Icon(NxI.check, size: 12, color: nxOnColor(c)) : null,
              ),
            ),
          ),
        );
      }

      return Row(key: const ValueKey('drawer-accent-row'), children: [
        Icon(NxI.palette, size: 18, color: cs.onSurfaceVariant),
        const SizedBox(width: 10),
        Expanded(
          child: Text(tr('สีธีม'), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        ),
        if (sel < 0) ...[
          NxWheelSwatch(
            size: size,
            color: config.customAccent,
            selected: true,
            onTap: () => _wheel(context, config),
          ),
          const SizedBox(width: gap),
        ],
        for (final i in shown) ...[dot(i), const SizedBox(width: gap)],
        Tooltip(
          message: tr('ชุดสีทั้งหมด'),
          child: InkResponse(
            key: const ValueKey('drawer-accent-more'),
            radius: 20,
            onTap: () => _more(context, config),
            child: Container(
              width: size,
              height: size,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: SweepGradient(colors: [Color(0xFFEF4444), Color(0xFFF59E0B), Color(0xFF22C55E), Color(0xFF0EA5E9), Color(0xFF8B5CF6), Color(0xFFEC4899), Color(0xFFEF4444)]),
              ),
              padding: const EdgeInsets.all(3),
              child: Container(
                decoration: BoxDecoration(shape: BoxShape.circle, color: cs.surface),
                child: Icon(NxI.palette, size: 13, color: cs.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ]);
  }
}

/// Pill segments: each item is (value, text, icon) — text or icon.
class _Segmented<T> extends StatelessWidget {
  const _Segmented({required this.value, required this.items, required this.onChanged, required this.keyPrefix});
  final T value;
  final List<(T, String?, IconData?)> items;
  final ValueChanged<T> onChanged;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (v, text, icon) in items)
          Semantics(
            selected: v == value,
            button: true,
            child: InkWell(
              key: ValueKey('$keyPrefix-${v is Enum ? v.name : v}'),
              borderRadius: BorderRadius.circular(999),
              onTap: v == value ? null : () => onChanged(v),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                height: 30,
                constraints: const BoxConstraints(minWidth: 36),
                padding: const EdgeInsets.symmetric(horizontal: 9),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: v == value ? cs.primary : Colors.transparent, borderRadius: BorderRadius.circular(999)),
                child: text != null
                    ? Text(text, style: theme.textTheme.labelLarge?.copyWith(color: v == value ? cs.onPrimary : cs.onSurfaceVariant, fontWeight: FontWeight.w700))
                    : Icon(icon, size: 16, color: v == value ? cs.onPrimary : cs.onSurfaceVariant),
              ),
            ),
          ),
      ]),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({super.key, required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      child: SizedBox(width: 30, height: 30, child: Icon(icon, size: 16, color: onTap == null ? cs.outline : cs.onSurface)),
    );
  }
}

// ───────────────────────────── Business · package sheet ─────────────────────────────

/// Business and package of the current server. Pops with a [DrawerBiz] to
/// enter, a package map to switch to, or [kAddAccount] (another server).
Future<Object?> showWorkspaceSheet(BuildContext context, {required BuildContext host}) =>
    showAppBottomSheet<Object>(context: context, title: tr('ธุรกิจและแพ็กเกจ'), child: _WorkspaceBody(host: host));

class _WorkspaceBody extends StatefulWidget {
  const _WorkspaceBody({required this.host});
  final BuildContext host;

  @override
  State<_WorkspaceBody> createState() => _WorkspaceBodyState();
}

class _WorkspaceBodyState extends State<_WorkspaceBody> {
  List<DrawerBiz> _biz = const [];
  List<Map<String, dynamic>>? _packages;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  DrawerAccount _account(AppConfig c) => DrawerAccount(space: c.activeSpace, active: true, businesses: _biz);

  Future<void> _load() async {
    final config = context.read<AppConfig>();
    final key = config.activeSpace?.id ?? 'main';
    final cached = _bizCache[key];
    if (cached != null) {
      _biz = await applyBizOrder(config.activeSpace, [for (final b in cached) DrawerBiz.from(config.activeSpace, b)]);
      if (mounted) setState(() {});
    } else {
      _biz = _fallbackBiz(config, _account(config));
    }
    final bid = config.session.businessId;
    await Future.wait([
      () async {
        try {
          final list = visibleBusinesses(await config.apiClient.getBusinesses());
          _bizCache[key] = list;
          _biz = await applyBizOrder(config.activeSpace, [for (final b in list) DrawerBiz.from(config.activeSpace, b)]);
        } catch (_) {}
      }(),
      if (bid != null && bid.isNotEmpty)
        () async {
          try {
            _packages = visiblePackages(await config.apiClient.getPackagesFor(bid));
            _pkgCache[_pkgKey(config, bid)] = _packages!;
          } catch (_) {}
        }(),
    ]);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _add() async {
    final r = await showAddBusinessSheet(context);
    if (!mounted || r == null) return;
    Navigator.pop(context, r);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    final s = config.session;
    final pkgs = _packages ?? const <Map<String, dynamic>>[];
    final server = serverTitle(config, config.apiBaseUrl, spaceLabel: config.activeSpace?.label);
    return Column(key: const ValueKey('workspace-sheet'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (pkgs.length > 1) ...[
        Text(tr('แพ็กเกจ'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final p in pkgs) _PackagePill(p: p, selected: p['code']?.toString() == s.packageCode, onTap: () => Navigator.pop(context, p)),
        ]),
        const SizedBox(height: 18),
      ],
      Row(children: [
        Expanded(
          child: Text('${tr('ธุรกิจบน')} $server', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
        ),
        if (_loading) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
      ]),
      const SizedBox(height: 4),
      for (final b in _biz)
        Builder(builder: (_) {
          final current = b.id == s.businessId;
          final tags = [if (b.isOwner) 'เจ้าของ' else if (b.role == 'admin') 'ผู้ดูแล', if (b.isDefault) 'หลัก'];
          return ListTile(
            key: ValueKey('drawer-biz-${b.space?.id ?? 'main'}-${b.id}'),
            contentPadding: const EdgeInsets.only(left: 2),
            leading: Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: b.color(cs.primary), borderRadius: BorderRadius.circular(12)),
              child: Text(b.initials, style: theme.textTheme.labelLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
            ),
            title: Text(b.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: current ? FontWeight.w800 : FontWeight.w600)),
            subtitle: tags.isEmpty ? null : Text(tags.map(tr).join(' · ')),
            onTap: () => current ? Navigator.pop(context) : Navigator.pop(context, b),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (current) Icon(NxI.checkCircle, color: cs.primary, size: 20),
              IconButton(
                key: ValueKey('workspace-more-${b.id}'),
                tooltip: tr('ตัวเลือก'),
                icon: const Icon(NxI.dotsThree),
                onPressed: () async {
                  final changed = await showBusinessActions(context, host: widget.host, account: _account(config), biz: b);
                  if (changed == true && mounted) await _load();
                },
              ),
            ]),
          );
        }),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const ValueKey('drawer-add-biz'),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
        onPressed: _add,
        icon: const Icon(NxI.plus, size: 18),
        label: Text(tr('สร้างหรือเข้าร่วมธุรกิจ')),
      ),
    ]);
  }
}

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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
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

/// An email that wraps after `@` (zero-width space) instead of
/// being cut: `krilerd.o@aisystem.co.th` → `krilerd.o@` / `aisystem.co.th`.
String breakableEmail(String email) => email.replaceAll('@', '@\u200B');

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
    final noStatus = presence == null || presence!.isEmpty;
    return Container(
      key: const ValueKey('drawer-profile-card'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.alphaBlend(cs.primary.withValues(alpha: 0.14), cs.surfaceContainerHighest), cs.surfaceContainerHighest.withValues(alpha: 0.6)],
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: onOpen,
          child: Stack(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 18, 14, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
                // Photo in a thin ring of the status colour, dot at the edge.
                Stack(clipBehavior: Clip.none, children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: st.color.withValues(alpha: 0.55), width: 2)),
                    child: CircleAvatar(
                      radius: 36,
                      backgroundColor: cs.primaryContainer,
                      backgroundImage: image,
                      onBackgroundImageError: image == null ? null : (_, _) {},
                      child: image == null
                          ? Text(name.characters.take(1).toString().toUpperCase(), style: theme.textTheme.headlineSmall?.copyWith(color: cs.onPrimaryContainer, fontWeight: FontWeight.w800))
                          : null,
                    ),
                  ),
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Container(
                      key: const ValueKey('drawer-presence-dot'),
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(color: st.color, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 3)),
                    ),
                  ),
                ]),
                const SizedBox(height: 10),
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
                if ((s.email ?? '').isNotEmpty && s.email != name) ...[
                  const SizedBox(height: 2),
                  Text(
                    breakableEmail(s.email!),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
                if (role != null) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
                    child: Text(tr(role), style: theme.textTheme.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
                  ),
                ],
                const SizedBox(height: 12),
                // Status: a full-width pill, tap to change.
                Material(
                  color: cs.surface.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    key: const ValueKey('drawer-status'),
                    borderRadius: BorderRadius.circular(999),
                    onTap: onStatus,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 11, 14, 11),
                      child: Row(children: [
                        Container(width: 10, height: 10, decoration: BoxDecoration(color: st.color, shape: BoxShape.circle)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            noStatus ? tr('บอกทีมว่าตอนนี้เป็นอย่างไร…') : [tr(st.label), if (msg.isNotEmpty) msg].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(color: noStatus ? cs.onSurfaceVariant : cs.onSurface),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(NxI.pencilSimple, size: 16, color: cs.onSurfaceVariant),
                      ]),
                    ),
                  ),
                ),
              ]),
            ),
            // QR: small, in the corner, out of the text's way.
            Positioned(
              top: 8,
              right: 8,
              child: SizedBox(
                width: 36,
                height: 36,
                child: IconButton(
                  key: const ValueKey('drawer-qr'),
                  tooltip: tr('QR ของฉัน'),
                  padding: EdgeInsets.zero,
                  style: IconButton.styleFrom(backgroundColor: cs.surface.withValues(alpha: 0.7)),
                  icon: Icon(NxI.qrCode, size: 18, color: cs.onSurfaceVariant),
                  onPressed: onQr,
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

