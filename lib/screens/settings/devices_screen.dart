import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_config.dart';
import '../../core/app_version.dart';
import '../../core/i18n.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../services/device_push_service.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_logout.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/settings_tiles.dart';
import '../notifications/notification_center_screen.dart' show relativeTime;
import '../profile/profile_ui.dart';

/// Platform icon + Thai label for a session row.
(IconData, String) deviceKind(Map<String, dynamic> s) {
  final platform = (s['platform'] ?? '').toString().toLowerCase();
  final web = s['client']?.toString() == 'web';
  if (platform == 'android') return (web ? NxI.globe : NxI.deviceMobile, web ? 'เว็บบน Android' : 'แอป Android');
  if (platform == 'ios') return (web ? NxI.globe : NxI.deviceMobile, web ? 'เว็บบน iPhone' : 'แอป iPhone');
  if (platform == 'ipados') return (NxI.tablet, web ? 'เว็บบน iPad' : 'แอป iPad');
  if (platform == 'windows' || platform == 'macos' || platform == 'linux') return (NxI.laptop, 'เว็บบนคอมพิวเตอร์');
  return (web ? NxI.globe : NxI.deviceMobile, web ? 'เว็บเบราว์เซอร์' : 'แอปมือถือ');
}

/// Browser / OS from a user-agent ("Chrome บน Windows"), or null.
String? browserFromUserAgent(String? ua) {
  final u = (ua ?? '').trim();
  if (u.isEmpty) return null;
  String? browser;
  if (u.contains('Edg/')) {
    browser = 'Edge';
  } else if (u.contains('OPR/') || u.contains('Opera')) {
    browser = 'Opera';
  } else if (u.contains('Firefox/')) {
    browser = 'Firefox';
  } else if (u.contains('Chrome/') || u.contains('CriOS/')) {
    browser = 'Chrome';
  } else if (u.contains('Safari/')) {
    browser = 'Safari';
  }
  String? os;
  if (u.contains('Windows')) {
    os = 'Windows';
  } else if (u.contains('iPhone')) {
    os = 'iPhone';
  } else if (u.contains('iPad')) {
    os = 'iPad';
  } else if (u.contains('Mac OS X') || u.contains('Macintosh')) {
    os = 'macOS';
  } else if (u.contains('Android')) {
    os = 'Android';
  } else if (u.contains('Linux')) {
    os = 'Linux';
  }
  if (browser == null && os == null) return null;
  if (browser == null) return os;
  return os == null ? browser : '$browser · $os';
}

String _clean(Object? v) {
  final s = '${v ?? ''}'.trim();
  return s == 'null' ? '' : s;
}

/// Display name of a session: its device name, else the browser, else the kind.
String deviceDisplayName(Map<String, dynamic> s) {
  final name = _clean(s['device_name']);
  if (name.isNotEmpty) return name;
  final web = browserFromUserAgent(_clean(s['user_agent']));
  if (s['client']?.toString() == 'web' && web != null) return web;
  return deviceKind(s).$2;
}

/// "3 ชั่วโมงที่แล้ว · 13/11/2569 14:05" (Bangkok time), or '' without a time.
String deviceLastActive(Object? raw) {
  final s = _clean(raw);
  if (s.isEmpty) return '';
  final rel = relativeTime(s);
  final abs = formatThaiField(s, null, year: uiYear);
  if (rel.isEmpty) return abs;
  // Older than a week, relativeTime already shows the date.
  return rel.contains('/') ? abs : '${tr(rel)} · $abs';
}

/// This phone as the server would list it, from the headers the app sends.
Map<String, dynamic> thisDeviceInfo() {
  final h = ApiClient.deviceHeaders;
  var name = h['X-Device-Name'] ?? '';
  try {
    name = Uri.decodeComponent(name);
  } catch (_) {}
  return {
    'device_name': name,
    'platform': h['X-Device-Platform'] ?? '',
    'client': 'mobile',
    'app_version': AppVersion.value,
  };
}

/// Icon + label of a device that gets push (`platform` of `/api/notifications/devices`).
(IconData, String) pushDeviceKind(String? platform) => switch ((platform ?? '').toLowerCase().trim()) {
      'android' => (NxI.deviceMobile, 'Android'),
      'ios' => (NxI.deviceMobile, 'iPhone / iPad'),
      'ipados' => (NxI.tablet, 'iPad'),
      'huawei' || 'hms' => (NxI.deviceMobile, 'Huawei'),
      'web' || 'webpush' || 'web_push' || 'browser' => (NxI.globe, 'เบราว์เซอร์'),
      _ => (NxI.deviceMobile, 'มือถือ'),
    };

