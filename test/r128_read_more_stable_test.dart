import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/screens/workspace/ws_detail_parts.dart';

/// Content whose height follows the width it is given (like a picture in a description).
class _WidthDependent extends StatelessWidget {
  const _WidthDependent();
  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => SizedBox(width: box.minWidth, height: box.minWidth * 0.6 + 20),
      );
}

void main() {
  testWidgets('read-more does not flip folded/unfolded every frame (Task detail shake)', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: Padding(padding: EdgeInsets.all(16), child: WsReadMore(child: _WidthDependent())))),
    ));
    final heights = <double>[];
    final buttons = <int>[];
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      heights.add(tester.getSize(find.byType(WsReadMore)).height);
      buttons.add(find.byKey(const ValueKey('ws-read-more')).evaluate().length);
    }
    final tail = heights.sublist(20);
    expect(tail.toSet().length, 1, reason: 'height must settle, got ${heights.map((h) => h.toStringAsFixed(0)).join(',')}');
    expect(buttons.sublist(20).toSet(), {1}, reason: 'tall content stays folded with "แสดงเพิ่มเติม"');
    // folded content keeps the full width
    expect(tester.getSize(find.descendant(of: find.byType(_WidthDependent), matching: find.byType(SizedBox)).first).width, greaterThan(300));
    await tester.tap(find.byKey(const ValueKey('ws-read-more')));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(WsReadMore)).height, greaterThan(tail.first), reason: 'opens to the full height');
  });

  testWidgets('short content: no button, no fold', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: WsReadMore(child: Text('สั้น ๆ')))));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byKey(const ValueKey('ws-read-more')), findsNothing);
    expect(find.text('สั้น ๆ'), findsOneWidget);
  });
}
