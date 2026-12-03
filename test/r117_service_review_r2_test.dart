// r117 — Case & Job review round 2: question switches on the on-site form,
// list stars, team summary / my score, overdue follow-ups, follow-up case and
// review deep links.
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/review/review_queue_screen.dart';
import 'package:nextx_mobile/services/api_client.dart';
import 'package:nextx_mobile/widgets/nx_entity_row.dart';
import 'package:nextx_mobile/widgets/review/follow_up_sheet.dart';
import 'package:nextx_mobile/widgets/review/onsite_review_page.dart';
import 'package:nextx_mobile/widgets/review/review_common.dart';
import 'package:nextx_mobile/widgets/review/review_stats_cards.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';

ApiClient _client(FakeNextxAdapter a) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
  dio.httpClientAdapter = a;
  return ApiClient(dio: dio);
}

/// Round-2 config; [over] replaces keys.
Map<String, dynamic> _config([Map<String, dynamic> over = const {}]) => {
      'questions': {
        'aspects': {'enabled': true},
        'tags': {'enabled': true},
        'comment': {'enabled': true, 'mode': 'below', 'below': 3, 'label': ''},
        'nps': {'enabled': true},
        'contact_request': {'enabled': true},
        'reviewer_name': {'enabled': true},
      },
      'aspects': [
        {'key': 'punctuality', 'label': 'ตรงเวลา'},
      ],
      'tags_good': ['สุภาพ'],
      'tags_bad': ['มาช้า'],
      'nps': true,
      'comment': true,
      'comment_label': '',
      'comment_required_below': 3,
      'contact_request': true,
      'reviewer_name': true,
      'thanks_text': 'ขอบคุณ',
      'privacy_text': '',
      'enabled': true,
      'low_threshold': 2,
      ...over,
    };

/// "Simple" form: only the stars and a comment.
Map<String, dynamic> _simple([Map<String, dynamic> over = const {}]) => _config({
      'aspects': <Object>[],
      'tags_good': <Object>[],
      'tags_bad': <Object>[],
      'nps': false,
      'contact_request': false,
      'reviewer_name': false,
      ...over,
    });

ReviewRecordData _data(Map<String, dynamic> config) => ReviewRecordData.fromJson({
      'record': {'module': 'job', 'id': 9, 'no': 'JOB-9', 'name': 'ล้างแอร์', 'customer_name': 'คุณสมชาย'},
      'config': config,
    });

