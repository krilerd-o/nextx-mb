// Long press on links / pictures / videos in Camp messages opens a menu
// (copy link, copy the link's words, share, save…) like the web's right-click menu.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/screens/chat/room/camp_mrkdwn_view.dart';
import 'package:nextx_mobile/screens/chat/room/chat_press_menus.dart';

void main() {
  tearDown(() => debugChatPressMenuSink = null);

  test('copied chat file links drop the per-user file token', () {
    expect(chatShareableUrl('https://x.co/api/chat/upload/chat/a.jpg?ft=abc'), 'https://x.co/api/chat/upload/chat/a.jpg');
    expect(chatShareableUrl('https://x.co/f.jpg?v=2&ft=abc'), 'https://x.co/f.jpg?v=2');
    expect(chatShareableUrl('https://x.co/f.jpg?v=2'), 'https://x.co/f.jpg?v=2');
  });

  test('mailto / tel copy the address, others the link', () {
    expect(chatLinkCopyValue('mailto:somchai@example.com'), 'somchai@example.com');
    expect(chatLinkCopyValue('tel:+6621234567'), '+6621234567');
    expect(chatLinkCopyValue('https://example.com/a'), 'https://example.com/a');
    expect(chatLinkKind('MAILTO:a@b.co'), 'mail');
    expect(chatLinkKind('tel:1'), 'tel');
    expect(chatLinkKind('https://a.co'), 'web');
  });

  test("link words are offered only when they differ from the address", () {
    expect(chatDistinctLinkText('https://example.com/', 'example.com'), isNull);
    expect(chatDistinctLinkText('mailto:a@b.co', 'a@b.co'), isNull);
    expect(chatDistinctLinkText('https://example.com', 'ดูเว็บ'), 'ดูเว็บ');
    expect(chatDistinctLinkText('https://example.com', '  '), isNull);
  });

  Future<void> pump(WidgetTester tester, String text, {required List<String> opened, required List<String> held}) => tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: CampMrkdwnView(
              text: text,
              color: Colors.black,
              onOpenUrl: opened.add,
              onLongPressUrl: (url, words) => held.add('$url|$words'),
            ),
          ),
        ),
      ));

  testWidgets('named link: tap opens, long press gives url + words', (tester) async {
    final opened = <String>[], held = <String>[];
    await pump(tester, '<https://example.com/a|ดูเว็บ>', opened: opened, held: held);
    final link = find.textContaining('ดูเว็บ', findRichText: true);
    await tester.tap(link);
    await tester.pump(const Duration(milliseconds: 600));
    expect(opened, ['https://example.com/a']);
    expect(held, isEmpty);
    await tester.longPress(link);
    await tester.pump();
    expect(held, ['https://example.com/a|ดูเว็บ']);
    expect(opened, hasLength(1), reason: 'a long press does not also open the link');
  });

  testWidgets('bare link chip: long press', (tester) async {
    final opened = <String>[], held = <String>[];
    await pump(tester, 'https://example.com/docs', opened: opened, held: held);
    await tester.longPress(find.byKey(const ValueKey('camp-link-chip')));
    await tester.pump();
    expect(held, ['https://example.com/docs|']);
    expect(opened, isEmpty);
  });

  testWidgets('link menu copies the link and the words', (tester) async {
    final sink = <String>[];
    debugChatPressMenuSink = (k, v) => sink.add('$k:$v');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showChatLinkMenu(context, href: 'https://example.com/a', text: 'ดูเว็บ', onOpen: () => sink.add('open')),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-link-menu')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-link-copy')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-link-copy-text')));
    await tester.pumpAndSettle();
    expect(sink, ['copy:https://example.com/a', 'copy:ดูเว็บ']);
  });

  testWidgets('media menu: copy link without token, save, share', (tester) async {
    final sink = <String>[];
    debugChatPressMenuSink = (k, v) => sink.add('$k:$v');
    const url = 'https://x.co/api/chat/upload/chat/a.jpg?ft=tok';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showChatMediaMenu(context, url: url, name: 'a.jpg', video: false, onView: () => sink.add('view')),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    for (final key in ['chat-media-copy-link', 'chat-media-save', 'chat-media-share', 'chat-media-view']) {
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-media-menu')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }
    expect(sink, ['copy:https://x.co/api/chat/upload/chat/a.jpg', 'save:$url', 'share-file:$url', 'view']);
  });
}