/// "จัดการอุปกรณ์": this device (always), then the other devices signed in to the
/// account — counts that filter (app / web / unused), search once the list is long,
/// groups by last use with long groups folded, a details sheet per device, and
/// sign-out (one, unused for 30 days, all others, everywhere) with confirmation.
/// Menu / role / Home layout live in จัดการธีม.
/// Older servers (no `/api/me/sessions` or `unavailable`) keep this device's
/// card and say the server needs an update.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  List<Map<String, dynamic>>? _list;
  String? _current;
  Object? _error;
  bool _unavailable = false;
  bool _busy = false;
  bool _loading = true;

  /// Search text and kind filter of the other devices.
  String _q = '';
  DeviceFilter _filter = DeviceFilter.all;

  /// Age groups opened past their first rows.
  final Set<DeviceAge> _expanded = {};

  /// Tab "ประวัติ": every sign-in of the last 90 days (null on servers that
  /// don't send it), its capsule filters, and how many rows are shown.
  bool _historyTab = false;
  List<Map<String, dynamic>>? _history;
  HistoryRange? _hRange;
  DeviceFilter _hKind = DeviceFilter.all;
  bool? _hEnded;
  int _hShown = _kHistoryPage;

  /// `GET /api/notifications/devices`: null while loading; hidden on older servers (404).
  List<Map<String, dynamic>>? _push;
  bool _pushHidden = false;
  Object? _pushError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      _loadPush();
    });
  }

  /// This phone's push token (kept by the server when other devices are signed out).
  Future<String?> _myPushToken() async {
    final t = DevicePushService.instance.lastToken;
    if (t != null && t.isNotEmpty) return t;
    try {
      return (await SharedPreferences.getInstance()).getString(DevicePushService.storageKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadPush() async {
    try {
      final items = await context.read<AppConfig>().apiClient.getNotificationDevices(token: await _myPushToken());
      if (!mounted) return;
      setState(() {
        _push = items;
        _pushError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (isMissingEndpoint(e)) {
          _pushHidden = true;
        } else {
          _pushError = e;
        }
      });
    }
  }

  Future<void> _refresh() => Future.wait([_load(), _loadPush()]);

  Future<void> _load() async {
    try {
      final r = await context.read<AppConfig>().apiClient.getDeviceSessions(history: true);
      if (!mounted) return;
      setState(() {
        _list = r.list;
        _history = r.history;
        _current = r.currentSid;
        _unavailable = r.unavailable;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _list = const [];
        if (isMissingEndpoint(e)) {
          _unavailable = true;
          _error = null;
        } else {
          _error = e;
        }
      });
    }
  }

  bool _isCurrent(Map<String, dynamic> s) => s['current'] == true || (_current != null && s['sid']?.toString() == _current);

  Future<bool> _confirm(String title, String body, String ok, {bool danger = true}) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(title)),
        content: Text(tr(body)),
        actions: [
          TextButton(key: const ValueKey('dev-confirm-cancel'), onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(
            key: const ValueKey('dev-confirm-ok'),
            style: danger ? FilledButton.styleFrom(backgroundColor: nxDangerColor(ctx), foregroundColor: Colors.white) : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(ok)),
          ),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _run(Future<void> Function() call, String done) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await call();
      HapticFeedback.mediumImpact();
      messenger.showSnackBar(SnackBar(content: Text(tr(done))));
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _kick(Map<String, dynamic> s) async {
    final name = deviceDisplayName(s);
    if (!await _confirm('ออกจากระบบ "$name"?', 'อุปกรณ์นี้จะต้องเข้าสู่ระบบใหม่', 'ออกจากระบบ')) return;
    if (!mounted) return;
    final api = context.read<AppConfig>().apiClient;
    setState(() => _list = [...?_list]..remove(s));
    await _run(() => api.revokeDeviceSession(s['sid'].toString()), 'ออกจากระบบ $name แล้ว');
  }

  Future<void> _kickOthers(int n) async {
    if (!await _confirm('ออกจากระบบอุปกรณ์อื่นทั้งหมด?', 'อุปกรณ์อื่น $n เครื่องจะต้องเข้าสู่ระบบใหม่ เครื่องนี้ใช้งานต่อได้', 'ออกจากระบบ')) return;
    if (!mounted) return;
    final api = context.read<AppConfig>().apiClient;
    final token = await _myPushToken();
    await _run(() => api.revokeOtherDeviceSessions(deviceToken: token), 'ออกจากระบบอุปกรณ์อื่นแล้ว');
  }

  Future<void> _logoutHere() async {
    final config = context.read<AppConfig>();
    if (!await confirmNxLogout(context, config)) return;
    await config.logout();
  }

  Future<void> _logoutAll() async {
    if (!await _confirm('ออกจากระบบทุกอุปกรณ์?', 'ทุกเครื่องรวมเครื่องนี้จะต้องเข้าสู่ระบบใหม่', 'ออกจากทุกเครื่อง')) return;
    if (!mounted) return;
    final config = context.read<AppConfig>();
    try {
      await config.apiClient.revokeAllDeviceSessions();
    } catch (e) {
      // Don't claim "every device is out" when the server didn't do it.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          key: const ValueKey('devices-logout-all-failed'),
          content: Text('${tr('ออกจากระบบเครื่องอื่นไม่สำเร็จ')} — ${tr(formatApiError(e))}'),
        ));
      }
      return;
    }
    await config.logout();
  }

  /// Signs out every device not used for 30 days, one by one (no bulk endpoint).
  Future<void> _kickIdle(List<Map<String, dynamic>> idle) async {
    if (!await _confirm(
      'ออกจากระบบเครื่องที่ไม่ได้ใช้ ${idle.length} เครื่อง?',
      'เครื่องที่ไม่ได้ใช้งานเกิน 30 วันจะต้องเข้าสู่ระบบใหม่ เครื่องนี้และเครื่องที่ใช้อยู่ไม่ถูกออก',
      'ออกจากระบบ',
    )) {
      return;
    }
    if (!mounted) return;
    final api = context.read<AppConfig>().apiClient;
    await _run(() async {
      for (final s in idle) {
        await api.revokeDeviceSession(s['sid'].toString());
      }
    }, 'ออกจากระบบ ${idle.length} เครื่องแล้ว');
  }

  Future<void> _openDevice(Map<String, dynamic> s) => showAppBottomSheet<void>(
        context: context,
        title: deviceDisplayName(s),
        child: _DeviceDetail(
          s: s,
          onKick: _busy
              ? null
              : () {
                  Navigator.of(context, rootNavigator: true).pop();
                  _kick(s);
                },
        ),
      );

  /// Sessions of one merged row: one detail sheet, or the list of its sign-ins.
  Future<void> _openEntry(List<Map<String, dynamic>> e) {
    if (e.length == 1) return _openDevice(e.first);
    return showAppBottomSheet<void>(
      context: context,
      title: deviceDisplayName(e.first),
      child: _SessionsSheet(
        sessions: e,
        onKick: _busy
            ? null
            : (s) {
                Navigator.of(context, rootNavigator: true).pop();
                _kick(s);
              },
        onKickAll: _busy
            ? null
            : () {
                Navigator.of(context, rootNavigator: true).pop();
                _kickEntry(e);
              },
      ),
    );
  }

  /// Swipe on a merged row: every sign-in of that device.
  Future<void> _kickEntry(List<Map<String, dynamic>> e) async {
    if (e.length == 1) return _kick(e.first);
    final name = deviceDisplayName(e.first);
    if (!await _confirm('ออกจากระบบ "$name" (${e.length})?', 'ทุกการเข้าสู่ระบบของเครื่องนี้จะต้องเข้าสู่ระบบใหม่', 'ออกจากระบบ')) return;
    if (!mounted) return;
    final api = context.read<AppConfig>().apiClient;
    await _run(() async {
      for (final s in e) {
        await api.revokeDeviceSession(s['sid'].toString());
      }
    }, 'ออกจากระบบ $name แล้ว');
  }

  Future<void> _openPush() => showAppBottomSheet<void>(
        context: context,
        title: tr('อุปกรณ์ที่รับแจ้งเตือน'),
        child: _PushSheet(items: _sortedPush(_push ?? const [])),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final list = _list ?? const <Map<String, dynamic>>[];
    final mine = list.where(_isCurrent).firstOrNull;
    final others = [for (final s in list) if (!_isCurrent(s)) s]
      ..sort((a, b) => _clean(b['last_seen_at']).compareTo(_clean(a['last_seen_at'])));
    final sessionsWork = !_unavailable && _error == null && !_loading;
    final shown = mergeSameDevices(filterDevices(others, query: _q, filter: _filter));
    final groups = <DeviceAge, List<List<Map<String, dynamic>>>>{};
    for (final e in shown) {
      groups.putIfAbsent(deviceAge(e.first['last_seen_at'] ?? e.first['created_at']), () => []).add(e);
    }
    final idle = [for (final s in others) if (deviceAge(s['last_seen_at'] ?? s['created_at']) == DeviceAge.older) s];
    // Search only helps once the list is long.
    final many = others.length > 5;
    var i = 0;

    final tabs = _Tabs(
      history: _historyTab,
      active: list.length,
      onChanged: (h) => setState(() => _historyTab = h),
    );
    if (_historyTab) {
      return ProfileSubPage(title: 'จัดการอุปกรณ์', onRefresh: _refresh, children: [tabs, ..._historyChildren(context)]);
    }

    return ProfileSubPage(
      title: 'จัดการอุปกรณ์',
      onRefresh: _refresh,
      children: [
        tabs,
        SettingsAppear(
          index: i++,
          child: _ThisDeviceCard(server: mine, busy: _busy, onLogout: _logoutHere),
        ),
        if (_unavailable)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: NxSoftNote(
              key: ValueKey('dev-unavailable'),
              icon: NxI.cloud,
              title: 'ยังดูอุปกรณ์อื่นไม่ได้',
              text: 'ระบบ MOAI NEXT ของพื้นที่ทำงานนี้ยังไม่รองรับการดูอุปกรณ์อื่น (ต้องอัปเดตเซิร์ฟเวอร์) — ออกจากระบบเครื่องนี้ได้ตามปกติ',
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: NxSoftNote(
              key: const ValueKey('dev-error'),
              icon: NxI.warningCircle,
              color: cs.error,
              text: formatApiError(_error!),
              action: TextButton.icon(onPressed: _load, icon: const Icon(NxI.arrowClockwise, size: 16), label: Text(tr('ลองใหม่'))),
            ),
          ),
        if (_loading) const NxSkeletonSettings(key: ValueKey('devices-skeleton'), groups: [1, 2], trailing: NxSkelTrailing.none, padded: false),

        // ── Other devices: one chip row of counts that filter, search, then the list by last use.
        if (sessionsWork) ...[
          const SizedBox(height: 20),
          SettingsAppear(
            index: i++,
            child: _Filters(others: others, filter: _filter, onFilter: (f) => setState(() => _filter = f)),
          ),
          if (many) ...[
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('dev-search'),
              onChanged: (v) => setState(() => _q = v),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(NxI.magnifyingGlass, size: 18),
                hintText: tr('ค้นหาชื่อเครื่อง เบราว์เซอร์ IP หรือสถานที่'),
                filled: true,
                fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
              ),
            ),
          ],
          if (others.isEmpty)
            Padding(
              key: const ValueKey('dev-no-others'),
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
              child: Row(children: [
                const Icon(NxI.shieldCheck, color: Color(0xFF16A34A)),
                const SizedBox(width: 12),
                Expanded(child: Text(tr('ไม่มีอุปกรณ์อื่นที่เข้าสู่ระบบอยู่'), style: theme.textTheme.bodyMedium)),
              ]),
            )
          else if (shown.isEmpty)
            Padding(
              key: const ValueKey('dev-no-match'),
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
              child: Text(tr('ไม่พบอุปกรณ์ที่ตรงกับการค้นหา'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            ),
          for (final age in DeviceAge.values)
            if (groups[age] != null)
              SettingsAppear(
                index: i++,
                child: _ageGroup(age, groups[age]!),
              ),
        ],

        // ── Phones / browsers that get this account's notifications: one row, list in a sheet.
        if (!_pushHidden && (_push != null || _pushError != null))
          SettingsAppear(
            index: i++,
            child: SettingsGroup(
              title: 'การแจ้งเตือน',
              children: [
                _ActionRow(
                  key: const ValueKey('dev-push'),
                  icon: NxI.bellRinging,
                  tint: const Color(0xFFF97316),
                  title: _push == null ? 'อุปกรณ์ที่รับแจ้งเตือน' : 'อุปกรณ์ที่รับแจ้งเตือน (${_push!.length})',
                  subtitle: _pushError != null
                      ? 'โหลดไม่สำเร็จ — แตะเพื่อลองใหม่'
                      : _push!.isEmpty
                          ? 'ยังไม่มีเครื่องที่รับแจ้งเตือน — เปิดแอปและอนุญาตการแจ้งเตือนก่อน'
                          : 'แตะเพื่อดูรายการ',
                  subtitleKey: ValueKey(_pushError != null ? 'dev-push-error' : (_push!.isEmpty ? 'dev-push-empty' : 'dev-push-caption')),
                  onTap: _pushError != null ? _loadPush : (_push!.isEmpty ? null : _openPush),
                ),
              ],
            ),
          ),

        // ── Sign-out of many devices, together at the end.
        if (sessionsWork)
          SettingsAppear(
            index: i++,
            child: SettingsGroup(
              title: 'ออกจากระบบหลายเครื่อง',
              children: [
                if (idle.isNotEmpty && idle.length < others.length)
                  _ActionRow(
                    key: const ValueKey('dev-revoke-idle'),
                    icon: NxI.clockCountdown,
                    tint: const Color(0xFFF59E0B),
                    title: 'เครื่องที่ไม่ได้ใช้เกิน 30 วัน',
                    subtitle: 'ออกจากระบบ ${idle.length} เครื่อง',
                    onTap: _busy ? null : () => _kickIdle(idle),
                  ),
                if (others.isNotEmpty)
                  _ActionRow(
                    key: const ValueKey('dev-revoke-others'),
                    icon: NxI.signOut,
                    tint: nxDangerColor(context),
                    title: 'อุปกรณ์อื่นทั้งหมด',
                    subtitle: 'ออกจากระบบ ${others.length} เครื่อง · เครื่องนี้ใช้ต่อได้',
                    onTap: _busy ? null : () => _kickOthers(others.length),
                  ),
                _ActionRow(
                  key: const ValueKey('dev-revoke-all'),
                  icon: NxI.warningCircle,
                  tint: nxDangerColor(context),
                  title: 'ทุกอุปกรณ์ รวมเครื่องนี้',
                  subtitle: 'ทุกเครื่องต้องเข้าสู่ระบบใหม่',
                  danger: true,
                  onTap: _busy ? null : _logoutAll,
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Tab "ประวัติ": capsules that narrow the list step by step, then the
  /// sign-ins grouped by day (newest first), a page at a time.
  List<Widget> _historyChildren(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (_loading) return const [NxSkeletonSettings(key: ValueKey('devices-skeleton'), groups: [2, 3], trailing: NxSkelTrailing.none, padded: false)];
    if (_error != null) {
      return [
        NxSoftNote(
          key: const ValueKey('dev-error'),
          icon: NxI.warningCircle,
          color: cs.error,
          text: formatApiError(_error!),
          action: TextButton.icon(onPressed: _load, icon: const Icon(NxI.arrowClockwise, size: 16), label: Text(tr('ลองใหม่'))),
        ),
      ];
    }
    final all = _history;
    if (all == null || _unavailable) {
      return const [
        NxSoftNote(
          key: ValueKey('dev-history-unavailable'),
          icon: NxI.cloud,
          title: 'ยังดูประวัติไม่ได้',
          text: 'ระบบ MOAI NEXT ของพื้นที่ทำงานนี้ยังไม่ส่งประวัติการเข้าสู่ระบบ (ต้องอัปเดตเซิร์ฟเวอร์)',
        ),
      ];
    }
    final sorted = [...all]..sort((a, b) => _clean(b['created_at']).compareTo(_clean(a['created_at'])));
    final shown = filterHistory(sorted, range: _hRange, kind: _hKind, ended: _hEnded);
    final page = shown.take(_hShown).toList();
    final days = <String, List<Map<String, dynamic>>>{};
    for (final s in page) {
      days.putIfAbsent(historyDayLabel(s['created_at']), () => []).add(s);
    }
    final filtered = _hRange != null || _hKind != DeviceFilter.all || _hEnded != null;
    var i = 0;
    return [
      SettingsAppear(
        index: i++,
        child: _HistoryFilters(
          all: sorted,
          range: _hRange,
          kind: _hKind,
          ended: _hEnded,
          onChanged: (r, k, e) => setState(() {
            _hRange = r;
            _hKind = k;
            _hEnded = e;
            _hShown = _kHistoryPage;
          }),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
        child: Text(
          filtered ? tr('แสดง ${shown.length} จาก ${sorted.length} ครั้ง · 90 วันล่าสุด') : tr('เข้าสู่ระบบ ${sorted.length} ครั้ง · 90 วันล่าสุด'),
          key: const ValueKey('dev-history-count'),
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ),
      if (shown.isEmpty)
        Padding(
          key: const ValueKey('dev-history-empty'),
          padding: const EdgeInsets.fromLTRB(4, 24, 4, 0),
          child: Text(
            tr(sorted.isEmpty ? 'ยังไม่มีประวัติการเข้าสู่ระบบ' : 'ไม่พบรายการที่ตรงกับตัวกรอง'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
      for (final e in days.entries)
        SettingsAppear(
          index: i++,
          child: SettingsGroup(
            title: e.key,
            children: [for (final s in e.value) _HistoryRow(s: s, current: _isCurrent(s), onOpen: () => _openHistory(s))],
          ),
        ),
      if (shown.length > page.length)
        _MoreRow(
          key: const ValueKey('dev-history-more'),
          label: 'แสดงเพิ่มอีก ${shown.length - page.length} ครั้ง',
          onTap: () => setState(() => _hShown += _kHistoryPage),
        ),
    ];
  }

  Future<void> _openHistory(Map<String, dynamic> s) {
    if (!historyEnded(s)) {
      // Still signed in: the same sheet as on "กำลังใช้", with sign-out (not for this phone).
      final live = (_list ?? const <Map<String, dynamic>>[]).where((x) => x['sid']?.toString() == s['sid']?.toString()).firstOrNull ?? s;
      if (!_isCurrent(s)) return _openDevice(live);
    }
    return showAppBottomSheet<void>(
      context: context,
      title: deviceDisplayName(s),
      child: _DeviceDetail(s: s, onKick: null),
    );
  }

  Widget _ageGroup(DeviceAge age, List<List<Map<String, dynamic>>> rows) {
    // Long groups open with their first rows; searching shows everything.
    final open = _expanded.contains(age) || _q.trim().isNotEmpty || rows.length <= _kGroupShown + 1;
    final visible = open ? rows : rows.take(_kGroupShown).toList();
    return SettingsGroup(
      key: ValueKey('dev-group-${age.name}'),
      title: '${age.label} (${rows.length})',
      children: [
        for (final e in visible) _DeviceRow(sessions: e, onOpen: () => _openEntry(e), onKick: _busy ? null : () => _kickEntry(e)),
        if (!open)
          _MoreRow(
            key: ValueKey('dev-more-${age.name}'),
            label: 'แสดงอีก ${rows.length - _kGroupShown} เครื่อง',
            onTap: () => setState(() => _expanded.add(age)),
          ),
      ],
    );
  }
}

const _kGroupShown = 5;
const _kHistoryPage = 40;

/// Time capsules of the history: signed in today / in 7 / in 30 days.
enum HistoryRange {
  today('วันนี้'),
  week('7 วัน'),
  month('30 วัน');

  const HistoryRange(this.label);
  final String label;
}

/// A history row that has ended (signed out, replaced, idle …).
bool historyEnded(Map<String, dynamic> s) => s['ended'] == true || _clean(s['revoked_at']).isNotEmpty || _clean(s['ended_at']).isNotEmpty;

/// Why a sign-in ended (`ended_reason` / `revoked_reason`).
String historyEndReason(Map<String, dynamic> s) => switch (_clean(s['ended_reason']).isEmpty ? _clean(s['revoked_reason']) : _clean(s['ended_reason'])) {
      'replaced' => 'มีการเข้าสู่ระบบจากเครื่องอื่น',
      'limit' => 'เกินจำนวนเครื่องที่ใช้ได้',
      'idle' => 'ไม่ได้ใช้งานนาน',
      'admin' => 'ผู้ดูแลให้ออกจากระบบ',
      'logout' => 'ออกจากระบบเอง',
      _ => 'ออกจากระบบแล้ว',
    };

bool _inRange(Object? raw, HistoryRange r, DateTime now) {
  final d = parseThai(_clean(raw));
  if (d == null) return false;
  return switch (r) {
    HistoryRange.today => d.year == now.year && d.month == now.month && d.day == now.day,
    HistoryRange.week => now.difference(d).inHours < 7 * 24,
    HistoryRange.month => now.difference(d).inHours < 30 * 24,
  };
}

/// Sign-ins matching every capsule that is on: when signed in, app / web, still in / ended.
List<Map<String, dynamic>> filterHistory(
  List<Map<String, dynamic>> list, {
  HistoryRange? range,
  DeviceFilter kind = DeviceFilter.all,
  bool? ended,
  DateTime? now,
}) {
  final t = now ?? thaiNow();
  return [
    for (final s in list)
      if ((range == null || _inRange(s['created_at'], range, t)) &&
          (kind == DeviceFilter.all || (kind == DeviceFilter.web) == _isWeb(s)) &&
          (ended == null || historyEnded(s) == ended))
        s,
  ];
}

/// Day heading of the history: วันนี้ / เมื่อวาน / 13/11/2569.
String historyDayLabel(Object? raw, {DateTime? now}) {
  final d = parseThai(_clean(raw));
  if (d == null) return tr('ไม่ทราบวัน');
  final t = now ?? thaiNow();
  final day = DateTime(d.year, d.month, d.day), today = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return tr('วันนี้');
  if (diff == 1) return tr('เมื่อวาน');
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${uiYear(d.year)}';
}

String _hm(Object? raw) {
  final d = parseThai(_clean(raw));
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.hour)}:${two(d.minute)}';
}

/// When a device was last used — the groups of the list.
enum DeviceAge {
  today('ใช้งานวันนี้'),
  week('7 วันที่ผ่านมา'),
  month('30 วันที่ผ่านมา'),
  older('ไม่ได้ใช้เกิน 30 วัน');

  const DeviceAge(this.label);
  final String label;
}

DeviceAge deviceAge(Object? lastSeen, {DateTime? now}) {
  final d = parseThai(_clean(lastSeen));
  if (d == null) return DeviceAge.older;
  final days = (now ?? thaiNow()).difference(d).inHours / 24;
  if (days < 1) return DeviceAge.today;
  if (days < 7) return DeviceAge.week;
  if (days < 30) return DeviceAge.month;
  return DeviceAge.older;
}

enum DeviceFilter { all, app, web, idle }

bool _isWeb(Map<String, dynamic> s) => s['client']?.toString() == 'web';

/// Other devices matching the kind filter and the search text (name, browser, kind, IP, place, version).
List<Map<String, dynamic>> filterDevices(List<Map<String, dynamic>> list, {String query = '', DeviceFilter filter = DeviceFilter.all}) {
  final q = query.trim().toLowerCase();
  return [
    for (final s in list)
      if (switch (filter) {
            DeviceFilter.all => true,
            DeviceFilter.app => !_isWeb(s),
            DeviceFilter.web => _isWeb(s),
            DeviceFilter.idle => deviceAge(s['last_seen_at'] ?? s['created_at']) == DeviceAge.older,
          } &&
          (q.isEmpty ||
              [deviceDisplayName(s), deviceKind(s).$2, browserFromUserAgent(_clean(s['user_agent'])), s['ip'], s['location'], s['app_version']]
                  .any((v) => _clean(v).toLowerCase().contains(q))))
        s,
  ];
}

/// Sign-ins of the same device as one entry (newest first): same name, kind
/// and version — and, for the web, the same IP (two PCs both show "Chrome · Windows").
List<List<Map<String, dynamic>>> mergeSameDevices(List<Map<String, dynamic>> list) {
  final out = <String, List<Map<String, dynamic>>>{};
  for (final s in list) {
    final key = [deviceDisplayName(s), deviceKind(s).$2, _clean(s['app_version']), if (_isWeb(s)) _clean(s['ip'])].join('|');
    out.putIfAbsent(key, () => []).add(s);
  }
  return out.values.toList();
}

/// Counts that double as filters: ทั้งหมด / แอป / เว็บ / ไม่ได้ใช้.
class _Filters extends StatelessWidget {
  const _Filters({required this.others, required this.filter, required this.onFilter});
  final List<Map<String, dynamic>> others;
  final DeviceFilter filter;
  final ValueChanged<DeviceFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final n = {for (final f in DeviceFilter.values) f: filterDevices(others, filter: f).length};
    Widget chip(DeviceFilter f, String label, IconData icon) {
      final on = filter == f;
      final fg = on ? cs.onPrimary : cs.onSurfaceVariant;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Material(
          color: on ? cs.primary : cs.surfaceContainerHighest.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            key: ValueKey('dev-filter-${f.name}'),
            borderRadius: BorderRadius.circular(999),
            onTap: () {
              HapticFeedback.selectionClick();
              onFilter(on && f != DeviceFilter.all ? DeviceFilter.all : f);
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 6),
                Text(tr(label), style: theme.textTheme.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w600)),
                const SizedBox(width: 6),
                Text(
                  '${n[f]}',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: on ? cs.onPrimary : cs.onSurface,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 10),
        child: Text(tr('อุปกรณ์อื่นที่เข้าสู่ระบบ'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          chip(DeviceFilter.all, 'ทั้งหมด', NxI.monitorSmartphone),
          chip(DeviceFilter.app, 'แอป', NxI.deviceMobile),
          chip(DeviceFilter.web, 'เว็บ', NxI.globe),
          if (n[DeviceFilter.idle]! > 0 || filter == DeviceFilter.idle) chip(DeviceFilter.idle, 'ไม่ได้ใช้นาน', NxI.clockCountdown),
        ]),
      ),
    ]);
  }
}

/// A tappable row with a tinted icon tile: notifications, sign-out actions.
class _ActionRow extends StatelessWidget {
  const _ActionRow({super.key, required this.icon, required this.tint, required this.title, required this.subtitle, required this.onTap, this.subtitleKey, this.danger = false});
  final IconData icon;
  final Color tint;
  final String title;
  final String subtitle;
  final Key? subtitleKey;
  final bool danger;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: tint.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: tint, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr(title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: danger ? tint : null)),
              Text(tr(subtitle), key: subtitleKey, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          if (onTap != null) Icon(NxI.caretRight, size: 16, color: cs.outline),
        ]),
      ),
    );
  }
}

/// Every device that gets push, this phone first.
class _PushSheet extends StatelessWidget {
  const _PushSheet({required this.items});
  final List<Map<String, dynamic>> items;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
          child: Text(
            tr('ออกจากระบบเครื่องไหน เครื่องนั้นจะหยุดรับการแจ้งเตือน'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
        for (final d in items) _PushDeviceRow(d: d),
      ]),
    );
  }
}

