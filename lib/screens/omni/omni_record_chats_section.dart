import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../core/menu_access.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/omni/omni.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_surface_card.dart';
import '../../core/nx_page_route.dart';
import 'omni_crm_timeline_screen.dart';
import 'omni_widgets.dart';

/// "แชทลูกค้า" on a Lead / Contact / Account page: customer chats linked to this record
/// (Omni Chat → customer info → link to CRM). Hidden without the Omni Chat menu or when none.
class OmniRecordChatsSection extends StatefulWidget {
  const OmniRecordChatsSection({super.key, required this.module, required this.recordId});
  final String module;
  final String recordId;

  static const modules = {'lead', 'contact', 'account'};

  @override
  State<OmniRecordChatsSection> createState() => _OmniRecordChatsSectionState();
}

class _OmniRecordChatsSectionState extends State<OmniRecordChatsSection> {
  List<OmniConversation>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant OmniRecordChatsSection old) {
    super.didUpdateWidget(old);
    if (old.recordId != widget.recordId || old.module != widget.module) _load();
  }

  Future<void> _load() async {
    final cfg = context.read<AppConfig>();
    if (!MenuAccess.allow(cfg.session, MenuAccess.omniChat)) return;
    try {
      final rows = await cfg.apiClient.getOmniConversationsForRecord(widget.module, widget.recordId);
      if (mounted) setState(() => _list = [for (final r in rows) OmniConversation(r)]);
    } catch (_) {
      // No Omni Chat on this server / no access: nothing to show.
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    if (list == null || list.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('omni-record-chats'),
      padding: const EdgeInsets.only(top: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(NxI.chatsCircle, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 6),
          Text(tr('แชทลูกค้า'), style: theme.textTheme.titleMedium),
          const SizedBox(width: 6),
          Text('${list.length}', style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const Spacer(),
          TextButton.icon(
            key: const ValueKey('omni-record-timeline'),
            onPressed: () => nxPush<void>(context, OmniCrmTimelineScreen(module: widget.module, recordId: widget.recordId)),
            icon: const Icon(NxI.listFilter, size: 16),
            label: Text(tr('ไทม์ไลน์รวม')),
          ),
        ]),
        const SizedBox(height: 8),
        NxSurfaceCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (final c in list)
              ListTile(
                key: ValueKey('omni-record-chat-${c.id}'),
                leading: OmniAvatar(conversation: c, size: 36),
                title: Row(children: [
                  Flexible(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (c.raw['crm_via_member'] == true)
                    Container(
                      key: ValueKey('omni-record-via-${c.id}'),
                      margin: const EdgeInsets.only(left: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: const Color(0xFF7C3AED).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
                      child: Text(tr('ผ่านสมาชิก'), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: theme.brightness == Brightness.dark ? const Color(0xFFC4B5FD) : const Color(0xFF7C3AED))),
                    ),
                ]),
                subtitle: Text(
                  [tr(omniStatusLabel(c.status)), if (c.preview.isNotEmpty) c.preview].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Text(c.lastAt == null ? '' : chatRoomTime(c.lastAt!.toIso8601String()), style: theme.textTheme.labelSmall),
                onTap: () => context.push(AppRoutes.omniConversation(c.id)),
              ),
          ]),
        ),
      ]),
    );
  }
}
