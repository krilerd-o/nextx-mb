import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../widgets/profile_drawer/server_sheets.dart' show showServerOfferSheet;
import '../widgets/ai_consent_gate.dart';

import '../core/nx_network.dart';
import '../core/app_config.dart';
import '../core/nx_breakpoint.dart';
import '../core/nav_dock.dart';
import '../core/nx_motion.dart';
import '../services/offline_queue.dart';
import '../services/realtime_service.dart';
import '../services/unread_service.dart';
import '../widgets/nx_announcement_popup.dart';
import '../widgets/nx_scroll_scaffold.dart';
import '../widgets/nx_back_handler.dart';
import '../widgets/nx_icons.dart';
import '../widgets/nx_invite_prompt.dart';
import '../widgets/nx_tab_nav.dart';
import '../widgets/nx_shell_bar_override.dart';
import '../core/shell_tabs.dart';
import '../core/nx_page_route.dart';
import '../core/nx_transitions.dart';
import '../widgets/nx_hidden_tab.dart';
import 'ai/assistant/ai_assistant_screen.dart';
import 'auth/qr_login_scan_screen.dart';
import 'approvals/approvals_screen.dart';
import 'calendar/calendar_home_screen.dart';
import 'camp/camp_shell.dart';
import 'chat/chat_home_screen.dart';
import 'omni/omni_inbox_screen.dart';
import 'commerce/commerce_home_screen.dart';
import 'crm/crm_home_screen.dart';
import 'crm/entity_list_screen.dart';
import 'menu_item_tab_screen.dart';
import 'dashboard/mobile_dashboard_screen.dart';
import 'files/files_home_screen.dart';
import 'hr/hr_home_screen.dart';
import 'jobs/my_jobs_screen.dart';
import 'mail/mail_home_screen.dart';
import 'module/module_hub_screen.dart';
import 'notifications/notification_center_screen.dart';
import 'search/global_search_screen.dart';
import 'workspace/workspace_home_screen.dart';
import '../core/i18n.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

/// Screen for a bottom-bar tab id (see `shellTabCatalog`).
Widget shellTabScreen(String id) {
  switch (id) {
    case 'dashboard':
      return const MobileDashboardScreen();
    case 'leads':
      return const EntityListScreen(module: 'lead', title: 'ผู้มุ่งหวัง');
    case 'quotation':
      return const EntityListScreen(module: 'quotation', title: 'ใบเสนอราคา');
    case 'crm':
      return const CrmHomeScreen();
    case 'cases':
      return const EntityListScreen(module: 'case', title: 'เคส');
    case 'calendar':
      return const CalendarHomeScreen();
    case 'chat':
      return const ChatHomeScreen();
    case 'camp':
      return const CampShellScreen();
    case 'omni':
      return const OmniInboxScreen();
    case 'mail':
      return const MailHomeScreen();
    case 'workspace':
      return const WorkspaceHomeScreen();
    case 'approvals':
      return const ApprovalsScreen();
    case 'hr':
      return const HrHomeScreen();
    case 'jobs':
      return const MyJobsScreen();
    case 'commerce':
      return const CommerceHomeScreen();
    case 'files':
      return const FilesHomeScreen();
    case 'ai':
      return const AiConsentGate(child: AiAssistantScreen());
    case 'search':
      return const GlobalSearchScreen();
    case 'notifications':
      return const NotificationCenterScreen();
    default:
      final def = id.startsWith(kMenuItemTabPrefix) ? shellTabById(id) : null;
      if (def != null) return MenuItemTabScreen(def: def);
      return const ModuleHubScreen();
  }
}

/// Tabs that draw their own header (no NxScrollScaffold).
const _hubTabs = {kMenuTabId};

class _AppShellState extends State<AppShell> {
  String _current = '';

