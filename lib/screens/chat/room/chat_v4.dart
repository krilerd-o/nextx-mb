import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_config.dart';
import '../../../core/chat_format.dart';
import '../../../core/i18n.dart';
import '../../../core/thai_time.dart';
import '../../../services/api_client.dart';
import '../../../widgets/nx_icons.dart';

/// Scheduled send, "remind me later", synced drafts and `/` commands need a
/// server that advertises `chat_v4` (NEXTX services/chatScheduled.js).
bool chatV4Of(BuildContext context) => context.read<AppConfig>().serverInfo?.has('chat_v4') ?? false;

/// A Thai wall-clock time ([toThai]) back to the real instant.
DateTime fromThaiWall(DateTime w) => DateTime.utc(w.year, w.month, w.day, w.hour, w.minute).subtract(thaiOffset);

String _two(int n) => n.toString().padLeft(2, '0');

/// "วันนี้ 14:05", "พรุ่งนี้ 09:00", "ศ. 12/12 09:00" (Thai time).
String chatWhenLabel(DateTime at, {DateTime? now}) {
  final t = toThai(at);
  final n = toThai(now ?? DateTime.now());
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(n.year, n.month, n.day);
  final diff = day.difference(today).inDays;
  final hm = '${_two(t.hour)}:${_two(t.minute)}';
  if (diff == 0) return tr('วันนี้ $hm');
  if (diff == 1) return tr('พรุ่งนี้ $hm');
  const wd = ['จ.', 'อ.', 'พ.', 'พฤ.', 'ศ.', 'ส.', 'อา.'];
  return '${tr(wd[t.weekday - 1])} ${_two(t.day)}/${_two(t.month)} $hm';
}

/// Quick times for scheduling / reminders, in Thai time.
List<({String key, String label, DateTime at})> chatQuickTimes({DateTime? now, bool reminder = false}) {
  final n = toThai(now ?? DateTime.now());
  DateTime wall(DateTime d, int h, [int m = 0]) => fromThaiWall(DateTime(d.year, d.month, d.day, h, m));
  final tomorrow = DateTime(n.year, n.month, n.day + 1);
  final monday = DateTime(n.year, n.month, n.day + ((8 - n.weekday) % 7 == 0 ? 7 : (8 - n.weekday) % 7));
  final real = now ?? DateTime.now();
  return [
    if (reminder) (key: '20m', label: 'อีก 20 นาที', at: real.add(const Duration(minutes: 20))),
    (key: '1h', label: 'อีก 1 ชั่วโมง', at: real.add(const Duration(hours: 1))),
    (key: '3h', label: 'อีก 3 ชั่วโมง', at: real.add(const Duration(hours: 3))),
    if (n.hour < 17) (key: 'today17', label: 'วันนี้ 17:00', at: wall(n, 17)),
    (key: 'tomorrow9', label: 'พรุ่งนี้ 09:00', at: wall(tomorrow, 9)),
    // On Sunday, Monday 09:00 is tomorrow 09:00: skip the duplicate.
    if (n.weekday != DateTime.sunday) (key: 'monday9', label: 'วันจันทร์ 09:00', at: wall(monday, 9)),
  ];
}

