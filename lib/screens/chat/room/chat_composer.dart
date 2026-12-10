import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/app_config.dart';
import '../../../core/chat_format.dart';
import '../../../core/chat_rules.dart';
import '../../../core/i18n.dart';
import '../../../services/api_client.dart';
import '../../../services/location_service.dart';
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_emoji_picker.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_overlay_panel.dart';
import '../../ai/web_session_screen.dart' show WebSessionScreen;
import 'chat_attachments.dart' show ChatTicker;
import 'chat_message_bubble.dart';

typedef ChatPickedFile = ({Uint8List bytes, String name});

/// Composer: + (camera / photos & videos / files / location), emoji, @mention, formatting,
/// voice message, per-room draft, reply / edit bars.
class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.draftKey,
    required this.members,
    required this.onSend,
    required this.onFiles,
    required this.onVoice,
    this.replyTo,
    this.onCancelReply,
    this.editing,
    this.onCancelEdit,
    this.sending = false,
    this.recorderFactory,
    this.roomId,
    this.threadRootId,
    this.allowBroadcastMentions = true,
    this.onSchedule,
    this.alsoBroadcast,
    this.onAlsoBroadcast,
    this.enabled = true,
    this.disabledText,
  });

  final TextEditingController controller;
  final String draftKey;
  final List<Map<String, dynamic>> members;
  final Future<void> Function(String text, Map<String, String> mentions) onSend;
  final Future<void> Function(List<ChatPickedFile> files) onFiles;
  final Future<void> Function(ChatPickedFile file, Duration duration) onVoice;
  final Map<String, dynamic>? replyTo;
  final VoidCallback? onCancelReply;
  final Map<String, dynamic>? editing;
  final VoidCallback? onCancelEdit;
  final bool sending;

  /// Tests replace the microphone.
  final AudioRecorder Function()? recorderFactory;

  /// Room (and thread) of the draft kept on the server, so it follows me to the web.
  final String? roomId;
  final String? threadRootId;

  /// Offer @here / @channel (not in DMs).
  final bool allowBroadcastMentions;

  /// Long press on send: schedule this text (null = no scheduling).
  final Future<bool> Function(String text, Map<String, String> mentions)? onSchedule;

  /// Thread replies: "also send to the channel" (null = not shown).
  final bool? alsoBroadcast;
  final ValueChanged<bool>? onAlsoBroadcast;

  /// false: read-only room (archived) — a line of text instead of the input.
  final bool enabled;
  final String? disabledText;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  final _focus = FocusNode();
  final Map<String, String> _mentions = {}; // display name → user id
  final Map<String, String> _channels = {}; // #name → room id
  Timer? _draftSave;
  Timer? _serverDraft;
  ApiClient? _api;
  Timer? _userSearch;
  String _serverDraftText = '';
  var _showFormat = false;
  String? _mentionQuery;
  String? _channelQuery;
  String? _emojiQuery;
  List<Map<String, dynamic>> _remoteUsers = const [];
  List<Map<String, dynamic>>? _rooms;

  // voice
  AudioRecorder? _rec;
  ChatTicker? _ticker;
  var _recording = false;
  var _recElapsed = Duration.zero;
  double _level = 0;
  StreamSubscription<Amplitude>? _ampSub;

  TextEditingController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    try {
      _api = context.read<AppConfig>().apiClient;
    } catch (_) {}
    _c.addListener(_onChanged);
    _loadDraft();
  }

  @override
  void dispose() {
    _c.removeListener(_onChanged);
    _draftSave?.cancel();
    _userSearch?.cancel();
    if (_serverDraft?.isActive ?? false) {
      _serverDraft?.cancel();
      _pushServerDraft();
    }
    _saveDraftNow();
    _ampSub?.cancel();
    _rec?.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadDraft() async {
    try {
      final p = await SharedPreferences.getInstance();
      final d = p.getString(widget.draftKey);
      if (d != null && d.isNotEmpty && _c.text.isEmpty && mounted) {
        _c.text = d;
        _c.selection = TextSelection.collapsed(offset: d.length);
        return;
      }
    } catch (_) {}
    // Nothing on this phone: a draft started on the web (or another phone).
    final room = widget.roomId;
    final api = _api;
    if (room == null || api == null || !mounted) return;
    try {
      final drafts = await api.getChatDrafts();
      for (final d in drafts) {
        if ('${d['room_id']}' != room || (d['thread_root_id']?.toString() ?? '') != (widget.threadRootId ?? '')) continue;
        final body = '${d['body'] ?? ''}';
        if (body.trim().isEmpty || _c.text.isNotEmpty || !mounted) return;
        _serverDraftText = body;
        _c.text = body;
        _c.selection = TextSelection.collapsed(offset: body.length);
        return;
      }
    } catch (_) {}
  }

  /// Keeps the server copy of the draft in step (empty clears it).
  void _pushServerDraft() {
    final room = widget.roomId;
    final api = _api;
    if (room == null || api == null || widget.editing != null) return;
    final text = _c.text.trim();
    if (text == _serverDraftText.trim()) return;
    _serverDraftText = text;
    (text.isEmpty ? api.deleteChatDraft(room, threadRootId: widget.threadRootId) : api.putChatDraft(room, text, threadRootId: widget.threadRootId))
        .catchError((Object _) {});
  }

  void _saveDraftNow() {
    if (widget.editing != null) return;
    final text = _c.text;
    SharedPreferences.getInstance().then((p) => text.trim().isEmpty ? p.remove(widget.draftKey) : p.setString(widget.draftKey, text)).catchError((_) => false);
  }

  void _onChanged() {
    _draftSave?.cancel();
    _draftSave = Timer(const Duration(milliseconds: 600), _saveDraftNow);
    if (widget.roomId != null && (_c.text.trim().isNotEmpty || _serverDraftText.isNotEmpty)) {
      _serverDraft?.cancel();
      _serverDraft = Timer(const Duration(seconds: 3), _pushServerDraft);
    }
    // The word being typed: @mention, #channel or :emoji
    final sel = _c.selection;
    String? q, ch, em;
    if (sel.isValid && sel.isCollapsed) {
      final before = _c.text.substring(0, sel.baseOffset.clamp(0, _c.text.length));
      final m = RegExp(r'(^|\s)@([^\s@]{0,30})$').firstMatch(before);
      if (m != null) q = m[2];
      final c = RegExp(r'(^|\s)#([^\s#]{0,30})$').firstMatch(before);
      if (c != null) ch = c[2];
      final e = RegExp(r'(^|\s):([a-z0-9_+-]{2,30})$').firstMatch(before);
      if (e != null) em = e[2];
    }
    if (q != _mentionQuery) {
      _mentionQuery = q;
      _searchUsers(q);
    }
    if (ch != null && _rooms == null) _loadRooms();
    _channelQuery = ch;
    _emojiQuery = em;
    setState(() {});
  }

  /// Few room members match: ask the server for other people of the company.
  void _searchUsers(String? q) {
    _userSearch?.cancel();
    if (q == null || q.length < 2) {
      if (_remoteUsers.isNotEmpty) _remoteUsers = const [];
      return;
    }
    final local = widget.members.where((u) => chatSenderName(u).toLowerCase().contains(q.toLowerCase())).length;
    if (local >= 3) return;
    _userSearch = Timer(const Duration(milliseconds: 350), () async {
      try {
        final api = _api;
        if (api == null) return;
        final users = await api.getUsers(q: q, limit: 8);
        if (!mounted || _mentionQuery != q) return;
        final known = widget.members.map((m) => '${m['user_id'] ?? m['id']}').toSet();
        setState(() => _remoteUsers = [
              for (final u in users)
                if (!known.contains('${u['id']}')) {'user_id': u['id'], 'first_name': u['first_name'], 'last_name': u['last_name'], 'email1': u['email1'] ?? u['email'], '_remote': true},
            ]);
      } catch (_) {}
    });
  }

  Future<void> _loadRooms() async {
    _rooms = const [];
    try {
      final api = _api;
      if (api == null) return;
      final rooms = await api.getChatRooms();
      chatRememberRooms(rooms);
      if (mounted) setState(() => _rooms = [for (final r in rooms) if (!chatRoomIsDirect(r)) r]);
    } catch (_) {}
  }

  void _replace(int start, int end, String text) {
    _c.value = TextEditingValue(
      text: _c.text.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }

  void _insert(String text) {
    final sel = _c.selection;
    final start = sel.isValid ? sel.start : _c.text.length;
    final end = sel.isValid ? sel.end : _c.text.length;
    _replace(start, end, text);
  }

  void _wrap(String open, String close) {
    final sel = _c.selection;
    if (!sel.isValid) return _insert('$open$close');
    final picked = sel.textInside(_c.text);
    _c.value = TextEditingValue(
      text: _c.text.replaceRange(sel.start, sel.end, '$open$picked$close'),
      selection: picked.isEmpty
          ? TextSelection.collapsed(offset: sel.start + open.length)
          : TextSelection(baseOffset: sel.start + open.length, extentOffset: sel.start + open.length + picked.length),
    );
    _focus.requestFocus();
  }

  void _linePrefix(String prefix) {
    final sel = _c.selection;
    final at = sel.isValid ? sel.start : _c.text.length;
    final lineStart = _c.text.lastIndexOf('\n', at - 1) + 1;
    _replace(lineStart, lineStart, prefix);
    _focus.requestFocus();
  }

  /// Replaces the word being typed (from its [trigger] character) with [insert] + a space.
  void _completeWord(String trigger, String insert) {
    final sel = _c.selection;
    final before = _c.text.substring(0, sel.baseOffset);
    final at = before.lastIndexOf(trigger);
    if (at < 0) return;
    final after = _c.text.substring(sel.baseOffset);
    final text = '${before.substring(0, at)}$insert $after';
    _c.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: at + insert.length + 1));
  }

  void _pickMention(Map<String, dynamic> u) {
    final special = u['special']?.toString();
    if (special != null) {
      _completeWord('@', '@$special');
    } else {
      final name = chatSenderName(u);
      _mentions[name] = '${u['user_id'] ?? u['id']}';
      _completeWord('@', '@$name');
    }
    setState(() {
      _mentionQuery = null;
      _remoteUsers = const [];
    });
  }

  void _pickChannel(Map<String, dynamic> r) {
    final name = chatRoomTitle(r).replaceAll(RegExp(r'\s+'), '-');
    _channels[name] = '${r['id']}';
    _completeWord('#', '#$name');
    setState(() => _channelQuery = null);
  }

  void _pickEmoji(String emoji) {
    _completeWord(':', emoji);
    setState(() => _emojiQuery = null);
  }

  /// The text as it goes out: `:codes:` → emoji, `#channel` → link; mentions picked in this message.
  ({String text, Map<String, String> mentions}) _outgoing() {
    var text = chatReplaceShortcodes(_c.text.trim());
    final channels = {for (final e in _channels.entries) if (text.contains('#${e.key}')) e.key: e.value};
    if (channels.isNotEmpty) {
      final origin = WebSessionScreen.webOrigin(context.read<AppConfig>().apiBaseUrl);
      text = chatEncodeChannelLinks(text, channels, origin);
    }
    return (text: text, mentions: {for (final e in _mentions.entries) if (text.contains('@${e.key}')) e.key: e.value});
  }

  Future<void> _clearDraft() async {
    _mentions.clear();
    _channels.clear();
    _serverDraft?.cancel();
    if (_serverDraftText.isNotEmpty && widget.roomId != null) {
      _serverDraftText = '';
      _api?.deleteChatDraft(widget.roomId!, threadRootId: widget.threadRootId).catchError((Object _) {});
    }
    final p = await SharedPreferences.getInstance();
    await p.remove(widget.draftKey);
  }

  Future<void> _send() async {
    if (_c.text.trim().isEmpty || widget.sending) return;
    HapticFeedback.lightImpact();
    final out = _outgoing();
    await widget.onSend(out.text, out.mentions);
    await _clearDraft();
  }

  Future<void> _schedule() async {
    final s = widget.onSchedule;
    if (s == null || _c.text.trim().isEmpty || widget.editing != null) return;
    HapticFeedback.mediumImpact();
    final out = _outgoing();
    if (await s(out.text, out.mentions)) await _clearDraft();
  }

  Future<void> _plus() async {
    _focus.unfocus();
    final choice = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) {
        Widget tile(String key, IconData icon, String label, Color color) => InkWell(
              key: ValueKey('chat-attach-$key'),
              borderRadius: BorderRadius.circular(16),
              onTap: () => Navigator.pop(ctx, key),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  CircleAvatar(radius: 26, backgroundColor: color.withValues(alpha: 0.15), child: Icon(icon, color: color)),
                  const SizedBox(height: 6),
                  Text(tr(label), style: Theme.of(ctx).textTheme.labelMedium),
                ]),
              ),
            );
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              tile('camera', NxI.camera, 'ถ่ายรูป', const Color(0xFF0EA5E9)),
              tile('video', NxI.videoCamera, 'ถ่ายวิดีโอ', const Color(0xFFEF4444)),
              tile('gallery', NxI.images, 'รูป/วิดีโอ', const Color(0xFF8B5CF6)),
              tile('file', NxI.file, 'ไฟล์', const Color(0xFFF59E0B)),
              tile('location', NxI.mapPin, 'ตำแหน่ง', const Color(0xFF10B981)),
            ],
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    try {
      final picker = ImagePicker();
      switch (choice) {
        case 'camera':
          final f = await picker.pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 2560);
          if (f != null) await widget.onFiles([(bytes: await f.readAsBytes(), name: f.name)]);
        case 'video':
          final f = await picker.pickVideo(source: ImageSource.camera, maxDuration: const Duration(minutes: 5));
          if (f != null) await widget.onFiles([(bytes: await f.readAsBytes(), name: f.name)]);
        case 'gallery':
          final list = await picker.pickMultipleMedia(imageQuality: 85, maxWidth: 2560, limit: 10);
          if (list.isNotEmpty) await widget.onFiles([for (final f in list) (bytes: await f.readAsBytes(), name: f.name)]);
        case 'file':
          final r = await FilePicker.platform.pickFiles(withData: true, allowMultiple: true);
          final files = [for (final f in r?.files ?? const <PlatformFile>[]) if (f.bytes != null) (bytes: f.bytes!, name: f.name)];
          if (files.isNotEmpty) await widget.onFiles(files);
        case 'location':
          final fix = await LocationService().currentFix();
          final lat = fix.latitude.toStringAsFixed(6), lng = fix.longitude.toStringAsFixed(6);
          await widget.onSend('📍 ${tr('ตำแหน่งของฉัน')}\nhttps://maps.google.com/?q=$lat,$lng', const {});
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(e is StateError ? e.message : 'ทำรายการไม่สำเร็จ'))));
    }
  }

  Future<void> _emoji() async {
    final e = await showNxEmojiPicker(context);
    if (e != null) {
      _insert(e);
      _focus.requestFocus();
    }
  }

  // ---- voice --------------------------------------------------------------

  Future<void> _startVoice() async {
    final rec = (widget.recorderFactory ?? AudioRecorder.new)();
    try {
      if (!await rec.hasPermission()) {
        await rec.dispose();
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('ไม่ได้รับสิทธิ์ไมโครโฟน'))));
        return;
      }
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/voice-${DateTime.now().millisecondsSinceEpoch}.m4a';
      await rec.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100, numChannels: 1), path: path);
      HapticFeedback.mediumImpact();
      _rec = rec;
      _ampSub = rec.onAmplitudeChanged(const Duration(milliseconds: 150)).listen((a) {
        if (mounted) setState(() => _level = ((a.current + 50) / 50).clamp(0.0, 1.0));
      });
      _ticker = ChatTicker((d) {
        if (mounted) setState(() => _recElapsed = d);
        if (d >= const Duration(minutes: 5)) _stopVoice(send: true);
      })
        ..start();
      setState(() => _recording = true);
    } catch (e) {
      await rec.dispose();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('เริ่มอัดเสียงไม่ได้'))));
    }
  }

  Future<void> _stopVoice({required bool send}) async {
    final rec = _rec;
    if (rec == null) return;
    _rec = null;
    final dur = _ticker?.stop() ?? Duration.zero;
    await _ampSub?.cancel();
    _ampSub = null;
    String? path;
    try {
      path = send ? await rec.stop() : null;
      if (!send) await rec.cancel();
    } catch (_) {}
    await rec.dispose();
    if (mounted) setState(() => _recording = false);
    if (!send || path == null || dur < const Duration(milliseconds: 700)) return;
    final bytes = await File(path).readAsBytes();
    final stamp = DateTime.now().toIso8601String().substring(0, 19).replaceAll(RegExp(r'[-:T]'), '');
    await widget.onVoice((bytes: bytes, name: 'voice-$stamp.m4a'), dur);
    try {
      await File(path).delete();
    } catch (_) {}
  }

  // ---- UI -----------------------------------------------------------------

  Widget _bar({required IconData icon, required String title, required String body, required VoidCallback onClose}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      color: cs.surfaceContainer,
      padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
      child: Row(children: [
        Icon(icon, size: 18, color: cs.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(tr(title), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: cs.primary)),
            Text(body, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ]),
        ),
        IconButton(icon: const Icon(NxI.x, size: 18), onPressed: onClose),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hasText = _c.text.trim().isNotEmpty;
    final reply = widget.replyTo;
    final editing = widget.editing;
    final q = _mentionQuery?.toLowerCase();
    final mentionList = q == null
        ? const <Map<String, dynamic>>[]
        : [
            if (widget.allowBroadcastMentions)
              for (final sp in const ['here', 'channel'])
                if (sp.startsWith(q)) {'special': sp},
            ...widget.members.where((u) => chatSenderName(u).toLowerCase().contains(q)).take(6),
            ..._remoteUsers.take(5),
          ];
    final cq = _channelQuery?.toLowerCase();
    final channelList = cq == null || _rooms == null
        ? const <Map<String, dynamic>>[]
        : _rooms!.where((r) => chatRoomTitle(r).toLowerCase().contains(cq)).take(6).toList();
    final eq = _emojiQuery;
    final emojiList = eq == null ? const <({String code, String emoji})>[] : chatEmojiSuggestions(eq);

    Widget popup(String key, List<Widget> children) => Container(
          key: ValueKey(key),
          constraints: const BoxConstraints(maxHeight: 240),
          margin: const EdgeInsets.symmetric(horizontal: 12),
          child: Material(
            color: cs.surfaceContainerHigh,
            elevation: 6,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: children),
          ),
        );

    if (!widget.enabled) {
      return SafeArea(
        top: false,
        child: Container(
          key: const ValueKey('chat-composer-disabled'),
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
          child: Row(children: [
            Icon(NxI.archive, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(child: Text(widget.disabledText ?? tr('ห้องนี้ถูกเก็บถาวร — อ่านได้อย่างเดียว'), style: TextStyle(color: cs.onSurfaceVariant))),
          ]),
        ),
      );
    }

    // Composer bar: the app's card surface with a hairline on top; the field is the page colour
    // inside it (visible in both themes, no shadow).
    final bar = theme.appBarTheme.backgroundColor ?? cs.surface;
    final fieldBorder = OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: cs.outlineVariant));
    return DecoratedBox(
      decoration: BoxDecoration(color: bar, border: Border(top: BorderSide(color: cs.outlineVariant))),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
      if (mentionList.isNotEmpty)
        popup('chat-mention-list', [
          for (final u in mentionList)
            if (u['special'] != null)
              ListTile(
                dense: true,
                key: ValueKey('chat-mention-${u['special']}'),
                leading: CircleAvatar(radius: 14, backgroundColor: cs.tertiaryContainer, child: Icon(NxI.megaphone, size: 16, color: cs.onTertiaryContainer)),
                title: Text('@${u['special']}'),
                subtitle: Text(u['special'] == 'here' ? tr('แจ้งเตือนคนที่ออนไลน์อยู่ในห้องนี้') : tr('แจ้งเตือนทุกคนในห้องนี้')),
                onTap: () => _pickMention(u),
              )
            else
              ListTile(
                dense: true,
                key: ValueKey('chat-mention-${u['user_id'] ?? u['id']}'),
                leading: NxAvatar(label: chatSenderName(u), size: 28),
                title: Text(chatSenderName(u)),
                subtitle: u['_remote'] == true ? Text(tr('ไม่ได้อยู่ในห้องนี้')) : null,
                onTap: () => _pickMention(u),
              ),
        ]),
      if (channelList.isNotEmpty)
        popup('chat-channel-list', [
          for (final r in channelList)
            ListTile(
              dense: true,
              key: ValueKey('chat-channel-pick-${r['id']}'),
              leading: Icon(NxI.hash, size: 18, color: cs.onSurfaceVariant),
              title: Text(chatRoomTitle(r)),
              onTap: () => _pickChannel(r),
            ),
        ]),
      if (emojiList.isNotEmpty)
        popup('chat-emoji-suggest', [
          for (final e in emojiList)
            ListTile(
              dense: true,
              key: ValueKey('chat-emoji-suggest-${e.code}'),
              leading: Text(e.emoji, style: const TextStyle(fontSize: 22)),
              title: Text(':${e.code}:'),
              onTap: () => _pickEmoji(e.emoji),
            ),
        ]),
      if (widget.alsoBroadcast != null && editing == null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: InkWell(
            key: const ValueKey('chat-also-broadcast'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => widget.onAlsoBroadcast?.call(!widget.alsoBroadcast!),
            child: Row(children: [
              Checkbox(value: widget.alsoBroadcast, onChanged: (v) => widget.onAlsoBroadcast?.call(v ?? false)),
              Flexible(child: Text(tr('ส่งไปที่ห้องด้วย'), style: theme.textTheme.bodyMedium)),
            ]),
          ),
        ),
      if (editing != null)
        _bar(icon: NxI.pencilSimple, title: 'กำลังแก้ไขข้อความ', body: chatPlainText(editing['body']?.toString()), onClose: () => widget.onCancelEdit?.call()),
      if (reply != null && editing == null)
        _bar(
          icon: NxI.reply,
          title: 'ตอบกลับ ${chatSenderName(reply)}',
          body: chatPlainText(reply['body']?.toString()).isNotEmpty
              ? chatPlainText(reply['body']?.toString())
              : chatKindLabel(chatAttachmentKind(chatAttachmentsOf(reply).firstOrNull?['mime_type']?.toString())),
          onClose: () => widget.onCancelReply?.call(),
        ),
      if (_showFormat && !_recording)
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
            IconButton(key: const ValueKey('chat-fmt-bold'), tooltip: tr('ตัวหนา'), icon: const Icon(NxI.textB, size: 20), onPressed: () => _wrap('**', '**')),
            IconButton(key: const ValueKey('chat-fmt-italic'), tooltip: tr('ตัวเอียง'), icon: const Icon(NxI.textItalic, size: 20), onPressed: () => _wrap('_', '_')),
            IconButton(key: const ValueKey('chat-fmt-strike'), tooltip: tr('ขีดฆ่า'), icon: const Icon(Icons.format_strikethrough, size: 20), onPressed: () => _wrap('~~', '~~')),
            IconButton(key: const ValueKey('chat-fmt-code'), tooltip: tr('โค้ด'), icon: const Icon(NxI.code, size: 20), onPressed: () => _wrap('`', '`')),
            IconButton(key: const ValueKey('chat-fmt-codeblock'), tooltip: tr('บล็อกโค้ด'), icon: const Icon(Icons.data_object, size: 20), onPressed: () => _wrap('```\n', '\n```')),
            IconButton(key: const ValueKey('chat-fmt-link'), tooltip: tr('ลิงก์'), icon: const Icon(NxI.link, size: 20), onPressed: () => _wrap('[', '](https://)')),
            IconButton(key: const ValueKey('chat-fmt-ul'), tooltip: tr('รายการ'), icon: const Icon(NxI.listBullets, size: 20), onPressed: () => _linePrefix('- ')),
            IconButton(key: const ValueKey('chat-fmt-ol'), tooltip: tr('รายการลำดับเลข'), icon: const Icon(NxI.listNumbers, size: 20), onPressed: () => _linePrefix('1. ')),
            IconButton(tooltip: tr('อ้างอิง'), icon: const Icon(NxI.quote, size: 20), onPressed: () => _linePrefix('> ')),
            IconButton(tooltip: tr('กล่าวถึง'), icon: const Icon(NxI.at, size: 20), onPressed: () {
              _insert('@');
              _focus.requestFocus();
            }),
          ]),
        ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 8, 8),
          child: _recording
              ? Row(key: const ValueKey('chat-recording'), children: [
                  IconButton(tooltip: tr('ยกเลิก'), icon: Icon(NxI.trash, color: cs.error), onPressed: () => _stopVoice(send: false)),
                  Container(width: 10, height: 10, decoration: BoxDecoration(color: cs.error, shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Text(
                    '${_recElapsed.inMinutes}:${(_recElapsed.inSeconds % 60).toString().padLeft(2, '0')}',
                    style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()], fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Row(children: [
                      for (var i = 0; i < 18; i++)
                        Expanded(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            height: 6 + 22 * _level * (0.5 + 0.5 * ((i * 7) % 5) / 4),
                            decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(2)),
                          ),
                        ),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    key: const ValueKey('chat-voice-send'),
                    tooltip: tr('ส่งข้อความเสียง'),
                    onPressed: () => _stopVoice(send: true),
                    icon: const Icon(NxI.paperPlaneTilt),
                  ),
                ])
              : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  IconButton(
                    key: const ValueKey('chat-plus'),
                    tooltip: tr('แนบ'),
                    onPressed: widget.sending || editing != null ? null : _plus,
                    icon: Icon(NxI.plus, color: cs.primary),
                  ),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('chat-input'),
                      controller: _c,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 6,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: tr('พิมพ์ข้อความ…'),
                        filled: true,
                        fillColor: theme.scaffoldBackgroundColor,
                        isDense: true,
                        contentPadding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
                        border: fieldBorder,
                        enabledBorder: fieldBorder,
                        focusedBorder: fieldBorder.copyWith(borderSide: BorderSide(color: cs.primary.withValues(alpha: 0.6))),
                        suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            key: const ValueKey('chat-format'),
                            tooltip: tr('จัดรูปแบบ'),
                            visualDensity: VisualDensity.standard,
                            icon: Icon(NxI.textT, size: 20, color: _showFormat ? cs.primary : cs.onSurfaceVariant),
                            onPressed: () => setState(() => _showFormat = !_showFormat),
                          ),
                          IconButton(
                            key: const ValueKey('chat-emoji'),
                            tooltip: tr('อิโมจิ'),
                            visualDensity: VisualDensity.standard,
                            icon: Icon(NxI.smiley, size: 20, color: cs.onSurfaceVariant),
                            onPressed: _emoji,
                          ),
                        ]),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                    child: hasText || editing != null
                        ? GestureDetector(
                            key: const ValueKey('chat-send-wrap'),
                            onLongPress: widget.onSchedule == null || editing != null || !hasText ? null : _schedule,
                            // A tooltip would take the long press: the label goes to screen readers instead.
                            child: IconButton.filled(
                              key: const ValueKey('chat-send'),
                              tooltip: widget.onSchedule != null && editing == null ? null : tr('ส่ง'),
                              onPressed: widget.sending || !hasText ? null : _send,
                              icon: widget.sending
                                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                  : Icon(editing != null ? NxI.check : NxI.paperPlaneTilt, semanticLabel: widget.onSchedule != null && editing == null ? tr('ส่ง (กดค้างเพื่อตั้งเวลา)') : null),
                            ),
                          )
                        : IconButton.filledTonal(
                            key: const ValueKey('chat-mic'),
                            tooltip: tr('อัดข้อความเสียง'),
                            onPressed: widget.sending ? null : _startVoice,
                            icon: const Icon(NxI.microphone),
                          ),
                  ),
                ]),
        ),
      ),
    ]),
    );
  }
}