/// The sign-ins of one device (same name / version): when, where, sign out each or all.
class _SessionsSheet extends StatelessWidget {
  const _SessionsSheet({required this.sessions, required this.onKick, required this.onKickAll});
  final List<Map<String, dynamic>> sessions;
  final ValueChanged<Map<String, dynamic>>? onKick;
  final VoidCallback? onKickAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (_, kind) = deviceKind(sessions.first);
    return Padding(
      key: ValueKey('dev-sessions-${sessions.first['sid']}'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          '${tr(kind)} · ${tr('เข้าสู่ระบบ ${sessions.length} ครั้ง')}',
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        for (final s in sessions)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Icon(NxI.clock, size: 18, color: cs.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(deviceLastActive(s['last_seen_at'] ?? s['created_at']), style: theme.textTheme.bodyMedium),
                  if ([_clean(s['location']), _clean(s['ip'])].any((e) => e.isNotEmpty))
                    Text(
                      [_clean(s['location']), _clean(s['ip'])].where((e) => e.isNotEmpty).join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                ]),
              ),
              TextButton(
                key: ValueKey('dev-kick-${s['sid']}'),
                style: TextButton.styleFrom(foregroundColor: nxDangerColor(context)),
                onPressed: onKick == null ? null : () => onKick!(s),
                child: Text(tr('ออกจากระบบ')),
              ),
            ]),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: ValueKey('dev-sessions-kick-${sessions.first['sid']}'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46), backgroundColor: nxDangerColor(context), foregroundColor: Colors.white),
          onPressed: onKickAll,
          icon: const Icon(NxI.signOut, size: 18),
          label: Text(tr('ออกจากระบบทั้งหมด (${sessions.length})')),
        ),
      ]),
    );
  }
}

