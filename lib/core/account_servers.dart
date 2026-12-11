import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'server_profile.dart';
import 'spaces.dart';

/// One NEXTX server the signed-in account uses (moainext, bafc, babc, …),
/// stored on every server of the account (`/api/me/servers`) so the list
/// follows the user to any phone and survives a reinstall.
///
/// Merge rule — the same as the backend (services/userServersService.js):
/// per url the newer [updatedAt] wins; a removal is a tombstone
/// ([removed] = true) so it spreads instead of coming back on the next sync.
class AccountServer {
  const AccountServer({
    required this.url,
    this.id,
    this.label,
    this.color,
    this.sortOrder = 0,
    this.removed = false,
    this.updatedAt,
    this.lastUsedAt,
    this.self = false,
  });

  final String url;

  /// Row id on the server that returned it (for PATCH / DELETE there).
  final int? id;
  final String? label;

  /// `#rrggbb`
  final String? color;
  final int sortOrder;
  final bool removed;
  final DateTime? updatedAt;
  final DateTime? lastUsedAt;

  /// The server that returned this list.
  final bool self;

  String get host => serverLabel(url);

  /// Label, else the first part of the host (`bafc.moai-crm.com` → `bafc`).
  String get title {
    final l = label?.trim() ?? '';
    if (l.isNotEmpty) return l;
    final h = Uri.tryParse(url)?.host ?? url;
    final first = h.split('.').first;
    return first.isEmpty ? h : first;
  }

  /// Two letters for the server tile (`moainext` → `MO`, `BA FC` → `BF`).
  String get initials => serverInitials(title);

  int get colorValue {
    final c = color?.replaceFirst('#', '') ?? '';
    final n = c.length == 6 ? int.tryParse(c, radix: 16) : null;
    return n == null ? spaceColorFor(url) : 0xFF000000 | n;
  }

  AccountServer copyWith({String? label, bool clearLabel = false, String? color, int? sortOrder, bool? removed, DateTime? updatedAt, int? id}) => AccountServer(
        url: url,
        id: id ?? this.id,
        label: clearLabel ? null : (label ?? this.label),
        color: color ?? this.color,
        sortOrder: sortOrder ?? this.sortOrder,
        removed: removed ?? this.removed,
        updatedAt: updatedAt ?? this.updatedAt,
        lastUsedAt: lastUsedAt,
        self: self,
      );

  /// Body item of `POST /api/me/servers/sync`.
  Map<String, Object?> toSync() => {
        'url': url,
        'label': label,
        'color': color,
        'sort_order': sortOrder,
        'removed': removed,
        if (updatedAt != null) 'updated_at': updatedAt!.toUtc().toIso8601String(),
      };

  Map<String, Object?> toJson() => {
        ...toSync(),
        if (id != null) 'id': id,
        if (lastUsedAt != null) 'last_used_at': lastUsedAt!.toUtc().toIso8601String(),
      };

  static AccountServer? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = normalizeServerUrl('${raw['url'] ?? raw['server_url'] ?? ''}');
    if (url.isEmpty) return null;
    final label = raw['label']?.toString().trim();
    final color = raw['color']?.toString();
    return AccountServer(
      url: url,
      id: (raw['id'] as num?)?.toInt(),
      label: label == null || label.isEmpty || label == 'null' ? null : label,
      color: color != null && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color) ? color.toLowerCase() : null,
      sortOrder: (raw['sort_order'] as num?)?.toInt() ?? 0,
      removed: raw['removed'] == true,
      updatedAt: DateTime.tryParse('${raw['updated_at'] ?? ''}'),
      lastUsedAt: DateTime.tryParse('${raw['last_used_at'] ?? ''}'),
      self: raw['self'] == true,
    );
  }
}

/// `moainext` → `MN`, `bafc` → `BF`, `ba fc` → `BF`, `บาฟค` → `บา`.
String serverInitials(String title) {
  final words = title.split(RegExp(r'[\s·\-_.]+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return '?';
  if (words.length > 1) return (words[0].characters.first + words[1].characters.first).toUpperCase();
  final w = words.first;
  final chars = w.characters.toList();
  if (chars.length <= 2) return w.toUpperCase();
  // ASCII names: first letter + the first consonant after it (bafc → BF, moainext → MN, babc → BB).
  if (RegExp(r'^[A-Za-z0-9]+$').hasMatch(w)) {
    final lower = w.toLowerCase();
    final next = lower.substring(1).split('').firstWhere((c) => !'aeiou'.contains(c), orElse: () => lower[1]);
    return (lower[0] + next).toUpperCase();
  }
  return chars.take(2).join().toUpperCase();
}

/// Per url, the newer `updatedAt` wins (ties keep [current]); sorted by order.
List<AccountServer> mergeAccountServers(List<AccountServer> current, List<AccountServer> incoming) {
  final byUrl = <String, AccountServer>{for (final c in current) c.url: c};
  for (final n in incoming) {
    final old = byUrl[n.url];
    final a = old?.updatedAt?.millisecondsSinceEpoch ?? 0;
    final b = n.updatedAt?.millisecondsSinceEpoch ?? 0;
    if (old == null || b > a) {
      byUrl[n.url] = AccountServer(
        url: n.url,
        id: n.id ?? old?.id,
        label: n.label,
        color: n.color,
        sortOrder: n.sortOrder,
        removed: n.removed,
        updatedAt: n.updatedAt,
        lastUsedAt: n.lastUsedAt ?? old?.lastUsedAt,
        self: n.self || (old?.self ?? false),
      );
    }
  }
  final out = byUrl.values.toList()
    ..sort((x, y) {
      final o = x.sortOrder.compareTo(y.sortOrder);
      return o != 0 ? o : x.url.compareTo(y.url);
    });
  return out;
}

/// The Spaces on this phone as account entries (they exist, so they are not removed).
/// Spaces without a known `updatedAt` stay older than any server-side edit.
List<AccountServer> accountServersFromSpaces(List<Space> spaces, {required String email}) {
  final e = email.trim().toLowerCase();
  final out = <AccountServer>[];
  var i = 0;
  for (final s in spaces) {
    if (e.isNotEmpty && (s.email ?? '').trim().toLowerCase() != e) continue;
    final url = normalizeServerUrl(s.baseUrl);
    if (url.isEmpty || out.any((o) => o.url == url)) continue;
    out.add(AccountServer(url: url, sortOrder: i++, updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)));
  }
  return out;
}

String accountServersCacheKey(String email) => 'account_servers_v1_${email.trim().toLowerCase()}';
String accountServersSkipKey(String email) => 'account_servers_skip_v1_${email.trim().toLowerCase()}';

String encodeAccountServers(List<AccountServer> list) => jsonEncode([for (final s in list) s.toJson()]);

List<AccountServer> decodeAccountServers(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final j = jsonDecode(raw);
    if (j is! List) return const [];
    return [for (final e in j) ?AccountServer.fromJson(e)];
  } catch (_) {
    return const [];
  }
}
