import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Knows when a page, sheet or menu is moving in or out.
///
/// Heavy work that can wait a moment (showing a loaded record, building a hidden tab)
/// waits for that, so its long frame doesn't land in the middle of the movement.
/// Every navigator that shows full pages carries its own [NxTransitionObserver].
class NxTransitions {
  NxTransitions._();

  static final Map<Animation<double>, _Move> _running = {};
  static final List<Completer<void>> _waiting = [];
  static int _gestures = 0;

  /// Longest wait: a slow or interrupted animation must never hold content back.
  static const Duration limit = Duration(milliseconds: 600);

  static bool get busy {
    if (_gestures > 0) return true;
    // A route thrown away mid-way never reports its end.
    final now = DateTime.now();
    _running.removeWhere((a, m) => (m.placed && !a.isAnimating) || now.difference(m.since) > limit * 2);
    return _running.isNotEmpty;
  }

  static void _track(Route<dynamic>? route) {
    if (route is! TransitionRoute || route.transitionDuration == Duration.zero) return;
    final a = route.animation;
    if (a == null || _running.containsKey(a)) return;
    // Flutter lays a new page out unseen for a frame (to find its heroes) and reports its
    // animation as finished meanwhile, so "not moving" counts only after that.
    final move = _running[a] = _Move();
    late final AnimationStatusListener onStatus;
    void check() {
      if (!move.placed || a.isAnimating) return;
      a.removeStatusListener(onStatus);
      if (_running[a] == move) _running.remove(a);
      _settle();
    }

    onStatus = (_) => check();
    a.addStatusListener(onStatus);
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) {
      scheduler.addPostFrameCallback((_) {
        move.placed = true;
        // Put in place without moving (first page, `go`).
        check();
      });
      scheduler.scheduleFrame();
    });
  }

  static void _drop(Route<dynamic>? route) {
    if (route is! TransitionRoute) return;
    _running.remove(route.animation);
    _settle();
  }

  static void _settle() {
    if (_waiting.isEmpty || busy) return;
    final done = [..._waiting];
    _waiting.clear();
    for (final c in done) {
      if (!c.isCompleted) c.complete();
    }
  }

  @visibleForTesting
  static void debugReset() {
    _running.clear();
    _gestures = 0;
    _settle();
  }
}

class _Move {
  final since = DateTime.now();
  bool placed = false;
}

/// Completes when nothing is moving any more (at most [NxTransitions.limit] later).
/// Null when nothing is moving now, so callers don't lose a frame:
///
/// ```dart
/// final data = await api.load();
/// if (nxAfterTransition() case final moving?) await moving;
/// if (!mounted) return;
/// setState(() => _data = data);
/// ```
Future<void>? nxAfterTransition() {
  if (!NxTransitions.busy) return null;
  final c = Completer<void>();
  NxTransitions._waiting.add(c);
  final timer = Timer(NxTransitions.limit, () {
    NxTransitions._waiting.remove(c);
    if (!c.isCompleted) c.complete();
  });
  return c.future.whenComplete(timer.cancel);
}

/// Feeds [NxTransitions]; one instance per navigator (Flutter does not share observers).
class NxTransitionObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => NxTransitions._track(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => NxTransitions._track(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    NxTransitions._drop(oldRoute);
    NxTransitions._track(newRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => NxTransitions._drop(route);

  // Swiping back.
  @override
  void didStartUserGesture(Route<dynamic> route, Route<dynamic>? previousRoute) => NxTransitions._gestures++;

  @override
  void didStopUserGesture() {
    if (NxTransitions._gestures > 0) NxTransitions._gestures--;
    NxTransitions._settle();
  }
}