class _MoreRow extends StatelessWidget {
  const _MoreRow({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(tr(label), style: Theme.of(context).textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
          const SizedBox(width: 4),
          Icon(NxI.caretDown, size: 16, color: cs.primary),
        ]),
      ),
    );
  }
}

/// This phone first, then the most recently seen.
List<Map<String, dynamic>> _sortedPush(List<Map<String, dynamic>> list) => [...list]
  ..sort((a, b) {
    final ca = a['current'] == true ? 0 : 1, cb = b['current'] == true ? 0 : 1;
    if (ca != cb) return ca - cb;
    return _clean(b['last_seen_at']).compareTo(_clean(a['last_seen_at']));
  });

/// One device of "อุปกรณ์ที่รับแจ้งเตือน": platform icon, name, last seen (Thai time), "เครื่องนี้".
class _PushDeviceRow extends StatelessWidget {
  const _PushDeviceRow({required this.d});
  final Map<String, dynamic> d;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const green = Color(0xFF16A34A);
    final (icon, kind) = pushDeviceKind(_clean(d['platform']));
    final name = _clean(d['device_name']).isEmpty ? kind : _clean(d['device_name']);
    final current = d['current'] == true;
    final seen = deviceLastActive(d['last_seen_at']);
    final color = current ? green : cs.primary;
    return Padding(
      key: ValueKey('dev-push-${d['id']}'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
          child: Icon(icon, color: color, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: Text(tr(name), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              ),
              if (current) ...[
                const SizedBox(width: 8),
                Container(
                  key: ValueKey('dev-push-this-${d['id']}'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: green.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
                  child: Text(tr('เครื่องนี้'), style: theme.textTheme.labelSmall?.copyWith(color: green, fontWeight: FontWeight.w800)),
                ),
              ],
            ]),
            if (name != kind) Text(tr(kind), style: theme.textTheme.bodySmall),
            if (seen.isNotEmpty)
              Text(
                '${tr('ใช้งานล่าสุด')} $seen',
                key: ValueKey('dev-push-seen-${d['id']}'),
                style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
          ]),
        ),
        Icon(NxI.bellRinging, size: 18, color: color.withValues(alpha: 0.8)),
      ]),
    );
  }
}

