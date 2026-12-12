/// Calendar Sync (Google Calendar / Outlook) — the account rows from `/api/calendar-sync`.
library;

import 'dart:ui' show Color;

import '../services/api_exceptions.dart';

class CalSource {
  const CalSource({required this.id, required this.name, this.color, this.enabled = false, this.isPrimary = false, this.activityType});

  final int id;
  final String name;
  final String? color;
  final bool enabled;
  final bool isPrimary;
  final String? activityType;

  factory CalSource.fromJson(Map<String, dynamic> j) => CalSource(
        id: int.tryParse('${j['id']}') ?? 0,
        name: '${j['name'] ?? ''}',
        color: j['color'] as String?,
        enabled: j['enabled'] == true,
        isPrimary: j['is_primary'] == true,
        activityType: (j['activity_type'] as String?)?.trim().isEmpty ?? true ? null : j['activity_type'] as String,
      );

  /// [activityType]: `''` clears the per-calendar type (uses the default one).
  CalSource copyWith({bool? enabled, String? activityType}) => CalSource(
        id: id,
        name: name,
        color: color,
        enabled: enabled ?? this.enabled,
        isPrimary: isPrimary,
        activityType: activityType == null ? this.activityType : (activityType.isEmpty ? null : activityType),
      );
}

class CalConnection {
  const CalConnection({
    required this.id,
    required this.provider,
    required this.email,
    required this.status,
    this.lastSyncAt,
    this.lastError,
    this.sources = const [],
    this.settings = const {},
    this.jobStatus,
    this.jobDone = 0,
    this.isMine = true,
    this.owner,
    this.lastAdminAction,
  });

  final String id;
  final String provider;
  final String email;
  final String status;
  final String? lastSyncAt;
  final String? lastError;
  final List<CalSource> sources;
  final Map<String, dynamic> settings;
  final String? jobStatus;
  final int jobDone;
  /// `is_mine` from the list (rows from `?all=1` can belong to other people).
  final bool isMine;
  /// Owner (admin list only).
  final CalActor? owner;
  /// Latest thing an admin (not the owner) did to this account.
  final CalAdminAction? lastAdminAction;

  bool get syncing => jobStatus == 'queued' || jobStatus == 'running';
  bool get needsSetup => status == 'pending_setup';
  String get providerName => provider == 'outlook' ? 'Outlook Calendar' : 'Google Calendar';

  factory CalConnection.fromJson(Map<String, dynamic> j) {
    final job = j['sync_job'];
    final src = j['sources'];
    final settings = j['settings'];
    return CalConnection(
      id: '${j['id'] ?? ''}',
      provider: '${j['provider'] ?? 'google'}',
      email: '${j['email'] ?? ''}',
      status: '${j['status'] ?? ''}',
      lastSyncAt: j['last_sync_at']?.toString(),
      lastError: (j['last_error']?.toString().trim().isEmpty ?? true) ? null : j['last_error'].toString(),
      sources: src is List ? [for (final s in src) if (s is Map) CalSource.fromJson(Map<String, dynamic>.from(s))] : const [],
      settings: settings is Map ? Map<String, dynamic>.from(settings) : const {},
      jobStatus: job is Map ? job['status']?.toString() : null,
      jobDone: job is Map ? int.tryParse('${job['done'] ?? 0}') ?? 0 : 0,
      isMine: j['is_mine'] != false,
      owner: j['owner'] is Map ? CalActor.fromJson(Map<String, dynamic>.from(j['owner'] as Map)) : null,
      lastAdminAction: j['last_admin_action'] is Map ? CalAdminAction.fromJson(Map<String, dynamic>.from(j['last_admin_action'] as Map)) : null,
    );
  }
}