/// Pick a time: quick choices + a custom date and time. Null = cancelled.
Future<DateTime?> showChatWhenSheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  bool reminder = false,
  TextEditingController? note,
}) {
  return showModalBottomSheet<DateTime>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final cs = theme.colorScheme;
      Future<void> custom() async {
        final n = thaiNow();
        final d = await showDatePicker(
          context: ctx,
          initialDate: n,
          firstDate: DateTime(n.year, n.month, n.day),
          lastDate: DateTime(n.year, n.month, n.day + 120),
        );
        if (d == null || !ctx.mounted) return;
        final t = await showTimePicker(context: ctx, initialTime: TimeOfDay(hour: (n.hour + 1) % 24, minute: 0));
        if (t == null || !ctx.mounted) return;
        final at = fromThaiWall(DateTime(d.year, d.month, d.day, t.hour, t.minute));
        if (at.isBefore(DateTime.now().add(const Duration(seconds: 30)))) {
          ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(SnackBar(content: Text(tr('เลือกเวลาในอนาคต'))));
          return;
        }
        Navigator.pop(ctx, at);
      }

      return SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text(tr(title), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              ),
              if (subtitle != null && subtitle.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    key: const ValueKey('chat-when-note'),
                    controller: note,
                    maxLength: 200,
                    decoration: InputDecoration(isDense: true, hintText: tr('บันทึกสั้นๆ (ไม่บังคับ)'), counterText: '', border: const OutlineInputBorder()),
                  ),
                ),
              for (final q in chatQuickTimes(reminder: reminder))
                ListTile(
                  key: ValueKey('chat-when-${q.key}'),
                  leading: Icon(NxI.clock, color: cs.primary),
                  title: Text(tr(q.label)),
                  trailing: Text(chatWhenLabel(q.at), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                  onTap: () => Navigator.pop(ctx, q.at),
                ),
              ListTile(
                key: const ValueKey('chat-when-custom'),
                leading: Icon(NxI.calendarBlank, color: cs.primary),
                title: Text(tr('เลือกวันและเวลา…')),
                onTap: custom,
              ),
              const SizedBox(height: 8),
            ]),
          ),
        ),
      );
    },
  );
}

/// Asks for a time and sets a reminder on [message]. Shows the result.
Future<void> chatRemindMe(BuildContext context, ApiClient api, String roomId, Map<String, dynamic> message) async {
  final note = TextEditingController();
  final preview = chatPlainText(message['body']?.toString());
  final at = await showChatWhenSheet(context, title: 'เตือนฉันเกี่ยวกับข้อความนี้', subtitle: preview, reminder: true, note: note);
  final text = note.text;
  Future<void>.delayed(const Duration(milliseconds: 500), note.dispose);
  if (at == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await api.remindChatMessage(roomId, '${message['id']}', at, note: text);
    messenger?.showSnackBar(SnackBar(content: Text(tr('จะเตือนคุณ ${chatWhenLabel(at)}'))));
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(formatApiError(e))));
  }
}

// ---- scheduled messages ------------------------------------------------------

/// My scheduled messages (all rooms, or one [roomId]): send now, change the
/// time, edit the text, cancel.
class ChatScheduledScreen extends StatefulWidget {
  const ChatScheduledScreen({super.key, this.roomId, this.roomNames = const {}});

  final String? roomId;

  /// room id → title, to label rows on the all-rooms list.
  final Map<String, String> roomNames;

  @override
  State<ChatScheduledScreen> createState() => _ChatScheduledScreenState();
}