/// This phone: always shown, filled from the server's row when it has one. Compact:
/// icon, name + "เครื่องนี้", kind · version · place, and its sign-out button.
class _ThisDeviceCard extends StatelessWidget {
  const _ThisDeviceCard({required this.server, required this.busy, required this.onLogout});
  final Map<String, dynamic>? server;
  final bool busy;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const green = Color(0xFF16A34A);
    final local = thisDeviceInfo();
    final s = <String, dynamic>{...local, ...?server?.map((k, v) => MapEntry(k, _clean(v).isEmpty ? local[k] : v))};
    final (icon, kind) = deviceKind(s);
    final name = deviceDisplayName(s);
    final version = _clean(s['app_version']).isEmpty ? AppVersion.value : _clean(s['app_version']);
    final place = [_clean(s['location']), _clean(s['ip'])].where((e) => e.isNotEmpty).join(' · ');
    return Container(
      key: const ValueKey('dev-this-device'),
      padding: const EdgeInsets.fromLTRB(14, 14, 8, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: Color.alphaBlend(green.withValues(alpha: 0.08), cs.surfaceContainerHighest.withValues(alpha: 0.7)),
        border: Border.all(color: green.withValues(alpha: 0.3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Stack(clipBehavior: Clip.none, children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(color: green.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(14)),
              child: Icon(icon, color: green, size: 24),
            ),
            // "Online now" dot.
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(color: green, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2.5)),
              ),
            ),
          ]),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(tr(name), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
                const SizedBox(width: 8),
                Container(
                  key: const ValueKey('dev-this-badge'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: green.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
                  child: Text(tr('เครื่องนี้'), style: theme.textTheme.labelSmall?.copyWith(color: green, fontWeight: FontWeight.w800)),
                ),
              ]),
              Text(
                '${tr(kind)} · v$version',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              Text(
                [tr('ใช้งานอยู่ตอนนี้'), if (place.isNotEmpty) place].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const ValueKey('dev-logout-here'),
            style: TextButton.styleFrom(foregroundColor: nxDangerColor(context), visualDensity: VisualDensity.compact),
            onPressed: busy ? null : onLogout,
            icon: const Icon(NxI.signOut, size: 16),
            label: Text(tr('ออกจากระบบเครื่องนี้')),
          ),
        ),
      ]),
    );
  }
}

