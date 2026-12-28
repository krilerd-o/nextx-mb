import 'nx_swr_cache.dart';
import 'isaac_menu.dart';
import 'menu_hub_prefs.dart';
import '../services/omni/omni_send_queue.dart';
import '../services/calls/call_setup.dart';
import 'dart:async';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'nav_dock.dart';
import 'i18n.dart';
import 'app_theme.dart';

import '../services/api_client.dart';
import '../services/app_lock.dart';
import '../services/chat_upload_manager.dart';
import '../services/device_push_service.dart';
import 'device_widgets/device_widget_sync.dart';
import '../services/offline_queue.dart';
import '../services/lead_register_queue.dart';
import '../services/offline_photos.dart';
import '../services/photo_upload_center.dart';
import '../services/realtime_service.dart';
import '../services/unread_service.dart';
import 'app_version.dart';
import 'auth_errors.dart';
import 'auth_redirect.dart';
import 'menu_access.dart';
import 'invite_link.dart';
import 'recent_accounts.dart';
import 'qr_login.dart';
import '../services/apple_auth.dart';
import 'server_profile.dart';
import '../services/birthday_reminders.dart';
import 'session_ended.dart';
import 'session_state.dart';
import 'ui_font.dart';
import 'shell_tabs.dart';
import 'push_navigation.dart';
import 'hub_selection.dart';
import 'navigation/app_routes.dart';
import 'spaces.dart';
import 'account_servers.dart';
import '../widgets/nx_avatar.dart' show nxPhotoBase;

const String _keyApiBaseUrl = 'api_base_url';
const String _keyThemeMode = 'theme_mode';
const String _keyUserId = 'session_user_id';
const String _keyBusinessId = 'session_business_id';
const String _keyBusinessName = 'session_business_name';
const String _keyEmail = 'session_email';
const String _keyDisplayName = 'session_display_name';
const String _keyPackageCode = 'session_package_code';
const String _keyMenuKeys = 'session_menu_keys';
const String _keyRoleMenuKeys = 'session_role_menu_keys';
const String _keyAiEnabled = 'session_ai_enabled';

/// Socket event NEXTX sends when what this user may see changed.
const String kPermissionsChangedEvent = 'permissions:changed';
const String _keyGettingStartedDone = 'getting_started_done';
const String _keySearchHistory = 'search_history_json';
const String _keyAccentIndex = 'accent_index';
const String _keyAccentKey = 'accent_key';
/// Custom theme colour (colour wheel / HEX) — used when accent_key == 'custom'.
const String _keyAccentCustomHex = 'accent_custom_hex';
const String _keyAccentCustomRecent = 'accent_custom_recent';
const String kCustomAccentKey = 'custom';
const int kCustomAccentRecentMax = 8;

/// '#RRGGBB' of [c] (alpha dropped).
String nxColorHex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// '#abc' / 'abc' / '#AABBCC' → opaque colour, else null.
Color? nxParseHex(String? input) {
  var s = (input ?? '').trim().replaceFirst('#', '');
  if (RegExp(r'^[0-9a-fA-F]{3}$').hasMatch(s)) s = s.split('').map((c) => '$c$c').join();
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(s)) return null;
  return Color(0xFF000000 | int.parse(s, radix: 16));
}

/// Theme colour used until the user picks one: the app icon's deep navy.
const String kDefaultAccentKey = 'navy';
const String _keyUiLocale = 'ui_locale';
const String _keyUiFont = 'ui_font';
const String _keyUiScale = 'ui_scale';
const String _keyNavDock = 'nav_dock';
const String _keyDateFormat = 'date_format_pattern';
const String _keyProfileAvatarB64 = 'profile_avatar_base64';
const String _keyProfileImagename = 'profile_imagename';
const String _keyServerConfirmed = 'server_confirmed';
const String _keyRecentServers = 'recent_servers';
const String _keyPackageId = 'session_package_id';
const String _keySessionExpired = 'session_expired_notice';
const String _keyRecentAccounts = 'recent_accounts_v1';
const String _keyServerInfo = 'server_mobile_info_v1';
const String _keyPunchFailed = 'offline_punch_failed_v1';
const String _keyFieldFailed = 'offline_field_failed_v1';

const _secureTokenKey = 'access_token';

const String _keySpaces = 'spaces_v1';
const String _keySpaceActive = 'spaces_active_v1';
const String _keySpaceAddReturn = 'spaces_add_return_v1';
const String _keyKnownServers = 'known_servers_v1';
String _spaceTokenKey(String id) => 'space_token_$id';

/// Preferences that make up "the current session" — saved per Space and put
/// back when switching, so the rest of the app keeps reading the same keys.
const List<String> _spaceBundleKeys = [
  _keyApiBaseUrl,
  _keyUserId,
  _keyBusinessId,
  _keyBusinessName,
  _keyEmail,
  _keyDisplayName,
  _keyPackageCode,
  _keyMenuKeys,
  _keyRoleMenuKeys,
  _keyPackageId,
  _keyServerConfirmed,
  'offline_checkin_queue_v1',
  _keyPunchFailed,
];
const int _maxAvatarBytes = 400000;

class AppConfig extends ChangeNotifier {
  /// [prefs] (main reads it before `runApp`): the saved look — theme mode, accent, font,
  /// scale, language — is in place for the very first frame. Without it the app starts on
  /// the defaults and switches font / size / colour once the saved values are read.
  AppConfig({SharedPreferences? prefs}) {
    if (prefs != null) _readAppearance(prefs);
    // A new app state starts with no screen data from an earlier one.
    NxSwrCache.instance.reset();
    _api.setOnUnauthorized(_handleUnauthorized);
    _api.setOnSessionEnded(_handleSessionEnded);
    _api.setOnSessionToken(_adoptSessionToken);
    nxPhotoBase = _api.absoluteUrl;
    _load();
  }

  /// Theme colours — the NEXTX web palette (ThemeContext ACCENT_PALETTES):
  /// 15 standard tones, then 8 pastels — led by the app's own deep navy
  /// (the app icon colour, the default).
  static const List<String> accentKeys = [
    'navy', 'orange', 'blue', 'green', 'violet', 'rose', 'teal', 'amber', 'indigo',
    'cyan', 'lime', 'sky', 'red', 'fuchsia', 'emerald', 'slate',
    'pastel_rose', 'pastel_mint', 'pastel_lavender', 'pastel_peach',
    'pastel_sky', 'pastel_lemon', 'pastel_coral', 'pastel_aqua',
  ];

  static const List<Color> accentOptions = [
    AppTheme.primary, Color(0xFFEA580C), Color(0xFF0253CD), Color(0xFF16A34A), Color(0xFF7C3AED),
    Color(0xFFE11D48), Color(0xFF0D9488), Color(0xFFD97706), Color(0xFF4F46E5),
    Color(0xFF0891B2), Color(0xFF65A30D), Color(0xFF0284C7), Color(0xFFDC2626),
    Color(0xFFC026D3), Color(0xFF059669), Color(0xFF475569),
    Color(0xFFF472B6), Color(0xFF34D399), Color(0xFFA78BFA), Color(0xFFFB923C),
    Color(0xFF38BDF8), Color(0xFFFACC15), Color(0xFFFB7185), Color(0xFF2DD4BF),
  ];

  /// Names as on the web (Thai; translated by tr()).
  static const List<String> accentNames = [
    'น้ำเงินเข้ม', 'ส้ม', 'น้ำเงิน', 'เขียว', 'ม่วง', 'กุหลาบ', 'เขียวมะกอก', 'เหลืองอำพัน', 'คราม',
    'ฟ้าคราม', 'มะนาว', 'ฟ้าอ่อน', 'แดง', 'บานเย็น', 'มรกต', 'เทา',
    'พาสเทล โรส', 'พาสเทล มิ้นต์', 'พาสเทล ลาเวนเดอร์', 'พาสเทล พีช',
    'พาสเทล สกาย', 'พาสเทล เลมอน', 'พาสเทล คอรัล', 'พาสเทล อะควา',
  ];

  /// First pastel in [accentOptions] (the palette shows two groups).
  static const int accentPastelStart = 16;

  /// The app's earlier 9-colour palette (saved by index) → web keys.
  static const List<String> _legacyAccentKeys = ['indigo', 'sky', 'emerald', 'amber', 'rose', 'violet', 'teal', 'orange', 'slate'];

  final ApiClient _api = ApiClient();
  final FlutterSecureStorage _secure = const FlutterSecureStorage();
  final OfflineQueue _offlineQueue = OfflineQueue();

  String _apiBaseUrl = resolveApiBaseUrl();
  ThemeMode _themeMode = ThemeMode.system;
  SessionState _session = const SessionState();
  bool _gettingStartedDone = false;
  List<String> _searchHistory = [];
  bool _ready = false;
  int _accentIndex = 0; // navy — the app icon colour (app default)
  Color? _customAccent;
  bool _accentCustom = false;
  List<String> _customAccentRecent = [];
  String _uiLocaleCode = 'th';
  String _uiFontId = kDefaultUiFontId;
  double _uiScale = kDefaultUiScale;
  NxNavDock _navDock = kDefaultNavDock;
  String _dateFormatPattern = 'dd/MM/yyyy HH:mm';
  String? _profileAvatarBase64;
  bool _loggingOut = false;
  bool _serverConfirmed = false;
  List<String> _recentServers = [];
  String? _packageId;
  ShellTabsConfig? _shell;
  bool _sessionExpiredNotice = false;
  bool _manualBusinessPick = false;
  bool _manualPackagePick = false;

  String get apiBaseUrl => _apiBaseUrl;
  ThemeMode get themeMode => _themeMode;
  bool get isReady => _ready;
  SessionState get session => _session;
  bool get isLoggedIn => _session.isLoggedIn;
  bool get hasBusinessContext => _session.hasBusinessContext;
  bool get gettingStartedDone => _gettingStartedDone;
  List<String> get searchHistory => List.unmodifiable(_searchHistory);
  int get accentIndex => _accentIndex;
  Color get accentColor => _accentCustom && _customAccent != null
      ? _customAccent!
      : accentOptions[_accentIndex.clamp(0, accentOptions.length - 1)];

  /// The user picked their own colour (wheel / HEX) instead of a preset.
  bool get accentIsCustom => _accentCustom && _customAccent != null;
  Color? get customAccent => _customAccent;

  /// Recently applied custom colours, newest first ('#RRGGBB').
  List<String> get customAccentRecent => List.unmodifiable(_customAccentRecent);
  String get uiLocaleCode => _uiLocaleCode;

  /// App font (this device only; same choices as the web). Default Google Sans.
  String get uiFontId => _uiFontId;
  String get uiFontFamily => uiFontById(_uiFontId).family;

  /// Whole-app screen scale (text, spacing, icons). Default 95%.
  double get uiScale => _uiScale;

  /// Where the tab menu sits on a tablet / wide screen (this device only).
  NxNavDock get navDock => _navDock;
  String get dateFormatPattern => _dateFormatPattern;
  String? get profileAvatarBase64 => _profileAvatarBase64;

  /// The profile picture saved on the server (users.imagename) — the same one the web shows.
  String? _profileImagename;
  String? get profileImagename => _profileImagename;

