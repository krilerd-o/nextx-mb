import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/i18n.dart';
import 'nx_icons.dart';

/// Opens a web link outside the app (tests replace it).
Future<bool> Function(Uri uri) scanLinkLauncher = (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

/// A scanned QR that is not a server / sign-in code: show what it holds —
/// a web link (open in browser / copy) or plain text (copy) — instead of a
/// dead-end error. Returns true when the user wants to scan again.
Future<bool> showScanResultSheet(BuildContext context, {required String raw, Uri? link, String? note}) async {
  final again = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _ScanResultBody(raw: raw, link: link, note: note),
  );
  return again ?? false;
}

class _ScanResultBody extends StatelessWidget {
  const _ScanResultBody({required this.raw, this.link, this.note});
  final String raw;
  final Uri? link;

  /// Why it is not a server (e.g. could not connect); defaults by kind.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isLink = link != null;
    return Padding(
      key: const ValueKey('scan-link-sheet'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(14)),
              child: Icon(isLink ? NxI.link : NxI.textT, color: cs.onPrimaryContainer),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr(isLink ? 'ลิงก์เว็บ' : 'ข้อความใน QR'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(
                  tr(note ?? (isLink ? 'QR นี้เป็นลิงก์เว็บทั่วไป ไม่ใช่ระบบ MOAI NEXT' : 'QR นี้ไม่ใช่ลิงก์เซิร์ฟเวอร์หรือ QR เข้าสู่ระบบ')),
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          Container(
            key: const ValueKey('scan-link-text'),
            padding: const EdgeInsets.all(12),
            constraints: const BoxConstraints(maxHeight: 160),
            decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
            child: SingleChildScrollView(
              child: SelectableText(raw, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurface, decoration: isLink ? TextDecoration.underline : null)),
            ),
          ),
          const SizedBox(height: 16),
          if (isLink) ...[
            FilledButton.icon(
              key: const ValueKey('scan-link-open'),
              onPressed: () async {
                await scanLinkLauncher(link!);
                if (context.mounted) Navigator.pop(context, false);
              },
              icon: const Icon(NxI.arrowSquareOut, size: 18),
              label: Text(tr('เปิดในเบราว์เซอร์')),
            ),
            const SizedBox(height: 8),
          ],
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('scan-link-copy'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: raw));
                  if (!context.mounted) return;
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('คัดลอกแล้ว'))));
                },
                icon: const Icon(NxI.copySimple, size: 18),
                label: Text(tr('คัดลอก')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('scan-link-rescan'),
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(NxI.qrCode, size: 18),
                label: Text(tr('สแกนใหม่')),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}
