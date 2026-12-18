import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../../core/app_config.dart';
import '../../../core/chat_format.dart';
import '../../../core/chat_upload_plan.dart' show uniqueChatAttachments;
import '../../../core/i18n.dart';
import '../../../widgets/nx_attachments.dart' show NxImageCaption, openNxImageViewer;
import '../../../widgets/nx_file_type_icon.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_markdown.dart' show NxCodeBlock;
import '../../../widgets/nx_media.dart';
import 'chat_file_viewer.dart';
import 'chat_press_menus.dart';
import 'chat_rich.dart' show ChatLinkCard;

/// Attachments of one message: images as a grid, then videos, voice messages and files.
class ChatAttachments extends StatelessWidget {
  const ChatAttachments({super.key, required this.attachments, required this.mine, this.caption});
  final List<Map<String, dynamic>> attachments;
  final bool mine;

  /// Sender + time (and a jump back to the message) for the photo viewer.
  final NxImageCaption? caption;

  @override
  Widget build(BuildContext context) {
    final api = context.read<AppConfig>().apiClient;
    String kindOf(Map<String, dynamic> a) => chatAttachmentKind(a['mime_type']?.toString(), a['file_name']?.toString());
    final all = uniqueChatAttachments(attachments);
    final images = all.where((a) => kindOf(a) == 'image').toList();
    final others = all.where((a) => kindOf(a) != 'image').toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (images.isNotEmpty) ChatImageGrid(images: images, caption: caption),
        for (final a in others)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: switch (kindOf(a)) {
              'audio' => ChatVoicePlayer(url: api.chatFileUrl(a['file_path']?.toString()), name: a['file_name']?.toString(), mine: mine),
              'video' => SizedBox(
                width: 240,
                child: ChatVideoCard(
                  url: api.chatFileUrl(a['file_path']?.toString()),
                  name: a['file_name']?.toString(),
                  size: int.tryParse('${a['file_size'] ?? ''}'),
                  thumbUrls: (a['thumb_path']?.toString() ?? '').isEmpty ? const [] : api.chatFileUrls(a['thumb_path'].toString()),
                  durationMs: int.tryParse('${a['duration_ms'] ?? ''}'),
                  aspect: chatVideoAspect(a['width'], a['height']),
                ),
              ),
              _ => ChatFileCard(attachment: a, mine: mine),
            },
          ),
      ],
    );
  }
}

/// Square (1:1) picture tiles: 1 large, 2 side by side, 3+ in a 2×2 grid ("+N" on the 4th).
/// Tiles load the server's small JPEG preview (`thumb_path`) first, so a phone does not pull
/// 3–10 MB originals for a 118 px square; the viewer opens the original.
class ChatImageGrid extends StatelessWidget {
  const ChatImageGrid({super.key, required this.images, this.caption});
  final List<Map<String, dynamic>> images;
  final NxImageCaption? caption;

