import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';

import '../../core/nx_breakpoint.dart';
import '../../core/nx_page_route.dart';
import '../../services/realtime_service.dart';
import '../../services/unread_service.dart';
import '../../widgets/nx_back_handler.dart';
import '../../widgets/nx_chrome.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_shell_bar_override.dart';
import '../../widgets/nx_sliding_segmented.dart';
import '../../widgets/nx_split_view.dart';
import '../../widgets/nx_tab_nav.dart';
import '../chat/chat_home_screen.dart' show isChatListEvent;
import '../chat/chat_search_screen.dart';
import 'camp_activity_tab.dart';
import 'camp_channel.dart';
import 'camp_dms.dart';
import 'camp_files_screen.dart';
import 'camp_home_screen.dart';
import 'camp_hub.dart';
import 'camp_recent_rooms.dart';
import 'camp_presence_scope.dart';
import 'camp_sheets.dart';
export 'camp_presence_scope.dart' show CampAwayBanner, CampPresenceScope;

/// The Camp sub-tabs on the floating bar.
enum CampTab { home, dms, activity, search }

const campTabLabels = {CampTab.home: 'หน้าหลัก', CampTab.dms: 'ข้อความ', CampTab.activity: 'กิจกรรม', CampTab.search: 'ค้นหา'};

/// แคมป์ in the app shell, Slack-style: its own floating bar (แอป ·
/// หน้าหลัก · ข้อความ · กิจกรรม · ค้นหา) takes the place of the app's tab
/// bar while Camp is open on a phone; "แอป" brings the app bar back. On a
/// tablet the app bar stays and the sub-tabs sit at the top.
class CampShellScreen extends StatefulWidget {
  const CampShellScreen({super.key, this.tabId = 'camp'});

  /// Shell tab id the bar registers under.
  final String tabId;

  @override
  State<CampShellScreen> createState() => _CampShellScreenState();
}

