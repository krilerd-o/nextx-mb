// ยืนยันลบแอปในเมนู "ระบบอื่น" — เหมือนเว็บ (AppLauncherDeleteDialog.jsx)
//   ไอคอนจริง + ป้ายลบสีแดง, บอกผลกระทบตามประเภท
//   แอปของบริษัทที่ยังไม่ซ่อน: มีปุ่ม "ซ่อนแทน" (ซ่อนเฉพาะตัวเอง คนอื่นยังเห็น)
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import '../../core/i18n.dart';
import 'app_launcher_icon.dart';
import 'app_launcher_model.dart';

enum LauncherDeleteChoice { delete, hide }

Future<LauncherDeleteChoice?> showLauncherDeleteSheet(BuildContext context, AppLauncherItem item, {bool allowHide = true}) {
  return showModalBottomSheet<LauncherDeleteChoice>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (c) => _DeleteSheet(item: item, allowHide: allowHide && item.isCompany && !item.hidden),
  );
}

class _DeleteSheet extends StatelessWidget {
  const _DeleteSheet({required this.item, required this.allowHide});
  final AppLauncherItem item;
  final bool allowHide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final red = Colors.red.shade600;
    return SafeArea(
      child: Padding(
        key: const ValueKey('app-launcher-delete-sheet'),
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(
            child: Stack(clipBehavior: Clip.none, children: [
              LauncherIconShadow(radius: 18, child: AppLauncherIcon(item: item, size: 64)),
              Positioned(
                right: -6,
                bottom: -6,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(color: red, shape: BoxShape.circle, border: Border.all(color: theme.scaffoldBackgroundColor, width: 3)),
                  child: const Icon(LucideIcons300.trash2, size: 14, color: Colors.white),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          Text(tr('ลบแอปนี้?'), textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(item.name, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
          const SizedBox(height: 2),
          LauncherScopeLine(item: item, center: true),
          const SizedBox(height: 14),
          Text(
            tr(item.isCompany ? 'ทุกคนในบริษัทจะไม่เห็นแอปนี้อีก และย้อนกลับไม่ได้' : 'แอปนี้จะหายจากรายการของคุณ และย้อนกลับไม่ได้'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (allowHide) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12)),
              child: Text(
                tr('ถ้าแค่ไม่อยากเห็นเอง กด “ซ่อนแทน” — คนอื่นยังเห็นตามเดิม'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const ValueKey('app-launcher-confirm-delete'),
            style: FilledButton.styleFrom(backgroundColor: red, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.pop(context, LauncherDeleteChoice.delete),
            icon: const Icon(LucideIcons300.trash2, size: 18),
            label: Text(tr('ลบ')),
          ),
          if (allowHide) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('app-launcher-hide-instead'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.pop(context, LauncherDeleteChoice.hide),
              icon: const Icon(LucideIcons300.eyeOff, size: 18),
              label: Text(tr('ซ่อนแทน')),
            ),
          ],
          const SizedBox(height: 4),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
            onPressed: () => Navigator.pop(context),
            child: Text(tr('ยกเลิก')),
          ),
        ]),
      ),
    );
  }
}

/// เงานุ่ม ๆ ใต้ไอคอน (เหมือน tile บนเว็บ)
class LauncherIconShadow extends StatelessWidget {
  const LauncherIconShadow({super.key, required this.child, this.radius = 16});
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.45 : 0.16), blurRadius: 14, spreadRadius: -6, offset: const Offset(0, 7)),
        ],
      ),
      child: child,
    );
  }
}

/// "🏢 บริษัท · โดเมน" / "👤 ของฉัน · โดเมน"
class LauncherScopeLine extends StatelessWidget {
  const LauncherScopeLine({super.key, required this.item, this.center = false, this.color});
  final AppLauncherItem item;
  final bool center;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = color ?? theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.bodySmall?.copyWith(color: c);
    final host = launcherHost(item.url);
    return Row(
      mainAxisSize: center ? MainAxisSize.min : MainAxisSize.max,
      mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start,
      children: [
        Icon(item.isCompany ? LucideIcons300.building2 : LucideIcons300.user, size: 13, color: c),
        const SizedBox(width: 3),
        Text(tr(item.isCompany ? 'บริษัท' : 'ของฉัน'), style: style),
        if (host.isNotEmpty) ...[
          Text('  ·  ', style: style),
          Flexible(child: Text(host, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
        ],
      ],
    );
  }
}