  @override
  Widget build(BuildContext context) {
    final api = context.read<AppConfig>().apiClient;
    String thumb(Map<String, dynamic> a) => a['thumb_path']?.toString() ?? '';
    // HEIC / TIFF / BMP may not decode on the phone: view the server preview of those
    final urls = [
      for (final a in images)
        thumb(a).isNotEmpty && !chatImageDecodable(a['file_name']?.toString() ?? '') ? api.chatFileUrl(thumb(a)) : api.chatFileUrl(a['file_path']?.toString()),
    ];
    final names = [for (final a in images) a['file_name']?.toString() ?? ''];
    List<String> tileUrls(Map<String, dynamic> a) => [
          if (thumb(a).isNotEmpty) ...api.chatFileUrls(thumb(a)),
          ...api.chatFileUrls(a['file_path']?.toString()),
        ];
    Widget tile(int i, {double? w, double? h, int extra = 0}) => GestureDetector(
          key: ValueKey('chat-img-$i'),
          onTap: () => openNxImageViewer(context, urls, i, names: names, caption: caption),
          // long press: view / save / share / copy link / browser (the web's right-click menu)
          onLongPress: () => showChatMediaMenu(
            context,
            url: api.chatFileUrl(images[i]['file_path']?.toString()),
            name: names[i],
            video: false,
            onView: () => openNxImageViewer(context, urls, i, names: names, caption: caption),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: w,
              height: h,
              child: Stack(fit: StackFit.expand, children: [
                ChatNetworkImage(urls: tileUrls(images[i]), decodeWidth: (w ?? 240) >= 200 ? 720 : 400),
                if (extra > 0)
                  Container(
                    color: Colors.black45,
                    alignment: Alignment.center,
                    child: Text('+$extra', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
                  ),
              ]),
            ),
          ),
        );
    if (images.length == 1) {
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: tile(0, w: 220, h: 220),
      );
    }
    // Squares: 2 side by side, 3 = two + one, 4+ = 2×2 with "+N".
    const gap = 3.0, w = 118.0;
    Widget body;
    if (images.length == 2) {
      body = Row(mainAxisSize: MainAxisSize.min, children: [tile(0, w: w, h: w), const SizedBox(width: gap), tile(1, w: w, h: w)]);
    } else if (images.length == 3) {
      body = SizedBox(
        width: w * 2 + gap,
        child: Wrap(spacing: gap, runSpacing: gap, children: [for (var i = 0; i < 3; i++) tile(i, w: w, h: w)]),
      );
    } else {
      body = SizedBox(
        width: w * 2 + gap,
        child: Wrap(spacing: gap, runSpacing: gap, children: [
          // "+N" counts the 4th tile too (8 images → 3 + "+5"), like the web
          for (var i = 0; i < 4; i++) tile(i, w: w, h: w, extra: i == 3 && images.length > 4 ? images.length - 3 : 0),
        ]),
      );
    }
    return Padding(padding: const EdgeInsets.only(top: 4), child: body);
  }
}

/// Card shape from the video's size: landscape as is, portrait capped at 3:4.
double chatVideoAspect(dynamic w, dynamic h) {
  final a = num.tryParse('${w ?? ''}'), b = num.tryParse('${h ?? ''}');
  if (a == null || b == null || a <= 0 || b <= 0) return 16 / 10;
  return (a / b).clamp(3 / 4, 2.0).toDouble();
}

/// Video message: a 16:9 dark card with a big play button, name and size.
class ChatVideoCard extends StatelessWidget {
  const ChatVideoCard({super.key, required this.url, this.name, this.size, this.thumbUrls = const [], this.durationMs, this.aspect = 16 / 10});
  final String url;
  final String? name;
  final int? size;

  /// Poster frame made by the server on upload (empty on older servers).
  final List<String> thumbUrls;
  final int? durationMs;
  final double aspect;