  /// Announcement popups: waiting ones on open, new ones as they arrive.
  StreamSubscription<RealtimeEvent>? _annSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAnnouncements());
    _annSub = RealtimeService.instance.on('notification').listen((e) {
      if (announcementWantsPopup(e.data)) _checkAnnouncements();
    });
  }

  Future<void> _checkAnnouncements() async {
    if (!mounted) return;
    final config = context.read<AppConfig>();
    if (!config.isLoggedIn) return;
    await AnnouncementPopups.instance.check(context, config.apiClient);
  }

  @override
  void dispose() {
    _annSub?.cancel();
    _prewarmTimer?.cancel();
    super.dispose();
  }

  /// Tabs opened at least once — others stay unbuilt so launch only loads
  /// the visible tab instead of every tab's API at once.
  final Set<String> _built = {};
  bool _prewarmStarted = false;

  Timer? _prewarmTimer;
  DateTime _lastScroll = DateTime(0);

  /// The shell itself is on screen (no page or sheet over it).
  bool _onTop = true;

  /// Nothing is moving and nobody is typing: a long frame now goes unseen.
  bool get _idle =>
      _onTop &&
      !NxTransitions.busy &&
      View.of(context).viewInsets.bottom == 0 &&
      DateTime.now().difference(_lastScroll) > const Duration(milliseconds: 300);

  bool _onScroll(ScrollNotification n) {
    if (n is ScrollUpdateNotification) _lastScroll = DateTime.now();
    return false;
  }

  /// After the first tab is on screen, build the other tabs one at a time while the app is
  /// idle, so the first tap on them doesn't build + fetch in the same frame — and so that
  /// building them doesn't land in the middle of a scroll or a page opening.
  void _prewarm() {
    if (_prewarmStarted) return;
    _prewarmStarted = true;
    _prewarmTimer = Timer(const Duration(milliseconds: 1500), _prewarmNext);
  }

  void _prewarmNext() {
    if (!mounted) return;
    final next = _ids.where((id) => !_built.contains(id)).firstOrNull;
    if (next == null) return;
    final idle = _idle;
    if (idle) setState(() => _built.add(next));
    _prewarmTimer = Timer(Duration(milliseconds: idle ? 400 : 300), _prewarmNext);
  }

  List<String> _ids = const [];

  @override
  Widget build(BuildContext context) {
    final bp = NxBreakpoint.of(context);
    // Only the tab list and invite matter here; a full watch rebuilt every
    // open tab on each AppConfig notify (session refresh, unread, queue…).
    context.select((AppConfig c) => (c.shellTabs.join(','), c.pendingInvite, c.hasPendingQr, c.navDock, c.hasServerOffer));
    final config = context.read<AppConfig>();
    if (config.pendingInvite != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        // Joined → go pick the new business.
        if (await maybePromptInviteJoin(context)) await config.clearBusiness();
      });
    }
    if (config.hasPendingQr) {
      // QR from the web opened with the phone camera while signed in → add that Space.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final qr = mounted ? config.takePendingQr() : null;
        if (qr != null) nxPush<bool>(context, QrLoginScanScreen(initial: qr));
      });
    }
    if (config.hasServerOffer) {
      // Signed in on a new phone: the account's other servers, to add here too.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final offer = mounted ? config.takeServerOffer() : null;
        if (offer != null) showServerOfferSheet(context, offer);
      });
    }
    final ids = [...config.shellTabs, kMenuTabId];
    if (!ids.contains(_current)) {
      // Reopen the tab used last time if it's still allowed.
      final last = config.lastTab;
      _current = last != null && ids.contains(last) ? last : ids.first;
    }
    final selected = ids.indexOf(_current);
    if (NxShellTabScope.current.value != _current) {
      final cur = _current;
      WidgetsBinding.instance.addPostFrameCallback((_) => NxShellTabScope.current.value = cur);
    }
    _built
      ..removeWhere((id) => !ids.contains(id))
      ..add(_current);
    _ids = ids;
    _prewarm();
    final notifIndex = ids.indexOf('notifications');
    final omniIndex = ids.indexOf('omni');
    final chatIndex = ids.indexOf('chat');
    final campIndex = ids.indexOf('camp');
    final destinations = [
      for (final id in ids)
        if (id == kMenuTabId)
          const NxTabDestination(icon: NxI.dotsThreeCircle, selectedIcon: NxI.dotsThreeCircleFill, label: 'เมนู')
        else
          NxTabDestination(icon: shellTabById(id)!.icon, selectedIcon: shellTabById(id)!.selectedIcon, label: shellTabById(id)!.label),
    ];
    // The dock moves only while this page is on screen, so coming back from
    // settings shows the menu gliding to its new place.
    final routeVisible = ModalRoute.of(context)?.isCurrent ?? true;
    _onTop = routeVisible;
    if (routeVisible || _shownDock == null) _shownDock = config.navDock;
    final dock = _shownDock!;
    final nav = ListenableBuilder(
      listenable: Listenable.merge([UnreadNotifications.instance, OmniUnread.instance, ChatUnread.instance]),
      builder: (context, _) {
        final unread = UnreadNotifications.instance.count;
        final omniUnread = OmniUnread.instance.count;
        final chatUnread = ChatUnread.instance.count;
        return NxTabNav(
          destinations: destinations,
          selectedIndex: selected,
          onSelect: (i) {
            // A new tab starts with its tools and the bar showing.
            NxChromeBus.reset();
            // Choosing a tab that has its own bar (Camp) brings that bar back.
            NxShellBarOverride.instance.showTabBar(ids[i]);
            setState(() => _current = ids[i]);
            config.setLastTab(ids[i]);
          },
          rail: bp.useRail && dock.vertical,
          docked: bp.useRail,
          badges: {
            if (notifIndex >= 0 && unread > 0) notifIndex: unread,
            if (omniIndex >= 0 && omniUnread > 0) omniIndex: omniUnread,
            if (chatIndex >= 0 && chatUnread > 0) chatIndex: chatUnread,
            if (campIndex >= 0 && chatUnread > 0) campIndex: chatUnread,
          },
        );
      },
    );

    final stack = Column(
      children: [
        const _PendingSyncBanner(),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: IndexedStack(
            index: selected,
            children: [
              for (final id in ids)
                KeyedSubtree(
                  key: ValueKey('tab-$id'),
                  child: NxHiddenTab(
                    hidden: id != _current,
                    child: NxShellTabScope(tabId: id, child: _built.contains(id) ? shellTabScreen(id) : const SizedBox.shrink()),
                  ),
                ),
            ],
          ),
          ),
        ),
      ],
    );

    final Widget page;
    if (bp.useRail) {
      page = Scaffold(body: _DockedShell(dock: dock, nav: nav, body: stack));
    }
    // Every tab scrolls under the floating glass bar; content dissolves into a
    // progressive blur toward the bottom edge (pages pad via MediaQuery).
    else {
      page = Scaffold(
        extendBody: true,
        body: Stack(
          children: [
            stack,
            // Tabs built on NxScrollScaffold blur under their own FAB; the hub
            // tabs (own header, no FAB) get the band from here.
            if (_hubTabs.contains(_current))
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                // Ends at about the middle of the floating tab bar (bar ≈ 76 + 10 margin).
                height: 48 + MediaQuery.viewPaddingOf(context).bottom,
                child: const NxEdgeBlur(fromTop: false, solidFraction: 0.5),
              ),
          ],
        ),
        // Slides away while reading down a page (or while dragging a card, so
        // the drop dock has the bottom edge); a small scroll back brings it in.
        // Its layout height stays, so pages don't jump.
        bottomNavigationBar: ListenableBuilder(
          listenable: Listenable.merge([NxChromeBus.hidden, NxChromeBus.dragging]),
          // A tab with its own bar (Camp) shows it in place of the app bar.
          child: ListenableBuilder(
            listenable: NxShellBarOverride.instance,
            builder: (context, _) {
              final own = NxShellBarOverride.instance.barFor(_current);
              return AnimatedSwitcher(
                duration: NxMotion.duration(context, 320),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(position: Tween(begin: const Offset(0, 0.35), end: Offset.zero).animate(a), child: child),
                ),
                child: own == null
                    ? KeyedSubtree(key: const ValueKey('shell-app-bar'), child: nav)
                    : KeyedSubtree(key: ValueKey('shell-own-bar-$_current'), child: Builder(builder: own)),
              );
            },
          ),
          builder: (context, child) {
            final away = NxChromeBus.hidden.value || NxChromeBus.dragging.value;
            return IgnorePointer(
              ignoring: away,
              child: AnimatedSlide(
                offset: away ? const Offset(0, 1.5) : Offset.zero,
                duration: const Duration(milliseconds: 280),
                curve: away ? Curves.easeInCubic : Curves.easeOutCubic,
                child: AnimatedOpacity(opacity: away ? 0 : 1, duration: const Duration(milliseconds: 220), child: child),
              ),
            );
          },
        ),
      );
    }
    // System back on the shell: close what the tab has open (search, a
    // selected row, a sub-folder) → back to the first tab → press twice to exit.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack(ids);
      },
      child: page,
    );
  }

  DateTime? _lastBack;
  NxNavDock? _shownDock;

  void _onBack(List<String> ids) {
    if (NxShellBack.instance.handle(_current)) return;
    if (_current != ids.first) {
      NxChromeBus.reset();
      setState(() => _current = ids.first);
      context.read<AppConfig>().setLastTab(ids.first);
      return;
    }
    final now = DateTime.now();
    if (_lastBack != null && now.difference(_lastBack!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBack = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(key: const ValueKey('shell-exit-hint'), content: Text(tr('กดย้อนกลับอีกครั้งเพื่อออกจากแอป')), duration: const Duration(seconds: 2)),
      );
  }
}

