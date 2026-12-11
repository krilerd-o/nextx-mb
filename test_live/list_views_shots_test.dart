// Manual screenshots of มุมมอง / ตัวกรอง / สร้างมุมมอง (not part of CI).
// SHOTS_DIR=/some/dir flutter test test_live/list_views_shots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:provider/provider.dart';

import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/screens/crm/entity_list_screen.dart';

import '../test/support/cv_fixture.dart';
import 'shots_support.dart';

Future<void> _snap(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  final rv = tester.binding.renderViews.first;
  final layer = rv.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final img = await layer.toImage(Offset.zero & rv.size, pixelRatio: 2);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$shotsOut/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => Directory.systemTemp.path,
    );
    await loadShotFonts();
  });

  for (final dark in [false, true]) {
    final s = dark ? '_dark' : '';
    testWidgets('list views $s', (tester) async {
      final c = await shotConfig(tester, cvReplies(), menuKeys: ['lead']);
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: c,
        child: MaterialApp(
          theme: AppTheme.themed(brightness: dark ? Brightness.dark : Brightness.light),
          home: const EntityListScreen(module: 'lead', title: 'ผู้มุ่งหวัง'),
        ),
      ));
      await settleFrames(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('crm-cv-row')));
      await _snap(tester, 'cv_1_views$s');
      await tester.tap(find.byKey(const ValueKey('cv-more-2')));
      await _snap(tester, 'cv_2_actions$s');
      await tester.tap(find.byKey(const ValueKey('cv-act-edit')));
      await _snap(tester, 'cv_3_edit$s');
      await tester.tap(find.byKey(const ValueKey('cv-vis-share')));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -500));
      await _snap(tester, 'cv_4_edit_period$s');
      // ignore: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      if (find.byKey(const ValueKey('nx-discard-dialog')).evaluate().isNotEmpty) {
        await tester.tap(find.text('ทิ้ง').evaluate().isNotEmpty ? find.text('ทิ้ง') : find.byType(FilledButton).last);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('ตัวกรอง').first);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('filter-group-pl:leadstatus')), matching: find.text('ใหม่')));
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('filter-group-pl:leadstatus')), matching: find.text('ติดต่อแล้ว')));
      await _snap(tester, 'cv_5_filters$s');
    });
  }
}
