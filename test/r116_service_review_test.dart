// r116 — Case & Job review: API models, star rating, review card, on-site
// score validation, internal QA result, queue entry and push routes.
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/menu_groups.dart';
import 'package:nextx_mobile/core/navigation/app_routes.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/core/navigation/route_access.dart';
import 'package:nextx_mobile/services/api_client.dart';
import 'package:nextx_mobile/widgets/review/follow_up_sheet.dart';
import 'package:nextx_mobile/widgets/review/internal_review_sheet.dart';
import 'package:nextx_mobile/widgets/review/nx_star_rating.dart';
import 'package:nextx_mobile/widgets/review/onsite_review_page.dart';
import 'package:nextx_mobile/widgets/review/review_summary_section.dart';

import 'support/fake_api.dart';

ApiClient _client(FakeNextxAdapter a) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
  dio.httpClientAdapter = a;
  return ApiClient(dio: dio);
}

const _config = {
  'aspects': [
    {'key': 'punctual', 'label': 'ตรงเวลา'},
    {'key': 'quality', 'label': 'คุณภาพงาน'},
  ],
  'tags_good': ['สุภาพ', 'รวดเร็ว'],
  'tags_bad': ['มาช้า', 'งานไม่เรียบร้อย'],
  'nps': true,
  'comment_required_below': 3,
  'thanks_text': 'ขอบคุณที่ใช้บริการ',
  'google_review_url': '',
  'enabled': true,
  'channels': {'email': true, 'line': true, 'omni': false},
  'low_threshold': 3,
  'qa': {
    'enabled': true,
    'checklist': ['แต่งกายเรียบร้อย', 'ทำความสะอาดหน้างาน', 'ถ่ายรูปก่อน-หลัง'],
    'reviewer_user_ids': [2],
    'sample_percent': 20,
  },
  'onsite_after_sign': true,
};

Map<String, dynamic> _recordJson({Map<String, dynamic>? latestCustomer, Map<String, dynamic>? pending, Map<String, dynamic>? internal, bool canQa = true}) => {
      'record': {
        'module': 'job',
        'id': 9,
        'no': 'JOB-9',
        'name': 'ล้างแอร์',
        'status': 'Completed',
        'customer_name': 'คุณสมชาย',
        'customer_email': 'somchai@example.com',
        'has_contact': false,
      },
      'config': _config,
      'latest_customer': latestCustomer,
      'pending_request': pending,
      'latest_internal': internal,
      'internal_pending': internal == null,
      'can_qa': canQa,
      'items': [?latestCustomer, ?internal],
    };

const _lowReview = {
  'id': 41,
  'module': 'job',
  'record_id': 9,
  'round': 1,
  'type': 'customer',
  'channel': 'email',
  'status': 'submitted',
  'overall_score': 2,
  'nps': 4,
  'aspects': {'punctual': 1, 'quality': '3'},
  'tags': ['มาช้า'],
  'comment': 'ช่างมาช้ากว่านัดหนึ่งชั่วโมง',
  'contact_request': 1,
  'reviewer_name': 'คุณสมชาย',
  'follow_up_status': 'open',
  'follow_up_note': null,
  'submitted_at': '2026-12-01 10:30:00',
  'createdtime': '2026-11-30 09:00:00',
};

