import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/chat_format.dart';
import '../../../core/i18n.dart';
import '../../../widgets/nx_icons.dart';
import 'chat_composer.dart' show ChatPickedFile;

/// True for picked photos and videos (they get the preview sheet before sending).
bool chatPickedIsMedia(ChatPickedFile f) {
  final k = chatAttachmentKind(null, f.name);
  return k == 'image' || k == 'video';
}

/// What the preview sheet returns: the files left after removing some, plus a caption.
typedef ChatMediaSend = ({List<ChatPickedFile> files, String caption});

/// Preview of picked photos/videos before sending (Slack/LINE style): a large
/// preview, a strip of thumbnails to switch or remove, a caption field and Send.
Future<ChatMediaSend?> showChatMediaPreview(BuildContext context, List<ChatPickedFile> files, {String? roomName}) {
  return showModalBottomSheet<ChatMediaSend>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0xFF0B0F17),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (_) => ChatMediaPreview(files: files, roomName: roomName),
  );
}

class ChatMediaPreview extends StatefulWidget {
  const ChatMediaPreview({super.key, required this.files, this.roomName});
  final List<ChatPickedFile> files;
  final String? roomName;

  @override
  State<ChatMediaPreview> createState() => _ChatMediaPreviewState();
}

class _ChatMediaPreviewState extends State<ChatMediaPreview> {
  late final List<ChatPickedFile> _files = [...widget.files];
  final _caption = TextEditingController();
  final _pages = PageController();
  int _at = 0;

  @override
  void dispose() {
    _caption.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _remove(int i) {
    setState(() {
      _files.removeAt(i);
      if (_at >= _files.length) _at = _files.isEmpty ? 0 : _files.length - 1;
    });
    if (_files.isEmpty) {
      Navigator.of(context).pop();
    } else if (_pages.hasClients) {
      _pages.jumpToPage(_at);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final h = MediaQuery.sizeOf(context).height;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SizedBox(
        height: (h * 0.82).clamp(420.0, 760.0),
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
            child: Row(children: [
              IconButton(
                key: const ValueKey('chat-media-close'),
                tooltip: tr('ปิด'),
                icon: const Icon(NxI.x, color: Colors.white),
                onPressed: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(
                    tr('${_files.length} รายการ'),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                  if (widget.roomName != null)
                    Text(tr('ส่งไปที่ ${widget.roomName}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 12)),
                ]),
              ),
              IconButton(
                key: const ValueKey('chat-media-remove'),
                tooltip: tr('เอาออก'),
                icon: const Icon(NxI.trash, color: Colors.white),
                onPressed: () => _remove(_at),
              ),
            ]),
          ),
          Expanded(
            child: PageView.builder(
              controller: _pages,
              itemCount: _files.length,
              onPageChanged: (i) => setState(() => _at = i),
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.all(12),
                child: Center(child: ClipRRect(borderRadius: BorderRadius.circular(14), child: _MediaView(file: _files[i], large: true))),
              ),
            ),
          ),
          if (_files.length > 1)
            SizedBox(
              height: 72,
              child: ListView.separated(
                key: const ValueKey('chat-media-strip'),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                itemCount: _files.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => GestureDetector(
                  key: ValueKey('chat-media-thumb-$i'),
                  onTap: () {
                    setState(() => _at = i);
                    _pages.animateToPage(i, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 60,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: i == _at ? cs.primary : Colors.transparent, width: 2.4),
                    ),
                    child: ClipRRect(borderRadius: BorderRadius.circular(8), child: _MediaView(file: _files[i])),
                  ),
                ),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 10, 10),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('chat-media-caption'),
                    controller: _caption,
                    minLines: 1,
                    maxLines: 4,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: tr('เพิ่มคำอธิบาย…'),
                      hintStyle: const TextStyle(color: Colors.white54),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.1),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: const ValueKey('chat-media-send'),
                  style: FilledButton.styleFrom(shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12)),
                  onPressed: () => Navigator.of(context).pop((files: _files, caption: _caption.text.trim())),
                  icon: const Icon(NxI.send, size: 18),
                  label: Text(tr('ส่ง ${_files.length}')),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _MediaView extends StatelessWidget {
  const _MediaView({required this.file, this.large = false});
  final ChatPickedFile file;
  final bool large;

  @override
  Widget build(BuildContext context) {
    if (chatAttachmentKind(null, file.name) == 'image') {
      // decoded at screen size (a 12 MP photo is not decoded in full for a thumbnail)
      final ImageProvider img = ResizeImage(
        file.inMemory || file.path == null ? MemoryImage(file.bytes) : FileImage(File(file.path!)),
        width: large ? 1440 : 240,
        policy: ResizeImagePolicy.fit,
      );
      return Image(
        image: img,
        fit: large ? BoxFit.contain : BoxFit.cover,
        width: large ? null : double.infinity,
        height: large ? null : double.infinity,
        errorBuilder: (_, _, _) => _placeholder(NxI.image),
      );
    }
    return _placeholder(NxI.play, video: true);
  }

  Widget _placeholder(IconData icon, {bool video = false}) {
    final kb = file.size >= 1 << 20 ? '${(file.size / (1 << 20)).toStringAsFixed(1)} MB' : '${(file.size / 1024).ceil()} KB';
    return Container(
      width: large ? 320 : double.infinity,
      height: large ? 200 : double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF1E293B), Color(0xFF312E81)]),
      ),
      alignment: Alignment.center,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: large ? 56 : 26,
          height: large ? 56 : 26,
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), shape: BoxShape.circle),
          child: Icon(icon, size: large ? 28 : 14, color: const Color(0xFF0F172A)),
        ),
        if (large) ...[
          const SizedBox(height: 10),
          Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          Text(video ? '${tr('วิดีโอ')} · $kb' : kb, style: const TextStyle(color: Colors.white60, fontSize: 12)),
        ],
      ]),
    );
  }
}
