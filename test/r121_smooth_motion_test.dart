import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/minutes/minutes.dart';
import 'package:nextx_mobile/core/nx_page_route.dart';
import 'package:nextx_mobile/core/nx_transitions.dart';
import 'package:nextx_mobile/screens/app_shell.dart';
import 'package:nextx_mobile/screens/minutes/minute_record_screen.dart';
import 'package:nextx_mobile/services/audio/recording_upload_queue.dart';
import 'package:nextx_mobile/services/minutes/minute_recorder.dart';
import 'package:nextx_mobile/services/notebook/notebook_recorder.dart' show MicPermission;
import 'package:nextx_mobile/services/notebook/recording_foreground.dart';
import 'package:nextx_mobile/widgets/nx_app_header.dart' show NxHubAvatar;
import 'package:nextx_mobile/widgets/nx_back_handler.dart' show NxShellTabScope;
import 'package:nextx_mobile/widgets/nx_cached_future.dart';
import 'package:nextx_mobile/widgets/nx_hidden_tab.dart';
import 'package:nextx_mobile/widgets/nx_notif_morph.dart';
import 'package:nextx_mobile/widgets/nx_overlay_panel.dart';
import 'package:nextx_mobile/widgets/nx_ticking.dart';

import 'support/profile_harness.dart';
import 'support/recorder_fakes.dart';