Future<void> _pumpApp(WidgetTester tester, Widget child, {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  await tester.pump();
}

void main() {
  group('review_api models', () {
    test('record data parses config, reviews and makes the link absolute', () async {
      final a = FakeNextxAdapter({
        'GET /api/service-review/record/job/9': _recordJson(
          latestCustomer: _lowReview,
          pending: {'id': 42, 'status': 'requested', 'channel': 'line', 'url': '/public/review/abc123', 'token': 'abc123'},
        ),
      });
      final d = await _client(a).getRecordReview('job', '9');
      expect(d.record.no, 'JOB-9');
      expect(d.record.id, '9');
      expect(d.record.customerEmail, 'somchai@example.com');
      expect(d.config.aspects.map((x) => x.label), ['ตรงเวลา', 'คุณภาพงาน']);
      expect(d.config.qaEnabled, isTrue);
      expect(d.config.qaChecklist, hasLength(3));
      expect(d.config.channel('omni'), isFalse);
      expect(d.config.onsiteAfterSign, isTrue);
      expect(d.config.tagsFor(5), ['สุภาพ', 'รวดเร็ว']);
      expect(d.config.tagsFor(3), ['มาช้า', 'งานไม่เรียบร้อย']);
      final c = d.latestCustomer!;
      expect(d.customerSubmitted, isTrue);
      expect(c.overallScore, 2);
      expect(c.aspects, {'punctual': 1, 'quality': 3});
      expect(c.contactRequest, isTrue);
      expect(c.needsFollowUp, isTrue);
      expect(c.followUpNote, '');
      expect(d.pendingRequest!.url, 'https://example.test/public/review/abc123');
      expect(d.canQa, isTrue);
      expect(d.items, hasLength(1));
    });

    test('request sends channels + email and parses delivery', () async {
      final a = FakeNextxAdapter({
        'POST /api/service-review/record/case/5/request': {
          'review': {'id': 7, 'status': 'requested'},
          'url': '/public/review/tok',
          'token': 'tok',
          'delivery': {
            'sent': ['email'],
            'failed': [
              {'channel': 'line', 'reason': 'no_contact'},
            ],
          },
        },
      });
      final r = await _client(a).requestReview('case', '5', channels: ['email', 'line'], email: ' a@b.co ');
      expect(a.calls.single.data, {'channels': ['email', 'line'], 'email': 'a@b.co'});
      expect(r.url, 'https://example.test/public/review/tok');
      expect(r.sent, ['email']);
      expect(r.failed.single.channel, 'line');
      expect(r.failed.single.reason, 'no_contact');
      expect(r.alreadySubmitted, isFalse);
    });

    test('staff score / internal / follow-up / queue bodies', () async {
      final a = FakeNextxAdapter({
        'POST /api/service-review/record/job/9/staff-score': {..._lowReview, 'channel': 'onsite'},
        'POST /api/service-review/record/job/9/internal': {'id': 50, 'type': 'internal', 'qa_result': 'fix', 'qa_score': 66.7},
        'PATCH /api/service-review/41/follow-up': {..._lowReview, 'follow_up_status': 'done', 'follow_up_note': 'โทรขอโทษแล้ว'},
        'GET /api/service-review': {
          'items': [
            {..._lowReview, 'record_no': 'JOB-9', 'record_name': 'ล้างแอร์'},
          ],
          'total': 1,
          'page': 1,
          'limit': 30,
        },
      });
      final api = _client(a);
      final s = await api.submitStaffScore('job', '9', overallScore: 5, aspects: {'quality': 5}, tags: ['สุภาพ'], comment: ' ดี ', contactRequest: false, reviewerName: 'ลูกค้า');
      expect(s.channel, 'onsite');
      expect(a.calls.last.data, {
        'overall_score': 5,
        'aspects': {'quality': 5},
        'tags': ['สุภาพ'],
        'comment': 'ดี',
        'contact_request': false,
        'reviewer_name': 'ลูกค้า',
        'channel': 'onsite',
      });
      final i = await api.submitInternalReview('job', '9', checklist: const [ReviewCheck(label: 'A', result: 'fail', note: 'x')]);
      expect(i.isInternal, isTrue);
      expect(i.qaResult, 'fix');
      expect(a.calls.last.data, {
        'checklist': [
          {'label': 'A', 'result': 'fail', 'note': 'x'},
        ],
      });
      final f = await api.updateReviewFollowUp(41, status: 'done', note: 'โทรขอโทษแล้ว');
      expect(f.followUpStatus, 'done');
      expect(f.needsFollowUp, isFalse);
      final q = await api.getReviewQueue(view: 'follow_up', module: 'job');
      expect(a.calls.last.queryParameters, {'view': 'follow_up', 'module': 'job', 'page': 1, 'limit': 30});
      expect(q.items.single.recordNo, 'JOB-9');
      expect(q.total, 1);
    });

    test('envelope round-trip through JSON keeps types loose', () {
      final r = ServiceReview.fromJson(jsonDecode(jsonEncode({'overall_score': '4', 'contact_request': 'false', 'tags': null, 'checklist': [{'label': 'x', 'result': 'weird'}]})) as Map<String, dynamic>);
      expect(r.overallScore, 4);
      expect(r.contactRequest, isFalse);
      expect(r.tags, isEmpty);
      expect(r.checklist.single.result, 'na');
      expect(r.type, 'customer');
    });

    test('internal review score: % of applicable lines, any fail → fix', () {
      expect(internalReviewScore(const []), (percent: 100, result: 'pass'));
      expect(
        internalReviewScore(const [ReviewCheck(label: 'a'), ReviewCheck(label: 'b'), ReviewCheck(label: 'c', result: 'na')]),
        (percent: 100, result: 'pass'),
      );
      expect(
        internalReviewScore(const [ReviewCheck(label: 'a'), ReviewCheck(label: 'b', result: 'fail'), ReviewCheck(label: 'c')]),
        (percent: 67, result: 'fix'),
      );
      expect(internalReviewScore(const [ReviewCheck(label: 'a', result: 'na')]).percent, 100);
    });

    test('on-site validation and follow-up note rule', () {
      expect(onsiteReviewError(score: 0, comment: '', commentRequiredBelow: 3), 'กรุณาเลือกคะแนน');
      expect(onsiteReviewError(score: 2, comment: '  ', commentRequiredBelow: 3), 'กรุณาบอกเหตุผลเพิ่มเติม');
      expect(onsiteReviewError(score: 2, comment: 'ช้า', commentRequiredBelow: 3), isNull);
      expect(onsiteReviewError(score: 3, comment: '', commentRequiredBelow: 3), isNull);
      expect(followUpError('done', ''), isNotNull);
      expect(followUpError('in_progress', ''), isNull);
    });
  });

  group('NxStarRating', () {
    testWidgets('tap sets the value; read-only has no tap targets', (tester) async {
      var v = 0;
      await _pumpApp(tester, StatefulBuilder(builder: (c, set) => NxStarRating(value: v, onChanged: (x) => set(() => v = x))));
      await tester.tap(find.byKey(const ValueKey('star-4')));
      await tester.pump();
      expect(v, 4);
      await tester.tap(find.byKey(const ValueKey('star-1')));
      await tester.pump();
      expect(v, 1);

      await _pumpApp(tester, const NxStarRating(value: 3, size: 20));
      expect(find.byKey(const ValueKey('star-1')), findsNothing);
      expect(find.byType(InkResponse), findsNothing);
      expect(tester.getSize(find.byType(NxStarRating)).height, 20);
    });

    test('score labels', () {
      expect(reviewScoreLabel(1), 'แย่มาก');
      expect(reviewScoreLabel(5), 'ดีมาก');
      expect(reviewScoreLabel(null), 'ยังไม่ให้คะแนน');
    });
  });

  group('ReviewSummarySection', () {
    testWidgets('low score with open follow-up: stars, aspects, tags, comment, chips, follow-up action', (tester) async {
      final d = ReviewRecordData.fromJson(_recordJson(latestCustomer: _lowReview, internal: {'id': 50, 'type': 'internal', 'status': 'submitted', 'qa_result': 'fix', 'qa_score': 66.7}));
      await _pumpApp(tester, SingleChildScrollView(child: ReviewSummarySection(module: 'job', id: '9', data: d)));
      expect(find.byKey(const ValueKey('review-customer')), findsOneWidget);
      expect(find.text('2/5'), findsOneWidget);
      expect(find.text('ไม่ค่อยดี'), findsOneWidget);
      expect(find.text('ตรงเวลา'), findsOneWidget);
      expect(find.text('มาช้า'), findsOneWidget);
      expect(find.textContaining('ช่างมาช้ากว่านัด'), findsOneWidget);
      expect(find.byKey(const ValueKey('review-contact')), findsOneWidget);
      expect(find.text('ติดตามผล: รอติดตาม'), findsOneWidget);
      expect(find.text('QA ต้องแก้ไข 67%'), findsOneWidget);
      expect(find.byKey(const ValueKey('review-followup')), findsOneWidget);
      expect(find.byKey(const ValueKey('review-internal')), findsOneWidget);
      // Already scored: no request / score buttons.
      expect(find.byKey(const ValueKey('review-request')), findsNothing);
      expect(find.byKey(const ValueKey('review-score')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('review-followup')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('follow-up-sheet')), findsOneWidget);
    });

    testWidgets('empty state offers ขอรีวิว + บันทึกคะแนน', (tester) async {
      final d = ReviewRecordData.fromJson(_recordJson(canQa: false));
      await _pumpApp(tester, SingleChildScrollView(child: ReviewSummarySection(module: 'case', id: '5', data: d)));
      expect(find.byKey(const ValueKey('review-empty')), findsOneWidget);
      expect(find.byKey(const ValueKey('review-request')), findsOneWidget);
      expect(find.text('ขอรีวิว'), findsOneWidget);
      expect(find.byKey(const ValueKey('review-score')), findsOneWidget);
      expect(find.byKey(const ValueKey('review-internal')), findsNothing); // can_qa false
      expect(find.byKey(const ValueKey('review-followup-chip')), findsNothing);
    });

    testWidgets('pending request shows the waiting box with copy link', (tester) async {
      final d = ReviewRecordData.fromJson(_recordJson(pending: {'id': 42, 'status': 'requested', 'channel': 'email', 'url': 'https://x.test/public/review/t'}));
      await _pumpApp(tester, SingleChildScrollView(child: ReviewSummarySection(module: 'job', id: '9', data: d)));
      expect(find.byKey(const ValueKey('review-pending')), findsOneWidget);
      expect(find.byKey(const ValueKey('review-copy-link')), findsOneWidget);
      expect(find.text('ส่งอีกครั้ง'), findsOneWidget);
    });

    testWidgets('reviews turned off and nothing recorded → hidden', (tester) async {
      final j = _recordJson();
      j['config'] = {..._config, 'enabled': false};
      await _pumpApp(tester, ReviewSummarySection(module: 'job', id: '9', data: ReviewRecordData.fromJson(j)));
      expect(find.byKey(const ValueKey('review-summary')), findsNothing);
    });
  });

  group('OnsiteReviewPage', () {
    testWidgets('comment required below the threshold; then submits and thanks', (tester) async {
      final d = ReviewRecordData.fromJson(_recordJson());
      Map<String, dynamic>? sent;
      await _pumpApp(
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
      // No score yet.
      await tester.tap(find.byKey(const ValueKey('onsite-submit')));
      await tester.pump();
      expect(find.byKey(const ValueKey('onsite-score-error')), findsOneWidget);
      expect(sent, isNull);

      // 2 stars → bad tags, comment required.
      await tester.tap(find.byKey(const ValueKey('onsite-star-2')));
      await tester.pump();
      expect(find.text('งานไม่เรียบร้อย'), findsOneWidget);
      expect(find.text('สุภาพ'), findsNothing);
      expect(find.text('บอกเราเพิ่มเติม (จำเป็น)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('onsite-submit')));
      await tester.pump();
      expect(find.text('กรุณาบอกเหตุผลเพิ่มเติม'), findsOneWidget);
      expect(sent, isNull);

      await tester.tap(find.byKey(const ValueKey('onsite-tag-มาช้า')));
      await tester.enterText(find.byKey(const ValueKey('onsite-comment')), 'มาช้า');
      await tester.ensureVisible(find.byKey(const ValueKey('onsite-nps-6')));
      await tester.tap(find.byKey(const ValueKey('onsite-nps-6')));
      await tester.ensureVisible(find.byKey(const ValueKey('onsite-contact')));
      await tester.tap(find.byKey(const ValueKey('onsite-contact')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('onsite-submit')));
      await tester.pumpAndSettle();
      expect(sent, isNotNull);
      expect(sent!['overall_score'], 2);
      expect(sent!['tags'], ['มาช้า']);
      expect(sent!['comment'], 'มาช้า');
      expect(sent!['nps'], 6);
      expect(sent!['contact_request'], isTrue);
      expect(sent!['reviewer_name'], 'คุณสมชาย');
      expect(sent!['channel'], 'onsite');
      expect(find.byKey(const ValueKey('onsite-thanks')), findsOneWidget);
      expect(find.text('ขอบคุณที่ใช้บริการ'), findsOneWidget);
    });

    testWidgets('a high score needs no comment and shows the good tags', (tester) async {
      final d = ReviewRecordData.fromJson(_recordJson());
      var called = false;
      await _pumpApp(tester, OnsiteReviewPage(module: 'job', id: '9', data: d, submit: (b) async {
        called = true;
        return ServiceReview.fromJson({...b, 'status': 'submitted'});
      }));
      await tester.tap(find.byKey(const ValueKey('onsite-star-5')));
      await tester.pump();
      expect(find.text('สุภาพ'), findsOneWidget);
      expect(find.text('ความคิดเห็นเพิ่มเติม'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('onsite-submit')));
      await tester.pumpAndSettle();
      expect(called, isTrue);
    });
  });

  group('InternalReviewSheet', () {
    testWidgets('live score and result ผ่าน / ต้องแก้ไข with %', (tester) async {
      final d = ReviewRecordData.fromJson(_recordJson());
      List<ReviewCheck>? sent;
      await _pumpApp(
        tester,
        SingleChildScrollView(
          child: InternalReviewSheet(
            module: 'job',
            id: '9',
            data: d,
            submit: (checks, comment, result) async {
              sent = checks;
              return ServiceReview.fromJson({'id': 60, 'type': 'internal', 'status': 'submitted', 'checklist': [for (final c in checks) c.toJson()]});
            },
          ),
        ),
      );
      expect(find.text('ผ่าน 100%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('internal-1-fail')));
      await tester.pump();
      expect(find.text('ต้องแก้ไข 67%'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('internal-1-note')), 'ไม่ได้เก็บเศษ');
      await tester.tap(find.byKey(const ValueKey('internal-2-na')));
      await tester.pump();
      expect(find.text('ต้องแก้ไข 50%'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('internal-submit')));
      await tester.tap(find.byKey(const ValueKey('internal-submit')));
      await tester.pumpAndSettle();
      expect(sent!.map((c) => c.result), ['pass', 'fail', 'na']);
      expect(sent![1].note, 'ไม่ได้เก็บเศษ');
      expect(find.byKey(const ValueKey('internal-result')), findsOneWidget);
      expect(find.text('ต้องแก้ไข'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
    });

    testWidgets('server result wins; 403 message shown', (tester) async {
      final d = ReviewRecordData.fromJson(_recordJson(canQa: false));
      var fail = true;
      await _pumpApp(
        tester,
        SingleChildScrollView(
          child: InternalReviewSheet(
            module: 'job',
            id: '9',
            data: d,
            submit: (checks, comment, result) async {
              if (fail) throw ApiEnvelopeException(403, 'FORBIDDEN', 'คุณไม่ใช่ผู้ตรวจของงานนี้');
              return ServiceReview.fromJson({'id': 61, 'type': 'internal', 'qa_result': 'pass', 'qa_score': 100});
            },
          ),
        ),
      );
      await tester.ensureVisible(find.byKey(const ValueKey('internal-submit')));
      await tester.tap(find.byKey(const ValueKey('internal-submit')));
      await tester.pumpAndSettle();
      expect(find.text('คุณไม่ใช่ผู้ตรวจของงานนี้'), findsOneWidget);
      fail = false;
      await tester.tap(find.byKey(const ValueKey('internal-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('internal-result-label')), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
    });
  });

  group('entry points', () {
    test('menu item, route access and review push routes', () {
      final items = [for (final g in kMenuGroups) for (final s in g.sections) ...s.items];
      final item = items.firstWhere((i) => i.id == 'service-review');
      expect(item.route, AppRoutes.serviceReview);
      expect(requiredMenusFor(AppRoutes.serviceReview), containsAll(['case', 'job']));
      expect(notificationItemRoute({'link_path': '/modules/job/view/9', 'meta': {'kind': 'review_low_score'}}), startsWith('/fsm/job/9'));
      expect(notificationItemRoute({'link_path': '/modules/case/view/5', 'link_extra': 'review_qa_fix'}), startsWith('/crm/case/5'));
    });
  });
}