  @override
  Widget build(BuildContext context) {
    final n = name ?? 'video';
    final mb = size == null || size! <= 0 ? '' : (size! >= 1 << 20 ? '${(size! / (1 << 20)).toStringAsFixed(1)} MB' : '${(size! / 1024).ceil()} KB');
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Material(
        color: const Color(0xFF0F172A),
        child: InkWell(
          key: ValueKey('chat-video-$url'),
          onTap: () => openNxVideoPlayer(context, url, name: n),
          onLongPress: () => showChatMediaMenu(context, url: url, name: n, video: true, onView: () => openNxVideoPlayer(context, url, name: n)),
          child: AspectRatio(
            aspectRatio: aspect,
            child: Stack(fit: StackFit.expand, children: [
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF1E293B), Color(0xFF312E81)]),
                ),
              ),
              if (thumbUrls.isNotEmpty) ChatNetworkImage(key: const ValueKey('chat-video-thumb'), urls: thumbUrls),
              if (durationMs != null && durationMs! > 0)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    key: const ValueKey('chat-video-duration'),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.62), borderRadius: BorderRadius.circular(8)),
                    child: Text(
                      chatDuration(durationMs! / 1000),
                      style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                  ),
                ),
              Center(
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), shape: BoxShape.circle, boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 12)]),
                  child: const Icon(NxI.play, color: Color(0xFF0F172A), size: 28),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 18, 12, 9),
                  decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black54])),
                  child: Row(children: [
                    const Icon(NxI.videoCamera, size: 15, color: Colors.white),
                    const SizedBox(width: 6),
                    Expanded(child: Text(n, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600))),
                    if (mb.isNotEmpty) Text(mb, style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Tries each URL in turn until one loads (static /uploads first, then /api/chat/upload).
class ChatNetworkImage extends StatefulWidget {
  const ChatNetworkImage({super.key, required this.urls, this.fit = BoxFit.cover, this.decodeWidth = 720});
  final List<String> urls;
  final BoxFit fit;

  /// Pixels wide the picture is decoded at (a tile needs far fewer than the original has).
  final int decodeWidth;

  /// Screenshot tests: serve local images instead of the network.
  @visibleForTesting
  static ImageProvider Function(String url)? debugImage;

  @override
  State<ChatNetworkImage> createState() => _ChatNetworkImageState();
}

class _ChatNetworkImageState extends State<ChatNetworkImage> {
  var _i = 0;

  @override
  Widget build(BuildContext context) {
    if (_i >= widget.urls.length) {
      return ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: const Center(child: Icon(NxI.image)));
    }
    final debug = ChatNetworkImage.debugImage;
    if (debug != null) return Image(image: debug(widget.urls[_i]), fit: widget.fit);
    final bg = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Image(
      image: ResizeImage(CachedNetworkImageProvider(widget.urls[_i]), width: widget.decodeWidth, policy: ResizeImagePolicy.fit),
      key: ValueKey(widget.urls[_i]),
      fit: widget.fit,
      gaplessPlayback: true,
      // a soft grey box while loading, then a short fade (no blank hole, no jump)
      frameBuilder: (_, child, frame, sync) => sync
          ? child
          : Stack(fit: StackFit.passthrough, children: [
              ColoredBox(color: bg),
              AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 180), child: child),
            ]),
      errorBuilder: (_, _, _) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _i++);
        });
        return const SizedBox(width: 48, height: 48);
      },
    );
  }
}

String _fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// Voice message: play / pause, seekable bars, time and speed (only one plays at a time).
class ChatVoicePlayer extends StatefulWidget {
  const ChatVoicePlayer({super.key, required this.url, this.name, this.mine = false});
  final String url;
  final String? name;
  final bool mine;

  @override
  State<ChatVoicePlayer> createState() => _ChatVoicePlayerState();
}

class _ChatVoicePlayerState extends State<ChatVoicePlayer> {
  static _ChatVoicePlayerState? _playing;
  VideoPlayerController? _c;
  var _loading = false;
  var _failed = false;
  var _rate = 1.0;
  late final List<double> _bars = _shape(widget.name ?? widget.url);

  static List<double> _shape(String seed) {
    var h = 2166136261;
    for (final c in seed.codeUnits) {
      h = ((h ^ c) * 16777619) & 0xffffffff;
    }
    return List.generate(28, (_) {
      h = ((h ^ (h >> 13)) * 1274126177) & 0xffffffff;
      return 0.25 + (h % 1000) / 1333;
    });
  }

