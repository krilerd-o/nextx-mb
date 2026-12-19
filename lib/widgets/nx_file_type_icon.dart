import 'package:flutter/material.dart';

import 'nx_icons.dart';

/// File kinds the icon tells apart (same groups as the web's FileTypeIcon).
String nxFileType(String name, [String? mime]) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  final m = (mime ?? '').toLowerCase();
  if (ext == 'pdf' || m.contains('pdf')) return 'pdf';
  if (const ['doc', 'docx', 'odt', 'rtf', 'pages'].contains(ext) || m.contains('word')) return 'word';
  if (const ['xls', 'xlsx', 'xlsm', 'csv', 'ods', 'numbers'].contains(ext) || m.contains('sheet') || m.contains('excel')) return 'excel';
  if (const ['ppt', 'pptx', 'odp', 'key'].contains(ext) || m.contains('presentation')) return 'slides';
  if (const ['zip', 'rar', '7z', 'tar', 'gz', 'tgz', 'bz2'].contains(ext) || m.contains('zip')) return 'archive';
  if (const ['mp4', 'mov', 'm4v', 'webm', 'mkv', 'avi', '3gp'].contains(ext) || m.startsWith('video/')) return 'video';
  if (const ['mp3', 'm4a', 'wav', 'ogg', 'aac', 'flac', 'opus'].contains(ext) || m.startsWith('audio/')) return 'audio';
  if (const ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'tif', 'tiff', 'bmp', 'svg', 'avif'].contains(ext) || m.startsWith('image/')) return 'image';
  if (const ['js', 'ts', 'tsx', 'jsx', 'dart', 'py', 'java', 'kt', 'swift', 'go', 'rs', 'php', 'rb', 'c', 'cpp', 'cs', 'sql', 'sh', 'json', 'yaml', 'yml', 'xml', 'html', 'css'].contains(ext)) {
    return 'code';
  }
  if (const ['txt', 'md', 'log'].contains(ext) || m.startsWith('text/')) return 'text';
  return 'file';
}

const _colors = <String, Color>{
  'pdf': Color(0xFFE5484D),
  'word': Color(0xFF2B6CE4),
  'excel': Color(0xFF1E9E5A),
  'slides': Color(0xFFE8710A),
  'archive': Color(0xFFC99A06),
  'video': Color(0xFF7C4DDB),
  'audio': Color(0xFFD9468F),
  'image': Color(0xFF0E9F9A),
  'code': Color(0xFF475569),
  'text': Color(0xFF64748B),
  'file': Color(0xFF64748B),
};

/// Colour of a file kind.
Color nxFileTypeColor(String type) => _colors[type] ?? _colors['file']!;

/// Thai / English label of a file kind for "type · size" lines.
String nxFileTypeLabel(String name, String? mime, {bool thai = true}) {
  final t = nxFileType(name, mime);
  const th = {'pdf': 'PDF', 'word': 'เอกสาร Word', 'excel': 'ตาราง Excel', 'slides': 'สไลด์', 'archive': 'ไฟล์บีบอัด', 'video': 'วิดีโอ', 'audio': 'เสียง', 'image': 'รูปภาพ', 'code': 'โค้ด', 'text': 'ข้อความ'};
  const en = {'pdf': 'PDF', 'word': 'Word document', 'excel': 'Excel sheet', 'slides': 'Slides', 'archive': 'Archive', 'video': 'Video', 'audio': 'Audio', 'image': 'Image', 'code': 'Code', 'text': 'Text'};
  return (thai ? th : en)[t] ?? (thai ? 'ไฟล์' : 'File');
}

IconData _glyph(String t) => switch (t) {
      'pdf' => NxI.filePdf,
      'word' => NxI.fileDoc,
      'excel' => NxI.fileXls,
      'slides' => NxI.linkSlides,
      'archive' => NxI.fileZip,
      'video' => NxI.videoCamera,
      'audio' => NxI.microphone,
      'image' => NxI.image,
      'code' => NxI.fileCode,
      'text' => NxI.fileText,
      _ => NxI.file,
    };

/// Modern file icon: a coloured page with a folded corner, a white glyph and the extension
/// (replaces the grey text badges; same look as the web).
class NxFileTypeIcon extends StatelessWidget {
  const NxFileTypeIcon({super.key, required this.name, this.mime, this.size = 36});
  final String name;
  final String? mime;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = nxFileType(name, mime);
    final c = nxFileTypeColor(t);
    final ext = name.contains('.') ? name.split('.').last.toUpperCase() : '';
    final w = size * 0.8;
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: SizedBox(
          width: w,
          height: size,
          child: CustomPaint(
            painter: _PagePainter(c),
            child: Padding(
              padding: EdgeInsets.only(top: size * 0.2),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(_glyph(t), size: size * 0.36, color: Colors.white),
                if (ext.isNotEmpty && ext.length <= 4)
                  Padding(
                    padding: EdgeInsets.only(top: size * 0.03),
                    child: Text(ext, maxLines: 1, style: TextStyle(color: Colors.white, fontSize: size * 0.2, fontWeight: FontWeight.w800, height: 1)),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _PagePainter extends CustomPainter {
  _PagePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final fold = s.width * 0.32;
    const r = 4.0;
    final page = Path()
      ..moveTo(r, 0)
      ..lineTo(s.width - fold, 0)
      ..lineTo(s.width, fold)
      ..lineTo(s.width, s.height - r)
      ..quadraticBezierTo(s.width, s.height, s.width - r, s.height)
      ..lineTo(r, s.height)
      ..quadraticBezierTo(0, s.height, 0, s.height - r)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..close();
    canvas.drawPath(page, Paint()..color = color);
    final corner = Path()
      ..moveTo(s.width - fold, 0)
      ..lineTo(s.width - fold, fold - 2)
      ..quadraticBezierTo(s.width - fold, fold, s.width - fold + 2, fold)
      ..lineTo(s.width, fold)
      ..close();
    canvas.drawPath(corner, Paint()..color = Colors.white.withValues(alpha: 0.45));
  }

  @override
  bool shouldRepaint(_PagePainter old) => old.color != color;
}
