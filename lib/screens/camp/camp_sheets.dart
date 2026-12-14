import 'package:flutter/material.dart';
import 'camp_room_icons.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../services/chat_presence.dart';
import '../../widgets/nx_emoji_picker.dart';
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

/// My status like the web (Slack style): emoji + text, presets, "clear after",
/// active / away and pause notifications (DND). Saved through `PUT /api/presence`.
Future<void> showCampStatusSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _StatusSheet(api: context.read<AppConfig>().apiClient, me: context.read<AppConfig>().session.userId ?? ''),
  );
}

/// When a status set with [preset] ends (`30m`, `1h`, `4h`, `today`, `week`; `never` = null).
DateTime? campStatusExpiry(String preset, [DateTime? now]) {
  final d = now ?? DateTime.now();
  switch (preset) {
    case '30m':
      return d.add(const Duration(minutes: 30));
    case '1h':
      return d.add(const Duration(hours: 1));
    case '4h':
      return d.add(const Duration(hours: 4));
    case 'today':
      return DateTime(d.year, d.month, d.day, 23, 59, 59);
    case 'week':
      final add = (7 - d.weekday % 7) % 7; // to Sunday, like the web
      return DateTime(d.year, d.month, d.day + add, 23, 59, 59);
  }
  return null;
}

/// Pause notifications until: `30`, `60`, `120` minutes or `tomorrow` (09:00).
DateTime campPauseUntil(String k, [DateTime? now]) {
  final d = now ?? DateTime.now();
  if (k == 'tomorrow') return DateTime(d.year, d.month, d.day + 1, 9);
  return d.add(Duration(minutes: int.parse(k)));
}

class _StatusSheet extends StatefulWidget {
  const _StatusSheet({required this.api, required this.me});
  final ApiClient api;
  final String me;

  @override
  State<_StatusSheet> createState() => _StatusSheetState();
}

class _StatusSheetState extends State<_StatusSheet> {
  Map<String, dynamic> get _now => ChatPresence.instance.of(widget.me) ?? const {};
  late String _emoji = ChatPresence.instance.emojiOf(widget.me) ?? '';
  bool get _expired {
    final t = DateTime.tryParse('${_now['status_expires_at'] ?? ''}');
    return t != null && !t.isAfter(DateTime.now());
  }

  late final _msg = TextEditingController(text: _expired ? '' : '${_now['status_message'] ?? ''}');
  late String _clear = _now['status_expires_at'] != null ? 'today' : 'never';
  bool _busy = false;

  static const _presets = [
    ('📅', 'ประชุม', '1h'),
    ('🚌', 'กำลังเดินทาง', '30m'),
    ('🤒', 'ลาป่วย', 'today'),
    ('🌴', 'ลาพักร้อน', 'never'),
    ('🏡', 'ทำงานจากที่บ้าน', 'today'),
  ];
  static const _clearLabels = {'never': 'ไม่ต้องล้าง', '30m': '30 นาที', '1h': '1 ชั่วโมง', '4h': '4 ชั่วโมง', 'today': 'วันนี้', 'week': 'สัปดาห์นี้'};
  static const _pauseLabels = {'30': '30 นาที', '60': '1 ชั่วโมง', '120': '2 ชั่วโมง', 'tomorrow': 'ถึงพรุ่งนี้'};

  @override
  void initState() {
    super.initState();
    _msg.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  Future<bool> _patch(Map<String, Object?> patch) async {
    setState(() => _busy = true);
    try {
      await ChatPresence.instance.patchMine(widget.api, widget.me, patch);
      if (mounted) setState(() => _busy = false);
      return true;
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
      }
      return false;
    }
  }

  Future<void> _save() async {
    final text = _msg.text.trim();
    final has = text.isNotEmpty || _emoji.isNotEmpty;
    final ok = await _patch({
      'status_emoji': _emoji.isNotEmpty ? _emoji : (text.isNotEmpty ? '💬' : null),
      'status_message': text.isEmpty ? null : text,
      'status_expires_at': has ? campStatusExpiry(_clear)?.toUtc().toIso8601String() : null,
    });
    if (ok && mounted) Navigator.pop(context);
  }

