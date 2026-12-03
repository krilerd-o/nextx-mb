import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/screens/calls/full_screen_call_prompt.dart';
import 'package:nextx_mobile/services/calls/full_screen_call_permission.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  FullScreenCallPermission perm(bool? allowed, {List<String>? opened}) => FullScreenCallPermission(
        check: () async => allowed,
        openSettings: () async => opened?.add('open'),
      );

  group('onCallEnded', () {
    test('asks once when the permission is missing', () async {
      final p = perm(false);
      await p.onCallEnded();
      expect(p.askAfterCall.value, isTrue);
      p.dismiss();
      await p.onCallEnded();
      expect(p.askAfterCall.value, isFalse, reason: 'already asked');
    });

    test('never asks when allowed or not applicable', () async {
      for (final v in [true, null]) {
        SharedPreferences.setMockInitialValues({});
        final p = perm(v);
        await p.onCallEnded();
        expect(p.askAfterCall.value, isFalse, reason: 'allowed = $v');
      }
    });

    test('a failing platform check is treated as unknown', () async {
      final p = FullScreenCallPermission(check: () async => throw Exception('no plugin'));
      expect(await p.allowed(), isNull);
      await p.onCallEnded();
      expect(p.askAfterCall.value, isFalse);
    });
  });

  Widget host(Widget child) => MaterialApp(home: Scaffold(body: Stack(children: [child])));

  testWidgets('toast opens settings and goes away', (tester) async {
    final opened = <String>[];
    final p = perm(false, opened: opened)..askAfterCall.value = true;
    await tester.pumpWidget(host(FullScreenCallToast(permission: p)));
    expect(find.byKey(const ValueKey('fsi-toast')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fsi-toast-open')));
    await tester.pump();
    expect(opened, ['open']);
    expect(find.byKey(const ValueKey('fsi-toast')), findsNothing);
  });

  testWidgets('tile: hidden where not needed, button when off', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: FullScreenCallTile(permission: perm(null)))));
    await tester.pump();
    expect(find.byKey(const ValueKey('fsi-tile')), findsNothing);

    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: FullScreenCallTile(key: const ValueKey('off'), permission: perm(false, opened: opened)))));
    await tester.pump();
    expect(find.byKey(const ValueKey('fsi-tile')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fsi-tile-open')));
    expect(opened, ['open']);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: FullScreenCallTile(key: const ValueKey('on'), permission: perm(true)))));
    await tester.pump();
    expect(find.byKey(const ValueKey('fsi-tile')), findsOneWidget);
    expect(find.byKey(const ValueKey('fsi-tile-open')), findsNothing);
  });
}