/// One other device, one compact row: icon, name (×n when signed in more
/// than once), "kind · v1.2 · 3 ชม.ที่แล้ว", and ›. Tap for details; swipe left signs it out.
class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.sessions, required this.onOpen, required this.onKick});
  final List<Map<String, dynamic>> sessions;
  final VoidCallback onOpen;
  final VoidCallback? onKick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = sessions.first;
    final (icon, kind) = deviceKind(s);
    final name = deviceDisplayName(s);
    final rel = tr(relativeTime(_clean(s['last_seen_at'] ?? s['created_at'])));
    final tint = _isWeb(s) ? const Color(0xFF8B5CF6) : const Color(0xFF0EA5E9);
    final line = [
      if (name != kind) tr(kind),
      if (_clean(s['app_version']).isNotEmpty) 'v${_clean(s['app_version'])}',
      if (rel.isNotEmpty) rel,
    ].join(' · ');
    final row = InkWell(
      key: ValueKey('dev-row-${s['sid']}'),
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: tint.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: tint, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(tr(name), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
                if (sessions.length > 1) ...[
                  const SizedBox(width: 6),
                  Container(
                    key: ValueKey('dev-count-${s['sid']}'),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                    decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(999)),
                    child: Text('×${sessions.length}', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w800)),
                  ),
                ],
              ]),
              if (line.isNotEmpty)
                Text(line, key: ValueKey('dev-line-${s['sid']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          const SizedBox(width: 6),
          Icon(NxI.caretRight, size: 16, color: cs.outline),
        ]),
      ),
    );
    if (onKick == null) return row;
    // Swipe left to sign that device out.
    return Dismissible(
      key: ValueKey('dev-${s['sid']}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) async {
        onKick!();
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 22),
        color: nxDangerColor(context),
        child: const Icon(NxI.signOut, color: Colors.white),
      ),
      child: row,
    );
  }
}

