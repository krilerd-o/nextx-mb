import 'package:flutter/material.dart';
import 'camp_room_icons.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../services/chat_presence.dart';
import '../../widgets/nx_icons.dart';
import '../chat/home/chat_create.dart';
import 'camp_channel.dart';

/// New channel: name, purpose, public / private, icon, first members.
/// Returns the created room.
Future<Map<String, dynamic>?> showCampCreateChannel(BuildContext context) {
  return showModalBottomSheet<Map<String, dynamic>>(context: context, useRootNavigator: true, showDragHandle: true, isScrollControlled: true, builder: (ctx) => const _CreateChannelSheet());
}

class _CreateChannelSheet extends StatefulWidget {
  const _CreateChannelSheet();

  @override
  State<_CreateChannelSheet> createState() => _CreateChannelSheetState();
}

class _CreateChannelSheetState extends State<_CreateChannelSheet> {
  final _name = TextEditingController();
  final _desc = TextEditingController();
  var _public = true;
  String _emoji = '';
  List<Map<String, dynamic>> _members = const [];
  bool _busy = false;

  static const _emojis = ['', '💼', '📣', '🛠️', '🎯', '💡', '📦', '🧾', '🤝', '🚀'];

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  /// Slack-style channel names: lower case, spaces → '-'.
  static String slug(String raw) => raw.trim().replaceAll(RegExp(r'^#+'), '').replaceAll(RegExp(r'\s+'), '-').toLowerCase();

