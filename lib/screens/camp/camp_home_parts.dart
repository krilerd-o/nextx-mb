import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_overlay_panel.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../chat/home/chat_list_widgets.dart';
import '../comm_ai/chat_summary_sheet.dart';
import 'camp_channel.dart';
import 'camp_home_cards.dart';
import 'camp_sidebar_model.dart';

/// "สวัสดีตอนเช้า" … by the hour (Asia/Bangkok is the phone's clock here).
String campGreeting([DateTime? now]) {
  final h = (now ?? DateTime.now()).hour;
  if (h >= 5 && h < 12) return 'สวัสดีตอนเช้า';
  if (h >= 12 && h < 17) return 'สวัสดีตอนบ่าย';
  if (h >= 17 && h < 21) return 'สวัสดีตอนเย็น';
  return 'สวัสดี';
}

/// A Slack-style shortcut card: icon, name and a live count line
/// ("71 ใหม่"); tinted when there is something new.
class CampShortcutCard extends StatelessWidget {
  const CampShortcutCard({super.key, required this.icon, required this.label, required this.color, required this.onTap, this.sub, this.hot = false, this.dot = false});
  final IconData icon;
  final String label;
  final String? sub;
  final Color color;
  final VoidCallback onTap;

  /// Something new: tinted card, bold count.
  final bool hot;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final bg = hot ? Color.alphaBlend(color.withValues(alpha: dark ? 0.2 : 0.09), cs.surface) : cs.surface;
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: hot ? color.withValues(alpha: 0.35) : cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, size: 22, color: color),
                  if (dot)
                    Positioned(
                      right: -3,
                      top: -2,
                      child: Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: bg, width: 1.5))),
                    ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  if (sub != null)
                    Text(
                      tr(sub!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(color: hot ? color : cs.onSurfaceVariant, fontWeight: hot ? FontWeight.w700 : null),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "AI สรุปที่พลาดไป": up to 3 rooms with the most unread messages; a tap
/// opens the room's AI summary (comm-ai, same sheet as in the room).
class CampAiCatchUpCard extends StatelessWidget {
  const CampAiCatchUpCard({super.key, required this.rooms});
  final List<Map<String, dynamic>> rooms;

  static List<Map<String, dynamic>> pick(List<Map<String, dynamic>> rooms) {
    final l = [for (final r in rooms) if (chatUnread(r) >= 3 && r['muted'] != true) r]..sort((a, b) => chatUnread(b).compareTo(chatUnread(a)));
    return l.take(3).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final top = pick(rooms);
    if (top.isEmpty) return const SizedBox.shrink();
    const violet = Color(0xFF7C3AED);
    return Padding(
      key: const ValueKey('camp-ai-catchup'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(colors: [violet.withValues(alpha: 0.12), cs.primary.withValues(alpha: 0.06)]),
          border: Border.all(color: violet.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(NxI.sparkle, size: 18, color: violet),
              const SizedBox(width: 8),
              Expanded(child: Text(tr('AI สรุปที่พลาดไป'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
            ]),
            const SizedBox(height: 4),
            Text(tr('แตะห้องเพื่อให้ AI สรุปข้อความที่ยังไม่ได้อ่าน'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final r in top)
                ActionChip(
                  key: ValueKey('camp-ai-room-${r['id']}'),
                  avatar: const Icon(NxI.sparkle, size: 14, color: violet),
                  label: Text('${campRoomLabel(r)} · ${chatUnread(r)}'),
                  onPressed: () => showChatSummarySheet(context, roomId: '${r['id']}', roomName: campRoomLabel(r)),
                ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// ตามให้ทัน — every room with something new, mark read one by one or all,
/// and the AI summary card on top.
class CampCatchUpScreen extends StatelessWidget {
  const CampCatchUpScreen({super.key, required this.rooms, required this.mentionCounts, required this.onOpen, required this.onMarkRead, required this.onMarkAll, this.ai = false, this.me});
  final List<Map<String, dynamic>> rooms;
  final Map<String, int> mentionCounts;
  final void Function(Map<String, dynamic> room) onOpen;
  final Future<void> Function(Map<String, dynamic> room) onMarkRead;
  final Future<void> Function() onMarkAll;
  final bool ai;
  final String? me;

  @override
  Widget build(BuildContext context) {
    final c = campCatchUpRooms(rooms, mentionCounts: mentionCounts);
    return NxScrollScaffold(
      header: NxAppHeader(title: 'ตามให้ทัน', subtitle: c.total == 0 ? null : tr('${c.total} ห้องมีข้อความใหม่')),
      body: ListView(
        key: const ValueKey('camp-catchup-list'),
        padding: EdgeInsets.only(top: 8, bottom: 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          if (ai) CampAiCatchUpCard(rooms: rooms),
          if (c.total == 0)
            const CampEmptyState(icon: NxI.checks, title: 'อ่านครบทุกห้องแล้ว 🎉', text: 'ข้อความใหม่จะมาแสดงที่นี่')
          else
            CampCatchUpCard(
              rooms: rooms,
              mentionCounts: mentionCounts,
              me: me,
              onOpen: (r) {
                Navigator.of(context).pop();
                onOpen(r);
              },
              onMarkRead: (r) => onMarkRead(r),
              onMarkAll: () async {
                await onMarkAll();
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
        ],
      ),
    );
  }
}

/// A friendly empty page: icon in a soft circle, title, hint and an action.
class CampEmptyState extends StatelessWidget {
  const CampEmptyState({super.key, required this.icon, required this.title, this.text, this.action, this.onAction, this.actionKey});
  final IconData icon;
  final String title;
  final String? text;
  final String? action;
  final VoidCallback? onAction;
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 40, 32, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primary.withValues(alpha: 0.08)),
            child: Icon(icon, size: 34, color: cs.primary),
          ),
          const SizedBox(height: 14),
          Text(tr(title), textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (text != null) ...[
            const SizedBox(height: 6),
            Text(tr(text!), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ],
          if (action != null && onAction != null) ...[
            const SizedBox(height: 16),
            FilledButton.tonal(key: actionKey, onPressed: onAction, child: Text(tr(action!))),
          ],
        ],
      ),
    );
  }
}

/// "ชื่อหมวด ›" — every room of a section with a quick filter.
class CampSectionScreen extends StatefulWidget {
  const CampSectionScreen({super.key, required this.title, required this.rooms, required this.row, this.onAdd, this.addLabel});
  final String title;
  final List<Map<String, dynamic>> rooms;
  final Widget Function(Map<String, dynamic> room) row;
  final VoidCallback? onAdd;
  final String? addLabel;

  @override
  State<CampSectionScreen> createState() => _CampSectionScreenState();
}

class _CampSectionScreenState extends State<CampSectionScreen> {
  final _q = TextEditingController();
  final _focus = FocusNode(debugLabel: 'camp-section-filter');

  @override
  void dispose() {
    _q.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = _q.text.trim().toLowerCase();
    final list = n.isEmpty ? widget.rooms : [for (final r in widget.rooms) if (campRoomLabel(r).toLowerCase().contains(n)) r];
    return NxScrollScaffold(
      header: NxAppHeader(
        title: widget.title,
        subtitle: tr('${widget.rooms.length} ห้อง'),
        actions: [
          if (widget.onAdd != null) IconButton(key: const ValueKey('camp-section-page-add'), tooltip: tr(widget.addLabel ?? 'เพิ่ม'), icon: const Icon(NxI.plus), onPressed: widget.onAdd),
        ],
      ),
      headerBottomHeight: 56,
      headerBottom: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: ChatSearchPill(controller: _q, focusNode: _focus, hint: 'กรองชื่อห้อง', onChanged: (_) => setState(() {})),
      ),
      body: ListView(
        key: const ValueKey('camp-section-page-list'),
        padding: EdgeInsets.only(top: 4, bottom: 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          for (final r in list) widget.row(r),
          if (list.isEmpty) const CampEmptyState(icon: NxI.magnifyingGlass, title: 'ไม่พบห้อง'),
        ],
      ),
    );
  }
}

/// History button: the rooms I opened lately.
Future<Map<String, dynamic>?> showCampRecentSheet(BuildContext context, List<Map<String, dynamic>> rooms) {
  return showNxBlurPanel<Map<String, dynamic>>(
    context: context,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Text(tr('เปิดล่าสุด'), style: Theme.of(ctx).textTheme.titleMedium)),
          if (rooms.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Text(tr('ยังไม่มีห้องที่เปิดล่าสุด'))),
          for (final r in rooms)
            ListTile(
              key: ValueKey('camp-recent-${r['id']}'),
              leading: ChatRoomAvatar(room: r, size: 32),
              title: Text(campRoomLabel(r), maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: chatUnread(r) > 0 ? Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFFE5484D), shape: BoxShape.circle)) : null,
              onTap: () => Navigator.pop(ctx, r),
            ),
        ],
      ),
    ),
  );
}

/// Drag custom sections into a new order. Returns the new order (ids) or null.
Future<List<String>?> showCampReorderSections(BuildContext context, List<CampSection> sections) {
  final order = [...sections];
  return showModalBottomSheet<List<String>>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => SafeArea(
        child: SizedBox(
          height: (order.length * 56.0 + 140).clamp(220, MediaQuery.sizeOf(ctx).height * 0.7),
          child: Column(children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(tr('จัดลำดับหมวด — กดค้างแล้วลาก'), style: Theme.of(ctx).textTheme.titleMedium)),
            Expanded(
              child: ReorderableListView(
                key: const ValueKey('camp-reorder-list'),
                onReorderItem: (a, b) => set(() => order.insert(b, order.removeAt(a))),
                children: [
                  for (final s in order)
                    ListTile(
                      key: ValueKey('camp-reorder-${s.id}'),
                      leading: Text(s.emoji ?? '📁', style: const TextStyle(fontSize: 18)),
                      title: Text(s.name),
                      trailing: const Icon(NxI.dotsSixVertical),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(key: const ValueKey('camp-reorder-save'), onPressed: () => Navigator.pop(ctx, [for (final s in order) s.id]), child: Text(tr('บันทึกลำดับ'))),
              ),
            ),
          ]),
        ),
      ),
    ),
  );
}
