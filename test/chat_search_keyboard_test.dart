import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/widgets/nx_app_header.dart';
import 'package:nextx_mobile/widgets/nx_list_toolbar.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

/// Regression: inside the tab shell (Scaffold.extendBody + floating bar) the
/// keyboard opening drops the bar padding to 0. The page body must keep the
/// same widget tree, or the search field is rebuilt and the keyboard closes
/// right after it opens (team chat search, bug clip 2026-12-06).
void main() {
  setUp(NxChromeBus.reset);

  Future<void> pumpShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    var q = const NxListQuery();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        extendBody: true,
        // Floating tab bar like AppShell (taller than 48 → body under it).
        bottomNavigationBar: const SizedBox(height: 86, child: ColoredBox(color: Colors.black12)),
        body: StatefulBuilder(
          builder: (context, setState) => NxScrollScaffold(
            header: const NxAppHeader(title: '[QA] แชททีม'),
            body: Column(
              children: [
                NxListToolbar(
                  query: q,
                  onChanged: (v) => setState(() => q = v),
                  searchHint: 'ค้นหาแชท',
                  liveSearch: true,
                ),
                Expanded(
                  child: ListView(
                    children: [for (var i = 0; i < 40; i++) SizedBox(height: 60, child: Text('[QA] ห้อง $i'))],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets('keyboard opening under the floating tab bar keeps the search field focused', (tester) async {
    await pumpShell(tester);
    await tester.tap(find.byTooltip('ค้นหา'));
    await tester.pump();
    final first = tester.state<EditableTextState>(find.byType(EditableText));
    expect(first.widget.focusNode.hasFocus, isTrue);

    // The soft keyboard comes up (taller than the tab bar).
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(EditableText), findsOneWidget, reason: 'search box must stay open');
    expect(tester.state<EditableTextState>(find.byType(EditableText)), same(first), reason: 'field must not be rebuilt');
    expect(first.widget.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.enterText(find.byType(TextField), '[QA] สดใส');
    await tester.pump();
    expect(find.text('[QA] สดใส'), findsOneWidget);
  });
}
