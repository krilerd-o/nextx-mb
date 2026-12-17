// ไอคอนแอปในเมนู "ระบบอื่น" — วาดตาม style เดียวกับเว็บ (AppLauncherIcon.jsx)
//   lucide (ชุดที่คัดไว้เหมือนเว็บ) | emoji | image (โหลดแยกตาม rev, แคชในหน่วยความจำ) | อักษรแรกของชื่อ
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import 'app_launcher_glyphs.dart';
import 'app_launcher_model.dart';

final Map<String, Future<Uint8List?>> _imageCache = {};

void rememberLauncherImage(int id, String rev, Uint8List bytes) {
  _imageCache['$id:$rev'] = Future.value(bytes);
}

Uint8List? decodeDataUrl(String url) {
  final i = url.indexOf('base64,');
  if (i < 0) return null;
  try {
    return base64Decode(url.substring(i + 7));
  } catch (_) {
    return null;
  }
}

class AppLauncherIcon extends StatelessWidget {
  const AppLauncherIcon({super.key, required this.item, this.size = 48, this.imageBytes});

  final AppLauncherItem item;
  final double size;

  /// รูปที่ยังไม่บันทึก (ตัวอย่างในฟอร์ม)
  final Uint8List? imageBytes;

  @override
  Widget build(BuildContext context) {
    final style = item.style;
    final bg = style['bg'] is Map ? Map<String, dynamic>.from(style['bg'] as Map) : const <String, dynamic>{};
    final from = hexColor(bg['from']) ?? const Color(0xFF4F46E5);
    final to = hexColor(bg['to']) ?? const Color(0xFF7C3AED);
    final solid = bg['mode'] == 'solid';
    final circle = style['shape'] == 'circle';
    final fg = hexColor(style['fg']) ?? Colors.white;
    final radius = circle ? BorderRadius.circular(size) : BorderRadius.circular(size * 0.26);
    final type = item.styleType;

    Widget fallback() {
      final lucide = type == 'lucide' ? launcherGlyph('${style['lucide']}') : null;
      if (lucide != null) return Icon(lucide, size: size * 0.5, color: fg);
      if (type == 'emoji' && '${style['emoji'] ?? ''}'.isNotEmpty) {
        return Text('${style['emoji']}', style: TextStyle(fontSize: size * 0.48, height: 1));
      }
      return Text(
        launcherInitial(item.name),
        style: TextStyle(fontSize: size * 0.42, color: fg, fontWeight: FontWeight.w700, height: 1),
      );
    }

    Widget box(Widget child, {bool image = false}) => Container(
          key: ValueKey('app-launcher-icon-${item.id}'),
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: radius,
            color: image ? null : (solid ? from : null),
            gradient: image || solid ? null : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [from, to]),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 4, offset: const Offset(0, 1))],
          ),
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.center,
          child: child,
        );

    if (type == 'image') {
      if (imageBytes != null) return box(Image.memory(imageBytes!, fit: BoxFit.cover, width: size, height: size), image: true);
      if (item.hasImage && item.id > 0) {
        final api = context.read<AppConfig>().apiClient;
        final key = '${item.id}:${item.rev}';
        final future = _imageCache.putIfAbsent(key, () async {
          try {
            return decodeDataUrl(await api.getAppLauncherImage(item.id));
          } catch (_) {
            _imageCache.remove(key);
            return null;
          }
        });
        return FutureBuilder<Uint8List?>(
          future: future,
          builder: (context, snap) {
            final b = snap.data;
            if (b == null) return box(snap.connectionState == ConnectionState.done ? fallback() : const SizedBox.shrink());
            return box(Image.memory(b, fit: BoxFit.cover, width: size, height: size, gaplessPlayback: true), image: true);
          },
        );
      }
    }
    return box(fallback());
  }
}

IconData? launcherGlyph(String name) => launcherLucideIcons[name];