  Future<void> _create() async {
    final name = slug(_name.text);
    if (name.isEmpty) return;
    setState(() => _busy = true);
    try {
      final room = await context.read<AppConfig>().apiClient.createChatChannel(
        name: name,
        description: _desc.text.trim(),
        isPublic: _public,
        iconEmoji: _emoji,
        memberIds: [for (final u in _members) '${u['id']}'],
      );
      if (mounted) Navigator.pop(context, {'name': name, 'room_type': 'channel', 'visibility': _public ? 'public' : 'private', ...room});
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final name = slug(_name.text);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('สร้างช่องใหม่'), style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(tr('ช่องคือที่คุยเรื่องเดียวกันของทีม เช่น โปรเจกต์ ลูกค้า หรือแผนก'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey('camp-new-name'),
                controller: _name,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: tr('ชื่อช่อง'), hintText: tr('เช่น ทีมขาย-ภาคเหนือ'), prefixText: '# ', helperText: name.isEmpty ? null : '#$name'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('camp-new-desc'),
                controller: _desc,
                decoration: InputDecoration(labelText: tr('จุดประสงค์ของช่อง (ไม่บังคับ)')),
              ),
              const SizedBox(height: 16),
              Text(tr('ไอคอน'), style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final e in _emojis)
                    ChoiceChip(
                      key: ValueKey('camp-new-emoji-${e.isEmpty ? 'hash' : e}'),
                      label: e.isEmpty ? const Icon(NxI.hash, size: 16) : Text(e),
                      selected: _emoji == e,
                      onSelected: (_) => setState(() => _emoji = e),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: true, icon: const Icon(NxI.globe, size: 16), label: Text(tr('สาธารณะ'))),
                  ButtonSegment(value: false, icon: const Icon(NxI.lock, size: 16), label: Text(tr('ส่วนตัว'))),
                ],
                selected: {_public},
                onSelectionChanged: (s) => setState(() => _public = s.first),
              ),
              const SizedBox(height: 6),
              Text(tr(_public ? 'ทุกคนในธุรกิจค้นหาและเข้าร่วมช่องนี้ได้เอง' : 'เฉพาะคนที่ถูกเชิญเท่านั้นที่เห็นช่องนี้'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 12),
              ListTile(
                key: const ValueKey('camp-new-members'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(NxI.userPlus),
                title: Text(tr(_members.isEmpty ? 'เพิ่มสมาชิก (ไม่บังคับ)' : 'สมาชิก ${_members.length} คน')),
                subtitle: _members.isEmpty ? null : Text(_members.map((u) => '${u['first_name'] ?? u['name'] ?? ''}').join(', '), maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: const Icon(NxI.caretRight),
                onTap: () async {
                  final picked = await ChatCreate.pickUsers(context, multi: true, confirmLabel: 'เลือก');
                  if (picked.isNotEmpty && mounted) setState(() => _members = picked);
                },
              ),
              const SizedBox(height: 8),
              FilledButton(
                key: const ValueKey('camp-new-create'),
                onPressed: name.isEmpty || _busy ? null : _create,
                child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('สร้างช่อง')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Public channels I am not in yet: search, preview, join.
class CampBrowseChannelsScreen extends StatefulWidget {
  const CampBrowseChannelsScreen({super.key});

  @override
  State<CampBrowseChannelsScreen> createState() => _CampBrowseChannelsScreenState();
}

class _CampBrowseChannelsScreenState extends State<CampBrowseChannelsScreen> {
  final _q = TextEditingController();
  List<Map<String, dynamic>>? _list;
  String? _error;
  final _joining = <String>{};
  final _joined = <String>{};

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final l = await _api.browseChatChannels();
      if (mounted) setState(() => _list = l);
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    }
  }

  Future<void> _join(Map<String, dynamic> r) async {
    final id = '${r['id']}';
    setState(() => _joining.add(id));
    try {
      await _api.joinChatChannel(id);
      if (!mounted) return;
      setState(() {
        _joining.remove(id);
        _joined.add(id);
      });
      campOpenRoom(context, {...r, 'room_type': 'channel'}, null);
    } catch (e) {
      if (!mounted) return;
      setState(() => _joining.remove(id));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final n = _q.text.trim().toLowerCase();
    final list = [
      for (final r in _list ?? const <Map<String, dynamic>>[])
        if (n.isEmpty || '${r['name']} ${r['description'] ?? ''}'.toLowerCase().contains(n)) r,
    ];
    return Scaffold(
      appBar: AppBar(title: Text(tr('เรียกดูช่อง'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              key: const ValueKey('camp-browse-search'),
              controller: _q,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(prefixIcon: const Icon(NxI.magnifyingGlass), hintText: tr('ค้นหาช่อง'), isDense: true),
            ),
          ),
          Expanded(
            child: _error != null
                ? Center(child: Text(_error!))
                : _list == null
                ? const Center(child: CircularProgressIndicator())
                : list.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        tr(_list!.isEmpty ? 'คุณอยู่ในทุกช่องสาธารณะแล้ว' : 'ไม่พบช่องที่ค้นหา'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
                    itemBuilder: (context, i) {
                      final r = list[i];
                      final id = '${r['id']}';
                      final emoji = '${r['icon_emoji'] ?? ''}';
                      final members = int.tryParse('${r['member_count'] ?? ''}');
                      return ListTile(
                        key: ValueKey('camp-browse-$id'),
                        leading: CircleAvatar(
                          backgroundColor: cs.secondaryContainer,
                          child: campRoomCustomIcon(r, size: 22, resolveUrl: context.read<AppConfig>().apiClient.absoluteUrl, color: cs.onSecondaryContainer) ??
                              (emoji.isEmpty ? Icon(NxI.hash, color: cs.onSecondaryContainer) : Text(emoji)),
                        ),
                        title: Text(campRoomLabel({...r, 'room_type': 'channel'}), style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(
                          [if (members != null) tr('สมาชิก $members คน'), if ('${r['description'] ?? ''}'.isNotEmpty) '${r['description']}'].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: _joined.contains(id)
                            ? Text(tr('เข้าร่วมแล้ว'), style: TextStyle(color: cs.primary))
                            : FilledButton.tonal(key: ValueKey('camp-join-$id'), onPressed: _joining.contains(id) ? null : () => _join(r), child: Text(tr('เข้าร่วม'))),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// My status: active / away, a status type (busy, leave…) and a message.
Future<void> showCampStatusSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _StatusSheet(api: context.read<AppConfig>().apiClient, me: context.read<AppConfig>().session.userId ?? ''),
  );
}

class _StatusSheet extends StatefulWidget {
  const _StatusSheet({required this.api, required this.me});
  final ApiClient api;
  final String me;

  @override
  State<_StatusSheet> createState() => _StatusSheetState();
}

class _StatusSheetState extends State<_StatusSheet> {
  late final Map<String, dynamic> _now = ChatPresence.instance.of(widget.me) ?? const {};
  late String _status = '${_now['status'] ?? 'online'}' == 'away' ? 'away' : 'online';
  late String? _type = ChatPresence.statusTypes.containsKey(_now['status_type']) ? '${_now['status_type']}' : null;
  late final _msg = TextEditingController(text: '${_now['status_message'] ?? ''}');
  bool _busy = false;

  static const _presets = ['ประชุมอยู่', 'ออกหน้างาน', 'เดินทาง', 'โฟกัสงาน ขอตอบช้า'];

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  Future<void> _save({bool clear = false}) async {
    setState(() => _busy = true);
    try {
      await ChatPresence.instance.setMine(widget.api, widget.me, status: clear ? 'online' : _status, statusType: clear ? null : _type, message: clear ? '' : _msg.text.trim());
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('ตั้งสถานะ'), style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(
                    value: 'online',
                    icon: Icon(NxI.circle, size: 12, color: Colors.green.shade600),
                    label: Text(tr('พร้อมคุย')),
                  ),
                  ButtonSegment(
                    value: 'away',
                    icon: Icon(NxI.circle, size: 12, color: cs.outline),
                    label: Text(tr('ไม่อยู่')),
                  ),
                ],
                selected: {_status},
                onSelectionChanged: (s) => setState(() => _status = s.first),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final e in ChatPresence.statusTypes.entries)
                    ChoiceChip(key: ValueKey('camp-status-${e.key}'), label: Text(tr(e.value)), selected: _type == e.key, onSelected: (v) => setState(() => _type = v ? e.key : null)),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('camp-status-msg'),
                controller: _msg,
                maxLength: 80,
                decoration: InputDecoration(prefixIcon: const Icon(NxI.smiley), hintText: tr('กำลังทำอะไรอยู่?')),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final p in _presets) ActionChip(label: Text(tr(p)), onPressed: () => setState(() => _msg.text = tr(p)))],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  TextButton(key: const ValueKey('camp-status-clear'), onPressed: _busy ? null : () => _save(clear: true), child: Text(tr('ล้างสถานะ'))),
                  const Spacer(),
                  FilledButton(key: const ValueKey('camp-status-save'), onPressed: _busy ? null : _save, child: Text(tr('บันทึก'))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
