import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_config.dart';
import '../../../core/entity_display.dart';
import '../../../core/i18n.dart';
import '../../../services/api_client.dart';
import 'chat_user_picker.dart';

/// Shared "new chat" flows for แชททีม and Camp.
class ChatCreate {
  ChatCreate._();

  static void _snack(BuildContext context, String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(t))));

  /// Everyone but me ([includeMe]: me first, for a DM with myself); [multi] = checkboxes.
  static Future<List<Map<String, dynamic>>> pickUsers(BuildContext context, {required bool multi, String? confirmLabel, Set<String> exclude = const {}, bool includeMe = false}) async {
    final cfg = context.read<AppConfig>();
    final me = cfg.session.userId;
    List<Map<String, dynamic>> users;
    try {
      final all = await cfg.apiClient.getAllUsers();
      users = all.where((u) => u['id']?.toString() != me && !exclude.contains('${u['id']}')).toList();
      if (includeMe) users = [...all.where((u) => u['id']?.toString() == me), ...users];
    } catch (e) {
      if (context.mounted) _snack(context, formatApiError(e));
      return const [];
    }
    if (!context.mounted) return const [];
    final picked = await showModalBottomSheet<List<Map<String, dynamic>>>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) => ChatUserPickerSheet(users: users, multi: multi, confirmLabel: confirmLabel, exclude: {...exclude, if (!includeMe) ?me}, api: cfg.apiClient, meId: includeMe ? me : null),
    );
    return picked ?? const [];
  }

  /// Opens or creates a DM with [user] → room map ready to open.
  static Future<Map<String, dynamic>?> dmWith(BuildContext context, Map<String, dynamic> user) async {
    final api = context.read<AppConfig>().apiClient;
    try {
      final room = await api.createChatDm('${user['id']}');
      final name = userDisplayName(user);
      return room.isEmpty ? {'id': user['id'], 'name': name} : {...room, 'room_type': 'dm', 'display_name': room['display_name'] ?? name};
    } catch (e) {
      if (context.mounted) _snack(context, formatApiError(e));
      return null;
    }
  }

  static Future<Map<String, dynamic>?> newDm(BuildContext context) async {
    final users = await pickUsers(context, multi: false, includeMe: true);
    if (users.isEmpty || !context.mounted) return null;
    return dmWith(context, users.first);
  }

  static Future<Map<String, dynamic>?> newGroup(BuildContext context) async {
    final users = await pickUsers(context, multi: true);
    if (users.isEmpty || !context.mounted) return null;
    final name = TextEditingController(text: users.take(3).map(userDisplayName).join(', '));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ตั้งชื่อกลุ่ม')),
        content: TextField(controller: name, autofocus: true, decoration: InputDecoration(labelText: tr('ชื่อกลุ่ม'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('สร้างกลุ่ม (${users.length} คน)'))),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty || !context.mounted) return null;
    try {
      return await context.read<AppConfig>().apiClient.createChatRoom(name: name.text.trim(), memberIds: [for (final u in users) '${u['id']}']);
    } catch (e) {
      if (context.mounted) _snack(context, formatApiError(e));
      return null;
    }
  }
}
