// Every link a NEXTX notification can carry must open a real page in the app
// (not the "route not found" screen) when its push is tapped.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/app_router.dart';
import 'package:nextx_mobile/core/navigation/push_tap.dart';

/// (push data) as the backend sends it: url / id / extra.
const _links = <List<String>>[
  ['/camp?room=7&mid=56&panel=thread&thread=55', '7', '56'],
  ['/camp?room=2', '2', ''],
  ['/camp', '', ''],
  ['/camp/r/12-general/m/5?thread=3', '', ''],
  ['/camp?view=canvases&canvas=4&m=1', '', ''],
  ['/notifications', '', ''],
  ['/modules/lead/999999', '', ''],
  ['/modules/lead/view/7', '', ''],
  ['/modules/lead?open=1', '1', ''],
  ['/modules/lead?open=5&section=overview', '5', ''],
  ['/modules/case?open=30', '30', ''],
  ['/modules/case/view/95', '95', ''],
  ['/modules/case/1', '', ''],
  ['/modules/case?id=54', '', ''],
  ['/modules/case?filter_source_system=mailbox', '75', '{"source_system":"mailbox","filter":"mailbox_recent"}'],
  ['/modules/job/view/7', '7', 'job_forward'],
  ['/modules/quotation/view/7', '7', 'quotation_approval'],
  ['/modules/activity/view/3130', '3130', 'activity_approval_result'],
  ['/modules/deal/view/3', '3', ''],
  ['/modules/account/view/3', '3', ''],
  ['/modules/contact/view/3', '3', ''],
  ['/modules/job/view/9?section=review', '9', 'review_low_score'],
  ['/modules/service_contract?open=4', '4', ''],
  ['/approvals', '3130', 'activity_approval'],
  ['/calendar?open=4', '4', ''],
  ['/calendar?show_person=55', '55', ''],
  ['/calendar/calendar-sync?id=1', '1', ''],
  ['/workspace', '', 'digest:overdue'],
  ['/workspace/EA49862-1', '', ''],
  ['/workspace/AB-1', '', ''],
  ['/workspace/all-space?share=3', '', ''],
  ['/call-log?open=9', '9', ''],
  ['/call-log?tab=target', '', ''],
  ['/settings/comm-ai', '', 'comm_ai_health'],
  ['/ai-minutes/1', '', ''],
  ['/ai/notebook/9', '9', ''],
  ['/ai?c=1', '', ''],
  ['/ai/agent', '', ''],
  ['/comm-ai/history?call=1', '', ''],
  ['/commercial-store/orders/5', '5', ''],
  ['/announcements/7', '7', ''],
  ['/hr/points', '', ''],
  ['/hr/leave?open=3', '3', 'leave_request'],
  ['/hr/leave-management?open=3', '3', 'leave_result'],
  ['/hr/attendance', '', ''],
  ['/customize-reports/delivery-history', '', ''],
  ['/analytics-reports/report/3', '', ''],
  ['/mailbox', '', ''],
  ['/settings/lead-scoring', '', ''],
  ['/settings/business', '', ''],
  ['/business/4', '', ''],
  ['/home', '', ''],
  ['/', '', ''],
  ['/community-chat?room=12', '', ''],
  ['/community-chat', '', ''],
  ['/chat', '', ''],
  ['/chat/5', '', ''],
];

void main() {
  testWidgets('every notification link opens a real page', (tester) async {
    SharedPreferences.setMockInitialValues({'getting_started_done': true});
    FlutterSecureStorage.setMockInitialValues({});
    final config = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    final router = createAppRouter(config);
    final bad = <String>[];
    for (final l in _links) {
      final tap = pushTapFromData({'type': 'notification', 'url': l[0], 'link_path': l[0], 'id': l[1], 'link_id': l[1], 'extra': l[2]});
      final loc = tap.location;
      if (loc == null || loc.isEmpty) {
        bad.add('${l[0]} → (nothing)');
        continue;
      }
      final m = router.configuration.findMatch(Uri.parse(loc));
      final last = m.isEmpty ? null : m.last.matchedLocation;
      debugPrint('${l[0]}  →  $loc  ${m.isError ? 'NOT FOUND' : '[$last]'}');
      if (m.isError) bad.add('${l[0]} → $loc');
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
    // Let AppConfig's start-up timers finish.
    await tester.pump(const Duration(minutes: 2));
  });

  // The record itself, not its list.
  test('record links open the record', () {
    String? loc(Map<String, dynamic> d) => pushTapFromData(d).location;
    expect(loc({'url': '/modules/case?id=54'}), '/crm/case/54');
    expect(loc({'url': '/modules/case?open=30', 'id': '30'}), '/crm/case/30');
    expect(loc({'url': '/modules/job/view/7', 'id': '7', 'extra': 'job_forward'}), '/fsm/job/7?tab=summary');
    expect(loc({'url': '/chat/5'}), '/camp/5');
    expect(loc({'url': '/camp/8'}), '/camp/8');
    // Every team chat link opens Camp: the room, the canvas, else Camp itself.
    expect(loc({'url': '/camp'}), '/camp');
    expect(loc({'url': '/community-chat'}), '/camp');
    expect(loc({'url': '/chat'}), '/camp');
    expect(loc({'url': '/community-chat?room=12&mid=3', 'id': '12'}), '/camp/12?mid=3');
    expect(loc({'url': '/chat/5?mid=8&thread=2'}), '/camp/5?mid=8&thread=2');
    expect(loc({'url': '/camp?view=canvases&canvas=4&m=1'}), '/camp/canvas/4');
    expect(loc({'url': '/camp?view=canvases&canvas_link=tok&m=1'}), '/camp');
    expect(loc({'url': '/camp?join=abc'}), '/camp/join/abc');
    expect(loc({'url': '/home'}), '/main');
    // Relay services: the data wrapped in `data` / `payload` (map or JSON text).
    expect(loc({'data': '{"url":"/modules/lead/view/7","id":"7"}'}), '/crm/lead/7');
    expect(loc({'payload': {'link_path': '/modules/case/view/9'}}), '/crm/case/9');
    // The link under another key, or as a full web address.
    expect(loc({'link': '/modules/quotation/view/3'}), '/crm/quotation/3');
    expect(loc({'click_action': 'FLUTTER_NOTIFICATION_CLICK', 'deeplink': '/calendar?open=4'}), '/calendar/4');
    expect(loc({'url': 'https://moainext.com/modules/case/view/12?section=comments'}), '/crm/case/12?tab=comments');
    // An app update keeps its store link.
    final up = pushTapFromData({'event': 'app_update', 'url': 'https://play.google.com/store/apps/details?id=x'}, ios: false);
    expect(up.storeUrl, 'https://play.google.com/store/apps/details?id=x');
  });
}
