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

  /// [view] `follow_up` | `qa_pending` | `qa_fix`.
  Future<ReviewQueuePage> getReviewQueue({required String view, String? module, int page = 1, int limit = 30}) async {
    final d = _dataMap(await _send('GET', '/api/service-review', query: {
      'view': view,
      if (module != null && module.isNotEmpty) 'module': module,
      'page': page,
      'limit': limit,
    }));
    return ReviewQueuePage.fromJson(d);
  }

  Future<Map<String, dynamic>> getReviewSummary() async => _dataMap(await _send('GET', '/api/service-review/summary'));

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
    return ReviewConfig(
      aspects: [
        if (m['aspects'] is List)
          for (final a in m['aspects'] as List)
            if (a is Map && _rvStr(a['key']).isNotEmpty) ReviewAspect(_rvStr(a['key']), _rvStr(a['label']).isEmpty ? _rvStr(a['key']) : _rvStr(a['label'])),
      ],
      tagsGood: _rvStrings(m['tags_good']),
      tagsBad: _rvStrings(m['tags_bad']),
      nps: _rvBool(m['nps']),
      commentRequiredBelow: _rvInt(m['comment_required_below']) ?? 3,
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

  /// A comment is required when the score is below this.
  final int commentRequiredBelow;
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
