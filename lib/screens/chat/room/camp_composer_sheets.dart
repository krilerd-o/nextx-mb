import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/camp_emoji_shortcodes.g.dart';
import '../../../core/i18n.dart';
import '../../../widgets/nx_emoji_picker.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_skeleton.dart';
import 'chat_composer.dart' show ChatAttachExtra;

/// A recent canvas / file offered by the "+" sheet; picking it puts [link] in the message.
class CampPickItem {
  const CampPickItem({required this.id, required this.title, required this.link, this.sub = '', this.icon = NxI.file});
  final String id;
  final String title;
  final String sub;
  final String link;
  final IconData icon;
}

/// Slack-app "+" sheet: photos & videos (camera · gallery), record audio / video, upload a file,
/// then recent canvases / files and the app's extras (location, schedule, create…).
/// Returns the chosen key: camera, video, gallery, voice, file, canvases, files, location,
/// schedule, slash or `x:<extra key>`.
Future<String?> showCampPlusSheet(
  BuildContext context, {
  bool voice = true,
  bool canvases = false,
  bool files = false,
  bool location = false,
  bool schedule = false,
  bool slash = false,
  List<ChatAttachExtra> extra = const [],
}) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final cs = theme.colorScheme;
      Widget tile(String key, IconData icon, String label) => Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Material(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  key: ValueKey('chat-attach-$key'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.pop(ctx, key),
                  child: SizedBox(
                    height: 92,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(icon, size: 26, color: cs.onSurface),
                      const SizedBox(height: 8),
                      Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium),
                    ]),
                  ),
                ),
              ),
            ),
          );
      Widget row(String key, IconData icon, String label) => ListTile(
            key: ValueKey('chat-attach-$key'),
            dense: true,
            visualDensity: const VisualDensity(vertical: -1),
            leading: Icon(icon, size: 22, color: cs.onSurface),
            title: Text(tr(label), style: theme.textTheme.bodyLarge),
            onTap: () => Navigator.pop(ctx, key),
          );
      final more = [
        if (location) row('location', NxI.mapPin, 'ส่งตำแหน่ง'),
        if (schedule) row('schedule', NxI.clock, 'ตั้งเวลาส่ง'),
        if (slash) row('slash', NxI.lightning, 'สร้างรายการ'),
        for (final x in extra) row('x:${x.key}', x.icon, x.label),
      ];
      return SingleChildScrollView(
        key: const ValueKey('chat-plus-sheet'),
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
            child: Row(children: [
              Expanded(child: Text(tr('รูปและวิดีโอ'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
              TextButton(key: const ValueKey('chat-attach-gallery-all'), onPressed: () => Navigator.pop(ctx, 'gallery'), child: Text(tr('ดูแกลเลอรี'))),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              tile('camera', NxI.camera, 'ถ่ายรูป'),
              tile('video', NxI.videoCamera, 'ถ่ายวิดีโอ'),
              tile('gallery', NxI.images, 'คลังรูป'),
            ]),
          ),
          const SizedBox(height: 8),
          const Divider(height: 16),
          if (voice) row('voice', NxI.microphone, 'บันทึกข้อความเสียง'),
          row('video-clip', NxI.videoCamera, 'บันทึกคลิปวิดีโอ'),
          row('file', NxI.uploadSimple, 'อัปโหลดไฟล์'),
          if (canvases || files) ...[
            const Divider(height: 16),
            if (canvases) row('canvases', NxI.notePencil, 'Canvas ล่าสุด'),
            if (files) row('files', NxI.stack, 'ไฟล์ล่าสุด'),
          ],
          if (more.isNotEmpty) ...[const Divider(height: 16), ...more],
        ]),
      );
    },
  );
}

/// List of recent canvases / files; returns the picked one.
Future<CampPickItem?> showCampPickSheet(BuildContext context, {required String title, required Future<List<CampPickItem>> Function() load, required String empty}) {
  return showModalBottomSheet<CampPickItem>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.6,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(tr(title), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
          Expanded(
            child: FutureBuilder<List<CampPickItem>>(
              future: load(),
              builder: (context, snap) {
                if (snap.hasError) return Center(child: Text(tr('โหลดไม่สำเร็จ')));
                if (!snap.hasData) return const NxSkeletonRows(count: 5, style: NxSkelRowStyle.flat, trailing: NxSkelTrailing.none);
                final list = snap.data!;
                if (list.isEmpty) return Center(child: Text(tr(empty), style: TextStyle(color: theme.colorScheme.onSurfaceVariant)));
                return ListView(key: const ValueKey('chat-pick-list'), children: [
                  for (final it in list)
                    ListTile(
                      key: ValueKey('chat-pick-${it.id}'),
                      leading: Icon(it.icon),
                      title: Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: it.sub.isEmpty ? null : Text(it.sub, maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () => Navigator.pop(ctx, it),
                    ),
                ]);
              },
            ),
          ),
        ]),
      );
    },
  );
}

const _recentKey = 'camp_emoji_recent';

/// Remembers a picked emoji (newest first, 16 kept) for "ใช้บ่อย".
Future<void> campRememberEmoji(String e) async {
  try {
    final p = await SharedPreferences.getInstance();
    final list = [e, ...?p.getStringList(_recentKey)?.where((x) => x != e)].take(16).toList();
    await p.setStringList(_recentKey, list);
  } catch (_) {}
}

