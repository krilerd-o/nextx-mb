import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/device_widgets/device_widget_sync.dart';
import '../../core/home_layout.dart';
import '../../core/i18n.dart';
import '../../widgets/app_bottom_sheet.dart';
import 'home_widgets.dart';

/// Home sections offered as widgets on the phone's home screen (+ every Home chart through "กราฟ NEXTX").
const kDeviceWidgetSections = ['today', 'ai', 'work', 'pending', 'quick', 'recent', 'sales', 'cases', 'stats', 'birthdays', 'upcoming'];

/// "วิดเจ็ตบนหน้าจอโทรศัพท์": how to add NEXTX widgets to the phone's home screen
/// (Android: one tap → the launcher's "add" dialog; iOS: steps).
Future<void> showDeviceWidgetHelp(BuildContext context, {DeviceWidgetSync? sync, bool? isIos}) async {
  final s = sync ?? DeviceWidgetSync.instance;
  final canPin = await s.canPin();
  if (!context.mounted) return;
  await showAppBottomSheet<void>(
    context: context,
    title: tr('วิดเจ็ตบนหน้าจอโทรศัพท์'),
    child: _DeviceWidgetHelp(sync: s, canPin: canPin, ios: isIos ?? defaultTargetPlatform == TargetPlatform.iOS),
  );
}

class _DeviceWidgetHelp extends StatelessWidget {
  const _DeviceWidgetHelp({required this.sync, required this.canPin, required this.ios});
  final DeviceWidgetSync sync;
  final bool canPin;
  final bool ios;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final session = context.select((AppConfig c) => c.session);
    final ids = kDeviceWidgetSections.where((id) => homeWidgetAllowed(session, id)).toList();
    final charts = [for (final c in HomeLayout.charts) if (homeWidgetAllowed(session, c.id)) c];
    final steps = ios
        ? const [
            'กดค้างที่พื้นที่ว่างบนหน้าจอโฮม แล้วแตะ "แก้ไข" › "เพิ่มวิดเจ็ต"',
            'ค้นหา "MOAI NEXT" แล้วเลือกวิดเจ็ตที่ต้องการ',
            'แตะ "เพิ่มวิดเจ็ต" — ข้อมูลอัปเดตเองทุก ~30 นาที และทันทีเมื่อเปิดแอป',
          ]
        : const [
            'แตะ "เพิ่มลงหน้าจอ" ที่วิดเจ็ตด้านล่าง หรือกดค้างที่หน้าจอโฮม › วิดเจ็ต › MOAI NEXT',
            'ลากไปวางตำแหน่งที่ต้องการ ปรับขนาดได้',
            'ข้อมูลอัปเดตเองทุก 15 นาที และทันทีเมื่อเปิดแอป',
          ];
    return Column(
      key: const ValueKey('device-widget-help'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('เพิ่มวิดเจ็ต NEXTX บนหน้าจอโฮมของโทรศัพท์ ดูงาน นัดหมาย และลงเวลาได้โดยไม่ต้องเปิดแอป'),
            style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 14),
        for (final (i, step) in steps.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(radius: 11, backgroundColor: cs.primaryContainer, child: Text('${i + 1}', style: TextStyle(fontSize: 12, color: cs.onPrimaryContainer, fontWeight: FontWeight.w700))),
              const SizedBox(width: 10),
              Expanded(child: Text(tr(step), style: theme.textTheme.bodyMedium)),
            ]),
          ),
        Container(
          margin: const EdgeInsets.only(top: 6, bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: cs.primaryContainer.withValues(alpha: .45), borderRadius: BorderRadius.circular(12)),
          child: Text(
            tr(ios
                ? 'วิดเจ็ต "ลงเวลา": แตะปุ่มเข้างาน/ออกงาน แอปจะเปิดและลงเวลาให้ทันที แล้วปิดหน้าต่างเอง'
                : 'วิดเจ็ต "ลงเวลา": แตะปุ่มเข้างาน/ออกงานครั้งเดียว ลงเวลาได้เลยโดยไม่ต้องเปิดแอป'),
            style: theme.textTheme.bodySmall,
          ),
        ),
        for (final id in ids) _tile(context, id, id, HomeLayout.sections[id]?.$1 ?? id, HomeLayout.sections[id]?.$2 ?? ''),
        if (charts.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 2),
            child: Text(tr('กราฟ'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          ),
          Text(
            tr(ios
                ? 'เลือกวิดเจ็ต "กราฟ NEXTX" แล้วกดค้างที่วิดเจ็ต › "แก้ไขวิดเจ็ต" เพื่อเลือกกราฟและช่วงเวลา'
                : 'เลือกกราฟและช่วงเวลาได้ตอนเพิ่ม และแตะป้ายช่วงเวลาบนวิดเจ็ตเพื่อเปลี่ยนภายหลัง'),
            style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          for (final c in charts) _tile(context, c.id, '${c.id}:${c.defaultPeriod}', c.title, c.hint),
        ],
      ],
    );
  }

  Widget _tile(BuildContext context, String id, String pinId, String title, String hint) => ListTile(
        key: ValueKey('device-widget-$id'),
        contentPadding: EdgeInsets.zero,
        title: Text(tr(title), style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(tr(hint), maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: canPin
            ? FilledButton.tonal(
                key: ValueKey('device-widget-pin-$id'),
                onPressed: () async {
                  final ok = await sync.pin(pinId);
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('กดค้างที่หน้าจอโฮม › วิดเจ็ต › MOAI NEXT'))));
                  }
                },
                child: Text(tr('เพิ่มลงหน้าจอ')),
              )
            : null,
      );
}