/// Status chip: label (Thai — tr() at render) + colour. Same rules as the web.
(String, Color) calStatusLook(CalConnection c) {
  if (c.status == 'error') {
    final reauth = RegExp(r'token|สิทธิ์|invalid|401', caseSensitive: false).hasMatch(c.lastError ?? '');
    return (reauth ? 'ต้องเชื่อมต่อใหม่' : 'ซิงก์ไม่สำเร็จ', const Color(0xFFDC2626));
  }
  if (c.status == 'paused') return ('หยุดชั่วคราว', const Color(0xFFD97706));
  if (c.needsSetup) return ('รอตั้งค่า', const Color(0xFF0284C7));
  if (c.syncing) return ('กำลังซิงก์…', const Color(0xFF4F46E5));
  return ('ซิงก์อยู่', const Color(0xFF16A34A));
}

/// Activity types the sync can create (same list as the web wizard).
const calActivityTypes = <(String, String)>[
  ('Meeting', 'ประชุม'),
  ('Visit', 'เข้าพบ'),
  ('Call', 'โทร'),
  ('Task', 'งาน'),
  ('Follow-up', 'ติดตาม'),
  ('Education', 'อบรม'),
  ('Personal', 'ส่วนตัว'),
];

const calDirections = <(String, String, String)>[
  ('both', 'สองทาง', 'นัดในปฏิทินเข้าระบบ และกิจกรรมในระบบไปปฏิทิน'),
  ('pull', 'ดึงเข้าอย่างเดียว', 'นำนัดจากปฏิทินเข้าระบบ ไม่ส่งกลับ'),
  ('push', 'ส่งออกอย่างเดียว', 'ส่งกิจกรรมจากระบบไปปฏิทินเท่านั้น'),
];

/// Body for `PUT /api/calendar-sync/:id/setup` — keeps every setting the app does not show.
Map<String, dynamic> calSetupBody(
  CalConnection c, {
  required List<CalSource> sources,
  required String direction,
  required String defaultType,
  required int pastDays,
  required int futureDays,
  String? futureUntil,
  String? privateMode,
  String? autoMeeting,
  Object? syncInterval,
}) =>
    {
      'settings': {
        ...c.settings,
        'direction': direction,
        'default_activity_type': defaultType,
        'past_days': pastDays,
        'future_days': futureDays,
        // "ถึงวันที่" (YYYY-MM-DD) — null = ใช้จำนวนวัน
        'future_until': futureUntil,
        'private_mode': ?privateMode,
        'auto_meeting': ?autoMeeting,
        'sync_interval': ?syncInterval,
      },
      'sources': [
        for (final s in sources)
          {
            'id': s.id,
            'enabled': s.enabled,
            'activity_type': s.activityType,
          },
      ],
    };

/// Private events: (value, label, hint) — same options as the web wizard.
const calPrivateModes = <(String, String, String)>[
  ('busy', 'นำเข้าแบบ "ไม่ว่าง"', 'คนอื่นเห็นแค่ช่วงเวลา ไม่เห็นรายละเอียด'),
  ('full', 'นำเข้าครบ', 'แสดงรายละเอียดตามสิทธิ์การมองเห็นปกติ'),
  ('skip', 'ไม่นำเข้า', 'ข้ามนัดส่วนตัวทั้งหมด'),
];

/// Sync interval: value sent as-is (`'realtime'` or minutes).
const calIntervals = <(Object, String)>[
  ('realtime', 'ทันที (เรียลไทม์)'),
  (5, 'ทุก 5 นาที'),
  (15, 'ทุก 15 นาที'),
  (60, 'ทุกชั่วโมง'),
];

/// Online meeting the provider can add to new activities: (auto_meeting value, label).
(String, String) calMeetingFor(String provider) => provider == 'outlook' ? ('teams', 'Microsoft Teams') : ('meet', 'Google Meet');

/// Someone in the history / owner of an account.
class CalActor {
  const CalActor({required this.id, this.name, this.email});

  final int id;
  final String? name;
  final String? email;

  String get display => (name ?? '').trim().isNotEmpty ? name!.trim() : (email ?? '').trim();

  factory CalActor.fromJson(Map<String, dynamic> j) => CalActor(
        id: int.tryParse('${j['id']}') ?? 0,
        name: (j['name']?.toString().trim().isEmpty ?? true) ? null : j['name'].toString(),
        email: (j['email']?.toString().trim().isEmpty ?? true) ? null : j['email'].toString(),
      );
}

