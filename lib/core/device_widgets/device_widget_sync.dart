import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/api_client.dart';
import '../i18n.dart';
import '../recent_records.dart';
import '../entity_modules.dart';
import '../../screens/notifications/notification_center_screen.dart' show relativeTime;

/// Home-screen widgets on the phone (วิดเจ็ตบนหน้าจอโทรศัพท์).
///
/// The widgets are drawn natively (Android: widgets/NxWidgets.kt, iOS: NextxWidgets extension) and
/// refresh themselves with a widget-only token. The app:
///  - mints that token once per (server, user, business) — only when a widget is placed,
///  - pushes fresh data after Home has loaded (at most once a minute, never awaited by the UI),
///  - hands over "ล่าสุด" rows (they live on the phone) and Isaac's summary,
///  - revokes the token at logout.
class DeviceWidgetSync {
  DeviceWidgetSync._({MethodChannel? channel}) : _ch = channel ?? const MethodChannel('nx/device_widgets');
  static DeviceWidgetSync instance = DeviceWidgetSync._();

  @visibleForTesting
  static DeviceWidgetSync forTest(MethodChannel channel, {bool supported = true}) =>
      DeviceWidgetSync._(channel: channel).._supportedOverride = supported;

  final MethodChannel _ch;
  bool? _supportedOverride;
  DateTime? _lastPush;
  Future<void>? _running;

  static const _kDeviceId = 'nx_device_widget_device_id';
  static const _kTokenFor = 'nx_device_widget_token_for';
  static const minInterval = Duration(minutes: 1);

