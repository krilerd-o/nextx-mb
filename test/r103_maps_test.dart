// Maps: Google only with Google Play services, the full-screen centre-pin picker, address cache.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/services/geo_address.dart';
import 'package:nextx_mobile/widgets/nx_map_pin_picker.dart';
import 'package:nextx_mobile/widgets/nx_map_view.dart';

void main() {
  test('Google Maps only when the build has a key and the phone has Google Play services', () {
    expect(nxMapKind(huawei: false, mapsKey: true, underTest: false, gms: true), NxMapKind.google);
    expect(nxMapKind(huawei: false, mapsKey: true, underTest: false, gms: false), NxMapKind.osm, reason: 'no GMS (Huawei / AOSP) → OpenStreetMap');
    expect(nxMapKind(huawei: false, mapsKey: true, underTest: false), NxMapKind.google, reason: 'not asked (iOS) → Google');
    expect(nxMapKind(huawei: true, mapsKey: true, underTest: false, gms: true), NxMapKind.osm);
    expect(nxMapKind(huawei: false, mapsKey: false, underTest: false, gms: true), NxMapKind.osm);
  });

  testWidgets('picker opens full screen on the given point; "ใช้ตำแหน่งนี้" works at once', (tester) async {
    ({double lat, double lng})? got;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            onPressed: () async => got = await showNxMapPinPicker(ctx, lat: 13.73, lng: 100.54, title: 'ปักหมุดตำแหน่งที่อยู่'),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('ปักหมุดตำแหน่งที่อยู่'), findsOneWidget);
    expect(find.byKey(const ValueKey('pin-center')), findsOneWidget, reason: 'fixed pin in the middle');
    expect(find.text('13.73000, 100.54000'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('pin-done')));
    await tester.pumpAndSettle();
    expect(got, (lat: 13.73, lng: 100.54));
  });

  test('a failed address lookup is not remembered (tries again next time)', () async {
    var calls = 0;
    GeoAddress.debugLookup = (lat, lng) async => ++calls == 1 ? null : 'ลุมพินี';
    addTearDown(() => GeoAddress.debugLookup = null);
    expect(await GeoAddress.lookup(13.7111, 100.5111), isNull);
    expect(await GeoAddress.lookup(13.7111, 100.5111), 'ลุมพินี');
    expect(await GeoAddress.lookup(13.7111, 100.5111), 'ลุมพินี');
    expect(calls, 2, reason: 'a real answer is cached');
  });
}
