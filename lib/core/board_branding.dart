import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../widgets/nx_icons.dart';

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
      child: emoji == kBoardIconEmoji['board']
          ? Icon(NxI.kanban, size: size * 0.5, color: color)
          : emoji != null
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

/// One board picture filling its box, like the web's `BoardHubVisual`: the cover image,
/// else the chosen icon on a soft gradient of the board colour, else the first letter.
/// (Only one picture per card — no second mark on top.)
class WsBoardVisual extends StatelessWidget {
  const WsBoardVisual({super.key, required this.board, required this.resolve});

  final Map<String, dynamic> board;
  final String Function(String) resolve;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final color = boardColor(board['color'], cs.primary);
    final url = boardImageUrl(board, resolve);
    final emoji = boardIconEmoji(board['icon']);
    final name = '${board['name'] ?? board['code'] ?? ''}'.trim();
    final letter = name.isEmpty ? '?' : String.fromCharCodes(name.runes.take(1)).toUpperCase();
    final placeholder = LayoutBuilder(builder: (context, c) {
      final side = c.biggest.shortestSide.isFinite ? c.biggest.shortestSide : 120.0;
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? [Color.lerp(cs.surfaceContainerHighest, color, 0.22)!, cs.surfaceContainerHigh]
                : [Color.lerp(Colors.white, color, 0.16)!, Color.lerp(Colors.white, color, 0.05)!],
          ),
        ),
        child: Center(
          // "board" (▦) is not in emoji fonts — draw the Kanban icon instead.
          child: emoji == kBoardIconEmoji['board']
              ? Icon(NxI.kanban, size: side * 0.32, color: color)
              : emoji != null
              ? Text(
                  emoji,
                  style: TextStyle(
                    fontSize: side * 0.36,
                    color: color,
                    height: 1.1,
                    fontFamilyFallback: kEmojiFallback,
                    shadows: [Shadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 10, offset: const Offset(0, 4))],
                  ),
                )
              : Text(letter, style: TextStyle(fontSize: side * 0.34, fontWeight: FontWeight.w800, color: color.withValues(alpha: 0.85))),
        ),
      );
    });
    if (url == null || !url.startsWith('http')) return SizedBox.expand(child: placeholder);
    return SizedBox.expand(
      child: Image(
        key: const ValueKey('ws-board-cover-wide'),
        image: CachedNetworkImageProvider(url),
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => placeholder,
        frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : placeholder,
      ),
    );
  }
}

/// Shrinks a little while pressed — a light, modern touch for cards.
class WsPressScale extends StatefulWidget {
  const WsPressScale({super.key, required this.child});
  final Widget child;

  @override
  State<WsPressScale> createState() => _WsPressScaleState();
}

class _WsPressScaleState extends State<WsPressScale> {
  bool _down = false;

  // The card can leave the tree mid-press (dragged to another column, list rebuilt).
  void _set(bool v) {
    if (mounted && v != _down) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) => _set(true),
        onPointerUp: (_) => _set(false),
        onPointerCancel: (_) => _set(false),
        child: AnimatedScale(scale: _down ? 0.97 : 1, duration: const Duration(milliseconds: 120), curve: Curves.easeOut, child: widget.child),
      );
}
