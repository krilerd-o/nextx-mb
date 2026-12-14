import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/entity_display.dart';
import '../core/i18n.dart';

const _palette = <Color>[
  Color(0xFF6366F1),
  Color(0xFF0EA5E9),
  Color(0xFF10B981),
  Color(0xFFF59E0B),
  Color(0xFFEC4899),
  Color(0xFF8B5CF6),
  Color(0xFF14B8A6),
  Color(0xFFF97316),
];

Color nxAvatarColor(String seed) {
  var hash = 0;
  for (final u in seed.codeUnits) {
    hash = 0x1fffffff & (hash + u);
    hash = 0x1fffffff & (hash + ((0x0007ffff & hash) << 10));
    hash ^= hash >> 6;
  }
  return _palette[hash.abs() % _palette.length];
}

/// Profile photos of users seen so far (user id → absolute image URL), from
/// `imagename` in user lists — so cards can show the real photo.
final Map<String, String> nxUserPhotos = {};

/// Remembers the photo of each user row (`{id, imagename}`); [resolve] turns a
/// stored path into an absolute URL (the API client's `absoluteUrl`).
void nxRememberUserPhotos(Iterable<Map<String, dynamic>> users, String Function(String) resolve) {
  for (final u in users) {
    final id = '${u['id'] ?? ''}';
    final img = '${u['imagename'] ?? ''}'.trim();
    if (id.isEmpty || img.isEmpty || img == 'null') continue;
    final path = img.startsWith('http') || img.startsWith('/') ? img : (img.startsWith('uploads/') ? '/$img' : '/uploads/$img');
    nxUserPhotos[id] = resolve(path);
  }
}

/// Turns an upload path into an absolute URL (`ApiClient.absoluteUrl`); set by AppConfig.
/// Null (tests without a client) → stored paths are not shown, the initials stay.
String Function(String)? nxPhotoBase;

/// URL of a stored profile photo (`users.imagename`), built like the web's
/// buildUploadsFileUrl: absolute URLs as-is, otherwise `<api>/uploads/<encoded path>`.
String? nxPhotoUrl(String? stored) {
  final raw = (stored ?? '').trim();
  if (raw.isEmpty || raw == 'null' || raw == 'undefined') return null;
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(raw)) return raw;
  final path = raw.replaceFirst(RegExp(r'^/+'), '').replaceFirst(RegExp(r'^(uploads/)+', caseSensitive: false), '');
  final segs = path.split('/').where((e) => e.isNotEmpty).map(Uri.encodeComponent).join('/');
  if (segs.isEmpty) return null;
  return nxPhotoBase?.call('/uploads/$segs');
}

/// Photo of a person row from any API shape — `avatar` (chat users / peers / senders),
/// `imagename` (users), `avatar_url`, a nested `sender` / `user` — or, failing that,
/// one seen earlier for the same id ([nxUserPhotos]). Found photos are remembered by id
/// so later rows that only carry `user_id` (e.g. messages) can show them too.
String? nxPhotoOf(Map? u, {Object? id}) {
  final key = '${id ?? u?['user_id'] ?? u?['id'] ?? ''}';
  String? url;
  if (u != null) {
    for (final k in const ['avatar', 'imagename', 'avatar_url', 'sender_avatar']) {
      final v = u[k];
      if (v is String) {
        url = nxPhotoUrl(v);
        if (url != null) break;
      }
    }
    if (url == null) {
      for (final k in const ['sender', 'user', 'peer', 'actor']) {
        final n = u[k];
        if (n is Map && n != u) {
          url = nxPhotoOf(n);
          if (url != null) break;
        }
      }
    }
  }
  if (url != null) {
    if (key.isNotEmpty && key != 'null') nxUserPhotos[key] = url;
    return url;
  }
  return key.isEmpty ? null : nxUserPhotos[key];
}

/// [image] decoded at the size it is shown ([size] logical px × device pixel ratio) instead
/// of at the photo's full resolution — a 12-megapixel profile photo in a 46px circle was
/// decoded and kept in memory at full size.
ImageProvider nxSizedImage(BuildContext context, ImageProvider image, double size) {
  if (image is ResizeImage) return image;
  final px = (size * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0).clamp(1.0, 4.0)).round().clamp(16, 1024);
  return ResizeImage(image, width: px);
}

/// Avatar photo at [url]: kept on disk between launches (cached_network_image) and decoded
/// at its shown size (see [nxSizedImage]).
ImageProvider nxAvatarImage(BuildContext context, String url, double size) =>
    nxSizedImage(context, nxAvatarImageOverride?.call(url) ?? CachedNetworkImageProvider(url), size);

/// Tests / screenshots: serve avatar photos without the network.
@visibleForTesting
ImageProvider Function(String url)? nxAvatarImageOverride;

class NxAvatar extends StatelessWidget {
  const NxAvatar({
    super.key,
    required this.label,
    this.size = 44,
    this.imageUrl,
    this.userId,
  });

  final String label;
  final double size;

  /// Profile photo; the initials stay underneath while it loads or if it fails.
  final String? imageUrl;

  /// Falls back to the photo seen earlier for this user ([nxUserPhotos]).
  final Object? userId;

  @override
  Widget build(BuildContext context) {
    final bg = nxAvatarColor(label);
    final raw = imageUrl;
    final url = (raw != null && raw.startsWith('http') ? raw : nxPhotoUrl(raw)) ??
        (userId == null ? null : nxUserPhotos['$userId']);
    // Dark mode: the tint is deeper and the initials lighter, so they read.
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = dark ? Color.lerp(bg, Colors.white, 0.45)! : bg;
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: bg.withValues(alpha: dark ? 0.26 : 0.18),
      foregroundImage: url != null && url.startsWith('http') ? nxAvatarImage(context, url, size) : null,
      onForegroundImageError: url != null && url.startsWith('http') ? (_, __) {} : null,
      child: Text(
        tr(entityInitials(label)),
        style: TextStyle(
          color: fg,
          fontWeight: FontWeight.w700,
          fontSize: size * 0.34,
        ),
      ),
    );
  }
}
