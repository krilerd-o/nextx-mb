import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/camp_presence.dart';
import '../../core/i18n.dart';
import '../../services/api_exceptions.dart';
import '../../services/chat_presence.dart';
import '../../widgets/nx_back_handler.dart';

/// Wraps a Camp screen (the Camp shell tab, or /camp opened as a page):
/// tells the server "I'm using Camp" so everyone sees me online, ages other
/// people to "away" after 2 h idle, and shows [CampAwayBanner] while my
/// "away" was set by hand (auto presence is paused then).
class CampPresenceScope extends StatefulWidget {
  const CampPresenceScope({super.key, required this.child, this.tabId});
  final Widget child;

  /// Shell tab id when Camp is a tab of the app shell.
  final String? tabId;

  @override
  State<CampPresenceScope> createState() => _CampPresenceScopeState();
}

class _CampPresenceScopeState extends State<CampPresenceScope> with WidgetsBindingObserver {
  Timer? _beatTimer;
  Timer? _decayTimer;
  DateTime _lastTouch = DateTime.now();
  String? _shellTab;
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NxShellTabScope.current.addListener(_onShellTab);
    _decayTimer = Timer.periodic(const Duration(minutes: 1), (_) => ChatPresence.instance.decay());
    // still in use (touched within the last few minutes) → keep me online
    _beatTimer = Timer.periodic(campHeartbeatEvery, (_) {
      if (DateTime.now().difference(_lastTouch) < campHeartbeatEvery) _beat(force: true);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ChatPresence.instance.decay();
      _beat(force: true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shellTab = NxShellTabScope.maybeOf(context);
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NxShellTabScope.current.removeListener(_onShellTab);
    _beatTimer?.cancel();
    _decayTimer?.cancel();
    super.dispose();
  }

  /// Camp as a shell tab: while that tab is shown. Camp as a page: while it is the top page.
  bool get _onScreen {
    if (!mounted) return false;
    final tab = _shellTab;
    if (tab != null) {
      final cur = NxShellTabScope.current.value;
      if (cur.isNotEmpty && cur != tab) return false;
    }
    return _route?.isCurrent ?? true;
  }

  void _beat({bool force = false}) {
    if (!_onScreen) return;
    final st = WidgetsBinding.instance.lifecycleState;
    if (st != null && st != AppLifecycleState.resumed) return;
    final cfg = context.read<AppConfig>();
    ChatPresence.instance.heartbeat(cfg.apiClient, cfg.session.userId, force: force);
  }

  void _onShellTab() {
    if (_onScreen) {
      _lastTouch = DateTime.now();
      _beat();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    ChatPresence.instance.decay();
    if (_onScreen) {
      _lastTouch = DateTime.now();
      _beat(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        _lastTouch = DateTime.now();
        _beat();
      },
      child: ListenableBuilder(
        listenable: ChatPresence.instance,
        builder: (context, child) {
          final me = context.read<AppConfig>().session.userId;
          if (me == null || !ChatPresence.instance.isManualAway(me)) return child!;
          return Column(
            children: [
              CampAwayBanner(me: me),
              Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child!)),
            ],
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// "คุณตั้งสถานะเป็นไม่อยู่ไว้" + กลับมาออนไลน์ (same as the web banner).
class CampAwayBanner extends StatefulWidget {
  const CampAwayBanner({super.key, required this.me});
  final String me;

  @override
  State<CampAwayBanner> createState() => _CampAwayBannerState();
}

class _CampAwayBannerState extends State<CampAwayBanner> {
  bool _busy = false;

  Future<void> _online() async {
    setState(() => _busy = true);
    try {
      await ChatPresence.instance.setMine(context.read<AppConfig>().apiClient, widget.me, status: 'online');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      key: const ValueKey('camp-away-banner'),
      color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
          child: Row(
            children: [
              Container(width: 9, height: 9, decoration: const BoxDecoration(color: Color(0xFFF59E0B), shape: BoxShape.circle)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr('คุณตั้งสถานะเป็น "ไม่อยู่" ไว้ — ระบบจะไม่เปลี่ยนเป็นออนไลน์ให้อัตโนมัติ'),
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurface),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('camp-back-online'),
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF16A34A), visualDensity: VisualDensity.compact),
                onPressed: _busy ? null : _online,
                child: Text(tr('กลับมาออนไลน์')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
