import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/screens/workspace/ws_detail_parts.dart';

/// หน้าลงเวลา: ปุ่มเวลาด่วนชุดเดียวกับเว็บ และกดแล้ว "ตั้งค่า" (ไม่บวกสะสม)
void main() {
  Future<void> open(WidgetTester tester, {int? estimate, int? logged}) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const ValueKey('open'),
              onPressed: () => showWsLogTimeSheet(context, estimate: estimate, logged: logged),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
  }

  String spent(WidgetTester tester) =>
      tester.widget<TextField>(find.byKey(const ValueKey('ws-log-spent'))).controller!.text;

  test('presets match the web time window', () {
    expect(wsLogQuickPresets.map((e) => e.$2).toList(), ['15m', '30m', '1h', '2h', '4h', '8h', '1d']);
    expect(wsLogQuickPresets.map((e) => e.$1).toList(), [15, 30, 60, 120, 240, 480, 1440]);
  });

  testWidgets('tapping a preset sets the value instead of adding up', (tester) async {
    await open(tester);
    for (final (m, _) in wsLogQuickPresets) {
      expect(find.byKey(ValueKey('ws-log-add-$m')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('ws-log-add-30')));
    await tester.pump();
    expect(spent(tester), '30m');
    await tester.tap(find.byKey(const ValueKey('ws-log-add-60')));
    await tester.pump();
    expect(spent(tester), '1h');
    await tester.tap(find.byKey(const ValueKey('ws-log-add-60')));
    await tester.pump();
    expect(spent(tester), '1h', reason: 'pressing again must not add up');
    expect(find.byKey(const ValueKey('ws-log-add-on-60')), findsOneWidget);
    expect(find.byKey(const ValueKey('ws-log-add-on-30')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('ws-log-add-1440')));
    await tester.pump();
    expect(spent(tester), '1d');
    expect(find.byKey(const ValueKey('ws-log-add-on-1440')), findsOneWidget);
  });

  testWidgets('typing still works and highlights a matching preset', (tester) async {
    await open(tester);
    await tester.enterText(find.byKey(const ValueKey('ws-log-spent')), '2h');
    await tester.pump();
    expect(find.byKey(const ValueKey('ws-log-add-on-120')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('ws-log-spent')), '1h 30m');
    await tester.pump();
    for (final (m, _) in wsLogQuickPresets) {
      expect(find.byKey(ValueKey('ws-log-add-on-$m')), findsNothing);
    }
  });

  testWidgets('remaining is recalculated from the preset', (tester) async {
    await open(tester, estimate: 240, logged: 0);
    await tester.tap(find.byKey(const ValueKey('ws-log-add-60')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ws-log-add-60')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('ws-log-more')));
    await tester.tap(find.byKey(const ValueKey('ws-log-more')));
    await tester.pumpAndSettle();
    final rem = tester.widget<TextField>(find.byKey(const ValueKey('ws-log-remaining'))).controller!.text;
    expect(rem, '3h');
  });
}