  Future<void> _clearStatus() async {
    final ok = await _patch({'status_emoji': null, 'status_message': null, 'status_type': null, 'status_expires_at': null});
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final now = _now;
    final away = now['status'] == 'away';
    final dnd = ChatPresence.instance.dndUntil(widget.me);
    final hasStatus = '${now['status_message'] ?? ''}'.isNotEmpty || ChatPresence.instance.emojiOf(widget.me) != null || now['status_type'] != null;
    final empty = _msg.text.isEmpty && _emoji.isEmpty;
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
              TextField(
                key: const ValueKey('camp-status-msg'),
                controller: _msg,
                maxLength: 100,
                decoration: InputDecoration(
                  counterText: '',
                  hintText: tr('สถานะของคุณคืออะไร?'),
                  prefixIcon: IconButton(
                    key: const ValueKey('camp-status-emoji'),
                    tooltip: tr('เลือกอีโมจิ'),
                    onPressed: () async {
                      final e = await showNxEmojiPicker(context);
                      if (e != null && mounted) setState(() => _emoji = e);
                    },
                    icon: _emoji.isEmpty ? const Icon(NxI.smiley) : Text(_emoji, style: const TextStyle(fontSize: 20)),
                  ),
                  suffixIcon: empty
                      ? null
                      : IconButton(
                          key: const ValueKey('camp-status-reset'),
                          tooltip: tr('ล้าง'),
                          icon: const Icon(NxI.x, size: 18),
                          onPressed: () => setState(() {
                            _emoji = '';
                            _msg.clear();
                          }),
                        ),
                ),
              ),
              const SizedBox(height: 8),
              if (empty)
                for (final p in _presets)
                  ListTile(
                    key: ValueKey('camp-status-preset-${p.$1}'),
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: Text(p.$1, style: const TextStyle(fontSize: 20)),
                    title: Text.rich(TextSpan(children: [
                      TextSpan(text: tr(p.$2), style: const TextStyle(fontWeight: FontWeight.w700)),
                      TextSpan(text: '  — ${tr(_clearLabels[p.$3]!)}', style: TextStyle(color: cs.onSurfaceVariant)),
                    ])),
                    onTap: () => setState(() {
                      _emoji = p.$1;
                      _msg.text = tr(p.$2);
                      _clear = p.$3;
                    }),
                  )
              else ...[
                Text(tr('ล้างหลังจาก'), style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final e in _clearLabels.entries)
                    ChoiceChip(
                      key: ValueKey('camp-status-clear-${e.key}'),
                      label: Text(tr(e.value)),
                      selected: _clear == e.key,
                      onSelected: (_) => setState(() => _clear = e.key),
                    ),
                ]),
              ],
              const SizedBox(height: 14),
              Row(children: [
                if (hasStatus) TextButton(key: const ValueKey('camp-status-clear'), onPressed: _busy ? null : _clearStatus, child: Text(tr('ล้างสถานะ'))),
                const Spacer(),
                FilledButton(key: const ValueKey('camp-status-save'), onPressed: _busy ? null : _save, child: Text(tr('บันทึก'))),
              ]),
              const Divider(height: 28),
              Row(children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: away ? Colors.transparent : const Color(0xFF16A34A),
                    border: away ? Border.all(color: cs.outline, width: 1.6) : null,
                  ),
                ),
                const SizedBox(width: 8),
                Text(tr(away ? 'ไม่อยู่' : 'ออนไลน์'), style: theme.textTheme.titleSmall),
                const Spacer(),
                OutlinedButton(
                  key: const ValueKey('camp-status-away'),
                  onPressed: _busy ? null : () => _patch({'status': away ? 'online' : 'away'}),
                  child: Text(tr(away ? 'ตั้งเป็นออนไลน์' : 'ตั้งเป็นไม่อยู่')),
                ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Icon(NxI.bellSlash, size: 16, color: cs.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    dnd == null ? tr('หยุดการแจ้งเตือนชั่วคราว') : tr('หยุดการแจ้งเตือนถึง ${chatDndTime(dnd)}'),
                    key: const ValueKey('camp-dnd-label'),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ]),
              if (dnd != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('camp-dnd-resume'),
                    onPressed: _busy ? null : () => _patch({'dnd_until': null}),
                    icon: const Icon(NxI.bell, size: 16),
                    label: Text(tr('เปิดการแจ้งเตือนอีกครั้ง')),
                  ),
                ),
              if (dnd == null) ...[
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final e in _pauseLabels.entries)
                    ActionChip(
                      key: ValueKey('camp-dnd-${e.key}'),
                      label: Text(tr(e.value)),
                      onPressed: _busy ? null : () => _patch({'dnd_until': campPauseUntil(e.key).toUtc().toIso8601String()}),
                    ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "14:30" today, "พรุ่งนี้ 09:00", or "15 ธ.ค. 09:00".
String chatDndTime(DateTime t, [DateTime? now]) {
  final n = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final hm = '${two(t.hour)}:${two(t.minute)}';
  final day = DateTime(t.year, t.month, t.day).difference(DateTime(n.year, n.month, n.day)).inDays;
  if (day == 0) return hm;
  if (day == 1) return '${tr('พรุ่งนี้')} $hm';
  const m = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
  return '${t.day} ${tr(m[t.month - 1])} $hm';
}
