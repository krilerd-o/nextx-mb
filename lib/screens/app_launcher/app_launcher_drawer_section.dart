// ส่วน "ระบบอื่น" ในเมนูโปรไฟล์ — ตาราง 4 คอลัมน์ (แอปที่ไม่ซ่อน) + ช่อง "ทั้งหมด" เปิดหน้าจัดการ
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import 'app_launcher_model.dart';
import 'app_launcher_screen.dart';

class AppLauncherDrawerSection extends StatefulWidget {
  const AppLauncherDrawerSection({super.key, required this.onOpenItem, required this.onOpenAll});

  /// ปิด drawer แล้วเปิดแอป
  final void Function(AppLauncherItem item) onOpenItem;

  /// ปิด drawer แล้วเปิดหน้า "ระบบอื่น"
  final VoidCallback onOpenAll;

  @override
  State<AppLauncherDrawerSection> createState() => _AppLauncherDrawerSectionState();
}

class _AppLauncherDrawerSectionState extends State<AppLauncherDrawerSection> {
  static const _max = 7; // + ช่อง "ทั้งหมด" = 2 แถว
  AppLauncherData? _data;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final j = await context.read<AppConfig>().apiClient.getAppLauncher();
      if (mounted) setState(() => _data = AppLauncherData.fromJson(j));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // มีแอปมากกว่าช่องที่แสดง → ที่ใช้ล่าสุดขึ้นก่อน (ที่เหลือตามลำดับของผู้ใช้)
    final all = _data?.visible ?? const <AppLauncherItem>[];
    final recent = all.length > _max ? _data!.recentItems(max: _max) : const <AppLauncherItem>[];
    final items = [...recent, ...all.where((i) => !recent.contains(i))].take(_max).toList();
    if (_failed && _data == null) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('drawer-app-launcher'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
          child: Text(
            tr('ระบบอื่น'),
            style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700, letterSpacing: 0.2),
          ),
        ),
        Container(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6))),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: _data == null
              ? const SizedBox(height: 84, child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
              : LauncherGrid(
                  children: [
                    for (final it in items) AppLauncherTile(item: it, size: 44, onTap: () => widget.onOpenItem(it)),
                    InkWell(
                      key: const ValueKey('drawer-app-launcher-all'),
                      onTap: widget.onOpenAll,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
                            child: Icon(LucideIcons300.grip, color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 6),
                          Text(tr('ทั้งหมด / แก้ไข'), maxLines: 2, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(height: 1.2)),
                        ]),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