  bool get supported =>
      _supportedOverride ?? (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS));

  String get _platform => defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _ch.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Sections that have a widget on the home screen.
  Future<List<String>> placed() async {
    if (!supported) return const [];
    final r = await _call<List<Object?>>('placed');
    return [for (final x in r ?? const []) if (x is String) x];
  }

  Future<String> _deviceId(SharedPreferences prefs) async {
    var id = prefs.getString(_kDeviceId);
    if (id == null || id.isEmpty) {
      final r = Random.secure();
      id = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await prefs.setString(_kDeviceId, id);
    }
    return id;
  }

  /// After Home loaded: token (first time) + fresh data for the placed widgets. Cheap no-op without widgets.
  Future<void> afterHomeLoaded({
    required ApiClient api,
    required String baseUrl,
    required String? userId,
    required String? businessId,
    required String recentScope,
    List<String>? allowedCharts,
    bool force = false,
  }) {
    if (!supported || userId == null || businessId == null) return Future.value();
    final now = DateTime.now();
    if (!force && _lastPush != null && now.difference(_lastPush!) < minInterval) return Future.value();
    if (_running != null) return _running!;
    _lastPush = now;
    final f = _sync(api: api, baseUrl: baseUrl, userId: userId, businessId: businessId, recentScope: recentScope, allowedCharts: allowedCharts);
    _running = f;
    return f.whenComplete(() => _running = null);
  }

  Future<void> _sync({
    required ApiClient api,
    required String baseUrl,
    required String userId,
    required String businessId,
    required String recentScope,
    List<String>? allowedCharts,
  }) async {
    try {
      // the chart picker on the phone lists only charts this user may see
      if (allowedCharts != null) await _call<bool>('setCharts', {'allowed': allowedCharts});
      final ids = await placed();
      if (ids.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      final lang = L10n.isEn ? 'en' : 'th';
      final key = '$baseUrl|$userId|$businessId';
      final hasToken = await _call<bool>('hasToken') ?? false;
      if (prefs.getString(_kTokenFor) != key || !hasToken) {
        final token = await api.createWidgetToken(deviceId: await _deviceId(prefs), platform: _platform);
        if (token == null) return;
        await _call<bool>('configure', {'token': token, 'baseUrl': baseUrl, 'lang': lang});
        await prefs.setString(_kTokenFor, key);
      } else {
        await _call<bool>('setLang', {'lang': lang});
      }
      if (ids.contains('recent')) await pushRecent(recentScope);
      final list = await api.getWidgetData(ids, lang: lang);
      if (list.isNotEmpty) await _call<bool>('saveData', {'list': jsonEncode(list)});
    } catch (e) {
      debugPrint('[device-widgets] $e');
    }
  }

  static const _recentIcon = {'lead': 'users', 'deal': 'handshake', 'quotation': 'receipt', 'account': 'buildings', 'contact': 'address_book', 'case': 'headset', 'activity': 'calendar_blank', 'job': 'wrench'};
  static const _recentColor = {'lead': '#8B5CF6', 'deal': '#10B981', 'quotation': '#F59E0B', 'account': '#3B82F6', 'contact': '#0EA5E9', 'case': '#EF4444', 'activity': '#EC4899'};

  /// "ล่าสุด" rows → the native widget (records opened in the app, newest first).
  Future<void> pushRecent(String scope) async {
    if (!supported) return;
    await RecentRecords.instance.load(scope);
    final rows = [
      for (final r in RecentRecords.instance.items.value.take(6))
        {
          'title': r['title'] ?? '',
          'sub': moduleLabel(r['module'] ?? ''),
          'deeplink': recordDeepLink(r['module'] ?? '', r['id'] ?? ''),
          // fields of the native "recent" card (same as RecentStrip)
          'icon': _recentIcon[r['module']] ?? 'note',
          'color': _recentColor[r['module']] ?? '#64748B',
          'label': tr(EntityModules.titleOf(r['module'] ?? '')),
          'time': relativeTime(r['at']),
          'link': recordDeepLink(r['module'] ?? '', r['id'] ?? ''),
        },
    ];
    await _call<bool>('saveRecent', {'rows': jsonEncode(rows)});
  }

  /// Isaac finished the Home summary: keep it for the ไอแซคแนะนำ widget (only when that widget is placed).
  Future<void> saveAiSummary(ApiClient api, String text) async {
    if (!supported || text.trim().isEmpty) return;
    try {
      if (!(await placed()).contains('ai')) return;
      await api.saveWidgetAiSummary(text.trim(), lang: L10n.isEn ? 'en' : 'th');
      await _call<bool>('refresh');
    } catch (e) {
      debugPrint('[device-widgets] ai $e');
    }
  }

  /// Logout: revoke this device's widget token and empty the widgets.
  Future<void> signOut(ApiClient api) async {
    if (!supported) return;
    final prefs = await SharedPreferences.getInstance();
    final hadToken = prefs.getString(_kTokenFor) != null;
    await prefs.remove(_kTokenFor);
    _lastPush = null;
    await _call<bool>('clear');
    if (!hadToken) return;
    try {
      await api.revokeWidgetToken(deviceId: await _deviceId(prefs)).timeout(const Duration(milliseconds: 2500));
    } catch (_) {}
  }

  /// Android: ask the launcher to place [sectionId] — or a chart "chart_won:month" — (system dialog). False = not supported here.
  Future<bool> canPin() async => supported && (await _call<bool>('canPin') ?? false);
  Future<bool> pin(String sectionId) async => supported && (await _call<bool>('pin', {'id': sectionId}) ?? false);

  /// Widgets redraw right after a punch from inside the app.
  Future<void> refresh() async {
    if (supported) await _call<bool>('refresh');
  }

  @visibleForTesting
  void resetForTest() {
    _lastPush = null;
    _running = null;
  }

  /// App route that opens a record from the widget.
  static String recordDeepLink(String module, String id) {
    switch (module) {
      case 'activity':
      case 'calendar':
        return '/calendar/$id';
      case 'job':
        return '/jobs/$id';
      case '':
        return '/main';
      default:
        return '/crm/$module/$id';
    }
  }

  static String moduleLabel(String module) {
    const th = {
      'lead': 'ลีด', 'deal': 'ดีล', 'quotation': 'ใบเสนอราคา', 'account': 'บัญชี', 'contact': 'ผู้ติดต่อ', 'case': 'เคส',
      'job': 'งานบริการ', 'product': 'สินค้า', 'activity': 'กิจกรรม', 'asset': 'ทรัพย์สิน',
    };
    const en = {
      'lead': 'Lead', 'deal': 'Deal', 'quotation': 'Quotation', 'account': 'Account', 'contact': 'Contact', 'case': 'Case',
      'job': 'Job', 'product': 'Product', 'activity': 'Activity', 'asset': 'Asset',
    };
    return (L10n.isEn ? en : th)[module] ?? module;
  }
}