class _ChatScheduledScreenState extends State<ChatScheduledScreen> {
  List<Map<String, dynamic>>? _items;
  Object? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await _api.getScheduledChatMessages(roomId: widget.roomId);
      if (mounted) setState(() => (_items = list, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _snack(String s) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(s))));

  Future<void> _act(Map<String, dynamic> it, String what) async {
    final id = '${it['id']}';
    try {
      switch (what) {
        case 'now':
          await _api.sendScheduledChatNow(id);
          _snack('ส่งแล้ว');
        case 'time':
          final at = await showChatWhenSheet(context, title: 'เปลี่ยนเวลาส่ง', subtitle: chatPlainText(it['body']?.toString()));
          if (at == null) return;
          await _api.updateScheduledChatMessage(id, sendAt: at);
          _snack('เปลี่ยนเวลาแล้ว');
        case 'edit':
          final c = TextEditingController(text: '${it['body'] ?? ''}');
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(tr('แก้ไขข้อความ')),
              content: TextField(key: const ValueKey('chat-sched-edit-body'), controller: c, minLines: 2, maxLines: 6, autofocus: true),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
                FilledButton(key: const ValueKey('chat-sched-edit-save'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('บันทึก'))),
              ],
            ),
          );
          final body = c.text.trim();
          Future<void>.delayed(const Duration(milliseconds: 500), c.dispose);
          if (ok != true || body.isEmpty) return;
          await _api.updateScheduledChatMessage(id, body: body);
          _snack('บันทึกแล้ว');
        case 'cancel':
          await _api.cancelScheduledChatMessage(id);
          _snack('ยกเลิกการตั้งเวลาแล้ว');
      }
      await _load();
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: Text(tr('ข้อความที่ตั้งเวลาส่ง'))),
      body: items == null
          ? (_error != null
              ? Center(child: Text(formatApiError(_error!)))
              : const Center(child: CircularProgressIndicator()))
          : items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(NxI.clock, size: 44, color: cs.onSurfaceVariant),
                      const SizedBox(height: 10),
                      Text(tr('ยังไม่มีข้อความที่ตั้งเวลาไว้'), style: theme.textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Text(tr('กดค้างที่ปุ่มส่งเพื่อเลือกเวลาส่ง'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ]),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
                    itemBuilder: (context, i) {
                      final it = items[i];
                      final at = DateTime.tryParse('${it['send_at']}');
                      final failed = it['status'] == 'failed';
                      final room = widget.roomNames['${it['room_id']}'];
                      return ListTile(
                        key: ValueKey('chat-sched-${it['id']}'),
                        leading: CircleAvatar(
                          backgroundColor: (failed ? cs.error : cs.primary).withValues(alpha: 0.12),
                          child: Icon(failed ? NxI.warningCircle : NxI.clock, color: failed ? cs.error : cs.primary, size: 20),
                        ),
                        title: Text(chatPlainText(it['body']?.toString()), maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          [
                            if (failed) tr('ส่งไม่สำเร็จ') else if (at != null) tr('ส่ง ${chatWhenLabel(at)}'),
                            ?room,
                          ].join(' · '),
                          style: TextStyle(color: failed ? cs.error : cs.onSurfaceVariant),
                        ),
                        trailing: PopupMenuButton<String>(
                          key: ValueKey('chat-sched-menu-${it['id']}'),
                          tooltip: tr('ตัวเลือก'),
                          icon: const Icon(NxI.dotsThreeVertical),
                          onSelected: (v) => _act(it, v),
                          itemBuilder: (_) => [
                            PopupMenuItem(value: 'now', key: const ValueKey('chat-sched-now'), child: Text(tr('ส่งตอนนี้'))),
                            PopupMenuItem(value: 'time', key: const ValueKey('chat-sched-time'), child: Text(tr('เปลี่ยนเวลาส่ง'))),
                            PopupMenuItem(value: 'edit', key: const ValueKey('chat-sched-edit'), child: Text(tr('แก้ไขข้อความ'))),
                            PopupMenuItem(value: 'cancel', key: const ValueKey('chat-sched-cancel'), child: Text(tr('ยกเลิกการส่ง'), style: TextStyle(color: cs.error))),
                          ],
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}

/// Reminders I set on messages; tap opens the message, swipe/× cancels.
class ChatRemindersScreen extends StatefulWidget {
  const ChatRemindersScreen({super.key, this.onOpen, this.roomNames = const {}});

  final void Function(String roomId, String messageId)? onOpen;
  final Map<String, String> roomNames;

  @override
  State<ChatRemindersScreen> createState() => _ChatRemindersScreenState();
}

class _ChatRemindersScreenState extends State<ChatRemindersScreen> {
  List<Map<String, dynamic>>? _items;
  Object? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await _api.getChatReminders();
      if (mounted) setState(() => (_items = list, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _cancel(Map<String, dynamic> it) async {
    try {
      await _api.cancelChatReminder('${it['id']}');
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('ยกเลิกการเตือนแล้ว'))));
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: Text(tr('การเตือน'))),
      body: items == null
          ? (_error != null ? Center(child: Text(formatApiError(_error!))) : const Center(child: CircularProgressIndicator()))
          : items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(NxI.bell, size: 44, color: cs.onSurfaceVariant),
                      const SizedBox(height: 10),
                      Text(tr('ยังไม่มีการเตือน'), style: theme.textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Text(tr('กดค้างที่ข้อความ แล้วเลือก "เตือนฉันทีหลัง"'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ]),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
                    itemBuilder: (context, i) {
                      final it = items[i];
                      final at = DateTime.tryParse('${it['remind_at']}');
                      final note = '${it['note'] ?? ''}'.trim();
                      final room = widget.roomNames['${it['room_id']}'];
                      return ListTile(
                        key: ValueKey('chat-rem-${it['id']}'),
                        leading: CircleAvatar(backgroundColor: cs.tertiary.withValues(alpha: 0.14), child: Icon(NxI.bell, color: cs.tertiary, size: 20)),
                        title: Text(chatPlainText('${it['preview'] ?? ''}').isEmpty ? tr('ข้อความ') : chatPlainText('${it['preview']}'), maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          [if (at != null) tr('เตือน ${chatWhenLabel(at)}'), ?room, if (note.isNotEmpty) note].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: widget.onOpen == null ? null : () => widget.onOpen!('${it['room_id']}', '${it['message_id']}'),
                        trailing: IconButton(
                          key: ValueKey('chat-rem-cancel-${it['id']}'),
                          tooltip: tr('ยกเลิกการเตือน'),
                          icon: const Icon(NxI.x, size: 18),
                          onPressed: () => _cancel(it),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}

// ---- slash commands ------------------------------------------------------------

/// Camp `/` commands, same list and order as the web (`slashCommands.js`).
/// [kind] `create` opens a create form (args prefill it); `action` runs at once.
/// [args] `none` / `optional` / `required`. [channelOnly]: not in DMs.
class ChatSlashCommand {
  const ChatSlashCommand(
    this.key,
    this.icon,
    this.label,
    this.announce,
    this.module, {
    this.kind = 'create',
    this.args = 'optional',
    this.desc = '',
    this.example = '',
    this.channelOnly = false,
  });
  final String key;
  final String icon;
  final String label;

  /// Message heading after the record is created ("มีงานใหม่"); empty for actions.
  final String announce;
  final String module;
  final String kind;
  final String args;
  final String desc;
  final String example;
  final bool channelOnly;

  bool get isCreate => kind == 'create' && module.isNotEmpty;
}

const chatSlashCommands = [
  ChatSlashCommand('task', '✅', 'สร้างงาน (กิจกรรม)', 'มีงานใหม่', 'activity', desc: 'งานในปฏิทิน / กิจกรรม', example: '/task โทรหาลูกค้าพรุ่งนี้'),
  ChatSlashCommand('activity', '📅', 'สร้างกิจกรรม', 'มีกิจกรรมใหม่', 'activity', desc: 'นัดหมาย ประชุม โทร', example: '/activity ประชุมทีมขาย'),
  ChatSlashCommand('case', '📋', 'สร้างเคส', 'มีเคสใหม่', 'case', desc: 'ข้อความที่ตอบกลับอยู่จะเป็นรายละเอียด', example: '/case ลูกค้าแจ้งเครื่องเสีย'),
  ChatSlashCommand('lead', '🎯', 'สร้างผู้มุ่งหวัง', 'มีผู้มุ่งหวังใหม่', 'lead', desc: 'ชื่อ นามสกุล', example: '/lead สมชาย ใจดี'),
  ChatSlashCommand('contact', '👤', 'สร้างผู้ติดต่อ', 'มีผู้ติดต่อใหม่', 'contact', desc: 'ชื่อ นามสกุล', example: '/contact สมหญิง รักงาน'),
  ChatSlashCommand('account', '🏢', 'สร้างลูกค้า', 'มีลูกค้าใหม่', 'account', desc: 'ชื่อบริษัท / ลูกค้า', example: '/account บริษัท ตัวอย่าง จำกัด'),
  ChatSlashCommand('product', '📦', 'สร้างสินค้า', 'มีสินค้าใหม่', 'product', desc: 'ชื่อสินค้า', example: '/product เครื่องกรองน้ำ'),
  ChatSlashCommand('service', '🛎️', 'สร้างบริการ', 'มีบริการใหม่', 'service', desc: 'ชื่อบริการ', example: '/service ล้างแอร์'),
  ChatSlashCommand('work', '🗂️', 'สร้างงาน Workspace', '', '', desc: 'บนบอร์ดที่ผูกกับห้อง (KEY-N)', example: '/work เตรียมใบเสนอราคา'),
  ChatSlashCommand('remind', '⏰', 'เตือนฉัน', '', '', kind: 'action', args: 'required', desc: 'เวลา + ข้อความ (30m, 2h, 15:00, พรุ่งนี้ 9:00)', example: '/remind 30m ส่งใบเสนอราคา'),
  ChatSlashCommand('schedule', '🕒', 'ตั้งเวลาส่ง', '', '', kind: 'action', args: 'required', desc: 'เวลา + ข้อความ ส่งในห้องนี้', example: '/schedule พรุ่งนี้ 9:00 สวัสดีตอนเช้า'),
  ChatSlashCommand('summary', '✨', 'AI สรุปแชท', '', '', kind: 'action', args: 'none', desc: 'สรุปข้อความในห้อง', example: '/summary'),
  ChatSlashCommand('canvas', '📝', 'เปิดแคนวาส', '', '', kind: 'action', args: 'none', desc: 'แคนวาสของห้องนี้', example: '/canvas'),
  ChatSlashCommand('invite', '➕', 'เพิ่มคนเข้าห้อง', '', '', kind: 'action', channelOnly: true, desc: '@คน หรือเปิดหน้าต่างเชิญ', example: '/invite @สมชาย'),
  ChatSlashCommand('topic', '🏷️', 'ตั้งหัวข้อห้อง', '', '', kind: 'action', channelOnly: true, desc: 'ว่าง = ล้างหัวข้อ', example: '/topic ยอดขายไตรมาส 4'),
  ChatSlashCommand('mute', '🔕', 'ปิด / เปิดเสียงห้อง', '', '', kind: 'action', args: 'none', desc: 'สลับการแจ้งเตือนของห้องนี้', example: '/mute'),
  ChatSlashCommand('leave', '🚪', 'ออกจากห้อง', '', '', kind: 'action', args: 'none', channelOnly: true, desc: 'ถามยืนยันก่อน', example: '/leave'),
  ChatSlashCommand('status', '😀', 'ตั้งสถานะ', '', '', kind: 'action', desc: 'อีโมจิ + ข้อความ (ว่าง = เปิดหน้าต่าง)', example: '/status 🍜 พักเที่ยง'),
  ChatSlashCommand('search', '🔍', 'ค้นหาในห้อง', '', '', kind: 'action', desc: 'ค้นข้อความในห้องนี้', example: '/search ใบเสนอราคา'),
  ChatSlashCommand('shrug', '🤷', 'ยักไหล่', '', '', kind: 'action', desc: r'ต่อท้าย ¯\_(ツ)_/¯', example: '/shrug ไม่รู้สิ'),
];

ChatSlashCommand? chatSlashCommand(String key) {
  final k = key.toLowerCase();
  for (final c in chatSlashCommands) {
    if (c.key == k) return c;
  }
  return null;
}

/// Commands matching the `/word` being typed (whole text), or empty: key prefix first, then the rest.
List<ChatSlashCommand> chatSlashMatches(String text, {bool isDm = false}) {
  final m = RegExp(r'^/([a-z]*)$', caseSensitive: false).firstMatch(text.trim());
  if (m == null) return const [];
  final q = m[1]!.toLowerCase();
  final all = [for (final c in chatSlashCommands) if (!(isDm && c.channelOnly)) c];
  if (q.isEmpty) return all;
  return [
    for (final c in all) if (c.key.startsWith(q)) c,
    for (final c in all) if (!c.key.startsWith(q) && (c.key.contains(q) || tr(c.label).toLowerCase().contains(q))) c,
  ];
}

/// "/case  ลูกค้าแจ้ง…" → (command, args); null when it is not a known command.
({ChatSlashCommand command, String args})? chatParseSlash(String text) {
  final m = RegExp(r'^/([A-Za-z]+)(?:[ \t ]+([\s\S]*))?$').firstMatch(text.trim());
  if (m == null) return null;
  final c = chatSlashCommand(m[1]!);
  if (c == null) return null;
  return (command: c, args: (m[2] ?? '').trim());
}

/// Leading time of "/remind" and "/schedule" text → (at, rest), or null (port of the web parseWhenText).
/// 30m · 2h · 1d · 45 นาที · 2 ชม. · 15:00 · 9.30 · 3pm · พรุ่งนี้ 9:00 · tomorrow 9am · พรุ่งนี้
({DateTime at, String rest})? chatParseWhen(String text, [DateTime? now]) {
  final n = now ?? DateTime.now();
  var s = text.trim();
  var dayShift = 0;
  final tm = RegExp(r'^(พรุ่งนี้|tomorrow|มะรืน)\s*', caseSensitive: false).firstMatch(s);
  if (tm != null) {
    dayShift = tm[1]!.contains('มะรืน') ? 2 : 1;
    s = s.substring(tm[0]!.length);
  }
  if (dayShift == 0) {
    s = s.replaceFirst(RegExp(r'^(?:in|ใน|อีก)\s+', caseSensitive: false), '');
    final rel = RegExp(r'^(\d{1,4})\s*(m|min|mins|minutes?|นาที|h|hr|hrs|hours?|ชม\.?|ชั่วโมง|d|days?|วัน)(?=\s|$)\s*', caseSensitive: false).firstMatch(s);
    if (rel != null) {
      final v = int.parse(rel[1]!);
      final u = rel[2]!.toLowerCase();
      if (v == 0) return null;
      final unit = RegExp(r'^(m|min|นาที)').hasMatch(u)
          ? const Duration(minutes: 1)
          : RegExp(r'^(h|hr|ชม|ชั่วโมง)').hasMatch(u)
              ? const Duration(hours: 1)
              : const Duration(days: 1);
      return (at: n.add(unit * v), rest: s.substring(rel[0]!.length).trim());
    }
  }
  final clock = RegExp(r'^(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|น\.?)?(?=\s|$)\s*', caseSensitive: false).firstMatch(s);
  if (clock != null && (clock[2] != null || clock[3] != null || dayShift > 0)) {
    var h = int.parse(clock[1]!);
    final mi = int.parse(clock[2] ?? '0');
    final ap = (clock[3] ?? '').toLowerCase();
    if (ap == 'pm' && h < 12) h += 12;
    if (ap == 'am' && h == 12) h = 0;
    if (h > 23 || mi > 59) return null;
    var at = DateTime(n.year, n.month, n.day + dayShift, h, mi);
    if (dayShift == 0 && !at.isAfter(n)) at = at.add(const Duration(days: 1)); // 9:00 already passed → tomorrow
    return (at: at, rest: s.substring(clock[0]!.length).trim());
  }
  if (dayShift > 0) return (at: DateTime(n.year, n.month, n.day + dayShift, 9), rest: s.trim());
  return null;
}

/// "🍜 พักเที่ยง" → (emoji 🍜, text พักเที่ยง); no leading emoji → (null, all).
({String? emoji, String text}) chatSplitStatus(String args) {
  final s = args.trim();
  if (s.isEmpty) return (emoji: null, text: '');
  final first = s.runes.first;
  final isEmoji = first >= 0x1F000 || (first >= 0x2300 && first <= 0x2BFF) || (first >= 0x2600 && first <= 0x27BF);
  if (!isEmoji) return (emoji: null, text: s);
  final m = RegExp(r'^(\S+)\s*').firstMatch(s)!;
  return (emoji: m[1], text: s.substring(m[0]!.length));
}

/// User ids in `@[12:name]` / `<@12>` mentions.
List<String> chatMentionIdsIn(String text) =>
    {for (final m in RegExp(r'<@(\d+)>|@\[(\d+):[^\]]*\]').allMatches(text)) m[1] ?? m[2]!}.toList();

/// The chat message posted after a record was created (web format; the
/// `[type:id]` token renders as a link).
String chatSlashMessage(ChatSlashCommand c, String title, String id) => '${c.icon} ${c.announce}: $title. กดดูรายละเอียด: [${c.key == 'task' ? 'activity' : c.module}:$id]';

/// The record request body for [c] (same fields as the web's SlashCommandModal).
Map<String, dynamic> chatSlashPayload(ChatSlashCommand c, Map<String, String> f, {String? ownerId, DateTime? start}) {
  String? v(String k) => (f[k] ?? '').trim().isEmpty ? null : f[k]!.trim();
  return switch (c.key) {
    'activity' || 'task' => {
        'subject': v('subject'),
        'activitytype': c.key == 'task' ? 'Task' : (v('activitytype') ?? 'Task'),
        if (start != null) 'date_start': _naive(toThai(start)),
        'owner': ownerId == null ? null : int.tryParse(ownerId),
      },
    'lead' => {'lead_firstname': v('first'), 'lead_lastname': v('last')},
    'contact' => {'contact_firstname': v('first'), 'contact_lastname': v('last')},
    'account' => {'account_name': v('name')},
    'case' => {'case_name': v('name')},
    'product' => {'product_name_th': v('name'), 'product_name_en': v('name')},
    'service' => {'service_name_th': v('name'), 'service_name_en': v('name')},
    _ => const {},
  };
}

String _naive(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}:00';

/// Form for [c]; creates the record and returns the message to post, or null.
/// [initial] is the text typed after the command ("/lead สมชาย ใจดี" → first + last name).
Future<String?> showChatSlashForm(BuildContext context, ChatSlashCommand c, {String initial = ''}) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _SlashForm(command: c, initial: initial),
  );
}

class _SlashForm extends StatefulWidget {
  const _SlashForm({required this.command, this.initial = ''});
  final ChatSlashCommand command;
  final String initial;

  @override
  State<_SlashForm> createState() => _SlashFormState();
}

class _SlashFormState extends State<_SlashForm> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  String _type = 'Meeting';
  DateTime _start = DateTime.now().add(const Duration(hours: 1));
  var _busy = false;
  String? _error;

  ChatSlashCommand get c => widget.command;
  bool get _isActivity => c.key == 'activity' || c.key == 'task';
  bool get _isPerson => c.key == 'lead' || c.key == 'contact';

  @override
  void initState() {
    super.initState();
    final t = widget.initial.trim();
    if (_isPerson) {
      final parts = t.split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
      if (parts.isNotEmpty) {
        _a.text = parts.first;
        _b.text = parts.skip(1).join(' ');
      }
    } else {
      _a.text = t;
    }
  }

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  Future<void> _pickStart() async {
    final at = await showChatWhenSheet(context, title: 'วันเวลาเริ่ม');
    if (at != null && mounted) setState(() => _start = at);
  }

  Future<void> _save() async {
    final a = _a.text.trim(), b = _b.text.trim();
    if (a.isEmpty && !(_isPerson && b.isNotEmpty)) {
      setState(() => _error = tr('กรอกข้อมูลก่อนบันทึก'));
      return;
    }
    setState(() => (_busy = true, _error = null));
    final config = context.read<AppConfig>();
    final fields = _isActivity
        ? {'subject': a, 'activitytype': _type}
        : _isPerson
            ? {'first': a, 'last': b}
            : {'name': a};
    try {
      final created = await config.apiClient.postEntity(c.module, chatSlashPayload(c, fields, ownerId: config.session.userId, start: _start));
      final id = '${created['id'] ?? (created['data'] is Map ? (created['data'] as Map)['id'] : '') ?? ''}';
      if (id.isEmpty) throw StateError('บันทึกไม่สำเร็จ');
      final title = _isPerson ? [a, b].where((s) => s.isNotEmpty).join(' ') : a;
      if (mounted) Navigator.pop(context, chatSlashMessage(c, title, id));
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _error = e is StateError ? tr(e.message) : formatApiError(e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    InputDecoration deco(String label) => InputDecoration(labelText: tr(label), border: const OutlineInputBorder(), isDense: true);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Text(c.icon, style: const TextStyle(fontSize: 24)),
              const SizedBox(width: 10),
              Expanded(child: Text(tr(c.label), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              Text('/${c.key}', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
            ]),
            const SizedBox(height: 4),
            Text(tr('บันทึกแล้วจะส่งลิงก์รายการเข้าห้องนี้'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 14),
            if (_isActivity) ...[
              TextField(key: const ValueKey('slash-subject'), controller: _a, autofocus: true, decoration: deco('หัวข้อ')),
              if (c.key == 'activity') ...[
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 6, children: [
                  for (final t in const [('Meeting', 'ประชุม'), ('Call', 'โทร'), ('Task', 'งาน'), ('Education', 'อบรม'), ('Personal', 'ส่วนตัว')])
                    ChoiceChip(
                      key: ValueKey('slash-type-${t.$1}'),
                      label: Text(tr(t.$2)),
                      selected: _type == t.$1,
                      onSelected: (_) => setState(() => _type = t.$1),
                    ),
                ]),
              ],
              const SizedBox(height: 8),
              ListTile(
                key: const ValueKey('slash-start'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(NxI.calendarBlank, color: cs.primary),
                title: Text(tr('เริ่ม')),
                trailing: Text(chatWhenLabel(_start), style: theme.textTheme.labelLarge),
                onTap: _pickStart,
              ),
            ] else if (_isPerson) ...[
              TextField(key: const ValueKey('slash-first'), controller: _a, autofocus: true, decoration: deco('ชื่อ')),
              const SizedBox(height: 12),
              TextField(key: const ValueKey('slash-last'), controller: _b, decoration: deco('นามสกุล')),
            ] else
              TextField(
                key: const ValueKey('slash-name'),
                controller: _a,
                autofocus: true,
                decoration: deco(switch (c.key) { 'account' => 'ชื่อลูกค้า', 'case' => 'ชื่อเคส', 'product' => 'ชื่อสินค้า', _ => 'ชื่อบริการ' }),
              ),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: cs.error))),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('slash-save'),
              onPressed: _busy ? null : _save,
              child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('สร้างและส่งเข้าแชท')),
            ),
          ]),
        ),
      ),
    );
  }
}

