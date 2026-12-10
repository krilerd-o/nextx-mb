import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_rules.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_emoji_picker.dart';
import '../../widgets/nx_icons.dart';
import '../profile/notification_prefs_screen.dart';
import 'chat_drafts_screen.dart';
import 'chat_sheets.dart';

/// Quick statuses (emoji, text, how long).
const chatQuickStatuses = <({String emoji, String text, String expiry})>[
  (emoji: '🗓️', text: 'ติดประชุม', expiry: '1h'),
  (emoji: '🚗', text: 'กำลังเดินทาง', expiry: '30m'),
  (emoji: '🤒', text: 'ลาป่วย', expiry: 'today'),
  (emoji: '🌴', text: 'ลาพักร้อน', expiry: 'never'),
  (emoji: '🏠', text: 'ทำงานจากที่บ้าน', expiry: 'today'),
];

/// "You": my status (emoji, text, until), active / away, pause notifications, settings.
class ChatYouScreen extends StatefulWidget {
  const ChatYouScreen({super.key});

  @override
  State<ChatYouScreen> createState() => _ChatYouScreenState();
}

class _ChatYouScreenState extends State<ChatYouScreen> {
  Map<String, dynamic> _me = const {};
  bool _loading = true;

  ApiClient get _api => chatApi(context);
  String? get _uid => context.read<AppConfig>().session.userId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final all = await _api.getPresence();
      final mine = all['$_uid'];
      if (mounted) setState(() => _me = mine is Map ? Map<String, dynamic>.from(mine) : const {});
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  DateTime? _date(String k) => DateTime.tryParse('${_me[k] ?? ''}')?.toLocal();

  bool get _statusLive {
    final exp = _date('status_expires_at');
    return exp == null || exp.isAfter(DateTime.now());
  }

  String get _emoji => _statusLive ? '${_me['status_emoji'] ?? ''}' : '';
  String get _text => _statusLive ? '${_me['status_message'] ?? ''}' : '';

  Future<void> _save({String? status, String? emoji, String? text, DateTime? expires, DateTime? dnd, bool keepStatus = true, bool keepDnd = true}) async {
    HapticFeedback.selectionClick();
    try {
      final out = await _api.setPresence(
        status: status ?? '${_me['status'] ?? 'online'}',
        statusEmoji: keepStatus ? (emoji ?? (_emoji.isEmpty ? null : _emoji)) : emoji,
        statusMessage: keepStatus ? (text ?? _text) : text,
        statusExpiresAt: keepStatus ? (expires ?? _date('status_expires_at')) : expires,
        dndUntil: keepDnd ? (dnd ?? (chatDndActive(_me['dnd_until']) ? _date('dnd_until') : null)) : dnd,
      );
      if (mounted) setState(() => _me = {..._me, ...out});
    } catch (e) {
      if (mounted) chatSnack(context, formatApiError(e));
    }
  }

  Future<void> _editStatus() async {
    final r = await showChatSheet<({String emoji, String text, DateTime? until})>(context, (ctx) => _StatusEditor(emoji: _emoji, text: _text));
    if (r == null) return;
    await _save(emoji: r.emoji.isEmpty ? null : r.emoji, text: r.text, expires: r.until, keepStatus: false);
  }