/// Everything known about one device, with its sign-out button.
class _DeviceDetail extends StatelessWidget {
  const _DeviceDetail({required this.s, required this.onKick});
  final Map<String, dynamic> s;
  final VoidCallback? onKick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (icon, kind) = deviceKind(s);
    final browser = browserFromUserAgent(_clean(s['user_agent']));
    final seen = deviceLastActive(s['last_seen_at'] ?? s['created_at']);
    final signedIn = _clean(s['created_at']).isEmpty ? '' : formatThaiField(_clean(s['created_at']), null, year: uiYear);
    final ended = historyEnded(s);
    final endRaw = _clean(s['ended_at']).isEmpty ? _clean(s['revoked_at']) : _clean(s['ended_at']);
    final endedAt = endRaw.isEmpty ? '' : formatThaiField(endRaw, null, year: uiYear);
    Widget fact(IconData i, String label, String value, {Key? key}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 12),
            SizedBox(width: 108, child: Text(tr(label), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
            Expanded(child: Text(value, key: key, style: theme.textTheme.bodyMedium)),
          ]),
        );
    return Padding(
      key: ValueKey('dev-detail-${s['sid']}'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        fact(icon, 'ประเภท', tr(kind)),
        if (browser != null) fact(NxI.globe, 'เบราว์เซอร์', browser),
        if (_clean(s['app_version']).isNotEmpty) fact(NxI.package, 'เวอร์ชันแอป', _clean(s['app_version'])),
        if (_clean(s['location']).isNotEmpty) fact(NxI.mapPin, 'สถานที่', _clean(s['location'])),
        if (_clean(s['ip']).isNotEmpty) fact(NxI.hash, 'IP', _clean(s['ip'])),
        if (seen.isNotEmpty) fact(NxI.clock, ended ? 'ใช้งานครั้งสุดท้าย' : 'ใช้งานล่าสุด', seen, key: ValueKey('dev-seen-${s['sid']}')),
        if (signedIn.isNotEmpty) fact(NxI.signIn, 'เข้าสู่ระบบเมื่อ', signedIn),
        if (ended) ...[
          if (endedAt.isNotEmpty) fact(NxI.signOut, 'ออกจากระบบเมื่อ', endedAt, key: ValueKey('dev-ended-at-${s['sid']}')),
          fact(NxI.info, 'สาเหตุ', tr(historyEndReason(s)), key: ValueKey('dev-ended-reason-${s['sid']}')),
        ],
        if (onKick != null) ...[
          const SizedBox(height: 14),
          FilledButton.icon(
            key: ValueKey('dev-detail-kick-${s['sid']}'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46), backgroundColor: nxDangerColor(context), foregroundColor: Colors.white),
            onPressed: onKick,
            icon: const Icon(NxI.signOut, size: 18),
            label: Text(tr('ออกจากระบบเครื่องนี้')),
          ),
        ],
      ]),
    );
  }
}

