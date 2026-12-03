part of 'api_client.dart';

/// Case & Job review (รีวิวบริการ) — NEXTX `/api/service-review/*`:
/// the customer's rating of a case / job (link sent by email / LINE / Omni,
/// or scored on site on the technician's phone), the team's follow-up of low
/// scores, and the internal QA checklist.
extension ReviewApi on ApiClient {
  static String _rec(String module, String id) => '/api/service-review/record/${Uri.encodeComponent(module)}/${Uri.encodeComponent(id)}';

  /// Everything the record page shows: record, config, latest reviews, history.
  Future<ReviewRecordData> getRecordReview(String module, String id) async =>
      ReviewRecordData.fromJson(_dataMap(await _send('GET', _rec(module, id))), absolute: absoluteUrl);

  /// Make (or reuse) the customer's review link and send it on [channels]
  /// (`email` / `line` / `omni`; empty = only the link).
  Future<ReviewRequestResult> requestReview(String module, String id, {List<String> channels = const [], String? email}) async {
    final d = _dataMap(await _send('POST', '${_rec(module, id)}/request', data: {
      'channels': channels,
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
    }));
    return ReviewRequestResult.fromJson(d, absolute: absoluteUrl);
  }

  /// Score given on the staff's phone (`channel` `onsite` = the customer
  /// tapped it, `staff` = typed in for them). 409 when already submitted.
  Future<ServiceReview> submitStaffScore(
    String module,
    String id, {
    required int overallScore,
    Map<String, int> aspects = const {},
    List<String> tags = const [],
    String comment = '',
    int? nps,
    bool contactRequest = false,
    String? reviewerName,
    String channel = 'onsite',
  }) async {
    return ServiceReview.fromJson(_dataMap(await _send('POST', '${_rec(module, id)}/staff-score', data: {
      'overall_score': overallScore,
      'aspects': aspects,
      'tags': tags,
      'comment': comment.trim(),
      'nps': ?nps,
      'contact_request': contactRequest,
      if (reviewerName != null && reviewerName.trim().isNotEmpty) 'reviewer_name': reviewerName.trim(),
      'channel': channel,
    })));
  }

  /// Internal QA review (403 when I am not a reviewer).
  Future<ServiceReview> submitInternalReview(String module, String id, {required List<ReviewCheck> checklist, String? comment, String? result}) async {
    return ServiceReview.fromJson(_dataMap(await _send('POST', '${_rec(module, id)}/internal', data: {
      'checklist': [for (final c in checklist) c.toJson()],
      if (comment != null && comment.trim().isNotEmpty) 'comment': comment.trim(),
      'result': ?result,
    })));
  }

  /// `open` | `in_progress` | `done` (done needs a [note]).
  Future<ServiceReview> updateReviewFollowUp(Object reviewId, {required String status, String note = ''}) async {
    return ServiceReview.fromJson(_dataMap(await _send('PATCH', '/api/service-review/$reviewId/follow-up', data: {
      'status': status,
      'note': note.trim(),
    })));
  }

  /// Open a new case for the complaint, linked to the review (needs the case
  /// menu: 403 otherwise). The review's follow-up note gets "สร้างเคสติดตาม …".
  Future<ReviewFollowUpCase> createReviewFollowUpCase(Object reviewId) async =>
      ReviewFollowUpCase.fromJson(_dataMap(await _send('POST', '/api/service-review/$reviewId/follow-up-case')));

  /// Latest customer score per record of a list page (`ids` ≤ 500): record id →
  /// score. A record without a review is missing from the map.
  Future<Map<String, ReviewScoreBrief>> getReviewScores(String module, List<String> ids) async {
    final clean = [for (final i in ids) if (i.trim().isNotEmpty) i.trim()];
    if (clean.isEmpty) return const {};
    final out = <String, ReviewScoreBrief>{};
    for (var i = 0; i < clean.length; i += 500) {
      final chunk = clean.sublist(i, i + 500 > clean.length ? clean.length : i + 500);
      final d = _dataMap(await _send('GET', '/api/service-review/scores/${Uri.encodeComponent(module)}', query: {'ids': chunk.join(',')}));
      for (final e in d.entries) {
        final m = asStringKeyedMap(e.value);
        if (m == null) continue;
        final b = ReviewScoreBrief.fromJson(m);
        if (b.score != null) out[e.key] = b;
      }
    }
    return out;
  }