class _CampShellScreenState extends State<CampShellScreen> {
  final _hub = CampHub();
  final _tab = ValueNotifier(CampTab.home);
  final _built = <CampTab>{CampTab.home};
  final _searchFocus = ValueNotifier(0);
  late final WidgetBuilder _barBuilder = _bar;
  // Keeps the tabs (and their scroll / loaded lists) when the layout flips
  // between one pane and two (rotate, unfold, split-screen resize).
  final _pagesKey = GlobalKey(debugLabel: 'camp-pages');
  StreamSubscription<RealtimeEvent>? _sub;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    NxShellBarOverride.instance.register(widget.tabId, _barBuilder);
    // Activity badge from the server (same count as the web sidebar) until the tab loads its own list.
    _sub = RealtimeService.instance.events.where((e) => e.type == 'activity_changed' || isChatListEvent(e)).listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 1500), _loadBadges);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadBadges());
  }

  Future<void> _loadBadges() async {
    if (!mounted || _built.contains(CampTab.activity)) return;
    try {
      final b = await context.read<AppConfig>().apiClient.getChatBadges();
      if (mounted) _hub.setActivityUnread(int.tryParse('${b['activity_unread'] ?? 0}') ?? 0);
    } catch (_) {}
  }

  void _openFiles() => nxPush<void>(
    context,
    CampFilesScreen(
      rooms: _hub.rooms,
      onOpenMessage: (f) {
        final room = _hub.roomById('${f['room_id']}') ?? {'id': f['room_id']};
        _hub.open?.call(room, focus: f['message_id']?.toString());
      },
    ),
  );

  Future<List<Map<String, dynamic>>> _recentRooms() async {
    final recent = await CampRecentRooms.instance.load(context.read<AppConfig>().businessScope);
    return CampRecentRooms.order(_hub.rooms, recent, limit: 8);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _debounce?.cancel();
    NxShellBarOverride.instance.unregister(widget.tabId, _barBuilder);
    _tab.dispose();
    _searchFocus.dispose();
    _hub.dispose();
    super.dispose();
  }

  void _select(CampTab t) {
    NxChromeBus.reset();
    if (t == _tab.value) {
      // Tapping the open tab again: search gets the keyboard, others refresh.
      if (t == CampTab.search) _searchFocus.value++;
      if (t == CampTab.home) _hub.reload?.call();
      return;
    }
    setState(() {
      _built.add(t);
      _tab.value = t;
    });
    if (t == CampTab.search) _searchFocus.value++;
  }

  void _onBar(int i) {
    if (i == 0) {
      NxShellBarOverride.instance.showAppBar(widget.tabId);
      return;
    }
    _select(CampTab.values[i - 1]);
  }

  /// Long-press on the bar: quick actions.
  void _onLong(int i) {
    switch (i) {
      case 1:
        showCampStatusSheet(context);
      case 2:
        _hub.newDm?.call();
      case 4:
        _openFiles();
      default:
        break;
    }
  }

  Widget _bar(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_hub, _tab, UnreadNotifications.instance, OmniUnread.instance]),
      builder: (context, _) {
        final other = UnreadNotifications.instance.count + OmniUnread.instance.count;
        return NxTabNav(
          key: const ValueKey('camp-bar'),
          destinations: const [
            NxTabDestination(key: ValueKey('camp-bar-apps'), icon: NxI.squaresFour, selectedIcon: NxI.squaresFourFill, label: 'แอป'),
            NxTabDestination(key: ValueKey('camp-bar-home'), icon: NxI.house, selectedIcon: NxI.houseFill, label: 'หน้าหลัก'),
            NxTabDestination(key: ValueKey('camp-bar-dms'), icon: NxI.chatsCircle, selectedIcon: NxI.chatsCircle, label: 'ข้อความ'),
            NxTabDestination(key: ValueKey('camp-bar-activity'), icon: NxI.bell, selectedIcon: NxI.bellFill, label: 'กิจกรรม'),
            NxTabDestination(key: ValueKey('camp-bar-search'), icon: NxI.magnifyingGlass, selectedIcon: NxI.magnifyingGlassFill, label: 'ค้นหา'),
          ],
          selectedIndex: _tab.value.index + 1,
          onSelect: _onBar,
          onLongPress: _onLong,
          badges: {
            if (_hub.dmUnread > 0) 2: _hub.dmUnread,
            if (_hub.activityUnread > 0) 3: _hub.activityUnread,
          },
          dots: {if (other > 0) 0, if (_hub.channelUnread) 1},
        );
      },
    );
  }

  Widget _page(CampTab t) {
    if (!_built.contains(t)) return const SizedBox.shrink();
    return switch (t) {
      CampTab.home => CampHomeScreen(hub: _hub),
      CampTab.dms => CampDmsScreen(hub: _hub),
      CampTab.activity => CampActivityTab(hub: _hub),
      CampTab.search => ListenableBuilder(
        listenable: _hub,
        builder: (context, _) => ChatSearchScreen(
          title: 'ค้นหา',
          rooms: _hub.rooms,
          campLanding: true,
          autofocus: false,
          focusRequests: _searchFocus,
          loadRecentRooms: _recentRooms,
          onOpenFiles: _openFiles,
          onOpenRoom: (_, room, focus) => _hub.open?.call(room, focus: focus),
        ),
      ),
    };
  }

  /// Two panes → one (rotate / fold / window narrower) with a room open on
  /// the right: the room carries on as a full page.
  void _carryOverToPage() {
    final room = _hub.selected;
    if (room == null) return;
    final focus = _hub.selectedFocus;
    _hub.clearSelection();
    nxPush<void>(context, CampChannelScreen(room: room, focusMessageId: focus), root: true);
  }

  Widget _segmented() => NxSlidingSegmented<CampTab>(
    key: const ValueKey('camp-tabs-segmented'),
    value: _tab.value,
    // Tablet list pane is ~330px: four Thai labels get cut, so go icon-only.
    iconOnlyBelow: NxBreakpoint.of(context).twoPane ? 96 : 0,
    options: [
      (CampTab.home, campTabLabels[CampTab.home]!, NxI.house),
      (CampTab.dms, campTabLabels[CampTab.dms]!, NxI.chatsCircle),
      (CampTab.activity, campTabLabels[CampTab.activity]!, NxI.bell),
      (CampTab.search, campTabLabels[CampTab.search]!, NxI.magnifyingGlass),
    ],
    onChanged: _select,
  );

  @override
  Widget build(BuildContext context) {
    final bp = NxBreakpoint.of(context);
    final rail = bp.useRail;
    final twoPane = bp.twoPane;
    if (!twoPane && _hub.selected != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !NxBreakpoint.of(context).twoPane) _carryOverToPage();
      });
    }
    final stackPages = KeyedSubtree(
      key: _pagesKey,
      child: IndexedStack(
        index: _tab.value.index,
        children: [for (final t in CampTab.values) KeyedSubtree(key: ValueKey('camp-tab-${t.name}'), child: _page(t))],
      ),
    );
    // Auto presence (online while used, away after 2 h) + "กลับมาออนไลน์" for a hand-set away.
    final pages = CampPresenceScope(tabId: widget.tabId, child: stackPages);
    // Back: the open room (tablet pane) → another sub-tab → หน้าหลัก → the
    // app bar → (the shell's own back). This handler is newer than the split
    // view's, so it closes the pane itself first.
    Widget back(BuildContext context) {
      final appShown = NxShellBarOverride.instance.appBarShown(widget.tabId);
      final paneOpen = twoPane && _hub.selected != null;
      return NxBackHandler(
        active: paneOpen || _tab.value != CampTab.home || (!rail && !appShown),
        onBack: () {
          if (twoPane && _hub.selected != null) {
            _hub.clearSelection();
          } else if (_tab.value != CampTab.home) {
            _select(CampTab.home);
          } else {
            NxShellBarOverride.instance.showAppBar(widget.tabId);
          }
        },
        child: pages,
      );
    }

    final Widget listSide;
    if (!rail) {
      listSide = ListenableBuilder(listenable: Listenable.merge([NxShellBarOverride.instance, _hub]), builder: (context, _) => back(context));
    } else {
      // Tablet: the app's bar stays; the Camp tabs sit on top of the list.
      listSide = Column(
        children: [
          SafeArea(
            bottom: false,
            right: !twoPane,
            child: Padding(
              padding: EdgeInsets.fromLTRB(twoPane ? 12 : 16, 8, twoPane ? 12 : 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: _segmented()),
              ),
            ),
          ),
          Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: ListenableBuilder(listenable: _hub, builder: (context, _) => back(context)))),
        ],
      );
    }
    if (!twoPane) return listSide;
    // Tablet / unfolded: every tab (home, messages, activity, search) opens
    // the room on the right, Slack-style; threads and pages opened from the
    // room stay in that pane.
    return ListenableBuilder(
      listenable: _hub,
      builder: (context, _) {
        final sel = _hub.selected;
        return NxSplitView(
          key: const ValueKey('camp-split'),
          onClose: _hub.clearSelection,
          list: listSide,
          detail: sel == null
              ? null
              : NxPaneHost(
                  key: ValueKey('camp-pane-${sel['id']}#${_hub.selectedFocus}'),
                  onPopRoot: _hub.clearSelection,
                  child: CampChannelScreen(room: sel, embedded: true, focusMessageId: _hub.selectedFocus),
                ),
          empty: const CampPaneEmpty(),
        );
      },
    );
  }
}