  @override
  void dispose() {
    if (_playing == this) _playing = null;
    _c?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_failed) {
      final uri = Uri.tryParse(widget.url);
      if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication);
      return;
    }
    var c = _c;
    if (c == null) {
      setState(() => _loading = true);
      c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
      try {
        await c.initialize();
        c.addListener(() {
          if (!mounted) return;
          final v = c!.value;
          if (v.isCompleted && v.position >= v.duration) {
            c.pause();
            c.seekTo(Duration.zero);
          }
          setState(() {});
        });
        _c = c;
      } catch (_) {
        await c.dispose();
        if (mounted) setState(() => _failed = true);
        return;
      } finally {
        if (mounted) setState(() => _loading = false);
      }
    }
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      final other = _playing;
      if (other != null && other != this) await other._c?.pause();
      _playing = this;
      await c.setPlaybackSpeed(_rate);
      await c.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final v = _c?.value;
    final pos = v?.position ?? Duration.zero;
    final dur = v?.duration ?? Duration.zero;
    final progress = dur.inMilliseconds > 0 ? pos.inMilliseconds / dur.inMilliseconds : 0.0;
    final fg = widget.mine ? cs.onPrimary : cs.onSurface;
    final active = widget.mine ? cs.onPrimary : cs.primary;
    final idle = fg.withValues(alpha: 0.3);
    return SizedBox(
      width: 236,
      child: Row(children: [
        InkResponse(
          key: const ValueKey('chat-voice-play'),
          onTap: _toggle,
          radius: 22,
          child: CircleAvatar(
            radius: 18,
            backgroundColor: widget.mine ? cs.onPrimary.withValues(alpha: 0.2) : cs.primary,
            child: _loading
                ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: widget.mine ? cs.onPrimary : cs.onPrimary))
                : Icon(_failed ? NxI.downloadSimple : (v?.isPlaying == true ? NxI.pause : NxI.play), size: 18, color: cs.onPrimary),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: GestureDetector(
            onTapDown: (d) {
              final box = context.findRenderObject() as RenderBox?;
              final c = _c;
              if (box == null || c == null || dur == Duration.zero) return;
              final w = box.size.width - 44 - 8 - 52;
              final f = ((d.localPosition.dx) / (w <= 0 ? 1 : w)).clamp(0.0, 1.0);
              c.seekTo(dur * f);
            },
            child: SizedBox(
              height: 28,
              child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                for (var i = 0; i < _bars.length; i++)
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      height: 28 * _bars[i],
                      decoration: BoxDecoration(color: i / _bars.length <= progress ? active : idle, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 34,
          child: Text(_failed ? tr('เปิด') : _fmt(pos > Duration.zero ? pos : dur), style: TextStyle(fontSize: 11, color: fg.withValues(alpha: 0.8), fontFeatures: const [FontFeature.tabularFigures()])),
        ),
        GestureDetector(
          onTap: () {
            setState(() => _rate = _rate == 1 ? 1.5 : _rate == 1.5 ? 2 : 1);
            _c?.setPlaybackSpeed(_rate);
          },
          child: Text('${_rate == _rate.roundToDouble() ? _rate.toInt() : _rate}×', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
        ),
      ]),
    );
  }
}

String _size(dynamic raw) {
  final n = num.tryParse('${raw ?? ''}') ?? 0;
  if (n <= 0) return '';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(n < 10240 ? 1 : 0)} KB';
  return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
}

class ChatFileCard extends StatelessWidget {
  const ChatFileCard({super.key, required this.attachment, required this.mine});
  final Map<String, dynamic> attachment;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final api = context.read<AppConfig>().apiClient;
    final name = attachment['file_name']?.toString() ?? 'ไฟล์';
    final url = api.chatFileUrl(attachment['file_path']?.toString());
    final fg = mine ? cs.onPrimary : cs.onSurface;
    final code = chatCodeFileLook(name);
    return Material(
      color: mine ? cs.onPrimary.withValues(alpha: 0.14) : cs.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          if (code != null) return showChatCodeFile(context, attachment);
          await openChatFile(context, url: url, name: name, mime: attachment['mime_type']?.toString());
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            NxFileTypeIcon(
              key: code != null ? const ValueKey('chat-code-file') : ValueKey('chat-file-icon-${nxFileType(name, attachment['mime_type']?.toString())}'),
              name: name,
              mime: attachment['mime_type']?.toString(),
              size: 38,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13)),
                Text(
                  [nxFileTypeLabel(name, attachment['mime_type']?.toString(), thai: !L10n.isEn), _size(attachment['file_size'])].where((x) => x.isNotEmpty).join(' · '),
                  style: TextStyle(color: fg.withValues(alpha: 0.7), fontSize: 11),
                ),
              ]),
            ),
            const SizedBox(width: 8),
            Icon(code != null ? NxI.eye : NxI.downloadSimple, size: 18, color: fg.withValues(alpha: 0.8)),
          ]),
        ),
      ),
    );
  }
}

