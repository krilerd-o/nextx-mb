import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/services/chat_presence.dart';
import 'package:nextx_mobile/widgets/nx_app_header.dart';
import 'package:nextx_mobile/widgets/nx_list_toolbar.dart';
import 'package:nextx_mobile/widgets/nx_scroll_scaffold.dart';

import 'support/fake_api.dart';
import 'package:flutter_quill/flutter_quill.dart' show QuillRawEditor, QuillRawEditorState;

/// Some Android skins (seen on Huawei) report the soft keyboard differently:
/// the inset arrives in steps and can drop to 0 for a frame, the navigation
/// bar inset changes at the same time, or the whole window is resized instead
/// of reporting an inset. Whatever the sequence, a focused field must keep
/// its state and focus, or the keyboard closes on its own.
typedef _Step = ({double inset, double nav, double height});

const _sequences = <String, List<_Step>>{
  'inset in steps, drops to 0 once': [
    (inset: 120, nav: 48, height: 860),
    (inset: 0, nav: 48, height: 860),
    (inset: 320, nav: 48, height: 860),
    (inset: 336, nav: 48, height: 860),
  ],
  'navigation bar inset changes with the keyboard': [
    (inset: 320, nav: 0, height: 860),
    (inset: 320, nav: 48, height: 860),
    (inset: 300, nav: 0, height: 860),
  ],
  'window resized instead of an inset': [
    (inset: 0, nav: 48, height: 540),
    (inset: 0, nav: 0, height: 520),
    (inset: 0, nav: 48, height: 480),
  ],
};

Future<void> _apply(WidgetTester tester, _Step s) async {
  tester.view.physicalSize = Size(400, s.height);
  tester.view.viewInsets = FakeViewPadding(bottom: s.inset);
  tester.view.viewPadding = FakeViewPadding(bottom: s.nav, top: 24);
  tester.view.padding = FakeViewPadding(bottom: s.inset > 0 ? 0 : s.nav, top: 24);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _expectKept(WidgetTester tester, List<_Step> steps, EditableTextState first) async {
  for (final s in steps) {
    await _apply(tester, s);
    final now = tester.state<EditableTextState>(find.byType(EditableText).last);
    expect(now, same(first), reason: 'field rebuilt at $s');
    expect(first.widget.focusNode.hasFocus, isTrue, reason: 'focus lost at $s');
    expect(tester.testTextInput.isVisible, isTrue, reason: 'keyboard hidden at $s');
  }
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  setUp(() {
    NxChromeBus.reset();
    ChatPresence.instance.debugReset();
  });

  void reset(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 860);
    addTearDown(tester.view.reset);
  }

  for (final e in _sequences.entries) {
    testWidgets('list search in the tab shell: ${e.key}', (tester) async {
      reset(tester);
      var q = const NxListQuery();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          extendBody: true,
          bottomNavigationBar: const SizedBox(height: 86, child: ColoredBox(color: Colors.black12)),
          body: StatefulBuilder(
            builder: (context, setState) => NxScrollScaffold(
              header: const NxAppHeader(title: 'แชททีม'),
              floatingActionButton: FloatingActionButton(onPressed: () {}, child: const SizedBox()),
              body: Column(children: [
                NxListToolbar(query: q, onChanged: (v) => setState(() => q = v), searchHint: 'ค้นหา'),
                Expanded(child: ListView(children: [for (var i = 0; i < 30; i++) ListTile(title: Text('row $i'))])),
              ]),
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.tap(find.byTooltip('ค้นหา'));
      await tester.pump();
      final first = tester.state<EditableTextState>(find.byType(EditableText));
      expect(first.widget.focusNode.hasFocus, isTrue);
      await _expectKept(tester, e.value, first);
    });

    testWidgets('chat room composer: ${e.key}', (tester) async {
      reset(tester);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final config = AppConfig();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
      config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({
        'GET /api/chat/rooms/2/messages': {
          'list': [
            {'id': 1, 'room_id': 2, 'user_id': 21, 'first_name': 'สดใส', 'body': 'สวัสดี', 'created_at': '2026-12-06T01:00:00Z'},
          ],
          'read_receipts': {},
        },
        'GET /api/chat/rooms/2/pins': {'list': []},
        'GET /api/chat/rooms/2/members': {'list': []},
        'POST /api/chat/rooms/2/read': {'ok': true},
        'GET /api/chat/scheduled': {'list': []},
        'GET /api/chat/drafts': {'list': []},
      }));
      config.debugSetServerInfo(const MobileServerInfo(features: {'chat_v2', 'chat_v3', 'chat_v4'}));
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: config,
        child: MaterialApp(theme: AppTheme.light, home: const ChatRoomScreen(room: {'id': 2, 'name': 'ทีมขาย', 'room_type': 'channel'})),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      // the room composer is the rich (Camp) editor
      await tester.tap(find.byKey(const ValueKey('camp-editor')));
      await tester.pump();
      final first = tester.state<QuillRawEditorState>(find.byType(QuillRawEditor).last);
      final focus = FocusManager.instance.primaryFocus;
      expect(focus, isNotNull);
      for (final s in e.value) {
        await _apply(tester, s);
        expect(tester.state<QuillRawEditorState>(find.byType(QuillRawEditor).last), same(first), reason: 'editor rebuilt at $s');
        expect(FocusManager.instance.primaryFocus, same(focus), reason: 'focus lost at $s');
        expect(tester.testTextInput.isVisible, isTrue, reason: 'keyboard hidden at $s');
      }
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });
  }
}