Future<void> _pump(WidgetTester tester, Widget child, {AppConfig? config}) async {
  tester.view.physicalSize = const Size(390, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final app = MaterialApp(home: Scaffold(body: child));
  await tester.pumpWidget(config == null ? app : ChangeNotifierProvider.value(value: config, child: app));
  await tester.pump();
}

Future<Map<String, dynamic>?> _submitWith(WidgetTester tester, ReviewRecordData d, {required int stars, String? comment}) async {
  Map<String, dynamic>? sent;
  await _pump(
    tester,
    OnsiteReviewPage(
      module: 'job',
      id: '9',
      data: d,
      submit: (b) async {
        sent = b;
        return ServiceReview.fromJson({...b, 'status': 'submitted'});
      },
    ),
  );
  await tester.tap(find.byKey(ValueKey('onsite-star-$stars')));
  await tester.pump();
  if (comment != null) await tester.enterText(find.byKey(const ValueKey('onsite-comment')), comment);
  await tester.tap(find.byKey(const ValueKey('onsite-submit')));
  await tester.pumpAndSettle();
  return sent;
}

void main() {
  group('config switches', () {
    test('missing round-2 keys = everything on (older backend)', () {
      final c = ReviewConfig.fromJson({'aspects': <Object>[], 'nps': false, 'comment_required_below': 3});
      expect(c.comment, isTrue);
      expect(c.contactRequest, isTrue);
      expect(c.reviewerName, isTrue);
      expect(c.commentLabel, '');
      expect(c.privacyText, '');
      expect(c.commentRequiredFor(2), isTrue);
      expect(c.commentRequiredFor(3), isFalse);
    });

    test('flat flags win; questions.* is the fallback; comment off → never required', () {
      final off = ReviewConfig.fromJson(_config({'comment': false, 'contact_request': 0, 'reviewer_name': 'false'}));
      expect(off.comment, isFalse);
      expect(off.commentRequiredBelow, 0);
      expect(off.commentRequiredFor(1), isFalse);
      expect(off.contactRequest, isFalse);
      expect(off.reviewerName, isFalse);

      final q = ReviewConfig.fromJson({
        'questions': {
          'comment': {'enabled': true, 'mode': 'always', 'label': 'เล่าให้ฟัง'},
          'reviewer_name': {'enabled': false},
        },
      });
      expect(q.commentAlways, isTrue);
      expect(q.commentLabel, 'เล่าให้ฟัง');
      expect(q.reviewerName, isFalse);
      expect(q.contactRequest, isTrue);
    });

    test('validation: strictly below the threshold; 6 = always; off = never', () {
      expect(onsiteReviewError(score: 2, comment: '', commentRequiredBelow: 3), 'กรุณาบอกเหตุผลเพิ่มเติม');
      expect(onsiteReviewError(score: 3, comment: '', commentRequiredBelow: 3), isNull);
      expect(onsiteReviewError(score: 5, comment: '', commentRequiredBelow: 6), 'กรุณากรอกความคิดเห็น');
      expect(onsiteReviewError(score: 5, comment: 'ดี', commentRequiredBelow: 6), isNull);
      expect(onsiteReviewError(score: 1, comment: '', commentRequiredBelow: 0), isNull);
      expect(onsiteReviewError(score: 1, comment: '', commentRequiredBelow: 6, commentEnabled: false), isNull);
      expect(onsiteReviewError(score: 0, comment: '', commentRequiredBelow: 6), 'กรุณาเลือกคะแนน');
    });
  });

  group('OnsiteReviewPage with switches', () {
    testWidgets('contact / name / comment hidden when switched off; body leaves them out', (tester) async {
      final sent = await _submitWith(tester, _data(_simple({'comment': false})), stars: 1);
      expect(sent, isNotNull, reason: 'no comment box → no comment required even at 1 star');
      expect(sent!['comment'], '');
      expect(sent['contact_request'], isFalse);
      expect(sent.containsKey('reviewer_name'), isFalse);
      expect(sent.containsKey('nps'), isFalse);
    });

    testWidgets('simple form shows only stars and comment', (tester) async {
      await _pump(tester, OnsiteReviewPage(module: 'job', id: '9', data: _data(_simple()), submit: (b) async => ServiceReview.fromJson(b)));
      await tester.tap(find.byKey(const ValueKey('onsite-star-2')));
      await tester.pump();
      expect(find.byKey(const ValueKey('onsite-comment')), findsOneWidget);
      expect(find.byKey(const ValueKey('onsite-contact')), findsNothing);
      expect(find.byKey(const ValueKey('onsite-name')), findsNothing);
      expect(find.byKey(const ValueKey('onsite-nps-6')), findsNothing);
      expect(find.text('ตรงเวลา'), findsNothing);
      expect(find.text('มาช้า'), findsNothing);
      expect(find.byKey(const ValueKey('onsite-privacy')), findsNothing);
    });

    testWidgets('comment always required: hint before a score, error at 5 stars', (tester) async {
      final d = _data(_simple({'comment_required_below': 6}));
      Map<String, dynamic>? sent;
      await _pump(tester, OnsiteReviewPage(module: 'job', id: '9', data: d, submit: (b) async {
        sent = b;
        return ServiceReview.fromJson({...b, 'status': 'submitted'});
      }));
      expect(find.text('บอกเราเพิ่มเติม (จำเป็น)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('onsite-star-5')));
      await tester.tap(find.byKey(const ValueKey('onsite-submit')));
      await tester.pump();
      expect(find.text('กรุณากรอกความคิดเห็น'), findsOneWidget);
      expect(sent, isNull);
      await tester.enterText(find.byKey(const ValueKey('onsite-comment')), 'บริการดีมาก');
      await tester.tap(find.byKey(const ValueKey('onsite-submit')));
      await tester.pumpAndSettle();
      expect(sent!['comment'], 'บริการดีมาก');
      expect(find.byKey(const ValueKey('onsite-thanks')), findsOneWidget);
    });

    testWidgets('comment_label replaces the title; privacy text under the button', (tester) async {
      final d = _data(_config({'comment_label': 'อยากบอกอะไรช่างของเรา', 'privacy_text': 'ข้อมูลที่ท่านให้จะใช้เพื่อปรับปรุงบริการเท่านั้น'}));
      await _pump(tester, OnsiteReviewPage(module: 'job', id: '9', data: d, submit: (b) async => ServiceReview.fromJson(b)));
      expect(find.text('อยากบอกอะไรช่างของเรา'), findsOneWidget);
      expect(find.text('ความคิดเห็นเพิ่มเติม'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('onsite-star-1')));
      await tester.pump();
      expect(find.text('อยากบอกอะไรช่างของเรา (จำเป็น)'), findsOneWidget);
      expect(find.byKey(const ValueKey('onsite-privacy')), findsOneWidget);
      expect(find.text('ข้อมูลที่ท่านให้จะใช้เพื่อปรับปรุงบริการเท่านั้น'), findsOneWidget);
      // Contact / name stay on (default).
      expect(find.byKey(const ValueKey('onsite-contact')), findsOneWidget);
      expect(find.byKey(const ValueKey('onsite-name')), findsOneWidget);
    });
  });

  group('list stars', () {
    test('scores: one batched call, ids joined, missing id = no review', () async {
      final a = FakeNextxAdapter({
        'GET /api/service-review/scores/case': {
          '1': {'score': 5, 'follow_up_status': null, 'follow_up_overdue': false, 'submitted_at': '2026-12-01T10:00:00Z'},
          '3': {'score': 2, 'follow_up_status': 'open', 'follow_up_overdue': true},
        },
      });
      final m = await _client(a).getReviewScores('case', ['1', '2', '3']);
      expect(a.calls, hasLength(1));
      expect(a.calls.single.queryParameters, {'ids': '1,2,3'});
      expect(m.keys, ['1', '3']);
      expect(m['3']!.followUpOverdue, isTrue);
      expect(m['3']!.followUpStatus, 'open');
      expect(await _client(a).getReviewScores('case', const []), isEmpty);
    });

    test('rows with their own review columns', () {
      expect(ReviewScoreBrief.fromRow({'review_score': null}), isNull);
      final b = ReviewScoreBrief.fromRow({'review_score': '2', 'review_follow_up': 'overdue'})!;
      expect(b.score, 2);
      expect(b.followUpOverdue, isTrue);
    });

    testWidgets('chip: score, low tint, overdue marker; on a list row', (tester) async {
      await _pump(
        tester,
        const Column(children: [
          NxEntityRow(title: 'CS-1', subtitle: 'เครื่องพิมพ์เสีย', accessory: ReviewScoreChip(key: ValueKey('chip-5'), score: 5)),
          NxEntityRow(title: 'CS-3', accessory: ReviewScoreChip(key: ValueKey('chip-2'), score: 2, overdue: true)),
        ]),
      );
      expect(find.descendant(of: find.byKey(const ValueKey('chip-5')), matching: find.text('5')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('chip-5')), matching: find.byKey(const ValueKey('review-score-overdue'))), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('chip-2')), matching: find.text('2')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('chip-2')), matching: find.byKey(const ValueKey('review-score-overdue'))), findsOneWidget);
      final low = tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('chip-2')), matching: find.text('2')));
      final high = tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('chip-5')), matching: find.text('5')));
      expect(low.style?.color, isNot(high.style?.color));
    });
  });

  group('stats cards', () {
    test('summary parses; NPS hidden when no module asks it', () async {
      final a = FakeNextxAdapter({
        'GET /api/service-review/summary': {
          'requested': 40,
          'submitted': 30,
          'response_rate': 75,
          'avg_score': 4.3,
          'csat_percent': 86.7,
          'nps': 42,
          'low_count': 3,
          'follow_up_open': 2,
          'follow_up_overdue': 1,
          'questions': {'nps': false, 'aspects': true},
        },
      });
      final s = await _client(a).getReviewSummary();
      expect(s.submitted, 30);
      expect(s.followUpOverdue, 1);
      expect(s.showNps, isFalse);
      expect(ReviewSummaryStats.fromJson({'nps': 10}).showNps, isTrue);
    });

    testWidgets('team card hides NPS when off; my score card only with reviews', (tester) async {
      await _pump(
        tester,
        Column(children: [
          ReviewTeamSummaryCard(stats: ReviewSummaryStats.fromJson({'submitted': 3, 'avg_score': 4, 'nps': 20, 'follow_up_overdue': 2, 'questions': {'nps': false}})),
        ]),
      );
      expect(find.byKey(const ValueKey('review-summary-nps')), findsNothing);
      expect(find.byKey(const ValueKey('review-summary-overdue')), findsOneWidget);

      await _pump(tester, ReviewTeamSummaryCard(stats: ReviewSummaryStats.fromJson({'submitted': 3, 'nps': 20, 'questions': {'nps': true}})));
      expect(find.byKey(const ValueKey('review-summary-nps')), findsOneWidget);
      expect(find.text('20'), findsOneWidget);

      expect(MyReviewScoreCard.hasData({'submitted': 0}), isFalse);
      expect(MyReviewScoreCard.hasData({'submitted': 4}), isTrue);
      var tapped = false;
      await _pump(tester, MyReviewScoreCard(stats: const {'avg_score': 4.5, 'submitted': 4, 'csat_percent': 75, 'low_count': 1}, onTap: () => tapped = true));
      expect(find.text('4.5'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('review-my-stats')));
      expect(tapped, isTrue);
    });
  });

  group('follow-up', () {
    test('review rows carry the due date and overdue flag', () {
      final r = ServiceReview.fromJson({'id': 41, 'follow_up_status': 'open', 'follow_up_due_at': '2026-12-02T10:00:00Z', 'follow_up_overdue': true});
      expect(r.followUpDueAt, '2026-12-02T10:00:00Z');
      expect(r.followUpOverdue, isTrue);
      expect(ServiceReview.fromJson({'id': 1}).followUpOverdue, isFalse);
    });

    testWidgets('queue: overdue tab asks view=overdue and rows show the badge', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final a = FakeNextxAdapter({
        'GET /api/service-review': {
          'items': [
            {'id': 41, 'module': 'job', 'record_id': 9, 'record_no': 'JOB-9', 'status': 'submitted', 'overall_score': 1, 'follow_up_status': 'open', 'follow_up_overdue': true},
          ],
          'total': 1,
        },
      });
      final config = AppConfig();
      config.apiClient.debugSetHttpAdapter(a);
      await _pump(tester, const ReviewQueueList(view: 'overdue'), config: config);
      await tester.pumpAndSettle();
      expect(a.calls.first.queryParameters['view'], 'overdue');
      expect(find.byKey(const ValueKey('review-queue-overdue-41')), findsOneWidget);
      expect(find.text('เกินกำหนด'), findsOneWidget);
      expect(kReviewQueueViews.map((v) => v.$1), contains('overdue'));
    });

    testWidgets('first tab: team summary on top (403 → hidden) and my score', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final a = FakeNextxAdapter(
        {
          'GET /api/service-review': {'items': <Object>[], 'total': 0},
          'GET /api/service-review/me': {'avg_score': 4.2, 'submitted': 5, 'csat_percent': 80, 'low_count': 0},
          'GET /api/service-review/summary': {'submitted': 9, 'requested': 12, 'avg_score': 4, 'questions': {'nps': true}},
        },
      );
      final config = AppConfig();
      config.apiClient.debugSetHttpAdapter(a);
      await _pump(tester, const ReviewQueueList(view: 'follow_up', showMine: true), config: config);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('review-team-summary')), findsOneWidget);
      expect(find.byKey(const ValueKey('review-my-stats')), findsOneWidget);

      final a2 = FakeNextxAdapter({...a.replies}, statusFor: {'GET /api/service-review/summary': 403}, errorsFor: {
        'GET /api/service-review/summary': {'error_code': 'FORBIDDEN', 'message': 'ไม่มีสิทธิ์'},
      });
      final config2 = AppConfig();
      config2.apiClient.debugSetHttpAdapter(a2);
      await _pump(tester, ReviewQueueList(key: UniqueKey(), view: 'follow_up', showMine: true), config: config2);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('review-team-summary')), findsNothing);
      expect(find.byKey(const ValueKey('review-my-stats')), findsOneWidget);
    });

    testWidgets('สร้างเคสติดตาม calls the API and shows the case number', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final a = FakeNextxAdapter({
        'POST /api/service-review/41/follow-up-case': {
          'case_id': 77,
          'case_no': 'CS26120300077',
          'review': {'id': 41, 'follow_up_status': 'in_progress', 'follow_up_note': 'สร้างเคสติดตาม CS26120300077'},
        },
      });
      final config = AppConfig();
      config.debugOverrideSession(const SessionState(accessToken: 't', userId: '2', businessId: '1', menusLoaded: true, menuKeys: ['case', 'job']));
      config.apiClient.debugSetHttpAdapter(a);
      final review = ServiceReview.fromJson({'id': 41, 'module': 'job', 'record_id': 9, 'record_no': 'JOB-9', 'overall_score': 1, 'follow_up_status': 'open', 'follow_up_overdue': true, 'follow_up_due_at': '2026-12-02 10:00:00'});
      ServiceReview? popped;
      await _pump(
        tester,
        Builder(builder: (ctx) => TextButton(onPressed: () async => popped = await showFollowUpSheet(ctx, review: review), child: const Text('open'))),
        config: config,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('follow-up-overdue')), findsOneWidget);
      expect(find.byKey(const ValueKey('follow-up-due')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('follow-up-create-case')));
      await tester.tap(find.byKey(const ValueKey('follow-up-create-case')));
      await tester.pumpAndSettle();
      expect(a.callKeys, contains('POST /api/service-review/41/follow-up-case'));
      expect(find.text('สร้างเคสติดตาม CS26120300077 แล้ว'), findsOneWidget);
      expect(find.text('เปิด'), findsOneWidget);
      expect(popped?.followUpStatus, 'in_progress');
    });

    testWidgets('no case menu: the 403 message is shown', (tester) async {
      final review = ServiceReview.fromJson({'id': 41, 'overall_score': 1, 'follow_up_status': 'open'});
      await _pump(
        tester,
        SingleChildScrollView(
          child: FollowUpSheet(review: review, createCase: (_) async => throw ApiEnvelopeException(403, 'FORBIDDEN', 'ไม่มีสิทธิ์สร้างเคส')),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('follow-up-create-case')));
      await tester.pumpAndSettle();
      expect(find.text('ไม่มีสิทธิ์สร้างเคส'), findsOneWidget);
    });
  });

  group('deep links', () {
    test('review notifications open the record on its review section', () {
      expect(notificationItemRoute({'link_path': '/modules/job/view/9?section=review', 'meta': {'kind': 'review_overdue'}}), '/fsm/job/9?tab=review');
      expect(notificationItemRoute({'link_path': '/modules/case/view/5?section=review', 'meta': {'kind': 'review_low_score'}}), '/crm/case/5?tab=review');
      // Older link without the query: the kind alone is enough.
      expect(notificationItemRoute({'link_path': '/modules/case/view/5', 'meta': {'kind': 'review_qa_fix'}}), '/crm/case/5?tab=review');
      expect(notificationDeepLink('/modules/job/view/9?section=review'), '/fsm/job/9?tab=review');
      // Push data with meta as a JSON string.
      expect(notificationDeepLinkFromData({'url': '/modules/job/view/9', 'link_id': '9', 'meta': '{"kind":"review_overdue","tab":"review"}'}), '/fsm/job/9?tab=review');
    });
  });
}