/// `[lead:12]` style record tokens in chat text.
final chatRecordToken = RegExp(r'\[(activity|task|lead|contact|account|case|product|service):(\d+)\]');

const _recordLabels = {
  'activity': 'เปิดกิจกรรม',
  'task': 'เปิดงาน',
  'lead': 'เปิดผู้มุ่งหวัง',
  'contact': 'เปิดผู้ติดต่อ',
  'account': 'เปิดลูกค้า',
  'case': 'เปิดเคส',
  'product': 'เปิดสินค้า',
  'service': 'เปิดบริการ',
};

/// Replaces record tokens in rendered chat HTML with links (`nextx-record:<module>/<id>`).
String chatRecordLinksToHtml(String html) => html.replaceAllMapped(
      chatRecordToken,
      (m) => '<a href="nextx-record:${m[1] == 'task' ? 'activity' : m[1]}/${m[2]}">🔗 ${tr(_recordLabels[m[1]]!)} #${m[2]}</a>',
    );

/// (module, id) of a `nextx-record:` link, or null.
(String, String)? chatRecordLinkTarget(String url) {
  final m = RegExp(r'^nextx-record:([a-z_]+)/(\d+)$').firstMatch(url);
  return m == null ? null : (m[1]!, m[2]!);
}

/// Scheduled-message strip above the composer: "ตั้งเวลาส่งไว้ N ข้อความ".
class ChatScheduledStrip extends StatelessWidget {
  const ChatScheduledStrip({super.key, required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('chat-scheduled-strip'),
      color: cs.secondaryContainer.withValues(alpha: 0.55),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            Icon(NxI.clock, size: 16, color: cs.onSecondaryContainer),
            const SizedBox(width: 8),
            Expanded(child: Text(tr('ตั้งเวลาส่งไว้ $count ข้อความ'), style: TextStyle(fontSize: 13, color: cs.onSecondaryContainer, fontWeight: FontWeight.w600))),
            Icon(NxI.caretRight, size: 16, color: cs.onSecondaryContainer),
          ]),
        ),
      ),
    );
  }
}
