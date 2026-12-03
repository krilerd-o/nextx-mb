// Snackbars with an action ("เลิกทำ", "เปิด"…) must never stay on screen: 6 s countdown, ✕ closes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/widgets/nx_action_snack.dart';

void main() {
  Future<BuildContext> pump(WidgetTester tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const SizedBox.expand();
    }))));
    return ctx;
  }

  testWidgets('goes away by itself after the countdown', (tester) async {
    final ctx = await pump(tester);
    showNxActionSnack(ctx, text: 'ซ่อน "เปิดล่าสุด" แล้ว', onAction: () {});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ซ่อน "เปิดล่าสุด" แล้ว'), findsOneWidget);
    expect(find.byKey(const ValueKey('nx-snack-countdown')), findsOneWidget);
    expect(find.text('6'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('3'), findsOneWidget, reason: 'seconds left');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('ซ่อน "เปิดล่าสุด" แล้ว'), findsNothing);
  });

  testWidgets('the action runs and closes it with reason "action"', (tester) async {
    final ctx = await pump(tester);
    var undone = 0;
    final ctrl = showNxActionSnack(ctx, text: 'ลบแล้ว', onAction: () => undone++)!;
    SnackBarClosedReason? reason;
    ctrl.closed.then((r) => reason = r);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tap(find.text('เลิกทำ'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(reason, SnackBarClosedReason.action);
    expect(find.text('ลบแล้ว'), findsNothing);
  });

  testWidgets('✕ closes it at once without running the action', (tester) async {
    final ctx = await pump(tester);
    var undone = 0;
    showNxActionSnack(ctx, text: 'ลบแล้ว', onAction: () => undone++);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('nx-snack-close')));
    await tester.pumpAndSettle();
    expect(undone, 0);
    expect(find.text('ลบแล้ว'), findsNothing);
  });
}