/// Code/text files: short badge + colour, or null for other files.
(String, Color)? chatCodeFileLook(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  const looks = <String, (String, int)>{
    'js': ('JS', 0xFFCA8A04), 'mjs': ('JS', 0xFFCA8A04), 'ts': ('TS', 0xFF2563EB), 'tsx': ('TSX', 0xFF2563EB), 'jsx': ('JSX', 0xFF0891B2),
    'dart': ('DART', 0xFF0284C7), 'py': ('PY', 0xFF2563EB), 'java': ('JAVA', 0xFFB45309), 'kt': ('KT', 0xFF7C3AED), 'swift': ('SWIFT', 0xFFEA580C),
    'go': ('GO', 0xFF0891B2), 'rs': ('RS', 0xFF9A3412), 'php': ('PHP', 0xFF6D28D9), 'rb': ('RB', 0xFFDC2626), 'c': ('C', 0xFF475569),
    'cpp': ('C++', 0xFF475569), 'cs': ('C#', 0xFF7C3AED), 'sql': ('SQL', 0xFF0F766E), 'sh': ('SH', 0xFF334155), 'json': ('JSON', 0xFF16A34A),
    'yaml': ('YAML', 0xFFDB2777), 'yml': ('YAML', 0xFFDB2777), 'xml': ('XML', 0xFFEA580C), 'html': ('HTML', 0xFFE11D48), 'css': ('CSS', 0xFF2563EB),
    'md': ('MD', 0xFF334155), 'txt': ('TXT', 0xFF64748B), 'log': ('LOG', 0xFF64748B), 'csv': ('CSV', 0xFF15803D),
  };
  final l = looks[ext];
  return l == null ? null : (l.$1, Color(l.$2));
}

/// Opens a code/text attachment in a sheet with highlighting + copy.
Future<void> showChatCodeFile(BuildContext context, Map<String, dynamic> attachment) {
  final api = context.read<AppConfig>().apiClient;
  final name = attachment['file_name']?.toString() ?? 'file';
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  final text = api.getChatFileText(attachment['file_path']?.toString() ?? '');
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => SizedBox(
      height: MediaQuery.sizeOf(ctx).height * 0.8,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
          child: Row(children: [
            Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
            IconButton(
              tooltip: tr('เปิดด้วยแอปอื่น'),
              icon: const Icon(NxI.arrowSquareOut),
              onPressed: () async {
                final uri = Uri.tryParse(api.chatFileUrl(attachment['file_path']?.toString()));
                if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication);
              },
            ),
          ]),
        ),
        Expanded(
          child: FutureBuilder<String>(
            future: text,
            builder: (ctx, snap) {
              if (snap.hasError) return Center(child: Text(tr('เปิดไฟล์ไม่สำเร็จ')));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                child: NxCodeBlock(key: const ValueKey('chat-code-preview'), code: snap.data!, language: ext == 'yml' ? 'yaml' : ext),
              );
            },
          ),
        ),
      ]),
    ),
  );
}

/// Link card under a message: see [ChatLinkCard] (kept for older callers).
class ChatLinkPreview extends StatelessWidget {
  const ChatLinkPreview({super.key, required this.url, required this.mine});
  final String url;
  final bool mine;

  @override
  Widget build(BuildContext context) => ChatLinkCard(url: url);
}

/// Keeps a ticking clock for "recording 0:12".
class ChatTicker {
  ChatTicker(this.onTick);
  final void Function(Duration) onTick;
  Timer? _t;
  final _sw = Stopwatch();
  void start() {
    _sw
      ..reset()
      ..start();
    _t = Timer.periodic(const Duration(milliseconds: 200), (_) => onTick(_sw.elapsed));
  }

  Duration stop() {
    _t?.cancel();
    _sw.stop();
    return _sw.elapsed;
  }
}