/// Widgets rebuilt while [body] runs, optionally only those [where] accepts.
Future<int> _rebuilds(Future<void> Function() body, {bool Function(Element e)? where}) async {
  var n = 0;
  debugOnRebuildDirtyWidget = (e, _) {
    if (where == null || where(e)) n++;
  };
  try {
    await body();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return n;
}

Future<void> _frames(WidgetTester t, int n) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

String? _tabOf(Element e) {
  String? id;
  e.visitAncestorElements((a) {
    final w = a.widget;
    if (w is NxShellTabScope) {
      id = w.tabId;
      return false;
    }
    return true;
  });
  return id;
}

class _Probe extends StatefulWidget {
  const _Probe();
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with SingleTickerProviderStateMixin {
  static int layouts = 0;
  late final spin = AnimationController(vsync: this, duration: const Duration(seconds: 1))..repeat();
  int taps = 0;

  @override
  void dispose() {
    spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        layouts++;
        return GestureDetector(onTap: () => setState(() => taps++), child: Text('taps $taps · ${box.maxHeight.round()}'));
      });
}

class _MinuteTransport extends FakeNotebookTransport implements MinuteSttTransport {
  @override
  void sendMinuteAudio(String meetingId, Uint8List pcm) {}
}

void main() {
  tearDown(NxTransitions.debugReset);

  testWidgets('data that arrives while a page slides in is shown once it has stopped', (tester) async {
    final answer = Completer<String>();
    await tester.pumpWidget(MaterialApp(navigatorObservers: [NxTransitionObserver()], home: const Scaffold(body: Text('home'))));
    unawaited(nxPush<void>(
      tester.element(find.text('home')),
      Scaffold(body: NxCachedFuture<String>(load: () => answer.future, skeleton: const Text('wait'), builder: (_, d) => Text(d))),
    ));
    await tester.pump();
    await _frames(tester, 5);
    expect(NxTransitions.busy, isTrue);
    answer.complete('loaded');
    await _frames(tester, 3);
    expect(find.text('loaded'), findsNothing, reason: 'not in the middle of the movement');
    expect(find.text('wait'), findsOneWidget);
    await _frames(tester, 40);
    expect(NxTransitions.busy, isFalse);
    expect(find.text('loaded'), findsOneWidget);
  });

  testWidgets('an animation that never ends holds content back for a moment only', (tester) async {
    await tester.pumpWidget(MaterialApp(navigatorObservers: [NxTransitionObserver()], home: const Text('home')));
    unawaited(nxPush<void>(tester.element(find.text('home')), const Text('page')));
    await tester.pump();
    var done = false;
    unawaited(nxAfterTransition()!.then((_) => done = true));
    // Time passes for timers without a frame for the animation.
    await tester.binding.delayed(NxTransitions.limit + const Duration(milliseconds: 10));
    expect(done, isTrue);
    await tester.pumpAndSettle();
    expect(nxAfterTransition(), isNull);
  });

  testWidgets('command menu: its content is built once, then only fades and scales', (tester) async {
    var builds = 0;
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('home'))));
    unawaited(showNxBlurPanel<void>(
      context: tester.element(find.text('home')),
      builder: (_) {
        builds++;
        return const Text('item');
      },
    ));
    await tester.pumpAndSettle();
    expect(find.text('item'), findsOneWidget);
    expect(builds, 1);
    await tester.tapAt(const Offset(5, 590));
    await tester.pumpAndSettle();
    expect(find.text('item'), findsNothing);
  });

  testWidgets('notification tray: laid out at its final size from the first frame, answer shown when it stops', (tester) async {
    late BuildContext ctx;
    await pumpProfilePage(
      tester,
      Builder(builder: (c) {
        ctx = c;
        return const Scaffold();
      }),
      {
        'GET /api/notifications': {'items': <Object>[]},
        'GET /api/notifications/summary': {'by_category': <String, Object>{}},
      },
      size: const Size(400, 800),
    );
    unawaited(showNotifMorph(ctx, const Rect.fromLTWH(340, 30, 40, 40)));
    await tester.pump();
    await _frames(tester, 4);
    final close = find.byTooltip('ปิด');
    final early = tester.getRect(close);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await _frames(tester, 40);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.getRect(close), early);
    // Outside the tray still closes it.
    await tester.tapAt(const Offset(200, 780));
    await tester.pumpAndSettle();
    expect(close, findsNothing);
  });

  testWidgets('profile drawer: dragging moves it without rebuilding its content', (tester) async {
    await pumpProfilePage(tester, const Scaffold(body: Center(child: NxHubAvatar(key: ValueKey('avatar')))), {}, size: const Size(430, 1000));
    await tester.tap(find.byKey(const ValueKey('avatar')));
    await tester.pumpAndSettle();
    final drawer = find.byKey(const ValueKey('profile-drawer'));
    final g = await tester.startGesture(const Offset(200, 500));
    await g.moveBy(const Offset(-30, 0));
    await tester.pump();
    final n = await _rebuilds(() async {
      for (var i = 0; i < 20; i++) {
        await g.moveBy(const Offset(-2, 0));
        await _frames(tester, 1);
      }
    });
    expect(n, lessThanOrEqualTo(20), reason: 'one small widget per move');
    expect(tester.getTopLeft(drawer).dx, lessThan(-30));
    // Let go short of the mark: slides back, not a jump.
    await tester.pump(const Duration(milliseconds: 200));
    await g.up();
    await _frames(tester, 3);
    expect(tester.getTopLeft(drawer).dx, lessThan(0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(drawer).dx, 0);
  });

  testWidgets('hidden tab: stands still, keeps its size and state, catches up when shown', (tester) async {
    Widget page({required bool hidden, double inset = 0}) => MaterialApp(
          home: Builder(
            builder: (c) => MediaQuery(
              data: MediaQuery.of(c).copyWith(viewInsets: EdgeInsets.only(bottom: inset)),
              child: Column(children: [
                SizedBox(height: 600 - inset, width: 800, child: NxHiddenTab(hidden: hidden, child: const _Probe())),
              ]),
            ),
          ),
        );
    await tester.pumpWidget(page(hidden: false));
    await tester.tap(find.byType(_Probe));
    await tester.pump();
    expect(find.text('taps 1 · 600'), findsOneWidget);
    final spin = tester.state<_ProbeState>(find.byType(_Probe)).spin;

    await tester.pumpWidget(page(hidden: true));
    await tester.pump();
    _ProbeState.layouts = 0;
    final at = spin.value;
    for (var i = 1; i <= 10; i++) {
      await tester.pumpWidget(page(hidden: true, inset: i * 30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_ProbeState.layouts, 0, reason: 'not laid out for a keyboard it is not showing');
    expect(spin.value, at, reason: 'its animations are paused');

    await tester.pumpWidget(page(hidden: false, inset: 300));
    expect(find.text('taps 1 · 300'), findsOneWidget, reason: 'state kept, new size taken');
    await tester.pump(const Duration(milliseconds: 100));
    expect(spin.value, isNot(at));
  });

  testWidgets('shell: other tabs wait for the keyboard to close, then cost nothing while it moves', (tester) async {
    await pumpProfilePage(tester, const AppShell(), {}, size: const Size(400, 800), settle: false);
    Set<String> built() => {
          for (final e in find.byType(Scaffold, skipOffstage: false).evaluate()) ?_tabOf(e),
        };
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(built(), hasLength(1), reason: 'nobody builds a hidden tab while the user types');
    tester.view.viewInsets = FakeViewPadding.zero;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(built().length, greaterThan(1));
    final shown = NxShellTabScope.current.value;
    final n = await _rebuilds(() async {
      for (var i = 1; i <= 15; i++) {
        tester.view.viewInsets = FakeViewPadding(bottom: i * 20);
        await _frames(tester, 1);
      }
    }, where: (e) => (_tabOf(e) ?? shown) != shown);
    expect(n, 0);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('a clock rebuilds itself, not the page around it', (tester) async {
    var page = 0, clock = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (_) {
        page++;
        return NxTicking(builder: (_) => Text('${clock++}'));
      }),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(page, 1);
    expect(clock, 3);
  });

  testWidgets('meeting recorder: captions show as they arrive, not with the clock', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('r121');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final q = RecordingUploadQueue(dir: () async => tmp);
    addTearDown(q.dispose);
    final r = MinuteRecorder(transport: _MinuteTransport(), mic: FakePausableMic.new, queue: q, foreground: NoopRecordingForeground(), permission: () async => MicPermission.granted)
      ..phase = MinuteRecPhase.recording;
    await tester.pumpWidget(MaterialApp(home: MinuteRecordScreen(recorder: r)));
    await tester.pump();
    r.lines.value = const [MinuteLine(seq: 1, text: 'สวัสดีครับ', startMs: 0)];
    await tester.pump();
    expect(find.text('สวัสดีครับ'), findsOneWidget);
    final n = await _rebuilds(() => tester.pump(const Duration(seconds: 1)));
    expect(n, lessThan(10), reason: 'one tick redraws the clock only');
    await tester.pumpWidget(const SizedBox());
  });
}
