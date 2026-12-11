import 'package:flutter/material.dart';

import '../../../core/i18n.dart';
import '../../../widgets/nx_icons.dart';

/// Notification levels of a room for me (`PATCH /api/chat/rooms/:id/me {notify_level}`).
const chatNotifyLevels = <({String key, String label})>[
  (key: 'all', label: 'ทุกข้อความ'),
  (key: 'mentions', label: 'เฉพาะเมื่อถูกกล่าวถึง'),
  (key: 'none', label: 'ไม่แจ้งเตือน'),
];

/// The room's level (`all` when the server sends none or an unknown one).
String chatNotifyLevelOf(Map<String, dynamic> room) {
  final v = '${room['notify_level'] ?? ''}';
  return chatNotifyLevels.any((l) => l.key == v) ? v : 'all';
}

String chatNotifyLevelLabel(String key) => chatNotifyLevels.firstWhere((l) => l.key == key, orElse: () => chatNotifyLevels.first).label;

/// All / mentions / nothing. Null = cancelled.
Future<String?> showChatNotifyLevelSheet(BuildContext context, String current) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(alignment: Alignment.centerLeft, child: Text(tr('แจ้งเตือนเมื่อ'), style: Theme.of(ctx).textTheme.titleMedium)),
          ),
          for (final l in chatNotifyLevels)
            ListTile(
              key: ValueKey('chat-notify-${l.key}'),
              leading: Icon(l.key == 'none' ? NxI.bellSlash : (l.key == 'mentions' ? NxI.at : NxI.bell)),
              title: Text(tr(l.label)),
              trailing: l.key == current ? Icon(NxI.check, color: cs.primary) : null,
              selected: l.key == current,
              onTap: () => Navigator.pop(ctx, l.key),
            ),
        ]),
      );
    },
  );
}
