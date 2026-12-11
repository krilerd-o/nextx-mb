import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/navigation/app_routes.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';

/// Who joins a new Camp room: board members, everyone in the organisation, or picked people.
class CampMembersValue {
  const CampMembersValue({this.mode = 'board', this.ids = const []});
  final String mode; // board | all | selected
  final List<int> ids;

  bool get valid => mode != 'selected' || ids.isNotEmpty;
}

String _userName(Map u) {
  final n = ['${u['first_name'] ?? ''}', '${u['last_name'] ?? ''}'].join(' ').trim();
  return n.isNotEmpty ? n : '${u['name'] ?? u['email'] ?? u['id']}';
}

/// Members choice used by the board menu sheet and the deal handoff.
class CampMembersPicker extends StatefulWidget {
  const CampMembersPicker({super.key, required this.value, required this.onChanged, this.allowBoard = true});
  final CampMembersValue value;
  final ValueChanged<CampMembersValue> onChanged;

  /// The deal handoff creates the board in the same step, so "board members" means its creator.
  final bool allowBoard;

  @override
  State<CampMembersPicker> createState() => _CampMembersPickerState();
}

class _CampMembersPickerState extends State<CampMembersPicker> {
  Future<List<Map<String, dynamic>>>? _users;

  Future<List<Map<String, dynamic>>> _loadUsers() => _users ??= context.read<AppConfig>().apiClient.getUsers(limit: 300);

  Future<void> _pick() async {
    final users = await _loadUsers().catchError((_) => <Map<String, dynamic>>[]);
    if (!mounted) return;
    final picked = {...widget.value.ids};
    var q = '';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final list = users.where((u) => q.isEmpty || _userName(u).toLowerCase().contains(q)).toList();
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.7,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  decoration: InputDecoration(isDense: true, hintText: tr('ค้นหาคน'), prefixIcon: const Icon(NxI.magnifyingGlass)),
                  onChanged: (v) => set(() => q = v.trim().toLowerCase()),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final id = int.tryParse('${list[i]['id']}') ?? 0;
                    return CheckboxListTile(
                      key: ValueKey('camp-member-$id'),
                      value: picked.contains(id),
                      onChanged: (_) => set(() => picked.contains(id) ? picked.remove(id) : picked.add(id)),
                      secondary: NxAvatar(label: _userName(list[i]), size: 32),
                      title: Text(_userName(list[i])),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const ValueKey('camp-members-done'),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(tr('เลือก ${picked.length} คน')),
                  ),
                ),
              ),
            ]),
          ),
        );
      }),
    );
    if (ok == true) widget.onChanged(CampMembersValue(mode: 'selected', ids: picked.toList()));
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.value;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SegmentedButton<String>(
        key: const ValueKey('camp-member-mode'),
        showSelectedIcon: false,
        segments: [
          if (widget.allowBoard) ButtonSegment(value: 'board', label: Text(tr('สมาชิกบอร์ด'))),
          ButtonSegment(value: 'all', label: Text(tr('ทั้งองค์กร'))),
          ButtonSegment(value: 'selected', label: Text(tr('เลือกเอง'))),
        ],
        selected: {v.mode},
        onSelectionChanged: (s) {
          final m = s.first;
          widget.onChanged(CampMembersValue(mode: m, ids: v.ids));
          if (m == 'selected' && v.ids.isEmpty) _pick();
        },
      ),
      if (v.mode == 'selected')
        TextButton.icon(
          key: const ValueKey('camp-members-pick'),
          onPressed: _pick,
          icon: const Icon(NxI.users, size: 16),
          label: Text(tr(v.ids.isEmpty ? 'เลือกผู้เข้าร่วม' : 'ผู้เข้าร่วม ${v.ids.length} คน · แก้ไข')),
        ),
    ]);
  }
}

/// Board ⋯ → "ห้อง Camp": opens the board's room, or creates one named after the board code.
Future<void> showBoardCampSheet(BuildContext context, Map<String, dynamic> board) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (_) => _BoardCampSheet(board: board, parent: context),
  );
}

class _BoardCampSheet extends StatefulWidget {
  const _BoardCampSheet({required this.board, required this.parent});
  final Map<String, dynamic> board;
  final BuildContext parent;

  @override
  State<_BoardCampSheet> createState() => _BoardCampSheetState();
}

class _BoardCampSheetState extends State<_BoardCampSheet> {
  late final ApiClient _api = context.read<AppConfig>().apiClient;
  late final Future<Map<String, dynamic>> _info = _api.getBoardCampRoom('${widget.board['id']}');
  final _name = TextEditingController();
  var _members = const CampMembersValue();
  var _busy = false;
  var _named = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _openRoom(Object? id) {
    Navigator.pop(context);
    GoRouter.maybeOf(widget.parent)?.push(AppRoutes.campRoom('$id'));
  }

  Future<void> _create() async {
    setState(() => _busy = true);
    try {
      final room = await _api.createBoardCampRoom('${widget.board['id']}', name: _name.text, memberMode: _members.mode, memberIds: _members.ids);
      if (!mounted || !widget.parent.mounted) return;
      ScaffoldMessenger.maybeOf(widget.parent)?.showSnackBar(SnackBar(content: Text(tr(room['created'] == false ? 'เปิดห้อง Camp ของบอร์ดนี้' : 'สร้างห้อง Camp แล้ว'))));
      _openRoom(room['id']);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = '${widget.board['code'] ?? ''}';
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: FutureBuilder<Map<String, dynamic>>(
          future: _info,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
            }
            final room = snap.data?['room'] is Map ? snap.data!['room'] as Map : null;
            if (!_named) {
              _named = true;
              _name.text = '${snap.data?['suggest_name'] ?? code.toLowerCase()}';
            }
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('ห้อง Camp ของบอร์ด $code'), style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 12),
                if (room != null) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(NxI.hash),
                    title: Text('#${room['name']}'),
                    subtitle: Text(tr('${room['member_count'] ?? ''} สมาชิก').trim()),
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const ValueKey('board-camp-open'),
                      onPressed: () => _openRoom(room['id']),
                      icon: const Icon(NxI.chatCircle),
                      label: Text(tr('เปิดห้อง Camp')),
                    ),
                  ),
                ] else ...[
                  TextField(
                    key: const ValueKey('board-camp-name'),
                    controller: _name,
                    decoration: InputDecoration(labelText: tr('ชื่อห้อง'), prefixText: '#'),
                  ),
                  const SizedBox(height: 12),
                  Text(tr('ผู้เข้าร่วม'), style: Theme.of(context).textTheme.labelLarge),
                  const SizedBox(height: 6),
                  CampMembersPicker(value: _members, onChanged: (v) => setState(() => _members = v)),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const ValueKey('board-camp-create'),
                      onPressed: _busy || !_members.valid ? null : _create,
                      child: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('สร้างห้อง Camp')),
                    ),
                  ),
                ],
              ]),
            );
          },
        ),
      ),
    );
  }
}
