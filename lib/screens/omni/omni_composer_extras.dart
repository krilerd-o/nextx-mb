import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/i18n.dart';
import '../../core/nx_motion.dart';
import '../../widgets/nx_icons.dart';

/// LINE official sticker packages the Messaging API can send (same list as NEXTX
/// `backend/src/data/lineStickerCatalog.js`).
class OmniStickerPack {
  const OmniStickerPack(this.id, this.name, this.first, this.count);
  final String id;
  final String name;
  final int first;
  final int count;

  List<String> get stickerIds => [for (var i = 0; i < count; i++) '${first + i}'];
}

const kOmniStickerPacks = [
  OmniStickerPack('446', 'มูน', 1988, 40),
  OmniStickerPack('789', 'แซลลี่', 10855, 40),
  OmniStickerPack('1070', 'มูน 2', 17839, 40),
  OmniStickerPack('6136', 'ขอโทษ', 10551376, 24),
  OmniStickerPack('6359', 'บราวน์ & โคนี่', 11069848, 24),
  OmniStickerPack('8515', 'คำสุภาพ', 16581242, 24),
  OmniStickerPack('11537', 'อนิเมะ', 52002734, 40),
  OmniStickerPack('11538', 'ช็อกโก้', 51626494, 40),
];

String omniStickerUrl(String stickerId) => 'https://stickershop.line-scdn.net/stickershop/v1/sticker/$stickerId/ANDROID/sticker.png';

/// Bottom sheet with LINE sticker packs → `(packageId, stickerId)`.
Future<(String, String)?> showOmniStickerPicker(BuildContext context) => showModalBottomSheet<(String, String)>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => const _StickerSheet(),
    );

class _StickerSheet extends StatefulWidget {
  const _StickerSheet();

  @override
  State<_StickerSheet> createState() => _StickerSheetState();
}

class _StickerSheetState extends State<_StickerSheet> {
  var _pack = kOmniStickerPacks.first;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.55,
      child: Column(children: [
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final p in kOmniStickerPacks)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    key: ValueKey('omni-sticker-pack-${p.id}'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _pack = p),
                    child: AnimatedContainer(
                      duration: nxMotion(context, 160),
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: _pack.id == p.id ? cs.primary.withValues(alpha: 0.12) : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: _pack.id == p.id ? cs.primary : Colors.transparent),
                      ),
                      child: SizedBox(width: 44, height: 44, child: CachedNetworkImage(imageUrl: omniStickerUrl('${p.first}'), errorWidget: (_, _, _) => const Icon(NxI.sticker))),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Align(alignment: Alignment.centerLeft, child: Text(tr(_pack.name), style: Theme.of(context).textTheme.labelLarge)),
        ),
        Expanded(
          child: GridView.count(
            crossAxisCount: 4,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            children: [
              for (final s in _pack.stickerIds)
                InkWell(
                  key: ValueKey('omni-sticker-$s'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    HapticFeedback.lightImpact();
                    Navigator.pop(context, (_pack.id, s));
                  },
                  child: Padding(padding: const EdgeInsets.all(4), child: CachedNetworkImage(imageUrl: omniStickerUrl(s), errorWidget: (_, _, _) => const Icon(NxI.sticker))),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

/// Quick replies matching what is typed after "/" (title or text), shown above the composer.
class OmniQuickReplyList extends StatelessWidget {
  const OmniQuickReplyList({super.key, required this.items, required this.query, required this.onPick});
  final List<Map<String, dynamic>> items;
  final String query;
  final ValueChanged<String> onPick;

  static List<Map<String, dynamic>> match(List<Map<String, dynamic>> items, String query) {
    final q = query.trim().toLowerCase();
    return [
      for (final r in items)
        if (q.isEmpty || '${r['title'] ?? ''} ${r['content'] ?? ''}'.toLowerCase().contains(q)) r,
    ].take(8).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final list = match(items, query);
    return Container(
      key: const ValueKey('omni-quick-replies'),
      constraints: const BoxConstraints(maxHeight: 240),
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Material(
        color: cs.surfaceContainerHigh,
        elevation: 6,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: list.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  tr(items.isEmpty ? 'ยังไม่มีข้อความตอบกลับด่วน — เพิ่มได้ที่เว็บ: ตั้งค่า AI › ความรู้ › คำตอบแชทลูกค้า' : 'ไม่พบข้อความตอบกลับด่วน'),
                  style: theme.textTheme.bodySmall,
                ),
              )
            : ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: [
                for (final r in list)
                  ListTile(
                    key: ValueKey('omni-quick-${r['id']}'),
                    dense: true,
                    leading: Icon(NxI.lightning, color: cs.primary, size: 18),
                    title: Text('${r['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${r['content'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
                    onTap: () => onPick('${r['content'] ?? ''}'),
                  ),
              ]),
      ),
    );
  }
}

/// ✨ AI reply drafts as chips above the composer; tap fills the composer.
class OmniSuggestionBar extends StatelessWidget {
  const OmniSuggestionBar({super.key, required this.loading, required this.suggestions, required this.onPick, required this.onClose});
  final bool loading;
  final List<String> suggestions;
  final ValueChanged<String> onPick;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('omni-ai-suggestions'),
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [cs.primary.withValues(alpha: 0.1), cs.tertiary.withValues(alpha: 0.1)]),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(children: [
        Icon(NxI.sparkle, size: 18, color: cs.primary),
        const SizedBox(width: 6),
        Expanded(
          child: loading
              ? Row(children: [
                  SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
                  const SizedBox(width: 8),
                  Text(tr('ไอแซคกำลังร่างคำตอบ…'), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                ])
              : SizedBox(
                  height: 36,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (var i = 0; i < suggestions.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          key: ValueKey('omni-ai-suggestion-$i'),
                          label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 240), child: Text(suggestions[i], maxLines: 1, overflow: TextOverflow.ellipsis)),
                          onPressed: () => onPick(suggestions[i]),
                        ),
                      ),
                  ]),
                ),
        ),
        IconButton(tooltip: tr('ปิด'), visualDensity: VisualDensity.compact, icon: const Icon(NxI.x, size: 16), onPressed: onClose),
      ]),
    );
  }
}