/// Two pill tabs: "กำลังใช้ (n)" and "ประวัติ".
class _Tabs extends StatelessWidget {
  const _Tabs({required this.history, required this.active, required this.onChanged});
  final bool history;
  final int active;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget tab(bool h, String label, IconData icon) {
      final on = history == h;
      return Expanded(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            color: on ? cs.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            boxShadow: on ? [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 8, offset: const Offset(0, 2))] : null,
          ),
          child: InkWell(
            key: ValueKey(h ? 'dev-tab-history' : 'dev-tab-active'),
            borderRadius: BorderRadius.circular(999),
            onTap: on
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    onChanged(h);
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 16, color: on ? cs.primary : cs.onSurfaceVariant),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: on ? cs.onSurface : cs.onSurfaceVariant),
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Container(
        key: const ValueKey('dev-tabs'),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: cs.onSurface.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(999)),
        child: Row(children: [
          tab(false, active > 0 ? '${tr('กำลังใช้')} ($active)' : tr('กำลังใช้'), NxI.monitorSmartphone),
          tab(true, tr('ประวัติ'), NxI.history),
        ]),
      ),
    );
  }
}

/// Capsules of the history, combined: time (one of), app / web, still in / ended.
/// Each count is what tapping it would show with the other capsules kept.
class _HistoryFilters extends StatelessWidget {
  const _HistoryFilters({required this.all, required this.range, required this.kind, required this.ended, required this.onChanged});
  final List<Map<String, dynamic>> all;
  final HistoryRange? range;
  final DeviceFilter kind;
  final bool? ended;
  final void Function(HistoryRange?, DeviceFilter, bool?) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    int count({HistoryRange? r, DeviceFilter? k, bool? e, bool keepR = true, bool keepK = true, bool keepE = true}) => filterHistory(
          all,
          range: r ?? (keepR ? range : null),
          kind: k ?? (keepK ? kind : DeviceFilter.all),
          ended: e ?? (keepE ? ended : null),
        ).length;

    Widget chip(String key, String label, IconData? icon, bool on, int n, VoidCallback onTap, {Color? tint}) {
      final c = tint ?? cs.primary;
      final fg = on ? Colors.white : cs.onSurfaceVariant;
      return Material(
          color: on ? c : cs.onSurface.withValues(alpha: 0.05),
          shape: StadiumBorder(side: BorderSide(color: on ? c : cs.outlineVariant.withValues(alpha: 0.7))),
          child: InkWell(
            key: ValueKey('dev-hf-$key'),
            borderRadius: BorderRadius.circular(999),
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 6, 11, 6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 4)],
                Text(tr(label), style: theme.textTheme.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w600)),
                const SizedBox(width: 5),
                Text(
                  '$n',
                  key: ValueKey('dev-hf-$key-n'),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: on ? Colors.white : cs.onSurface,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ]),
            ),
          ),
      );
    }

    final any = range != null || kind != DeviceFilter.all || ended != null;
    // Every capsule in view (wrapping), so the next step of the filter is always visible.
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final r in HistoryRange.values)
          chip(r.name, r.label, null, range == r, count(r: r),
              () => onChanged(range == r ? null : r, kind, ended)),
        chip('app', 'แอป', NxI.deviceMobile, kind == DeviceFilter.app, count(k: DeviceFilter.app),
            () => onChanged(range, kind == DeviceFilter.app ? DeviceFilter.all : DeviceFilter.app, ended),
            tint: const Color(0xFF0EA5E9)),
        chip('web', 'เว็บ', NxI.globe, kind == DeviceFilter.web, count(k: DeviceFilter.web),
            () => onChanged(range, kind == DeviceFilter.web ? DeviceFilter.all : DeviceFilter.web, ended),
            tint: const Color(0xFF8B5CF6)),
        chip('active', 'ยังใช้อยู่', NxI.checkCircle, ended == false, count(e: false),
            () => onChanged(range, kind, ended == false ? null : false),
            tint: const Color(0xFF16A34A)),
        chip('ended', 'ออกจากระบบแล้ว', NxI.signOut, ended == true, count(e: true),
            () => onChanged(range, kind, ended == true ? null : true),
            tint: const Color(0xFF64748B)),
        if (any)
          Material(
            color: Colors.transparent,
            shape: StadiumBorder(side: BorderSide(color: cs.outlineVariant)),
            child: InkWell(
              key: const ValueKey('dev-hf-clear'),
              customBorder: const StadiumBorder(),
              onTap: () => onChanged(null, DeviceFilter.all, null),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(NxI.x, size: 14, color: cs.primary),
                  const SizedBox(width: 4),
                  Text(tr('ล้าง'), style: theme.textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
      ],
    );
  }
}

/// One sign-in: icon, name, "เข้าสู่ระบบ 14:05 · IP", and a status badge
/// (ใช้อยู่ / เครื่องนี้ / the reason it ended).
class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.s, required this.current, required this.onOpen});
  final Map<String, dynamic> s;
  final bool current;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const green = Color(0xFF16A34A);
    final ended = historyEnded(s);
    final (icon, kind) = deviceKind(s);
    final name = deviceDisplayName(s);
    final tint = ended ? cs.onSurfaceVariant : (_isWeb(s) ? const Color(0xFF8B5CF6) : const Color(0xFF0EA5E9));
    final at = _hm(s['created_at']);
    final line = [
      if (at.isNotEmpty) '${tr('เข้าสู่ระบบ')} $at',
      if (name != kind) tr(kind),
      if (_clean(s['ip']).isNotEmpty) _clean(s['ip']),
    ].join(' · ');
    final endAt = _hm(_clean(s['ended_at']).isEmpty ? s['revoked_at'] : s['ended_at']);
    final badge = ended
        ? (endAt.isEmpty ? tr(historyEndReason(s)) : '${tr(historyEndReason(s))} · $endAt')
        : tr(current ? 'เครื่องนี้' : 'ใช้อยู่');
    final badgeColor = ended ? cs.onSurfaceVariant : green;
    return InkWell(
      key: ValueKey('dev-history-${s['sid']}'),
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: tint.withValues(alpha: ended ? 0.1 : 0.13), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: tint, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                tr(name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: ended ? cs.onSurfaceVariant : null),
              ),
              if (line.isNotEmpty) Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 4),
              Container(
                key: ValueKey('dev-history-badge-${s['sid']}'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: badgeColor.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(999)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 6, height: 6, decoration: BoxDecoration(color: badgeColor, shape: BoxShape.circle)),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(badge, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: badgeColor, fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            ]),
          ),
          const SizedBox(width: 6),
          Icon(NxI.caretRight, size: 16, color: cs.outline),
        ]),
      ),
    );
  }
}
