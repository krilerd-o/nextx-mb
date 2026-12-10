import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_rules.dart';
import '../../core/i18n.dart';
import '../../services/chat_outbox.dart';
import '../../services/realtime_service.dart';
import '../../widgets/nx_icons.dart';
import 'chat_activity_screen.dart';
import 'chat_home_screen.dart';
import 'chat_later_screen.dart';
import 'chat_you_screen.dart';

/// Chat as its own small app (Slack mobile): Home · DMs · Activity · Later · You.
/// Tabs are built on first visit and kept alive; badges come from the room list and `/badges`.
class ChatShellScreen extends StatefulWidget {
  const ChatShellScreen({super.key, this.initialTab = 0});
  final int initialTab;

  @override
  State<ChatShellScreen> createState() => _ChatShellScreenState();
}

class _ChatShellScreenState extends State<ChatShellScreen> {
  late int _tab = widget.initialTab.clamp(0, 4);
  final Set<int> _built = {};
  List<Map<String, dynamic>> _rooms = const [];
  int _homeBadge = 0, _dmBadge = 0, _activity = 0, _threads = 0;
  final List<StreamSubscription<RealtimeEvent>> _subs = [];
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _built.add(_tab);
    final api = context.read<AppConfig>().apiClient;
    ChatOutbox.instance.attach(api);
    _loadBadges();
    for (final t in ['room_activity', 'thread_follow', 'new_message']) {
      _subs.add(RealtimeService.instance.on(t).listen((_) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(seconds: 2), _loadBadges);
      }));
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _loadBadges() async {
    try {
      final b = await context.read<AppConfig>().apiClient.getChatBadges();
      if (!mounted) return;
      final a = int.tryParse('${b['activity_unread'] ?? 0}') ?? 0, t = int.tryParse('${b['threads_unread'] ?? 0}') ?? 0;
      if (a != _activity || t != _threads) {
        setState(() {
          _activity = a;
          _threads = t;
        });
      }
    } catch (_) {}
  }

  void _onRooms(List<Map<String, dynamic>> rooms) {
    if (!mounted) return;
    _rooms = rooms;
    final h = chatHomeTabBadge(rooms), d = chatDmTabBadge(rooms);
    if (h != _homeBadge || d != _dmBadge) {
      setState(() {
        _homeBadge = h;
        _dmBadge = d;
      });
    }
  }

  void _select(int i) {
    HapticFeedback.selectionClick();
    setState(() {
      _tab = i;
      _built.add(i);
    });
    if (i == 2 || i == 0) _loadBadges();
  }

  Widget _page(int i) {
    if (!_built.contains(i)) return const SizedBox.shrink();
    switch (i) {
      case 0:
        return ChatHomeScreen(onRooms: _onRooms, threadsUnread: _threads);
      case 1:
        return ChatHomeScreen(mode: ChatListMode.dms, onRooms: _onRooms);
      case 2:
        return ChatActivityScreen(rooms: _rooms, onSeen: () => setState(() => _activity = 0));
      case 3:
        return ChatLaterScreen(rooms: _rooms);
      default:
        return const ChatYouScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget icon(IconData i, int badge, {IconData? selected}) => Badge(
          isLabelVisible: badge > 0,
          label: Text(badge > 99 ? '99+' : '$badge'),
          child: Icon(selected ?? i),
        );
    return Scaffold(
      body: IndexedStack(index: _tab, children: [for (var i = 0; i < 5; i++) _page(i)]),
      bottomNavigationBar: NavigationBar(
        key: const ValueKey('chat-shell-nav'),
        height: 64,
        selectedIndex: _tab,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: _select,
        destinations: [
          NavigationDestination(key: const ValueKey('chat-tab-home'), icon: icon(NxI.house, _homeBadge), selectedIcon: icon(NxI.houseFill, _homeBadge), label: tr('หน้าหลัก')),
          NavigationDestination(key: const ValueKey('chat-tab-dms'), icon: icon(NxI.chatCircle, _dmBadge), label: tr('ข้อความ')),
          NavigationDestination(key: const ValueKey('chat-tab-activity'), icon: icon(NxI.bell, _activity), selectedIcon: icon(NxI.bellFill, _activity), label: tr('กิจกรรม')),
          NavigationDestination(key: const ValueKey('chat-tab-later'), icon: icon(NxI.bookmark, 0), label: tr('ไว้ทีหลัง')),
          NavigationDestination(key: const ValueKey('chat-tab-you'), icon: icon(NxI.userCircle, 0), label: tr('คุณ')),
        ],
      ),
    );
  }
}
