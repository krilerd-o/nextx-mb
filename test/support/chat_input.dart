import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/screens/chat/room/chat_composer.dart';

/// Types into the chat composer. Team chat uses the rich (Camp) editor, which has no
/// EditableText for `enterText`; its controller holds the text and feeds the editor.
Future<void> enterChat(WidgetTester tester, String text) async {
  final composer = find.byType(ChatComposer);
  final c = tester.widget<ChatComposer>(composer.first).controller;
  c.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  await tester.pump();
}

/// What the composer holds now (the stored mrkdwn).
String chatInputText(WidgetTester tester) => tester.widget<ChatComposer>(find.byType(ChatComposer).first).controller.text;
