import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/camp_doc.dart';
import '../../../core/camp_emoji_shortcodes.g.dart';
import '../../../core/chat_format.dart';
import '../../../core/i18n.dart';
import '../../../services/chat_presence.dart';
import '../../../services/location_service.dart';
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_emoji_picker.dart';
import '../../../core/app_theme.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_overlay_panel.dart';
import 'camp_composer_sheets.dart';
import 'camp_editor.dart';
import 'chat_attachments.dart' show ChatTicker;
import 'chat_message_bubble.dart';
import 'chat_rich.dart' show ChatComposerLinkPreview;
import 'chat_v4.dart';
import '../../../widgets/nx_icon_button_style.dart';

export '../../../core/chat_picked_file.dart';
import '../../../core/chat_picked_file.dart';

/// Extra tile in the "+" panel (e.g. Omni Chat: File Manager, coupons).
class ChatAttachExtra {
  const ChatAttachExtra({required this.key, required this.icon, required this.label, required this.color, required this.onTap});
  final String key;
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
}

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
    this.formatting = true,
    this.above,
    this.extraTools = const [],
    this.hintText,
    this.extraAttach = const [],
    this.showLocation = true,
    this.accent,
    this.onSchedule,
    this.onSlash,
    this.isDm = false,
    this.onDraftChanged,
    this.remoteDraft,
    this.richText = false,
    this.broadcasts = false,
    this.searchUsers,
    this.selfId,
    this.recentCanvases,
    this.recentFiles,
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

  /// Markdown formatting bar (team chat). Off for customer chats (LINE / Messenger show plain text).
  final bool formatting;

  /// Shown above the input (quick replies, AI suggestions…).
  final Widget? above;

  /// Extra buttons inside the input, before the emoji button (stickers, AI…).
  final List<Widget> extraTools;

  final String? hintText;

  /// More tiles in the "+" panel, after the built-in ones.
  final List<ChatAttachExtra> extraAttach;

  final bool showLocation;

  /// Tints the input (e.g. amber for internal notes).
  final Color? accent;

  /// Long-press send (and "ตั้งเวลาส่ง" in the + panel): schedule the text.
  /// Returns true when it was scheduled; the input is then cleared.
  final Future<bool> Function(String text, Map<String, String> mentions)? onSchedule;

  /// `/` commands: typing `/` lists them; picking one calls this.
  /// Runs a `/` command with the text typed after it; false = keep the typed text (usage error).
  final Future<bool> Function(ChatSlashCommand command, String args)? onSlash;

  /// DMs: no channel-only commands (/invite, /topic, /leave).
  final bool isDm;

  /// The draft text after each (debounced) save; '' when cleared — sync it to the server.
  final void Function(String text)? onDraftChanged;

  /// The server's draft, used when this device has none.
  final Future<String?> Function()? remoteDraft;

  /// Camp rich editor (like the web composer): formatting is shown while typing and
  /// [controller] holds the stored mrkdwn (`*b*`, `[t](url)`, `@[id:name]`…).
  final bool richText;

  /// @here / @channel / @everyone in the mention list (channel rooms).
  final bool broadcasts;

  /// People outside the room for @mentions (few local matches → ask the server).
  final Future<List<Map<String, dynamic>>> Function(String q)? searchUsers;

  /// Me (left out of the mention list).
  final String? selfId;

  /// Camp "+" sheet: "Canvas ล่าสุด" / "ไฟล์ล่าสุด" — the picked one is put in the message as a link.
  final Future<List<CampPickItem>> Function()? recentCanvases;
  final Future<List<CampPickItem>> Function()? recentFiles;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  /// A link whose preview the user closed (not shown again for that link).
  String? _hiddenLink;

  /// Link to preview: set once typing pauses, so partial URLs are not fetched.
  String? _previewLink;
  Timer? _linkWait;
  final _focus = FocusNode();
  final Map<String, String> _mentions = {}; // display name → user id
  Timer? _draftSave;
  var _showFormat = false;

  /// Camp composer dragged up to full screen.
  var _expanded = false;
  double _dragDy = 0;

  /// Keeps one editor (focus, keyboard, caret) while the composer switches between collapsed and open.
  final _editorKey = GlobalKey(debugLabel: 'camp-composer-editor');
  String? _mentionQuery;
  var _loadingDraft = false;
  String _syncedDraft = '';

  // voice
  AudioRecorder? _rec;
  ChatTicker? _ticker;
  var _recording = false;
  var _recElapsed = Duration.zero;
  double _level = 0;
  StreamSubscription<Amplitude>? _ampSub;

  TextEditingController get _c => widget.controller;

  CampEditorController? _rich;
  var _syncing = false;
  final Map<String, List<Map<String, dynamic>>> _remoteUsers = {};
  Timer? _remoteWait;

  @override
  void initState() {
    super.initState();
    _c.addListener(_onChanged);
    if (widget.richText) {
      _rich = CampEditorController(text: _c.text)..addListener(_onRich);
      _focus.addListener(_onFocus);
    }
    _loadDraft();
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  /// editor → controller (the stored mrkdwn)
  void _onRich() {
    final md = _rich!.mrkdwn;
    if (md != _c.text) {
      _syncing = true;
      _c.value = TextEditingValue(text: md, selection: TextSelection.collapsed(offset: md.length));
      _syncing = false;
    }
    final t = _rich!.trigger;
    if (t?.kind == 'user') _askServer(t!.query);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c.removeListener(_onChanged);
    _rich?.removeListener(_onRich);
    _rich?.dispose();
    _remoteWait?.cancel();
    _linkWait?.cancel();
    _draftSave?.cancel();
    _saveDraftNow();
    _ampSub?.cancel();
    _rec?.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadDraft() async {
    try {
      final p = await SharedPreferences.getInstance();
      var d = p.getString(widget.draftKey);
      if ((d == null || d.isEmpty) && widget.remoteDraft != null) d = await widget.remoteDraft!();
      if (d != null && d.isNotEmpty && _c.text.isEmpty && mounted) {
        _loadingDraft = true;
        _syncedDraft = d.trim();
        _c.text = d;
        _c.selection = TextSelection.collapsed(offset: d.length);
        _loadingDraft = false;
      }
    } catch (_) {}
  }

  void _saveDraftNow() {
    if (widget.editing != null) return;
    final text = _c.text;
    SharedPreferences.getInstance().then((p) => text.trim().isEmpty ? p.remove(widget.draftKey) : p.setString(widget.draftKey, text)).catchError((_) => false);
    final trimmed = text.trim();
    if (trimmed != _syncedDraft) {
      _syncedDraft = trimmed;
      widget.onDraftChanged?.call(trimmed);
    }
  }

  void _onChanged() {
    final rich = _rich;
    if (rich != null && !_syncing && _c.text != rich.mrkdwn) rich.mrkdwn = _c.text;
    _linkWait?.cancel();
    final link = widget.formatting ? chatLinks(_c.text).firstOrNull : null;
    if (link == null) {
      if (_previewLink != null) _previewLink = null;
    } else if (link != _previewLink) {
      _linkWait = Timer(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _previewLink = chatLinks(_c.text).firstOrNull);
      });
    }
    _draftSave?.cancel();
    if (!_loadingDraft) _draftSave = Timer(const Duration(milliseconds: 600), _saveDraftNow);
    // @mention: the word being typed starts with @
    final sel = _c.selection;
    String? q;
    if (rich == null && sel.isValid && sel.isCollapsed) {
      final before = _c.text.substring(0, sel.baseOffset.clamp(0, _c.text.length));
      final m = RegExp(r'(^|\s)@([^\s@]{0,30})$').firstMatch(before);
      if (m != null) q = m[2];
    }
    if (q != _mentionQuery) setState(() => _mentionQuery = q);
    setState(() {});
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

  /// ``` block on its own lines; the selection (if any) goes inside.
  void _codeBlock() {
    final sel = _c.selection;
    final text = _c.text;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final picked = text.substring(start, end);
    final before = start > 0 && text[start - 1] != '\n' ? '\n' : '';
    final block = '$before```\n$picked\n```';
    _c.value = TextEditingValue(
      text: text.replaceRange(start, end, block),
      selection: TextSelection.collapsed(offset: start + before.length + 4 + picked.length),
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

  void _pickMention(Map<String, dynamic> u) {
    final name = chatSenderName(u);
    final id = '${u['user_id'] ?? u['id']}';
    final sel = _c.selection;
    final before = _c.text.substring(0, sel.baseOffset);
    final at = before.lastIndexOf('@');
    final after = _c.text.substring(sel.baseOffset);
    final text = '${before.substring(0, at)}@$name $after';
    _mentions[name] = id;
    _c.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: at + name.length + 2));
    setState(() => _mentionQuery = null);
  }

  // ---- rich editor (Camp) -------------------------------------------------

  /// Few local matches → people from the whole organisation (web shouldAskServerForUsers).
  void _askServer(String q) {
    final search = widget.searchUsers;
    final key = q.trim().toLowerCase();
    if (search == null || key.length < 2 || _remoteUsers.containsKey(key)) return;
    if (_localMatches(key).length >= 5) return;
    _remoteWait?.cancel();
    _remoteWait = Timer(const Duration(milliseconds: 250), () async {
      try {
        final list = await search(key);
        if (mounted) setState(() => _remoteUsers[key] = list);
      } catch (_) {
        _remoteUsers[key] = const [];
      }
    });
  }

  static String _uid(Map<String, dynamic> u) => '${u['user_id'] ?? u['id']}';

  int _score(Map<String, dynamic> u, String q) => [
        campFuzzyScore(chatSenderName(u), q),
        campFuzzyScore('${u['user_name'] ?? u['username'] ?? ''}', q),
        campFuzzyScore('${u['email1'] ?? u['email'] ?? ''}', q),
      ].reduce((a, b) => a > b ? a : b);

  List<Map<String, dynamic>> _localMatches(String q) => [for (final u in widget.members) if (_score(u, q) > 0) u];

  /// Web CampComposer @ list: room members first, then by match; up to 8; then @here / @channel / @everyone.
  List<CampMentionItem> _mentionItems(String query) {
    final q = query.toLowerCase();
    final memberIds = {for (final m in widget.members) _uid(m)};
    final seen = <String>{};
    final people = <({Map<String, dynamic> u, int s, bool member})>[];
    void add(Map<String, dynamic> u, bool member) {
      final id = _uid(u);
      if (id == 'null' || id.isEmpty || !seen.add(id)) return;
      final sc = _score(u, q);
      if (sc > 0) people.add((u: u, s: sc, member: member || memberIds.contains(id)));
    }

    for (final m in widget.members) {
      add(m, true);
    }
    final remoteKey = _remoteUsers.keys.where((k) => q.startsWith(k) || k.startsWith(q)).toList()..sort((a, b) => b.length - a.length);
    for (final k in remoteKey.take(1)) {
      for (final u in _remoteUsers[k]!) {
        if (_uid(u) == widget.selfId) continue;
        add(u, false);
      }
    }
    people.sort((a, b) {
      final m = (b.member ? 1 : 0) - (a.member ? 1 : 0);
      return m != 0 ? m : b.s - a.s;
    });
    // Slack app: @channel / @here first ("Notify channel members"), then people.
    return [
      if (widget.broadcasts)
        for (final k in const ['channel', 'here', 'everyone'])
          if (k.startsWith(q)) CampMentionItem.broadcast(k),
      for (final p in people.take(8))
        CampMentionItem.user(
          id: _uid(p.u),
          label: chatSenderName(p.u),
          sub: '${p.u['user_name'] ?? p.u['email1'] ?? p.u['email'] ?? p.u['position'] ?? ''}',
          member: p.member,
        ),
    ];
  }

  /// :emoji list (web searchEmoji): shortcodes starting with the query first.
  List<MapEntry<String, String>> _emojiItems(String q) {
    final l = q.toLowerCase();
    final starts = <MapEntry<String, String>>[], has = <MapEntry<String, String>>[];
    for (final e in campEmojiShortcodes.entries) {
      if (e.key.startsWith(l)) {
        starts.add(e);
      } else if (e.key.contains(l)) {
        has.add(e);
      }
      if (starts.length >= 8) break;
    }
    return [...starts, ...has].take(8).toList();
  }

  void _pickRich(CampMentionItem item) {
    final r = _rich!;
    if (item.broadcast) {
      r.insertBroadcast(item.id);
    } else {
      r.insertMention(item.id, item.label);
    }
    _focus.requestFocus();
  }

  Future<void> _openLink() async {
    final r = _rich;
    if (r == null) return;
    final ctx = r.linkContext();
    final res = await showCampLinkSheet(context, text: ctx.text, href: ctx.href, editing: ctx.href.isNotEmpty);
    if (res == null || !mounted) return;
    if (res.href.isEmpty) {
      r.removeLink();
    } else {
      r.applyLink(res.text, res.href);
    }
    _focus.requestFocus();
  }

  Future<void> _send() async {
    final text = _c.text.trim();
    if (text.isEmpty || widget.sending) return;
    // "/case ลูกค้าแจ้ง…": the text after the command is its argument (like the web)
    final cmd = widget.onSlash == null || widget.editing != null ? null : chatParseSlash(text);
    if (cmd != null) {
      await _runSlash(cmd.command, cmd.args, restore: _rich?.mrkdwn ?? _c.text);
      return;
    }
    // rich editor: mentions are already @[id:name] tokens in the text
    final mentions = _rich != null ? const <String, String>{} : {for (final e in _mentions.entries) if (text.contains('@${e.key}')) e.key: e.value};
    await widget.onSend(text, mentions);
    _mentions.clear();
    if (_expanded && mounted) setState(() => _expanded = false);
    await _clearDraft();
  }

  Future<void> _clearDraft() async {
    _draftSave?.cancel();
    final p = await SharedPreferences.getInstance();
    await p.remove(widget.draftKey);
    if (_syncedDraft.isNotEmpty) widget.onDraftChanged?.call('');
    _syncedDraft = '';
  }

  Future<void> _schedule() async {
    final text = _c.text.trim();
    final go = widget.onSchedule;
    if (go == null || widget.sending || widget.editing != null) return;
    if (text.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('พิมพ์ข้อความก่อนตั้งเวลาส่ง'))));
      return;
    }
    HapticFeedback.mediumImpact();
    final mentions = _rich != null ? const <String, String>{} : {for (final e in _mentions.entries) if (text.contains('@${e.key}')) e.key: e.value};
    if (await go(text, mentions)) {
      _mentions.clear();
      _c.clear();
      await _clearDraft();
    }
  }

  /// From the list: a command without text runs at once; others become "/key " to type the rest.
  Future<void> _pickSlash(ChatSlashCommand c) async {
    if (c.args == 'none' || c.isCreate) {
      await _runSlash(c, '');
      return;
    }
    final r = _rich;
    if (r != null) {
      r.setSlash(c.key);
    } else {
      _c.value = TextEditingValue(text: '/${c.key} ', selection: TextSelection.collapsed(offset: c.key.length + 2));
    }
    _focus.requestFocus();
  }

  /// Clears the box, runs the command; when the screen says so (wrong / missing text) the text comes back.
  Future<void> _runSlash(ChatSlashCommand c, String args, {String? restore}) async {
    _c.clear();
    _rich?.clear();
    await _clearDraft();
    final done = await widget.onSlash?.call(c, args) ?? true;
    if (!done && restore != null && mounted && _c.text.trim().isEmpty) {
      if (_rich != null) {
        _rich!.mrkdwn = restore;
      } else {
        _c.text = restore;
      }
      _focus.requestFocus();
    }
  }

  Future<void> _plus() async {
    if (_rich != null) return _richPlus();
    _focus.unfocus();
    final choice = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) {
        Widget tile(String key, IconData icon, String label, Color color) => InkWell(
              key: ValueKey('chat-attach-$key'),
              borderRadius: BorderRadius.circular(16),
              onTap: () => Navigator.pop(ctx, key),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                // Scales down instead of overflowing (long labels, large system text).
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    CircleAvatar(radius: 26, backgroundColor: color.withValues(alpha: 0.15), child: Icon(icon, color: color)),
                    const SizedBox(height: 6),
                    Text(tr(label), maxLines: 1, textAlign: TextAlign.center, style: Theme.of(ctx).textTheme.labelMedium),
                  ]),
                ),
              ),
            );
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: GridView.count(
            crossAxisCount: 4,
            childAspectRatio: 0.8,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              tile('camera', NxI.camera, 'ถ่ายรูป', const Color(0xFF0EA5E9)),
              tile('video', NxI.videoCamera, 'ถ่ายวิดีโอ', const Color(0xFFEF4444)),
              tile('gallery', NxI.images, 'รูป/วิดีโอ', const Color(0xFF8B5CF6)),
              tile('file', NxI.file, 'ไฟล์', const Color(0xFFF59E0B)),
              if (widget.showLocation) tile('location', NxI.mapPin, 'ตำแหน่ง', const Color(0xFF10B981)),
              if (widget.onSchedule != null) tile('schedule', NxI.clock, 'ตั้งเวลาส่ง', const Color(0xFF6366F1)),
              if (widget.onSlash != null) tile('slash', NxI.lightning, 'สร้างรายการ', const Color(0xFFEC4899)),
              for (final x in widget.extraAttach) tile('x:${x.key}', x.icon, x.label, x.color),
            ],
          ),
        );
      },
    );
    if (choice == null || !mounted) return;
    if (choice.startsWith('x:')) {
      for (final x in widget.extraAttach) {
        if ('x:${x.key}' == choice) x.onTap();
      }
      return;
    }
    await _runAttach(choice);
  }

  /// Slack-app "+" sheet (camp).
  Future<void> _richPlus() async {
    _focus.unfocus();
    final choice = await showCampPlusSheet(
      context,
      voice: widget.editing == null,
      canvases: widget.recentCanvases != null,
      files: widget.recentFiles != null,
      location: widget.showLocation,
      schedule: widget.onSchedule != null,
      slash: widget.onSlash != null,
      extra: widget.extraAttach,
    );
    if (choice == null || !mounted) return;
    if (choice.startsWith('x:')) {
      for (final x in widget.extraAttach) {
        if ('x:${x.key}' == choice) x.onTap();
      }
      return;
    }
    switch (choice) {
      case 'voice':
        return _startVoice();
      case 'video-clip':
        return _runAttach('video');
      case 'canvases' || 'files':
        final load = choice == 'canvases' ? widget.recentCanvases! : widget.recentFiles!;
        final it = await showCampPickSheet(
          context,
          title: choice == 'canvases' ? 'Canvas ล่าสุด' : 'ไฟล์ล่าสุด',
          empty: choice == 'canvases' ? 'ยังไม่มี Canvas' : 'ยังไม่มีไฟล์ในห้องนี้',
          load: load,
        );
        if (it == null || !mounted) return;
        if (_c.text.isNotEmpty && !_c.text.endsWith(' ') && !_c.text.endsWith('\n')) _rich!.insertText(' ');
        _rich!.applyLink(it.title, it.link);
        _focus.requestFocus();
        return;
    }
    await _runAttach(choice);
  }

  Future<void> _runAttach(String choice) async {
    if (choice == 'schedule') return _schedule();
    if (choice == 'slash') {
      if (_rich != null) {
        _rich!.insertText('/');
        _focus.requestFocus();
        return;
      }
      _c.text = '/';
      _c.selection = const TextSelection.collapsed(offset: 1);
      _focus.requestFocus();
      return;
    }
    try {
      final picker = ImagePicker();
      switch (choice) {
        case 'camera':
          final f = await picker.pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 2560);
          if (f != null) await widget.onFiles([await _xfile(f)]);
        case 'video':
          final f = await picker.pickVideo(source: ImageSource.camera, maxDuration: const Duration(minutes: 5));
          if (f != null) await widget.onFiles([await _xfile(f)]);
        case 'gallery':
          final list = await picker.pickMultipleMedia(imageQuality: 85, maxWidth: 2560, limit: 10);
          if (list.isNotEmpty) await widget.onFiles([for (final f in list) await _xfile(f)]);
        case 'file':
          // the phone keeps the files on disk (big videos are not loaded into memory); web needs the bytes
          final r = await FilePicker.platform.pickFiles(withData: kIsWeb, allowMultiple: true);
          final files = [
            for (final f in r?.files ?? const <PlatformFile>[])
              if (f.bytes != null)
                ChatPickedFile(bytes: f.bytes!, name: f.name)
              else if (f.path != null)
                ChatPickedFile(path: f.path!, name: f.name, size: f.size),
          ];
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
    final e = _rich != null ? await showCampEmojiSheet(context) : await showNxEmojiPicker(context);
    if (e != null) {
      if (_rich != null) {
        _rich!.insertText(e);
      } else {
        _insert(e);
      }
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
    var failed = false;
    try {
      path = send ? await rec.stop() : null;
      if (!send) await rec.cancel();
    } catch (_) {
      failed = send;
    }
    await rec.dispose();
    if (mounted) setState(() => _recording = false);
    if (failed || (send && path == null && dur >= const Duration(milliseconds: 700))) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('บันทึกเสียงไม่สำเร็จ ลองอีกครั้ง'))));
      return;
    }
    if (!send || path == null || dur < const Duration(milliseconds: 700)) return;
    final bytes = await File(path).readAsBytes();
    final stamp = DateTime.now().toIso8601String().substring(0, 19).replaceAll(RegExp(r'[-:T]'), '');
    await widget.onVoice(ChatPickedFile(bytes: bytes, name: 'voice-$stamp.m4a'), dur);
    try {
      await File(path).delete();
    } catch (_) {}
  }

  // ---- UI -----------------------------------------------------------------

  /// Slack-app composer (camp): collapsed it is one row (+ · first line · mic); focused it is a
  /// sheet with a drag handle (drag up = full screen), the editor, then + · Aa · ☺ · @ · / … send.
  /// Aa swaps the tool row for the formatting bar (✕ B I S </> link • 1. quote ```).
  Widget _richBox(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final mq = MediaQuery.of(context);
    final editing = widget.editing;
    final hasText = _c.text.trim().isNotEmpty;
    final accent = widget.accent;
    final focused = _focus.hasFocus;
    final collapsed = !focused && !_expanded && editing == null;
    const green = Color(0xFF007A5A); // Slack send green
    Widget tool(String key, IconData icon, String tip, VoidCallback? onTap, {bool on = false}) => IconButton(
          key: ValueKey(key),
          tooltip: tr(tip),
          visualDensity: VisualDensity.compact,
          style: IconButton.styleFrom(backgroundColor: on ? cs.primary.withValues(alpha: 0.12) : null, minimumSize: const Size(38, 38)),
          icon: Icon(icon, size: 22, color: onTap == null ? cs.onSurfaceVariant.withValues(alpha: 0.4) : (on ? cs.accentInk : cs.onSurfaceVariant)),
          onPressed: onTap,
        );
    final canSchedule = widget.onSchedule != null && editing == null;
    final ready = hasText && !widget.sending;
    final send = GestureDetector(
      key: const ValueKey('chat-send-wrap'),
      onLongPress: canSchedule && !widget.sending ? _schedule : null,
      child: Semantics(
        label: canSchedule ? tr('ส่ง (กดค้างเพื่อตั้งเวลา)') : tr('ส่ง'),
        button: true,
        child: Material(
          color: ready ? green : (dark ? cs.surfaceContainerHighest : const Color(0xFFE8E8E8)),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('chat-send'),
            onTap: ready ? _send : null,
            child: SizedBox(
              width: 36,
              height: 36,
              child: Center(
                child: widget.sending
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Icon(editing != null ? NxI.check : NxI.paperPlaneTilt, size: 18, color: ready ? Colors.white : cs.onSurfaceVariant.withValues(alpha: 0.55)),
              ),
            ),
          ),
        ),
      ),
    );
    final bg = accent != null ? Color.alphaBlend(accent.withValues(alpha: dark ? 0.14 : 0.08), cs.surface) : cs.surface;
    final hint = tr(widget.hintText ?? 'พิมพ์ข้อความ…');
    if (collapsed) {
      return Container(
        key: const ValueKey('chat-composer-collapsed'),
        padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
        decoration: BoxDecoration(color: bg, border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)))),
        child: Row(children: [
          tool('chat-plus', NxI.plus, 'แนบ', widget.sending ? null : _plus),
          Expanded(
            child: KeyedSubtree(
              key: const ValueKey('chat-input'),
              child: KeyedSubtree(key: _editorKey, child: CampEditor(controller: _rich!, focusNode: _focus, placeholder: hint, maxHeight: 40, onLink: _openLink)),
            ),
          ),
          if (hasText) send else tool('chat-mic', NxI.microphone, 'อัดข้อความเสียง', widget.sending ? null : _startVoice),
          ...widget.extraTools,
        ]),
      );
    }
    final fullH = (mq.size.height - mq.viewInsets.bottom - mq.padding.top - 170).clamp(160.0, 4000.0);
    final canSlash = widget.onSlash != null && editing == null;
    return Container(
      key: const ValueKey('chat-composer-open'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.4 : 0.10), blurRadius: 12, offset: const Offset(0, -2))],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        GestureDetector(
          key: const ValueKey('chat-drag'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _expanded = !_expanded),
          onVerticalDragUpdate: (d) => _dragDy += d.delta.dy,
          onVerticalDragStart: (_) => _dragDy = 0,
          onVerticalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (_dragDy < -24 || v < -300) {
              setState(() => _expanded = true);
            } else if (_dragDy > 24 || v > 300) {
              if (_expanded) {
                setState(() => _expanded = false);
              } else {
                _focus.unfocus();
                setState(() {});
              }
            }
          },
          child: SizedBox(
            height: 18,
            child: Center(
              child: Container(width: 36, height: 4, decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2))),
            ),
          ),
        ),
        KeyedSubtree(
          key: const ValueKey('chat-input'),
          child: SizedBox(
            height: _expanded ? fullH : null,
            child: KeyedSubtree(key: _editorKey, child: CampEditor(controller: _rich!, focusNode: _focus, placeholder: hint, maxHeight: _expanded ? fullH : 140, onLink: _openLink)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 8, 6),
          child: Row(children: [
            if (_showFormat) ...[
              tool('chat-format-close', NxI.x, 'ปิดแถบจัดรูปแบบ', () => setState(() => _showFormat = false)),
              Expanded(child: CampFormatBar(controller: _rich!, onLink: _openLink, compact: true)),
            ] else ...[
              tool('chat-plus', NxI.plus, 'แนบ', widget.sending || editing != null ? null : _plus),
              if (widget.formatting) tool('chat-format', NxI.textAa, 'จัดรูปแบบ', () => setState(() => _showFormat = true)),
              tool('chat-emoji', NxI.smiley, 'อิโมจิ', _emoji),
              tool('chat-at', NxI.at, 'กล่าวถึง', () {
                _rich!.insertText(_c.text.isEmpty || _c.text.endsWith(' ') || _c.text.endsWith('\n') ? '@' : ' @');
                _focus.requestFocus();
              }),
              if (canSlash)
                tool('chat-slash-btn', NxI.slashSquare, 'คำสั่ง', hasText ? null : () {
                  _rich!.insertText('/');
                  _focus.requestFocus();
                }),
              ...widget.extraTools,
              const Spacer(),
            ],
            const SizedBox(width: 4),
            send,
          ]),
        ),
      ]),
    );
  }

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
        IconButton(tooltip: tr('ปิด'), icon: const Icon(NxI.x, size: 18), onPressed: onClose),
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
    final mentionList = q == null || _rich != null
        ? const <Map<String, dynamic>>[]
        : widget.members.where((u) => chatSenderName(u).toLowerCase().contains(q)).take(6).toList();
    final trig = _rich?.trigger;
    final richMentions = trig?.kind == 'user' ? _mentionItems(trig!.query) : const <CampMentionItem>[];
    final richEmoji = trig?.kind == 'emoji' ? _emojiItems(trig!.query) : const <MapEntry<String, String>>[];
    final slashList = widget.onSlash == null || editing != null ? const <ChatSlashCommand>[] : chatSlashMatches(_c.text, isDm: widget.isDm);

    Widget popup(String key, List<Widget> rows, {double maxHeight = 260}) => Container(
          key: ValueKey(key),
          constraints: BoxConstraints(maxHeight: maxHeight),
          margin: const EdgeInsets.symmetric(horizontal: 12),
          child: Material(
            color: cs.surfaceContainerHigh,
            elevation: 6,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: rows),
          ),
        );

    // Slack: @ fills the space above the composer; the person's other name in grey on the same line.
    String sub(CampMentionItem it) => it.broadcast ? tr(it.id == 'here' ? 'แจ้งเตือนคนที่ออนไลน์ในห้องนี้' : 'แจ้งเตือนทุกคนในห้องนี้') : it.sub;
    final mq = MediaQuery.of(context);
    final mentionH = (mq.size.height - mq.viewInsets.bottom - mq.padding.top - 260).clamp(200.0, 560.0);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ?widget.above,
      if (richMentions.isNotEmpty)
        popup('chat-mention-list', maxHeight: mentionH, [
          for (final it in richMentions)
            ListTile(
              dense: true,
              key: ValueKey('chat-mention-${it.id}'),
              leading: it.broadcast
                  ? CircleAvatar(radius: 15, backgroundColor: const Color(0xFFE8B42A).withValues(alpha: 0.25), child: const Icon(NxI.megaphone, size: 16))
                  : SizedBox(
                      width: 30,
                      height: 30,
                      child: Stack(clipBehavior: Clip.none, children: [
                        NxAvatar(label: it.label, size: 30, imageUrl: nxUserPhotos[it.id]),
                        if (ChatPresence.instance.isOnline(it.id))
                          Positioned(
                            right: -1,
                            bottom: -1,
                            child: Container(
                              key: ValueKey('chat-mention-online-${it.id}'),
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(color: const Color(0xFF22C55E), shape: BoxShape.circle, border: Border.all(color: cs.surfaceContainerHigh, width: 2)),
                            ),
                          ),
                      ]),
                    ),
              title: Row(children: [
                Flexible(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: it.broadcast ? '@${it.id}' : it.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (sub(it).isNotEmpty) TextSpan(text: '  ${sub(it)}', style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w400)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!it.broadcast && !it.member) ...[
                  const SizedBox(width: 6),
                  Container(
                    key: ValueKey('chat-mention-outside-${it.id}'),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(6)),
                    child: Text(tr('ไม่อยู่ในห้อง'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onTertiaryContainer)),
                  ),
                ],
              ]),
              onTap: () => _pickRich(it),
            ),
        ]),
      if (richEmoji.isNotEmpty)
        popup('chat-emoji-list', [
          for (final e in richEmoji)
            ListTile(
              dense: true,
              key: ValueKey('chat-emoji-${e.key}'),
              leading: Text(e.value, style: const TextStyle(fontSize: 20)),
              title: Text(':${e.key}:'),
              onTap: () {
                _rich!.insertEmojiForTrigger(e.value);
                _focus.requestFocus();
              },
            ),
        ]),
      if (mentionList.isNotEmpty)
        Container(
          key: const ValueKey('chat-mention-list'),
          constraints: const BoxConstraints(maxHeight: 220),
          margin: const EdgeInsets.symmetric(horizontal: 12),
          child: Material(
            color: cs.surfaceContainerHigh,
            elevation: 6,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: [
            for (final u in mentionList)
              ListTile(
                dense: true,
                key: ValueKey('chat-mention-${u['user_id'] ?? u['id']}'),
                leading: NxAvatar(label: chatSenderName(u), size: 28, imageUrl: nxPhotoOf(u)),
                title: Text(chatSenderName(u)),
                onTap: () => _pickMention(u),
              ),
          ]),
          ),
        ),
      if (slashList.isNotEmpty)
        Container(
          key: const ValueKey('chat-slash-list'),
          constraints: const BoxConstraints(maxHeight: 280),
          margin: const EdgeInsets.symmetric(horizontal: 12),
          child: Material(
            color: cs.surfaceContainerHigh,
            elevation: 6,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                child: Text(tr('คำสั่ง'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
              ),
              for (final c in slashList)
                ListTile(
                  dense: true,
                  key: ValueKey('chat-slash-${c.key}'),
                  leading: Text(c.icon, style: const TextStyle(fontSize: 20)),
                  title: Text.rich(TextSpan(children: [
                    TextSpan(text: '/${c.key}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    TextSpan(text: '  ${tr(c.label)}', style: TextStyle(color: cs.onSurfaceVariant)),
                  ])),
                  subtitle: c.desc.isEmpty ? null : Text(tr(c.desc), maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => _pickSlash(c),
                ),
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
      if (widget.formatting && editing == null && !_recording)
        if (_previewLink != null && _previewLink != _hiddenLink && chatLinks(_c.text).firstOrNull == _previewLink)
          ChatComposerLinkPreview(key: ValueKey('link-$_previewLink'), url: _previewLink!, onClose: () => setState(() => _hiddenLink = _previewLink)),
      if (_showFormat && !_recording && _rich == null)
        SizedBox(
          height: 40,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
            IconButton(tooltip: tr('ตัวหนา'), icon: const Icon(NxI.textB, size: 20), onPressed: () => _wrap('**', '**')),
            IconButton(tooltip: tr('ตัวเอียง'), icon: const Icon(NxI.textItalic, size: 20), onPressed: () => _wrap('_', '_')),
            IconButton(tooltip: tr('โค้ด'), icon: const Icon(NxI.code, size: 20), onPressed: () => _wrap('`', '`')),
            IconButton(key: const ValueKey('chat-fmt-codeblock'), tooltip: tr('บล็อกโค้ด'), icon: const Icon(NxI.fileCode, size: 20), onPressed: _codeBlock),
            IconButton(tooltip: tr('ขีดฆ่า'), icon: const Icon(NxI.textStrikethrough, size: 20), onPressed: () => _wrap('~', '~')),
            IconButton(tooltip: tr('รายการ'), icon: const Icon(NxI.listBullets, size: 20), onPressed: () => _linePrefix('- ')),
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
          padding: const EdgeInsets.fromLTRB(4, 6, 8, 8),
          child: _rich != null && !_recording
              ? _richBox(context)
              : _recording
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
                    style: nxFilledIconStyle(context, tonal: false),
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
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.sending || editing != null ? null : _plus,
                    icon: Icon(NxI.plus, color: cs.accentInk),
                  ),
                  Expanded(
                    child: Builder(builder: (context) {
                      final dark = theme.brightness == Brightness.dark;
                      final accent = widget.accent;
                      final fill = accent != null
                          ? Color.alphaBlend(accent.withValues(alpha: dark ? 0.14 : 0.10), dark ? cs.surfaceContainerHighest : cs.surface)
                          : (dark ? cs.surfaceContainerHighest : cs.surface);
                      final line = accent?.withValues(alpha: 0.55) ?? cs.outlineVariant.withValues(alpha: dark ? 0.0 : 0.9);
                      final pill = BorderRadius.circular(22);
                      // Tools step aside while typing so the text gets the room.
                      final tools = [
                        if (!hasText) ...widget.extraTools,
                        if (widget.formatting) IconButton(
                          key: const ValueKey('chat-format'),
                          tooltip: tr('จัดรูปแบบ'),
                          visualDensity: VisualDensity.compact,
                          icon: Icon(NxI.textT, size: 20, color: _showFormat ? cs.accentInk : cs.onSurfaceVariant),
                          onPressed: () => setState(() => _showFormat = !_showFormat),
                        ),
                        IconButton(
                          key: const ValueKey('chat-emoji'),
                          tooltip: tr('อิโมจิ'),
                          visualDensity: VisualDensity.compact,
                          icon: Icon(NxI.smiley, size: 20, color: cs.onSurfaceVariant),
                          onPressed: _emoji,
                        ),
                      ];
                      return TextField(
                        key: const ValueKey('chat-input'),
                        controller: _c,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: 6,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: tr(widget.hintText ?? 'พิมพ์ข้อความ…'),
                          hintMaxLines: 1,
                          filled: true,
                          fillColor: fill,
                          isDense: true,
                          contentPadding: const EdgeInsets.fromLTRB(16, 11, 4, 11),
                          border: OutlineInputBorder(borderRadius: pill, borderSide: BorderSide(color: line)),
                          enabledBorder: OutlineInputBorder(borderRadius: pill, borderSide: BorderSide(color: line)),
                          focusedBorder: OutlineInputBorder(borderRadius: pill, borderSide: BorderSide(color: accent ?? cs.primary.withValues(alpha: dark ? 0.0 : 0.45), width: 1.2)),
                          suffixIcon: Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Row(mainAxisSize: MainAxisSize.min, children: tools),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(width: 4),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                    child: hasText || editing != null
                        ? GestureDetector(
                            key: const ValueKey('chat-send-wrap'),
                            // Long press: pick a time to send (chat_v4). No tooltip then:
                            // its own long press would win.
                            onLongPress: widget.onSchedule == null || editing != null || widget.sending ? null : _schedule,
                            child: Semantics(
                              label: widget.onSchedule != null && editing == null ? tr('ส่ง (กดค้างเพื่อตั้งเวลา)') : null,
                              child: IconButton.filled(
                              style: nxFilledIconStyle(context, tonal: false),
                              key: const ValueKey('chat-send'),
                              tooltip: widget.onSchedule != null && editing == null ? null : tr('ส่ง'),
                              onPressed: widget.sending || !hasText ? null : _send,
                              icon: widget.sending
                                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                  : Icon(editing != null ? NxI.check : NxI.paperPlaneTilt),
                              ),
                            ),
                          )
                        : IconButton.filledTonal(
                            style: nxFilledIconStyle(context, tonal: true),
                            key: const ValueKey('chat-mic'),
                            tooltip: tr('อัดข้อความเสียง'),
                            onPressed: widget.sending ? null : _startVoice,
                            icon: const Icon(NxI.microphone),
                          ),
                  ),
                ]),
        ),
      ),
    ]);
  }
}

