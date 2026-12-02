import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// Board icon keys chosen in the web's board settings → the symbol the web shows
/// (NEXTX `utils/boardBranding.js` BOARD_ICON_EMOJI).
const Map<String, String> kBoardIconEmoji = {
  'board': '▦',
  'rocket': '🚀',
  'folder': '📁',
  'star': '⭐',
  'flag': '🚩',
  'lightning': '⚡',
  'chart': '📊',
  'users': '👥',
};

/// Colour emoji fonts to try for board symbols (the system picks one when none is listed).
const kEmojiFallback = ['Noto Color Emoji', 'Apple Color Emoji', 'Segoe UI Emoji'];

/// Symbol for a board `icon` value: a known key, an emoji typed by hand, or null.
String? boardIconEmoji(dynamic icon) {
  final k = '${icon ?? ''}'.trim();
  if (k.isEmpty || k == 'null') return null;
  if (k.startsWith('ea:')) return '🐾';
  final known = kBoardIconEmoji[k];
  if (known != null) return known;
  // Plain keys we don't know (e.g. "custom") are not symbols; short text is.
  return k.runes.length <= 2 ? k : null;
}

/// Board colour (`#RRGGBB`), or [fallback].
Color boardColor(dynamic hex, Color fallback) {
  final h = '${hex ?? ''}'.replaceAll('#', '').trim();
  final v = int.tryParse(h, radix: 16);
  if (h.length == 6 && v != null) return Color(0xFF000000 | v);
  if (h.length == 3 && v != null) {
    final r = h[0] * 2, g = h[1] * 2, b = h[2] * 2;
    return Color(0xFF000000 | int.parse('$r$g$b', radix: 16));
  }
  return fallback;
}

/// Absolute cover URL of a board (`image_url`), or null. [resolve] is the API client's
/// `absoluteUrl` (paths like `/uploads/boards/…` get the server address).
String? boardImageUrl(Map<String, dynamic> board, String Function(String) resolve) {
  final s = '${board['image_url'] ?? ''}'.trim();
  if (s.isEmpty || s == 'null') return null;
  return resolve(s);
}

/// Board picture like the web's `BoardNavMark` / `BoardHubVisual`: the cover image,
/// else the icon symbol on the board colour, else the first letter.
class WsBoardMark extends StatelessWidget {
  const WsBoardMark({super.key, required this.board, required this.resolve, this.size = 40, this.radius = 12});

  final Map<String, dynamic> board;
  final String Function(String) resolve;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = boardColor(board['color'], cs.primary);
    final url = boardImageUrl(board, resolve);
    final emoji = boardIconEmoji(board['icon']);
    final name = '${board['name'] ?? ''}'.trim();
    final letter = name.isEmpty ? '?' : String.fromCharCodes(name.runes.take(1)).toUpperCase();
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(radius)),
      child: emoji != null
          ? Text(emoji, style: TextStyle(fontSize: size * 0.5, color: color, height: 1.1, fontFamilyFallback: kEmojiFallback))
          : Text(letter, style: TextStyle(fontSize: size * 0.42, fontWeight: FontWeight.w800, color: color)),
    );
    if (url == null || !url.startsWith('http')) return fallback;
    final px = (size * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 2)).round();
    return ClipRRect(
      key: const ValueKey('ws-board-cover'),
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: Image(
          image: ResizeImage(CachedNetworkImageProvider(url), width: px.clamp(16, 1024)),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback,
          frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : fallback,
        ),
      ),
    );
  }
}

/// Wide cover banner (grid cards, board header) — the image, or a soft gradient of the
/// board colour with the icon.
class WsBoardCover extends StatelessWidget {
  const WsBoardCover({super.key, required this.board, required this.resolve, this.height = 88, this.radius = 16});

  final Map<String, dynamic> board;
  final String Function(String) resolve;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = boardColor(board['color'], cs.primary);
    final url = boardImageUrl(board, resolve);
    final emoji = boardIconEmoji(board['icon']);
    final placeholder = Container(
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
        gradient: LinearGradient(
          colors: [color.withValues(alpha: 0.30), color.withValues(alpha: 0.10)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Text(emoji ?? '▦', style: TextStyle(fontSize: height * 0.36, color: color, fontFamilyFallback: kEmojiFallback)),
    );
    if (url == null || !url.startsWith('http')) return placeholder;
    return ClipRRect(
      key: const ValueKey('ws-board-cover-wide'),
      borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Image(
          image: CachedNetworkImageProvider(url),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => placeholder,
          frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : placeholder,
        ),
      ),
    );
  }
}
