import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/chat_people_search.dart';
import '../../../core/entity_display.dart';
import '../../../core/i18n.dart';
import '../../../services/api_client.dart';
import '../../../widgets/app_bottom_sheet.dart' show nxSheetHeight;
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_icons.dart';

/// Pick one person (new DM) or several (new group / channel members).
class ChatUserPickerSheet extends StatefulWidget {
  const ChatUserPickerSheet({super.key, required this.users, required this.multi, this.confirmLabel, this.exclude = const {}, this.api, this.meId});
  final List<Map<String, dynamic>> users;
  final bool multi;

  /// Ids never offered (me, current members) — also applied to people found on the server.
  final Set<String> exclude;

  /// Asks the server for people the loaded list does not have (big companies load only the first 200).
  final ApiClient? api;

  /// My id, when I am in the list (new DM: message yourself) — labelled "(คุณ)".
  final String? meId;

  /// Multi-select button text; `{n}` = number picked.
  final String? confirmLabel;

  @override
  State<ChatUserPickerSheet> createState() => ChatUserPickerSheetState();
}

class ChatUserPickerSheetState extends State<ChatUserPickerSheet> {
  /// Picked people by id (kept when the search text changes, also people found on the server).
  final Map<String, Map<String, dynamic>> _picked = {};
  final Set<String> _asked = {};
  late List<Map<String, dynamic>> _users = widget.users;
  var _text = '';
  var _words = const <String>[];

  /// Word waiting for / being asked of the server (shows the progress bar instead of "not found").
  String? _pending;

  /// Word whose server search failed (shows an error with "retry" instead of "not found").
  String? _failed;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  bool _matches(Map<String, dynamic> u) => chatUserMatchesWords(u, _words, name: userDisplayName(u), email: userEmail(u));

  /// Filters the loaded list; when it answers poorly, asks the server (300 ms after typing stops, once per word).
  void _onChanged(String v) {
    final q = chatRemoteUserQuery(v);
    setState(() {
      _text = v;
      _words = chatUserSearchWords(v);
      if (_failed != q) _failed = null;
    });
    if (q.isNotEmpty && q == _pending) return; // already on its way
    _timer?.cancel();
    final api = widget.api;
    if (api == null || q.isEmpty || _asked.contains(q) || !chatShouldAskServerForUsers(q, _users.where(_matches).length)) {
      if (_pending != null) setState(() => _pending = null);
      return;
    }
    setState(() {
      _pending = q;
      _failed = null;
    });
    _timer = Timer(const Duration(milliseconds: 300), () async {
      _asked.add(q);
      try {
        final found = await api.getUsers(q: q, limit: 20);
        if (!mounted) return;
        final fresh = [for (final u in found) if (u['id'] != null && !widget.exclude.contains('${u['id']}')) u];
        setState(() => _users = chatMergeUsers(_users, fresh));
      } catch (_) {
        _asked.remove(q); // ask again on retry
        if (mounted && _pending == q) setState(() => _failed = q);
      } finally {
        if (mounted && _pending == q) setState(() => _pending = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _users.where(_matches).toList();
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SizedBox(
          height: nxSheetHeight(context, 0.8),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                key: const ValueKey('chat-user-search'),
                autofocus: !widget.multi,
                decoration: InputDecoration(hintText: tr(widget.multi ? 'ค้นหาสมาชิก' : 'ค้นหาคนที่จะแชท'), prefixIcon: const Icon(NxI.magnifyingGlass), isDense: true),
                onChanged: _onChanged,
              ),
            ),
            if (_pending != null) const LinearProgressIndicator(key: ValueKey('chat-user-searching'), minHeight: 2),
            Expanded(
              child: filtered.isEmpty && _pending == null
                  ? Center(
                      child: _failed != null
                          ? Column(mainAxisSize: MainAxisSize.min, children: [
                              Text(tr('ค้นหาผู้ใช้ไม่สำเร็จ'), key: const ValueKey('chat-user-error'), style: TextStyle(color: cs.error)),
                              TextButton(key: const ValueKey('chat-user-retry'), onPressed: () => _onChanged(_text), child: Text(tr('ลองใหม่'))),
                            ])
                          : Text(tr('ไม่พบผู้ใช้'), key: const ValueKey('chat-user-empty'), style: TextStyle(color: cs.onSurfaceVariant)),
                    )
                  : ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (_, i) {
                  final u = filtered[i];
                  final id = '${u['id']}';
                  final leading = NxAvatar(label: userDisplayName(u), size: 38, imageUrl: nxPhotoOf(u));
                  if (!widget.multi) {
                    final isMe = widget.meId != null && id == widget.meId;
                    return ListTile(
                      key: ValueKey('chat-user-$id'),
                      leading: leading,
                      title: Text(isMe ? '${userDisplayName(u)} ${tr('(คุณ)')}' : userDisplayName(u)),
                      subtitle: Text(userEmail(u) ?? ''),
                      onTap: () => Navigator.pop(context, [u]),
                    );
                  }
                  return CheckboxListTile(
                    key: ValueKey('chat-user-$id'),
                    value: _picked.containsKey(id),
                    secondary: leading,
                    title: Text(userDisplayName(u)),
                    subtitle: Text(userEmail(u) ?? ''),
                    onChanged: (v) => setState(() => v == true ? _picked[id] = u : _picked.remove(id)),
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
                    key: const ValueKey('chat-user-next'),
                    onPressed: _picked.isEmpty ? null : () => Navigator.pop(context, _picked.values.toList()),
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
