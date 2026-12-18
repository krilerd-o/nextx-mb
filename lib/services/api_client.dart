import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../core/ai_fill.dart';
import '../core/nx_swr_cache.dart';
import '../core/i18n.dart' show L10n;
import '../core/ai_assistant.dart';
import 'package:flutter/foundation.dart';

import '../core/app_alice.dart';
import '../core/doc_form/doc_pick_rules.dart' show pickerQueryParams;
import 'api_exceptions.dart';
import '../core/chat_picked_file.dart';
import '../core/session_ended.dart';
import 'http/tuned_adapter.dart';

export 'api_exceptions.dart';

part 'api_journey.dart';
part 'notebook/notebook_api.dart';
part 'minutes/minutes_api.dart';
part 'omni/omni_api.dart';
part 'review_api.dart';
part 'api_workspace_camp.dart';

/// Default production CRM API. Override with `--dart-define=API_BASE_URL=` or Settings.
const String kDefaultApiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://moainext.moai-crm.com',
);

/// Flutter web on localhost cannot call production (CORS). Debug preview uses this proxy.
const String kWebDebugApiProxyUrl = 'http://127.0.0.1:8787';

String resolveApiBaseUrl([String? configured]) {
  final raw = (configured ?? kDefaultApiBaseUrl).trim().replaceAll(RegExp(r'/+$'), '');
  final base = raw.isEmpty ? kDefaultApiBaseUrl : raw;
  if (kIsWeb && kDebugMode && base.contains('moainext.moai-crm.com')) {
    return kWebDebugApiProxyUrl;
  }
  return base;
}

@Deprecated('Use kDefaultApiBaseUrl')
const String apiBaseUrl = kDefaultApiBaseUrl;

/// A connected Gmail / Outlook mailbox (`/api/mail/connections` row).
class MailAccount {
  const MailAccount({required this.id, required this.provider, required this.email, this.status, this.readOnly = false});

  final String id;

  /// `gmail` or `outlook`.
  final String provider;
  final String email;
  final String? status;
  final bool readOnly;

  /// Query the mail API needs to address this mailbox.
  Map<String, String> get query => {'source': provider, 'connectionId': id};

  String get providerLabel => provider == 'outlook' ? 'Outlook' : 'Gmail';

  static MailAccount? fromMap(Map<String, dynamic> m) {
    final id = m['id']?.toString();
    final provider = (m['provider'] ?? m['source'])?.toString().toLowerCase();
    if (id == null || id.isEmpty || (provider != 'gmail' && provider != 'outlook')) return null;
    return MailAccount(
      id: id,
      provider: provider!,
      email: (m['email'] ?? m['email_address'] ?? m['account_email'] ?? m['display_name'] ?? '').toString(),
      status: m['status']?.toString(),
      readOnly: m['read_only'] == true,
    );
  }

  @override
  bool operator ==(Object other) => other is MailAccount && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

List<Map<String, dynamic>> extractMapList(dynamic raw) {
  if (raw is List) {
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }
  if (raw is Map) {
    for (final key in ['list', 'items', 'businesses', 'rooms', 'data', 'users', 'packages']) {
      final v = raw[key];
      if (v is List) return extractMapList(v);
    }
  }
  return [];
}

Map<String, dynamic>? asStringKeyedMap(dynamic raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  return null;
}

/// A 401 that refuses one proof (a wrong code / password, a missing step-up),
/// not the signed-in session itself — it must not sign the user out.
/// Covers the step-up endpoints, the actions they guard, and the phone-bind
/// OTP (NEXTX answers a wrong code there with 401 `AUTH_INVALID_CREDENTIALS`).
bool isStepUpRefusal(String path, Object? body) {
  const guarded = ['/api/me/verify/', '/api/me/password', '/api/me/delete-account', '/api/me/phone/otp/'];
  if (guarded.any(path.contains)) return true;
  final code = body is Map ? '${body['error_code'] ?? ''}'.toUpperCase() : '';
  return code == 'STEP_UP_REQUIRED' || code.startsWith('VERIFY_');
}

class ModuleFieldSchema {
  ModuleFieldSchema({
    required this.fields,
    Map<String, List<Map<String, dynamic>>>? picklists,
  }) : picklists = picklists ?? {};

  final List<Map<String, dynamic>> fields;
  final Map<String, List<Map<String, dynamic>>> picklists;
}

class EntityListPage {
  EntityListPage({
    required this.items,
    required this.limit,
    required this.offset,
    this.page = 1,
    this.total,
  });
  final List<Map<String, dynamic>> items;
  final int limit;
  final int offset;
  final int page;
  final int? total;
  bool get hasMore {
    if (total != null) return offset + items.length < total!;
    return items.length >= limit;
  }
}

/// One window of chat messages with the server's paging hints.
class ChatMessagePage {
  ChatMessagePage({
    required this.items,
    required this.readers,
    required this.hasMoreBefore,
    required this.hasMoreAfter,
    this.myLastReadMessageId,
    this.threadFollowing,
  });

  final List<Map<String, dynamic>> items;
  final Map<String, List<String>> readers;
  final bool hasMoreBefore;
  final bool hasMoreAfter;
  final String? myLastReadMessageId;
  final bool? threadFollowing;

  /// Older servers send no hints: a full page means there may be more before it.
  factory ChatMessagePage.fromData(dynamic data, {int limit = 50}) {
    final items = extractMapList(data);
    final readers = <String, List<String>>{};
    final map = data is Map ? data : const {};
    final rr = map['read_receipts'];
    if (rr is Map) {
      rr.forEach((k, v) {
        if (v is List) readers['$k'] = [for (final r in v) if (r is Map && r['user_id'] != null) '${r['user_id']}'];
      });
    }
    bool? flag(String k) => map[k] is bool ? map[k] as bool : null;
    final last = map['my_last_read_message_id'];
    return ChatMessagePage(
      items: items,
      readers: readers,
      hasMoreBefore: flag('has_more_before') ?? items.length >= limit,
      hasMoreAfter: flag('has_more_after') ?? false,
      myLastReadMessageId: last == null || '$last' == '0' ? null : '$last',
      threadFollowing: flag('thread_following'),
    );
  }
}

class ApiClient {
  static const _zoneBusiness = #nxBusinessOverride;

  /// Runs [body] with every request sent for business [businessId] (`X-Business-Id`) whatever business
  /// is open now — a recording / upload / room keeps talking to the business it started in after a switch.
  static Future<T> inBusiness<T>(String? businessId, Future<T> Function() body) =>
      businessId == null || businessId.isEmpty ? body() : runZoned(body, zoneValues: {_zoneBusiness: businessId});

  /// The business a request made here would go to (tests / diagnostics).
  String? get effectiveBusinessId => (Zone.current[_zoneBusiness] as String?) ?? _businessId;