/// Thread replies: "also send to #channel" (Slack's checkbox above the composer).
class ChatAlsoSendToggle extends StatelessWidget {
  const ChatAlsoSendToggle({super.key, required this.value, required this.label, required this.onChanged});
  final bool value;
  final String label;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return InkWell(
      key: const ValueKey('chat-also-send'),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        child: Row(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: value ? cs.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: value ? cs.primary : cs.outline, width: 1.6),
            ),
            child: value ? Icon(NxI.check, size: 13, color: cs.onPrimary) : null,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant))),
        ]),
      ),
    );
  }
}

/// A row of the Camp @ list: a person (member or not) or @here / @channel / @everyone.
class CampMentionItem {
  const CampMentionItem.user({required this.id, required this.label, this.sub = '', this.member = true}) : broadcast = false;
  const CampMentionItem.broadcast(this.id)
      : label = '@$id',
        sub = '',
        member = true,
        broadcast = true;
  final String id;
  final String label;
  final String sub;
  final bool member;
  final bool broadcast;
}

/// Camera / gallery pick → a disk-backed file (web: in memory).
Future<ChatPickedFile> _xfile(XFile f) async => kIsWeb || f.path.isEmpty
    ? ChatPickedFile(bytes: await f.readAsBytes(), name: f.name)
    : ChatPickedFile(path: f.path, name: f.name, size: await f.length());
