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

import '../../../core/chat_format.dart';
import '../../../core/i18n.dart';
import '../../../services/location_service.dart';
import '../../../widgets/nx_avatar.dart';
import '../../../widgets/nx_emoji_picker.dart';
import '../../../core/app_theme.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_overlay_panel.dart';
import 'chat_attachments.dart' show ChatTicker;
import 'chat_message_bubble.dart';
import 'chat_rich.dart' show ChatComposerLinkPreview;
import 'chat_v4.dart';
import '../../../widgets/nx_icon_button_style.dart';

typedef ChatPickedFile = ({Uint8List bytes, String name});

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
    this.onDraftChanged,
    this.remoteDraft,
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
  final Future<void> Function(ChatSlashCommand command)? onSlash;

  /// The draft text after each (debounced) save; '' when cleared — sync it to the server.
  final void Function(String text)? onDraftChanged;

  /// The server's draft, used when this device has none.
  final Future<String?> Function()? remoteDraft;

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

  @override
  void initState() {
    super.initState();
    _c.addListener(_onChanged);
    _loadDraft();
  }

  @override
  void dispose() {
    _c.removeListener(_onChanged);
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
    if (sel.isValid && sel.isCollapsed) {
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

  Future<void> _send() async {
    final text = _c.text.trim();
    if (text.isEmpty || widget.sending) return;
    final mentions = {for (final e in _mentions.entries) if (text.contains('@${e.key}')) e.key: e.value};
    await widget.onSend(text, mentions);
    _mentions.clear();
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
    final mentions = {for (final e in _mentions.entries) if (text.contains('@${e.key}')) e.key: e.value};
    if (await go(text, mentions)) {
      _mentions.clear();
      _c.clear();
      await _clearDraft();
    }
  }

  Future<void> _pickSlash(ChatSlashCommand c) async {
    _c.clear();
    _focus.unfocus();
    await widget.onSlash?.call(c);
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
    if (choice == 'schedule') return _schedule();
    if (choice == 'slash') {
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
    final mentionList = q == null
        ? const <Map<String, dynamic>>[]
        : widget.members.where((u) => chatSenderName(u).toLowerCase().contains(q)).take(6).toList();
    final slashList = widget.onSlash == null || editing != null ? const <ChatSlashCommand>[] : chatSlashMatches(_c.text);

    return Column(mainAxisSize: MainAxisSize.min, children: [
      ?widget.above,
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
                leading: NxAvatar(label: chatSenderName(u), size: 28),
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
                child: Text(tr('คำสั่ง · สร้างรายการแล้วส่งเข้าแชท'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              ),
              for (final c in slashList)
                ListTile(
                  dense: true,
                  key: ValueKey('chat-slash-${c.key}'),
                  leading: Text(c.icon, style: const TextStyle(fontSize: 20)),
                  title: Text(tr(c.label)),
                  trailing: Text('/${c.key}', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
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
      if (_showFormat && !_recording)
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
