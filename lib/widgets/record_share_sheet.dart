import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../core/i18n.dart';
import 'app_bottom_sheet.dart';
import 'nx_icons.dart';

/// "แชร์ลิงก์": the record's web link with copy and share-to-app.
Future<void> showRecordShareSheet(BuildContext context, {required String title, required String subtitle, required String url}) {
  return showAppBottomSheet<void>(
    context: context,
    title: tr('แชร์ลิงก์'),
    child: _ShareSheet(title: title, subtitle: subtitle, url: url),
  );
}

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({required this.title, required this.subtitle, required this.url});
  final String title;
  final String subtitle;
  final String url;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.url));
    HapticFeedback.lightImpact();
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(key: const ValueKey('share-sheet'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(NxI.link, color: cs.primary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
              if (widget.subtitle.isNotEmpty) Text(widget.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 4),
              Text(widget.url, key: const ValueKey('share-url'), maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.primary)),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 8),
      Text(tr('คนที่เปิดได้ต้องมีสิทธิ์ดูรายการนี้ใน NEXTX'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const ValueKey('share-copy'),
            onPressed: _copy,
            icon: Icon(_copied ? NxI.check : NxI.copySimple, size: 18),
            label: Text(tr(_copied ? 'คัดลอกแล้ว' : 'คัดลอกลิงก์')),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton.icon(
            key: const ValueKey('share-send'),
            onPressed: () async {
              final box = context.findRenderObject() as RenderBox?;
              await Share.share(
                '${widget.title}\n${widget.url}',
                subject: widget.title,
                sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
              );
            },
            icon: const Icon(NxI.shareNetwork, size: 18),
            label: Text(tr('ส่งต่อ')),
          ),
        ),
      ]),
    ]);
  }
}