  Future<void> _pause() async {
    final at = await showChatTimeSheet(context, title: 'หยุดการแจ้งเตือนชั่วคราว', presets: chatDndPresets(DateTime.now()), keyPrefix: 'chat-dnd');
    if (at == null) return;
    await _save(dnd: at, keepDnd: false);
    if (mounted) chatSnack(context, 'หยุดแจ้งเตือนถึง ${chatShortWhen(at)}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final session = context.read<AppConfig>().session;
    final name = session.displayName ?? '';
    final away = _me['status'] == 'away';
    final dnd = chatDndActive(_me['dnd_until']);
    final dndUntil = _date('dnd_until');
    final exp = _date('status_expires_at');
    return Scaffold(
      appBar: const NxAppHeader(title: 'คุณ'),
      body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        const SizedBox(height: 8),
        ListTile(
          minTileHeight: 72,
          leading: Stack(clipBehavior: Clip.none, children: [
            NxAvatar(label: name.isEmpty ? '?' : name, size: 52),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: away ? cs.surface : const Color(0xFF16A34A),
                  shape: BoxShape.circle,
                  border: Border.all(color: away ? cs.outline : cs.surface, width: 2.5),
                ),
              ),
            ),
          ]),
          title: Text(name, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          subtitle: Text(tr(away ? 'ไม่อยู่' : 'ออนไลน์')),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Material(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              key: const ValueKey('chat-you-status'),
              borderRadius: BorderRadius.circular(16),
              onTap: _editStatus,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(children: [
                  Text(_emoji.isEmpty ? '🙂' : _emoji, style: const TextStyle(fontSize: 22)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_text.isEmpty ? tr('ตั้งสถานะ…') : _text, style: theme.textTheme.bodyLarge?.copyWith(color: _text.isEmpty ? cs.onSurfaceVariant : null)),
                      if (_text.isNotEmpty && exp != null) Text(tr('ถึง ${chatShortWhen(exp)}'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                    ]),
                  ),
                  if (_text.isNotEmpty || _emoji.isNotEmpty)
                    IconButton(
                      key: const ValueKey('chat-you-status-clear'),
                      tooltip: tr('ล้างสถานะ'),
                      icon: const Icon(NxI.x),
                      onPressed: () => _save(text: '', keepStatus: false),
                    ),
                ]),
              ),
            ),
          ),
        ),
        SwitchListTile(
          key: const ValueKey('chat-you-away'),
          secondary: const Icon(NxI.moon),
          title: Text(tr('ตั้งเป็นไม่อยู่')),
          subtitle: Text(tr('คนอื่นจะเห็นว่าคุณไม่อยู่')),
          value: away,
          onChanged: _loading ? null : (v) => _save(status: v ? 'away' : 'online'),
        ),
        ListTile(
          key: const ValueKey('chat-you-dnd'),
          minTileHeight: 56,
          leading: Icon(dnd ? NxI.bellSlash : NxI.bell, color: dnd ? cs.primary : null),
          title: Text(tr(dnd ? 'หยุดแจ้งเตือนอยู่' : 'หยุดการแจ้งเตือนชั่วคราว')),
          subtitle: dnd && dndUntil != null ? Text(tr('ถึง ${chatShortWhen(dndUntil)}')) : null,
          trailing: dnd
              ? TextButton(key: const ValueKey('chat-you-dnd-resume'), onPressed: () => _save(keepDnd: false), child: Text(tr('เปิดต่อ')))
              : const Icon(NxI.caretRight),
          onTap: dnd ? null : _pause,
        ),
        const Divider(),
        ListTile(
          key: const ValueKey('chat-you-notif-settings'),
          minTileHeight: 56,
          leading: const Icon(NxI.bellRinging),
          title: Text(tr('ตั้งค่าการแจ้งเตือน')),
          trailing: const Icon(NxI.caretRight),
          onTap: () => nxPush<void>(context, const NotificationPrefsScreen()),
        ),
        ListTile(
          key: const ValueKey('chat-you-drafts'),
          minTileHeight: 56,
          leading: const Icon(NxI.paperPlaneTilt),
          title: Text(tr('ฉบับร่างและตั้งเวลา')),
          trailing: const Icon(NxI.caretRight),
          onTap: () => nxPush<void>(context, const ChatDraftsScreen()),
        ),
      ]),
    );
  }
}

class _StatusEditor extends StatefulWidget {
  const _StatusEditor({required this.emoji, required this.text});
  final String emoji;
  final String text;

  @override
  State<_StatusEditor> createState() => _StatusEditorState();
}

class _StatusEditorState extends State<_StatusEditor> {
  late String _emoji = widget.emoji;
  late final _text = TextEditingController(text: widget.text);
  var _expiry = 'today';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  DateTime? get _until => chatStatusExpiryPresets(DateTime.now()).firstWhere((p) => p.key == _expiry).at;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('ตั้งสถานะ'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          Row(children: [
            IconButton.filledTonal(
              key: const ValueKey('chat-status-emoji'),
              iconSize: 22,
              onPressed: () async {
                final e = await showNxEmojiPicker(context);
                if (e != null) setState(() => _emoji = e);
              },
              icon: Text(_emoji.isEmpty ? '🙂' : _emoji, style: const TextStyle(fontSize: 22)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('chat-status-text'),
                controller: _text,
                maxLength: 100,
                decoration: InputDecoration(hintText: tr('สถานะของคุณ'), counterText: ''),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          for (final q in chatQuickStatuses)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Text(q.emoji, style: const TextStyle(fontSize: 22)),
              title: Text(tr(q.text)),
              onTap: () => setState(() {
                _emoji = q.emoji;
                _text.text = tr(q.text);
                _expiry = q.expiry;
              }),
            ),
          const SizedBox(height: 4),
          Text(tr('ล้างสถานะหลังจาก'), style: theme.textTheme.labelLarge),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            for (final p in chatStatusExpiryPresets(DateTime.now()))
              ChoiceChip(key: ValueKey('chat-status-exp-${p.key}'), label: Text(tr(p.label)), selected: _expiry == p.key, onSelected: (_) => setState(() => _expiry = p.key)),
          ]),
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('chat-status-save'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.pop(context, (emoji: _emoji, text: _text.text.trim(), until: _until)),
            child: Text(tr('บันทึก')),
          ),
        ]),
      ),
    );
  }
}
