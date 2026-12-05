import 'package:flutter/material.dart';

import '../../../core/entity_display.dart';
import '../../../core/i18n.dart';
import '../../../widgets/app_bottom_sheet.dart' show nxSheetHeight;
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_icons.dart';

/// Pick one person (new DM) or several (new group / channel members).
class ChatUserPickerSheet extends StatefulWidget {
  const ChatUserPickerSheet({super.key, required this.users, required this.multi, this.confirmLabel});
  final List<Map<String, dynamic>> users;
  final bool multi;

  /// Multi-select button text; `{n}` = number picked.
  final String? confirmLabel;

  @override
  State<ChatUserPickerSheet> createState() => ChatUserPickerSheetState();
}

class ChatUserPickerSheetState extends State<ChatUserPickerSheet> {
  final Set<String> _picked = {};
  var _needle = '';

  @override
  Widget build(BuildContext context) {
    final filtered = widget.users.where((u) {
      if (_needle.isEmpty) return true;
      return userDisplayName(u).toLowerCase().contains(_needle) || (userEmail(u) ?? '').toLowerCase().contains(_needle);
    }).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SizedBox(
          height: nxSheetHeight(context, 0.8),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                autofocus: !widget.multi,
                decoration: InputDecoration(hintText: tr(widget.multi ? 'ค้นหาสมาชิก' : 'ค้นหาคนที่จะแชท'), prefixIcon: const Icon(NxI.magnifyingGlass), isDense: true),
                onChanged: (v) => setState(() => _needle = v.trim().toLowerCase()),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (_, i) {
                  final u = filtered[i];
                  final id = '${u['id']}';
                  final leading = NxAvatar(label: userDisplayName(u), size: 38);
                  if (!widget.multi) {
                    return ListTile(
                      key: ValueKey('chat-user-$id'),
                      leading: leading,
                      title: Text(userDisplayName(u)),
                      subtitle: Text(userEmail(u) ?? ''),
                      onTap: () => Navigator.pop(context, [u]),
                    );
                  }
                  return CheckboxListTile(
                    key: ValueKey('chat-user-$id'),
                    value: _picked.contains(id),
                    secondary: leading,
                    title: Text(userDisplayName(u)),
                    subtitle: Text(userEmail(u) ?? ''),
                    onChanged: (v) => setState(() => v == true ? _picked.add(id) : _picked.remove(id)),
                  );
                },
              ),
            ),
            if (widget.multi)
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _picked.isEmpty ? null : () => Navigator.pop(context, [for (final u in widget.users) if (_picked.contains('${u['id']}')) u]),
                    child: Text(tr((widget.confirmLabel ?? 'ถัดไป ({n} คน)').replaceAll('{n}', '${_picked.length}'))),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