/// What an admin did: `last_admin_action` on a row.
class CalAdminAction {
  const CalAdminAction({required this.action, this.actor, this.at});

  final String action;
  final CalActor? actor;
  final String? at;

  factory CalAdminAction.fromJson(Map<String, dynamic> j) => CalAdminAction(
        action: '${j['action'] ?? ''}',
        actor: j['actor'] is Map ? CalActor.fromJson(Map<String, dynamic>.from(j['actor'] as Map)) : null,
        at: j['at']?.toString(),
      );
}

/// One row of `GET /:id/history`.
class CalHistoryItem extends CalAdminAction {
  const CalHistoryItem({required this.id, required super.action, super.actor, super.at, this.byAdmin = false});

  final int id;
  final bool byAdmin;

  factory CalHistoryItem.fromJson(Map<String, dynamic> j) {
    final a = CalAdminAction.fromJson(j);
    return CalHistoryItem(id: int.tryParse('${j['id']}') ?? 0, action: a.action, actor: a.actor, at: a.at, byAdmin: j['by_admin'] == true);
  }
}

/// Admin KPIs (`summary` of `GET /?all=1`).
class CalSummary {
  const CalSummary({this.total = 0, this.active = 0, this.error = 0, this.pendingSetup = 0, this.paused = 0, this.syncing = 0});

  final int total;
  final int active;
  final int error;
  final int pendingSetup;
  final int paused;
  final int syncing;

  factory CalSummary.fromJson(Map<String, dynamic>? j) {
    int n(String k) => int.tryParse('${j?[k] ?? 0}') ?? 0;
    return CalSummary(total: n('total'), active: n('active'), error: n('error'), pendingSetup: n('pending_setup'), paused: n('paused'), syncing: n('syncing'));
  }

  int of(String key) => switch (key) {
        'active' => active,
        'error' => error,
        'pending_setup' => pendingSetup,
        'paused' => paused,
        'syncing' => syncing,
        _ => total,
      };
}

/// KPI chips / status filter: (key, Thai label) — keys match the server `status` filter.
const calAdminKpis = <(String, String)>[
  ('all', 'ทั้งหมด'),
  ('active', 'ใช้งาน'),
  ('error', 'มีปัญหา'),
  ('pending_setup', 'รอตั้งค่า'),
  ('paused', 'หยุดชั่วคราว'),
  ('syncing', 'กำลังซิงก์'),
];

/// History action → Thai verb (tr() at render).
String calHistoryLabel(String action) => switch (action) {
      'connect' => 'เชื่อมต่อบัญชี',
      'setup' => 'เปลี่ยนการตั้งค่าซิงก์',
      'pause' => 'หยุดซิงก์',
      'resume' => 'เปิดซิงก์ต่อ',
      'resync' => 'สั่งซิงก์ใหม่ทั้งหมด',
      'disconnect' => 'ยกเลิกการเชื่อมต่อ',
      'remind' => 'ขอให้เชื่อมต่อใหม่',
      _ => action,
    };

/// Admin can ask the owner to reconnect: someone else's account that is broken.
bool calCanRemind(CalConnection c) => !c.isMine && (c.status == 'error' || c.lastError != null);

/// HTTP status of an API error (envelope or plain), null for anything else.
int? calErrorStatus(Object e) => e is ApiEnvelopeException ? e.statusCode : (e is ApiException ? e.statusCode : null);

/// Last day pulled (Bangkok date): [futureUntil] or today + [futureDays], never under 7 days — same as the server.
DateTime calRangeEnd({required int futureDays, String? futureUntil, DateTime? now}) {
  final t = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 7));
  final today = DateTime.utc(t.year, t.month, t.day);
  final min = today.add(const Duration(days: 7));
  final until = futureUntil == null ? null : DateTime.tryParse('${futureUntil}T00:00:00Z');
  final end = until ?? today.add(Duration(days: futureDays));
  return end.isBefore(min) ? min : end;
}

String calYmd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

const _thMonths = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];

/// 12 มิ.ย. 2570
String calThaiDate(DateTime d) => '${d.day} ${_thMonths[d.month - 1]} ${d.year + 543}';