/// Tablet layout: the menu card sits at [dock] (left/right rail or a
/// top/bottom bar) and glides there with the content making room alongside.
class _DockedShell extends StatelessWidget {
  const _DockedShell({required this.dock, required this.nav, required this.body});
  final NxNavDock dock;
  final Widget nav;
  final Widget body;

  /// Edge margin + card + gap to the content.
  static const double extent = 10 + NxTabNav.railWidth + 8;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final d = NxMotion.duration(context, 520);
    const curve = Curves.easeInOutCubic;
    final insets = EdgeInsets.only(
      left: dock == NxNavDock.left ? extent + pad.left : 0,
      right: dock == NxNavDock.right ? extent + pad.right : 0,
      top: dock.isTop ? extent + pad.top : 0,
      bottom: dock.isBottom ? extent + pad.bottom : 0,
    );
    return Stack(
      children: [
        Positioned.fill(
          child: AnimatedPadding(
            key: const ValueKey('shell-dock-body'),
            padding: insets,
            duration: d,
            curve: curve,
            child: MediaQuery.removePadding(
              context: context,
              removeLeft: dock == NxNavDock.left,
              removeRight: dock == NxNavDock.right,
              removeTop: dock.isTop,
              removeBottom: dock.isBottom,
              child: body,
            ),
          ),
        ),
        Positioned.fill(
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: AnimatedAlign(
                key: const ValueKey('shell-dock-nav'),
                alignment: dock.alignment,
                duration: d,
                curve: curve,
                child: AnimatedSwitcher(
                  duration: NxMotion.duration(context, 320),
                  switchInCurve: Curves.easeOutBack,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, a) => FadeTransition(
                    opacity: a,
                    child: ScaleTransition(scale: Tween(begin: 0.8, end: 1.0).animate(a), child: child),
                  ),
                  // Rail ↔ bar swaps shape while it moves.
                  child: KeyedSubtree(key: ValueKey('dock-${dock.vertical}'), child: nav),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shown while offline check-ins are waiting to be sent.
class _PendingSyncBanner extends StatelessWidget {
  const _PendingSyncBanner();

  @override
  Widget build(BuildContext context) {
    final failed = context.select((AppConfig c) => c.failedFieldActions);
    return ValueListenableBuilder<int>(
      valueListenable: OfflineQueue.pending,
      builder: (context, n, _) {
        final cs = Theme.of(context).colorScheme;
        if (failed.isNotEmpty) {
          return Material(
            key: const ValueKey('shell-field-failed'),
            color: cs.errorContainer,
            child: SafeArea(
              bottom: false,
              child: ListTile(
                dense: true,
                leading: Icon(NxI.warningCircle, color: cs.onErrorContainer),
                title: Text(tr('เช็กอิน/เช็กเอาต์ส่งไม่สำเร็จ ${failed.length} รายการ'), style: TextStyle(color: cs.onErrorContainer, fontWeight: FontWeight.w600)),
                trailing: TextButton(key: const ValueKey('shell-field-failed-open'), onPressed: () => showFailedFieldActions(context), child: Text(tr('ดูรายการ'))),
              ),
            ),
          );
        }
        return ValueListenableBuilder<bool>(
          valueListenable: NxNetwork.instance.online,
          builder: (context, online, _) {
            if (!online) return _OfflineStrip(pending: n);
            if (n <= 0) return const SizedBox.shrink();
            return _pendingBanner(context, cs, n);
          },
        );
      },
    );
  }

  Widget _pendingBanner(BuildContext context, ColorScheme cs, int n) => Material(
          color: cs.tertiaryContainer,
          child: SafeArea(
            bottom: false,
            child: ListTile(
              dense: true,
              leading: Icon(NxI.cloud, color: cs.onTertiaryContainer),
              title: Text(tr('มี $n รายการรอส่ง (บันทึกตอนออฟไลน์)'), style: TextStyle(color: cs.onTertiaryContainer)),
              trailing: TextButton(onPressed: () => context.read<AppConfig>().flushOfflineQueue(), child: Text(tr('ส่งตอนนี้'))),
            ),
          ),
        );
}

/// App-wide "no network" strip: one slim line under the status bar, so a list
/// that doesn't refresh is explained. Saved work is sent when the network is back.
class _OfflineStrip extends StatelessWidget {
  const _OfflineStrip({required this.pending});
  final int pending;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = cs.onInverseSurface;
    return Material(
      key: const ValueKey('shell-offline'),
      color: cs.inverseSurface,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(children: [
            Icon(NxI.wifiOff, size: 16, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                pending > 0 ? tr('ออฟไลน์ — มี $pending รายการรอส่งเมื่อกลับมาออนไลน์') : tr('ออฟไลน์ — ข้อมูลที่เห็นอาจไม่ใช่ล่าสุด'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: fg, fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}


/// Check-ins / check-outs the server refused: why, and retry or dismiss each.
Future<void> showFailedFieldActions(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => Consumer<AppConfig>(
        builder: (ctx, config, _) {
          final theme = Theme.of(ctx);
          final cs = theme.colorScheme;
          final items = config.failedFieldActions;
          if (items.isEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (ctx.mounted) Navigator.of(ctx).maybePop();
            });
          }
          return SafeArea(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
              Text(tr('ส่งไม่สำเร็จ'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(tr('บันทึกไว้ตอนออฟไลน์ แต่เซิร์ฟเวอร์ไม่รับ — ลองส่งอีกครั้ง หรือเช็กอินใหม่ที่หน้านัดหมาย'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 12),
              for (final f in items)
                Card(
                  key: ValueKey('shell-field-failed-${f['id']}'),
                  elevation: 0,
                  color: cs.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 6),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        '${tr(f['type'] == 'checkout' ? 'เช็กเอาต์' : 'เช็กอิน')} · ${_failedWhen(f['client_time'] ?? f['queued_at'])}',
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(tr('${f['error'] ?? ''}'), style: theme.textTheme.bodySmall?.copyWith(color: cs.error)),
                      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                        TextButton(onPressed: () => config.dismissFailedFieldAction(f), child: Text(tr('ลบออก'))),
                        FilledButton.tonal(onPressed: () => config.retryFailedFieldAction(f), child: Text(tr('ส่งอีกครั้ง'))),
                      ]),
                    ]),
                  ),
                ),
            ]),
          );
        },
      ),
    );

String _failedWhen(Object? iso) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (d == null) return '';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.day}/${d.month} ${two(d.hour)}:${two(d.minute)}';
}