  ApiClient({VoidCallback? onUnauthorized, Dio? dio}) : _onUnauthorized = onUnauthorized {
    _dio = dio ??
        Dio(
          BaseOptions(
            baseUrl: resolveApiBaseUrl(),
            connectTimeout: const Duration(seconds: 20),
            receiveTimeout: const Duration(seconds: 45),
            sendTimeout: const Duration(seconds: 45),
          ),
        );
    if (_dio.options.baseUrl.isEmpty) {
      _dio.options.baseUrl = resolveApiBaseUrl();
    }
    if (dio == null) {
      final tuned = createTunedHttpAdapter();
      if (tuned != null) _dio.httpClientAdapter = tuned;
    }
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          // Tells NEXTX this is the app: Bearer wins over any stray cookie (backend mobileSupport.js).
          options.headers['X-Nextx-Client'] = 'mobile';
          // Device list on the server (Settings → devices): name / platform / app version.
          options.headers.addAll(deviceHeaders);
          // A one-off token for this request only (OTP-proven password change).
          final token = options.extra['nx_token'] as String? ?? _accessToken;
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          final bid = (options.extra['nx_business'] as String?) ?? (Zone.current[_zoneBusiness] as String?) ?? _businessId;
          if (bid != null && bid.isNotEmpty) {
            options.headers['X-Business-Id'] = bid;
          }
          // NEXTX menu/permission checks read the package from this header (like the web).
          final pkg = _packageCode;
          if (pkg != null && pkg.isNotEmpty) {
            options.headers['X-Package-Code'] = pkg;
          }
          handler.next(options);
        },
        onResponse: (res, handler) {
          // Signed out by the business usage mode / admin, seen on an open endpoint (200).
          final endedOk = SessionEnded.fromHeaders(res.headers.value('x-session-revoked'), res.headers.value('x-session-revoked-info'));
          final hadToken = (_accessToken ?? '').isNotEmpty;
          if (endedOk != null && hadToken && !res.requestOptions.path.contains('/api/auth/')) {
            lastSessionEnded = endedOk;
            _onSessionEnded?.call(endedOk);
          }
          // Sliding session (NEXTX middleware/jwt.js): signed in and in use → a fresh
          // 90-day token arrives here; 90 days without any request → sign in again.
          final fresh = res.headers.value('x-session-token');
          final current = _accessToken;
          if (fresh != null && fresh.isNotEmpty && current != null && current.isNotEmpty && fresh != current) {
            _accessToken = fresh;
            _onSessionToken?.call(fresh);
          }
          handler.next(res);
        },
        onError: (err, handler) {
          final code = err.response?.statusCode;
          final path = err.requestOptions.path;
          // Any /api/auth/* call (login, OTP, link, Google, register) may return 401
          // for bad credentials — that must not log the current session out.
          final isAuthCall = path.contains('/api/auth/');
          // A one-off OTP token was refused: the signed-in session itself is fine.
          final oneOffToken = err.requestOptions.extra['nx_token'] != null;
          if (code == 401 && !isAuthCall && !oneOffToken && !isStepUpRefusal(path, err.response?.data)) {
            // Signed out from another device / by the business usage mode (NEXTX X-Session-Revoked:
            // replaced | limit | idle | admin | logout, older servers: 1) vs token simply expired.
            final ended = SessionEnded.fromHeaders(err.response?.headers.value('x-session-revoked'), err.response?.headers.value('x-session-revoked-info'));
            lastUnauthorizedRevoked = ended != null;
            lastSessionEnded = ended;
            _onUnauthorized?.call();
          }
          // Business security rule blocks every request (IP / hours / required 2FA / password age).
          final data = err.response?.data;
          final errorCode = data is Map ? data['error_code']?.toString() : null;
          if (code == 403 && !isAuthCall && errorCode != null && kPolicyBlockCodes.contains(errorCode) && (_accessToken ?? '').isNotEmpty) {
            final ended = SessionEnded.policyBlock(errorCode, data is Map ? data['message']?.toString() : null);
            lastSessionEnded = ended;
            _onSessionEnded?.call(ended);
          }
          handler.next(err);
        },
      ),
    );
    final alice = appAliceDioInterceptor;
    if (alice != null) {
      _dio.interceptors.add(alice);
    }
    if (kDebugMode) {
      _dio.interceptors.add(
        LogInterceptor(
          requestBody: false,
          responseBody: false,
          error: true,
        ),
      );
    }
  }

  late final Dio _dio;
  VoidCallback? _onUnauthorized;

  /// Sent with every request (set once at startup): X-Device-Name (URL-encoded),
  /// X-Device-Platform, X-App-Version.
  static Map<String, String> deviceHeaders = const {};

  /// The last 401 said this session was signed out from another device.
  bool lastUnauthorizedRevoked = false;

  /// Why the server ended this session (last revoked header / policy block), if it said.
  SessionEnded? lastSessionEnded;

  void Function(SessionEnded ended)? _onSessionEnded;

  /// Called when a response says this device was signed out (or a business rule blocks it).
  void setOnSessionEnded(void Function(SessionEnded ended)? cb) => _onSessionEnded = cb;
  String? _accessToken;
  String? _businessId;
  String? _packageCode;

  void setOnUnauthorized(VoidCallback? cb) => _onUnauthorized = cb;

  void Function(String token)? _onSessionToken;

  /// Called with the renewed token from `X-Session-Token`.
  void setOnSessionToken(void Function(String token)? cb) => _onSessionToken = cb;

  /// Widget tests route requests to a fake adapter instead of the network.
  @visibleForTesting
  void debugSetHttpAdapter(HttpClientAdapter adapter) => _dio.httpClientAdapter = adapter;

  void attachSession({
    required String baseUrl,
    String? accessToken,
    String? userId,
    String? businessId,
    String? packageCode,
  }) {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    _dio.options.baseUrl = resolveApiBaseUrl(trimmed);
    _accessToken = accessToken;
    _businessId = businessId;
    _packageCode = packageCode;
  }

  String get baseUrl => _dio.options.baseUrl;
  String? get accessToken => _accessToken;
  String? get businessId => _businessId;
  String? get packageCode => _packageCode;

  /// Entry URL for LINE login, opened in an in-app WebView (see LineLoginScreen).
  String get lineLoginUrl => '${_dio.options.baseUrl.replaceAll(RegExp(r'/+$'), '')}/api/auth/line';

  /// `?app=1`: the server sends the browser back to `moainext://app/login?token=`.
  String lineLoginUrlFor({required bool app}) => app ? '$lineLoginUrl?app=1' : lineLoginUrl;

  /// Sign-in rule of this server's domain (NEXTX `GET /api/public/login-config`):
  /// `{ scope, business_name, allow_signup, methods[], allow_forgot_password, allow_invite, notice, … }`.
  /// `null` on older servers (404) or errors — the login screen then shows every method as before.
  Future<Map<String, dynamic>?> getLoginConfig() async {
    try {
      final host = Uri.tryParse(_dio.options.baseUrl)?.host ?? '';
      final res = await _dio.get<dynamic>(
        '/api/public/login-config',
        queryParameters: host.isEmpty ? null : {'host': host},
        options: Options(validateStatus: (_) => true),
      );
      final body = res.data;
      if (res.statusCode != 200 || body is! Map || body['status'] != 'S' || body['data'] is! Map) return null;
      return Map<String, dynamic>.from(body['data'] as Map);
    } catch (_) {
      return null;
    }
  }

  /// Raw `GET /api/health` body (envelope) — server fingerprint + `data.mobile`.
  Future<Object?> getHealthRaw() async {
    final res = await _dio.get<dynamic>('/api/health', options: Options(validateStatus: (_) => true));
    return res.data;
  }


  /// Saves the app's roles / bottom tabs on the account (feature `prefs_mobile`); `null` clears.
  Future<void> saveMobileShell(Map<String, dynamic>? shell) async {
    await _send('PATCH', '/api/me/preferences', data: {'mobile_shell': shell});
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? data,
    Options? options,
    CancelToken? cancel,
    ProgressCallback? onSendProgress,
  }) async {
    try {
      final isForm = data is FormData;
      final res = await _dio.request<dynamic>(
        path,
        queryParameters: query,
        data: data,
        cancelToken: cancel,
        onSendProgress: onSendProgress,
        options: (options ?? Options()).copyWith(
          method: method,
          contentType: isForm ? null : options?.contentType,
        ),
      );
      final out = _decodeEnvelope(res);
      // A write changed server data: cached screen answers of that API area are stale.
      if (method.toUpperCase() != 'GET') NxSwrCache.instance.invalidateForWrite(path);
      return out;
    } on DioException catch (e) {
      throw _fromDio(e);
    }
  }

  Exception _fromDio(DioException e) {
    final res = e.response;
    if (res != null) {
      try {
        var raw = res.data;
        // Byte downloads (PDF): the error envelope arrives as bytes — decode it
        // so the server's message (e.g. the BIRT report error) reaches the user.
        if (raw is List<int>) {
          try {
            raw = jsonDecode(utf8.decode(raw, allowMalformed: true));
          } catch (_) {}
        }
        return _envelopeError(res.statusCode ?? 0, raw);
      } catch (err) {
        if (err is ApiEnvelopeException || err is ApiException) return err as Exception;
      }
      return ApiException(res.statusCode ?? 0, '${res.data}');
    }
    return ApiException(0, e.message ?? 'network');
  }

  Map<String, dynamic> _decodeEnvelope(Response<dynamic> res) {
    final raw = res.data;
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final status = map['status']?.toString();
      if (status == 'E') {
        throw ApiEnvelopeException(
          res.statusCode ?? 400,
          map['error_code']?.toString() ?? 'ERROR',
          map['message']?.toString() ?? res.statusMessage ?? 'Error',
          details: asStringKeyedMap(map['details']) ?? asStringKeyedMap(map['data']),
        );
      }
      if ((res.statusCode ?? 200) >= 400) {
        throw ApiException(res.statusCode ?? 400, '$raw');
      }
      return map;
    }
    if ((res.statusCode ?? 200) >= 400) {
      throw ApiException(res.statusCode ?? 400, '${res.data}');
    }
    return {'status': 'S', 'data': res.data};
  }

  Exception _envelopeError(int statusCode, dynamic raw) {
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      if (map['status']?.toString() == 'E') {
        return ApiEnvelopeException(
          statusCode,
          map['error_code']?.toString() ?? 'ERROR',
          map['message']?.toString() ?? 'Error',
          details: asStringKeyedMap(map['details']) ?? asStringKeyedMap(map['data']),
        );
      }
    }
    return ApiException(statusCode, '$raw');
  }

  Map<String, dynamic> _dataMap(Map<String, dynamic> envelope) {
    final data = envelope['data'];
    return asStringKeyedMap(data) ?? <String, dynamic>{};
  }

  Future<Map<String, dynamic>> getHealth() async {
    try {
      return _dataMap(await _send('GET', '/api/health'));
    } catch (_) {
      return _dataMap(await _send('GET', '/health'));
    }
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
    bool remember = true,
  }) async {
    final env = await _send('POST', '/api/auth/login', data: {
      'email': email,
      'password': password,
      'remember': remember,
    });
    return _dataMap(env);
  }

  Future<void> requestEmailOtp(String email) async {
    await _send('POST', '/api/auth/otp/email/request', data: {'email': email, 'locale': 'th'});
  }

  Future<Map<String, dynamic>> verifyEmailOtp({required String email, required String code}) async {
    return _dataMap(await _send('POST', '/api/auth/otp/email/verify', data: {
      'email': email,
      'code': code,
      'remember': true,
    }));
  }

  /// `{channel_id|null, redirect_uri}` — LINE login is configured when channel_id is set.
  Future<Map<String, dynamic>> getLineCheck() async {
    return _dataMap(await _send('GET', '/api/auth/line/check'));
  }

  /// `{client_id, enabled, sign_in_ready, ...}` — Google sign-in availability.
  Future<Map<String, dynamic>> getGoogleOneTapConfig() async {
    return _dataMap(await _send('GET', '/api/auth/google/one-tap-config'));
  }

  /// Google ID token → `{token,user,business}` or `{need_merge, merge_intent}`.
  Future<Map<String, dynamic>> googleOneTap(String idToken) async {
    return _dataMap(await _send('POST', '/api/auth/google/one-tap', data: {'credential': idToken}));
  }

  /// QR login: one-time code from the web → `{token, user, business}`.
  Future<Map<String, dynamic>> qrRedeem(String code) async {
    return _dataMap(await _send('POST', '/api/auth/qr/redeem', data: {'code': code}));
  }

  /// Browser Google sign-in that returns to the app (`moainext://app/login`).
  String get googleAppLoginUrl => '${_dio.options.baseUrl.replaceAll(RegExp(r'/+$'), '')}/api/auth/google?app=1';

  /// Sign in with Apple (iOS): session, or `{needLinkConfirm, intentToken}`.
  /// [authorizationCode] lets the server keep Apple's token so it can revoke it when the account is deleted.
  Future<Map<String, dynamic>> appleLogin(String identityToken, {String? authorizationCode}) async {
    return _dataMap(await _send('POST', '/api/auth/apple', data: {
      'identity_token': identityToken,
      'remember': true,
      if (authorizationCode != null && authorizationCode.isNotEmpty) 'authorization_code': authorizationCode,
    }));
  }

  Future<Map<String, dynamic>> googleMergePreview(String intent) async {
    return _dataMap(await _send('GET', '/api/auth/google/merge/preview', query: {'intent_token': intent}));
  }

  Future<Map<String, dynamic>> googleMergeConfirm(String intent) async {
    return _dataMap(await _send('POST', '/api/auth/google/merge/confirm', data: {'intent_token': intent}));
  }

  /// Sign-in method linking (OTP etc. returns `needLinkConfirm` + `intentToken`).
  Future<Map<String, dynamic>> linkPreview(String intent) async {
    return _dataMap(await _send('GET', '/api/auth/link/preview', query: {'intent_token': intent}));
  }

  Future<Map<String, dynamic>> linkConfirm(String intent) async {
    return _dataMap(await _send('POST', '/api/auth/link/confirm', data: {'intent_token': intent, 'remember': true}));
  }

  /// `signupType`: `with_key` (serial key) or `without_key` (needs admin approval).
  Future<Map<String, dynamic>> register({
    required String fullName,
    required String email,
    required String password,
    required String signupType,
    String? serialKey,
    String? businessName,
    String? businessCode,
    String? inviteToken,
  }) async {
    return _dataMap(await _send('POST', '/api/auth/register', data: {
      'fullName': fullName,
      'email': email,
      'password': password,
      'signup_type': signupType,
      if (serialKey != null && serialKey.isNotEmpty) 'serialKey': serialKey,
      if (businessName != null && businessName.isNotEmpty) 'businessName': businessName,
      if (businessCode != null && businessCode.isNotEmpty) 'businessCode': businessCode,
      if (inviteToken != null && inviteToken.isNotEmpty) 'invite_token': inviteToken,
    }));
  }

  /// `POST /api/me/request-join` — join a business with an invite link token.
  Future<Map<String, dynamic>> requestJoin({String? inviteToken, String? businessCode}) async {
    return _dataMap(await _send('POST', '/api/me/request-join', data: {
      if (inviteToken != null && inviteToken.isNotEmpty) 'invite_token': inviteToken,
      if (businessCode != null && businessCode.isNotEmpty) 'business_code': businessCode,
    }));
  }

  Future<void> requestSmsOtp(String phone) async {
    await _send('POST', '/api/auth/otp/sms/request', data: {'phone': phone});
  }

  Future<Map<String, dynamic>> verifySmsOtp({required String phone, required String code}) async {
    return _dataMap(await _send('POST', '/api/auth/otp/sms/verify', data: {
      'phone': phone,
      'code': code,
      'remember': true,
    }));
  }

  /// Devices signed in to this account (`GET /api/me/sessions`, feature `device_sessions`).
  /// `unavailable` = the server has no session table yet (needs an update).
  /// `GET /api/me/sessions` — signed-in devices; with [history] also every
  /// sign-in of the last 90 days, signed-out ones included (`history` is null
  /// on servers that do not send it).
  Future<({List<Map<String, dynamic>> list, String? currentSid, bool unavailable, List<Map<String, dynamic>>? history})> getDeviceSessions({bool history = false}) async {
    final env = await _send('GET', '/api/me/sessions', query: history ? const {'history': '1'} : null);
    final data = env['data'];
    final h = data is Map ? data['history'] : null;
    return (
      list: extractMapList(data),
      currentSid: data is Map ? data['current_sid']?.toString() : null,
      unavailable: data is Map && (data['unavailable'] == true || data['available'] == false),
      history: h is List ? extractMapList(h) : null,
    );
  }

  // ── Account servers (`/api/me/servers`, feature `account_servers`): the
  // NEXTX servers this account uses, kept on each of them so the list follows
  // the user to every phone (lib/core/account_servers.dart).

  /// `GET /api/me/servers` → `{list, self}`.
  Future<({List<Map<String, dynamic>> list, String self})> getAccountServers() async {
    final data = _dataMap(await _send('GET', '/api/me/servers'));
    return (list: extractMapList(data['list']), self: '${data['self'] ?? ''}');
  }

  /// `POST /api/me/servers/sync {items}` → every entry, tombstones included.
  Future<({List<Map<String, dynamic>> list, String self})> syncAccountServers(List<Map<String, Object?>> items) async {
    final data = _dataMap(await _send('POST', '/api/me/servers/sync', data: {'items': items}));
    return (list: extractMapList(data['list']), self: '${data['self'] ?? ''}');
  }

  /// `DELETE /api/me/servers/:id` — remove from the account (tombstone).
  Future<void> deleteAccountServer(String idOrUrl) async {
    await _send('DELETE', '/api/me/servers/${Uri.encodeComponent(idOrUrl)}');
  }

  // ── Step-up verification (`/api/me/verify/*`): prove it is me before a
  // sensitive change; the returned `verify_token` goes with that change.

  /// `GET /api/me/verify/methods` → `{email:{available, masked}, sms:{available, masked}, password:{available}}`.
  // ── เมนู "ระบบอื่น" (ตารางไอคอนแบบ Google) — backend routes/appLauncher.js
  Future<Map<String, dynamic>> getAppLauncher() async => _dataMap(await _send('GET', '/api/app-launcher'));

  Future<String> getAppLauncherImage(int id) async =>
      '${_dataMap(await _send('GET', '/api/app-launcher/items/$id/image'))['image'] ?? ''}';

  Future<Map<String, dynamic>> createAppLauncherItem(Map<String, dynamic> body) async =>
      asStringKeyedMap(_dataMap(await _send('POST', '/api/app-launcher/items', data: body))['item']) ?? <String, dynamic>{};

  Future<Map<String, dynamic>> updateAppLauncherItem(int id, Map<String, dynamic> body) async =>
      asStringKeyedMap(_dataMap(await _send('PUT', '/api/app-launcher/items/$id', data: body))['item']) ?? <String, dynamic>{};

  Future<void> deleteAppLauncherItem(int id) async => _send('DELETE', '/api/app-launcher/items/$id');

  Future<Map<String, dynamic>> saveAppLauncherPrefs({List<int>? order, List<int>? hidden, List<int>? recent}) async => _dataMap(await _send(
        'PUT',
        '/api/app-launcher/prefs',
        data: {if (order != null) 'order': order, if (hidden != null) 'hidden': hidden, if (recent != null) 'recent': recent},
      ));

  /// บันทึก "ใช้ล่าสุด" → รายการ id ล่าสุด
  Future<List<int>> markAppLauncherOpened(int id) async {
    final r = _dataMap(await _send('POST', '/api/app-launcher/items/$id/opened'))['recent'];
    return r is List ? r.map((e) => int.tryParse('$e') ?? 0).where((e) => e > 0).toList() : const [];
  }

  /// เซิร์ฟเวอร์ดึงไอคอนของเว็บ → `{image (data URL PNG 192px), title, source}`
  Future<Map<String, dynamic>> getAppLauncherFavicon(String url) async =>
      _dataMap(await _send('GET', '/api/app-launcher/favicon', query: {'url': url}));

  Future<Map<String, dynamic>> getVerifyMethods() async => _dataMap(await _send('GET', '/api/me/verify/methods'));

  /// `POST /api/me/verify/request {channel}` → `{channel, destination_masked, expires_in, resend_after}`.
  Future<Map<String, dynamic>> requestVerifyCode(String channel) async =>
      _dataMap(await _send('POST', '/api/me/verify/request', data: {'channel': channel}));

  /// `POST /api/me/verify/confirm {channel, code}` → `{verify_token, channel, expires_in}`.
  Future<Map<String, dynamic>> confirmVerifyCode(String channel, String code) async =>
      _dataMap(await _send('POST', '/api/me/verify/confirm', data: {'channel': channel, 'code': code}));

  /// `POST /api/me/verify/password {password}` → `{verify_token, channel:'password', expires_in}`.
  Future<Map<String, dynamic>> verifyCurrentPassword(String password) async =>
      _dataMap(await _send('POST', '/api/me/verify/password', data: {'password': password}));

  /// `PUT /api/me/password {new_password, verify_token}` (step-up proven).
  Future<Map<String, dynamic>> changePasswordVerified(String newPassword, String verifyToken) async =>
      _dataMap(await _send('PUT', '/api/me/password', data: {'new_password': newPassword, 'verify_token': verifyToken}));

  /// `GET /api/me/delete-account/preview` → `{businesses:[{business_id,name,role}], sole_owner:[…], devices,
  /// linked_sign_ins:[provider], can_delete}`. 404 = this server cannot delete permanently.
  Future<Map<String, dynamic>> getDeleteAccountPreview() async => _dataMap(await _send('GET', '/api/me/delete-account/preview'));

  /// Permanent deletion: `POST /api/me/delete-account {confirm:'DELETE', mode:'erase', verify_tokens}` → `{erased:true}`.
  /// 401 `STEP_UP_REQUIRED` (a proof missing or already used), 409 `SOLE_OWNER` (`{sole_owner:[…]}`).
  Future<Map<String, dynamic>> eraseMyAccount(List<String> verifyTokens) async => _dataMap(
      await _send('POST', '/api/me/delete-account', data: {'confirm': 'DELETE', 'mode': 'erase', 'verify_tokens': verifyTokens}));

  /// `GET /api/me/notification-preferences` → `{channels, push_paused, groups:[{key, label_*, events:[…]}]}`.
  Future<Map<String, dynamic>> getNotificationPreferences() async =>
      _dataMap(await _send('GET', '/api/me/notification-preferences'));

  /// `PUT /api/me/notification-preferences {events?:{key:{in_app?, push?, web_push?}}, push_paused?}` → same shape as GET.
  Future<Map<String, dynamic>> updateNotificationPreferences({Map<String, Map<String, bool>>? events, bool? pushPaused}) async =>
      _dataMap(await _send('PUT', '/api/me/notification-preferences', data: {
        if (events != null && events.isNotEmpty) 'events': events,
        'push_paused': ?pushPaused,
      }));

  /// `POST /api/notifications/test`: the server sends a test notification to me.
  /// New servers answer `{transport, job_id, no_devices, devices:[{platform,
  /// device_name, token_hint, result:'sent'|'queued'|'invalid_removed'|'failed'|'skipped', detail}]}`.
  /// [url] = the app location the test push opens when tapped (to check taps on this phone).
  Future<Map<String, dynamic>> sendTestNotification({String? url}) async => _dataMap(await _send(
      'POST', '/api/notifications/test',
      data: <String, dynamic>{if (url != null && url.isNotEmpty) 'url': url}));

  /// `GET /api/notifications/:id` → one bell row (same shape as the list), or null
  /// when it is gone or the server is older.
  Future<Map<String, dynamic>?> getNotification(String id) async {
    try {
      final m = _dataMap(await _send('GET', '/api/notifications/${Uri.encodeComponent(id)}'));
      return m.isEmpty ? null : m;
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// `GET /api/notifications/devices?token=` → `{list:[{id, platform, device_name, token_hint,
  /// last_seen_at, current}], stale_days}`: the phones / browsers that get this account's push
  /// (`current` = the row of [token], this phone). 404 on older servers.
  Future<List<Map<String, dynamic>>> getNotificationDevices({String? token}) async => extractMapList(
      (await _send('GET', '/api/notifications/devices', query: {if (token != null && token.isNotEmpty) 'token': token}))['data']);

  /// `GET /api/announcements/:id` → `{id, kind, title, body, created_at, sender_name?, store_android?, store_ios?}`.
  Future<Map<String, dynamic>> getAnnouncement(String id) async =>
      _dataMap(await _send('GET', '/api/announcements/${Uri.encodeComponent(id)}'));

  /// `GET /api/announcements/popups?channel=app` → announcements to show as a
  /// popup in the app (`[{id, title, body, url, link_url, send_at}]`).
  Future<List<Map<String, dynamic>>> getAnnouncementPopups() async =>
      extractMapList((await _send('GET', '/api/announcements/popups', query: const {'channel': 'app'}))['data']);

  /// `POST /api/announcements/:id/popup-seen` — the popup was closed in the app.
  Future<void> markAnnouncementPopupSeen(String id) async {
    await _send('POST', '/api/announcements/${Uri.encodeComponent(id)}/popup-seen', data: const {'channel': 'app'});
  }

  /// `PUT /api/me/language {lang}`: the language the server writes my
  /// notifications in (`th` | `en`). 404 on older servers.
  Future<void> setMyLanguage(String lang) async {
    await _send('PUT', '/api/me/language', data: {'lang': lang == 'en' ? 'en' : 'th'});
  }

  Future<void> revokeDeviceSession(String sid) async {
    await _send('DELETE', '/api/me/sessions/${Uri.encodeComponent(sid)}');
  }

  /// Signs out every other device (this one stays signed in). [deviceToken] = this phone's
  /// push token, so the server keeps it while it removes the other devices' tokens.
  Future<void> revokeOtherDeviceSessions({String? deviceToken}) async {
    await _send('POST', '/api/me/sessions/revoke-others', data: {if (deviceToken != null && deviceToken.isNotEmpty) 'device_token': deviceToken});
  }

  /// Signs out every device including this one.
  Future<void> revokeAllDeviceSessions() async {
    await _send('POST', '/api/me/sessions/revoke-all');
  }

  Future<void> logoutRemote() async {
    try {
      await _send('POST', '/api/auth/logout');
    } catch (_) {}
  }

  Future<Map<String, dynamic>> getMe() async {
    return _dataMap(await _send('GET', '/api/me'));
  }

  Future<List<Map<String, dynamic>>> getBusinesses() async {
    final env = await _send('GET', '/api/me/businesses');
    final data = env['data'];
    return extractMapList(data);
  }

  Future<List<String>> getMenuKeys({String? packageCode}) async {
    final env = await _send(
      'GET',
      '/api/me/menus',
      query: {
        if (packageCode != null && packageCode.isNotEmpty) 'package': packageCode,
      },
    );
    final data = env['data'];
    if (data is Map && data['menu_keys'] is List) {
      return (data['menu_keys'] as List).map((e) => e.toString()).toList();
    }
    return [];
  }

  ({DateTime at, String biz, Map<String, (String, String?)> labels})? _moduleLabels;

  /// Requests in flight by key: callers asking for the same cached thing at the
  /// same moment (a screen's header, body and tabs on open) share one request.
  final Map<String, Future<Object?>> _inflight = {};

  /// [run] once per [key] while it is in flight; concurrent callers get the same future.
  Future<T> _shared<T>(String key, Future<T> Function() run) {
    final pending = _inflight[key];
    if (pending != null) return pending as Future<T>;
    final f = run();
    _inflight[key] = f;
    void done() {
      if (identical(_inflight[key], f)) _inflight.remove(key);
    }

    f.then((_) => done(), onError: (Object _) => done());
    return f;
  }

  /// Requests shared right now (tests).
  @visibleForTesting
  int get debugInflightCount => _inflight.length;

  /// Menu names as set up in NEXTX (`aicrm_tab`): module → (tablabel, tablabel_en).
  /// Cached 10 minutes per business.
  Future<Map<String, (String, String?)>> getModuleLabels() async {
    final c = _moduleLabels;
    if (c != null && c.biz == (_businessId ?? '') && DateTime.now().difference(c.at) < const Duration(minutes: 10)) {
      return c.labels;
    }
    final biz = _businessId ?? '';
    return _shared('labels|$biz', () => _fetchModuleLabels(biz));
  }

  Future<Map<String, (String, String?)>> _fetchModuleLabels(String biz) async {
    final out = <String, (String, String?)>{};
    for (final m in await getModules()) {
      if (m is! Map) continue;
      final name = '${m['name'] ?? m['module'] ?? ''}'.trim();
      final th = '${m['tablabel'] ?? m['label_th'] ?? m['label'] ?? ''}'.trim();
      if (name.isEmpty || th.isEmpty) continue;
      final en = '${m['tablabel_en'] ?? m['label_en'] ?? ''}'.trim();
      out[name.toLowerCase()] = (th, en.isEmpty ? null : en);
    }
    _moduleLabels = (at: DateTime.now(), biz: biz, labels: out);
    return out;
  }

  Future<List<dynamic>> getModules() async {
    final env = await _send('GET', '/api/modules');
    final data = env['data'];
    if (data is List) return data;
    if (data is Map && data['list'] is List) return data['list'] as List;
    return [];
  }

  Future<EntityListPage> getEntityList(
    String module, {
    int limit = 30,
    int offset = 0,
    int? page,
    String? q,
    Map<String, String>? extra,
    CancelToken? cancel,
  }) async {
    final p = page ?? ((offset ~/ (limit == 0 ? 30 : limit)) + 1);
    final query = <String, dynamic>{
      'limit': '$limit',
      'page': '$p',
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      ...?extra,
    };
    final env = await _send('GET', '/api/entity/$module', query: query, cancel: cancel);
    final data = env['data'];
    final items = extractMapList(data);
    int? total;
    int usedLimit = limit;
    int usedPage = p;
    if (data is Map) {
      final meta = data['meta'];
      if (meta is Map) {
        if (meta['total'] is num) total = (meta['total'] as num).toInt();
        if (meta['limit'] is num) usedLimit = (meta['limit'] as num).toInt();
        if (meta['page'] is num) usedPage = (meta['page'] as num).toInt();
      }
      if (data['limit'] is num) usedLimit = (data['limit'] as num).toInt();
      if (data['page'] is num) usedPage = (data['page'] as num).toInt();
      if (data['total'] is num) total = (data['total'] as num).toInt();
    }
    return EntityListPage(
      items: items,
      limit: usedLimit,
      offset: (usedPage - 1) * usedLimit,
      page: usedPage,
      total: total,
    );
  }

  Future<Map<String, dynamic>> getEntity(String module, String id) async {
    return _dataMap(await _send('GET', '/api/entity/$module/$id'));
  }

  Future<Map<String, dynamic>> putEntity(
    String module,
    String id,
    Map<String, dynamic> payload, {
    String? accessToken,
    String? userId,
    String? businessId,
  }) async {
    if (accessToken != null) _accessToken = accessToken;
    if (businessId != null) _businessId = businessId;
    // Job photos are appended by the photo endpoint; a full PUT of the list
    // would overwrite uploads still in progress (NEXTX Service Journey).
    final body = module == 'job' && payload.containsKey('evidence_photos')
        ? ({...payload}..remove('evidence_photos'))
        : payload;
    return _dataMap(await _send('PUT', '/api/entity/$module/$id', data: body));
  }

  Future<Map<String, dynamic>> postEntity(
    String module,
    Map<String, dynamic> payload,
  ) async {
    return _dataMap(await _send('POST', '/api/entity/$module', data: payload));
  }

  Future<List<Map<String, dynamic>>> getFields(String module) async {
    final schema = await getFieldSchema(module);
    return schema.fields;
  }

  /// Field schemas change rarely; keep each for a few minutes per business.
  final Map<String, ({DateTime at, ModuleFieldSchema schema})> _schemaCache = {};

  Future<ModuleFieldSchema> getFieldSchema(String module, {bool fresh = false}) async {
    final key = '${_businessId ?? ''}|$module';
    final hit = _schemaCache[key];
    if (!fresh && hit != null && DateTime.now().difference(hit.at) < const Duration(minutes: 5)) return hit.schema;
    Future<ModuleFieldSchema> load() async {
      final schema = await _fetchFieldSchema(module);
      _schemaCache[key] = (at: DateTime.now(), schema: schema);
      return schema;
    }

    // A fresh read (after editing fields) must not reuse an older request still in flight.
    return fresh ? load() : _shared('schema|$key', load);
  }

  Future<ModuleFieldSchema> _fetchFieldSchema(String module) async {
    final env = await _send(
      'GET',
      '/api/fields/$module',
      query: {'include_picklists': '1'},
    );
    final data = env['data'];
    final fields = extractMapList(data);
    final picklists = <String, List<Map<String, dynamic>>>{};
    if (data is Map && data['picklists'] is Map) {
      (data['picklists'] as Map).forEach((key, value) {
        picklists[key.toString()] = extractMapList(value);
      });
    }
    return ModuleFieldSchema(fields: fields, picklists: picklists);
  }

  /// `POST /api/entity/:m/bulk-update` — same fields on many records.
  /// Sends in chunks of 100 (the server's per-request cap).
  /// Returns how many records were really updated (the server skips records
  /// without permission or fields that must go through a workflow).
  Future<int> bulkUpdateEntities(String module, List<String> ids, Map<String, dynamic> fields) async {
    var updated = 0;
    for (var i = 0; i < ids.length; i += 100) {
      final chunk = ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100);
      final env = await _send('POST', '/api/entity/$module/bulk-update', data: {
        'ids': [for (final id in chunk) int.tryParse(id) ?? id],
        ...fields,
      });
      final d = env['data'];
      final n = d is Map ? d['updated'] : null;
      updated += n is num ? n.toInt() : (int.tryParse('${n ?? ''}') ?? chunk.length);
    }
    return updated;
  }

  /// Who a record is shared with (users / roles).
  Future<List<Map<String, dynamic>>> getEntityShares(String module, String id) async {
    final env = await _send('GET', '/api/entity/$module/$id/shares');
    final d = env['data'];
    return extractMapList(d is Map ? d['list'] : d);
  }

  /// Replaces all shares of a record: `[{share_to_type, share_to_id, permission}]`.
  Future<void> saveEntityShares(String module, String id, List<Map<String, dynamic>> shares) async {
    await _send('PUT', '/api/entity/$module/$id/shares', data: {'shares': shares});
  }

  /// Roles of the current business.
  Future<List<Map<String, dynamic>>> getRoles() async {
    final env = await _send('GET', '/api/roles', query: {if (_businessId != null) 'business_id': _businessId!});
    final d = env['data'];
    return extractMapList(d is Map ? d['list'] : d);
  }

  /// Case watchers: `{list, following}` (only cases support following).
  Future<Map<String, dynamic>> getCaseWatchers(String id) async =>
      _dataMap(await _send('GET', '/api/entity/case/$id/watchers'));

  Future<void> setCaseFollow(String id, bool follow) async {
    await _send(follow ? 'POST' : 'DELETE', '/api/entity/case/$id/follow');
  }

  /// Link an external (Gmail/Outlook) message to a CRM record.
  Future<void> linkMailToEntity({
    required String connectionId,
    required String messageId,
    required String module,
    required String entityId,
    String? email,
    String? name,
  }) async {
    await _send('POST', '/api/mail/entity-link', data: {
      'connectionId': int.tryParse(connectionId) ?? connectionId,
      'messageId': messageId,
      'module': module,
      'entity_id': int.tryParse(entityId) ?? entityId,
      if (email != null) 'email': email,
      if (name != null) 'name': name,
    });
  }

  /// After a case is made from a mail with no contact picked: create (or reuse) the sender's
  /// Contact under its Account (Outlook name/company/signature parsed server-side) and link both
  /// to the case. Returns `{skipped}` or `{contact_id, contact_name, contact_created, account_id, account_name, account_created, crm_links}`.
  Future<Map<String, dynamic>> ensureMailCaseContact({
    required String caseId,
    String? email,
    String? name,
    String? connectionId,
    String? messageId,
  }) async =>
      _dataMap(await _send('POST', '/api/mail/case-contact', data: {
        'case_id': int.tryParse(caseId) ?? caseId,
        if (email != null && email.isNotEmpty) 'email': email,
        if (name != null && name.isNotEmpty) 'name': name,
        if (connectionId != null) 'connectionId': int.tryParse(connectionId) ?? connectionId,
        if (messageId != null && messageId.isNotEmpty) 'messageId': messageId,
      }));

  /// CRM records already known for an e-mail address.
  Future<List<Map<String, dynamic>>> lookupEntityByEmail(String email) async {
    final data = _dataMap(await _send('GET', '/api/mail/entity-lookup', query: {'email': email}));
    return extractMapList(data['links']);
  }

  /// All messages of an external mail thread.
  Future<List<Map<String, dynamic>>> getMailThreadMessages(String threadId, {required String connectionId}) async {
    final env = await _send('GET', '/api/mail/threads/$threadId', query: {'connectionId': connectionId});
    final data = env['data'];
    return extractMapList(data is Map ? data['list'] : data);
  }

  // ── Custom Views (มุมมอง CV) — same API as the NEXTX web list.

  /// `{list, groups, default_id}`; each view carries can_edit / can_delete / can_duplicate.
  Future<Map<String, dynamic>> getCustomViews(String module) async {
    return _dataMap(await _send('GET', '/api/customviews', query: {'module': module}));
  }

  /// Fields (+operators), period presets, date fields, users and roles for the editor.
  Future<Map<String, dynamic>> getCustomViewMeta(String module) async {
    return _dataMap(await _send('GET', '/api/customviews/meta', query: {'module': module}));
  }

  Map<String, dynamic> _cvOf(Map<String, dynamic> m) =>
      m['customview'] is Map ? Map<String, dynamic>.from(m['customview'] as Map) : m;

  Future<Map<String, dynamic>> createCustomView(Map<String, dynamic> body) async {
    return _cvOf(_dataMap(await _send('POST', '/api/customviews', data: body)));
  }

  Future<Map<String, dynamic>> updateCustomView(String id, Map<String, dynamic> body) async {
    return _cvOf(_dataMap(await _send('PUT', '/api/customviews/$id', data: body)));
  }

  Future<Map<String, dynamic>> duplicateCustomView(String id) async {
    return _cvOf(_dataMap(await _send('POST', '/api/customviews/$id/duplicate')));
  }

  Future<void> deleteCustomView(String id) async {
    await _send('DELETE', '/api/customviews/$id');
  }

  Future<List<Map<String, dynamic>>> getPicklists() async {
    final env = await _send('GET', '/api/picklists');
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getPicklistValues(String name) async {
    final env = await _send('GET', '/api/picklists/values/$name');
    return extractMapList(env['data']);
  }

  // ── Thai address (same endpoints as the web's ThaiAddressPicker:
  // GET /api/thai-address/*). Lists are static, so they are cached per run.
  final Map<String, Object> _thaiAddrCache = {};

  /// จังหวัด (names, Thai-sorted).
  Future<List<String>> getThaiProvinces() async {
    final hit = _thaiAddrCache['p'];
    if (hit is List<String>) return hit;
    final data = _dataMap(await _send('GET', '/api/thai-address/provinces'));
    final out = [for (final v in (data['provinces'] as List? ?? const [])) '$v'];
    if (out.isNotEmpty) _thaiAddrCache['p'] = out;
    return out;
  }

  /// อำเภอ/เขต of [province].
  Future<List<String>> getThaiDistricts(String province) async {
    final k = 'd|$province';
    final hit = _thaiAddrCache[k];
    if (hit is List<String>) return hit;
    final data = _dataMap(await _send('GET', '/api/thai-address/districts', query: {'province': province}));
    final out = [
      for (final v in (data['districts'] as List? ?? const []))
        if (v is Map) '${v['name'] ?? ''}' else '$v',
    ].where((s) => s.isNotEmpty).toList();
    if (out.isNotEmpty) _thaiAddrCache[k] = out;
    return out;
  }

  /// ตำบล/แขวง of [district]: `{name, postal_code, postal_codes?}`.
  Future<List<Map<String, dynamic>>> getThaiSubdistricts(String province, String district) async {
    final k = 's|$province|$district';
    final hit = _thaiAddrCache[k];
    if (hit is List<Map<String, dynamic>>) return hit;
    final data = _dataMap(await _send('GET', '/api/thai-address/subdistricts', query: {'province': province, 'district': district}));
    final out = extractMapList(data['subdistricts']);
    if (out.isNotEmpty) _thaiAddrCache[k] = out;
    return out;
  }

  /// Areas for a 5-digit postcode: `{subdistrict, district, province, postal_code}`.
  Future<List<Map<String, dynamic>>> getThaiAddressByPostalCode(String postalCode) async {
    final k = 'z|$postalCode';
    final hit = _thaiAddrCache[k];
    if (hit is List<Map<String, dynamic>>) return hit;
    final data = _dataMap(await _send('GET', '/api/thai-address/by-postal-code', query: {'postalCode': postalCode}));
    final out = extractMapList(data['options']);
    _thaiAddrCache[k] = out;
    return out;
  }

  ({DateTime at, String biz, List<Map<String, dynamic>> users})? _usersCache;

  /// The users [getUsersCached] holds for this business (any age), without asking.
  List<Map<String, dynamic>>? peekUsersCached() {
    final c = _usersCache;
    return c != null && c.biz == (_businessId ?? '') ? c.users : null;
  }

  /// Business users for id → name labels; cached 10 minutes per business.
  Future<List<Map<String, dynamic>>> getUsersCached() async {
    final c = _usersCache;
    if (c != null && c.biz == (_businessId ?? '') && DateTime.now().difference(c.at) < const Duration(minutes: 10)) {
      return c.users;
    }
    final biz = _businessId ?? '';
    return _shared('users|$biz', () async {
      final users = await getUsers(limit: 500);
      _usersCache = (at: DateTime.now(), biz: biz, users: users);
      return users;
    });
  }

  /// Every user of the business (no limit) — people pickers must list everyone,
  /// not only the first N alphabetically.
  Future<List<Map<String, dynamic>>> getAllUsers() async {
    final env = await _send('GET', '/api/users');
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getUsers({String? q, int limit = 80}) async {
    final env = await _send('GET', '/api/users', query: {
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      'limit': '$limit',
    });
    return extractMapList(env['data']);
  }

  /// Enabled packages of [businessId] (`{packages:[{id, code, name, ..., enabled}]}`).
  Future<List<Map<String, dynamic>>> getPackagesFor(String businessId) async {
    final env = await _send('GET', '/api/businesses/$businessId/packages');
    return extractMapList(env['data']);
  }

  Future<void> setDefaultPackage({required String packageId, required String businessId}) async {
    await _send('PUT', '/api/me/default-package', data: {
      'package_id': int.tryParse(packageId) ?? packageId,
      'business_id': int.tryParse(businessId) ?? businessId,
    });
  }

  Future<List<Map<String, dynamic>>> getBusinessPackages() async {
    final bid = _businessId;
    if (bid == null || bid.isEmpty) return [];
    final env = await _send('GET', '/api/businesses/$bid/packages');
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getEntityComments(String module, String id) async {
    final env = await _send('GET', '/api/entity/$module/$id/comments');
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> postEntityComment(
    String module,
    String id,
    String body, {
    List<Map<String, dynamic>> attachments = const [],
    Object? parentId,
  }) async {
    return _dataMap(await _send(
      'POST',
      '/api/entity/$module/$id/comments',
      data: {
        'body': body,
        if (attachments.isNotEmpty) 'attachments': attachments,
        if (parentId != null) 'parent_id': parentId,
      },
    ));
  }

  /// Edit a record comment (author; business owner/admin may edit any) → `{id, body, attachments}`.
  /// [attachments] null keeps the current ones.
  Future<Map<String, dynamic>> updateEntityComment(String module, String id, Object commentId, String body, {List<Map<String, dynamic>>? attachments}) async =>
      _dataMap(await _send('PUT', '/api/entity/$module/$id/comments/$commentId', data: {
        'body': body,
        if (attachments != null) 'attachments': attachments,
      }));

  /// People who can be @mentioned on a record: business users who can open it
  /// (`GET /api/entity/:module/:id/mention-users`); servers without the route → all business users.
  Future<List<Map<String, dynamic>>> getEntityMentionUsers(String module, String id) async {
    try {
      final env = await _send('GET', '/api/entity/$module/$id/mention-users');
      return extractMapList(env['data']);
    } catch (_) {
      return getUsersCached();
    }
  }

  /// Delete a record comment and its replies (author; business owner/admin may delete any).
  Future<void> deleteEntityComment(String module, String id, Object commentId) async {
    await _send('DELETE', '/api/entity/$module/$id/comments/$commentId');
  }

  /// Unified history (`audit` / `field_change` / status / engagement events,
  /// newest first) — `GET /api/entity/:module/:id/timeline`.
  Future<List<Map<String, dynamic>>> getEntityTimeline(String module, String id, {int limit = 100}) async {
    final env = await _send('GET', '/api/entity/$module/$id/timeline', query: {'limit': '$limit'});
    return extractMapList(env['data']);
  }

  /// Copies a record; returns the new id.
  Future<String> duplicateEntity(String module, String id) async {
    final m = _dataMap(await _send('POST', '/api/entity/$module/$id/duplicate'));
    return m['id']?.toString() ?? '';
  }

  Future<void> bulkDeleteEntities(String module, List<String> ids) async {
    await _send('POST', '/api/entity/$module/bulk-delete', data: {
      'ids': [for (final i in ids) int.tryParse(i) ?? i],
    });
  }

  /// Uploads comment files and returns comment-attachment maps
  /// (`{url, name, mime, size, file_id}`), the same shape the web sends.
  ///
  /// With [module] + [recordId] the files go to the record's own folder
  /// (`POST /api/entity/:module/:id/upload`) — rights follow the record, no
  /// File Manager permission needed (as the web's photos window). Servers
  /// without that route, or a record that refuses it, fall back to File Manager.
  Future<List<Map<String, dynamic>>> uploadCommentAttachments(
    List<MultipartFile> files, {
    String? module,
    String? recordId,
    ProgressCallback? onSendProgress,
  }) async {
    if (module != null && module.isNotEmpty && recordId != null && recordId.isNotEmpty) {
      // A MultipartFile is sent once — the fallback sends copies.
      final copies = [for (final f in files) f.clone()];
      try {
        return await uploadEntityFiles(module, recordId, files, onSendProgress: onSendProgress);
      } catch (first) {
        try {
          return await _uploadCommentFilesToFileManager(copies, onSendProgress: onSendProgress);
        } catch (_) {
          throw first;
        }
      }
    }
    return _uploadCommentFilesToFileManager(files, onSendProgress: onSendProgress);
  }

  /// Files into a record's own folder (`POST /api/entity/:module/:id/upload`,
  /// at most 20 per request) → comment-attachment maps `{url, name, mime, size}`.
  Future<List<Map<String, dynamic>>> uploadEntityFiles(String module, String id, List<MultipartFile> files, {ProgressCallback? onSendProgress}) async {
    final out = <Map<String, dynamic>>[];
    for (var i = 0; i < files.length; i += 20) {
      final form = FormData();
      for (final f in files.skip(i).take(20)) {
        form.files.add(MapEntry('files', f));
      }
      final env = await _send('POST', '/api/entity/$module/$id/upload', data: form, onSendProgress: onSendProgress);
      final data = env['data'];
      final rows = extractMapList(data is Map ? (data['list'] ?? data['files']) : data);
      for (final r in rows) {
        final path = r['path']?.toString().replaceFirst(RegExp(r'^/+'), '') ?? '';
        final url = r['url']?.toString().isNotEmpty == true ? r['url'].toString() : (path.isEmpty ? '' : (path.startsWith('uploads/') ? '/$path' : '/uploads/$path'));
        if (url.isEmpty) continue;
        out.add({
          'url': url,
          'name': r['name'] ?? 'file',
          'mime': r['mime'] ?? 'application/octet-stream',
          if (r['size'] != null) 'size': r['size'],
        });
      }
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> _uploadCommentFilesToFileManager(List<MultipartFile> files, {ProgressCallback? onSendProgress}) async {
    final res = await uploadFiles(files, onSendProgress: onSendProgress);
    final rows = extractMapList(res['list'] ?? res['files'] ?? res);
    return [
      for (final r in rows)
        if ((r['storage_path'] ?? r['url'])?.toString().isNotEmpty == true)
          {
            'url': r['storage_path'] != null ? '/uploads/${r['storage_path'].toString().replaceFirst(RegExp(r'^/+'), '')}' : r['url'].toString(),
            'name': r['file_name'] ?? r['name'] ?? 'file',
            'mime': r['mime_type'] ?? r['mime'] ?? 'application/octet-stream',
            if ((r['file_size'] ?? r['size']) != null) 'size': r['file_size'] ?? r['size'],
            if (r['id'] != null) 'file_id': r['id'],
          },
    ];
  }

  Future<List<Map<String, dynamic>>> getEntityTags(String module, String id) async {
    final env = await _send('GET', '/api/entity/$module/$id/tags');
    return extractMapList(env['data']);
  }

  Future<void> assignEntityTag(String module, String id, int tagId) async {
    await _send('POST', '/api/entity/$module/$id/tags', data: {'tag_id': tagId});
  }

  Future<void> removeEntityTag(String module, String id, int tagId) async {
    await _send('DELETE', '/api/entity/$module/$id/tags/$tagId');
  }

  Future<List<Map<String, dynamic>>> getTags({String? module, String? q}) async {
    final env = await _send('GET', '/api/tags', query: {
      if (module != null) 'module': module,
      if (q != null && q.isNotEmpty) 'q': q,
    });
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>?> getAttendanceSummary() async {
    final data = _dataMap(await _send('GET', '/api/hr/attendance/summary'));
    return asStringKeyedMap(data['summary']);
  }

  Future<List<Map<String, dynamic>>> getAttendance({String? dateFrom, String? dateTo}) async {
    final env = await _send('GET', '/api/hr/attendance', query: {
      if (dateFrom != null) 'date_from': dateFrom,
      if (dateTo != null) 'date_to': dateTo,
    });
    return extractMapList(env['data']);
  }

  /// [offlineAt]: the punch was made without network at this device time and is
  /// sent later (servers with feature `offline_attendance`).
  Future<Map<String, dynamic>> clockIn({
    required double latitude,
    required double longitude,
    String? address,
    DateTime? offlineAt,
    String? workMode,
  }) async {
    return _dataMap(await _send('POST', '/api/hr/attendance/clock-in', data: {
      'source': 'app',
      'work_mode': ?workMode,
      'latitude': latitude,
      'longitude': longitude,
      if (address != null) 'address': address,
      if (offlineAt != null) ...{'offline': true, 'client_time': offlineAt.toUtc().toIso8601String()},
    }));
  }

  Future<Map<String, dynamic>> clockOut({
    required double latitude,
    required double longitude,
    String? address,
    DateTime? offlineAt,
    String? workMode,
  }) async {
    return _dataMap(await _send('POST', '/api/hr/attendance/clock-out', data: {
      'source': 'app',
      'work_mode': ?workMode,
      'latitude': latitude,
      'longitude': longitude,
      if (address != null) 'address': address,
      if (offlineAt != null) ...{'offline': true, 'client_time': offlineAt.toUtc().toIso8601String()},
    }));
  }

  /// สถานที่ลงเวลา: offices with radius (NEXTX `GET /api/hr/attendance/places`).
  Future<List<Map<String, dynamic>>> getAttendancePlaces() async {
    final data = _dataMap(await _send('GET', '/api/hr/attendance/places'));
    return extractMapList(data['places']);
  }

  /// คะแนนลงเวลา (NEXTX `GET /api/hr/points/me/summary`): `{enabled, balance,
  /// earned_this_month, earned_this_week, today, week:{days, achieved, …}, rules}`.
  Future<Map<String, dynamic>?> getHrPointsSummary() async {
    final data = _dataMap(await _send('GET', '/api/hr/points/me/summary'));
    return asStringKeyedMap(data['summary']);
  }

  /// Map API Config ที่บริษัทใช้ (NEXTX `GET /api/settings/map-config`):
  /// `{provider, render, tile_url, attribution, default_center, …}` — ไม่มีความลับ
  Future<Map<String, dynamic>?> getMapConfig() async {
    final data = _dataMap(await _send('GET', '/api/settings/map-config'));
    return asStringKeyedMap(data['config']);
  }

  /// Points history, newest first (`items` + `has_more`).
  Future<({List<Map<String, dynamic>> items, bool hasMore})> getHrPointsHistory({
    String? dateFrom,
    String? dateTo,
    int limit = 30,
    int offset = 0,
  }) async {
    final data = _dataMap(await _send('GET', '/api/hr/points/me/history', query: {
      'limit': limit,
      'offset': offset,
      'date_from': ?dateFrom,
      'date_to': ?dateTo,
    }));
    return (items: extractMapList(data['items']), hasMore: data['has_more'] == true);
  }

  Future<List<Map<String, dynamic>>> getLeaveTypes() async {
    final env = await _send('GET', '/api/hr/leave-types');
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getLeaveBalance({int? year}) async {
    final env = await _send('GET', '/api/hr/leave-balance', query: {
      if (year != null) 'year': '$year',
    });
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getLeaveRequests({bool all = false, String? status}) async {
    final env = await _send('GET', '/api/hr/leave-requests', query: {
      if (all) 'all': '1',
      if (status != null) 'status': status,
    });
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> postLeaveRequest({
    required int leaveTypeId,
    required String startDate,
    required String endDate,
    String? reason,
  }) async {
    return _dataMap(await _send('POST', '/api/hr/leave-requests', data: {
      'leave_type_id': leaveTypeId,
      'start_date': startDate,
      'end_date': endDate,
      if (reason != null) 'reason': reason,
    }));
  }

  /// Attach images / PDF to the caller's own Pending leave request (feature `leave_attachments`).
  Future<List<Map<String, dynamic>>> uploadLeaveAttachments(String requestId, List<({List<int> bytes, String name})> files) async {
    final form = FormData();
    for (final f in files) {
      form.files.add(MapEntry('files[]', MultipartFile.fromBytes(f.bytes, filename: f.name)));
    }
    final data = _dataMap(await _send('POST', '/api/hr/leave-requests/$requestId/attachments', data: form));
    return extractMapList(data['attachments']);
  }

  /// Removes it from the request (the server keeps the file — nothing is destroyed).
  Future<List<Map<String, dynamic>>> removeLeaveAttachment(String requestId, String fileId) async {
    final data = _dataMap(await _send('DELETE', '/api/hr/leave-requests/$requestId/attachments/${Uri.encodeComponent(fileId)}'));
    return extractMapList(data['attachments']);
  }

  /// Bytes of an attachment (`url` from the list: `/api/hr/leave-requests/:id/attachments/:fileId`).
  Future<List<int>> downloadLeaveAttachment(String url) => _downloadBytes(url);

  /// `{pending_leave_count, today_clocked_in_count, date}` for HR.
  Future<Map<String, dynamic>> getHrDashboard() async {
    return _dataMap(await _send('GET', '/api/hr/dashboard'));
  }

  /// Everyone's punches for one day (`yyyy-MM-dd`).
  Future<List<Map<String, dynamic>>> getAttendanceReport(String date) async {
    final env = await _send('GET', '/api/hr/attendance/report', query: {'date': date});
    return extractMapList(env['data']);
  }

  /// Requester cancels their own Pending request (NEXTX `PUT /leave-requests/:id/cancel`).
  Future<void> cancelLeave(String id) async {
    await _send('PUT', '/api/hr/leave-requests/$id/cancel');
  }

  Future<Map<String, dynamic>> approveLeave(String id, {required bool approve, String? reason}) async {
    return _dataMap(await _send('PUT', '/api/hr/leave-requests/$id/approve', data: {
      'action': approve ? 'approve' : 'reject',
      if (reason != null) 'reject_reason': reason,
    }));
  }

  Future<Map<String, dynamic>> getActivityVisit(String id) async {
    return _dataMap(await _send('GET', '/api/activity/$id/visit'));
  }

  Future<Map<String, dynamic>> validateCheckin(String id, {required double lat, required double lng}) async {
    return _dataMap(await _send(
      'GET',
      '/api/activity/$id/checkin/validate',
      query: {'location': '$lat,$lng'},
    ));
  }

  Future<Map<String, dynamic>> activityCheckin(
    String id, {
    required double lat,
    required double lng,
    String? imagename,
  }) async {
    return _dataMap(await _send('POST', '/api/activity/$id/checkin', data: {
      'location': '$lat,$lng',
      if (imagename != null && imagename.isNotEmpty) 'imagename': imagename,
    }));
  }

  Future<Map<String, dynamic>> activityCheckout(
    String id, {
    required double lat,
    required double lng,
  }) async {
    return _dataMap(await _send('POST', '/api/activity/$id/checkout', data: {
      'location': '$lat,$lng',
    }));
  }

  /// `GET /api/me/signatures` — TH/EN signature paths + public URLs.
  Future<Map<String, dynamic>> getMySignatures() async => _dataMap(await _send('GET', '/api/me/signatures'));

  /// `POST /api/uploads/signature` (PNG/JPEG ≤ 2 MB) → stored path `signatures/...`.
  Future<String> uploadSignatureImage(List<int> bytes, String filename) async {
    final form = FormData()..files.add(MapEntry('file', MultipartFile.fromBytes(bytes, filename: filename)));
    final data = _dataMap(await _send('POST', '/api/uploads/signature', data: form));
    final path = data['path']?.toString() ?? '';
    if (path.isEmpty) throw ApiException(500, 'อัปโหลดลายเซ็นไม่สำเร็จ');
    return path;
  }

  /// `PUT /api/me/signatures` — set a path or clear a slot.
  Future<Map<String, dynamic>> saveMySignatures({String? th, String? en, bool clearTh = false, bool clearEn = false}) async =>
      _dataMap(await _send('PUT', '/api/me/signatures', data: {
        if (th != null) 'upload_signature_th': th,
        if (en != null) 'upload_signature_en': en,
        if (clearTh) 'clear_th': true,
        if (clearEn) 'clear_en': true,
      }));

  /// `POST /api/me/phone/otp/request` — SMS code to bind/verify a mobile number.
  Future<Map<String, dynamic>> requestPhoneBindOtp(String phone) async =>
      _dataMap(await _send('POST', '/api/me/phone/otp/request', data: {'phone': phone}));

  Future<Map<String, dynamic>> verifyPhoneBindOtp(String phone, String code) async =>
      _dataMap(await _send('POST', '/api/me/phone/otp/verify', data: {'phone': phone, 'code': code}));

  /// `POST /api/activity/:id/photos` — multer field is `files` (not `files[]`).
  /// Returns the stored photos (`{id, name, path, url?, mime, size}`).
  /// `POST /api/crm/business-card/scan` — read a business card into Lead /
  /// Contact / Account fields (nothing is saved). [ocrText] is the phone's own
  /// OCR, used by the server only when it has no AI vision key.
  Future<Map<String, dynamic>> scanBusinessCard(
    String module, {
    List<int>? front,
    List<int>? back,
    String? ocrText,
  }) async {
    final form = FormData();
    form.fields.add(MapEntry('module', module));
    if (ocrText != null && ocrText.trim().isNotEmpty) form.fields.add(MapEntry('ocr_text', ocrText));
    if (front != null) {
      form.files.add(MapEntry('front', MultipartFile.fromBytes(front, filename: 'card_front.jpg', contentType: DioMediaType('image', 'jpeg'))));
    }
    if (back != null) {
      form.files.add(MapEntry('back', MultipartFile.fromBytes(back, filename: 'card_back.jpg', contentType: DioMediaType('image', 'jpeg'))));
    }
    return _dataMap(await _send('POST', '/api/crm/business-card/scan', data: form));
  }

  Future<List<Map<String, dynamic>>> uploadActivityPhotos(String id, List<MultipartFile> files) async {
    final form = FormData();
    for (final f in files) {
      form.files.add(MapEntry('files', f));
    }
    final env = await _send('POST', '/api/activity/$id/photos', data: form);
    return extractMapList(env['data']);
  }

  /// `DELETE /api/activity/:id/photos/:photoId` — the visit photos left.
  Future<List<Map<String, dynamic>>> deleteActivityPhoto(String id, String photoId) async {
    final env = await _send('DELETE', '/api/activity/$id/photos/${Uri.encodeComponent(photoId)}');
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getBoards({String? q, bool writable = false}) async {
    final env = await _send('GET', '/api/boards', query: {
      if (q != null && q.isNotEmpty) 'q': q,
      if (writable) 'writable': 1,
    });
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getBoardStatuses(String boardId) async {
    final env = await _send('GET', '/api/boards/$boardId/statuses');
    return extractMapList(env['data']);
  }

  /// Sprints of a board (`GET /api/boards/:id/sprints`): `{id, name, state, start_date, end_date, sort_order}`.
  Future<List<Map<String, dynamic>>> getBoardSprints(String boardId) async {
    final env = await _send('GET', '/api/boards/$boardId/sprints');
    return extractMapList(env['data']);
  }

  /// My saved board settings on the web (`default_view`, list columns…); `{}` when none.
  Future<Map<String, dynamic>> getBoardListPreference(String boardId) async =>
      _dataMap(await _send('GET', '/api/boards/$boardId/list-preference'));

  /// Uploads a board cover picture (`POST /api/boards/upload-cover`, field `file`); returns its URL
  /// to save as the board's `image_url`.
  Future<String> uploadBoardCover(MultipartFile file) async {
    final form = FormData()..files.add(MapEntry('file', file));
    final d = _dataMap(await _send('POST', '/api/boards/upload-cover', data: form));
    return '${d['url'] ?? ''}';
  }

  /// Board look / settings fields (`image_url`, `icon`, `color`, …) — only the keys given change.
  Future<Map<String, dynamic>> updateBoard(String boardId, Map<String, dynamic> body) async =>
      _dataMap(await _send('PUT', '/api/boards/$boardId', data: body));

  /// Archive / restore a board (same as the web's board menu).
  Future<Map<String, dynamic>> setBoardArchived(String boardId, bool archived) async =>
      _dataMap(await _send('PUT', '/api/boards/$boardId', data: {'archived': archived}));

  /// Boards I opened lately, newest first: `[{board_id, opened_at}]` (shared with the web).
  Future<List<Map<String, dynamic>>> getRecentBoards({String? businessId}) async {
    final env = await _send('GET', '/api/me/recent-boards', query: {if (businessId != null) 'business_id': businessId});
    final d = env['data'];
    if (d is Map && d['items'] is List) return extractMapList(d['items']);
    return extractMapList(d);
  }

  /// Records that I opened a board (feeds "เปิดล่าสุด" on the web and the app).
  Future<void> touchRecentBoard(String boardId, {String? businessId}) async {
    await _send('POST', '/api/me/recent-boards', data: {
      'board_id': int.tryParse(boardId) ?? boardId,
      if (businessId != null) 'business_id': int.tryParse(businessId) ?? businessId,
    });
  }

  /// Pinned (★) board ids in display order — stored on the server and shared with the web.
  /// Every call returns the latest list.
  Future<List<String>> getBoardFavorites({String? businessId}) async =>
      _boardFavIds(await _send('GET', '/api/me/board-favorites', query: {'business_id': ?businessId}));

  /// Pin a board (new pins go to the top, like the web).
  Future<List<String>> addBoardFavorite(String boardId, {String? businessId}) async =>
      _boardFavIds(await _send('POST', '/api/me/board-favorites', data: {
        'board_id': int.tryParse(boardId) ?? boardId,
        'position': 'first',
        if (businessId != null) 'business_id': int.tryParse(businessId) ?? businessId,
      }));

  Future<List<String>> removeBoardFavorite(String boardId, {String? businessId}) async =>
      _boardFavIds(await _send('DELETE', '/api/me/board-favorites/${Uri.encodeComponent(boardId)}',
          query: {'business_id': ?businessId}));

  /// New order of the pins (only reorders; never adds or removes).
  Future<List<String>> reorderBoardFavorites(List<String> ids, {String? businessId}) async =>
      _boardFavIds(await _send('PUT', '/api/me/board-favorites/order', data: {
        'ids': [for (final id in ids) int.tryParse(id) ?? id],
        if (businessId != null) 'business_id': int.tryParse(businessId) ?? businessId,
      }));

  /// One-time move of pins saved on this phone to the server (union — nothing is removed).
  Future<List<String>> mergeBoardFavorites(List<String> ids, {String? businessId}) async =>
      _boardFavIds(await _send('POST', '/api/me/board-favorites/merge', data: {
        'ids': [for (final id in ids) int.tryParse(id) ?? id],
        if (businessId != null) 'business_id': int.tryParse(businessId) ?? businessId,
      }));

  static List<String> _boardFavIds(Map<String, dynamic> env) {
    final d = env['data'];
    final ids = d is Map ? d['ids'] : env['ids'];
    if (ids is! List) return <String>[];
    return [for (final x in ids) if (x != null && '$x'.isNotEmpty) '$x'];
  }

  Future<List<Map<String, dynamic>>> getWorkspaceItems({
    String? boardIds,
    String? q,
    String? assigneeId,
    bool excludeDone = false,
    bool excludeEpic = false,
    int limit = 200,
    String? dueFrom,
    String? dueTo,
    String? types,
    CancelToken? cancel,
  }) async {
    final env = await _send('GET', '/api/workspace/items', cancel: cancel, query: {
      if (dueFrom != null) 'due_from': dueFrom,
      if (dueTo != null) 'due_to': dueTo,
      if (types != null && types.isNotEmpty) 'type': types,
      if (boardIds != null && boardIds.isNotEmpty) 'board_ids': boardIds,
      if (q != null && q.isNotEmpty) 'q': q,
      if (assigneeId != null && assigneeId.isNotEmpty) 'assignee_id': assigneeId,
      if (excludeDone) 'exclude_done': '1',
      if (excludeEpic) 'exclude_epic': '1',
      'limit': '$limit',
    });
    return extractMapList(env['data']);
  }

  /// `GET /api/workspace/items` with the web's own filter params (board_ids,
  /// status_ids, assignee_ids, priorities, overdue, exclude_done, sort_column, …).
  /// [countOnly] asks only for the total (the filter sheet's live "show N").
  Future<({List<Map<String, dynamic>> list, int? total})> queryWorkspaceItems(
    Map<String, String> params, {
    bool countOnly = false,
    CancelToken? cancel,
  }) async {
    final env = await _send('GET', '/api/workspace/items', cancel: cancel, query: {
      ...params,
      if (countOnly) 'count_only': '1',
    });
    final d = env['data'];
    final total = d is Map ? int.tryParse('${d['total'] ?? ''}') : null;
    return (list: countOnly ? const <Map<String, dynamic>>[] : extractMapList(d), total: total);
  }

  // ── Weekly Follow extras (web "รายสัปดาห์"): settings, labels, notes, day marks, card order, time logs.

  /// `GET /api/workspace/weekly`: settings, labels, notes, item labels, day types, day marks, item ranks.
  Future<Map<String, dynamic>> getWeeklyBundle({required String from, required String to, String? boardId}) async =>
      _dataMap(await _send('GET', '/api/workspace/weekly', query: {'from': from, 'to': to, if (boardId != null) 'board_id': boardId}));

  /// Time logs of the week (`{logs, day_totals, user_day_totals}`); [boardIds] empty = every board.
  Future<Map<String, dynamic>> getWeeklyWorklogs({required String from, required String to, List<String> boardIds = const []}) async =>
      _dataMap(await _send('GET', '/api/workspace/weekly/worklogs', query: {'from': from, 'to': to, if (boardIds.isNotEmpty) 'board_ids': boardIds.join(',')}));

  /// The user's own weekly settings (`show_weekend`, `day_colors`, `member_order`, `hidden_members`).
  Future<void> saveWeeklySettings(Map<String, dynamic> settings) async =>
      _send('PUT', '/api/workspace/weekly/settings', data: {...settings, 'scope': 'user'});

  /// A person's note for a day (empty = delete).
  Future<void> saveWeeklyNote({required String userId, required String day, required String note}) async =>
      _send('PUT', '/api/workspace/weekly/notes', data: {'user_id': int.tryParse(userId) ?? 0, 'plan_date': day, 'note': note});

  /// [kind] `labels` (ป้ายงาน) or `day-types` (ประกาศวัน).
  Future<Map<String, dynamic>> createWeeklyTag(String kind, {required String name, required String color}) async =>
      _dataMap(await _send('POST', '/api/workspace/weekly/$kind', data: {'name': name, 'color': color}));

  Future<Map<String, dynamic>> updateWeeklyTag(String kind, String id, {required String name, required String color}) async =>
      _dataMap(await _send('PUT', '/api/workspace/weekly/$kind/$id', data: {'name': name, 'color': color}));

  Future<void> deleteWeeklyTag(String kind, String id) async => _send('DELETE', '/api/workspace/weekly/$kind/$id');

  /// Marks a person's day (ลาป่วย…); [dayTypeId] null = clear the mark.
  Future<void> saveWeeklyDayMark({required String userId, required String day, String? dayTypeId}) async {
    if (dayTypeId == null) {
      await _send('DELETE', '/api/workspace/weekly/day-marks', query: {'user_id': userId, 'plan_date': day});
    } else {
      await _send('PUT', '/api/workspace/weekly/day-marks', data: {'user_id': int.tryParse(userId) ?? 0, 'plan_date': day, 'day_type_id': int.tryParse(dayTypeId) ?? 0});
    }
  }

  /// Order of a person's cards in one day (or `remain`): `[(boardId, kind, id)]`.
  Future<void> saveWeeklyItemRank({required String userId, required String bucket, required List<(String, String, String)> items}) async =>
      _send('PUT', '/api/workspace/weekly/item-rank', data: {
        'user_id': int.tryParse(userId) ?? 0,
        'bucket': bucket,
        'items': [for (final (b, k, id) in items) {'board_id': int.tryParse(b) ?? 0, 'item_kind': k, 'item_id': int.tryParse(id) ?? 0}],
      });

  /// Weekly labels on one card.
  Future<void> saveWeeklyItemLabels({required String boardId, required String kind, required String id, required List<String> labelIds}) async =>
      _send('PUT', '/api/workspace/weekly/item-labels', data: {
        'board_id': int.tryParse(boardId) ?? 0,
        'item_kind': kind,
        'item_id': int.tryParse(id) ?? 0,
        'label_ids': [for (final l in labelIds) int.tryParse(l) ?? 0],
      });

  /// Statuses of every board in the business (`GET /api/workspace/board-meta`):
  /// board id → its status rows.
  /// Activity labels this user can see (`/api/activity-labels` → `{list}`).
  Future<List<Map<String, dynamic>>> getActivityLabels() async {
    final env = await _send('GET', '/api/activity-labels');
    final d = env['data'];
    final raw = d is Map ? d['list'] : d;
    return [for (final r in raw is List ? raw : const []) if (r is Map) Map<String, dynamic>.from(r)];
  }

  Future<Map<String, List<Map<String, dynamic>>>> getWorkspaceBoardStatuses() async {
    final env = await _send('GET', '/api/workspace/board-meta');
    final d = env['data'];
    final raw = d is Map ? d['statuses'] : null;
    final out = <String, List<Map<String, dynamic>>>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        out['$k'] = [for (final r in v is List ? v : const []) if (r is Map) Map<String, dynamic>.from(r)];
      });
    }
    return out;
  }

  Future<Map<String, dynamic>> putBoardTask(
    String boardId,
    String taskId,
    Map<String, dynamic> body,
  ) async {
    return _dataMap(await _send('PUT', '/api/boards/$boardId/tasks/$taskId', data: body));
  }

  /// Uploads files to a board; returns `[{url, name, size, mime}]` to store on a task.
  Future<List<Map<String, dynamic>>> uploadBoardAttachments(String boardId, List<MultipartFile> files, {ProgressCallback? onSendProgress}) async {
    final form = FormData();
    for (final f in files) {
      form.files.add(MapEntry('files', f));
    }
    final env = await _send('POST', '/api/boards/$boardId/attachments', data: form, onSendProgress: onSendProgress);
    return extractMapList(env['data']);
  }

  /// Absolute URL for a relative upload path such as `/uploads/boards/1/a.png`.
  String absoluteUrl(String url) {
    if (url.startsWith('http://') || url.startsWith('https://')) return url;
    final base = _dio.options.baseUrl.replaceAll(RegExp(r'/+$'), '');
    return '$base${url.startsWith('/') ? '' : '/'}$url';
  }

  // ── Workspace (boards / epics / tasks) — same endpoints as the NEXTX web.

  /// `kind`: `task` (task/bug/story/subtask/checklist) or `epic`.
  String _wsPath(String boardId, String kind, String id) =>
      '/api/boards/$boardId/${kind == 'epic' ? 'epics' : 'tasks'}/$id';

  Future<Map<String, dynamic>> getBoard(String boardId) async => _dataMap(await _send('GET', '/api/boards/$boardId'));

  Future<List<Map<String, dynamic>>> getBoardTasks(String boardId, {bool lite = true, String? epicId, String? ids}) async {
    final env = await _send('GET', '/api/boards/$boardId/tasks', query: {
      if (lite) 'fields': 'lite',
      if (epicId != null) 'epic_id': epicId,
      if (epicId != null) 'include_children': '1',
      if (ids != null) 'ids': ids,
    });
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getBoardEpics(String boardId, {bool lite = true, String? ids}) async {
    final env = await _send('GET', '/api/boards/$boardId/epics', query: {
      if (lite) 'fields': 'lite',
      if (ids != null) 'ids': ids,
    });
    return extractMapList(env['data']);
  }

  /// One task or epic with every field (description, attachments…).
  Future<Map<String, dynamic>?> getWorkspaceItem(String boardId, String kind, String id) async {
    final list = kind == 'epic'
        ? await getBoardEpics(boardId, lite: false, ids: id)
        : await getBoardTasks(boardId, lite: false, ids: id);
    return list.where((e) => '${e['id']}' == id).firstOrNull ?? (list.isEmpty ? null : list.first);
  }

  Future<Map<String, dynamic>> createWorkspaceItem(String boardId, String kind, Map<String, dynamic> body) async =>
      _dataMap(await _send('POST', '/api/boards/$boardId/${kind == 'epic' ? 'epics' : 'tasks'}', data: body));

  Future<Map<String, dynamic>> updateWorkspaceItem(String boardId, String kind, String id, Map<String, dynamic> body) async =>
      _dataMap(await _send('PUT', _wsPath(boardId, kind, id), data: body));

  Future<void> deleteWorkspaceItem(String boardId, String kind, String id) async {
    await _send('DELETE', _wsPath(boardId, kind, id));
  }

  Future<Map<String, dynamic>> moveWorkspaceItem(String boardId, String kind, String id, String targetBoardId) async =>
      _dataMap(await _send('POST', '${_wsPath(boardId, kind, id)}/move', data: {'target_board_id': targetBoardId}));

  /// New order of sibling tasks (e.g. one Kanban column).
  Future<void> reorderBoardTasks(String boardId, List<String> orderedIds) async {
    await _send('PUT', '/api/boards/$boardId/tasks/reorder', data: {
      'ordered_ids': [for (final id in orderedIds) int.tryParse(id) ?? id],
    });
  }

  /// `items`: `[(kind, id)]`; `updates`: status_id / assignee_id / priority / dates…
  Future<void> bulkUpdateWorkspaceItems(String boardId, List<(String, String)> items, Map<String, dynamic> updates) async {
    await _send('PUT', '/api/boards/$boardId/bulk-update', data: {
      'item_ids': [for (final (k, id) in items) {'type': k, 'id': int.tryParse(id) ?? id}],
      'updates': updates,
    });
  }

  /// Moves the items to the trash; returns the trash ids (for undo with [restoreWorkspaceTrashBulk]).
  Future<List<String>> bulkDeleteWorkspaceItems(String boardId, List<(String, String)> items) async {
    final res = await _send('POST', '/api/boards/$boardId/bulk-delete', data: {
      'item_ids': [for (final (k, id) in items) {'type': k, 'id': int.tryParse(id) ?? id}],
    });
    final data = res['data'] is Map ? res['data'] as Map : res;
    final ids = data['trash_ids'];
    return ids is List ? [for (final i in ids) '$i'] : const [];
  }

  /// Copies Task / Subtask rows (title + " (สำเนา)", or " (Copy)" in English); returns the new rows.
  /// Epics are skipped by the server.
  Future<List<Map<String, dynamic>>> bulkDuplicateWorkspaceItems(String boardId, List<(String, String)> items) async {
    final res = await _send('POST', '/api/boards/$boardId/bulk-duplicate', data: {
      'item_ids': [for (final (k, id) in items) {'type': k, 'id': int.tryParse(id) ?? id}],
      'locale': L10n.isEn ? 'en' : 'th',
    });
    final data = res['data'] is Map ? res['data'] as Map : res;
    return extractMapList(data['items']);
  }

  /// Undo for a bulk delete.
  Future<void> restoreWorkspaceTrashBulk(List<String> trashIds) async {
    await _send('POST', '/api/workspace/trash/bulk-restore', data: {
      'ids': [for (final id in trashIds) int.tryParse(id) ?? id],
    });
  }

  // Worklogs (ลงเวลา)
  Future<Map<String, dynamic>> addWorklog(
    String boardId,
    String taskId, {
    required int minutes,
    String? description,
    int? remainingMinutes,
    String? startedAt,
  }) async =>
      _dataMap(await _send('POST', '/api/boards/$boardId/tasks/$taskId/worklogs', data: {
        'time_spent_minutes': minutes,
        if (description != null && description.isNotEmpty) 'work_description': description,
        if (remainingMinutes != null) 'time_remaining_minutes': remainingMinutes,
        if (startedAt != null) 'started_at': startedAt,
      }));

  Future<Map<String, dynamic>> updateWorklog(
    String boardId,
    String taskId,
    String worklogId, {
    required int minutes,
    String? description,
    int? remainingMinutes,
    String? startedAt,
    bool updateComment = false,
  }) async =>
      _dataMap(await _send('PUT', '/api/boards/$boardId/tasks/$taskId/worklogs/$worklogId', data: {
        'time_spent_minutes': minutes,
        'work_description': description ?? '',
        if (remainingMinutes != null) 'time_remaining_minutes': remainingMinutes,
        if (startedAt != null) 'started_at': startedAt,
        // Also rewrite the comment posted with this worklog (web "อัปเดตคอมเมนต์ด้วย").
        if (updateComment) 'update_comment': true,
      }));

  Future<void> deleteWorklog(String boardId, String taskId, String worklogId) async {
    await _send('DELETE', '/api/boards/$boardId/tasks/$taskId/worklogs/$worklogId');
  }

  // Comments (tasks and epics)
  Future<List<Map<String, dynamic>>> getItemComments(String boardId, String kind, String id) async {
    final env = await _send('GET', '${_wsPath(boardId, kind, id)}/comments');
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> addItemComment(
    String boardId,
    String kind,
    String id,
    String body, {
    String? parentId,
    List<Map<String, dynamic>> attachments = const [],
  }) async =>
      _dataMap(await _send('POST', '${_wsPath(boardId, kind, id)}/comments', data: {
        'body': body,
        if (parentId != null) 'parent_id': int.tryParse(parentId) ?? parentId,
        if (attachments.isNotEmpty) 'attachments': attachments,
      }));

  Future<void> updateItemComment(String boardId, String kind, String id, String commentId, String body) async {
    await _send('PUT', '${_wsPath(boardId, kind, id)}/comments/$commentId', data: {'body': body});
  }

  Future<void> deleteItemComment(String boardId, String kind, String id, String commentId) async {
    await _send('DELETE', '${_wsPath(boardId, kind, id)}/comments/$commentId');
  }

  /// Toggles my like; returns `{liked, like_count}`.
  Future<Map<String, dynamic>> toggleItemCommentLike(String boardId, String kind, String id, String commentId) async =>
      _dataMap(await _send('POST', '${_wsPath(boardId, kind, id)}/comments/$commentId/like'));

  /// Change history of one item (status, assignee, fields, comments, worklogs…).
  Future<List<Map<String, dynamic>>> getItemActivity(String boardId, String kind, String id, {int limit = 100}) async {
    final env = await _send('GET', '/api/boards/$boardId/activity', query: {
      kind == 'epic' ? 'epic_id' : 'task_id': id,
      'limit': '$limit',
      'fields': 'lite',
    });
    return extractMapList(env['data']);
  }

  // Watchers / links
  Future<List<Map<String, dynamic>>> getItemWatchers(String boardId, String kind, String id) async =>
      extractMapList((await _send('GET', '/api/boards/$boardId/items/$kind/$id/watchers'))['data']);

  Future<void> addItemWatcher(String boardId, String kind, String id, String userId) async {
    await _send('POST', '/api/boards/$boardId/items/$kind/$id/watchers', data: {'user_id': int.tryParse(userId) ?? userId});
  }

  Future<void> removeItemWatcher(String boardId, String kind, String id, String userId) async {
    await _send('DELETE', '/api/boards/$boardId/items/$kind/$id/watchers/$userId');
  }

  Future<List<Map<String, dynamic>>> getItemLinks(String boardId, String kind, String id) async =>
      extractMapList((await _send('GET', '/api/boards/$boardId/items/$kind/$id/links'))['data']);

  Future<void> addItemLink(String boardId, String kind, String id,
      {required String toKind, required String toId, String linkType = 'relates_to'}) async {
    await _send('POST', '/api/boards/$boardId/items/$kind/$id/links', data: {
      'to_type': toKind,
      'to_id': int.tryParse(toId) ?? toId,
      'link_type': linkType,
    });
  }

  Future<void> deleteItemLink(String boardId, String linkId) async {
    await _send('DELETE', '/api/boards/$boardId/item-links/$linkId');
  }

  // Board-level
  Future<Map<String, dynamic>> duplicateBoard(String boardId) async =>
      _dataMap(await _send('POST', '/api/boards/$boardId/duplicate'));

  Future<List<Map<String, dynamic>>> getBoardItemTags(String boardId) async =>
      extractMapList((await _send('GET', '/api/boards/$boardId/item-tags'))['data']);

  Future<List<Map<String, dynamic>>> getBoardReleases(String boardId) async =>
      extractMapList((await _send('GET', '/api/boards/$boardId/releases'))['data']);

  // Trash
  Future<Map<String, dynamic>> getWorkspaceTrash({int limit = 50, int offset = 0}) async =>
      _dataMap(await _send('GET', '/api/workspace/trash', query: {'limit': '$limit', 'offset': '$offset'}));

  Future<void> restoreWorkspaceTrash(String id) async {
    await _send('POST', '/api/workspace/trash/$id/restore');
  }

  Future<void> purgeWorkspaceTrash(String id) async {
    await _send('DELETE', '/api/workspace/trash/$id');
  }

  /// Smart checklist rows of a task (`{checklist, items, progress}` → items).
  Future<List<Map<String, dynamic>>> getSmartChecklist(String boardId, String taskId) async {
    final env = await _send('GET', '/api/boards/$boardId/items/task/$taskId/smart-checklist');
    final data = env['data'];
    return extractMapList(data is Map ? data['items'] : data);
  }

  Future<Map<String, dynamic>> addSmartChecklistItem(String boardId, String taskId, String title) async =>
      _dataMap(await _send('POST', '/api/boards/$boardId/items/task/$taskId/smart-checklist/items',
          data: {'title': title, 'item_kind': 'item', 'status': 'todo'}));

  Future<Map<String, dynamic>> updateSmartChecklistItem(String boardId, String itemId, Map<String, dynamic> patch) async =>
      _dataMap(await _send('PATCH', '/api/boards/$boardId/smart-checklist/items/$itemId', data: patch));

  Future<void> deleteSmartChecklistItem(String boardId, String itemId) async {
    await _send('DELETE', '/api/boards/$boardId/smart-checklist/items/$itemId');
  }

  Future<List<Map<String, dynamic>>> getTaskComments(String boardId, String taskId) async {
    final env = await _send('GET', '/api/boards/$boardId/tasks/$taskId/comments');
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> postTaskComment(String boardId, String taskId, String body) async {
    return _dataMap(await _send('POST', '/api/boards/$boardId/tasks/$taskId/comments', data: {'body': body}));
  }

  Future<List<Map<String, dynamic>>> getTaskWorklogs(String boardId, String taskId) async {
    final env = await _send('GET', '/api/boards/$boardId/tasks/$taskId/worklogs');
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> postTaskWorklog(
    String boardId,
    String taskId, {
    required int minutes,
    String? description,
  }) async {
    return _dataMap(await _send(
      'POST',
      '/api/boards/$boardId/tasks/$taskId/worklogs',
      data: {
        'time_spent_minutes': minutes,
        if (description != null) 'work_description': description,
      },
    ));
  }

  Future<List<Map<String, dynamic>>> getNotifications({int limit = 50}) async {
    return (await getNotificationsPage(limit: limit)).items;
  }

  /// Cursor-paged notifications. [category] matches NEXTX categories
  /// (work, case, calendar, chat, sales, quotation, job, mail, …).
  Future<({List<Map<String, dynamic>> items, String? nextCursor})> getNotificationsPage({
    int limit = 30,
    String? cursor,
    String? category,
    bool unreadOnly = false,
  }) async {
    final env = await _send('GET', '/api/notifications', query: {
      'limit': '$limit',
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      if (category != null && category != 'all') 'category': category,
      if (unreadOnly) 'unread': '1',
      // Announcements the sender did not send to the app are left out.
      'channel': 'app',
    });
    final data = env['data'];
    final next = data is Map ? data['next_cursor']?.toString() : null;
    return (items: extractMapList(data), nextCursor: (next == null || next.isEmpty || next == 'null') ? null : next);
  }

  Future<void> deleteNotification(String id) async {
    await _send('DELETE', '/api/notifications/$id');
  }

  /// Module counts, recent records and upcoming activities for the home screen
  /// (`GET /api/dashboard/home-summary`, already scoped to the user's menus).
  ///
  /// [fields] (newer servers): only those parts, e.g. `['stats', 'upcoming']` →
  /// `{stats, upcoming}` where `upcoming` = the next [limit] activities from now. Older
  /// servers ignore both and send everything (`activities` = their first 150 rows).
  /// The server caches the answer 30 s; [nocache] (pull-to-refresh) skips that.
  Future<Map<String, dynamic>> getHomeSummary({List<String>? fields, int? limit, bool nocache = false}) async {
    return _dataMap(await _send('GET', '/api/dashboard/home-summary', query: {
      if (fields != null && fields.isNotEmpty) 'fields': fields.join(','),
      if (limit != null) 'limit': '$limit',
      if (nocache) 'nocache': '1',
    }));
  }

  /// Routes this server answered 404 (older NEXTX): not asked again for this session.
  final Set<String> _missingRoutes = {};

  /// A 404 from the server (route missing on an older NEXTX).
  static bool isNotFound(Object e) =>
      (e is ApiEnvelopeException && e.statusCode == 404) || (e is ApiException && e.statusCode == 404);

  /// GET of a newer, optional route: null when this server does not have it (404, then
  /// remembered so the next call goes straight to the caller's fallback).
  Future<Map<String, dynamic>?> _optionalGet(String path, {Map<String, dynamic>? query}) async {
    final key = '${_dio.options.baseUrl}|$path';
    if (_missingRoutes.contains(key)) return null;
    try {
      return _dataMap(await _send('GET', path, query: query));
    } catch (e) {
      if (isNotFound(e)) {
        _missingRoutes.add(key);
        return null;
      }
      rethrow;
    }
  }

  /// `GET /api/dashboard/home-stats?days=` — Home "ภาพรวม" in one call:
  /// `{modules: {<module>: {mine, total, spark: [days, oldest → newest]}}, days, from, to}`
  /// (only modules on the caller's menu). Cached 60 s on the server; [nocache]
  /// (pull-to-refresh) skips that. Null on servers without the route (callers fall back
  /// to per-module counts).
  Future<Map<String, dynamic>?> getHomeStats({int days = 7, bool nocache = false}) =>
      _optionalGet('/api/dashboard/home-stats', query: {'days': '$days', if (nocache) 'nocache': '1'});

  /// `GET /api/entity/:module?ids=1,2,3&cols=` — several records in one list call (newer
  /// servers; at most 100 ids). Older servers ignore `ids` and send an ordinary first page,
  /// so callers must match rows by id and look up the missing ones another way.
  Future<List<Map<String, dynamic>>> getEntitiesByIds(String module, List<String> ids, {String? cols}) async {
    if (ids.isEmpty) return const [];
    final page = await getEntityList(module, limit: ids.length.clamp(1, 100), extra: {
      'ids': ids.take(100).join(','),
      if (cols != null && cols.isNotEmpty) 'cols': cols,
    });
    final want = ids.toSet();
    return [for (final r in page.items) if (want.contains('${r['id']}')) r];
  }

  /// `GET /api/calendar/birthdays/upcoming?days=` — birthdays in the next [days]:
  /// `{items: [{module, id, name, birthdate, next_date, days_until, avatar_url?}]}`.
  /// Null on servers without the route.
  Future<List<Map<String, dynamic>>?> getUpcomingBirthdays({int days = 30}) async {
    final data = await _optionalGet('/api/calendar/birthdays/upcoming', query: {'days': '$days'});
    return data == null ? null : extractMapList(data['items']);
  }

  /// `GET /api/dashboard/sales` — deal + quotation pipeline (this year by default).
  /// [dateFrom]/[dateTo] are YYYY-MM-DD (Thai days); none = the server's default.
  /// [userId] = only that owner's deals/quotes (the server checks it is visible).
  Future<Map<String, dynamic>> getSalesDashboard({String? dateFrom, String? dateTo, String? userId}) async => _dataMap(await _send(
        'GET',
        '/api/dashboard/sales',
        query: {if (dateFrom != null) 'dateFrom': dateFrom, if (dateTo != null) 'dateTo': dateTo, if (userId != null) 'userId': userId},
      ));

  /// `GET /api/dashboard/case` — case counts by status / type / priority.
  Future<Map<String, dynamic>> getCaseDashboard({String? dateFrom, String? dateTo, String? userId}) async => _dataMap(await _send(
        'GET',
        '/api/dashboard/case',
        query: {if (dateFrom != null) 'dateFrom': dateFrom, if (dateTo != null) 'dateTo': dateTo, if (userId != null) 'userId': userId},
      ));

  /// Service dashboard (menu `svc-dash-case-summary`): kpis open/closed/overdue + by_status.
  /// [owner] = only cases of that owner (`owners=`).
  Future<Map<String, dynamic>> getCaseSummary({required String dateFrom, required String dateTo, String? owner}) async =>
      _dataMap(await _send('GET', '/api/service-dashboard/case-summary',
          query: {'dateFrom': dateFrom, 'dateTo': dateTo, if (owner != null) 'owners': owner}));

  /// Service dashboard (menu `svc-dash-case-performance`): SLA met / missed / %.
  Future<Map<String, dynamic>> getCasePerformance({required String dateFrom, required String dateTo, String? owner}) async =>
      _dataMap(await _send('GET', '/api/service-dashboard/case-performance',
          query: {'dateFrom': dateFrom, 'dateTo': dateTo, if (owner != null) 'owners': owner}));

  /// `GET /api/dashboard/customer` — lead/contact/account by status, source, funnel, kpis.
  Future<Map<String, dynamic>> getCustomerDashboard({String? dateFrom, String? dateTo, String? userId}) async => _dataMap(await _send(
        'GET',
        '/api/dashboard/customer',
        query: {if (dateFrom != null) 'dateFrom': dateFrom, if (dateTo != null) 'dateTo': dateTo, if (userId != null) 'userId': userId},
      ));

  /// `GET /api/dashboard/activity` — activities by type / status + monthly trend.
  Future<Map<String, dynamic>> getActivityDashboard({String? dateFrom, String? dateTo, String? userId}) async => _dataMap(await _send(
        'GET',
        '/api/dashboard/activity',
        query: {if (dateFrom != null) 'dateFrom': dateFrom, if (dateTo != null) 'dateTo': dateTo, if (userId != null) 'userId': userId},
      ));

  /// Sales dashboard pipeline (menu `sales-dash-pipeline`): kpis, funnel, close_window …
  /// [owner] = only that owner's deals; none = everyone the user may see.
  Future<Map<String, dynamic>> getSalesPipeline({required String dateFrom, required String dateTo, String? owner}) async =>
      _dataMap(await _send('GET', '/api/sales-dashboard/pipeline',
          query: {'dateFrom': dateFrom, 'dateTo': dateTo, if (owner != null) 'owners': owner}));

  /// Sales dashboard activities (menu `sales-dash-activity`): kpis + trend of done / missed / upcoming.
  Future<Map<String, dynamic>> getSalesActivity({required String dateFrom, required String dateTo, String? owner}) async =>
      _dataMap(await _send('GET', '/api/sales-dashboard/activity',
          query: {'dateFrom': dateFrom, 'dateTo': dateTo, if (owner != null) 'owners': owner}));

  /// My Workspace insights: `work_weeks [{week, created, cleared}]`, `case_weeks`.
  Future<Map<String, dynamic>> getHomeWorkInsights({int days = 30}) async =>
      _dataMap(await _send('GET', '/api/home/work', query: {'scope': 'insights', 'days': '$days'}));

  /// Light SLA summary for Home (any user with cases): `counts{open_ok, open_overdue, met, missed}`.
  Future<Map<String, dynamic>> getCaseSlaSummary({int days = 30}) async =>
      _dataMap(await _send('GET', '/api/home/case-sla-summary', query: {'period': '$days'}));

  /// My workspace items grouped by due bucket (`GET /api/home/work`).
  /// `counts` holds overdue / today / upcoming / nodue.
  Future<Map<String, dynamic>> getHomeWork({String bucket = 'all', int limit = 10}) async {
    return _dataMap(await _send('GET', '/api/home/work', query: {'bucket': bucket, 'limit': '$limit'}));
  }

  /// My activities (calendar menu) per due card — responsible + participant,
  /// this business, not closed (`GET /api/home/my-activity-counts`).
  Future<Map<String, dynamic>> getMyActivityCounts() async =>
      _dataMap(await _send('GET', '/api/home/my-activity-counts'));

  // ——— Home-screen widgets (วิดเจ็ตบนหน้าจอโทรศัพท์) ———

  /// `POST /api/me/widget-token` → raw `nxw_…` token for the phone's widgets (read + clock in/out
  /// only; accepted by /api/widgets/* alone). A new one replaces this device's older token.
  Future<String?> createWidgetToken({required String deviceId, required String platform}) async {
    final data = _dataMap(await _send('POST', '/api/me/widget-token', data: {'device_id': deviceId, 'platform': platform}));
    final t = data['token'];
    return t is String && t.isNotEmpty ? t : null;
  }

  /// `DELETE /api/me/widget-token` (logout): the widgets on this device stop reading data.
  Future<void> revokeWidgetToken({required String deviceId}) async {
    await _send('DELETE', '/api/me/widget-token', data: {'device_id': deviceId});
  }

  /// `GET /api/widgets/data?ids=` — the same payloads the widgets draw (app session works too).
  Future<List<Map<String, dynamic>>> getWidgetData(List<String> ids, {String lang = 'th'}) async {
    final data = _dataMap(await _send('GET', '/api/widgets/data', query: {'ids': ids.join(','), 'lang': lang}));
    return extractMapList(data['list']);
  }

  /// `PUT /api/widgets/ai-summary` — Isaac's summary for the ไอแซคแนะนำ widget.
  Future<void> saveWidgetAiSummary(String text, {String lang = 'th'}) async {
    await _send('PUT', '/api/widgets/ai-summary', data: {'text': text, 'lang': lang});
  }

  Future<Map<String, dynamic>> getNotificationSummary() async {
    return _dataMap(await _send('GET', '/api/notifications/summary', query: const {'channel': 'app'}));
  }

  Future<void> markNotificationRead(String id) async {
    await _send('PATCH', '/api/notifications/$id/read');
  }

  /// `PATCH /api/notifications/read-by-link`: every unread bell row of mine that
  /// opens [linkPath] (and [linkId], e.g. a chat room / customer conversation)
  /// becomes read — opening the chat clears its notifications, like the web.
  Future<int> markNotificationsReadByLink(String linkPath, {String? linkId}) async {
    final data = _dataMap(await _send('PATCH', '/api/notifications/read-by-link', data: {
      'link_path': linkPath,
      if (linkId != null && linkId.isNotEmpty) 'link_id': linkId,
    }));
    return (data['count'] as num?)?.toInt() ?? 0;
  }

  /// Device name for the server's device list: the phone model (same as the
  /// `X-Device-Name` header), else the platform.
  static String get pushDeviceName {
    final raw = deviceHeaders['X-Device-Name'];
    if (raw != null && raw.isNotEmpty) {
      try {
        return Uri.decodeComponent(raw);
      } catch (_) {
        return raw;
      }
    }
    return defaultTargetPlatform.name;
  }

  Future<void> registerDeviceToken({
    required String token,
    required String platform,
    String? deviceName,
  }) async {
    await _send('POST', '/api/notifications/device-token', data: {
      'token': token,
      'platform': platform,
      if (deviceName != null) 'device_name': deviceName,
    });
  }

  Future<List<Map<String, dynamic>>> getChatRooms() async {
    final env = await _send('GET', '/api/chat/rooms');
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getCallLogWork({int limit = 50}) async {
    final env = await _send('GET', '/api/call-log/work', query: {
      'limit': '$limit',
      'scope': 'mine',
    });
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getMyJobs({int limit = 50, bool includeDone = false}) async {
    final env = await _send('GET', '/api/field-service/me/jobs', query: {
      'limit': '$limit',
      if (includeDone) 'include_done': '1',
    });
    return extractMapList(env['data']);
  }

  // ── AI Assistant (same endpoints as the web `/ai` page)

  /// Streams `POST /api/ai/chat` (server-sent events). Errors before the
  /// stream starts come back as JSON and are thrown like other API errors.
  Stream<AiStreamEvent> streamAiChat(Map<String, dynamic> body, {CancelToken? cancel}) async* {
    final Response<ResponseBody> res;
    try {
      res = await _dio.post<ResponseBody>(
        '/api/ai/chat',
        data: {...body, 'stream': true},
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.stream,
          headers: {'Accept': 'text/event-stream'},
          receiveTimeout: const Duration(minutes: 6),
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (e) {
      throw _fromDio(e);
    }
    final Stream<String> stream = res.data!.stream.cast<List<int>>().transform(utf8.decoder);
    if ((res.statusCode ?? 200) >= 400) {
      final text = await stream.join();
      dynamic raw;
      try {
        raw = jsonDecode(text);
      } catch (_) {
        raw = text;
      }
      throw _envelopeError(res.statusCode ?? 500, raw);
    }
    yield* parseAiSse(stream);
  }

  /// [projectId] `none` = chats outside any folder. [archived] false hides archived chats
  /// (servers before the archive migration ignore it). [limit]/[offset] page the list.
  Future<List<Map<String, dynamic>>> getAiConversations({String? q, String? projectId, bool? starred, bool? archived, int? limit, int? offset}) async {
    final env = await _send('GET', '/api/ai/conversations', query: {
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      'project_id': ?projectId,
      if (starred != null) 'starred': starred ? '1' : '0',
      if (archived != null) 'archived': archived ? '1' : '0',
      if (limit != null) 'limit': '$limit',
      if (offset != null && offset > 0) 'offset': '$offset',
    });
    final d = env['data'];
    return extractMapList(d is Map ? d['items'] : d);
  }

  Future<Map<String, dynamic>> createAiConversation(Map<String, dynamic> body) async =>
      _dataMap(await _send('POST', '/api/ai/conversations', data: body));

  /// Conversation with `messages` (up to 500).
  Future<Map<String, dynamic>> getAiConversation(String id) async => _dataMap(await _send('GET', '/api/ai/conversations/$id'));

  Future<Map<String, dynamic>> updateAiConversation(String id, Map<String, dynamic> body) async =>
      _dataMap(await _send('PATCH', '/api/ai/conversations/$id', data: body));

  Future<void> deleteAiConversation(String id) async => _send('DELETE', '/api/ai/conversations/$id');

  Future<Map<String, dynamic>> appendAiMessage(String conversationId, Map<String, dynamic> message) async =>
      _dataMap(await _send('POST', '/api/ai/conversations/$conversationId/messages', data: {'message': message}));

  /// Replaces every message of the chat (edit and resend).
  Future<void> replaceAiMessages(String conversationId, List<Map<String, dynamic>> messages) async =>
      _send('POST', '/api/ai/conversations/$conversationId/messages', data: {'messages': messages, 'replace': true});

  /// Drops the last assistant reply; the client then streams again.
  Future<Map<String, dynamic>> regenerateAi(String conversationId) async =>
      _dataMap(await _send('POST', '/api/ai/conversations/$conversationId/regenerate'));

  /// [accessMode]: `business` (members, signed in) or `public` (anyone with the link).
  Future<Map<String, dynamic>> createAiShare(String conversationId, {String accessMode = 'business'}) async =>
      _dataMap(await _send('POST', '/api/ai/conversations/$conversationId/shares', data: {'access_mode': accessMode}));

  /// Shared chat snapshot `{share: {title, owner_display, ...}, snapshot: {messages}}` (signed in).
  Future<Map<String, dynamic>> getAiSharedChat(String token) async => _dataMap(await _send('GET', '/api/ai/shared/${Uri.encodeComponent(token)}'));

  Future<List<Map<String, dynamic>>> getAiProjects() async {
    final env = await _send('GET', '/api/ai/projects');
    final d = env['data'];
    return extractMapList(d is Map ? d['items'] : d);
  }

  /// Chat folder: `{name, color?, icon?, instructions?}`.
  Future<Map<String, dynamic>> createAiProject(Map<String, dynamic> body) async => _dataMap(await _send('POST', '/api/ai/projects', data: body));

  Future<Map<String, dynamic>> updateAiProject(String id, Map<String, dynamic> body) async =>
      _dataMap(await _send('PATCH', '/api/ai/projects/$id', data: body));

  /// Its chats stay, outside any folder.
  Future<void> deleteAiProject(String id) async => _send('DELETE', '/api/ai/projects/$id');

  /// The signed-in user's saved prompts / slash commands `{id, command, title, prompt}`.
  Future<List<Map<String, dynamic>>> getAiMyPrompts() async {
    final env = await _send('GET', '/api/ai/my-prompts');
    final d = env['data'];
    return extractMapList(d is Map ? d['items'] : d);
  }

  Future<Map<String, dynamic>> createAiMyPrompt(Map<String, dynamic> body) async => _dataMap(await _send('POST', '/api/ai/my-prompts', data: body));

  Future<Map<String, dynamic>> updateAiMyPrompt(String id, Map<String, dynamic> body) async =>
      _dataMap(await _send('PATCH', '/api/ai/my-prompts/$id', data: body));

  Future<void> deleteAiMyPrompt(String id) async => _send('DELETE', '/api/ai/my-prompts/$id');

  /// 👍 / 👎 on an answer (rating 1 / -1, 0 clears).
  Future<void> postAiFeedback(String conversationId, String messageId, int rating, {String? note}) async =>
      _send('POST', '/api/ai/conversations/$conversationId/messages/$messageId/feedback', data: {'rating': rating, 'note': ?note});

  /// Reads [text] aloud: the mp3 bytes (server TTS of the business).
  Future<List<int>> aiSpeech(String text) async {
    final r = _dataMap(await _send('POST', '/api/ai/tts', data: {'text': text}));
    final url = '${r['downloadUrl'] ?? ''}';
    if (url.isEmpty) throw StateError('no audio');
    return _downloadBytes(url, receiveTimeout: const Duration(minutes: 2));
  }

  /// "ไอแซคช่วยกรอก": suggested values for a create form from free text.
  /// [module]: lead / contact / account / case / activity / quotation / workspace_item.
  Future<AiFillResult> extractAiFields(String module, String text, {String? contextModule, String? contextId, String? contextTitle}) async {
    final env = await _send('POST', '/api/ai/extract-fields', data: {
      'module': module,
      'text': text,
      if (contextModule != null && contextId != null) 'context': {'module': contextModule, 'id': int.tryParse(contextId) ?? contextId, 'title': ?contextTitle},
    });
    final d = env['data'];
    return AiFillResult.fromJson(d is Map ? Map<String, dynamic>.from(d) : const {});
  }

  /// Business quick prompts (admin-made + system), `{code, name_th, prompt_th, ...}`.
  Future<List<Map<String, dynamic>>> getAiQuickPrompts({String? module}) async {
    final env = await _send('GET', '/api/ai/quick-prompts', query: {'module': ?module});
    final d = env['data'];
    return extractMapList(d is Map ? d['items'] : d);
  }

  /// `{id, url, original_name, kind, extract_status?, extracted_text?, ...}`.
  Future<Map<String, dynamic>> uploadAiAttachment(MultipartFile file, {String? conversationId, ProgressCallback? onSendProgress, CancelToken? cancel}) async {
    final form = FormData()..files.add(MapEntry('file', file));
    if (conversationId != null) form.fields.add(MapEntry('conversation_id', conversationId));
    return _dataMap(await _send('POST', '/api/ai/attachments', data: form, onSendProgress: onSendProgress, cancel: cancel));
  }

  /// [conversationId]/[messageId]: the server remembers the outcome on that saved message.
  Future<Map<String, dynamic>> confirmAiTool(String proposalId, {String? boardId, String? conversationId, String? messageId}) async =>
      _dataMap(await _send('POST', '/api/ai/tools/confirm', data: {
        'proposalId': proposalId,
        'board_id': ?(boardId == null ? null : int.tryParse(boardId) ?? boardId),
        'conversation_id': ?(conversationId == null ? null : int.tryParse(conversationId) ?? conversationId),
        'message_id': ?(messageId == null ? null : int.tryParse(messageId) ?? messageId),
      }));

  Future<Map<String, dynamic>> cancelAiTool(String proposalId, {String? conversationId, String? messageId}) async =>
      _dataMap(await _send('POST', '/api/ai/tools/cancel', data: {
        'proposalId': proposalId,
        'conversation_id': ?(conversationId == null ? null : int.tryParse(conversationId) ?? conversationId),
        'message_id': ?(messageId == null ? null : int.tryParse(messageId) ?? messageId),
      }));

  Future<List<Map<String, dynamic>>> getAiSuggestedPrompts({String? module}) async {
    final env = await _send('GET', '/api/ai/suggested-prompts', query: {'module': ?module});
    final d = env['data'];
    return extractMapList(d is Map ? d['items'] : d);
  }

  /// Follow-up chips after a reply: `{items:[{label, prompt, kind}]}`.
  Future<List<Map<String, dynamic>>> postAiReplySuggestions({required String lastReply, required String lastUserMessage, String locale = 'th'}) async {
    final env = await _send('POST', '/api/ai/reply-suggestions', data: {'last_reply': lastReply, 'last_user_message': lastUserMessage, 'locale': locale});
    final d = env['data'];
    return extractMapList(d is Map ? d['items'] : d);
  }

  /// Plan, quota, used, remaining, modelDaily, alternatives.
  Future<Map<String, dynamic>> getAiUsage({String? provider, String? model}) async =>
      _dataMap(await _send('GET', '/api/ai/usage', query: {'provider': ?provider, 'model': ?model}));

  /// `{policies: {provider: {provider_enabled, enabled_models}}, catalogs: {provider: {configured, models}}}`.
  Future<Map<String, dynamic>> getAiModelPolicy() async => _dataMap(await _send('GET', '/api/ai/model-policy'));

  Future<Map<String, dynamic>> getAiModels({String? provider}) async =>
      _dataMap(await _send('GET', '/api/ai/models', query: {'provider': ?provider}));

  // ── ISAAC AI (web menu group "ISAAC AI")

  /// `{settings:{ai_chat,...}, keys}` — per-business AI feature flags.
  Future<Map<String, dynamic>> getAiSettings() async => _dataMap(await _send('GET', '/api/ai/settings'));

  /// `{config:{enabled, audience, menus{...}, minute_auto{...}}, source, connection}`.
  Future<Map<String, dynamic>> getIsaacPluginEffective() async =>
      _dataMap(await _send('GET', '/api/settings/isaac-plugin/effective'));

  /// ISAAC key-login: `{next_step:'EXCHANGE', launch_url, app_origin, ...}` or
  /// `{next_step:'PASSWORD_SETUP_EMAILED', email}`. `menu`: `bot` | `minute_auto`.
  Future<Map<String, dynamic>> isaacLaunch(String menu) async =>
      _dataMap(await _send('POST', '/api/integrations/isaac/launch', data: {'menu': menu}));

  Future<Map<String, dynamic>> activityRsvp(String id, String response) async {
    return _dataMap(await _send('POST', '/api/activity/$id/rsvp', data: {
      'response': response,
    }));
  }

  Future<Map<String, dynamic>> createJobInspection(String jobId, {String? templateKey}) async {
    return _dataMap(await _send('POST', '/api/field-service/jobs/$jobId/inspection', data: {
      if (templateKey != null) 'template_key': templateKey,
    }));
  }

  Future<List<Map<String, dynamic>>> getInspectionLines(String inspectionId) async {
    final env = await _send('GET', '/api/field-service/inspections/$inspectionId/lines');
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> putInspectionLines(
    String inspectionId,
    List<Map<String, dynamic>> lines,
  ) async {
    final env = await _send('PUT', '/api/field-service/inspections/$inspectionId/lines', data: {
      'lines': lines,
    });
    return extractMapList(env['data']);
  }

  /// One activity as a PDF (Thai font, Thai times) — same read access as the detail.
  Future<List<int>> getActivityPdf(String id, {String lang = 'th'}) =>
      _downloadBytes('/api/entity/activity/${Uri.encodeComponent(id)}/export?format=pdf&lang=$lang');

  Future<List<int>> getInspectionPdf(String inspectionId) =>
      _downloadBytes('/api/field-service/inspections/$inspectionId/pdf');

  Future<Map<String, dynamic>> postBoardTask(String boardId, {required String title, String? description, String? type}) async {
    return _dataMap(await _send('POST', '/api/boards/$boardId/tasks', data: {
      'title': title,
      'type': ?type,
      if (description != null) 'description': description,
    }));
  }

  Future<Map<String, dynamic>> postCallLogResult(
    String id, {
    String? outcome,
    String? notes,
    int? durationSec,
  }) async {
    return _dataMap(await _send('POST', '/api/call-log/$id/result', data: {
      if (outcome != null) 'outcome': outcome,
      if (notes != null) 'notes': notes,
      if (durationSec != null) 'duration_sec': durationSec,
    }));
  }

  /// One page of the call work list (`/api/call-log/work`).
  Future<({List<Map<String, dynamic>> items, int? total})> getCallLogWorkPage({
    String preset = 'thisweek',
    String status = 'all',
    String scope = 'mine',
    String? q,
    int page = 1,
    int limit = 25,
  }) async {
    final env = await _send('GET', '/api/call-log/work', query: {
      'preset': preset,
      'status': status,
      'scope': scope,
      'page': '$page',
      'limit': '$limit',
      'sort_by': status == 'done' ? 'called_at' : 'planned_at',
      'sort_order': status == 'done' ? 'desc' : 'asc',
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
    });
    final data = env['data'];
    final meta = data is Map && data['meta'] is Map ? data['meta'] as Map : const {};
    return (items: extractMapList(data), total: meta['total'] is num ? (meta['total'] as num).toInt() : null);
  }

  /// `/api/call-log/stats` — totals vs target for a period (`period_type` + `period_date`, or a preset).
  Future<Map<String, dynamic>> getCallLogStats(Map<String, String> query) async =>
      _dataMap(await _send('GET', '/api/call-log/stats', query: query));

  /// `/api/call-log/targets` → `{target, period_type, period_date}`.
  Future<Map<String, dynamic>> getCallLogTargets({required String periodType, required String periodDate, String scope = 'mine'}) async =>
      _dataMap(await _send('GET', '/api/call-log/targets', query: {'period_type': periodType, 'period_date': periodDate, 'scope': scope}));

  /// Sets my call target for a day / week / month.
  Future<Map<String, dynamic>> saveCallLogTarget({required String periodType, required String periodDate, required int targetCount, required int targetConnected, String? userId}) async =>
      _dataMap(await _send('POST', '/api/call-log/targets', data: {
        'period_type': periodType,
        'period_date': periodDate,
        'target_count': targetCount,
        'target_connected': targetConnected,
        'user_id': ?userId,
      }));

  /// `/api/call-log/reports?view=…` (overview, outcome, team, timing …).
  Future<Map<String, dynamic>> getCallLogReport(Map<String, String> query) async =>
      _dataMap(await _send('GET', '/api/call-log/reports', query: query));

  /// `/api/call-log/team-matrix` — each visible person's calls vs target.
  Future<Map<String, dynamic>> getCallLogTeamMatrix({required String periodType, required String periodDate}) async =>
      _dataMap(await _send('GET', '/api/call-log/team-matrix', query: {'period_type': periodType, 'period_date': periodDate}));

  /// A sales / service dashboard (`/api/sales-dashboard/*`, `/api/service-dashboard/*`).
  Future<Map<String, dynamic>> getDashboard(String path, Map<String, String> query) async =>
      _dataMap(await _send('GET', '/api/$path', query: query));

  /// Saved reports (`/api/analytics-reports`), sorted by name.
  Future<List<Map<String, dynamic>>> getAnalyticsReports() async =>
      extractMapList((await _send('GET', '/api/analytics-reports'))['data']);

  /// Ids of my favourite saved reports.
  Future<Set<String>> getAnalyticsReportFavorites() async {
    final d = _dataMap(await _send('GET', '/api/analytics-reports/favorites'));
    return {for (final id in (d['ids'] as List? ?? const [])) '$id'};
  }

  Future<void> setAnalyticsReportFavorite(String id, bool on) async {
    await _send(on ? 'POST' : 'DELETE', '/api/analytics-reports/$id/favorite');
  }

  /// Runs a saved report → `{list, meta, columns, report}`.
  Future<Map<String, dynamic>> runAnalyticsReport(String id, {int page = 1, int limit = 100, bool fresh = false}) async =>
      _dataMap(await _send('GET', '/api/analytics-reports/$id/run', query: {'page': '$page', 'limit': '$limit', if (fresh) 'skip_cache': '1'}));

  /// The report as a file (`xlsx`, `csv`, `pdf`).
  Future<List<int>> exportAnalyticsReport(String id, {String format = 'xlsx', String locale = 'th'}) =>
      _downloadBytes('/api/analytics-reports/$id/export?format=$format&locale=$locale', receiveTimeout: const Duration(minutes: 3));

  Future<Map<String, dynamic>> getCallLogWorkItem(String id) async {
    return _dataMap(await _send('GET', '/api/call-log/work/$id'));
  }

  Future<List<Map<String, dynamic>>> getQuotationLines(String id) async {
    final env = await _send('GET', '/api/quotation/$id/lines');
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> putQuotationLines(
    String id,
    List<Map<String, dynamic>> lines,
  ) async {
    final env = await _send('PUT', '/api/quotation/$id/lines', data: {'lines': lines});
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> convertQuotationToOrder(String id) async {
    return _dataMap(await _send('POST', '/api/quotation/$id/convert-to-order'));
  }

  Future<Map<String, dynamic>> convertQuotationToContract(String id) async {
    return _dataMap(await _send('POST', '/api/quotation/$id/convert-to-contract'));
  }

  Future<List<Map<String, dynamic>>> getDealLines(String id) async {
    final env = await _send('GET', '/api/entity/deal/$id/lines');
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> putDealLines(
    String id,
    List<Map<String, dynamic>> lines,
  ) async {
    final env = await _send('PUT', '/api/entity/deal/$id/lines', data: {'lines': lines});
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getDealContacts(String id) async {
    final env = await _send('GET', '/api/entity/deal/$id/contacts');
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> createDealQuotation(String id) async {
    return _dataMap(await _send('POST', '/api/entity/deal/$id/quotations'));
  }

  Future<Map<String, dynamic>> previewLeadConvert(String id) async {
    return _dataMap(await _send('GET', '/api/entity/lead/$id/convert/preview'));
  }

  Future<Map<String, dynamic>> convertLead(String id, [Map<String, dynamic>? body]) async {
    return _dataMap(await _send('POST', '/api/entity/lead/$id/convert', data: body ?? const {}));
  }

  Future<void> deleteEntity(String module, String id) async {
    await _send('DELETE', '/api/entity/$module/$id');
  }

  Future<List<int>> downloadJobPdf(String id) async {
    try {
      return await _downloadBytes('/api/field-service/jobs/$id/pdf');
    } catch (_) {
      return _downloadBytes('/api/field-service/jobs/$id/birt-pdf');
    }
  }

  /// Appointment for the job (an activity in the calendar). The server reads
  /// `date_start` / `date_end`; without them it uses the job's plan start / end.
  Future<Map<String, dynamic>> scheduleJob(String id, {String? when, String? end}) async {
    return _dataMap(await _send('POST', '/api/field-service/jobs/$id/schedule', data: {
      if (when != null) ...{'date_start': when, 'scheduled_at': when},
      if (end != null) 'date_end': end,
    }));
  }

  Future<List<Map<String, dynamic>>> getJobSkills(String id) async {
    final env = await _send('GET', '/api/field-service/jobs/$id/skills');
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> setJobSkills(String id, List<dynamic> skillIds) async {
    final env = await _send('PUT', '/api/field-service/jobs/$id/skills', data: {'skill_ids': skillIds});
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> matchJobUsers(String id) async {
    return _dataMap(await _send('GET', '/api/field-service/jobs/$id/match-users'));
  }

  Future<List<Map<String, dynamic>>> getJobParts(String id) async {
    final env = await _send('GET', '/api/field-service/jobs/$id/parts');
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> addJobPart(String id, Map<String, dynamic> body) async {
    return _dataMap(await _send('POST', '/api/field-service/jobs/$id/parts', data: body));
  }

  /// `{ok, stock_returned: {quantity, balance_after}?}` on new servers.
  Future<Map<String, dynamic>> deleteJobPart(String jobId, String partId) async {
    final env = await _send('DELETE', '/api/field-service/jobs/$jobId/parts/$partId');
    final d = env['data'];
    return d is Map ? Map<String, dynamic>.from(d) : const {};
  }

  /// Products to use as parts, with stock on hand when tracked (new servers;
  /// throws on older ones → free-text parts only).
  Future<List<Map<String, dynamic>>> searchPartCatalog(String q) async {
    final env = await _send('GET', '/api/field-service/parts/catalog', query: {'q': q});
    final d = env['data'];
    return extractMapList(d is Map ? d['list'] : d);
  }

  /// Recompute the asset's PM / calibration due dates.
  Future<Map<String, dynamic>> recomputeAssetCycles(String assetId) async =>
      _dataMap(await _send('POST', '/api/field-service/assets/$assetId/recompute-cycles'));

  Future<Map<String, dynamic>> generateJobsFromAsset(String assetId) async {
    return _dataMap(await _send('POST', '/api/field-service/assets/$assetId/generate-jobs'));
  }

  Future<Map<String, dynamic>> createJobFromCase(String caseId) async {
    return _dataMap(await _send('POST', '/api/field-service/cases/$caseId/create-job'));
  }

  Future<Map<String, dynamic>> createJobFromContract(String contractId) async {
    return _dataMap(await _send('POST', '/api/field-service/contracts/$contractId/create-job'));
  }

  Future<Map<String, dynamic>> getContractMandayLedger(String id) async {
    return _dataMap(await _send('GET', '/api/entity/service_contract/$id/manday/ledger'));
  }

  Future<Map<String, dynamic>> addContractManday(String id, Map<String, dynamic> body) async {
    return _dataMap(await _send('POST', '/api/entity/service_contract/$id/manday/add', data: body));
  }

  Future<Map<String, dynamic>> adjustContractManday(String id, Map<String, dynamic> body) async {
    return _dataMap(await _send('POST', '/api/entity/service_contract/$id/manday/adjust', data: body));
  }

  Future<Map<String, dynamic>> getCaseMandaySummary(String caseId) async {
    return _dataMap(await _send('GET', '/api/entity/case/$caseId/manday-summary'));
  }

  Future<List<Map<String, dynamic>>> getCaseMandayRequests(String caseId) async {
    final env = await _send('GET', '/api/entity/case/$caseId/manday-requests');
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> postCaseMandayRequest(String caseId, Map<String, dynamic> body) async {
    return _dataMap(await _send('POST', '/api/entity/case/$caseId/manday-requests', data: body));
  }

  /// Quotation PDF in a language (th / en) and colour (color / bw), like the
  /// web menu: BIRT template first, then the built-in PDF.
  Future<List<int>> getQuotationPdfVariant(String id, {String lang = 'th', String color = 'color', String? template}) async {
    final q = 'lang=$lang&color=$color${template == null || template.isEmpty ? '' : '&template=${Uri.encodeQueryComponent(template)}'}';
    try {
      return await _downloadBytes('/api/quotation/$id/birt-pdf?$q');
    } catch (_) {
      try {
        return await _downloadBytes('/api/quotation/$id/pdf?lang=$lang&color=$color');
      } catch (_) {
        return getQuotationPdf(id); // older servers: the default PDF
      }
    }
  }

  // --- Documents: the exact endpoints the web preview uses ---------------
  // BIRT = the business's report template; "standard" = built-in jsPDF.

  String _qs(Map<String, String?> q) {
    final parts = [for (final e in q.entries) if (e.value != null && e.value!.isNotEmpty) '${e.key}=${Uri.encodeQueryComponent(e.value!)}'];
    return parts.isEmpty ? '' : '?${parts.join('&')}';
  }

  Future<List<int>> getJobBirtPdf(String id) => _downloadBytes('/api/field-service/jobs/$id/birt-pdf');
  Future<List<int>> getJobStandardPdf(String id) => _downloadBytes('/api/field-service/jobs/$id/pdf');
  Future<List<int>> getInspectionBirtPdf(String id) => _downloadBytes('/api/field-service/inspections/$id/birt-pdf');
  Future<List<int>> getQuotationBirtPdf(String id, {String? lang, String? color, String? template}) =>
      _downloadBytes('/api/quotation/$id/birt-pdf${_qs({'template': template, 'lang': lang, 'color': color})}');
  Future<List<int>> getQuotationStandardPdf(String id, {String? lang, String? color}) =>
      _downloadBytes('/api/quotation/$id/pdf${_qs({'lang': lang, 'color': color})}');

  /// Quotation document templates (incl. inactive, like the web preview).
  Future<List<Map<String, dynamic>>> getQuotationTemplates() async {
    final env = await _send('GET', '/api/quotation/templates', query: {'all': '1'});
    final d = env['data'];
    return extractMapList(d is Map ? d['list'] : d);
  }

  Future<List<int>> getQuotationPdf(String id) async {
    try {
      return await _downloadBytes('/api/quotation/$id/pdf');
    } catch (_) {
      return _downloadBytes('/api/quotation/$id/birt-pdf');
    }
  }

  Future<void> markAllNotificationsRead() async {
    await _send('PATCH', '/api/notifications/read-all');
  }

  Future<void> unregisterDeviceToken(String token) async {
    await _send('DELETE', '/api/notifications/device-token', data: {'token': token});
  }

  Future<List<Map<String, dynamic>>> getChatMessages(
    String roomId, {
    int limit = 50,
    String? before,
  }) async {
    final env = await _send('GET', '/api/chat/rooms/$roomId/messages', query: {
      'limit': '$limit',
      if (before != null && before.isNotEmpty) 'before': before,
    });
    return extractMapList(env['data']);
  }

  /// Messages plus `read_receipts` ({messageId: [{user_id, read_at}]}).
  Future<({List<Map<String, dynamic>> items, Map<String, List<String>> readers})> getChatMessagesPage(
    String roomId, {
    int limit = 50,
    String? before,
  }) async {
    final env = await _send('GET', '/api/chat/rooms/$roomId/messages', query: {
      'limit': '$limit',
      if (before != null && before.isNotEmpty) 'before': before,
    });
    final data = env['data'];
    final readers = <String, List<String>>{};
    final rr = data is Map ? data['read_receipts'] : null;
    if (rr is Map) {
      rr.forEach((k, v) {
        if (v is List) {
          readers['$k'] = [for (final r in v) if (r is Map && r['user_id'] != null) '${r['user_id']}'];
        }
      });
    }
    return (items: extractMapList(data), readers: readers);
  }

  /// Full-text search across the rooms I belong to (`GET /api/chat/search`).
  /// Filters need a `chat_v3` server: [roomId], [fromUserId], [hasFile], [after]/[before].
  Future<List<Map<String, dynamic>>> searchChat(
    String q, {
    int limit = 30,
    CancelToken? cancel,
    String? roomId,
    String? fromUserId,
    bool hasFile = false,
    String? has,
    DateTime? after,
    DateTime? before,
  }) async {
    // has: image (photos + videos) | file (other attachments) | link | code.
    final kind = has ?? (hasFile ? 'file' : null);
    final env = await _send('GET', '/api/chat/search', query: {
      'q': q,
      'limit': '$limit',
      if (roomId != null) 'room_id': roomId,
      if (fromUserId != null) 'from_user_id': fromUserId,
      'has': ?kind,
      if (after != null) 'after': after.toUtc().toIso8601String(),
      if (before != null) 'before': before.toUtc().toIso8601String(),
    }, cancel: cancel);
    return extractMapList(env['data']);
  }

  /// Messages that @mention me, newest first (`chat_v3`):
  /// `[{type, at, room:{id,name,...}, message:{..., sender:{id,name,avatar}}}]`.
  Future<List<Map<String, dynamic>>> getChatMentions({int limit = 30, String? before}) async {
    final env = await _send('GET', '/api/chat/mentions', query: {'limit': '$limit', if (before != null) 'before': before});
    return extractMapList(env['data']);
  }

  /// Activity: mentions, replies in my threads, reactions on my messages (`chat_v3`).
  /// [includeDm]: also direct messages to me (`type: dm`, Camp Activity tab).
  /// Items carry `key` and `unread` on servers that support per-item read.
  Future<List<Map<String, dynamic>>> getChatActivity({int limit = 40, String? before, bool includeDm = false}) async {
    final env = await _send('GET', '/api/chat/activity', query: {'limit': '$limit', if (before != null) 'before': before, if (includeDm) 'include': 'dm'});
    return extractMapList(env['data']);
  }

  /// Mark activity items read one by one (keys from [getChatActivity]).
  Future<void> markChatActivityRead(List<String> keys) async {
    await _send('POST', '/api/chat/activity/read', data: {'keys': keys});
  }

  /// Everything in the activity feed is seen.
  Future<void> markChatActivitySeen() async {
    await _send('POST', '/api/chat/activity/seen');
  }

  /// Camp badges: `{threads_unread, activity_unread, activity_last_seen_at}`.
  Future<Map<String, dynamic>> getChatBadges() async => _dataMap(await _send('GET', '/api/chat/badges'));

  /// Threads I took part in: `[{room_id, thread_root_id, last_activity_at, root_message}]`.
  Future<List<Map<String, dynamic>>> getMyChatThreads({int limit = 30}) async {
    final env = await _send('GET', '/api/chat/my-threads', query: {'limit': '$limit'});
    return extractMapList(env['data']);
  }

  /// Saved-for-later messages: `[{message_id, saved_at, completed_at?, message}]`.
  /// [state] is `open` (default), `completed` or `all`.
  Future<List<Map<String, dynamic>>> getSavedChatMessages({int limit = 50, String? state}) async {
    final env = await _send('GET', '/api/chat/saved', query: {'limit': '$limit', 'state': ?state});
    final data = env['data'];
    return extractMapList(data is Map && data['list'] != null ? data['list'] : data);
  }

  /// Later › mark done / not done (`PATCH /api/chat/saved/:id`).
  Future<void> setSavedChatCompleted(String messageId, bool completed) async {
    await _send('PATCH', '/api/chat/saved/$messageId', data: {'completed': completed});
  }

  /// My recently sent messages (Drafts & sent › Sent): `[{id, room_id, thread_root_id, body, created_at, attachments}]`.
  Future<List<Map<String, dynamic>>> getSentChatMessages({int limit = 50, String? before}) async {
    final env = await _send('GET', '/api/chat/sent', query: {'limit': '$limit', 'before': ?before});
    final data = env['data'];
    return extractMapList(data is Map && data['list'] != null ? data['list'] : data);
  }

  /// Remove the link preview under my message (`unfurl_hidden`).
  Future<void> hideChatUnfurl(String roomId, String messageId) async {
    await _send('POST', '/api/chat/rooms/$roomId/messages/$messageId/unfurl-hide');
  }

  Future<void> unsaveChatMessage(String messageId) async {
    await _send('DELETE', '/api/chat/saved/$messageId');
  }

  // ---- chat_v4: scheduled send, reminders, synced drafts, file token ----

  /// Schedule a message: `{id, room_id, body, send_at, status}`.
  Future<Map<String, dynamic>> scheduleChatMessage(
    String roomId,
    String body,
    DateTime sendAt, {
    List<int>? mentionIds,
    String? replyToId,
    String? threadRootId,
    List<Map<String, dynamic>>? attachments,
    String sourceUi = 'community-chat',
  }) async =>
      _dataMap(await _send('POST', '/api/chat/rooms/$roomId/scheduled', data: {
        'body': body,
        'send_at': sendAt.toUtc().toIso8601String(),
        if (mentionIds != null && mentionIds.isNotEmpty) 'mention_user_ids': mentionIds,
        'reply_to_id': ?replyToId,
        'thread_root_id': ?threadRootId,
        if (attachments != null && attachments.isNotEmpty) 'attachments': attachments,
        'source_ui': sourceUi,
      }));

  /// My pending (and failed) scheduled messages, soonest first.
  Future<List<Map<String, dynamic>>> getScheduledChatMessages({String? roomId}) async {
    final env = await _send('GET', '/api/chat/scheduled', query: {'room_id': ?roomId});
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> updateScheduledChatMessage(String id, {String? body, DateTime? sendAt}) async =>
      _dataMap(await _send('PATCH', '/api/chat/scheduled/$id', data: {
        'body': ?body,
        if (sendAt != null) 'send_at': sendAt.toUtc().toIso8601String(),
      }));

  Future<Map<String, dynamic>> sendScheduledChatNow(String id) async => _dataMap(await _send('POST', '/api/chat/scheduled/$id/send-now'));

  Future<void> cancelScheduledChatMessage(String id) async {
    await _send('DELETE', '/api/chat/scheduled/$id');
  }

  /// "Remind me later" on a message (one per message; a new time replaces it).
  Future<Map<String, dynamic>> remindChatMessage(String roomId, String messageId, DateTime at, {String? note}) async =>
      _dataMap(await _send('POST', '/api/chat/rooms/$roomId/messages/$messageId/remind', data: {
        'remind_at': at.toUtc().toIso8601String(),
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      }));

  /// "/remind 30m …" without a message: a note to myself in this room.
  Future<Map<String, dynamic>> remindChatNote(String roomId, DateTime at, String note) async =>
      _dataMap(await _send('POST', '/api/chat/rooms/$roomId/remind', data: {'remind_at': at.toUtc().toIso8601String(), 'note': note}));

  /// Add several people at once (`/invite @a @b`); returns how many were added.
  /// Everyone in the business for Camp "ทีม": `[{id, first_name, last_name, email1, title, department, imagename}]`.
  Future<List<Map<String, dynamic>>> getChatTeam() async {
    final env = await _send('GET', '/api/chat/team');
    final data = env['data'];
    return extractMapList(data is Map ? (data['list'] ?? data) : data);
  }

  Future<int> bulkAddChatMembers(String roomId, List<String> userIds) async {
    final d = _dataMap(await _send('POST', '/api/chat/rooms/$roomId/members/bulk', data: {'user_ids': userIds.map(int.tryParse).whereType<int>().toList()}));
    return int.tryParse('${d['added'] ?? 0}') ?? 0;
  }

  Future<List<Map<String, dynamic>>> getChatReminders() async => extractMapList((await _send('GET', '/api/chat/reminders'))['data']);

  Future<void> cancelChatReminder(String id) async {
    await _send('DELETE', '/api/chat/reminders/$id');
  }

  /// Drafts saved on the server (synced across devices).
  Future<List<Map<String, dynamic>>> getChatDrafts() async => extractMapList((await _send('GET', '/api/chat/drafts'))['data']);

  /// Saves (or, with an empty body, clears) this room's draft.
  Future<void> putChatDraft(String roomId, String body, {String? threadRootId}) async {
    await _send('PUT', '/api/chat/rooms/$roomId/draft', data: {'body': body, 'thread_root_id': ?threadRootId});
  }

  Future<void> deleteChatDraft(String roomId, {String? threadRootId}) async {
    await _send('DELETE', '/api/chat/rooms/$roomId/draft', query: {'thread_root_id': ?threadRootId});
  }

  String? _chatFileToken;
  DateTime? _chatFileTokenExp;
  Future<void>? _chatFileTokenLoad;

  /// Short-lived token for chat file URLs (images cannot send the Bearer header).
  /// Cached; refreshed an hour before it expires. Never throws.
  Future<void> ensureChatFileToken({DateTime? now}) {
    final t = now ?? DateTime.now();
    final exp = _chatFileTokenExp;
    if (_chatFileToken != null && exp != null && exp.difference(t) > const Duration(hours: 1)) return Future.value();
    return _chatFileTokenLoad ??= () async {
      try {
        final d = _dataMap(await _send('GET', '/api/chat/file-token'));
        final tok = d['token']?.toString();
        if (tok != null && tok.isNotEmpty) {
          _chatFileToken = tok;
          _chatFileTokenExp = DateTime.tryParse('${d['expires_at']}') ?? t.add(const Duration(hours: 12));
        }
      } catch (_) {
      } finally {
        _chatFileTokenLoad = null;
      }
    }();
  }

  @visibleForTesting
  void debugSetChatFileToken(String? token, [DateTime? exp]) {
    _chatFileToken = token;
    _chatFileTokenExp = exp ?? (token == null ? null : DateTime.now().add(const Duration(hours: 12)));
  }

  /// Unread team-chat count from `/api/menu-counts` (same for Camp).
  Future<int> getChatUnreadCount() async {
    final d = _dataMap(await _send('GET', '/api/menu-counts'));
    final c = d['counts'] is Map ? d['counts'] as Map : d;
    final v = c['community-chat'] ?? c['camp'];
    return v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
  }

  /// Public channels of this business I have not joined (`chat_v3`).
  Future<List<Map<String, dynamic>>> browseChatChannels({String? q}) async {
    final env = await _send('GET', '/api/chat/channels/browse', query: {if (q != null && q.isNotEmpty) 'q': q});
    return extractMapList(env['data']);
  }

  /// Superadmin: channels of this business I have not joined (read / manage without joining).
  Future<List<Map<String, dynamic>>> getOverseeChatRooms() async {
    final env = await _send('GET', '/api/chat/rooms/oversee');
    final d = env['data'];
    return extractMapList(d is Map ? d['list'] : d);
  }

  Future<void> joinChatChannel(String roomId) async {
    await _send('POST', '/api/chat/rooms/$roomId/join');
  }

  /// Leave a channel / group (`chat_v3`; not the general room or a DM).
  Future<void> leaveChatRoom(String roomId) async {
    await _send('POST', '/api/chat/rooms/$roomId/leave');
  }

  /// Admin removes a member (`chat_v3`).
  Future<void> removeChatRoomMember(String roomId, String userId) async {
    await _send('DELETE', '/api/chat/rooms/$roomId/members/$userId');
  }

  Future<void> setChatMemberRole(String roomId, String userId, {required bool admin}) async {
    await _send('PATCH', '/api/chat/rooms/$roomId/members/$userId', data: {'role': admin ? 'admin' : 'member'});
  }

  /// Edit a room (admin): name, description, emoji, colour, # prefix.
  Future<Map<String, dynamic>> updateChatRoom(String roomId, Map<String, dynamic> patch) async {
    return _dataMap(await _send('PUT', '/api/chat/rooms/$roomId', data: patch));
  }

  /// One room with `can_manage` (room admin or business admin).
  Future<Map<String, dynamic>> getChatRoomDetail(String roomId) async => _dataMap(await _send('GET', '/api/chat/rooms/$roomId'));

  /// Archive / unarchive a channel (room admin).
  Future<Map<String, dynamic>> setChatRoomArchived(String roomId, bool archived) async =>
      _dataMap(await _send('POST', '/api/chat/rooms/$roomId/${archived ? 'archive' : 'unarchive'}'));

  Future<void> deleteChatRoom(String roomId) async {
    await _send('DELETE', '/api/chat/rooms/$roomId');
  }

  /// Copy a channel: `copy` = {members, settings, bookmarks, canvas}. Returns the new room.
  Future<Map<String, dynamic>> duplicateChatRoom(String roomId, {required String name, String? visibility, Map<String, bool> copy = const {}}) async =>
      _dataMap(await _send('POST', '/api/chat/rooms/$roomId/duplicate', data: {'name': name, 'visibility': ?visibility, 'copy': copy}));

  /// Current invite link (null when none / turned off).
  Future<Map<String, dynamic>?> getChatInviteLink(String roomId) async {
    final l = _dataMap(await _send('GET', '/api/chat/rooms/$roomId/invite-link'))['link'];
    return l is Map ? Map<String, dynamic>.from(l) : null;
  }

  /// New invite link — the old one stops working.
  Future<Map<String, dynamic>?> createChatInviteLink(String roomId, {int? expiresInDays, int? maxUses}) async {
    final l = _dataMap(await _send('POST', '/api/chat/rooms/$roomId/invite-link', data: {'expires_in_days': ?expiresInDays, 'max_uses': ?maxUses}))['link'];
    return l is Map ? Map<String, dynamic>.from(l) : null;
  }

  Future<void> revokeChatInviteLink(String roomId) async {
    await _send('DELETE', '/api/chat/rooms/$roomId/invite-link');
  }

  /// Bind (or unbind with null) a Workspace board → the updated room.
  Future<Map<String, dynamic>> setChatRoomBoard(String roomId, String? boardId) async {
    final d = _dataMap(await _send('PUT', '/api/chat/rooms/$roomId/board-link', data: {'board_id': boardId == null ? null : int.tryParse(boardId)}));
    return d['room'] is Map ? Map<String, dynamic>.from(d['room'] as Map) : d;
  }

  /// Incoming webhooks of a room (admins): list + the URL prefix.
  Future<List<Map<String, dynamic>>> getChatRoomWebhooks(String roomId) async => extractMapList(_dataMap(await _send('GET', '/api/chat/rooms/$roomId/webhooks'))['list']);

  Future<Map<String, dynamic>> setChatWebhookEnabled(String roomId, String hookId, bool enabled) async =>
      _dataMap(await _send('PATCH', '/api/chat/rooms/$roomId/webhooks/$hookId', data: {'enabled': enabled}));

  /// Bind a channel to a customer (`account` / `contact` / `lead`); null unbinds. Room admins.
  Future<Map<String, dynamic>> setChatRoomCrmLink(String roomId, String? module, String? id) async =>
      _dataMap(await _send('PUT', '/api/chat/rooms/$roomId/crm-link', data: {'module': module, 'id': id == null ? null : (int.tryParse(id) ?? id)}));

  /// Cases opened from a room: `{list, hidden_count, related}`.
  Future<Map<String, dynamic>> getChatRoomCases(String roomId) async => _dataMap(await _send('GET', '/api/chat/rooms/$roomId/cases'));

  /// Remember a case opened from the room (+ the messages, and copy their files into the case).
  Future<Map<String, dynamic>> linkChatRoomCase(String roomId, String caseId, {List<String> messageIds = const [], String? title, List<String> mediaKeys = const []}) async =>
      _dataMap(await _send('POST', '/api/chat/rooms/$roomId/cases', data: {
        'case_id': int.tryParse(caseId) ?? caseId,
        'message_ids': [for (final m in messageIds) int.tryParse(m) ?? m],
        'title': ?title,
        if (mediaKeys.isNotEmpty) 'media_keys': mediaKeys,
      }));

  /// Camp channel: create with type / visibility / emoji / colour.
  Future<Map<String, dynamic>> createChatChannel({
    required String name,
    List<String> memberIds = const [],
    String? description,
    bool isPublic = true,
    String? iconEmoji,
    String? color,
  }) async {
    return _dataMap(await _send('POST', '/api/chat/rooms', data: {
      'name': name,
      if (description != null && description.isNotEmpty) 'description': description,
      'member_ids': memberIds.map(int.tryParse).whereType<int>().toList(),
      'room_type': 'channel',
      'visibility': isPublic ? 'public' : 'private',
      'use_hash_prefix': true,
      if (iconEmoji != null && iconEmoji.isNotEmpty) 'icon_emoji': iconEmoji,
      if (color != null && color.isNotEmpty) 'room_color': color,
    }));
  }

  /// Camp invite link preview: `{room:{id,name,icon…,member_count}, active, reason, already_member}`.
  Future<Map<String, dynamic>> campInvitePreview(String token) async {
    return _dataMap(await _send('GET', '/api/chat/join-by-link/${Uri.encodeComponent(token)}'));
  }

  /// Join a Camp room with an invite link → `{room_id, joined}` (same business only).
  Future<Map<String, dynamic>> campJoinByLink(String token) async {
    return _dataMap(await _send('POST', '/api/chat/join-by-link/${Uri.encodeComponent(token)}'));
  }

  /// Room canvas (markdown notes): `{title, body}`.
  Future<Map<String, dynamic>> getChatCanvas(String roomId) async => _dataMap(await _send('GET', '/api/chat/rooms/$roomId/canvas'));

  Future<Map<String, dynamic>> saveChatCanvas(String roomId, {required String title, required String body}) async =>
      _dataMap(await _send('PUT', '/api/chat/rooms/$roomId/canvas', data: {'title': title, 'body': body}));

  /// Canvas pages of a room (many per room): `[{id, title, icon, pinned, role, updated_at, excerpt}]`.
  Future<List<Map<String, dynamic>>> listRoomCanvases(String roomId, {bool archived = false}) async {
    final env = await _send('GET', '/api/chat/rooms/$roomId/canvases', query: {if (archived) 'archived': '1'});
    final data = env['data'];
    return extractMapList(data is Map ? (data['list'] ?? data) : data);
  }

  /// One canvas: `{id, title, icon, html, version, role, share, …}` (403 CAMP_CANVAS_FORBIDDEN / READ_ONLY).
  Future<Map<String, dynamic>> getCanvas(String canvasId) async =>
      asStringKeyedMap(_dataMap(await _send('GET', '/api/chat/canvases/$canvasId'))['canvas']) ?? <String, dynamic>{};

  Future<Map<String, dynamic>> createRoomCanvas(String roomId, {String? title, String template = 'blank'}) async =>
      asStringKeyedMap(
        _dataMap(await _send('POST', '/api/chat/rooms/$roomId/canvases', data: {if (title != null && title.isNotEmpty) 'title': title, 'template': template}))['canvas'],
      ) ??
      <String, dynamic>{};

  /// Save; 409 CAMP_CANVAS_CONFLICT (details.latest) when someone else saved after [baseVersion].
  Future<Map<String, dynamic>> saveCanvas(String canvasId, {String? title, String? html, int? baseVersion, bool force = false}) async =>
      asStringKeyedMap(
        _dataMap(
          await _send(
            'PATCH',
            '/api/chat/canvases/$canvasId',
            data: {'title': ?title, 'html': ?html, 'base_version': ?baseVersion, if (force) 'force': true},
          ),
        )['canvas'],
      ) ??
      <String, dynamic>{};

  /// Ask the owner for edit access → `{sent, already?}`.
  Future<Map<String, dynamic>> requestCanvasEdit(String canvasId) async => _dataMap(await _send('POST', '/api/chat/canvases/$canvasId/request-edit'));

  /// Every canvas I can open (all rooms + my own + shared), newest first: `[{id, title, icon, room_id, room_name, pinned, role, updated_at, excerpt}]`.
  Future<List<Map<String, dynamic>>> listMyCanvases({String? q, bool archived = false}) async {
    final env = await _send('GET', '/api/chat/canvases', query: {if (q != null && q.trim().isNotEmpty) 'q': q.trim(), if (archived) 'archived': '1'});
    final data = env['data'];
    return extractMapList(data is Map ? (data['list'] ?? data) : data);
  }

  /// A canvas outside any room (only me + who I share it with).
  Future<Map<String, dynamic>> createCanvas({String? title, String template = 'blank'}) async =>
      asStringKeyedMap(
        _dataMap(await _send('POST', '/api/chat/canvases', data: {if (title != null && title.isNotEmpty) 'title': title, 'template': template}))['canvas'],
      ) ??
      <String, dynamic>{};

  /// Pin / unpin a canvas in its room.
  Future<Map<String, dynamic>> pinCanvas(String canvasId, bool pinned) async =>
      asStringKeyedMap(_dataMap(await _send('POST', '/api/chat/canvases/$canvasId/pin', data: {'pinned': pinned}))['canvas']) ?? <String, dynamic>{};

  /// Archive / bring back a canvas.
  Future<Map<String, dynamic>> setCanvasArchived(String canvasId, bool archived) async =>
      asStringKeyedMap(_dataMap(await _send('POST', '/api/chat/canvases/$canvasId/${archived ? 'archive' : 'unarchive'}'))['canvas']) ?? <String, dynamic>{};

  /// Copy a canvas (same room unless [roomId]).
  Future<Map<String, dynamic>> duplicateCanvas(String canvasId, {String? roomId}) async =>
      asStringKeyedMap(_dataMap(await _send('POST', '/api/chat/canvases/$canvasId/duplicate', data: {'room_id': ?roomId}))['canvas']) ?? <String, dynamic>{};

  /// Sharing: `{mode: room|restricted|business, default_role, users:[{user_id, role}], roles:[…], link_enabled, rotate_link}`.
  Future<Map<String, dynamic>> shareCanvas(String canvasId, Map<String, dynamic> share) async =>
      asStringKeyedMap(_dataMap(await _send('PUT', '/api/chat/canvases/$canvasId/share', data: share))['canvas']) ?? <String, dynamic>{};

  /// Saved versions: `[{id, at, by, by_name, title, version, reason}]`.
  Future<List<Map<String, dynamic>>> listCanvasVersions(String canvasId) async {
    final env = await _send('GET', '/api/chat/canvases/$canvasId/versions');
    final data = env['data'];
    return extractMapList(data is Map ? (data['list'] ?? data) : data);
  }

  /// One saved version with its `html`.
  Future<Map<String, dynamic>> getCanvasVersion(String canvasId, String versionId) async =>
      asStringKeyedMap(_dataMap(await _send('GET', '/api/chat/canvases/$canvasId/versions/$versionId'))['version']) ?? <String, dynamic>{};

  /// Put a saved version back (the current one is kept as a version too).
  Future<Map<String, dynamic>> restoreCanvasVersion(String canvasId, String versionId) async =>
      asStringKeyedMap(_dataMap(await _send('POST', '/api/chat/canvases/$canvasId/versions/$versionId/restore'))['canvas']) ?? <String, dynamic>{};

  /// Room bookmarks: `[{id, title, url}]`.
  Future<List<Map<String, dynamic>>> getChatBookmarks(String roomId) async {
    final env = await _send('GET', '/api/chat/rooms/$roomId/bookmarks');
    final data = env['data'];
    return extractMapList(data is Map ? (data['list'] ?? data) : data);
  }

  Future<Map<String, dynamic>> addChatBookmark(String roomId, {required String title, required String url}) async =>
      _dataMap(await _send('POST', '/api/chat/rooms/$roomId/bookmarks', data: {'title': title, 'url': url}));

  Future<void> removeChatBookmark(String roomId, String bookmarkId) async {
    await _send('DELETE', '/api/chat/rooms/$roomId/bookmarks/$bookmarkId');
  }

  /// Everyone's status: `{userId: {status, status_type, status_message}}`.
  Future<Map<String, Map<String, dynamic>>> getPresence() async {
    final env = await _send('GET', '/api/presence');
    final data = env['data'];
    final raw = data is Map ? (data['presence'] ?? data) : null;
    final out = <String, Map<String, dynamic>>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        if (v is Map) out['$k'] = Map<String, dynamic>.from(v);
      });
    }
    return out;
  }

  /// My status: `status` online/away, `statusType` busy/sick/leave/vacation, free text.
  /// [extra] may hold `status_emoji`, `status_expires_at`, `dnd_until` (ISO or null to clear);
  /// keys left out keep their saved value.
  /// Returns the saved presence (with `auto`, `manual`, `last_active_at` on newer servers).
  Future<Map<String, dynamic>> setPresence({required String status, String? statusType, String? message, Map<String, Object?> extra = const {}}) async {
    final env = await _send('PUT', '/api/presence', data: {'status': status, 'status_type': statusType, 'status_message': message, ...extra});
    final d = env['data'];
    return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
  }

  /// "I'm using Camp": the server keeps me online while I use it and shows
  /// me away 2 h after the last call (hand-set / leave statuses are kept).
  Future<Map<String, dynamic>> presenceHeartbeat() async {
    final env = await _send('POST', '/api/presence/heartbeat', data: const <String, Object?>{});
    final d = env['data'];
    return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
  }

  /// Creates a group room with [memberIds] (the creator is added by the server).
  Future<Map<String, dynamic>> createChatRoom({required String name, required List<String> memberIds, String? description}) async {
    return _dataMap(await _send('POST', '/api/chat/rooms', data: {
      'name': name,
      if (description != null && description.isNotEmpty) 'description': description,
      'member_ids': memberIds.map(int.tryParse).whereType<int>().toList(),
      'room_type': 'channel',
      'visibility': 'private',
    }));
  }

  Future<Map<String, dynamic>> postChatMessage(
    String roomId,
    String body, {
    List<Map<String, dynamic>>? attachments,
    String? replyToId,
    String? threadRootId,
    List<int>? mentionIds,
    String sourceUi = 'community-chat',
    bool alsoToChannel = false,
    String? clientMsgId,
  }) async {
    return _dataMap(await _send(
      'POST',
      '/api/chat/rooms/$roomId/messages',
      data: {
        'body': body,
        // Same id on a retry → the server returns the first copy instead of storing a second one.
        'client_msg_id': ?clientMsgId,
        if (attachments != null && attachments.isNotEmpty) 'attachments': attachments,
        if (replyToId != null) 'reply_to_id': int.tryParse(replyToId) ?? replyToId,
        if (threadRootId != null) 'thread_root_id': int.tryParse(threadRootId) ?? threadRootId,
        if (mentionIds != null && mentionIds.isNotEmpty) 'mention_user_ids': mentionIds,
        if (alsoToChannel) 'also_broadcast_to_channel': true,
        // Where notification links open on the web: /camp or /community-chat.
        'source_ui': sourceUi,
      },
    ));
  }

  /// A small chat file (code/text) as text, for the in-app preview.
  Future<String> getChatFileText(String filePath) async {
    final urls = chatFileUrls(filePath);
    Object? last;
    for (final u in urls) {
      try {
        final bytes = await _downloadBytes(u, receiveTimeout: const Duration(seconds: 20));
        return utf8.decode(bytes.length > 200000 ? bytes.sublist(0, 200000) : bytes, allowMalformed: true);
      } catch (e) {
        last = e;
      }
    }
    throw last ?? StateError('ไม่พบไฟล์');
  }

  /// Replies of a thread (root message included first).
  Future<List<Map<String, dynamic>>> getChatThread(String roomId, String rootId, {int limit = 100}) async {
    final env = await _send('GET', '/api/chat/rooms/$roomId/messages', query: {'thread_root': rootId, 'limit': '$limit'});
    return extractMapList(env['data']);
  }

  /// Forward a message to rooms (`{sent: [{room_id, message_id}], skipped}`), optional note.
  Future<Map<String, dynamic>> forwardChatMessage(String roomId, String messageId, List<String> roomIds, {String? comment}) async {
    return _dataMap(await _send('POST', '/api/chat/rooms/$roomId/messages/$messageId/forward', data: {
      'room_ids': roomIds.map((e) => int.tryParse(e) ?? e).toList(),
      if (comment != null && comment.trim().isNotEmpty) 'comment': comment.trim(),
    }));
  }

  /// Mute / unmute notifications of a room for me.
  Future<void> setChatRoomMuted(String roomId, bool muted) async {
    await _send('PATCH', '/api/chat/rooms/$roomId/me', data: {'muted': muted});
  }

  /// My per-room settings: muted, notify level (`all` / `mentions` / `none`).
  /// [hidden]: close a direct message (Slack "ปิดการสนทนา"); a new message opens it again.
  Future<Map<String, dynamic>> setChatRoomPrefs(String roomId, {bool? muted, String? notifyLevel, bool? hidden}) async =>
      _dataMap(await _send('PATCH', '/api/chat/rooms/$roomId/me', data: {
        'muted': ?muted,
        'notify_level': ?notifyLevel,
        'hidden': ?hidden,
      }));

  /// Mark unread from [messageId] on → `{room_id, last_read_message_id, unread_count}`.
  Future<Map<String, dynamic>> markChatUnread(String roomId, String messageId) async =>
      _dataMap(await _send('POST', '/api/chat/rooms/$roomId/unread', data: {'message_id': int.tryParse(messageId) ?? messageId}));

  /// One window of messages: newest page, [before] / [after] a time, around [focusMessageId], or one thread.
  Future<ChatMessagePage> getChatMessageWindow(
    String roomId, {
    int limit = 50,
    String? before,
    String? after,
    String? threadRoot,
    String? focusMessageId,
  }) async {
    final env = await _send('GET', '/api/chat/rooms/$roomId/messages', query: {
      'limit': '$limit',
      if (before != null && before.isNotEmpty) 'before': before,
      if (after != null && after.isNotEmpty) 'after': after,
      if (threadRoot != null && threadRoot.isNotEmpty) 'thread_root': threadRoot,
      if (focusMessageId != null && focusMessageId.isNotEmpty) 'focus_message_id': focusMessageId,
    });
    return ChatMessagePage.fromData(env['data'], limit: limit);
  }

  /// One message (member only). The server answers `{message, room}`.
  Future<Map<String, dynamic>> getChatMessage(String roomId, String messageId) async {
    final data = _dataMap(await _send('GET', '/api/chat/rooms/$roomId/messages/$messageId'));
    return asStringKeyedMap(data['message']) ?? data;
  }

  /// Bytes of a chat attachment (for the in-app viewer).
  Future<List<int>> downloadChatFile(String url) => _downloadBytes(url);

  Future<void> setChatRoomStarred(String roomId, bool starred) async {
    await _send(starred ? 'POST' : 'DELETE', '/api/chat/stars/$roomId');
  }

  Future<void> saveChatMessage(String roomId, String messageId) async {
    await _send('POST', '/api/chat/rooms/$roomId/messages/$messageId/save');
  }

  Future<List<Map<String, dynamic>>> getChatRoomMembers(String roomId) async {
    final env = await _send('GET', '/api/chat/rooms/$roomId/members');
    final data = env['data'];
    return extractMapList(data is Map ? (data['list'] ?? data) : data);
  }

  Future<void> addChatRoomMember(String roomId, String userId) async {
    await _send('POST', '/api/chat/rooms/$roomId/members', data: {'user_id': int.tryParse(userId) ?? userId});
  }

  /// Files shared in a room, newest first.
  Future<List<Map<String, dynamic>>> getChatRoomFiles(String roomId) async {
    final env = await _send('GET', '/api/chat/rooms/$roomId/files');
    final data = env['data'];
    return extractMapList(data is Map ? (data['list'] ?? data) : data);
  }

  /// Decline a ringing call without a socket (phone call screen while the app was closed).
  Future<void> declineCall(String callId) async {
    await _send('POST', '/api/calls/${Uri.encodeComponent(callId)}/decline');
  }

  /// STUN / TURN for calls (`{ice_servers: [...], turn, max_participants}`).
  Future<Map<String, dynamic>> getIceServers() async => _dataMap(await _send('GET', '/api/calls/ice-servers'));

  /// Open Graph preview `{url, title, description, image, siteName}` (cached by the server).
  Future<Map<String, dynamic>> unfurlChatLink(String url) async {
    return _dataMap(await _send('GET', '/api/chat/unfurl', query: {'url': url}));
  }

  Future<Map<String, dynamic>> editChatMessage(String roomId, String messageId, String body) async {
    return _dataMap(await _send('PATCH', '/api/chat/rooms/$roomId/messages/$messageId', data: {'body': body}));
  }

  Future<void> deleteChatMessage(String roomId, String messageId) async {
    await _send('DELETE', '/api/chat/rooms/$roomId/messages/$messageId');
  }

  /// Pinned messages of a room: `[{message_id, pinned_by, pinned_at, message}]`.
  Future<List<Map<String, dynamic>>> getChatPins(String roomId) async {
    final env = await _send('GET', '/api/chat/rooms/$roomId/pins');
    final data = env['data'];
    return extractMapList(data is Map ? data['list'] : data);
  }

  Future<void> setChatPin(String roomId, String messageId, {required bool pinned}) async {
    await _send(pinned ? 'POST' : 'DELETE', '/api/chat/rooms/$roomId/pins/$messageId');
  }

  Future<void> reactChatMessage(String roomId, String messageId, String emoji, {bool remove = false}) async {
    await _send(
      remove ? 'DELETE' : 'POST',
      '/api/chat/rooms/$roomId/messages/$messageId/reactions',
      data: {'emoji': emoji},
      query: remove ? {'emoji': emoji} : null,
    );
  }

  /// Public URL of an uploaded chat file (`file_path` like `chat/abc.png`).
  String chatFileUrl(String? filePath) {
    final urls = chatFileUrls(filePath);
    return urls.isEmpty ? '' : urls.first;
  }

  /// Candidate URLs for a chat file: static `/uploads/...` first, then the
  /// web app's `/api/chat/upload/...` route (`buildChatFileUrl` in NEXTX).
  List<String> chatFileUrls(String? filePath) {
    final p = (filePath ?? '').trim().replaceFirst(RegExp(r'^/+'), '').replaceFirst(RegExp(r'^uploads/+', caseSensitive: false), '');
    if (p.isEmpty) return const [];
    if (p.startsWith('http://') || p.startsWith('https://')) return [p];
    final base = _dio.options.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final enc = p.split('/').map(Uri.encodeComponent).join('/');
    final tok = _chatFileToken;
    final exp = _chatFileTokenExp;
    // With a file token the checked route goes first: it works when the server
    // keeps chat files private (CHAT_FILE_AUTH_REQUIRED) and the static one 404s.
    if (tok != null && exp != null && exp.isAfter(DateTime.now()) && p.toLowerCase().startsWith('chat/')) {
      return ['$base/api/chat/upload/$enc?ft=${Uri.encodeQueryComponent(tok)}', '$base/uploads/$enc'];
    }
    return ['$base/uploads/$enc', '$base/api/chat/upload/$enc'];
  }

  Future<Map<String, dynamic>> uploadChatFile(String roomId, MultipartFile file, {ProgressCallback? onSendProgress, CancelToken? cancel}) async {
    final form = FormData.fromMap({'file': file});
    return _dataMap(await _send('POST', '/api/chat/rooms/$roomId/upload', data: form, onSendProgress: onSendProgress, cancel: cancel));
  }

  /// Big chat files (> 8 MB, up to the server's limit, 2 GB by default): resumable upload in chunks
  /// (`POST /chat/rooms/:id/uploads` → `PUT /chat/uploads/:id?offset=` → `/complete`). Asking again for
  /// the same file continues from the bytes the server already has, so a dropped connection only
  /// re-sends the current chunk. Returns the same map as [uploadChatFile].
  Future<Map<String, dynamic>> uploadChatFileChunked(
    String roomId,
    ChatPickedFile file, {
    void Function(int sent, int total)? onProgress,
    CancelToken? cancel,
  }) async {
    final total = file.size;
    final name = file.name;
    final init = _dataMap(await _send('POST', '/api/chat/rooms/$roomId/uploads', data: {
      'name': name,
      'size': total,
      'type': '',
      // stands in for the file date: the same file → the same session (resume, also after an app restart)
      'last_modified': await chatFileFingerprint(file),
    }));
    final id = '${init['upload_id'] ?? ''}';
    if (id.isEmpty) throw ApiException(0, 'upload');
    final chunk = (init['chunk_size'] is num ? (init['chunk_size'] as num).toInt() : 8 << 20).clamp(1 << 20, 16 << 20);
    var offset = init['offset'] is num ? (init['offset'] as num).toInt() : 0;
    onProgress?.call(offset, total);
    while (offset < total) {
      final end = offset + chunk > total ? total : offset + chunk;
      // one chunk at a time from disk: a 2 GB video never sits in memory
      final part = await file.readRange(offset, end);
      final base = offset;
      try {
        final r = _dataMap(await _send(
          'PUT',
          '/api/chat/uploads/$id',
          query: {'offset': offset},
          data: Stream<List<int>>.value(part),
          cancel: cancel,
          options: Options(contentType: 'application/octet-stream', headers: {Headers.contentLengthHeader: part.length}),
          onSendProgress: (sent, _) => onProgress?.call(base + sent, total),
        ));
        offset = r['offset'] is num ? (r['offset'] as num).toInt() : end;
      } on ApiEnvelopeException catch (e) {
        if (e.statusCode != 409) rethrow;
        // the server has a different number of bytes: continue from its count
        final st = _dataMap(await _send('GET', '/api/chat/uploads/$id'));
        offset = st['offset'] is num ? (st['offset'] as num).toInt() : 0;
      }
      onProgress?.call(offset, total);
    }
    return _dataMap(await _send('POST', '/api/chat/uploads/$id/complete', cancel: cancel));
  }

  Future<void> markChatRead(String roomId, String messageId) async {
    await _send('POST', '/api/chat/rooms/$roomId/read', data: {'message_id': messageId});
  }

  Future<Map<String, dynamic>> createChatDm(String userId) async {
    return _dataMap(await _send('POST', '/api/chat/rooms/dm', data: {'user_id': userId}));
  }

  Future<void> forgotPassword(String email) async {
    await _send('POST', '/api/auth/forgot', data: {'email': email, 'locale': 'th'});
  }

  /// Password change proven by an OTP (no current password): [otpToken] is the
  /// session the OTP check returned for this same user. Afterwards that extra
  /// session is signed out so it does not linger in the device list.
  Future<void> changePasswordWithOtpToken(String otpToken, String newPassword) async {
    try {
      await _send('PUT', '/api/me/password',
          data: {'new_password': newPassword}, options: Options(extra: {'nx_token': otpToken}));
    } finally {
      try {
        await _send('POST', '/api/auth/logout', options: Options(extra: {'nx_token': otpToken}));
      } catch (_) {}
    }
  }

  /// Closes the signed-in user's own account (App Store / Google Play rule).
  /// [otpToken] is the fresh session from an OTP check (NEXTX accepts tokens
  /// issued in the last 10 minutes only). Returns false when this server has
  /// no in-app deletion yet (older NEXTX) so the app can point to the web page.
  Future<bool> deleteMyAccount(String otpToken) async {
    try {
      await _send('POST', '/api/me/delete-account',
          data: {'confirm': 'DELETE'}, options: Options(extra: {'nx_token': otpToken}));
      return true;
    } on ApiException catch (e) {
      // Route missing (plain 404, not a NEXTX error envelope) → older server.
      if (e.statusCode == 404) return false;
      rethrow;
    }
  }

  /// `GET /api/onboarding` — the personal "เริ่มต้น" checklist (same steps
  /// and status as the web page): `{steps: [...], summary: {...}}`.
  Future<Map<String, dynamic>> getOnboarding() async {
    final env = await _send('GET', '/api/onboarding');
    return _dataMap(env);
  }

  /// `POST /api/onboarding/:key/complete`.
  Future<void> completeOnboardingStep(String key) async {
    await _send('POST', '/api/onboarding/${Uri.encodeComponent(key)}/complete');
  }

  /// `POST /api/onboarding/:key/skip` (optional steps only).
  Future<void> skipOnboardingStep(String key) async {
    await _send('POST', '/api/onboarding/${Uri.encodeComponent(key)}/skip');
  }

  Future<Map<String, dynamic>> getMyProfile() async {
    final data = _dataMap(await _send('GET', '/api/me/profile'));
    return asStringKeyedMap(data['profile']) ?? data;
  }

  Future<Map<String, dynamic>> updateMyProfile(Map<String, dynamic> changes) async {
    return _dataMap(await _send('PUT', '/api/me/profile', data: changes));
  }

  Future<Map<String, dynamic>> uploadAvatar(MultipartFile file) async {
    final form = FormData.fromMap({'file': file});
    return _dataMap(await _send('POST', '/api/me/avatar', data: form));
  }

  Future<void> setDefaultBusiness(String businessId) async {
    await _send('PUT', '/api/me/default-business', data: {
      'business_id': int.tryParse(businessId) ?? businessId,
    });
  }

  Object _bid(String id) => int.tryParse(id) ?? id;

  /// New business owned by me: `{id, business_name, business_code}`.
  Future<Map<String, dynamic>> createBusiness(String name) async =>
      _dataMap(await _send('POST', '/api/businesses', data: {'business_name': name.trim()}));

  /// Joins a business with the join code from its admin: `{joined, business_id}`.
  Future<Map<String, dynamic>> joinBusiness(String code) async =>
      _dataMap(await _send('POST', '/api/me/join-business', data: {'serial_key': code.trim()}));

  Future<void> leaveBusiness(String businessId) async {
    await _send('POST', '/api/me/leave-business', data: {'business_id': _bid(businessId)});
  }

  /// Deletes a business for good (owner only).
  Future<void> deleteBusiness(String businessId) async {
    await _send('DELETE', '/api/businesses/$businessId');
  }

  /// My status (`status` online/away, `status_type` busy/sick_leave/…, `status_message`), or null.
  Future<Map<String, dynamic>?> getMyPresence(String userId) async {
    final data = _dataMap(await _send('GET', '/api/presence'));
    final map = data['presence'];
    if (map is! Map) return null;
    final mine = map[userId] ?? map[int.tryParse(userId)];
    return mine is Map ? Map<String, dynamic>.from(mine) : null;
  }

  Future<void> setMyPresence({required String status, String? statusType, String? message}) async {
    await _send('PUT', '/api/presence', data: {'status': status, 'status_type': statusType, 'status_message': message});
  }

  /// Join codes of a business (admins): `/api/serial-keys?business_id=`.
  Future<List<Map<String, dynamic>>> getJoinCodes(String businessId) async {
    final data = _dataMap(await _send('GET', '/api/serial-keys', query: {'business_id': businessId}));
    return extractMapList(data['items']);
  }

  /// One business (`store_enabled`, `store_public_slug`, `store_public_token`, …).
  Future<Map<String, dynamic>> getBusinessDetail(String businessId) async =>
      _dataMap(await _send('GET', '/api/businesses/$businessId'));

  /// Who is signed in to the business now (admins): `{counts, sessions:[{user_id,user_name,client,…}]}`.
  Future<Map<String, dynamic>> getBusinessOnline(String businessId) async =>
      _dataMap(await _send('GET', '/api/businesses/$businessId/usage/online'));

  /// Files in the business root. `/api/files` returns `{folders, files, breadcrumb}`.
  Future<List<Map<String, dynamic>>> getFiles({int limit = 40, String? q}) async {
    final listing = await getFolderListing();
    return listing.files;
  }

  /// One folder level (root when [folderId] is null).
  Future<({List<Map<String, dynamic>> folders, List<Map<String, dynamic>> files, List<Map<String, dynamic>> breadcrumb})>
      getFolderListing({String? folderId}) async {
    final env = await _send('GET', '/api/files', query: {
      if (folderId != null && folderId.isNotEmpty) 'folder_id': folderId,
    });
    final data = env['data'];
    if (data is! Map) return (folders: <Map<String, dynamic>>[], files: extractMapList(data), breadcrumb: <Map<String, dynamic>>[]);
    return (
      folders: extractMapList(data['folders']),
      files: extractMapList(data['files']),
      breadcrumb: extractMapList(data['breadcrumb']),
    );
  }

  Future<Map<String, dynamic>> createFolder(String name, {String? parentId}) async {
    return _dataMap(await _send('POST', '/api/files/folders', data: {
      'name': name,
      if (parentId != null && parentId.isNotEmpty) 'parent_id': int.tryParse(parentId) ?? parentId,
    }));
  }

  Future<void> renameFolder(String id, String name) async {
    await _send('PUT', '/api/files/folders/$id', data: {'name': name});
  }

  Future<void> deleteFolder(String id) async {
    await _send('DELETE', '/api/files/folders/$id');
  }

  Future<void> renameFile(String id, String name) async {
    await _send('PUT', '/api/files/$id', data: {'name': name});
  }

  Future<void> deleteFile(String id) async {
    await _send('DELETE', '/api/files/$id');
  }

  Future<List<int>> downloadFile(String id) => _downloadBytes('/api/files/$id/download');

  Future<Map<String, dynamic>> uploadFiles(List<MultipartFile> files, {String? folderId, ProgressCallback? onSendProgress}) async {
    final form = FormData();
    if (folderId != null && folderId.isNotEmpty) form.fields.add(MapEntry('folder_id', folderId));
    for (final f in files) {
      form.files.add(MapEntry('files', f));
    }
    return _dataMap(await _send('POST', '/api/files/upload', data: form, onSendProgress: onSendProgress));
  }

  /// Bytes of an uploaded file (`/uploads/...` or an absolute URL) — preview / share / save.
  Future<List<int>> downloadFileBytes(String url) => _downloadBytes(url);

  final Map<String, Future<Map<String, dynamic>>> _linkPreviews = {};

  /// Open Graph card of a link (`GET /api/chat/unfurl?url=`, the web's unfurl; server-side
  /// SSRF-safe + cached). `{url, title, description, image, siteName}`; cached per URL for the
  /// session, failures are not cached.
  Future<Map<String, dynamic>> getLinkPreview(String url) {
    final hit = _linkPreviews[url];
    if (hit != null) return hit;
    final f = _send('GET', '/api/chat/unfurl', query: {'url': url}).then(_dataMap);
    _linkPreviews[url] = f;
    f.catchError((Object _) {
      _linkPreviews.remove(url);
      return const <String, dynamic>{};
    });
    return f;
  }

  Future<List<Map<String, dynamic>>> getMail({String box = 'inbox', int limit = 40}) async {
    final env = await _send('GET', '/api/mail', query: {
      'box': box,
      'limit': '$limit',
    });
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> getMailItem(String id, {MailAccount? account}) async {
    return _dataMap(await _send('GET', '/api/mail/$id', query: account?.query));
  }

  /// Gmail / Outlook accounts the user connected on the web (`GET /api/mail/connections`).
  Future<List<MailAccount>> getMailAccounts() async {
    final env = await _send('GET', '/api/mail/connections');
    return [
      for (final c in extractMapList(env['data']))
        if (MailAccount.fromMap(c) case final a?) a,
    ];
  }

  /// One page of a box. Internal mail when [account] is null.
  Future<({List<Map<String, dynamic>> items, String? nextCursor, bool syncing})> getMailPage({
    String box = 'inbox',
    MailAccount? account,
    String? cursor,
    int limit = 50,
  }) async {
    final env = await _send('GET', '/api/mail', query: {
      'box': box,
      'limit': '$limit',
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      ...?account?.query,
    });
    final data = env['data'];
    return (
      items: extractMapList(data),
      nextCursor: data is Map ? data['nextCursor']?.toString() : null,
      syncing: data is Map && data['syncing'] == true,
    );
  }

  Future<void> markMailUnread(String id, {MailAccount? account}) async {
    await _send('PUT', '/api/mail/$id/unread', query: account?.query);
  }

  /// Gmail / Outlook only (the server rejects star on internal mail).
  Future<void> setMailStarred(String id, bool starred, {required MailAccount account}) async {
    await _send('PUT', '/api/mail/$id/star', query: account.query, data: {'starred': starred});
  }

  Future<void> archiveMail(String id, {required MailAccount account, bool undo = false}) async {
    await _send('PUT', '/api/mail/$id/archive', query: account.query, data: {if (undo) 'undo': true});
  }

  Future<List<Map<String, dynamic>>> getMailAttachments(String id, {required MailAccount account}) async {
    final env = await _send('GET', '/api/mail/$id/attachments', query: account.query);
    return extractMapList(env['data']);
  }

  Future<List<int>> downloadMailAttachment(String id, String fileId, {required MailAccount account}) {
    final q = Uri(queryParameters: account.query).query;
    return _downloadBytes('/api/mail/$id/attachments/$fileId/download?$q');
  }

  /// Sends through a connected Gmail / Outlook account. [attachments] are
  /// File Manager ids (`{file_id}`), resolved by the server like the web.
  Future<Map<String, dynamic>> sendExternalMail({
    required MailAccount account,
    required List<String> to,
    List<String> cc = const [],
    List<String> bcc = const [],
    required String subject,
    required String bodyHtml,
    String? action,
    String? replyToId,
    String? threadId,
    List<Map<String, dynamic>> attachments = const [],
    bool isDraft = false,
  }) async {
    return _dataMap(await _send('POST', '/api/mail', data: {
      'source': account.provider,
      'connectionId': int.tryParse(account.id) ?? account.id,
      'to': to,
      'cc': cc,
      'bcc': bcc,
      'subject': subject,
      'body': bodyHtml.replaceAll(RegExp(r'<[^>]*>'), ''),
      'body_html': bodyHtml,
      if (action != null) 'action': action,
      if (replyToId != null) 'reply_to_id': replyToId,
      if (threadId != null) 'thread_id': threadId,
      if (attachments.isNotEmpty) 'attachments': attachments,
      'is_draft': isDraft,
    }));
  }
  /// Search internal mail (subject / body / sender) — `GET /api/mail/search?q=`.
  Future<List<Map<String, dynamic>>> searchMail(String q, {CancelToken? cancel}) async {
    final env = await _send('GET', '/api/mail/search', query: {'q': q}, cancel: cancel);
    return extractMapList(env['data']);
  }

  /// Internal NEXTX mail recipients (members of the current business).
  Future<List<Map<String, dynamic>>> getMailUsers() async {
    final env = await _send('GET', '/api/mail/users');
    return extractMapList(env['data']);
  }

  /// Sends (or saves as draft) an internal mail. Recipients are NEXTX user ids.
  Future<Map<String, dynamic>> sendMail({
    required List<String> toUserIds,
    List<String> ccUserIds = const [],
    required String subject,
    required String body,
    String? bodyHtml,
    bool isDraft = false,
  }) async {
    return _dataMap(await _send('POST', '/api/mail', data: {
      'to_user_ids': toUserIds.map(int.tryParse).whereType<int>().toList(),
      'cc_user_ids': ccUserIds.map(int.tryParse).whereType<int>().toList(),
      'subject': subject,
      'body': body,
      if (bodyHtml != null) 'body_html': bodyHtml,
      'is_draft': isDraft,
    }));
  }

  /// Updates a draft. The server sends it when [isDraft] is false, so pass
  /// `true` to keep it as a draft.
  Future<Map<String, dynamic>> updateMailDraft(
    String id, {
    required List<String> toUserIds,
    List<String> ccUserIds = const [],
    required String subject,
    required String body,
    String? bodyHtml,
    required bool isDraft,
  }) async {
    return _dataMap(await _send('PUT', '/api/mail/$id', data: {
      'to_user_ids': toUserIds.map(int.tryParse).whereType<int>().toList(),
      'cc_user_ids': ccUserIds.map(int.tryParse).whereType<int>().toList(),
      'subject': subject,
      'body': body,
      if (bodyHtml != null) 'body_html': bodyHtml,
      'is_draft': isDraft,
    }));
  }

  Future<void> markMailRead(String id, {MailAccount? account}) async {
    await _send('PUT', '/api/mail/$id/read', query: account?.query);
  }

  /// Moves to trash; with [permanent] removes a message that is already in trash.
  Future<void> deleteMail(String id, {bool permanent = false, MailAccount? account}) async {
    await _send('DELETE', '/api/mail/$id', query: {if (permanent) 'permanent': '1', ...?account?.query});
  }

  Future<void> restoreMail(String id, {MailAccount? account}) async {
    await _send('PUT', '/api/mail/$id/restore', query: account?.query);
  }


  /// Published release / feature announcements (`GET /api/whats-new`).
  Future<List<Map<String, dynamic>>> getWhatsNew() async {
    final env = await _send('GET', '/api/whats-new');
    return extractMapList(env['data']);
  }

  Future<int> getWhatsNewUnread() async {
    final m = _dataMap(await _send('GET', '/api/whats-new/unread-count'));
    return (m['count'] as num?)?.toInt() ?? 0;
  }

  Future<void> markWhatsNewViewed(List<int> ids) async {
    if (ids.isEmpty) return;
    await _send('POST', '/api/whats-new/views/batch', data: {'ids': ids});
  }

  /// "รับทราบ" — hides the item for this user.
  Future<void> ackWhatsNew(int id) async {
    await _send('POST', '/api/whats-new/$id/ack');
  }

  Future<Map<String, dynamic>> getEntityRelated(String module, String id) async {
    return _dataMap(await _send('GET', '/api/entity/$module/$id/related'));
  }

  /// Store orders for one queue (all, new_today, awaiting_payment, awaiting_label,
  /// awaiting_pickup, in_transit, delivered, cancelled). `meta.queue_counts` per queue.
  Future<({List<Map<String, dynamic>> items, Map<String, dynamic> meta})> getCommercialOrders({
    String queue = 'new_today',
    int page = 1,
    int limit = 25,
    String? q,
  }) async {
    final env = await _send('GET', '/api/commercial/orders', query: {
      'queue': queue,
      'page': '$page',
      'limit': '$limit',
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
    });
    final data = env['data'];
    final meta = data is Map && data['meta'] is Map ? Map<String, dynamic>.from(data['meta'] as Map) : <String, dynamic>{};
    return (items: extractMapList(data), meta: meta);
  }

  /// Receipt PDF for a store order.
  Future<List<int>> downloadOrderReceipt(String id) => _downloadBytes('/api/commercial/orders/$id/receipt');

  /// Shipping label PDF (needs a booked delivery job).
  Future<List<int>> downloadShippingLabel(String id) => _downloadBytes('/api/commercial/orders/$id/shipping-label');

  Future<void> markCommercialOrderPaid(String id) async {
    await _send('POST', '/api/commercial/orders/$id/mark-paid');
  }

  /// Product stock (each with `variants`). Requires store admin rights.
  Future<List<Map<String, dynamic>>> getStockBalance({String? q}) async {
    final env = await _send('GET', '/api/commercial/stock/balance', query: {
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
    });
    return extractMapList(env['data']);
  }

  /// [kind] is `in`, `out` (quantity > 0) or `adjust` (signed delta).
  Future<void> moveStock({
    required String kind,
    required String productId,
    String? variantId,
    required num amount,
    String? notes,
  }) async {
    await _send('POST', '/api/commercial/stock/$kind', data: {
      'product_id': int.tryParse(productId) ?? productId,
      if (variantId != null) 'variant_id': int.tryParse(variantId) ?? variantId,
      if (kind == 'adjust') 'delta': amount else 'quantity': amount,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
    });
  }

  Future<Map<String, dynamic>> getCommercialOrder(String id) async {
    return _dataMap(await _send('GET', '/api/commercial/orders/$id'));
  }

  Future<Map<String, dynamic>> sendQuotationEmail(
    String id, {
    required String to,
    String? message,
  }) async {
    return _dataMap(await _send('POST', '/api/quotation/$id/send-email', data: {
      'to': to,
      if (message != null && message.isNotEmpty) 'message': message,
    }));
  }

  Future<Map<String, dynamic>> submitQuotationApproval(String id, [Map<String, dynamic>? body]) async {
    return _dataMap(await _send('POST', '/api/quotation/$id/approval/submit', data: body ?? const {}));
  }

  Future<Map<String, dynamic>> approveQuotation(String id) async {
    return _dataMap(await _send('POST', '/api/quotation/$id/approval/approve'));
  }

  Future<Map<String, dynamic>> rejectQuotation(String id, {String? reason}) async {
    return _dataMap(await _send('POST', '/api/quotation/$id/approval/reject', data: {
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    }));
  }
  /// Quotations in `approval_state = pending`. Narrow to the current approver
  /// with `isAwaitingMyApproval` (lib/core/approval_queue.dart).
  Future<List<Map<String, dynamic>>> getPendingQuotationApprovals({int limit = 100}) async {
    final page = await getEntityList(
      'quotation',
      limit: limit,
      extra: const {'filter_approval_state': 'pending', 'sort': 'id', 'order': 'desc'},
    );
    return page.items;
  }

  /// Requests to join a business the current user owns/administers.
  Future<List<Map<String, dynamic>>> getJoinRequests() async {
    final env = await _send('GET', '/api/pending-approvals/join-requests');
    final data = env['data'];
    if (data is Map && data['join_requests'] is List) return extractMapList(data['join_requests']);
    return extractMapList(data);
  }

  Future<void> decideJoinRequest(String id, {required bool approve}) async {
    await _send('POST', '/api/pending-approvals/join-requests/$id/${approve ? 'approve' : 'reject'}');
  }


  Future<List<Map<String, dynamic>>> putDealContacts(
    String id,
    List<Map<String, dynamic>> contacts,
  ) async {
    final env = await _send('PUT', '/api/entity/deal/$id/contacts', data: {'contacts': contacts});
    return extractMapList(env['data']);
  }

  Future<List<Map<String, dynamic>>> getDealQuotations(String id) async {
    final env = await _send('GET', '/api/entity/deal/$id/quotations');
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> setDealPrimaryQuotation(String dealId, String quotationId) async {
    return _dataMap(await _send('PUT', '/api/entity/deal/$dealId/primary-quotation', data: {
      'quotation_id': int.tryParse(quotationId) ?? quotationId,
    }));
  }

  Future<Map<String, dynamic>> getJobSla(String id) async {
    return _dataMap(await _send('GET', '/api/field-service/jobs/$id/sla'));
  }

  Future<Map<String, dynamic>> getJobSkillMismatch(String id, {String? userId}) async {
    return _dataMap(await _send(
      'GET',
      '/api/field-service/jobs/$id/skill-mismatch',
      query: {if (userId != null && userId.isNotEmpty) 'user_id': userId},
    ));
  }

  Future<List<Map<String, dynamic>>> getJobWorkspaceItems(String id) async {
    final env = await _send('GET', '/api/field-service/jobs/$id/workspace-items');
    return extractMapList(env['data']);
  }

  Future<Map<String, dynamic>> approveMandayRequest(String requestId, [Map<String, dynamic>? body]) async {
    return _dataMap(await _send('POST', '/api/entity/case/manday-requests/$requestId/approve', data: body ?? const {}));
  }

  Future<Map<String, dynamic>> rejectMandayRequest(String requestId, {String? reason}) async {
    return _dataMap(await _send('POST', '/api/entity/case/manday-requests/$requestId/reject', data: {
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    }));
  }

  /// New sign link for a pending request (optionally re-emailing it).
  Future<Map<String, dynamic>> resendCaseMandaySign(String requestId, {bool skipEmail = true}) async {
    return _dataMap(await _send('POST', '/api/entity/case/manday-requests/$requestId/resend-sign', data: {'skip_email': skipEmail}));
  }

  Future<Map<String, dynamic>> cancelMandayRequest(String requestId) async {
    return _dataMap(await _send('POST', '/api/entity/case/manday-requests/$requestId/cancel'));
  }

  Future<Map<String, dynamic>> getAccountMandaySummary(String id) async {
    return _dataMap(await _send('GET', '/api/entity/account/$id/manday/summary'));
  }

  Future<Map<String, dynamic>> addAccountManday(String id, Map<String, dynamic> body) async {
    return _dataMap(await _send('POST', '/api/entity/account/$id/manday/add', data: body));
  }

  // ───────────── AI การสื่อสาร (/api/comm-ai) ─────────────

  /// `{settings, defaults, can_edit, max_range_days, available, insights_available}` — `available` false = no Package.
  Future<Map<String, dynamic>> getCommAiSettings() async => _dataMap(await _send('GET', '/api/comm-ai/settings'));

  /// Chat summary of a room for a Thai-time range (`YYYY-MM-DD HH:mm`). Streams token / status / done / error.
  Stream<AiStreamEvent> streamChatSummary(String roomId, {required String from, required String to, bool force = false, CancelToken? cancel}) async* {
    final Response<ResponseBody> res;
    try {
      res = await _dio.post<ResponseBody>(
        '/api/comm-ai/chat/rooms/$roomId/summary',
        data: {'from': from, 'to': to, 'force': force, 'stream': true},
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.stream,
          headers: {'Accept': 'text/event-stream'},
          receiveTimeout: const Duration(minutes: 6),
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (e) {
      throw _fromDio(e);
    }
    final Stream<String> stream = res.data!.stream.cast<List<int>>().transform(utf8.decoder);
    if ((res.statusCode ?? 200) >= 400) {
      final text = await stream.join();
      dynamic raw;
      try {
        raw = jsonDecode(text);
      } catch (_) {
        raw = text;
      }
      throw _envelopeError(res.statusCode ?? 500, raw);
    }
    yield* parseAiSse(stream);
  }

  Future<List<Map<String, dynamic>>> getChatSummaries(String roomId) async {
    final d = _dataMap(await _send('GET', '/api/comm-ai/chat/rooms/$roomId/summaries'));
    return extractMapList(d['list']);
  }

  Future<Map<String, dynamic>> getCommAiSummary(String id) async => _dataMap(await _send('GET', '/api/comm-ai/summaries/$id'));

  /// Call: transcript (filtered by sharing), summary, recordings.
  Future<Map<String, dynamic>> getCommAiCall(String callId) async => _dataMap(await _send('GET', '/api/comm-ai/calls/${Uri.encodeComponent(callId)}'));

  /// My consent choice remembered on the server for this Space (same on all my devices):
  /// `{choice: {enabled, share, record} | null, updated_at}`.
  Future<Map<String, dynamic>> getCommAiConsentChoice() async => _dataMap(await _send('GET', '/api/comm-ai/consent-choice'));

  /// Remember ([choice]) or forget (null) the consent choice for all my devices.
  Future<Map<String, dynamic>> saveCommAiConsentChoice(Map<String, dynamic>? choice) async =>
      _dataMap(await _send('PUT', '/api/comm-ai/consent-choice', data: {'choice': choice}));

  /// [deviceId]: stable install id, so a call that moved between my devices keeps one recording per device.
  Future<void> uploadCallRecording(String callId, String filePath, {int durationMs = 0, String mime = 'audio/mp4', String deviceId = ''}) async {
    final form = FormData.fromMap({
      'duration_ms': '$durationMs',
      'device_id': deviceId,
      'audio': await MultipartFile.fromFile(filePath, filename: 'call.${mime.contains('ogg') ? 'ogg' : mime.contains('wav') ? 'wav' : 'm4a'}', contentType: DioMediaType.parse(mime)),
    });
    await _send('POST', '/api/comm-ai/calls/${Uri.encodeComponent(callId)}/recording', data: form, options: Options(sendTimeout: const Duration(minutes: 5)));
  }

  /// One part of a long call recording (parts are joined on the server when the final one arrives).
  Future<Map<String, dynamic>> uploadCallRecordingPart(String callId, String filePath,
      {required int part, int parts = 0, bool isFinal = false, int durationMs = 0, String mime = 'audio/wav', String deviceId = ''}) async {
    final form = FormData.fromMap({
      'part': '$part',
      'device_id': deviceId,
      if (isFinal) 'final': '1',
      if (isFinal) 'parts': '$parts',
      'duration_ms': '$durationMs',
      'audio': await MultipartFile.fromFile(filePath, filename: 'call.${mime.contains('wav') ? 'wav' : 'm4a'}', contentType: DioMediaType.parse(mime)),
    });
    return _dataMap(await _send('POST', '/api/comm-ai/calls/${Uri.encodeComponent(callId)}/recording', data: form, options: Options(sendTimeout: const Duration(minutes: 5))));
  }

  Future<List<int>> downloadCallRecording(String path) => _downloadBytes(path);

  /// `{list, next_before}` — type all|call|video|chat, from/to YYYY-MM-DD (Thai), q, before (ISO).
  /// Extra filters: scope single|group, a person in the call, a chat room, has audio.
  Future<Map<String, dynamic>> getCommAiHistory({String type = 'all', String? from, String? to, String? q, String? before, int limit = 30, String? scope, String? userId, String? roomId, bool hasAudio = false}) async =>
      _dataMap(await _send('GET', '/api/comm-ai/history', query: {
        'type': type,
        if (from != null && from.isNotEmpty) 'from': from,
        if (to != null && to.isNotEmpty) 'to': to,
        if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
        if (scope != null && scope.isNotEmpty) 'scope': scope,
        if (userId != null && userId.isNotEmpty) 'user_id': userId,
        if (roomId != null && roomId.isNotEmpty) 'room_id': roomId,
        if (hasAudio) 'has_audio': 1,
        'before': ?before,
        'limit': limit,
      }));

  /// People and chat rooms in my conversations (history pickers): `{people:[{user_id,name}], rooms:[{id,name}]}`.
  Future<Map<String, dynamic>> getCommAiHistoryFilters() async => _dataMap(await _send('GET', '/api/comm-ai/history/filters'));

  /// AI providers for summaries: `{providers:[{id,label,models,configured}], default_provider, stt_models, stt_ready}`.
  Future<Map<String, dynamic>> getCommAiProviders() async => _dataMap(await _send('GET', '/api/comm-ai/providers'));

  /// ISAAC summarises a call now (auto summary off, failed, or after editing) → `{summary_id, status}`.
  Future<Map<String, dynamic>> summarizeCall(String callId) async => _dataMap(await _send('POST', '/api/comm-ai/calls/${Uri.encodeComponent(callId)}/summarize', data: const <String, dynamic>{}));

  /// Fix a transcript line ISAAC misheard → `{seq, text, edited}`.
  Future<Map<String, dynamic>> editCallSegment(String callId, int seq, String text) async =>
      _dataMap(await _send('PATCH', '/api/comm-ai/calls/${Uri.encodeComponent(callId)}/segments/$seq', data: {'text': text}));

  /// Tick / untick follow-up #[index] of summary [summaryId] (shared with everyone who can read it) → `{action_done}`.
  Future<Map<String, dynamic>> setCommAiActionDone(String summaryId, int index, bool done) async =>
      _dataMap(await _send('PATCH', '/api/comm-ai/summaries/$summaryId/actions/$index', data: {'done': done}));

  /// Caption / transcript lines in another language (th en zh ja my lo km vi; ≤ 30 lines, cached on the server).
  Future<List<String>> translateCommAi(List<String> texts, String to) async {
    final d = _dataMap(await _send('POST', '/api/comm-ai/translate', data: {'texts': texts, 'to': to}, options: Options(receiveTimeout: const Duration(minutes: 1))));
    final list = d['list'];
    return list is List ? [for (final x in list) '${x ?? ''}'] : const [];
  }

  /// ISAAC insights over a Thai date range (default last 30 days).
  Future<Map<String, dynamic>> getCommAiInsights({String? from, String? to}) async => _dataMap(await _send('GET', '/api/comm-ai/insights', query: {
        if (from != null && from.isNotEmpty) 'from': from,
        if (to != null && to.isNotEmpty) 'to': to,
      }));

  /// People in the call / room with an e-mail (quick picks): `[{user_id, name, email}]`.
  Future<List<Map<String, dynamic>>> getShareRecipients(String kind, String id) async =>
      extractMapList(_dataMap(await _send('GET', '/api/comm-ai/share/$kind/${Uri.encodeComponent(id)}/recipients'))['list']);

  /// The summary as a direct message to each colleague → `{sent:[{user_id, room_id}]}`.
  Future<Map<String, dynamic>> shareConversationToChat(String kind, String id, {required List<int> userIds, String message = ''}) async =>
      _dataMap(await _send('POST', '/api/comm-ai/share/$kind/${Uri.encodeComponent(id)}/chat', data: {'user_ids': userIds, 'message': message}));

  /// The summary as an Activity on a CRM record's timeline → `{activity_id, link, ...}`.
  Future<Map<String, dynamic>> shareConversationToCrm(String kind, String id, {required String module, required String recordId, String? activityType, String note = ''}) async =>
      _dataMap(await _send('POST', '/api/comm-ai/share/$kind/${Uri.encodeComponent(id)}/crm', data: {
        'module': module,
        'record_id': int.tryParse(recordId) ?? recordId,
        'activitytype': ?activityType,
        'note': note,
      }));

  /// kind 'call' (id = call id) or 'chat' (id = summary id). format pdf|docx|md|txt|zip.
  Future<List<int>> exportConversation(String kind, String id, {String format = 'pdf', List<String> include = const ['summary', 'actions', 'transcript'], String lang = 'th'}) =>
      _downloadBytes('/api/comm-ai/export/$kind/${Uri.encodeComponent(id)}?format=$format&include=${include.join(',')}&lang=$lang');

  /// format pdf|docx|md|txt|zip. [attachAudio]: the call tape rides along (big files go as a 7-day link).
  /// [logTo] `{module, record_id}` keeps the e-mail on that CRM record as an Activity "Email".
  Future<Map<String, dynamic>> shareConversationEmail(String kind, String id, {required List<String> to, List<String> cc = const [], String message = '', List<String> include = const ['summary', 'actions', 'transcript'], String format = 'pdf', String lang = 'th', bool attachAudio = false, Map<String, dynamic>? logTo}) async =>
      _dataMap(await _send('POST', '/api/comm-ai/share/$kind/${Uri.encodeComponent(id)}/email', data: {
        'to': to,
        'cc': cc,
        'message': message,
        'include': include,
        'format': format,
        'lang': lang,
        if (attachAudio) 'attach_audio': true,
        'log_to': ?logTo,
      }, options: Options(receiveTimeout: const Duration(minutes: 2))));

  /// `{token, url_path, expires_at}`
  Future<Map<String, dynamic>> createConversationLink(String kind, String id, {List<String> include = const ['summary', 'actions', 'transcript'], int days = 7, String? password}) async =>
      _dataMap(await _send('POST', '/api/comm-ai/share/$kind/${Uri.encodeComponent(id)}/link', data: {'include': include, 'days': days, if (password != null && password.isNotEmpty) 'password': password}));

  /// Links this user created for a conversation: `[{id, expires_at, revoked_at, view_count, has_password, ...}]`.
  Future<List<Map<String, dynamic>>> listConversationLinks(String kind, String id) async =>
      extractMapList(_dataMap(await _send('GET', '/api/comm-ai/share/$kind/${Uri.encodeComponent(id)}/links'))['list']);

  Future<void> revokeConversationLink(int linkId) async => _send('DELETE', '/api/comm-ai/share/links/$linkId');

  /// Admin: partial update → `{settings}`.
  Future<Map<String, dynamic>> saveCommAiSettings(Map<String, dynamic> patch) async => _dataMap(await _send('PUT', '/api/comm-ai/settings', data: patch));

  /// `{prompts: {call: {prompt, is_default, version, ...}, chat: {...}}, max_chars}`
  Future<Map<String, dynamic>> getCommAiPrompts() async => _dataMap(await _send('GET', '/api/comm-ai/prompts'));

  Future<Map<String, dynamic>> saveCommAiPrompt(String kind, {String? prompt, bool reset = false}) async =>
      _dataMap(await _send('PUT', '/api/comm-ai/prompts/$kind', data: reset ? {'reset': true} : {'prompt': prompt ?? ''}));

  /// Runs the prompt on a sample conversation (or [sample] lines "name: text") → `{result, ms}`. Not saved.
  Future<Map<String, dynamic>> testCommAiPrompt(String kind, {String? prompt, String? sample}) async => _dataMap(await _send(
        'POST',
        '/api/comm-ai/prompts/$kind/test',
        data: {if (prompt != null) 'prompt': prompt, if (sample != null && sample.trim().isNotEmpty) 'sample': sample},
        options: Options(receiveTimeout: const Duration(minutes: 3)),
      ));

  // ── operations: quotas, AI health, personal prefs (routes/commAiOps.js) ──

  /// This month's usage vs the Package limits:
  /// `{month, items:[{kind:'stt_minutes'|'summaries'|'translations', used, limit|null, unlimited, percent, exceeded, warn}]}`.
  Future<Map<String, dynamic>> getCommAiUsage() async => _dataMap(await _send('GET', '/api/comm-ai/usage'));

  /// Admins: AI problems `[{code, level:'error'|'warning', message, message_en, since}]` (403 for members).
  Future<List<Map<String, dynamic>>> getCommAiHealth() async => extractMapList(_dataMap(await _send('GET', '/api/comm-ai/health'))['list']);

  /// Settings page in one call: `{usage, prefs, is_admin, health (admins, else null), stt_enabled}`.
  Future<Map<String, dynamic>> getCommAiOpsOverview() async => _dataMap(await _send('GET', '/api/comm-ai/ops/overview'));

  /// My personal settings `{digest, digest_email}`.
  Future<Map<String, dynamic>> getCommAiPrefs() async => asStringKeyedMap(_dataMap(await _send('GET', '/api/comm-ai/me/prefs'))['prefs']) ?? <String, dynamic>{};

  /// Partial update of my personal settings → the saved `{digest, digest_email}`.
  Future<Map<String, dynamic>> saveCommAiPrefs(Map<String, dynamic> patch) async =>
      asStringKeyedMap(_dataMap(await _send('PUT', '/api/comm-ai/me/prefs', data: patch))['prefs']) ?? <String, dynamic>{};

  /// Admins: who shared / exported / downloaded a conversation `[{id, at, action, channel, user_id, user_name, details}]`.
  Future<List<Map<String, dynamic>>> getConversationShareHistory(String kind, String id) async =>
      extractMapList(_dataMap(await _send('GET', '/api/comm-ai/share/$kind/${Uri.encodeComponent(id)}/history'))['list']);

  /// ISAAC's guesses of the CRM record for a conversation `[{module, id, name, reason, reason_en, score}]` (best first).
  Future<List<Map<String, dynamic>>> getConversationCrmSuggestions(String kind, String id) async =>
      extractMapList(_dataMap(await _send('GET', '/api/comm-ai/share/$kind/${Uri.encodeComponent(id)}/crm-suggestions'))['list']);

  // ── delete my data (PDPA) ──

  /// Participant: delete my recording and/or my transcript lines → `{recordings, segments, summaries_marked}`.
  Future<Map<String, dynamic>> deleteMyCallData(String callId, {bool recording = false, bool transcript = false}) async =>
      _dataMap(await _send('DELETE', '/api/comm-ai/calls/${Uri.encodeComponent(callId)}/mine', query: {
        if (recording) 'recording': 1,
        if (transcript) 'transcript': 1,
      }));

  /// Admin: delete the whole conversation (transcript, everyone's audio, tape, summaries, share links).
  Future<Map<String, dynamic>> deleteCommAiCall(String callId) async => _dataMap(await _send('DELETE', '/api/comm-ai/calls/${Uri.encodeComponent(callId)}'));

  /// A chat summary (its creator or an admin) / a call summary (admin).
  Future<Map<String, dynamic>> deleteCommAiSummary(String id) async => _dataMap(await _send('DELETE', '/api/comm-ai/summaries/$id'));

  // ── background exports (ZIP with audio, the call tape, e-mail with audio) ──

  /// `{type:'file'|'tape'|'email', kind, id, ...}` → 202 `{job_id, status, progress, ...}`.
  Future<Map<String, dynamic>> startCommAiExportJob(Map<String, dynamic> body) async => _dataMap(await _send('POST', '/api/comm-ai/export-jobs', data: body));

  /// `{job_id, type, status:'pending'|'running'|'done'|'failed', progress, stage, filename, mime, download_url, result, error, error_code}`.
  Future<Map<String, dynamic>> getCommAiExportJob(String jobId) async => _dataMap(await _send('GET', '/api/comm-ai/export-jobs/$jobId'));

  /// The finished file of a job (only the person who started it).
  Future<List<int>> downloadCommAiExportJob(String jobId) =>
      _downloadBytes('/api/comm-ai/export-jobs/$jobId/download', receiveTimeout: const Duration(minutes: 10));

  // ---------------------------------------------------------------- Lead Register (NEXTX /api/lead-register)

  /// `GET /api/lead-register/forms` — every form of the business with counts.
  Future<List<Map<String, dynamic>>> getLeadForms({String? q}) async =>
      extractMapList(_dataMap(await _send('GET', '/api/lead-register/forms', query: {if (q != null && q.isNotEmpty) 'q': q}))['list']);

  /// `GET /api/lead-register/templates` — built-in templates.
  Future<List<Map<String, dynamic>>> getLeadFormTemplates() async =>
      extractMapList(_dataMap(await _send('GET', '/api/lead-register/templates'))['list']);

  /// `GET /api/lead-register/forms/:id` — full form (questions, flow, settings, files).
  Future<Map<String, dynamic>> getLeadForm(int id) async =>
      asStringKeyedMap(_dataMap(await _send('GET', '/api/lead-register/forms/$id'))['form']) ?? {};

  /// `GET /api/lead-register/forms/:id/fill` — definition for staff / kiosk fill (staff-only questions included).
  Future<Map<String, dynamic>> getLeadFormFill(int id) async => _dataMap(await _send('GET', '/api/lead-register/forms/$id/fill'));

  Future<Map<String, dynamic>> createLeadForm({String? templateKey, Map<String, dynamic>? body}) async {
    final path = templateKey != null ? '/api/lead-register/forms/from-template/${Uri.encodeComponent(templateKey)}' : '/api/lead-register/forms';
    return asStringKeyedMap(_dataMap(await _send('POST', path, data: body ?? const {}))['form']) ?? {};
  }

  /// `PUT /api/lead-register/forms/:id` — any of name, description, ui_type, theme, settings, questions, flow, smownerid.
  Future<Map<String, dynamic>> updateLeadForm(int id, Map<String, dynamic> body) async =>
      asStringKeyedMap(_dataMap(await _send('PUT', '/api/lead-register/forms/$id', data: body))['form']) ?? {};

  /// `POST /api/lead-register/forms/:id/publish|close`.
  Future<Map<String, dynamic>> setLeadFormStatus(int id, {required bool publish}) async =>
      asStringKeyedMap(_dataMap(await _send('POST', '/api/lead-register/forms/$id/${publish ? 'publish' : 'close'}'))['form']) ?? {};

  /// `PATCH /api/lead-register/forms/:id/flow/:step` — quick on/off and settings of one flow step.
  Future<Map<String, dynamic>> setLeadFormFlowStep(int id, String step, Map<String, dynamic> patch) async =>
      asStringKeyedMap(_dataMap(await _send('PATCH', '/api/lead-register/forms/$id/flow/$step', data: patch))['form']) ?? {};

  Future<void> deleteLeadForm(int id) async => _send('DELETE', '/api/lead-register/forms/$id');

  Future<Map<String, dynamic>> duplicateLeadForm(int id) async =>
      asStringKeyedMap(_dataMap(await _send('POST', '/api/lead-register/forms/$id/duplicate'))['form']) ?? {};

  /// `POST /api/lead-register/forms/:id/submit` — staff / kiosk / mobile answer.
  /// [clientUuid] makes replays (offline queue, double taps) idempotent.
  Future<Map<String, dynamic>> submitLeadForm(
    int id, {
    required Map<String, dynamic> answers,
    required String clientUuid,
    String channel = 'mobile',
    int? fillMs,
    int? leadId,
    bool draft = false,
    Map<String, dynamic>? cardImage,
    int? responseId,
  }) async =>
      _dataMap(await _send('POST', '/api/lead-register/forms/$id/submit', data: {
        'answers': answers,
        'client_uuid': clientUuid,
        'channel': channel,
        'fill_ms': ?fillMs,
        'lead_id': ?leadId,
        'card_image': ?cardImage,
        'response_id': ?responseId,
        if (draft) 'status': 'draft',
      }));

  /// `POST /api/lead-register/forms/:id/files` — salesheet attachments for the email step → updated file list.
  Future<List<Map<String, dynamic>>> uploadLeadFormSalesheet(int id, List<int> bytes, String filename, {String? mime}) async {
    final parts = (mime ?? '').split('/');
    final form = FormData()
      ..files.add(MapEntry(
        'files',
        MultipartFile.fromBytes(bytes, filename: filename, contentType: parts.length == 2 ? DioMediaType(parts[0], parts[1]) : null),
      ));
    return extractMapList(_dataMap(await _send('POST', '/api/lead-register/forms/$id/files', data: form))['files']);
  }

  /// `DELETE /api/lead-register/forms/:id/files/:fileId`.
  Future<void> deleteLeadFormSalesheet(int id, int fileId) async => _send('DELETE', '/api/lead-register/forms/$id/files/$fileId');

  /// `POST /api/lead-register/forms/:id/upload` — files for File / Image / Video / Drawing answers → `[{url,name,size,mime}]`.
  Future<List<Map<String, dynamic>>> uploadLeadFormAnswerFile(int id, List<int> bytes, String filename, {String? mime}) async {
    final parts = (mime ?? '').split('/');
    final form = FormData()
      ..files.add(MapEntry(
        'files',
        MultipartFile.fromBytes(bytes, filename: filename, contentType: parts.length == 2 ? DioMediaType(parts[0], parts[1]) : null),
      ));
    return extractMapList(_dataMap(await _send('POST', '/api/lead-register/forms/$id/upload', data: form))['files']);
  }

  /// `POST /api/lead-register/forms/:id/scan-card` — business card → answers keyed by question id.
  Future<Map<String, dynamic>> scanLeadFormCard(int id, {List<int>? front, List<int>? back, String? ocrText}) async {
    final form = FormData();
    if (ocrText != null && ocrText.trim().isNotEmpty) form.fields.add(MapEntry('ocr_text', ocrText));
    if (front != null) form.files.add(MapEntry('front', MultipartFile.fromBytes(front, filename: 'card_front.jpg', contentType: DioMediaType('image', 'jpeg'))));
    if (back != null) form.files.add(MapEntry('back', MultipartFile.fromBytes(back, filename: 'card_back.jpg', contentType: DioMediaType('image', 'jpeg'))));
    return _dataMap(await _send('POST', '/api/lead-register/forms/$id/scan-card', data: form));
  }

  /// `GET /api/lead-register/forms/:id/responses` → `{list, next_cursor, total}`.
  Future<Map<String, dynamic>> getLeadFormResponses(int id, {String? q, String? cursor, int limit = 30}) async =>
      _dataMap(await _send('GET', '/api/lead-register/forms/$id/responses', query: {
        if (q != null && q.isNotEmpty) 'q': q,
        'cursor': ?cursor,
        'limit': '$limit',
      }));

  /// `GET /api/lead-register/responses/:id` — answers + flow timeline.
  Future<Map<String, dynamic>> getLeadFormResponse(int responseId) async =>
      asStringKeyedMap(_dataMap(await _send('GET', '/api/lead-register/responses/$responseId'))['response']) ?? {};

  /// `POST /api/lead-register/responses/:id/rerun-flow` — retry failed / pending steps.
  Future<Map<String, dynamic>> rerunLeadFormFlow(int responseId, {List<String>? steps, bool force = false}) async =>
      _dataMap(await _send('POST', '/api/lead-register/responses/$responseId/rerun-flow', data: {'steps': ?steps, 'force': force}));

  /// `GET /api/lead-register/forms/:id/summary` — KPIs, trend, funnel, per-question summaries.
  Future<Map<String, dynamic>> getLeadFormSummary(int id, {int days = 30}) async =>
      _dataMap(await _send('GET', '/api/lead-register/forms/$id/summary', query: {'days': '$days'}));

  /// `GET /api/lead-register/leads/:leadId/responses` — every answer of one Lead (all forms).
  Future<List<Map<String, dynamic>>> getLeadRegisterResponsesOfLead(int leadId) async =>
      extractMapList(_dataMap(await _send('GET', '/api/lead-register/leads/$leadId/responses'))['list']);

  Future<List<int>> _downloadBytes(String path, {Duration? receiveTimeout}) async {
    try {
      final res = await _dio.get<List<int>>(
        path,
        options: Options(responseType: ResponseType.bytes, method: 'GET', receiveTimeout: receiveTimeout),
      );
      // Keep the server's draft-mark answer with the file (PDF routes send it).
      return DocPdfBytes(res.data ?? <int>[], watermark: res.headers.value(DocPdfBytes.header));
    } on DioException catch (e) {
      throw _fromDio(e);
    }
  }
}

/// Downloaded file bytes plus the server's `X-Document-Watermark` answer:
/// `stamped` (draft, DRAFT already printed in the PDF pages), `none` (not a
/// draft) or `draft-unstamped` (draft, the server could not print it). Null
/// = an older server that does not say.
class DocPdfBytes extends ListBase<int> {
  DocPdfBytes(this._bytes, {this.watermark});
  final List<int> _bytes;
  final String? watermark;

  static const header = 'x-document-watermark';

  @override
  int get length => _bytes.length;
  @override
  set length(int v) => _bytes.length = v;
  @override
  int operator [](int i) => _bytes[i];
  @override
  void operator []=(int i, int v) => _bytes[i] = v;

  /// Should the app draw DRAFT over these pages? From the server's answer;
  /// null when the server did not say (then the app decides by the rules).
  static bool? overlayFor(List<int>? bytes) {
    final w = bytes is DocPdfBytes ? bytes.watermark?.trim().toLowerCase() : null;
    if (w == null || w.isEmpty) return null;
    return w == 'draft-unstamped';
  }
}

/// Cheap stand-in for a file date: size + sampled bytes (start, middle, end), so the same picked
/// file asks for the same upload session again (resume) without hashing all of it.
int chatBytesFingerprint(Uint8List b) {
  final s = _chatFingerprintSpans(b.length);
  return _chatFingerprint(b.length, [for (final r in s) Uint8List.sublistView(b, r.$1, r.$2)]);
}

/// [chatBytesFingerprint] of a picked file, reading only the three sampled spans from disk.
Future<int> chatFileFingerprint(ChatPickedFile f) async {
  final s = _chatFingerprintSpans(f.size);
  return _chatFingerprint(f.size, [for (final r in s) await f.readRange(r.$1, r.$2)]);
}

const _chatFingerprintSample = 64 * 1024;

List<(int, int)> _chatFingerprintSpans(int len) {
  const n = _chatFingerprintSample;
  final mid = len ~/ 2;
  return [
    (0, n < len ? n : len),
    (mid, mid + n < len ? mid + n : len),
    (len > n ? len - n : 0, len),
  ];
}

int _chatFingerprint(int len, List<Uint8List> parts) {
  var h = 0x811c9dc5 ^ len;
  for (final p in parts) {
    for (final x in p) {
      h = ((h ^ x) * 0x01000193) & 0x7fffffff;
    }
  }
  return h;
}