  /// [view] `follow_up` | `overdue` | `qa_pending` | `qa_fix`.
  Future<ReviewQueuePage> getReviewQueue({required String view, String? module, int page = 1, int limit = 30}) async {
    final d = _dataMap(await _send('GET', '/api/service-review', query: {
      'view': view,
      if (module != null && module.isNotEmpty) 'module': module,
      'page': page,
      'limit': limit,
    }));
    return ReviewQueuePage.fromJson(d);
  }

  /// Team overview (needs the review menu: 403 otherwise).
  Future<ReviewSummaryStats> getReviewSummary() async => ReviewSummaryStats.fromJson(_dataMap(await _send('GET', '/api/service-review/summary')));

  /// My own score: `{avg_score, submitted, csat_percent, low_count}`.
  Future<Map<String, dynamic>> getMyReviewStats() async => _dataMap(await _send('GET', '/api/service-review/me'));
}

// ---------------------------------------------------------------- models

int? _rvInt(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim());
num? _rvNum(Object? v) => v is num ? v : num.tryParse('${v ?? ''}'.trim());
bool _rvBool(Object? v, [bool fallback = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  final s = '${v ?? ''}'.trim().toLowerCase();
  if (s == 'true' || s == '1' || s == 'yes') return true;
  if (s == 'false' || s == '0' || s == 'no') return false;
  return fallback;
}

String _rvStr(Object? v) {
  final s = '${v ?? ''}'.trim();
  return s == 'null' ? '' : s;
}

String? _rvOpt(Object? v) {
  final s = _rvStr(v);
  return s.isEmpty ? null : s;
}

List<String> _rvStrings(Object? v) => v is List ? [for (final e in v) if (_rvStr(e).isNotEmpty) _rvStr(e)] : const [];

/// One line of the internal QA checklist.
class ReviewCheck {
  const ReviewCheck({required this.label, this.result = 'pass', this.note = ''});

  factory ReviewCheck.fromJson(Object? raw) {
    final m = asStringKeyedMap(raw) ?? const <String, dynamic>{};
    final r = _rvStr(m['result']).toLowerCase();
    return ReviewCheck(label: _rvStr(m['label']), result: const {'pass', 'fail', 'na'}.contains(r) ? r : 'na', note: _rvStr(m['note']));
  }

  final String label;

  /// `pass` | `fail` | `na`.
  final String result;
  final String note;

  ReviewCheck copyWith({String? result, String? note}) => ReviewCheck(label: label, result: result ?? this.result, note: note ?? this.note);

  Map<String, dynamic> toJson() => {'label': label, 'result': result, 'note': note.trim()};
}

/// QA score of a checklist: % of the applicable lines (not `na`) that pass;
/// any `fail` → `fix`. Nothing applicable → 100% / pass.
({int percent, String result}) internalReviewScore(List<ReviewCheck> checks) {
  final pass = checks.where((c) => c.result == 'pass').length;
  final fail = checks.where((c) => c.result == 'fail').length;
  final applicable = pass + fail;
  final percent = applicable == 0 ? 100 : (pass * 100 / applicable).round();
  return (percent: percent, result: fail > 0 ? 'fix' : 'pass');
}

/// A customer or internal review (`/api/service-review` row).
class ServiceReview {
  const ServiceReview({
    this.id,
    this.module = '',
    this.recordId = '',
    this.round = 1,
    this.type = 'customer',
    this.channel = '',
    this.status = '',
    this.overallScore,
    this.nps,
    this.aspects = const {},
    this.tags = const [],
    this.comment = '',
    this.contactRequest = false,
    this.reviewerName = '',
    this.followUpStatus,
    this.followUpNote = '',
    this.followUpByName = '',
    this.followUpDueAt,
    this.followUpOverdue = false,
    this.checklist = const [],
    this.qaResult,
    this.qaScore,
    this.reviewedByName = '',
    this.createdByName = '',
    this.submittedAt,
    this.createdAt,
    this.recordNo = '',
    this.recordName = '',
    this.url,
    this.token,
  });

  factory ServiceReview.fromJson(Map<String, dynamic> m, {String Function(String)? absolute}) {
    final aspects = <String, int>{};
    final a = asStringKeyedMap(m['aspects']);
    if (a != null) {
      for (final e in a.entries) {
        final v = _rvInt(e.value);
        if (v != null) aspects[e.key] = v;
      }
    }
    final rawUrl = _rvOpt(m['url']);
    final fu = _rvStr(m['follow_up_status']).toLowerCase();
    final qa = _rvStr(m['qa_result']).toLowerCase();
    return ServiceReview(
      id: m['id'],
      module: _rvStr(m['module']),
      recordId: _rvStr(m['record_id']),
      round: _rvInt(m['round']) ?? 1,
      type: _rvStr(m['type']).isEmpty ? 'customer' : _rvStr(m['type']),
      channel: _rvStr(m['channel']),
      status: _rvStr(m['status']),
      overallScore: _rvInt(m['overall_score']),
      nps: _rvInt(m['nps']),
      aspects: aspects,
      tags: _rvStrings(m['tags']),
      comment: _rvStr(m['comment']),
      contactRequest: _rvBool(m['contact_request']),
      reviewerName: _rvStr(m['reviewer_name']),
      followUpStatus: fu.isEmpty ? null : fu,
      followUpNote: _rvStr(m['follow_up_note']),
      followUpByName: _rvStr(m['follow_up_by_name']),
      followUpDueAt: _rvOpt(m['follow_up_due_at']),
      followUpOverdue: _rvBool(m['follow_up_overdue']),
      checklist: m['checklist'] is List ? [for (final c in m['checklist'] as List) ReviewCheck.fromJson(c)] : const [],
      qaResult: qa.isEmpty ? null : qa,
      qaScore: _rvNum(m['qa_score']),
      reviewedByName: _rvStr(m['reviewed_by_name']),
      createdByName: _rvStr(m['created_by_name']),
      submittedAt: _rvOpt(m['submitted_at']),
      createdAt: _rvOpt(m['createdtime'] ?? m['created_at']),
      recordNo: _rvStr(m['record_no']),
      recordName: _rvStr(m['record_name']),
      url: rawUrl == null ? null : (absolute != null ? absolute(rawUrl) : rawUrl),
      token: _rvOpt(m['token']),
    );
  }

  final Object? id;
  final String module;
  final String recordId;
  final int round;

  /// `customer` | `internal`.
  final String type;
  final String channel;

  /// `requested` | `submitted` | `expired` | `cancelled`.
  final String status;
  final int? overallScore;
  final int? nps;
  final Map<String, int> aspects;
  final List<String> tags;
  final String comment;
  final bool contactRequest;
  final String reviewerName;

  /// `open` | `in_progress` | `done` | null (no follow-up needed).
  final String? followUpStatus;
  final String followUpNote;
  final String followUpByName;

  /// When the follow-up should be finished (ISO) — null = no deadline.
  final String? followUpDueAt;

  /// Still open after [followUpDueAt].
  final bool followUpOverdue;
  final List<ReviewCheck> checklist;

  /// `pass` | `fix` | null.
  final String? qaResult;
  final num? qaScore;
  final String reviewedByName;
  final String createdByName;
  final String? submittedAt;
  final String? createdAt;
  final String recordNo;
  final String recordName;

  /// Customer page of a pending request (absolute).
  final String? url;
  final String? token;

  bool get isSubmitted => status == 'submitted';
  bool get isInternal => type == 'internal';
  bool get needsFollowUp => followUpStatus == 'open' || followUpStatus == 'in_progress';
}

class ReviewAspect {
  const ReviewAspect(this.key, this.label);
  final String key;
  final String label;
}

/// Business review settings (per module).
class ReviewConfig {
  const ReviewConfig({
    this.aspects = const [],
    this.tagsGood = const [],
    this.tagsBad = const [],
    this.nps = false,
    this.commentRequiredBelow = 3,
    this.comment = true,
    this.commentLabel = '',
    this.contactRequest = true,
    this.reviewerName = true,
    this.privacyText = '',
    this.thanksText = '',
    this.googleReviewUrl = '',
    this.enabled = true,
    this.channels = const {'email': true, 'line': true, 'omni': true},
    this.lowThreshold = 3,
    this.qaEnabled = false,
    this.qaChecklist = const [],
    this.onsiteAfterSign = false,
  });

  factory ReviewConfig.fromJson(Map<String, dynamic>? m) {
    if (m == null) return const ReviewConfig();
    final ch = asStringKeyedMap(m['channels']);
    final qa = asStringKeyedMap(m['qa']) ?? const <String, dynamic>{};
    // Round 2 question switches: the flat keys win; `questions.*` is the
    // fallback; a missing key (older backend) means "on".
    final qs = asStringKeyedMap(m['questions']) ?? const <String, dynamic>{};
    bool on(String flat, String q) {
      if (m.containsKey(flat) && m[flat] != null) return _rvBool(m[flat], true);
      final x = asStringKeyedMap(qs[q]);
      return x == null ? true : _rvBool(x['enabled'], true);
    }

    final qc = asStringKeyedMap(qs['comment']);
    final comment = on('comment', 'comment');
    int below() {
      final flat = _rvInt(m['comment_required_below']);
      if (flat != null) return flat.clamp(0, 6);
      if (qc != null) {
        final mode = _rvStr(qc['mode']).toLowerCase();
        if (mode == 'always') return 6;
        if (mode == 'below') return (_rvInt(qc['below']) ?? 3).clamp(0, 5);
        if (mode.isNotEmpty) return 0;
      }
      return 3;
    }

    final label = _rvStr(m['comment_label']);
    return ReviewConfig(
      aspects: [
        if (m['aspects'] is List)
          for (final a in m['aspects'] as List)
            if (a is Map && _rvStr(a['key']).isNotEmpty) ReviewAspect(_rvStr(a['key']), _rvStr(a['label']).isEmpty ? _rvStr(a['key']) : _rvStr(a['label'])),
      ],
      tagsGood: _rvStrings(m['tags_good']),
      tagsBad: _rvStrings(m['tags_bad']),
      nps: _rvBool(m['nps']),
      commentRequiredBelow: comment ? below() : 0,
      comment: comment,
      commentLabel: label.isNotEmpty ? label : (qc == null ? '' : _rvStr(qc['label'])),
      contactRequest: on('contact_request', 'contact_request'),
      reviewerName: on('reviewer_name', 'reviewer_name'),
      privacyText: _rvStr(m['privacy_text']),
      thanksText: _rvStr(m['thanks_text']),
      googleReviewUrl: _rvStr(m['google_review_url']),
      enabled: _rvBool(m['enabled'], true),
      channels: ch == null ? const {'email': true, 'line': true, 'omni': true} : {for (final e in ch.entries) e.key: _rvBool(e.value)},
      lowThreshold: _rvInt(m['low_threshold']) ?? 3,
      qaEnabled: _rvBool(qa['enabled']),
      qaChecklist: _rvStrings(qa['checklist']),
      onsiteAfterSign: _rvBool(m['onsite_after_sign']),
    );
  }

  final List<ReviewAspect> aspects;
  final List<String> tagsGood;
  final List<String> tagsBad;
  final bool nps;

  /// A comment is required when the score is below this: 0 = optional,
  /// 1–5 = below that many stars, 6 = always.
  final int commentRequiredBelow;

  /// The comment box is asked at all (false → hidden, never required).
  final bool comment;

  /// Business' own title of the comment box ('' = the default).
  final String commentLabel;

  /// "ขอให้ติดต่อกลับ" toggle is asked.
  final bool contactRequest;

  /// Reviewer name field is asked.
  final bool reviewerName;

  /// Small print under the submit button ('' = none).
  final String privacyText;

  /// A comment is required for [score] (1–5).
  bool commentRequiredFor(int score) => comment && commentRequiredBelow > 0 && score > 0 && score < commentRequiredBelow;

  /// The comment is always required (whatever the score).
  bool get commentAlways => comment && commentRequiredBelow > 5;
  final String thanksText;
  final String googleReviewUrl;
  final bool enabled;
  final Map<String, bool> channels;
  final int lowThreshold;
  final bool qaEnabled;
  final List<String> qaChecklist;
  final bool onsiteAfterSign;

  bool channel(String c) => channels[c] ?? false;

  /// Tag chips for a score: good tags from 4 up, else the "what went wrong" ones.
  List<String> tagsFor(int score) => score >= 4 ? tagsGood : tagsBad;
}

class ReviewRecord {
  const ReviewRecord({required this.module, required this.id, this.no = '', this.name = '', this.status = '', this.customerName = '', this.customerEmail = '', this.hasContact = false});

  factory ReviewRecord.fromJson(Map<String, dynamic>? m, {String module = '', String id = ''}) {
    m ??= const {};
    return ReviewRecord(
      module: _rvStr(m['module']).isEmpty ? module : _rvStr(m['module']),
      id: _rvStr(m['id']).isEmpty ? id : _rvStr(m['id']),
      no: _rvStr(m['no']),
      name: _rvStr(m['name']),
      status: _rvStr(m['status']),
      customerName: _rvStr(m['customer_name']),
      customerEmail: _rvStr(m['customer_email']),
      hasContact: _rvBool(m['has_contact']),
    );
  }

  final String module;
  final String id;
  final String no;
  final String name;
  final String status;
  final String customerName;
  final String customerEmail;

  /// The customer has a LINE contact (LINE send is possible).
  final bool hasContact;
}

/// `GET /api/service-review/record/:module/:id`.
class ReviewRecordData {
  const ReviewRecordData({
    required this.record,
    this.config = const ReviewConfig(),
    this.latestCustomer,
    this.pendingRequest,
    this.latestInternal,
    this.internalPending = false,
    this.canQa = false,
    this.items = const [],
  });

  factory ReviewRecordData.fromJson(Map<String, dynamic> m, {String Function(String)? absolute}) {
    ServiceReview? rv(Object? v) {
      final x = asStringKeyedMap(v);
      return x == null || x.isEmpty ? null : ServiceReview.fromJson(x, absolute: absolute);
    }

    return ReviewRecordData(
      record: ReviewRecord.fromJson(asStringKeyedMap(m['record'])),
      config: ReviewConfig.fromJson(asStringKeyedMap(m['config'])),
      latestCustomer: rv(m['latest_customer']),
      pendingRequest: rv(m['pending_request']),
      latestInternal: rv(m['latest_internal']),
      internalPending: _rvBool(m['internal_pending']),
      canQa: _rvBool(m['can_qa']),
      items: [for (final i in extractMapList(m['items'])) ServiceReview.fromJson(i, absolute: absolute)],
    );
  }

  final ReviewRecord record;
  final ReviewConfig config;
  final ServiceReview? latestCustomer;
  final ServiceReview? pendingRequest;
  final ServiceReview? latestInternal;
  final bool internalPending;
  final bool canQa;
  final List<ServiceReview> items;

  /// The customer already scored this round.
  bool get customerSubmitted => latestCustomer?.isSubmitted == true;
}

/// `POST …/request`.
class ReviewRequestResult {
  const ReviewRequestResult({this.review, this.url = '', this.token = '', this.sent = const [], this.failed = const [], this.alreadySubmitted = false});

  factory ReviewRequestResult.fromJson(Map<String, dynamic> m, {String Function(String)? absolute}) {
    final d = asStringKeyedMap(m['delivery']) ?? const <String, dynamic>{};
    final rv = asStringKeyedMap(m['review']);
    final url = _rvStr(m['url']);
    return ReviewRequestResult(
      review: rv == null || rv.isEmpty ? null : ServiceReview.fromJson(rv),
      url: url.isEmpty ? '' : (absolute != null ? absolute(url) : url),
      token: _rvStr(m['token']),
      sent: _rvStrings(d['sent']),
      failed: [
        for (final f in extractMapList(d['failed'])) (channel: _rvStr(f['channel']), reason: _rvStr(f['reason'])),
      ],
      alreadySubmitted: _rvBool(m['already_submitted']),
    );
  }

  final ServiceReview? review;
  final String url;
  final String token;
  final List<String> sent;
  final List<({String channel, String reason})> failed;
  final bool alreadySubmitted;
}

/// `GET /api/service-review?view=…`.
class ReviewQueuePage {
  const ReviewQueuePage({this.items = const [], this.total = 0, this.page = 1, this.limit = 30});

  factory ReviewQueuePage.fromJson(Map<String, dynamic> m) {
    final items = [for (final i in extractMapList(m['items'])) ServiceReview.fromJson(i)];
    return ReviewQueuePage(items: items, total: _rvInt(m['total']) ?? items.length, page: _rvInt(m['page']) ?? 1, limit: _rvInt(m['limit']) ?? 30);
  }

  final List<ServiceReview> items;
  final int total;
  final int page;
  final int limit;
}

/// `GET /api/service-review/scores/:module` entry: a list card's stars.
class ReviewScoreBrief {
  const ReviewScoreBrief({this.score, this.followUpStatus, this.followUpOverdue = false, this.submittedAt});

  factory ReviewScoreBrief.fromJson(Map<String, dynamic> m) {
    final fu = _rvStr(m['follow_up_status']).toLowerCase();
    return ReviewScoreBrief(
      score: _rvInt(m['score'] ?? m['overall_score']),
      followUpStatus: fu.isEmpty ? null : fu,
      followUpOverdue: _rvBool(m['follow_up_overdue']),
      submittedAt: _rvOpt(m['submitted_at']),
    );
  }

  /// From a list row's own `review_score` / `review_follow_up` (entity list
  /// API since round 2; `review_follow_up` = `overdue` | follow-up status).
  /// null when the row carries no review columns or no score.
  static ReviewScoreBrief? fromRow(Map<String, dynamic> row) {
    final s = _rvInt(row['review_score']);
    if (s == null) return null;
    final fu = _rvStr(row['review_follow_up']).toLowerCase();
    final overdue = fu == 'overdue';
    return ReviewScoreBrief(score: s, followUpOverdue: overdue, followUpStatus: overdue ? 'open' : (fu.isEmpty ? null : fu));
  }

  final int? score;
  final String? followUpStatus;
  final bool followUpOverdue;
  final String? submittedAt;
}

/// `POST /api/service-review/:id/follow-up-case`.
class ReviewFollowUpCase {
  const ReviewFollowUpCase({required this.caseId, this.caseNo = '', this.review});

  factory ReviewFollowUpCase.fromJson(Map<String, dynamic> m) {
    final rv = asStringKeyedMap(m['review']);
    return ReviewFollowUpCase(caseId: _rvStr(m['case_id']), caseNo: _rvStr(m['case_no']), review: rv == null || rv.isEmpty ? null : ServiceReview.fromJson(rv));
  }

  final String caseId;
  final String caseNo;
  final ServiceReview? review;
}

/// `GET /api/service-review/summary` (the bits the app shows).
class ReviewSummaryStats {
  const ReviewSummaryStats({
    this.requested = 0,
    this.submitted = 0,
    this.responseRate,
    this.avgScore,
    this.csatPercent,
    this.nps,
    this.lowCount = 0,
    this.followUpOpen = 0,
    this.followUpOverdue = 0,
    this.showNps = true,
    this.showAspects = true,
  });

  factory ReviewSummaryStats.fromJson(Map<String, dynamic> m) {
    final q = asStringKeyedMap(m['questions']);
    final npsRaw = m['nps'];
    // `nps` is a number, or `{score, …}` on some backends.
    final npsMap = asStringKeyedMap(npsRaw);
    return ReviewSummaryStats(
      requested: _rvInt(m['requested']) ?? 0,
      submitted: _rvInt(m['submitted']) ?? 0,
      responseRate: _rvNum(m['response_rate']),
      avgScore: _rvNum(m['avg_score']),
      csatPercent: _rvNum(m['csat_percent']),
      nps: npsMap != null ? _rvNum(npsMap['score'] ?? npsMap['nps']) : _rvNum(npsRaw),
      lowCount: _rvInt(m['low_count']) ?? 0,
      followUpOpen: _rvInt(m['follow_up_open']) ?? 0,
      followUpOverdue: _rvInt(m['follow_up_overdue']) ?? 0,
      showNps: q == null ? true : _rvBool(q['nps'], true),
      showAspects: q == null ? true : _rvBool(q['aspects'], true),
    );
  }

  final int requested;
  final int submitted;
  final num? responseRate;
  final num? avgScore;
  final num? csatPercent;
  final num? nps;
  final int lowCount;
  final int followUpOpen;
  final int followUpOverdue;

  /// Some module asks the NPS question (else the NPS stat is hidden).
  final bool showNps;
  final bool showAspects;
}