  /// URL of [profileImagename], built like the web's buildUploadsFileUrl (absolute URLs as-is,
  /// otherwise `<api>/uploads/<encoded path>`).
  String? get profileAvatarUrl {
    final raw = (_profileImagename ?? '').trim();
    if (raw.isEmpty || raw == 'null' || raw == 'undefined') return null;
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(raw)) return raw;
    final path = raw.replaceFirst(RegExp(r'^/+'), '').replaceFirst(RegExp(r'^(uploads/)+', caseSensitive: false), '');
    final segs = path.split('/').where((e) => e.isNotEmpty).map(Uri.encodeComponent).join('/');
    if (segs.isEmpty) return null;
    return apiClient.absoluteUrl('/uploads/$segs');
  }

  ({String key, ImageProvider? image})? _avatarImage;

  /// Picture for avatars: the server one (same as the web) first, else the copy saved on this phone.
  ///
  /// Memoized: the header watches AppConfig, so this runs on every notify. A new MemoryImage
  /// (its cache key is the byte buffer's identity) meant decoding the base64 and the picture
  /// again on each rebuild; the server photo is kept on disk (cached_network_image).
  ImageProvider? get profileAvatarImage {
    final url = profileAvatarUrl;
    final b64 = _profileAvatarBase64;
    final key = url != null ? 'u:$url' : 'b:${b64?.length ?? 0}:${b64?.hashCode ?? 0}';
    final hit = _avatarImage;
    if (hit != null && hit.key == key) return hit.image;
    ImageProvider? image;
    if (url != null) {
      image = CachedNetworkImageProvider(url);
    } else if (b64 != null && b64.isNotEmpty) {
      try {
        image = MemoryImage(base64Decode(b64.contains(',') ? b64.split(',').last : b64));
      } catch (_) {}
    }
    _avatarImage = (key: key, image: image);
    return image;
  }

  /// The user picked/confirmed a NEXTX server (first-run step).
  bool get serverConfirmed => _serverConfirmed;
  List<String> get recentServers => List.unmodifiable(_recentServers);

  List<RecentAccount> _recentAccounts = const [];

  /// Accounts signed in on this server before (most recent first).
  List<RecentAccount> get recentAccounts => recentAccountsFor(_recentAccounts, _apiBaseUrl);

  Future<void> forgetRecentAccount(RecentAccount a) async {
    _recentAccounts = removeRecentAccount(_recentAccounts, a);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyRecentAccounts, encodeRecentAccounts(_recentAccounts));
    notifyListeners();
  }

  /// After the account was deleted on the server: forget it on this device
  /// (recent-accounts list) and sign this Space out.
  Future<void> signOutDeletedAccount({String? notice}) async {
    final email = (_session.email ?? '').trim();
    if (email.isNotEmpty) {
      await forgetRecentAccount(RecentAccount(server: _apiBaseUrl, loginId: email));
    }
    await logout();
    if (notice != null && notice.isNotEmpty) {
      _loginNotice = notice;
      notifyListeners();
    }
  }

  String? _loginNotice;

  /// One-time message for the login screen (e.g. "บัญชีถูกปิดแล้ว"), shown once.
  String? get loginNotice => _loginNotice;

  /// Returns [loginNotice] and clears it.
  String? takeLoginNotice() {
    final n = _loginNotice;
    _loginNotice = null;
    return n;
  }

  InviteLink? _pendingInvite;

  /// Invite link opened before sign-in / setup finished; used by the
  /// register screen (signed out) or the "join business" prompt (signed in).
  InviteLink? get pendingInvite => _pendingInvite;

  /// Called from the router redirect — no notify (would re-enter routing).
  void stashInvite(InviteLink invite) => _pendingInvite = invite;

  void clearPendingInvite() => _pendingInvite = null;

  MobileServerInfo? _serverInfo;
  DateTime? _serverInfoAt;

  /// What this server offers the app (`/api/health` → `mobile`); null on older servers.
  MobileServerInfo? get serverInfo => _serverInfo;

  UpdateNeed get updateNeed => updateNeedFor(_serverInfo, AppVersion.value);

  @visibleForTesting
  void debugSetServerInfo(MobileServerInfo? info) {
    _serverInfo = info;
    _serverInfoAt = info == null ? null : DateTime.now();
    notifyListeners();
  }

  String get _serverInfoKey => '${_keyServerInfo}_${serverLabel(_apiBaseUrl)}';

  /// Re-reads the server's mobile info (at most every 30 minutes unless [force]).
  Future<void> refreshServerInfo({bool force = false}) async {
    final now = DateTime.now();
    if (!force && _serverInfoAt != null && now.difference(_serverInfoAt!) < const Duration(minutes: 30)) return;
    _serverInfoAt = now;
    Object? body;
    try {
      body = await apiClient.getHealthRaw();
    } catch (_) {
      return; // offline / unreachable: keep the cached value
    }
    if (!isNextxHealth(body)) return;
    final info = MobileServerInfo.fromJson(((body as Map)['data'] as Map)['mobile']);
    final before = jsonEncode(_serverInfo?.toJson());
    _serverInfo = info;
    final prefs = await SharedPreferences.getInstance();
    if (info == null) {
      await prefs.remove(_serverInfoKey);
    } else {
      await prefs.setString(_serverInfoKey, jsonEncode(info.toJson()));
    }
    if (before != jsonEncode(_serverInfo?.toJson())) notifyListeners();
  }

  void _loadServerInfo(SharedPreferences prefs) {
    final raw = prefs.getString(_serverInfoKey);
    try {
      _serverInfo = raw == null ? null : MobileServerInfo.fromJson(jsonDecode(raw));
    } catch (_) {
      _serverInfo = null;
    }
  }

  /// Renewed token from the server (`X-Session-Token`): keep it so the session
  /// only ends after 90 days without use (NEXTX sliding session).
  Future<void> _adoptSessionToken(String fresh) async {
    if (!_session.isLoggedIn || _session.accessToken == fresh) return;
    _session = _session.copyWith(accessToken: fresh);
    try {
      await _secure.write(key: _secureTokenKey, value: fresh);
      final id = _activeSpaceId;
      if (id != null) await _secure.write(key: _spaceTokenKey(id), value: fresh);
    } catch (e) {
      debugPrint('save renewed token: $e');
    }
  }

  String? _authLinkError;

  /// Error from a `moainext://app/login?error=` return (LINE in the system browser).
  String? get authLinkError => _authLinkError;

  void clearAuthLinkError() => _authLinkError = null;

  bool _authLinkBusy = false;
  bool get authLinkBusy => _authLinkBusy;

  /// `moainext://app/login?token=…` from the LINE flow started with `?app=1`.
  /// Called from the router redirect, so the work runs after the current frame.
  /// Last sign-in deep link handed over (the router re-runs its redirect on
  /// every notify; without this the same link was handled again and again —
  /// endless login / merge loops that froze the app after Google sign-in).
  String? _handledAuthLink;

  void handleAuthDeepLink(AuthRedirect r) {
    if (_session.isLoggedIn || _authLinkBusy) return;
    final key = 't:${r.token}|m:${r.mergeIntent}|e:${r.error}';
    if (key == _handledAuthLink) return;
    _handledAuthLink = key;
    Future.microtask(() async {
      if (r.token != null) {
        _authLinkBusy = true;
        _authLinkError = null;
        notifyListeners();
        try {
          await loginWithToken(r.token!);
        } catch (e) {
          _authLinkError = authErrorMessage(e);
        } finally {
          _authLinkBusy = false;
          notifyListeners();
        }
      } else if (r.mergeIntent != null) {
        _pendingGoogleMerge = r.mergeIntent;
        notifyListeners();
      } else if (r.error != null) {
        _authLinkError = authRedirectErrorText(r.error!);
        notifyListeners();
      }
    });
  }

  /// Tests: HTTP adapter for the temporary client used while signed in.
  @visibleForTesting
  HttpClientAdapter? debugTempClientAdapter;

  /// QR login step 1: use the one-time code on the QR's server.
  /// Signed out → the app switches to that server; signed in → a temporary
  /// client, so the current Space is untouched until step 2.
  Future<Map<String, dynamic>> redeemQr(QrLoginLink link) async {
    final url = normalizeServerUrl(link.server);
    if (!_session.isLoggedIn) {
      await setApiBaseUrl(url);
      _api.attachSession(baseUrl: url);
      return _api.qrRedeem(link.code);
    }
    final temp = ApiClient()..attachSession(baseUrl: url);
    final fake = debugTempClientAdapter;
    // ignore: invalid_use_of_visible_for_testing_member
    if (fake != null) temp.debugSetHttpAdapter(fake);
    return temp.qrRedeem(link.code);
  }

  /// QR login step 2 (after the success animation): open the session.
  Future<void> finishQrLogin(QrLoginLink link, Map<String, dynamic> data) async {
    final url = normalizeServerUrl(link.server);
    if (_session.isLoggedIn) {
      await addSpaceWithLogin(baseUrl: url, data: data);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    _recentServers = pushRecentServer(_recentServers, url);
    await prefs.setStringList(_keyRecentServers, _recentServers);
    _serverConfirmed = true;
    await _completeLogin(data, fallbackEmail: '');
  }

  /// QR scanned with the phone camera app → `moainext://app/qr-login?...`.
  QrLoginLink? _pendingQr;
  bool get hasPendingQr => _pendingQr != null;
  QrLoginLink? takePendingQr() {
    final q = _pendingQr;
    _pendingQr = null;
    return q;
  }

  void stashQr(QrLoginLink link) {
    _pendingQr = link;
    notifyListeners();
  }

  /// Google browser sign-in matched an existing account → confirm merge in the app.
  String? _pendingGoogleMerge;
  String? takePendingGoogleMerge() {
    final m = _pendingGoogleMerge;
    _pendingGoogleMerge = null;
    return m;
  }

  /// Joins the business of an invite link with the signed-in account.
  Future<Map<String, dynamic>> joinWithInvite(String token) async {
    final data = await apiClient.requestJoin(inviteToken: token);
    _pendingInvite = null;
    return data;
  }

  /// Package chosen for the current business (`''` = business has no packages).
  bool get hasPackage => _session.packageCode != null;
  String? get packageId => _packageId;

  /// User went back on purpose → show the list instead of auto-selecting.
  bool get manualBusinessPick => _manualBusinessPick;
  bool get manualPackagePick => _manualPackagePick;

  /// Roles + bottom tabs for this user on this server (null = not set up yet).
  ShellTabsConfig? get shellConfig => _shell;
  bool get roleSetupDone => _shell != null;

  /// Set when a 401 logged the user out, so the login screen can explain why.
  bool get sessionExpiredNotice => _sessionExpiredNotice;
  void clearSessionExpiredNotice() {
    if (!_sessionExpiredNotice) return;
    _sessionExpiredNotice = false;
    SharedPreferences.getInstance().then((p) => p.remove(_keySessionExpired));
    notifyListeners();
  }

  /// `host_userId` — keeps per-user settings apart across servers and accounts.
  String get _userScope => '${serverLabel(_apiBaseUrl)}_${_session.userId ?? ''}';
  /// Per server + user key prefix for local UI prefs (list filters, recents…).
  String get prefsScope => _userScope;

  /// [prefsScope] + current business: data that belongs to one business
  /// (recently opened records, cached first pages).
  String get businessScope => '$_userScope|b${_session.businessId ?? ''}';
  String get _shellKey => 'shell_v1_$_userScope';
  String get _lastTabKey => 'last_tab_$_userScope';
  String? _lastTab;
  DateTime? _lastRefreshAt;

  /// Bottom tab open when the app was last used (per user/server).
  String? get lastTab => _lastTab;

  Future<void> setLastTab(String id) async {
    if (_lastTab == id) return;
    _lastTab = id;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastTabKey, id);
  }

  /// Re-reads /api/me + menus when coming back to the app, at most every
  /// [minGap] — an admin's permission change then shows up without logout.
  Future<void> refreshSessionIfStale({Duration minGap = const Duration(minutes: 5)}) async {
    if (!_session.isLoggedIn || !_session.hasBusinessContext) return;
    final now = DateTime.now();
    if (!shouldRefreshSession(_lastRefreshAt, now, minGap)) return;
    _lastRefreshAt = now;
    try {
      await refreshServerInfo();
      await refreshSession();
    } catch (_) {}
  }
  String _lastPackageKey(String businessId) => 'last_package_${serverLabel(_apiBaseUrl)}_${_session.userId ?? ''}_$businessId';

  /// Bottom tabs for the current permissions (fixed "เมนู" tab not included).
  List<String> get shellTabs => resolveShellTabs(
        roles: _shell?.roles ?? const [],
        custom: _shell?.tabs,
        allowed: (keys) => MenuAccess.any(_session, keys),
        session: _session,
      );

  @visibleForTesting
  @visibleForTesting
  void debugSetProfileImagename(String? v) {
    _profileImagename = v;
    notifyListeners();
  }

  void debugOverrideSession(SessionState session) {
    _session = session;
    notifyListeners();
  }

  ApiClient get apiClient {
    _api.attachSession(
      baseUrl: _apiBaseUrl,
      accessToken: _session.accessToken,
      userId: _session.userId,
      businessId: _session.businessId,
      packageCode: _session.packageCode,
    );
    return _api;
  }

  String get initialRouteName {
    if (!_ready) return 'splash';
    if (!_session.isLoggedIn) return 'login';
    if (!_session.hasBusinessContext) return 'hub';
    if (!hasPackage) return 'package';
    if (!roleSetupDone) return 'roleSetup';
    return 'main';
  }

  bool _isLegacyLocalUrl(String url) {
    final u = url.trim();
    return u.contains('localhost:4000') ||
        u.contains('127.0.0.1:4000') ||
        u.contains('10.0.2.2:4000');
  }

  /// How the app looks on this device (no session data).
  void _readAppearance(SharedPreferences prefs) {
    final modeIndex = prefs.getInt(_keyThemeMode);
    if (modeIndex != null && modeIndex >= 0 && modeIndex <= 2) {
      _themeMode = ThemeMode.values[modeIndex];
    }
    // Saved by web key; older installs saved an index into the 9-colour palette.
    var accentKey = prefs.getString(_keyAccentKey);
    if (accentKey == null) {
      final legacy = prefs.getInt(_keyAccentIndex);
      accentKey = legacy != null && legacy >= 0 && legacy < _legacyAccentKeys.length ? _legacyAccentKeys[legacy] : kDefaultAccentKey;
    }
    _customAccent = nxParseHex(prefs.getString(_keyAccentCustomHex));
    _customAccentRecent = [
      for (final h in prefs.getStringList(_keyAccentCustomRecent) ?? const <String>[])
        if (nxParseHex(h) != null) nxColorHex(nxParseHex(h)!),
    ];
    _accentCustom = accentKey == kCustomAccentKey && _customAccent != null;
    final ai = accentKeys.indexOf(accentKey);
    _accentIndex = ai < 0 ? accentKeys.indexOf(kDefaultAccentKey) : ai;
    _uiLocaleCode = prefs.getString(_keyUiLocale) == 'en' ? 'en' : 'th';
    _uiFontId = resolveUiFontId(prefs.getString(_keyUiFont));
    _uiScale = resolveUiScale(prefs.getDouble(_keyUiScale));
    _navDock = resolveNavDock(prefs.getString(_keyNavDock));
    L10n.set(_uiLocaleCode);
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    // Screens that must read a saved choice before their first frame.
    MenuHubPrefs.attach(prefs);
    IsaacAccessCache.attach(prefs);
    final savedUrl = prefs.getString(_keyApiBaseUrl);
    // Old builds stored a local dev URL by default; a server the user picked
    // (confirmed) is kept as it is, local or not.
    final confirmedServer = prefs.getBool(_keyServerConfirmed) ?? false;
    final loaded = (savedUrl == null || savedUrl.isEmpty || (!confirmedServer && _isLegacyLocalUrl(savedUrl)))
        ? kDefaultApiBaseUrl
        : savedUrl;
    _apiBaseUrl = resolveApiBaseUrl(loaded);
    _readAppearance(prefs);
    _gettingStartedDone = prefs.getBool(_keyGettingStartedDone) ?? false;
    _dateFormatPattern = prefs.getString(_keyDateFormat) ?? 'dd/MM/yyyy HH:mm';
    _recentServers = prefs.getStringList(_keyRecentServers) ?? const [];
    _recentAccounts = decodeRecentAccounts(prefs.getString(_keyRecentAccounts));
    _sessionExpiredNotice = prefs.getBool(_keySessionExpired) ?? false;
    _packageId = prefs.getString(_keyPackageId);
    var token = await _secure.read(key: _secureTokenKey);
    if (token == 'demo-token') {
      token = null;
      await _secure.delete(key: _secureTokenKey);
    }
    final uid = prefs.getString(_keyUserId);
    final bid = prefs.getString(_keyBusinessId);
    final bname = prefs.getString(_keyBusinessName);
    final email = prefs.getString(_keyEmail);
    final display = prefs.getString(_keyDisplayName);
    final pkg = prefs.getString(_keyPackageCode);
    final menusRaw = prefs.getString(_keyMenuKeys);
    final roleRaw = prefs.getString(_keyRoleMenuKeys);
    final roleMenus = roleRaw == null || roleRaw.isEmpty ? null : roleRaw.split(',').where((e) => e.isNotEmpty).toList();
    List<String>? menus;
    if (menusRaw != null && menusRaw.isNotEmpty) {
      menus = menusRaw.split(',').where((e) => e.isNotEmpty).toList();
    }
    _jsonSearchHistory(prefs.getString(_keySearchHistory));
    _profileAvatarBase64 = prefs.getString(_keyProfileAvatarB64);
    _profileImagename = prefs.getString(_keyProfileImagename);
    _session = SessionState(
      accessToken: token,
      userId: uid,
      businessId: bid,
      businessName: bname,
      email: email,
      displayName: display,
      packageCode: pkg,
      menuKeys: menus,
      menusLoaded: menus != null,
      roleMenuKeys: roleMenus,
      aiEnabled: prefs.getBool(_keyAiEnabled) ?? true,
    );
    _api.attachSession(
      baseUrl: _apiBaseUrl,
      accessToken: token,
      userId: uid,
      businessId: bid,
      packageCode: pkg,
    );
    // Existing installs were already on a server: don't make them pick again.
    _serverConfirmed = (prefs.getBool(_keyServerConfirmed) ?? false) || (token != null && token.isNotEmpty);
    _spaces = decodeSpaces(prefs.getString(_keySpaces));
    _activeSpaceId = prefs.getString(_keySpaceActive);
    _addReturnId = prefs.getString(_keySpaceAddReturn);
    await _loadUserScoped(prefs);
    await _loadAccountServers(prefs);
    await AppLock.instance.load(loggedIn: _session.isLoggedIn);
    _loadServerInfo(prefs);
    _ready = true;
    notifyListeners();
    refreshServerInfo().catchError((Object e) {
      debugPrint('server info: $e');
    });
    if (_session.isLoggedIn) {
      // Each step on its own: opening the app offline (refreshSession fails)
      // must still connect live chat and push — the socket reconnects by itself
      // and [ensureLive] retries the rest when the network is back.
      var live = true;
      try {
        await refreshSession();
        _liveNeedsRetry = false;
      } catch (e) {
        // Only "could not reach the server" keeps going offline; any other
        // failure (rejected / broken session) stays as before: nothing starts.
        live = _isOfflineError(e);
        _liveNeedsRetry = live;
      }
      if (live && _session.isLoggedIn) {
        _connectRealtime();
        try {
          await flushOfflineQueue();
        } catch (_) {}
        try {
          await DevicePushService.instance.sync(this);
        } catch (_) {}
        unawaited(syncAccountServers());
      }
      notifyListeners();
    }
  }

  /// The start-up session refresh failed (offline): redo it and push sync later.
  bool _liveNeedsRetry = false;

  static bool _isOfflineError(Object e) =>
      (e is ApiException && e.statusCode == 0) ||
      (e is DioException &&
          (e.type == DioExceptionType.connectionError ||
              e.type == DioExceptionType.connectionTimeout ||
              e.type == DioExceptionType.sendTimeout ||
              e.type == DioExceptionType.receiveTimeout));

  /// Back online / back to the app: make sure live chat, unread counts and
  /// push registration are up (the app may have started offline).
  Future<void> ensureLive() async {
    if (!_session.isLoggedIn) return;
    if (!RealtimeService.instance.isActive) _connectRealtime();
    if (!_liveNeedsRetry) return;
    try {
      await refreshSession();
      _liveNeedsRetry = false;
    } catch (_) {
      return;
    }
    if (!_session.isLoggedIn) return;
    _connectRealtime();
    try {
      await DevicePushService.instance.sync(this);
    } catch (_) {}
    notifyListeners();
  }

  void _jsonSearchHistory(String? raw) {
    if (raw == null || raw.isEmpty) {
      _searchHistory = [];
      return;
    }
    _searchHistory = raw.split('|||').where((e) => e.isNotEmpty).toList();
  }

  bool _sessionRevokedNotice = false;

  /// Signed out because another device used "sign out this device / all devices".
  bool get sessionRevokedNotice => _sessionRevokedNotice;

  SessionEnded? _sessionEnded;

  /// Why the server signed this device out (usage mode, auto sign-out, admin, business rule) —
  /// the login screen shows it in a dialog once ([takeSessionEnded]).
  SessionEnded? get sessionEnded => _sessionEnded;
  SessionEnded? takeSessionEnded() {
    final e = _sessionEnded;
    _sessionEnded = null;
    return e;
  }

  void _handleUnauthorized() {
    if (_loggingOut || !_session.isLoggedIn) return;
    _sessionRevokedNotice = _api.lastUnauthorizedRevoked;
    _sessionEnded = _api.lastSessionEnded;
    _sessionExpiredNotice = true;
    SharedPreferences.getInstance().then((p) => p.setBool(_keySessionExpired, true));
    logout();
  }

  /// Signed out by NEXTX (revoked header on any response, socket `auth:session_ended` /
  /// `auth:force_logout`, or a business security rule) → sign out here and explain.
  void _handleSessionEnded(SessionEnded ended) {
    if (_loggingOut || !_session.isLoggedIn) return;
    _sessionRevokedNotice = true;
    _sessionEnded = ended;
    _sessionExpiredNotice = true;
    SharedPreferences.getInstance().then((p) => p.setBool(_keySessionExpired, true));
    logout();
  }

  StreamSubscription<RealtimeEvent>? _sessionEndedSub;

  void _listenSessionEnded() {
    _sessionEndedSub?.cancel();
    _sessionEndedSub = RealtimeService.instance.events
        .where((e) => e.type == 'auth:session_ended' || e.type == 'auth:force_logout')
        .listen((e) => _handleSessionEnded(SessionEnded.fromMap(e.data)));
  }

  StreamSubscription<RealtimeEvent>? _permissionsSub;
  Future<void>? _permissionsRefresh;
  bool _permissionsAgain = false;

  /// An admin changed Package menus / role / permission set (NEXTX `permissions:changed`):
  /// reload the menus now. Open pages that are no longer allowed are left by the router
  /// guard (it listens to this config).
  void _listenPermissionsChanged() {
    _permissionsSub?.cancel();
    _permissionsSub = RealtimeService.instance.on(kPermissionsChangedEvent).listen((e) {
      final bid = e.data['business_id']?.toString();
      if (bid != null && bid.isNotEmpty && bid != _session.businessId) return;
      unawaited(handlePermissionsChanged());
    });
  }

  /// One refresh at a time; a change that arrives meanwhile runs one more refresh after it,
  /// so the last change is never lost. Completes when the menus are up to date.
  @visibleForTesting
  Future<void> handlePermissionsChanged({Future<void> Function()? refresh}) {
    final running = _permissionsRefresh;
    if (running != null) {
      _permissionsAgain = true;
      return running;
    }
    final run = () async {
      do {
        _permissionsAgain = false;
        if (!isLoggedIn) break;
        try {
          await (refresh ?? refreshSession)();
        } catch (err) {
          debugPrint('[permissions:changed] refreshSession: $err');
        }
      } while (_permissionsAgain);
    }();
    _permissionsRefresh = run.whenComplete(() => _permissionsRefresh = null);
    return _permissionsRefresh!;
  }

  Future<void> _loadUserScoped([SharedPreferences? p]) async {
    final prefs = p ?? await SharedPreferences.getInstance();
    final uid = _session.userId;
    if (uid == null || uid.isEmpty) {
      _shell = null;
      return;
    }
    _shell = ShellTabsConfig.decode(prefs.getString(_shellKey));
    final last = prefs.getString(_lastTabKey);
    _lastTab = last == null ? null : currentTabId(last);
    // Users who finished the old "getting started" keep a working default bar.
    if (_shell == null && _gettingStartedDone) {
      _shell = const ShellTabsConfig(roles: ['general']);
      await prefs.setString(_shellKey, _shell!.encode());
    }
  }

  /// Saves roles/tabs for this user on this server.
  Future<void> saveShellConfig(ShellTabsConfig config) async {
    _shell = config;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_shellKey, config.encode());
    notifyListeners();
    // Same roles / tabs on the user's other devices (servers with feature `prefs_mobile`).
    if (_serverInfo?.has('prefs_mobile') ?? false) {
      apiClient.saveMobileShell(config.toJson()).catchError((Object e) {
        debugPrint('mobile_shell sync: $e');
      });
    }
  }

  /// Picks (and verifies) the NEXTX server. Switching servers signs out first.
  Future<void> selectServer(String url) async {
    final normalized = normalizeServerUrl(url);
    if (normalized.isEmpty) return;
    final changed = normalized != _apiBaseUrl;
    if (changed && _session.isLoggedIn) await logout();
    final prefs = await SharedPreferences.getInstance();
    _recentServers = pushRecentServer(_recentServers, normalized);
    await prefs.setStringList(_keyRecentServers, _recentServers);
    await prefs.setBool(_keyServerConfirmed, true);
    _serverConfirmed = true;
    await setApiBaseUrl(normalized);
    _loadServerInfo(prefs);
    refreshServerInfo(force: true).catchError((Object e) {
      debugPrint('server info: $e');
    });
  }

  /// Back to the server step (from the login screen).
  Future<void> resetServerChoice() async {
    _serverConfirmed = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyServerConfirmed, false);
    notifyListeners();
  }

  Future<void> forgetRecentServer(String url) async {
    _recentServers = _recentServers.where((e) => e != url).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyRecentServers, _recentServers);
    notifyListeners();
  }

  void _connectRealtime() {
    final token = _session.accessToken;
    if (token == null || token.isEmpty) return;
    RealtimeService.instance.connect(
      baseUrl: _apiBaseUrl,
      token: token,
      businessId: _session.businessId,
    );
    _listenSessionEnded();
    _listenPermissionsChanged();
    UnreadNotifications.instance.refresh(apiClient);
    PendingApprovals.instance.refresh(apiClient, userId: _session.userId);
    if (_session.canAccess('social-platform')) OmniUnread.instance.refresh(apiClient);
    if (_session.canAccess(MenuAccess.camp)) {
      ChatUnread.instance.refresh(apiClient);
      // files that were still going up when the app was closed carry on now (not only when the room opens)
      unawaited(ChatUploadManager.instance.attach(apiClient, businessScope));
    }
    if (_serverInfo?.has('chat_v4') ?? false) unawaited(apiClient.ensureChatFileToken());
    bindCalls(this);
    unawaited(syncServerLanguage());
  }

  /// Prefs key: the language last saved on this server for this account.
  String get _serverLangKey => 'server_lang_v1|$_apiBaseUrl|${_session.userId ?? ''}';

  /// Tells the server which language to write my notifications in
  /// (`PUT /api/me/language`): when the language changes, and once per
  /// account / server when it does not know yet. Older servers (404) and
  /// errors are ignored — it is tried again at the next start.
  Future<void> syncServerLanguage({bool force = false}) async {
    if (!isLoggedIn) return;
    final lang = _uiLocaleCode;
    final key = _serverLangKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!force && prefs.getString(key) == lang) return;
      await _api.setMyLanguage(lang);
      await prefs.setString(key, lang);
    } catch (e) {
      debugPrint('[lang] server: $e');
    }
  }

  Future<void> setApiBaseUrl(String url) async {
    final trimmed = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return;
    _apiBaseUrl = trimmed;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyApiBaseUrl, trimmed);
    _api.attachSession(
      baseUrl: trimmed,
      accessToken: _session.accessToken,
      userId: _session.userId,
      businessId: _session.businessId,
      packageCode: _session.packageCode,
    );
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyThemeMode, mode.index);
    notifyListeners();
  }

  Future<void> setAccentIndex(int index) async {
    final maxI = accentOptions.length - 1;
    _accentIndex = index < 0 ? 0 : (index > maxI ? maxI : index);
    _accentCustom = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyAccentKey, accentKeys[_accentIndex]);
    notifyListeners();
  }

  /// Use [color] (from the colour wheel / HEX) as the theme colour.
  Future<void> setCustomAccent(Color color) async {
    final c = color.withAlpha(0xFF);
    final hex = nxColorHex(c);
    _customAccent = c;
    _accentCustom = true;
    _customAccentRecent = [hex, ..._customAccentRecent.where((h) => h != hex)].take(kCustomAccentRecentMax).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyAccentCustomHex, hex);
    await prefs.setStringList(_keyAccentCustomRecent, _customAccentRecent);
    await prefs.setString(_keyAccentKey, kCustomAccentKey);
    notifyListeners();
  }

  Future<void> setUiFont(String id) async {
    final f = resolveUiFontId(id);
    if (f == _uiFontId) return;
    _uiFontId = f;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyUiFont, f);
  }

  Future<void> setUiScale(double v) async {
    final x = resolveUiScale(v);
    if (x == _uiScale) return;
    _uiScale = x;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyUiScale, x);
  }

  Future<void> setNavDock(NxNavDock d) async {
    if (d == _navDock) return;
    _navDock = d;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyNavDock, d.id);
  }

  /// Switches the whole app's language at once. When the app's switch layer
  /// is mounted it covers the screen with a short animation and swaps the
  /// strings underneath, so nothing flickers half-translated.
  Future<void> setUiLocaleCode(String code) async {
    final c = code == 'en' ? 'en' : 'th';
    if (c == _uiLocaleCode) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyUiLocale, c);
    void apply() {
      _uiLocaleCode = c;
      L10n.set(c);
      notifyListeners();
      unawaited(syncServerLanguage(force: true));
    }

    final switcher = L10n.switcher;
    if (switcher != null) {
      await switcher(c, apply);
    } else {
      apply();
    }
  }

  Future<void> setDateFormatPattern(String pattern) async {
    _dateFormatPattern = pattern;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDateFormat, pattern);
    notifyListeners();
  }

  Future<void> uploadProfileAvatarToServer() async {
    final picker = ImagePicker();
    final x = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 720,
      maxHeight: 720,
      imageQuality: 82,
    );
    if (x == null) return;
    final bytes = await x.readAsBytes();
    final res = await apiClient.uploadAvatar(
      MultipartFile.fromBytes(bytes, filename: x.name),
    );
    _profileAvatarBase64 = base64Encode(bytes);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyProfileAvatarB64, _profileAvatarBase64!);
    final saved = res['imagename']?.toString();
    if (saved != null && saved.isNotEmpty) {
      _profileImagename = saved;
      await prefs.setString(_keyProfileImagename, saved);
    }
    notifyListeners();
  }

  Future<String?> pickAndStoreProfileAvatar() async {
    final picker = ImagePicker();
    final x = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 720,
      maxHeight: 720,
      imageQuality: 82,
    );
    if (x == null) return null;
    final bytes = await x.readAsBytes();
    if (bytes.length > _maxAvatarBytes) {
      return 'รูปใหญ่เกินไป (จำกัด ~${_maxAvatarBytes ~/ 1000} KB หลังบีบอัด)';
    }
    final b64 = base64Encode(bytes);
    _profileAvatarBase64 = b64;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyProfileAvatarB64, b64);
    notifyListeners();
    return null;
  }

  Future<void> clearProfileAvatar() async {
    _profileAvatarBase64 = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyProfileAvatarB64);
    notifyListeners();
  }

  String _displayFromUser(Map<String, dynamic>? user, String email) {
    if (user == null) return email;
    final first = user['first_name'] ?? user['first_name_th'];
    final last = user['last_name'] ?? user['last_name_th'];
    final name = [first, last].where((e) => e != null && e.toString().trim().isNotEmpty).join(' ');
    if (name.isNotEmpty) return name;
    return user['user_name']?.toString() ?? email;
  }

  Future<void> loginWithPassword({
    required String email,
    required String password,
  }) async {
    _api.attachSession(baseUrl: _apiBaseUrl);
    final data = await _api.login(email: email, password: password, remember: true);
    _offerCredentials = (email: email, password: password, at: DateTime.now());
    await _completeLogin(data, fallbackEmail: email);
  }

  /// Sends a one-time sign-in code to [email] (`/api/auth/otp/email/request`).
  Future<void> requestEmailOtp(String email) async {
    _api.attachSession(baseUrl: _apiBaseUrl);
    await _api.requestEmailOtp(email);
  }

  /// Signs in with the emailed code. Accounts that need linking confirm on the web.
  Future<void> loginWithEmailOtp({required String email, required String code}) async {
    _api.attachSession(baseUrl: _apiBaseUrl);
    final data = await _api.verifyEmailOtp(email: email, code: code);
    _throwIfLinkNeeded(data);
    await _completeLogin(data, fallbackEmail: email);
  }

  /// Sends a sign-in code by SMS (`/api/auth/otp/sms/request`).
  Future<void> requestSmsOtp(String phone) async {
    _api.attachSession(baseUrl: _apiBaseUrl);
    await _api.requestSmsOtp(phone);
  }

  Future<void> loginWithSmsOtp({required String phone, required String code}) async {
    _api.attachSession(baseUrl: _apiBaseUrl);
    final data = await _api.verifySmsOtp(phone: phone, code: code);
    _throwIfLinkNeeded(data);
    await _completeLogin(data, fallbackEmail: '');
  }

  void _throwIfLinkNeeded(Map<String, dynamic> data) {
    if (data['needLinkConfirm'] == true) {
      throw LinkConfirmRequired(data['intentToken']?.toString() ?? '', method: data['method']?.toString());
    }
  }

  /// Confirms linking a new sign-in method to an existing account.
  Future<void> confirmLink(String intentToken) async {
    _api.attachSession(baseUrl: _apiBaseUrl);
    final data = await _api.linkConfirm(intentToken);
    await _completeLogin(data, fallbackEmail: '');
  }

  /// Google ID token (from native Google Sign-In) → NEXTX session.
  Future<void> loginWithGoogleIdToken(String idToken) async {
    _api.attachSession(baseUrl: _apiBaseUrl);
    final data = await _api.googleOneTap(idToken);
    if (data['need_merge'] == true) {
      throw GoogleMergeRequired(data['merge_intent']?.toString() ?? '');
    }
    await _completeLogin(data, fallbackEmail: '');
  }

  /// Apple identity token (Sign in with Apple, iOS) → NEXTX session.
  /// An existing account found by Apple's verified email asks to link first.
  Future<void> loginWithAppleIdToken(String identityToken, {String? authorizationCode}) async {
    _api.attachSession(baseUrl: _apiBaseUrl);
    final Map<String, dynamic> data;
    try {
      data = await _api.appleLogin(identityToken, authorizationCode: authorizationCode);
    } on ApiEnvelopeException catch (e) {
      if (e.statusCode == 401) throw const AppleAuthError('ยืนยันตัวตนกับ Apple ไม่สำเร็จ ลองใหม่อีกครั้ง');
      rethrow;
    } on ApiException catch (e) {
      // Plain 404 = this NEXTX server has no Apple sign-in yet.
      if (e.statusCode == 404) throw const AppleAuthError('เซิร์ฟเวอร์นี้ยังไม่รองรับการเข้าสู่ระบบด้วย Apple — ใช้อีเมล, OTP หรือ LINE');
      rethrow;
    }
    _throwIfLinkNeeded(data);
    await _completeLogin(data, fallbackEmail: '');
  }

  Future<void> confirmGoogleMerge(String intentToken) async {
    _api.attachSession(baseUrl: _apiBaseUrl);
    final data = await _api.googleMergeConfirm(intentToken);
    await _completeLogin(data, fallbackEmail: '');
  }

  /// JWT captured from the LINE login redirect (`/login?token=`).
  Future<void> loginWithToken(String token) async {
    _api.attachSession(baseUrl: _apiBaseUrl, accessToken: token);
    final me = await _api.getMe();
    await _completeLogin({
      'token': token,
      'user': me['user'],
      'business': me['business'],
    }, fallbackEmail: '');
  }

  /// Register; returns true when the account still needs admin approval.
  Future<bool> registerAccount({
    required String fullName,
    required String email,
    required String password,
    String? serialKey,
    String? businessName,
    String? inviteToken,
  }) async {
    _api.attachSession(baseUrl: _apiBaseUrl);
    final withKey = (serialKey != null && serialKey.trim().isNotEmpty) || (inviteToken ?? '').isNotEmpty;
    final data = await _api.register(
      fullName: fullName,
      email: email,
      password: password,
      signupType: withKey ? 'with_key' : 'without_key',
      serialKey: serialKey?.trim(),
      businessName: businessName,
      inviteToken: inviteToken,
    );
    if ((inviteToken ?? '').isNotEmpty) _pendingInvite = null;
    if (data['pending'] == true || data['token'] == null) return true;
    await _completeLogin(data, fallbackEmail: email);
    return false;
  }

  /// Stores the session returned by any NEXTX login endpoint (`{token, user, business}`).
  bool get hasPendingGoogleMerge => _pendingGoogleMerge != null;

  Future<void> _completeLogin(Map<String, dynamic> data, {required String fallbackEmail}) async {
    final email = fallbackEmail;
    final token = data['token']?.toString();
    if (token == null || token.isEmpty) {
      throw ApiException(500, 'ไม่พบ token จากเซิร์ฟเวอร์');
    }
    final user = asStringKeyedMap(data['user']);
    final business = asStringKeyedMap(data['business']);
    final uid = user?['id']?.toString() ?? '';
    final emailOut = user?['email1']?.toString() ?? email;
    await _secure.write(key: _secureTokenKey, value: token);
    final prefs = await SharedPreferences.getInstance();
    final loginId = email.trim().isNotEmpty ? email.trim() : emailOut;
    if (loginId.isNotEmpty) {
      _recentAccounts = pushRecentAccount(
          _recentAccounts, RecentAccount(server: _apiBaseUrl, loginId: loginId, name: _displayFromUser(user, emailOut)));
      await prefs.setString(_keyRecentAccounts, encodeRecentAccounts(_recentAccounts));
    }
    await prefs.setString(_keyUserId, uid);
    await prefs.setString(_keyEmail, emailOut);
    await prefs.setString(_keyDisplayName, _displayFromUser(user, emailOut));
    final bid = business?['id']?.toString();
    if (bid != null && bid.isNotEmpty) {
      await prefs.setString(_keyBusinessId, bid);
      await prefs.setString(_keyBusinessName, business?['business_name']?.toString() ?? '');
    } else {
      await prefs.remove(_keyBusinessId);
      await prefs.remove(_keyBusinessName);
    }
    // Package is chosen next (picker auto-selects the default / only one).
    await prefs.remove(_keyPackageCode);
    await prefs.remove(_keyPackageId);
    await prefs.remove(_keyMenuKeys);
    _packageId = null;
    _sessionExpiredNotice = false;
    await prefs.remove(_keySessionExpired);
    _session = SessionState(
      accessToken: token,
      userId: uid,
      businessId: bid,
      businessName: business?['business_name']?.toString(),
      email: emailOut,
      displayName: _displayFromUser(user, emailOut),
    );
    _api.attachSession(
      baseUrl: _apiBaseUrl,
      accessToken: token,
      userId: uid,
      businessId: bid,
    );
    await _loadUserScoped(prefs);
    await _loadAccountServers(prefs);
    notifyListeners();
    // Signed in from here on: the screen moves on now. Profile refresh is
    // bounded; push / offline queue / realtime run in the background so a
    // slow push service (GBox / microG) can never hold the login spinner.
    try {
      await refreshSession().timeout(const Duration(seconds: 12));
    } catch (e) {
      debugPrint('[login] refreshSession after login: $e');
    }
    _connectRealtime();
    unawaited(_afterLoginBackground());
    unawaited(_afterLoginServers());
  }

  /// After a sign-in: this server belongs to the account now; sync the list
  /// and offer the account's other servers that are not on this phone.
  Future<void> _afterLoginServers() async {
    try {
      await _syncActiveSpace();
      await _touchAccountServer(_apiBaseUrl);
      await syncAccountServers(offer: !addingSpace);
    } catch (e) {
      debugPrint('[login] servers: $e');
    }
  }

  Future<void> _afterLoginBackground() async {
    try {
      await flushOfflineQueue();
    } catch (e) {
      debugPrint('[login] offline queue: $e');
    }
    try {
      await DevicePushService.instance.sync(this).timeout(const Duration(seconds: 20));
    } catch (e) {
      debugPrint('[login] push sync: $e');
    }
    if (_session.isLoggedIn) notifyListeners();
  }

  Future<void> syncPushToken() async {
    await DevicePushService.instance.sync(this);
    notifyListeners();
  }

  Future<void> refreshSession() async {
    if (!_session.isLoggedIn) return;
    _api.attachSession(
      baseUrl: _apiBaseUrl,
      accessToken: _session.accessToken,
      userId: _session.userId,
      businessId: _session.businessId,
      packageCode: _session.packageCode,
    );
    final me = await _api.getMe();
    final user = asStringKeyedMap(me['user']);
    final business = asStringKeyedMap(me['business']);
    final uid = user?['id']?.toString() ?? me['userId']?.toString() ?? _session.userId;
    final email = user?['email1']?.toString() ?? _session.email;
    if (user != null && user.containsKey('imagename')) {
      final img = user['imagename']?.toString().trim();
      _profileImagename = (img == null || img.isEmpty || img == 'null') ? null : img;
      final p = await SharedPreferences.getInstance();
      if (_profileImagename == null) {
        await p.remove(_keyProfileImagename);
      } else {
        await p.setString(_keyProfileImagename, _profileImagename!);
      }
    }
    final bid = business?['id']?.toString() ?? me['businessId']?.toString() ?? _session.businessId;
    final bname = business?['business_name']?.toString() ?? _session.businessName;
    List<String>? menus;
    final superadmin = me['is_superadmin'] == true ||
        user?['is_superadmin'] == true ||
        user?['is_superadmin'] == 1;
    // Package is picked explicitly (PackagePickerScreen); null = not chosen yet.
    final pkg = _session.packageCode;
    // Same as the web: menus = package ∩ role permissions (GET /api/me/menus?package=).
    if (pkg != null && pkg.isNotEmpty && bid != null) {
      try {
        menus = await _api.getMenuKeys(packageCode: pkg);
      } catch (_) {
        // Offline / server error: keep the last known menus (never fall back to "everything").
        menus = _session.menuKeys ?? const <String>[];
      }
    }
    final allowed = me['allowed_menu_keys'];
    if (menus == null && allowed is List) {
      menus = allowed.map((e) => e.toString()).toList();
    }
    final prefs = await SharedPreferences.getInstance();
    if (uid != null) await prefs.setString(_keyUserId, uid);
    if (email != null) await prefs.setString(_keyEmail, email);
    if (bid != null && bid.isNotEmpty) {
      await prefs.setString(_keyBusinessId, bid);
      await prefs.setString(_keyBusinessName, bname ?? '');
    }
    if (pkg != null) await prefs.setString(_keyPackageCode, pkg);
    if (menus != null) {
      await prefs.setString(_keyMenuKeys, menus.join(','));
    } else {
      // Unrestricted now (no Package / role limit): drop the old list so it cannot come back.
      await prefs.remove(_keyMenuKeys);
    }
    final roleKeys = allowed is List && allowed.isNotEmpty ? allowed.map((e) => e.toString()).toList() : null;
    await prefs.setString(_keyRoleMenuKeys, roleKeys?.join(',') ?? '');
    final aiEnabled = meAiEnabled(me);
    await prefs.setBool(_keyAiEnabled, aiEnabled);
    final display = _displayFromUser(user, email ?? '');
    await prefs.setString(_keyDisplayName, display);
    _session = _session.copyWith(
      userId: uid,
      businessId: bid,
      businessName: bname,
      email: email,
      displayName: display,
      packageCode: pkg,
      menuKeys: menus,
      // `copyWith` keeps the old list for a null argument; null here means "no restriction any more".
      clearMenus: menus == null,
      isSuperadmin: superadmin,
      menusLoaded: true,
      businessRole: me['role']?.toString(),
      roleMenuKeys: roleKeys,
      clearRoleMenus: roleKeys == null,
      aiEnabled: aiEnabled,
    );
    // New device: take the roles / tabs saved on the account (feature `prefs_mobile`).
    final remote = ShellTabsConfig.fromServer(user?['mobile_shell']);
    if (_shell == null && remote != null) {
      _shell = remote;
      await prefs.setString(_shellKey, remote.encode());
    }
    notifyListeners();
    await _syncActiveSpace();
  }

  Future<void> selectBusiness({
    required String businessId,
    required String businessName,
    String? packageCode,
    String? packageId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyBusinessId, businessId);
    await prefs.setString(_keyBusinessName, businessName);
    // A different business means a different package list → pick again.
    _manualBusinessPick = false;
    // Birthday reminders belong to the old business: drop them; Home sets the
    // new business's when it loads its birthdays.
    if (businessId != _session.businessId) unawaited(BirthdayReminders.instance.cancelAll().catchError((_) {}));
    await prefs.remove(_keyPackageId);
    // The old business's menus must not come back on the next cold start if the refresh below fails.
    await prefs.remove(_keyMenuKeys);
    await prefs.remove(_keyRoleMenuKeys);
    if (packageCode != null) {
      await prefs.setString(_keyPackageCode, packageCode);
      if (packageCode.isNotEmpty) await prefs.setString(_lastPackageKey(businessId), packageCode);
    } else {
      await prefs.remove(_keyPackageCode);
    }
    if (packageId != null) await prefs.setString(_keyPackageId, packageId);
    _packageId = packageId;
    _session = SessionState(
      accessToken: _session.accessToken,
      userId: _session.userId,
      businessId: businessId,
      businessName: businessName,
      email: _session.email,
      displayName: _session.displayName,
      packageCode: packageCode,
      isSuperadmin: _session.isSuperadmin,
    );
    _api.attachSession(
      baseUrl: _apiBaseUrl,
      accessToken: _session.accessToken,
      userId: _session.userId,
      businessId: businessId,
      packageCode: packageCode,
    );
    notifyListeners();
    await _refreshAfterSwitch();
    // Switching does not move the pinned favorite (users.business_id): only the explicit
    // "ตั้งเป็นธุรกิจหลัก" action does, so the next login still opens the pinned business.
    _connectRealtime();
  }

  /// Menus for the new business / package. One retry: a failed refresh
  /// would otherwise leave the app with almost no tabs until the next resume.
  Future<void> _refreshAfterSwitch() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await refreshSession();
        return;
      } catch (e) {
        debugPrint('[switch] refreshSession: $e');
        if (attempt == 0) await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
  }

  /// Last package this user used in [businessId] on this server.
  Future<String?> lastPackageFor(String businessId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastPackageKey(businessId));
  }

  /// Enters [code] (empty = business without packages). Reloads menus for it.
  Future<void> selectPackage({required String code, String? packageId, bool setDefault = false}) async {
    final bid = _session.businessId;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPackageCode, code);
    if (packageId != null) {
      await prefs.setString(_keyPackageId, packageId);
    } else {
      await prefs.remove(_keyPackageId);
    }
    if (bid != null && code.isNotEmpty) await prefs.setString(_lastPackageKey(bid), code);
    _packageId = packageId;
    _manualPackagePick = false;
    _session = _session.copyWith(packageCode: code, menusLoaded: false, clearMenus: true);
    notifyListeners();
    await _refreshAfterSwitch();
    if (setDefault && packageId != null && bid != null) {
      try {
        await apiClient.setDefaultPackage(packageId: packageId, businessId: bid);
      } catch (_) {}
    }
  }

  /// Back to the package picker for the current business (switch package).
  Future<void> clearPackage() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyPackageCode);
    await prefs.remove(_keyPackageId);
    _packageId = null;
    _manualPackagePick = true;
    _session = SessionState(
      accessToken: _session.accessToken,
      userId: _session.userId,
      businessId: _session.businessId,
      businessName: _session.businessName,
      email: _session.email,
      displayName: _session.displayName,
      isSuperadmin: _session.isSuperadmin,
      businessRole: _session.businessRole,
    );
    notifyListeners();
  }

  /// Back to the business list (switch business).
  Future<void> clearBusiness() async {
    final prefs = await SharedPreferences.getInstance();
    for (final k in [_keyBusinessId, _keyBusinessName, _keyPackageCode, _keyPackageId, _keyMenuKeys, _keyRoleMenuKeys]) {
      await prefs.remove(k);
    }
    _packageId = null;
    _manualBusinessPick = true;
    _session = SessionState(
      accessToken: _session.accessToken,
      userId: _session.userId,
      email: _session.email,
      displayName: _session.displayName,
      isSuperadmin: _session.isSuperadmin,
    );
    notifyListeners();
  }

  Future<void> completeGettingStarted() async {
    _gettingStartedDone = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyGettingStartedDone, true);
    notifyListeners();
  }

  /// Set at start-up (call_setup.dart): ends calls / rooms and stops recordings before the token goes.
  static Future<void> Function()? beforeSignOut;

  Future<void> logout() async {
    if (_loggingOut) return;
    _loggingOut = true;
    try {
      await beforeSignOut?.call();
    } catch (_) {}
    try {
      await DevicePushService.instance.unregister(this);
    } catch (_) {}
    // Home-screen widgets stop reading this account's data.
    try {
      // bounded: a slow network never holds up logout
      await DeviceWidgetSync.instance.signOut(_api).timeout(const Duration(seconds: 3));
    } catch (_) {}
    try {
      await _api.logoutRemote();
    } catch (_) {}
    RealtimeService.instance.disconnect();
    // Nothing unread for nobody: the app icon badge goes too.
    UnreadNotifications.instance.clear();
    await _secure.delete(key: _secureTokenKey);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyUserId);
    await prefs.remove(_keyBusinessId);
    await prefs.remove(_keyBusinessName);
    await prefs.remove(_keyEmail);
    await prefs.remove(_keyDisplayName);
    await prefs.remove(_keyPackageCode);
    await prefs.remove(_keyPackageId);
    await prefs.remove(_keyMenuKeys);
    // The next account must not see this one's picture.
    await prefs.remove(_keyProfileAvatarB64);
    await prefs.remove(_keyProfileImagename);
    _profileAvatarBase64 = null;
    _profileImagename = null;
    _packageId = null;
    _shell = null;
    _session = const SessionState();
    _api.attachSession(baseUrl: _apiBaseUrl);
    AppLock.instance.reset();
    // Signing out of a Space removes it; move on to the most recent other one.
    final gone = _activeSpaceId;
    if (gone != null) {
      await _secure.delete(key: _spaceTokenKey(gone));
      _spaces = [for (final sp in _spaces) if (sp.id != gone) sp];
      _activeSpaceId = null;
      await _saveSpaces(prefs);
    }
    _loggingOut = false;
    notifyListeners();
    final next = _recentSpace();
    if (next != null) await switchSpace(next.id);
  }

  /// Signs out of every Space on this phone (the active one last).
  Future<void> logoutAll() async {
    for (final sp in [..._spaces]) {
      if (sp.id != _activeSpaceId) await removeSpace(sp.id);
    }
    await logout();
  }

  Future<void> addSearchHistory(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    _searchHistory = [
      q,
      ..._searchHistory.where((e) => e != q),
    ].take(20).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySearchHistory, _searchHistory.join('|||'));
    notifyListeners();
  }

  Future<void> clearSearchHistory() async {
    _searchHistory = [];
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keySearchHistory);
    notifyListeners();
  }

  Future<void> persistOAuthToken(String token) async {
    await _secure.write(key: _secureTokenKey, value: token);
    _session = _session.copyWith(accessToken: token);
    notifyListeners();
  }

  /// Offline punches the server refused (too old, already punched…). Kept on the
  /// device and shown on the attendance screen so nothing disappears silently.
  List<Map<String, dynamic>> _failedPunches = const [];
  List<Map<String, dynamic>> get failedPunches => _failedPunches;

  Future<void> _loadFailedPunches() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final raw = prefs.getString(_keyPunchFailed);
      final list = raw == null ? const [] : jsonDecode(raw);
      _failedPunches = list is List ? list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];
    } catch (_) {
      _failedPunches = const [];
    }
  }

  Future<void> _saveFailedPunches(List<Map<String, dynamic>> list) async {
    _failedPunches = list;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPunchFailed, jsonEncode(list));
    notifyListeners();
  }

  /// User read the problem (and told HR) — remove it from the list.
  Future<void> dismissFailedPunch(Map<String, dynamic> item) =>
      _saveFailedPunches(_failedPunches.where((e) => e['queued_at'] != item['queued_at']).toList());

  /// Offline check-ins / check-outs the server refused (or saved without a
  /// location). Kept and shown in the shell so a visit never vanishes silently.
  List<Map<String, dynamic>> _failedField = const [];
  List<Map<String, dynamic>> get failedFieldActions => _failedField;

  Future<void> _loadFailedField() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final raw = prefs.getString(_keyFieldFailed);
      final list = raw == null ? const [] : jsonDecode(raw);
      _failedField = list is List ? list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];
    } catch (_) {
      _failedField = const [];
    }
  }

  Future<void> _saveFailedField(List<Map<String, dynamic>> list) async {
    _failedField = list;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyFieldFailed, jsonEncode(list));
    notifyListeners();
  }

  /// The user has seen the problem — drop it (and the photos kept for it).
  Future<void> dismissFailedFieldAction(Map<String, dynamic> item) async {
    await OfflinePhotos.delete([for (final p in (item['photos'] as List? ?? const [])) '$p']);
    await _saveFailedField(_failedField.where((e) => !(e['id'] == item['id'] && e['failed_at'] == item['failed_at'])).toList());
  }

  /// Put a refused check-in back in the queue and try again now.
  Future<void> retryFailedFieldAction(Map<String, dynamic> item) async {
    final again = Map<String, dynamic>.from(item)..remove('error')..remove('failed_at');
    await _saveFailedField(_failedField.where((e) => !(e['id'] == item['id'] && e['failed_at'] == item['failed_at'])).toList());
    await _offlineQueue.enqueue(again);
    await flushOfflineQueue();
  }

  /// Punches waiting to be sent (oldest first).
  Future<List<Map<String, dynamic>>> pendingPunches() async =>
      (await _offlineQueue.load()).where((e) => e['type'] == 'punch').toList();

  /// Attendance points the last online [punch] earned (`{total, balance, awarded:[…]}`), or null.
  Map<String, dynamic>? _lastPunchPoints;
  Map<String, dynamic>? get lastPunchPoints => _lastPunchPoints;

  /// Distance check of the last online [punch] (`{place, distance_m, inside}`), or null.
  Map<String, dynamic>? _lastPunchLocation;
  Map<String, dynamic>? get lastPunchLocation => _lastPunchLocation;

  /// Clock in/out. Without network, on a server with feature `offline_attendance`,
  /// the device time is saved and sent later — returns `true` when queued.
  /// [workMode]: `office` (ค่าเริ่มต้น) | `offsite` — นอกสถานที่ไม่ตรวจรัศมีตอนให้คะแนน
  Future<bool> punch({required bool clockIn, required double lat, required double lng, String? address, String workMode = 'office'}) async {
    _lastPunchPoints = null;
    _lastPunchLocation = null;
    try {
      final res = clockIn
          ? await apiClient.clockIn(latitude: lat, longitude: lng, address: address, workMode: workMode)
          : await apiClient.clockOut(latitude: lat, longitude: lng, address: address, workMode: workMode);
      _lastPunchPoints = asStringKeyedMap(res['points']);
      _lastPunchLocation = asStringKeyedMap(res['location_check']);
      return false;
    } on ApiException catch (e) {
      if (e.statusCode != 0 || !(_serverInfo?.has('offline_attendance') ?? false)) rethrow;
      await _offlineQueue.enqueue({
        'type': 'punch',
        'dir': clockIn ? 'in' : 'out',
        'at': DateTime.now().toUtc().toIso8601String(),
        'lat': lat,
        'lng': lng,
        'address': ?address,
        'work_mode': workMode,
        'user_id': _session.userId,
        'business_id': _session.businessId,
      });
      notifyListeners();
      return true;
    }
  }

  @override
  void notifyListeners() {
    // Saved photos belong to the Space they were taken in.
    PhotoUploadCenter.instance.scope = _session.isLoggedIn ? '${apiClient.baseUrl}|$businessScope' : '';
    // Cached screen data belongs to this server + user + Space: a switch or sign-out drops it.
    NxSwrCache.instance.scope = _session.isLoggedIn ? '${apiClient.baseUrl}|$businessScope' : '';
    super.notifyListeners();
  }

  Future<void> flushOfflineQueue() async {
    if (_session.isLoggedIn) {
      PhotoUploadCenter.instance.scope = '${apiClient.baseUrl}|$businessScope';
      unawaited(PhotoUploadCenter.instance.drain(apiClient).catchError((Object e) {
        debugPrint('[photo-queue] drain: $e');
        return 0;
      }));
    }
    if (_session.isLoggedIn) {
      unawaited(LeadRegisterQueue.instance.flush(apiClient).catchError((Object e) {
        debugPrint('[lead-register-queue] flush: $e');
        return 0;
      }));
    }
    if (_session.isLoggedIn) {
      unawaited(OmniSendQueue.instance.flush(apiClient, userId: _session.userId, businessId: _session.businessId).catchError((Object e) {
        debugPrint('[omni-queue] flush: $e');
        return 0;
      }));
    }
    if (_failedPunches.isEmpty) await _loadFailedPunches();
    if (_failedField.isEmpty) await _loadFailedField();
    final pending = await _offlineQueue.load();
    if (pending.isEmpty) return;
    final remain = <Map<String, dynamic>>[];
    final failed = [..._failedPunches];
    final failedField = [..._failedField];
    void refuse(Map<String, dynamic> item, String why) =>
        failedField.add({...item, 'error': why, 'failed_at': DateTime.now().toUtc().toIso8601String()});
    var offline = false;
    for (final item in pending) {
      // Keep order (clock-in before clock-out): once the network is down, keep the rest as is.
      if (offline) {
        remain.add(item);
        continue;
      }
      if (item['type'] == 'punch') {
        // Another account / business on this phone: keep it for its owner, never send it as someone else.
        if (item['user_id'] != _session.userId || item['business_id'] != _session.businessId) {
          remain.add(item);
          continue;
        }
        final at = DateTime.tryParse(item['at']?.toString() ?? '');
        final lat = (item['lat'] as num?)?.toDouble() ?? 0;
        final lng = (item['lng'] as num?)?.toDouble() ?? 0;
        try {
          if (at == null) throw ApiException(400, 'เวลาที่บันทึกไว้ไม่ถูกต้อง');
          if (item['dir'] == 'out') {
            await apiClient.clockOut(latitude: lat, longitude: lng, address: item['address']?.toString(), offlineAt: at, workMode: item['work_mode']?.toString());
          } else {
            await apiClient.clockIn(latitude: lat, longitude: lng, address: item['address']?.toString(), offlineAt: at, workMode: item['work_mode']?.toString());
          }
        } catch (e) {
          final status = e is ApiException ? e.statusCode : (e is ApiEnvelopeException ? e.statusCode : 0);
          if (status == 0 || status == 401) {
            // No network / signed out: keep it (and everything after it) for later.
            offline = true;
            remain.add(item);
          } else {
            // The server refused it (too old, already punched…): keep it visible, never drop it.
            failed.add({...item, 'error': formatApiError(e), 'failed_at': DateTime.now().toUtc().toIso8601String()});
          }
        }
        continue;
      }
      try {
        final type = item['type']?.toString();
        final id = item['id']?.toString() ?? '';
        final lat = (item['lat'] as num?)?.toDouble();
        final lng = (item['lng'] as num?)?.toDouble();
        if ((type != 'checkin' && type != 'checkout') || id.isEmpty) continue;
        if (lat == null || lng == null || (lat == 0 && lng == 0)) {
          refuse(item, 'ไม่มีพิกัดตำแหน่ง — เช็กอินใหม่อีกครั้ง');
          continue;
        }
        // Photos taken offline were saved as files; upload them first.
        String? imagename;
        final photos = [for (final p in (item['photos'] as List? ?? const [])) '$p'];
        if (photos.isNotEmpty) {
          final parts = <MultipartFile>[
            for (final path in photos)
              if (await OfflinePhotos.exists(path)) await MultipartFile.fromFile(path, filename: path.split('/').last),
          ];
          if (parts.isNotEmpty) {
            final saved = await apiClient.uploadActivityPhotos(id, parts);
            if (saved.isNotEmpty) imagename = (saved.first['path'] ?? saved.first['name'])?.toString();
          }
        }
        if (type == 'checkout') {
          await apiClient.activityCheckout(id, lat: lat, lng: lng);
        } else {
          await apiClient.activityCheckin(id, lat: lat, lng: lng, imagename: imagename);
        }
        await OfflinePhotos.delete(photos);
      } catch (e) {
        final status = e is ApiException ? e.statusCode : (e is ApiEnvelopeException ? e.statusCode : 0);
        if (status == 0 || status == 401) {
          // Network still down / signed out → retry later.
          remain.add(item);
        } else {
          // The server refused it: keep it visible (with its photos), never drop it.
          refuse(item, formatApiError(e));
        }
      }
    }
    await _offlineQueue.save(remain);
    if (failed.length != _failedPunches.length) await _saveFailedPunches(failed);
    if (failedField.length != _failedField.length) await _saveFailedField(failedField);
    notifyListeners();
  }

  Future<void> queueFieldAction(Map<String, dynamic> item) {
    final type = item['type']?.toString();
    if (type != 'checkin' && type != 'checkout') return Future.value();
    final lat = (item['lat'] as num?)?.toDouble() ?? 0;
    final lng = (item['lng'] as num?)?.toDouble() ?? 0;
    if (lat == 0 && lng == 0) return Future.value();
    return _offlineQueue.enqueue(item);
  }

  // ---------------------------------------------------------------- Spaces

  List<Space> _spaces = const [];
  String? _activeSpaceId;

  /// Space to return to when "add Space" is cancelled.
  String? _addReturnId;

  List<Space> get spaces => _spaces;
  Space? get activeSpace {
    for (final s in _spaces) {
      if (s.id == _activeSpaceId) return s;
    }
    return null;
  }

  /// True while the user is signing in to an additional Space.
  bool get addingSpace => _addReturnId != null;

  Space? _recentSpace() {
    if (_spaces.isEmpty) return null;
    final list = [..._spaces]
      ..sort((a, b) => (b.lastUsedAt ?? DateTime(2000)).compareTo(a.lastUsedAt ?? DateTime(2000)));
    return list.first;
  }

  Future<void> _saveSpaces(SharedPreferences prefs) async {
    await prefs.setString(_keySpaces, encodeSpaces(_spaces));
    if (_activeSpaceId != null) {
      await prefs.setString(_keySpaceActive, _activeSpaceId!);
    } else {
      await prefs.remove(_keySpaceActive);
    }
    if (_addReturnId != null) {
      await prefs.setString(_keySpaceAddReturn, _addReturnId!);
    } else {
      await prefs.remove(_keySpaceAddReturn);
    }
  }

  Map<String, Object?> _readBundle(SharedPreferences prefs) => {
        for (final k in _spaceBundleKeys)
          if (prefs.get(k) != null) k: prefs.get(k),
      };

  Future<void> _writeBundle(SharedPreferences prefs, Map<String, Object?> bundle) async {
    for (final k in _spaceBundleKeys) {
      final v = bundle[k];
      if (v == null) {
        await prefs.remove(k);
      } else if (v is bool) {
        await prefs.setBool(k, v);
      } else if (v is int) {
        await prefs.setInt(k, v);
      } else if (v is List) {
        await prefs.setStringList(k, [for (final e in v) e.toString()]);
      } else {
        await prefs.setString(k, v.toString());
      }
    }
  }

  /// Saves the current session into its Space (creating one after a new login).
  Future<void> _syncActiveSpace() async {
    if (!_session.isLoggedIn) return;
    final prefs = await SharedPreferences.getInstance();
    var sp = activeSpace;
    if (sp == null) {
      sp = findSpaceFor(_spaces, _apiBaseUrl, _session.userId) ?? Space(id: newSpaceId(), baseUrl: _apiBaseUrl);
      _activeSpaceId = sp.id;
      _addReturnId = null;
    }
    sp = sp.copyWith(
      baseUrl: _apiBaseUrl,
      userId: _session.userId,
      email: _session.email,
      displayName: _session.displayName,
      businessName: _session.businessName,
      packageCode: _session.packageCode,
      bundle: _readBundle(prefs),
      lastUsedAt: DateTime.now(),
    );
    _spaces = upsertSpace(_spaces, sp);
    final token = _session.accessToken;
    if (token != null && token.isNotEmpty) await _secure.write(key: _spaceTokenKey(sp.id), value: token);
    await _saveSpaces(prefs);
  }

  /// Puts [sp]'s saved session back and reloads the app state for it.
  Future<void> _enterSpace(Space sp) async {
    final prefs = await SharedPreferences.getInstance();
    RealtimeService.instance.disconnect();
    UnreadNotifications.instance.clear();
    await _writeBundle(prefs, sp.bundle.isEmpty ? {_keyApiBaseUrl: sp.baseUrl, _keyServerConfirmed: true} : sp.bundle);
    final token = await _secure.read(key: _spaceTokenKey(sp.id));
    if (token != null && token.isNotEmpty) {
      await _secure.write(key: _secureTokenKey, value: token);
    } else {
      await _secure.delete(key: _secureTokenKey);
    }
    _activeSpaceId = sp.id;
    _addReturnId = null;
    _shell = null;
    _lastTab = null;
    _spaces = upsertSpace(_spaces, sp.copyWith(lastUsedAt: DateTime.now()));
    await _saveSpaces(prefs);
    await _load();
  }

  /// Another saved Space that is signed in to business [businessId] (a
  /// tapped push from it); null when it is this one or none matches.
  Space? spaceForPushBusiness(String? businessId) {
    final bid = businessId?.trim() ?? '';
    if (bid.isEmpty || bid == _session.businessId) return null;
    return spaceForBusiness(_spaces, bid, excludeId: _activeSpaceId, preferBaseUrl: _apiBaseUrl, bundleKey: _keyBusinessId);
  }

  bool _pushSwitching = false;

  /// What the router does around a business switch for a tapped push.
  PushSwitchUi? pushSwitchUi;

  /// A tapped push belongs to another business: go there first — its own
  /// Space, or the same account's other business. True while the app should
  /// keep the push waiting; the router opens it after the switch.
  bool holdPushForSpace() {
    final nav = PushNavigation.instance;
    final bid = nav.pendingBusinessId;
    if (bid == null || nav.pending == null) return false;
    if (_pushSwitching) return true;
    final sp = spaceForPushBusiness(bid);
    if (sp == null && (bid == _session.businessId || !_needsBusiness(nav.pending!))) {
      // This business, or a page of the user (the bell, an announcement): open it here.
      nav.clearBusiness(notify: false);
      return false;
    }
    _pushSwitching = true;
    final run = sp != null
        ? switchSpace(sp.id).catchError((Object e) => debugPrint('[push] switch space: $e'))
        : _enterPushBusiness(bid);
    unawaited(run.whenComplete(() {
      _pushSwitching = false;
      nav.clearBusiness();
    }));
    return true;
  }

  static bool _needsBusiness(String location) {
    final first = Uri.tryParse(location)?.pathSegments.firstOrNull ?? '';
    return first.isNotEmpty && first != 'notifications' && first != 'announcements' && first != 'main';
  }

  /// Another business of this account. Without access to it (or when the
  /// switch fails) the record cannot open: the bell opens instead, with the reason.
  Future<void> _enterPushBusiness(String bid) async {
    final nav = PushNavigation.instance;
    void giveUp(String why) {
      nav.remember(AppRoutes.notifications);
      pushSwitchUi?.message(why);
    }

    try {
      final biz = visibleBusinesses(await apiClient.getBusinesses()).where((b) => (b['business_id'] ?? b['id'])?.toString() == bid).firstOrNull;
      if (biz == null) return giveUp(tr('แจ้งเตือนนี้เป็นของธุรกิจที่คุณไม่มีสิทธิ์เข้า'));
      final name = (biz['business_name'] ?? biz['name'] ?? '').toString();
      if (!(await pushSwitchUi?.confirm(name) ?? true)) {
        nav.take();
        return;
      }
      Map<String, dynamic>? pkg;
      try {
        pkg = autoPackage(
          visiblePackages(await apiClient.getPackagesFor(bid)),
          lastCode: await lastPackageFor(bid),
          userDefaultId: biz['user_default_package_id']?.toString(),
          businessDefaultId: biz['default_package_id']?.toString(),
        );
      } catch (_) {
        // The package page asks; the push opens after it.
      }
      pushSwitchUi?.closePages();
      await selectBusiness(businessId: bid, businessName: name, packageCode: pkg?['code']?.toString(), packageId: pkg?['id']?.toString());
      pushSwitchUi?.message(tr('สลับไปธุรกิจ $name'));
    } catch (e) {
      debugPrint('[push] switch business: $e');
      giveUp(tr('สลับไปธุรกิจของแจ้งเตือนนี้ไม่สำเร็จ ลองอีกครั้ง'));
    }
  }

  /// Switches to another signed-in Space. Each Space keeps its own server,
  /// account, business, package, settings and offline queue.
  Future<void> switchSpace(String id) async {
    if (id == _activeSpaceId && _session.isLoggedIn) return;
    final target = _spaces.where((s) => s.id == id).firstOrNull;
    if (target == null) return;
    await _syncActiveSpace();
    await _enterSpace(target);
  }

  /// Starts signing in to one more Space; the current one stays signed in.
  /// [baseUrl] pre-fills the server (used by "duplicate" = another account).
  Future<void> beginAddSpace({String? baseUrl}) async {
    await _syncActiveSpace();
    final prefs = await SharedPreferences.getInstance();
    RealtimeService.instance.disconnect();
    UnreadNotifications.instance.clear();
    _addReturnId = _activeSpaceId ?? _addReturnId;
    _activeSpaceId = null;
    await _writeBundle(prefs, {if (baseUrl != null) _keyApiBaseUrl: baseUrl, if (baseUrl != null) _keyServerConfirmed: true});
    await _secure.delete(key: _secureTokenKey);
    _shell = null;
    await _saveSpaces(prefs);
    await _load();
  }

  /// Adds a Space from a sign-in already made in the "add Space" window
  /// ([data] = the server's `{token, user, business}`), then opens it. The
  /// current Space stays signed in; on failure it is restored.
  Future<void> addSpaceWithLogin({required String baseUrl, required Map<String, dynamic> data, String email = ''}) async {
    final url = normalizeServerUrl(baseUrl);
    await beginAddSpace(baseUrl: url);
    try {
      await setApiBaseUrl(url);
      final prefs = await SharedPreferences.getInstance();
      _recentServers = pushRecentServer(_recentServers, url);
      await prefs.setStringList(_keyRecentServers, _recentServers);
      _serverConfirmed = true;
      await _completeLogin(data, fallbackEmail: email);
    } catch (_) {
      await cancelAddSpace();
      rethrow;
    }
  }

  /// Back to the Space the user was in before "add Space".
  Future<void> cancelAddSpace() async {
    final back = _spaces.where((s) => s.id == _addReturnId).firstOrNull ?? _recentSpace();
    _addReturnId = null;
    if (back != null) {
      await _enterSpace(back);
    } else {
      final prefs = await SharedPreferences.getInstance();
      await _saveSpaces(prefs);
      notifyListeners();
    }
  }

  Future<void> updateSpace(String id, {String? label, int? colorValue}) async {
    final sp = _spaces.where((s) => s.id == id).firstOrNull;
    if (sp == null) return;
    final trimmed = label?.trim();
    _spaces = upsertSpace(
      _spaces,
      sp.copyWith(label: trimmed, clearLabel: trimmed != null && trimmed.isEmpty, colorValue: colorValue),
    );
    await _saveSpaces(await SharedPreferences.getInstance());
    notifyListeners();
  }

  Future<void> reorderSpaces(int from, int to) async {
    final list = [..._spaces];
    final s = list.removeAt(from);
    list.insert(to > from ? to - 1 : to, s);
    _spaces = list;
    await _saveSpaces(await SharedPreferences.getInstance());
    notifyListeners();
    await _accountOrderFromSpaces();
  }

  /// The rail order is the account's order too (web, other phones): servers
  /// of this account on this phone first, in rail order, then the rest.
  Future<void> _accountOrderFromSpaces() async {
    final email = (_session.email ?? '').trim().toLowerCase();
    if (email.isEmpty || _accountServers.isEmpty) return;
    final order = <String>[];
    for (final sp in _spaces) {
      if ((sp.email ?? '').trim().toLowerCase() != email) continue;
      final u = _spaceUrl(sp);
      if (u.isNotEmpty && !order.contains(u)) order.add(u);
    }
    final here = normalizeServerUrl(_apiBaseUrl);
    if (!order.contains(here)) order.insert(0, here);
    for (final s in _accountServers) {
      if (!order.contains(s.url)) order.add(s.url);
    }
    final now = DateTime.now().toUtc();
    final changed = [
      for (final s in _accountServers)
        if (!s.removed && order.indexOf(s.url) != s.sortOrder) s.copyWith(sortOrder: order.indexOf(s.url), updatedAt: now),
    ];
    if (changed.isEmpty) return;
    _accountServers = mergeAccountServers(_accountServers, changed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(accountServersCacheKey(email), encodeAccountServers(_accountServers));
    notifyListeners();
    unawaited(syncAccountServers());
  }

  /// A client signed in as [sp] (for its unread count / sign-out) without
  /// touching the active session.
  Future<ApiClient?> spaceClient(Space sp) async {
    final token = await _secure.read(key: _spaceTokenKey(sp.id));
    if (token == null || token.isEmpty) return null;
    final api = ApiClient(dio: Dio(BaseOptions(baseUrl: sp.baseUrl, connectTimeout: const Duration(seconds: 10))));
    final fake = debugSpaceAdapter?.call(sp);
    // ignore: invalid_use_of_visible_for_testing_member
    if (fake != null) api.debugSetHttpAdapter(fake);
    api.attachSession(
      baseUrl: sp.baseUrl,
      accessToken: token,
      userId: sp.userId,
      businessId: sp.bundle[_keyBusinessId]?.toString(),
      packageCode: sp.packageCode,
    );
    return api;
  }

  /// Tests: the HTTP adapter of another Space's client ([spaceClient]).
  @visibleForTesting
  static HttpClientAdapter? Function(Space sp)? debugSpaceAdapter;

  /// Other signed-in accounts on this phone (not the active one).
  bool get hasOtherSpaces => _spaces.any((s) => s.id != _activeSpaceId);

  /// Clients of every other signed-in account — push registration keeps them
  /// all on this device's token (see DevicePushService).
  Future<List<ApiClient>> otherSpaceClients() async {
    final out = <ApiClient>[];
    for (final sp in _spaces) {
      if (sp.id == _activeSpaceId) continue;
      final api = await spaceClient(sp);
      if (api != null) out.add(api);
    }
    return out;
  }

  /// "Delete" a Space = sign out of it (server logout + local token removed).
  /// Other Spaces stay signed in; push keeps working for them.
  Future<void> removeSpace(String id) async {
    if (id == _activeSpaceId) {
      await logout();
      return;
    }
    final sp = _spaces.where((s) => s.id == id).firstOrNull;
    if (sp == null) return;
    final api = await spaceClient(sp);
    if (api != null) {
      try {
        await DevicePushService.instance.unregisterFrom(api);
      } catch (_) {}
      try {
        await api.logoutRemote();
      } catch (_) {}
    }
    await _secure.delete(key: _spaceTokenKey(id));
    _spaces = [for (final s in _spaces) if (s.id != id) s];
    await _saveSpaces(await SharedPreferences.getInstance());
    notifyListeners();
  }

  // ── Account servers: the NEXTX servers this account uses, stored on each
  // of its servers (`/api/me/servers`) so they follow the user to any phone.

  List<AccountServer> _accountServers = const [];
  List<AccountServer> _knownServers = const [];
  bool _syncingServers = false;
  bool _syncServersAgain = false;
  bool _syncServersAgainOffer = false;
  DateTime? _lastServersSync;
  List<AccountServer>? _serverOffer;

  /// Email + password of the last password sign-in, in memory only, to try
  /// the same account on the other servers the user picks right after.
  ({String email, String password, DateTime at})? _offerCredentials;

  /// Servers of this account (live, in the user's order).
  List<AccountServer> get accountServers => [for (final s in _accountServers) if (!s.removed) s];

  /// Every server this phone has seen for any account (login screen picker).
  List<AccountServer> get knownServers => _knownServers;

  /// The url of a Space as stored for the account.
  String _spaceUrl(Space s) => normalizeServerUrl(s.baseUrl);

  /// This account's servers that are not signed in on this phone yet.
  List<AccountServer> get accountServersNotOnDevice {
    final email = (_session.email ?? '').trim().toLowerCase();
    final here = normalizeServerUrl(_apiBaseUrl);
    return [
      for (final s in accountServers)
        if (s.url != here && !_spaces.any((sp) => _spaceUrl(sp) == s.url && (email.isEmpty || (sp.email ?? '').trim().toLowerCase() == email))) s,
    ];
  }

  /// A sign-in found servers of this account that are not on this phone.
  bool get hasServerOffer => (_serverOffer ?? const []).isNotEmpty;

  /// The servers to offer (once); null when there is nothing to show.
  List<AccountServer>? takeServerOffer() {
    final o = _serverOffer;
    _serverOffer = null;
    return o == null || o.isEmpty ? null : o;
  }

  /// The password of the sign-in that just happened (10 minutes at most).
  ({String email, String password})? get offerCredentials {
    final c = _offerCredentials;
    if (c == null) return null;
    if (DateTime.now().difference(c.at) > const Duration(minutes: 10)) {
      _offerCredentials = null;
      return null;
    }
    return (email: c.email, password: c.password);
  }

  void clearOfferCredentials() => _offerCredentials = null;

  @visibleForTesting
  void debugSetOfferCredentials(String email, String password) => _offerCredentials = (email: email, password: password, at: DateTime.now());

  Future<void> _loadAccountServers(SharedPreferences prefs) async {
    final email = _session.email ?? '';
    _accountServers = email.isEmpty ? const [] : decodeAccountServers(prefs.getString(accountServersCacheKey(email)));
    _knownServers = decodeAccountServers(prefs.getString(_keyKnownServers));
  }

  /// Marks [url] as used by this account now (a new or re-added server wins
  /// over an older removal made on another phone).
  Future<void> _touchAccountServer(String url, {String? email}) async {
    final e = (email ?? _session.email ?? '').trim().toLowerCase();
    final u = normalizeServerUrl(url);
    if (e.isEmpty || u.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final cached = decodeAccountServers(prefs.getString(accountServersCacheKey(e)));
    final old = cached.where((c) => c.url == u).firstOrNull;
    if (old != null && !old.removed) return;
    final entry = AccountServer(
      url: u,
      label: old?.label,
      color: old?.color,
      sortOrder: old?.sortOrder ?? cached.where((c) => !c.removed).length,
      updatedAt: DateTime.now().toUtc(),
    );
    final next = mergeAccountServers(cached, [entry]);
    await prefs.setString(accountServersCacheKey(e), encodeAccountServers(next));
    if (e == (_session.email ?? '').trim().toLowerCase()) _accountServers = next;
  }

  /// Merges this phone's list with the account's list on the current server
  /// and on every other signed-in server of the same account (quietly, best
  /// effort). With [offer], servers of the account that are not on this
  /// phone (and were not skipped before) are offered after the sign-in.
  Future<void> syncAccountServers({bool offer = false}) async {
    if (!_session.isLoggedIn) return;
    if (_syncingServers) {
      // An edit made while a sync runs: sync once more when it is done.
      _syncServersAgain = true;
      _syncServersAgainOffer = _syncServersAgainOffer || offer;
      return;
    }
    final email = (_session.email ?? '').trim().toLowerCase();
    if (email.isEmpty) return;
    _syncingServers = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final here = normalizeServerUrl(_apiBaseUrl);
      var list = mergeAccountServers(
        accountServersFromSpaces([..._spaces, Space(id: '', baseUrl: here, email: email)], email: email),
        decodeAccountServers(prefs.getString(accountServersCacheKey(email))),
      );
      if (_serverHasAccountServers(prefs, here)) {
        try {
          final res = await _api.syncAccountServers([for (final s in list) s.toSync()]);
          list = mergeAccountServers(list, [for (final r in res.list) ?AccountServer.fromJson({...r, 'self': '${r['url']}' == res.self})]);
        } catch (e) {
          _noteNoServersApi(here, e);
          debugPrint('[servers] sync: $e');
        }
      }
      // The same account on other servers of this phone: carry the merged list there too.
      for (final sp in _spaces) {
        final u = _spaceUrl(sp);
        if (sp.id == _activeSpaceId || u == here || (sp.email ?? '').trim().toLowerCase() != email) continue;
        if (!_serverHasAccountServers(prefs, u)) continue;
        try {
          final api = await spaceClient(sp);
          if (api == null) continue;
          final other = await api.syncAccountServers([for (final s in list) s.toSync()]).timeout(const Duration(seconds: 12));
          list = mergeAccountServers(list, [for (final r in other.list) ?AccountServer.fromJson({...r, 'self': false})]);
        } catch (e) {
          _noteNoServersApi(u, e);
          debugPrint('[servers] sync ${sp.host}: $e');
        }
      }
      // Edits made on this phone while the calls ran win (newer updatedAt).
      list = mergeAccountServers(list, [for (final s in _accountServers) if (s.updatedAt != null && s.updatedAt!.millisecondsSinceEpoch > 0) s]);
      _lastServersSync = DateTime.now();
      // Only this server is "self" here.
      list = [for (final s in list) s.self == (s.url == here) ? s : AccountServer.fromJson({...s.toJson(), 'self': s.url == here})!];
      _accountServers = list;
      await prefs.setString(accountServersCacheKey(email), encodeAccountServers(list));
      _knownServers = mergeAccountServers(_knownServers, [for (final s in list) if (!s.removed) s.copyWith(updatedAt: DateTime.now().toUtc())]);
      await prefs.setString(_keyKnownServers, encodeAccountServers(_knownServers));
      if (offer) {
        final skipped = (prefs.getStringList(accountServersSkipKey(email)) ?? const []).toSet();
        final o = [for (final s in accountServersNotOnDevice) if (!skipped.contains(s.url)) s];
        _serverOffer = o.isEmpty ? null : o;
      }
      notifyListeners();
    } catch (e) {
      debugPrint('[servers] sync: $e');
    } finally {
      _syncingServers = false;
    }
    if (_syncServersAgain) {
      final again = _syncServersAgainOffer;
      _syncServersAgain = false;
      _syncServersAgainOffer = false;
      await syncAccountServers(offer: again);
    }
  }

  /// On resume: sync again when the last one is a few minutes old, so a
  /// server added on the web or another phone shows up without a restart.
  Future<void> syncAccountServersIfStale() async {
    final last = _lastServersSync;
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 3)) return;
    await syncAccountServers();
  }

  /// Servers that answered 404 for `/api/me/servers` (older backend): not
  /// asked again until the app restarts.
  final Set<String> _noServersApi = {};

  void _noteNoServersApi(String url, Object e) {
    final code = switch (e) {
      ApiException(:final statusCode) => statusCode,
      ApiEnvelopeException(:final statusCode) => statusCode,
      DioException(:final response) => response?.statusCode,
      _ => null,
    };
    if (code == 404) _noServersApi.add(url);
  }

  /// Whether [url] keeps the account's server list: its `/api/health` says
  /// `account_servers`, or it is not known yet (then try once).
  bool _serverHasAccountServers(SharedPreferences prefs, String url) {
    if (_noServersApi.contains(url)) return false;
    MobileServerInfo? info;
    if (url == normalizeServerUrl(_apiBaseUrl)) {
      info = _serverInfo;
    } else {
      try {
        final raw = prefs.getString('${_keyServerInfo}_${serverLabel(url)}');
        info = raw == null ? null : MobileServerInfo.fromJson(jsonDecode(raw));
      } catch (_) {}
    }
    return info == null || info.has('account_servers');
  }

  /// "ข้ามไปก่อน": don't offer these servers again after the next sign-in.
  Future<void> skipServerOffer(Iterable<String> urls) async {
    final email = (_session.email ?? '').trim().toLowerCase();
    if (email.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final set = {...?prefs.getStringList(accountServersSkipKey(email)), ...urls};
    await prefs.setStringList(accountServersSkipKey(email), set.toList());
  }

  /// Renames / recolours a server of the account (and every Space on it).
  Future<void> updateAccountServer(String url, {String? label, String? color}) async {
    final email = (_session.email ?? '').trim().toLowerCase();
    final u = normalizeServerUrl(url);
    final old = _accountServers.where((s) => s.url == u).firstOrNull ?? AccountServer(url: u);
    final trimmed = label?.trim();
    final next = old.copyWith(label: trimmed, clearLabel: trimmed != null && trimmed.isEmpty, color: color, removed: false, updatedAt: DateTime.now().toUtc());
    _accountServers = mergeAccountServers(_accountServers, [next]);
    final prefs = await SharedPreferences.getInstance();
    if (email.isNotEmpty) await prefs.setString(accountServersCacheKey(email), encodeAccountServers(_accountServers));
    notifyListeners();
    unawaited(syncAccountServers());
  }

  /// Removes a server from the account (every phone stops offering it). A
  /// Space on it, if any, is signed out on this phone too.
  Future<void> removeAccountServer(String url) async {
    final email = (_session.email ?? '').trim().toLowerCase();
    final u = normalizeServerUrl(url);
    if (u.isEmpty || u == normalizeServerUrl(_apiBaseUrl)) return;
    final old = _accountServers.where((s) => s.url == u).firstOrNull ?? AccountServer(url: u);
    _accountServers = mergeAccountServers(_accountServers, [old.copyWith(removed: true, updatedAt: DateTime.now().toUtc())]);
    final prefs = await SharedPreferences.getInstance();
    if (email.isNotEmpty) await prefs.setString(accountServersCacheKey(email), encodeAccountServers(_accountServers));
    for (final sp in [..._spaces]) {
      if (_spaceUrl(sp) == u && (sp.email ?? '').trim().toLowerCase() == email && sp.id != _activeSpaceId) await removeSpace(sp.id);
    }
    notifyListeners();
    await syncAccountServers();
  }

  /// Signs in to [url] with [email] / [password] on a separate client (the
  /// current Space is untouched). Returns the server's `{token, user,
  /// business}`; throws when it does not work there (other password, 2FA…).
  Future<Map<String, dynamic>> loginOnServer(String url, {required String email, required String password}) async {
    final u = normalizeServerUrl(url);
    final api = ApiClient(dio: Dio(BaseOptions(baseUrl: u, connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 20))));
    final fake = debugSpaceAdapter?.call(Space(id: '', baseUrl: u));
    // ignore: invalid_use_of_visible_for_testing_member
    if (fake != null) api.debugSetHttpAdapter(fake);
    api.attachSession(baseUrl: u);
    final data = await api.login(email: email, password: password, remember: true);
    if ((data['token']?.toString() ?? '').isEmpty) throw ApiException(401, 'ต้องยืนยันตัวตนเพิ่มบนเซิร์ฟเวอร์นี้');
    return data;
  }

  /// Adds a Space from a sign-in made elsewhere ([data] = `{token, user,
  /// business}`) without leaving the current one; it opens on the next switch.
  Future<Space> addSpaceInBackground({required String baseUrl, required Map<String, dynamic> data, String email = ''}) async {
    final url = normalizeServerUrl(baseUrl);
    final token = data['token']?.toString() ?? '';
    if (url.isEmpty || token.isEmpty) throw ApiException(500, 'ไม่พบ token จากเซิร์ฟเวอร์');
    await _syncActiveSpace();
    final user = asStringKeyedMap(data['user']);
    final business = asStringKeyedMap(data['business']);
    final uid = user?['id']?.toString() ?? '';
    final emailOut = user?['email1']?.toString() ?? email;
    final display = _displayFromUser(user, emailOut);
    final bid = business?['id']?.toString();
    final bname = business?['business_name']?.toString();
    final existing = findSpaceFor(_spaces, url, uid);
    final sp = (existing ?? Space(id: newSpaceId(), baseUrl: url)).copyWith(
      baseUrl: url,
      userId: uid,
      email: emailOut,
      displayName: display,
      businessName: bname,
      bundle: {
        _keyApiBaseUrl: url,
        _keyServerConfirmed: true,
        _keyUserId: uid,
        _keyEmail: emailOut,
        _keyDisplayName: display,
        if (bid != null && bid.isNotEmpty) _keyBusinessId: bid,
        if (bname != null && bname.isNotEmpty) _keyBusinessName: bname,
      },
    );
    await _secure.write(key: _spaceTokenKey(sp.id), value: token);
    _spaces = upsertSpace(_spaces, sp);
    final prefs = await SharedPreferences.getInstance();
    _recentServers = pushRecentServer(_recentServers, url);
    await prefs.setStringList(_keyRecentServers, _recentServers);
    final loginId = email.trim().isNotEmpty ? email.trim() : emailOut;
    if (loginId.isNotEmpty) {
      _recentAccounts = pushRecentAccount(_recentAccounts, RecentAccount(server: url, loginId: loginId, name: display));
      await prefs.setString(_keyRecentAccounts, encodeRecentAccounts(_recentAccounts));
    }
    await _saveSpaces(prefs);
    await _touchAccountServer(url, email: emailOut);
    notifyListeners();
    unawaited(DevicePushService.instance.sync(this).catchError((Object e) => debugPrint('[servers] push: $e')));
    return sp;
  }

  /// Repaints listeners after an app-wide visual setting changed (effects level).
  void refreshUi() => notifyListeners();

  String get devicePlatform {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        return 'ios';
      case TargetPlatform.android:
        return 'android';
      default:
        return 'unknown';
    }
  }
}

/// True when the last session refresh is older than [minGap] (or never ran).
bool shouldRefreshSession(DateTime? last, DateTime now, Duration minGap) =>
    last == null || now.difference(last) >= minGap;

/// `/api/me` → business AI switch (`ai_enabled` or `business.ai_enabled`). Missing (older server) = on.
bool meAiEnabled(Map<String, dynamic> me) {
  bool? read(Object? v) => v == null ? null : !(v == false || v == 0 || v == '0' || v == 'false');
  final top = read(me['ai_enabled']);
  if (top != null) return top;
  final b = me['business'];
  if (b is Map) return read(b['ai_enabled']) ?? true;
  return true;
}
