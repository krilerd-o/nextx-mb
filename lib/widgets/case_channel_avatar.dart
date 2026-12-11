import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_500.dart';

import '../core/i18n.dart';

/// Where a case came in (`case_received_on`, Mailbox as fallback), as the
/// web's `CaseIntakeChannelIcon`: one key per channel, unknown values → `unknown`.
String normalizeCaseChannel(Object? channel, [Object? sourceSystem]) {
  final raw = '${channel ?? ''}'.trim();
  if (raw.isEmpty || raw == 'null') {
    return '${sourceSystem ?? ''}'.trim().toLowerCase() == 'mailbox' ? 'email' : 'unknown';
  }
  const alias = {
    'telephone': 'telephone',
    'phone': 'telephone',
    'tel': 'telephone',
    'โทรศัพท์': 'telephone',
    'line': 'line',
    'facebook': 'facebook',
    'fb': 'facebook',
    'e-mail': 'email',
    'email': 'email',
    'mail': 'email',
    'mailbox': 'email',
    'อีเมล': 'email',
    'website': 'website',
    'web': 'website',
    'เว็บไซต์': 'website',
    'ร้านค้า': 'store',
    'store': 'store',
    'shop': 'store',
    'ผู้แทน/เจ้าหน้าที่': 'rep',
    'ผู้แทน': 'rep',
    'representative': 'rep',
    'staff': 'rep',
    'agent': 'rep',
    'slack': 'slack',
    'อื่นๆ ระบุได้': 'other',
    'อื่นๆ': 'other',
    'other': 'other',
    'others': 'other',
  };
  final exact = alias[raw.toLowerCase()] ?? alias[raw];
  if (exact != null) return exact;
  // Variants such as "LINE OA", "Facebook Messenger", "โทรเข้า Call center".
  final l = raw.toLowerCase();
  if (l.contains('line')) return 'line';
  if (l.contains('facebook') || l.contains('messenger')) return 'facebook';
  if (l.contains('mail') || l.contains('อีเมล')) return 'email';
  if (l.contains('phone') || l.contains('โทร') || l.contains('call')) return 'telephone';
  if (l.contains('web') || l.contains('เว็บ')) return 'website';
  if (l.contains('slack')) return 'slack';
  return 'unknown';
}

/// The channel's name for the tooltip (the raw value for unknown ones).
String caseChannelLabel(Object? channel, [Object? sourceSystem]) {
  final raw = '${channel ?? ''}'.trim();
  return switch (normalizeCaseChannel(channel, sourceSystem)) {
    'telephone' => 'Telephone',
    'line' => 'Line',
    'facebook' => 'Facebook',
    'email' => 'E-mail',
    'website' => 'Website',
    'store' => tr('ร้านค้า'),
    'rep' => tr('ผู้แทน/เจ้าหน้าที่'),
    'slack' => 'Slack',
    'other' => tr('อื่นๆ ระบุได้'),
    _ => raw.isEmpty || raw == 'null' ? tr('ช่องทางอื่น') : raw,
  };
}

/// (background, foreground) per channel, light and dark like the web.
(Color, Color) _tone(String key, bool dark) => switch (key) {
      'telephone' => dark ? (const Color(0xFF053B2C), const Color(0xFF6EE7B7)) : (const Color(0xFFD1FAE5), const Color(0xFF047857)),
      'line' => (const Color(0xFF22C55E), Colors.white),
      'facebook' => (const Color(0xFF2563EB), Colors.white),
      'email' => dark ? (const Color(0xFF0B3550), const Color(0xFF7DD3FC)) : (const Color(0xFFE0F2FE), const Color(0xFF0369A1)),
      'website' => dark ? (const Color(0xFF2E1065), const Color(0xFFC4B5FD)) : (const Color(0xFFEDE9FE), const Color(0xFF6D28D9)),
      'store' => dark ? (const Color(0xFF451A03), const Color(0xFFFDE68A)) : (const Color(0xFFFEF3C7), const Color(0xFF92400E)),
      'rep' => dark ? (const Color(0xFF1E1B4B), const Color(0xFFA5B4FC)) : (const Color(0xFFE0E7FF), const Color(0xFF4338CA)),
      'slack' => (const Color(0xFF581C87), Colors.white),
      'other' => dark ? (const Color(0xFF334155), const Color(0xFFE2E8F0)) : (const Color(0xFFF1F5F9), const Color(0xFF475569)),
      _ => dark ? (const Color(0xFF334155), const Color(0xFFCBD5E1)) : (const Color(0xFFF1F5F9), const Color(0xFF64748B)),
    };

IconData _icon(String key) => switch (key) {
      'telephone' => LucideIcons500.phone,
      'email' => LucideIcons500.mail,
      'website' => LucideIcons500.globe,
      'store' => LucideIcons500.store,
      'rep' => LucideIcons500.userRound,
      'slack' => LucideIcons500.hash,
      'other' => LucideIcons500.inbox,
      _ => LucideIcons500.layers,
    };

/// Round avatar of the case's intake channel (case page head).
class CaseChannelAvatar extends StatelessWidget {
  const CaseChannelAvatar({super.key, required this.channel, this.sourceSystem, this.size = 72});
  final Object? channel;
  final Object? sourceSystem;
  final double size;

  @override
  Widget build(BuildContext context) {
    final key = normalizeCaseChannel(channel, sourceSystem);
    final (bg, fg) = _tone(key, Theme.of(context).brightness == Brightness.dark);
    final glyph = size * 0.46;
    final Widget mark = switch (key) {
      'line' => Image.asset('assets/line_brand_icon.png', width: size * 0.62, height: size * 0.62, fit: BoxFit.contain),
      'facebook' => CustomPaint(size: Size.square(glyph * 1.15), painter: _FacebookMark(fg)),
      _ => Icon(_icon(key), size: glyph, color: fg),
    };
    final label = caseChannelLabel(channel, sourceSystem);
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        child: Container(
          key: ValueKey('case-channel-$key'),
          width: size,
          height: size,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: mark,
        ),
      ),
    );
  }
}

/// The web's Facebook "f" (24×24 path).
class _FacebookMark extends CustomPainter {
  _FacebookMark(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final p = Path()
      ..moveTo(14, 8.2)
      ..lineTo(16.2, 8.2)
      ..lineTo(16.2, 5.1)
      ..cubicTo(15.8, 5.0, 14.6, 4.9, 13.2, 4.9)
      ..cubicTo(10.2, 4.9, 8.2, 6.7, 8.2, 10.1)
      ..lineTo(8.2, 13)
      ..lineTo(5.8, 13)
      ..lineTo(5.8, 16.4)
      ..lineTo(8.2, 16.4)
      ..lineTo(8.2, 24)
      ..lineTo(11.7, 24)
      ..lineTo(11.7, 16.4)
      ..lineTo(14.4, 16.4)
      ..lineTo(14.8, 13)
      ..lineTo(11.7, 13)
      ..lineTo(11.7, 10.6)
      ..cubicTo(11.7, 9.6, 12.0, 8.8, 13.6, 8.8)
      ..close();
    canvas.save();
    canvas.scale(s);
    canvas.drawPath(p, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FacebookMark old) => old.color != color;
}
