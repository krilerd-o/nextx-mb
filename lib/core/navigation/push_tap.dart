import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../push_navigation.dart';
import 'notification_deep_link.dart';

/// What tapping one push notification does (from its `data`, all strings):
/// open [location] in the app — in the Space of [businessId] when that is
/// another one — or, for `app_update` with a store link, open the store.
@immutable
class PushTap {
  const PushTap({this.location, this.businessId, this.storeUrl});
  final String? location;
  final String? businessId;
  final String? storeUrl;

  @override
  String toString() => 'PushTap($location, business: $businessId, store: $storeUrl)';
}

/// Keys of the push `data` kept in a foreground notification's payload.
const pushDataKeys = [
  'url', 'link_path', 'id', 'link_id', 'extra', 'link_extra', 'event', 'business_id', //
  'notification_id', 'store_android', 'store_ios', 'type', 'kind', 'meta',
];

/// Keys some senders (relay services, older servers) use for the link instead of `url`.
const _linkAliases = ['link', 'path', 'deeplink', 'deep_link', 'route', 'click_action'];

/// Push `data` as the app reads it: a `data` / `payload` wrapper (a map or a
/// JSON string, as relay services send it) is unwrapped, a link under another
/// key becomes `url`, and a full web link (`https://host/modules/…`) becomes
/// its path — so the tap still opens the record.
Map<String, dynamic> normalizePushData(Map<String, dynamic> data) {
  final out = <String, dynamic>{};
  for (final wrap in const ['data', 'payload']) {
    Object? inner = data[wrap];
    if (inner is String && inner.trim().startsWith('{')) {
      try {
        inner = jsonDecode(inner);
      } catch (_) {
        inner = null;
      }
    }
    if (inner is Map) {
      for (final e in inner.entries) {
        out['${e.key}'] = e.value;
      }
    }
  }
  for (final e in data.entries) {
    if (e.key == 'data' || e.key == 'payload') continue;
    final v = e.value;
    if (v == null || '$v'.trim().isEmpty) {
      out.putIfAbsent(e.key, () => v);
    } else {
      out[e.key] = v;
    }
  }
  String? s(String k) {
    final v = out[k]?.toString().trim();
    return (v == null || v.isEmpty || v == 'null') ? null : v;
  }

  if (s('url') == null && s('link_path') == null) {
    for (final k in _linkAliases) {
      final v = s(k);
      if (v != null && (v.startsWith('/') || v.startsWith('http'))) {
        out['url'] = v;
        break;
      }
    }
  }
  for (final k in const ['url', 'link_path']) {
    final v = s(k);
    if (v == null || !(v.startsWith('http://') || v.startsWith('https://'))) continue;
    final u = Uri.tryParse(v);
    if (u == null || u.host.isEmpty) continue;
    // A store link of an app update stays as it is.
    if (u.host.contains('play.google') || u.host.contains('apps.apple')) continue;
    out[k] = u.hasQuery ? '${u.path.isEmpty ? '/' : u.path}?${u.query}' : (u.path.isEmpty ? '/' : u.path);
  }
  return out;
}

PushTap pushTapFromData(Map<String, dynamic> raw, {bool? ios}) {
  final data = normalizePushData(raw);
  String? s(String k) {
    final v = data[k]?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  return PushTap(
    location: notificationDeepLinkFromData(data),
    businessId: s('business_id'),
    storeUrl: s('event') == 'app_update' ? (appStoreLinkOf(raw, ios: ios) ?? appStoreLinkOf(data, ios: ios)) : null,
  );
}

/// Store link of an app update for this platform (`store_ios` /
/// `store_android`, the other one as a fallback, then an `http(s)` `url` —
/// round-1 system broadcasts put the store there). Null when none is usable.
String? appStoreLinkOf(Map<String, dynamic> data, {bool? ios}) {
  String? s(String k) {
    final v = data[k]?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  bool usable(String? v) {
    final u = v == null ? null : Uri.tryParse(v);
    return u != null && (u.scheme == 'https' || u.scheme == 'http' || u.scheme == 'market' || u.scheme == 'itms-apps') && (u.host.isNotEmpty || u.scheme == 'market');
  }

  final isIos = ios ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);
  final order = isIos ? ['store_ios', 'store_android'] : ['store_android', 'store_ios'];
  for (final k in [...order, 'url']) {
    if (usable(s(k))) return s(k);
  }
  return null;
}

/// Opens the store (an app update) outside the app — replaced in tests.
Future<bool> Function(Uri uri) pushStoreLauncher = (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

/// Last tapped push as the phone received it (keys, where it came from, where it
/// went) — shown on the notification settings screen to check taps on this phone.
@immutable
class PushTapRecord {
  const PushTapRecord({required this.at, required this.source, required this.data, this.location});
  final DateTime at;
  final String source;
  final Map<String, String> data;
  final String? location;
}

class PushTapLog extends ChangeNotifier {
  PushTapLog._();
  static final PushTapLog instance = PushTapLog._();
  PushTapRecord? last;

  void record(String source, Map<String, dynamic> data, String? location) {
    last = PushTapRecord(
      at: DateTime.now(),
      source: source,
      data: {for (final e in data.entries) e.key: '${e.value ?? ''}'},
      location: location,
    );
    notifyListeners();
  }
}

/// Acts on a tapped push: the store for an app update, otherwise its screen
/// (after switching Space when the notification is from another business).
/// [source] = how it arrived (fcm / local / hms / link), for [PushTapLog].
Future<void> handlePushTap(Map<String, dynamic> data, {String source = 'push'}) async {
  final tap = pushTapFromData(data);
  PushTapLog.instance.record(source, data, tap.location);
  final store = tap.storeUrl;
  if (store != null) {
    try {
      if (await pushStoreLauncher(Uri.parse(store))) return;
    } catch (e) {
      debugPrint('[push] store: $e');
    }
  }
  PushNavigation.instance.remember(tap.location, businessId: tap.businessId);
}

/// Payload of a local (foreground) notification: the push data as JSON.
String encodePushPayload(Map<String, dynamic> data) => jsonEncode({
      for (final k in pushDataKeys)
        if (data[k] != null && '${data[k]}'.isNotEmpty) k: '${data[k]}',
    });

/// Tap on a local notification: a JSON push payload, or (birthday reminders,
/// older builds) a plain app location.
Future<void> handleNotificationPayload(String? payload) async {
  final p = payload?.trim() ?? '';
  if (p.isEmpty) return;
  if (p.startsWith('{')) {
    try {
      final m = jsonDecode(p);
      if (m is Map) {
        await handlePushTap(m.map((k, v) => MapEntry('$k', v)), source: 'local');
        return;
      }
    } catch (_) {}
  }
  PushNavigation.instance.remember(p);
}


/// `moainext://app/push-open?url=…&id=…&notification_id=…` — how a Huawei (HMS)
/// notification opens the app: its tap is an intent link, not push data.
Map<String, dynamic>? pushOpenLinkData(Uri uri) {
  final isLink = (uri.scheme == 'moainext' && uri.host == 'app' && uri.path == '/push-open') ||
      (uri.scheme.isEmpty && uri.path == '/push-open');
  if (!isLink) return null;
  final q = uri.queryParameters;
  if (q.isEmpty) return null;
  return {for (final e in q.entries) e.key: e.value};
}
