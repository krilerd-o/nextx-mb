import 'package:flutter/material.dart';

import '../../../core/i18n.dart';
import '../../../widgets/app_bottom_sheet.dart';
import '../../../widgets/nx_icons.dart';

/// What the user picked in the room header's "more" (⋮) sheet.
enum ChatRoomMoreAction { voiceCall, videoCall, aiSummary, customer, pins, mute, info }

/// Which entries the room header's "more" sheet shows. The header keeps only
/// search + ⋮ so the channel name has room; everything else lives here.
class ChatRoomMoreOptions {
  const ChatRoomMoreOptions({
    this.canCall = false,
    this.canAiSummary = false,
    this.canCustomer = false,
    this.pinCount = 0,
    this.canMute = false,
    this.muted = false,
    this.canInfo = false,
    this.isDm = false,
  });

  final bool canCall;
  final bool canAiSummary;
  final bool canCustomer;
  final int pinCount;
  final bool canMute;
  final bool muted;
  final bool canInfo;
  final bool isDm;

  bool get isEmpty => !canCall && !canAiSummary && !canCustomer && pinCount == 0 && !canMute && !canInfo;
}

Future<ChatRoomMoreAction?> showChatRoomMoreSheet(BuildContext context, ChatRoomMoreOptions o) {
  return showAppBottomSheet<ChatRoomMoreAction>(
    context: context,
    title: 'เพิ่มเติม',
    child: _ChatRoomMoreBody(o: o),
  );
}

class _ChatRoomMoreBody extends StatelessWidget {
  const _ChatRoomMoreBody({required this.o});
  final ChatRoomMoreOptions o;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    void pick(ChatRoomMoreAction a) => Navigator.pop(context, a);

    Widget quick(ChatRoomMoreAction a, IconData icon, String label) => Expanded(
          child: Material(
            color: cs.primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              key: ValueKey('chat-more-${a.name}'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => pick(a),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, color: cs.primary, size: 24),
                  const SizedBox(height: 6),
                  Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge?.copyWith(color: cs.primary, fontWeight: FontWeight.w600)),
                ]),
              ),
            ),
          ),
        );

    Widget item(ChatRoomMoreAction a, IconData icon, String label, {String? sub, Color? iconColor, Widget? trailing}) => ListTile(
          key: ValueKey('chat-more-${a.name}'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: (iconColor ?? cs.onSurfaceVariant).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, size: 20, color: iconColor ?? cs.onSurfaceVariant),
          ),
          title: Text(tr(label), style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
          subtitle: sub == null ? null : Text(tr(sub), maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: trailing ?? Icon(NxI.caretRight, size: 18, color: cs.onSurfaceVariant),
          onTap: () => pick(a),
        );

    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (o.canCall) ...[
        Row(children: [
          quick(ChatRoomMoreAction.voiceCall, NxI.phone, 'โทรด้วยเสียง'),
          const SizedBox(width: 10),
          quick(ChatRoomMoreAction.videoCall, NxI.videoCamera, 'วิดีโอคอล'),
        ]),
        const SizedBox(height: 8),
      ],
      if (o.canAiSummary) item(ChatRoomMoreAction.aiSummary, NxI.sparkle, 'ไอแซคสรุปแชท', sub: 'สรุปบทสนทนาล่าสุดในห้องนี้', iconColor: const Color(0xFF7C3AED)),
      if (o.canCustomer) item(ChatRoomMoreAction.customer, NxI.briefcase, 'ลูกค้าและเคส', sub: 'ผูกลูกค้า ดูและสร้างเคสจากห้องนี้', iconColor: cs.primary),
      if (o.pinCount > 0) item(ChatRoomMoreAction.pins, NxI.pushPin, 'ข้อความที่ปักหมุด', sub: '${o.pinCount} ข้อความ'),
      if (o.canMute)
        item(
          ChatRoomMoreAction.mute,
          o.muted ? NxI.bell : NxI.bellSlash,
          o.muted ? 'เปิดเสียงแจ้งเตือน' : 'ปิดเสียงแจ้งเตือน',
          sub: o.muted ? 'ตอนนี้ปิดเสียงอยู่' : 'ยังแจ้งเมื่อมีคน @ถึงคุณ',
          trailing: const SizedBox.shrink(),
        ),
      if (o.canInfo) item(ChatRoomMoreAction.info, NxI.info, o.isDm ? 'ข้อมูลการสนทนา' : 'ข้อมูลช่องและสมาชิก', sub: o.isDm ? null : 'สมาชิก ไฟล์ ลิงก์ และการตั้งค่าช่อง'),
    ]);
  }
}
