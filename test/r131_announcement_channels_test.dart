import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/push_tap.dart';
import 'package:nextx_mobile/screens/notifications/announcement_screen.dart';
import 'package:nextx_mobile/widgets/nx_announcement_popup.dart';

import 'support/profile_harness.dart';

class _PopupHost extends StatelessWidget {
  const _PopupHost();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            key: const ValueKey('check'),
            onPressed: () => AnnouncementPopups.instance.check(context, context.read<AppConfig>().apiClient),
            child: const Text('check'),
          ),
        ),
      );
}

void main() {
  group('announcement channels (meta)', () {
    test('app left out → hidden; popup only when app is on', () {
      Map<String, dynamic> row(Map<String, dynamic> meta) => {'id': 1, 'meta': meta};
      expect(announcementHiddenInApp(row({'kind': 'announcement', 'channels': {'web': true, 'app': false, 'push': true}})), isTrue);
      expect(announcementHiddenInApp(row({'kind': 'announcement', 'channels': {'web': true, 'app': true}})), isFalse);
      expect(announcementHiddenInApp(row({'kind': 'announcement'})), isFalse, reason: 'older rows: every channel');
      expect(announcementHiddenInApp(row({'kind': 'work_assigned', 'channels': {'app': false}})), isFalse, reason: 'only announcements');
      expect(announcementHiddenInApp({'id': 2}), isFalse);
      expect(announcementWantsPopup(row({'kind': 'announcement', 'popup': true})), isTrue);
      expect(announcementWantsPopup(row({'kind': 'announcement', 'popup': true, 'channels': {'app': false}})), isFalse);
      expect(announcementWantsPopup(row({'kind': 'announcement'})), isFalse);
    });
  });

  group('app popup', () {
    setUp(() => AnnouncementPopups.instance.reset());

    testWidgets('shows waiting popups one by one; closing marks each seen in the app', (tester) async {
      final (_, api) = await pumpProfilePage(tester, const _PopupHost(), {
        'GET /api/announcements/popups': {
          'list': [
            {'id': 11, 'title': 'ประชุมใหญ่วันศุกร์', 'body': 'เวลา 15:00 น.\nห้องประชุมใหญ่', 'link_url': ''},
            {'id': 12, 'title': 'ปิดระบบคืนนี้', 'body': ''},
          ],
        },
        'POST /api/announcements/11/popup-seen': {'seen': true},
        'POST /api/announcements/12/popup-seen': {'seen': true},
      });
      await tester.tap(find.byKey(const ValueKey('check')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ann-popup')), findsOneWidget);
      expect(find.text('ประชุมใหญ่วันศุกร์'), findsOneWidget);
      expect(find.byKey(const ValueKey('ann-popup-link')), findsNothing, reason: 'no link');
      await tester.tap(find.byKey(const ValueKey('ann-popup-ack')));
      await tester.pumpAndSettle();
      expect(find.text('ปิดระบบคืนนี้'), findsOneWidget, reason: 'next one');
      await tester.tap(find.byKey(const ValueKey('ann-popup-ack')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ann-popup')), findsNothing);
      expect(callCount(api, 'POST /api/announcements/11/popup-seen'), 1);
      expect(callCount(api, 'POST /api/announcements/12/popup-seen'), 1);
      final seen = api.calls.firstWhere((c) => c.path == '/api/announcements/11/popup-seen');
      expect((seen.data as Map)['channel'], 'app');
      final list = api.calls.firstWhere((c) => c.path == '/api/announcements/popups');
      expect(list.queryParameters['channel'], 'app');

      // Same ids again in this run → not shown twice.
      await tester.tap(find.byKey(const ValueKey('check')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ann-popup')), findsNothing);
    });

    testWidgets('"เปิดลิงก์" opens an https link outside the app', (tester) async {
      final opened = <Uri>[];
      pushStoreLauncher = (uri) async {
        opened.add(uri);
        return true;
      };
      addTearDown(() => pushStoreLauncher = (uri) async => false);
      await pumpProfilePage(tester, const _PopupHost(), {
        'GET /api/announcements/popups': {
          'list': [
            {'id': 21, 'title': 'แบบสอบถาม', 'body': 'ช่วยตอบหน่อย', 'link_url': 'https://forms.example.com/a'},
          ],
        },
        'POST /api/announcements/21/popup-seen': {'seen': true},
      });
      await tester.tap(find.byKey(const ValueKey('check')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ann-popup-link')));
      await tester.pumpAndSettle();
      expect(opened.single.toString(), 'https://forms.example.com/a');
    });

    testWidgets('older server (no popups endpoint) → nothing, no error', (tester) async {
      await pumpProfilePage(tester, const _PopupHost(), {});
      await tester.tap(find.byKey(const ValueKey('check')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('ann-popup')), findsNothing);
    });
  });

  testWidgets('reader shows "เปิดลิงก์" when the announcement has a link', (tester) async {
    final opened = <Uri>[];
    pushStoreLauncher = (uri) async {
      opened.add(uri);
      return true;
    };
    addTearDown(() => pushStoreLauncher = (uri) async => false);
    await pumpProfilePage(tester, const AnnouncementScreen(id: '31'), {
      'GET /api/announcements/31': {'id': 31, 'title': 'คู่มือใหม่', 'body': 'อ่านได้ที่ลิงก์', 'link_url': 'https://docs.example.com/m'},
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ann-link')));
    await tester.pumpAndSettle();
    expect(opened.single.host, 'docs.example.com');
  });
}