/// Shortcodes for a native emoji (search by name), built once.
final Map<String, List<String>> _namesByEmoji = () {
  final m = <String, List<String>>{};
  for (final e in campEmojiShortcodes.entries) {
    m.putIfAbsent(e.value, () => []).add(e.key);
  }
  return m;
}();

/// Emoji matching [q] by shortcode (`thumbs`, `fire`…), names starting with it first.
List<String> campEmojiSearch(String q, {int limit = 60}) {
  final l = q.trim().toLowerCase().replaceAll(':', '');
  if (l.isEmpty) return const [];
  final starts = <String>[], has = <String>[];
  for (final e in campEmojiShortcodes.entries) {
    if (e.key.startsWith(l)) {
      if (!starts.contains(e.value)) starts.add(e.value);
    } else if (e.key.contains(l) && !has.contains(e.value)) {
      has.add(e.value);
    }
  }
  return [...starts, ...has.where((e) => !starts.contains(e))].take(limit).toList();
}

/// Slack-app emoji sheet: search, category tabs, "ใช้บ่อย", drag up to full screen.
Future<String?> showCampEmojiSheet(BuildContext context) async {
  List<String> recent = const [];
  try {
    recent = (await SharedPreferences.getInstance()).getStringList(_recentKey) ?? const [];
  } catch (_) {}
  if (!context.mounted) return null;
  final picked = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      minChildSize: 0.35,
      maxChildSize: 1,
      snap: true,
      snapSizes: const [0.6],
      builder: (ctx, scroll) => _EmojiSheet(scroll: scroll, recent: recent),
    ),
  );
  if (picked != null) await campRememberEmoji(picked);
  return picked;
}

class _EmojiSheet extends StatefulWidget {
  const _EmojiSheet({required this.scroll, required this.recent});
  final ScrollController scroll;
  final List<String> recent;

  @override
  State<_EmojiSheet> createState() => _EmojiSheetState();
}

class _EmojiSheetState extends State<_EmojiSheet> {
  String _q = '';
  final _keys = [for (var i = 0; i <= nxEmojiCategories.length; i++) GlobalKey()];

  static const _icons = [NxI.smiley, NxI.hand, NxI.heart, NxI.pawPrint, NxI.briefcase];

  void _jump(int i) {
    final ctx = _keys[i].currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget grid(List<String> list) => GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          children: [
            for (final e in list)
              InkResponse(
                key: ValueKey('camp-emoji-$e'),
                radius: 24,
                onTap: () => Navigator.pop(context, e),
                child: Center(child: Text(e, style: const TextStyle(fontSize: 28))),
              ),
          ],
        );
    Widget head(Key key, String t) => Padding(
          key: key,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Text(tr(t), style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600)),
        );
    final found = campEmojiSearch(_q);
    return Material(
      key: const ValueKey('camp-emoji-sheet'),
      color: cs.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: CustomScrollView(controller: widget.scroll, slivers: [
        SliverPersistentHeader(
          pinned: true,
          delegate: _HeaderDelegate(
            height: 118,
            child: ColoredBox(
              color: cs.surface,
              child: Column(children: [
                Container(
                  margin: const EdgeInsets.only(top: 8, bottom: 8),
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: TextField(
                    key: const ValueKey('camp-emoji-search'),
                    onChanged: (v) => setState(() => _q = v),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: tr('ค้นหาอีโมจิ'),
                      prefixIcon: const Icon(NxI.magnifyingGlass, size: 20),
                      filled: true,
                      fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                if (_q.trim().isEmpty)
                  SizedBox(
                    height: 36,
                    child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                      if (widget.recent.isNotEmpty)
                        IconButton(key: const ValueKey('camp-emoji-tab-recent'), tooltip: tr('ใช้บ่อย'), visualDensity: VisualDensity.compact, icon: Icon(NxI.clock, size: 20, color: cs.onSurfaceVariant), onPressed: () => _jump(0)),
                      for (var i = 0; i < nxEmojiCategories.length; i++)
                        IconButton(
                          key: ValueKey('camp-emoji-tab-$i'),
                          tooltip: tr(nxEmojiCategories[i].$2),
                          visualDensity: VisualDensity.compact,
                          icon: Icon(_icons[i % _icons.length], size: 20, color: cs.onSurfaceVariant),
                          onPressed: () => _jump(i + 1),
                        ),
                    ]),
                  ),
              ]),
            ),
          ),
        ),
        if (_q.trim().isNotEmpty)
          SliverToBoxAdapter(
            child: found.isEmpty
                ? Padding(padding: const EdgeInsets.all(32), child: Center(child: Text(tr('ไม่พบอีโมจิ'), style: TextStyle(color: cs.onSurfaceVariant))))
                : Padding(padding: const EdgeInsets.only(top: 8), child: grid(found)),
          )
        else ...[
          if (widget.recent.isNotEmpty) SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [head(_keys[0], 'ใช้บ่อย'), grid(widget.recent)])),
          for (var i = 0; i < nxEmojiCategories.length; i++)
            SliverToBoxAdapter(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [head(_keys[i + 1], nxEmojiCategories[i].$2), grid(nxEmojiCategories[i].$3)]),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ]),
    );
  }
}

class _HeaderDelegate extends SliverPersistentHeaderDelegate {
  _HeaderDelegate({required this.height, required this.child});
  final double height;
  final Widget child;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => SizedBox(height: height, child: child);
  @override
  bool shouldRebuild(covariant _HeaderDelegate old) => old.child != child || old.height != height;
}

/// Used by tests: shortcode names for an emoji.
List<String> campEmojiNames(String e) => _namesByEmoji[e] ?? const [];
