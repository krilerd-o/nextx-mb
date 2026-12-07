import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/widgets/case_channel_avatar.dart';

void main() {
  test('channel keys like the web CaseIntakeChannelIcon, plus common variants', () {
    expect(normalizeCaseChannel('Telephone'), 'telephone');
    expect(normalizeCaseChannel('โทรศัพท์'), 'telephone');
    expect(normalizeCaseChannel('Line'), 'line');
    expect(normalizeCaseChannel('LINE OA'), 'line');
    expect(normalizeCaseChannel('Facebook'), 'facebook');
    expect(normalizeCaseChannel('E-mail'), 'email');
    expect(normalizeCaseChannel('เว็บไซต์'), 'website');
    expect(normalizeCaseChannel('ร้านค้า'), 'store');
    expect(normalizeCaseChannel('ผู้แทน/เจ้าหน้าที่'), 'rep');
    expect(normalizeCaseChannel('Slack'), 'slack');
    expect(normalizeCaseChannel('อื่นๆ ระบุได้'), 'other');
    expect(normalizeCaseChannel('Walk-in'), 'unknown');
    // No channel: a Mailbox case shows e-mail.
    expect(normalizeCaseChannel(null, 'mailbox'), 'email');
    expect(normalizeCaseChannel('', null), 'unknown');
    expect(caseChannelLabel('Walk-in'), 'Walk-in');
  });

  testWidgets('avatar draws the channel (LINE image, icons) with a tooltip', (tester) async {
    for (final (v, key) in const [('Line', 'line'), ('Telephone', 'telephone'), ('Facebook', 'facebook'), (null, 'unknown')]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: CaseChannelAvatar(channel: v)))));
      expect(find.byKey(ValueKey('case-channel-$key')), findsOneWidget);
    }
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Center(child: CaseChannelAvatar(channel: 'LINE OA')))));
    expect(find.byType(Image), findsOneWidget);
    expect(find.byTooltip('Line'), findsOneWidget);
  });
}
