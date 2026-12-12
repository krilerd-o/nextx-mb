/// Calendar Sync (Google Calendar / Outlook) — the account rows from `/api/calendar-sync`.
library;

import 'dart:ui' show Color;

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

  CalSource copyWith({bool? enabled}) => CalSource(id: id, name: name, color: color, enabled: enabled ?? this.enabled, isPrimary: isPrimary, activityType: activityType);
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
Map<String, dynamic> calSetupBody(CalConnection c, {required List<CalSource> sources, required String direction, required String defaultType, required int pastDays, required int futureDays}) => {
      'settings': {
        ...c.settings,
        'direction': direction,
        'default_activity_type': defaultType,
        'past_days': pastDays,
        'future_days': futureDays,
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
