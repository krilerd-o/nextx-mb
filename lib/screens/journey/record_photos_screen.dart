import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../services/photo_pipeline.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_attachments.dart';
import '../../widgets/nx_icons.dart';
import '../calendar/visit_photo_flow.dart' show PhotoSource;
import '../calendar/visit_photo_grid.dart' show confirmDeleteVisitPhoto, showVisitPhotoActions;
import 'journey_photos.dart';

/// Every photo of a record on one page (a job can hold 500+): a lazy grid
/// (only the visible thumbnails load), add by camera / Fast Take / gallery,
/// tap to swipe through them, long-press to delete.
///
/// Two ways to add:
/// - [module] + [id]: the record photo upload (job evidence photos; other
///   records get the photos as a comment), with live progress;
/// - [onAdd]: the page's own flow (a visit's photos).
class RecordPhotosScreen extends StatefulWidget {
  const RecordPhotosScreen({
    super.key,
    required this.title,
    required this.photos,
    required this.reload,
    this.module,
    this.id,
    this.canEdit = false,
    this.onAdd,
    this.onDelete,
  });

  final String title;
  final List<Map<String, dynamic>> photos;

  /// Fresh photo list (after an upload / delete).
  final Future<List<Map<String, dynamic>>> Function() reload;
  final String? module;
  final String? id;
  final bool canEdit;
  final Future<void> Function(PhotoSource source)? onAdd;
  final Future<bool> Function(Map<String, dynamic> photo)? onDelete;

  @override
  State<RecordPhotosScreen> createState() => _RecordPhotosScreenState();
}

/// Opens [RecordPhotosScreen] for a job / quotation / any CRM record.
Future<void> openRecordPhotos(
  BuildContext context, {
  required String module,
  required String id,
  required List<Map<String, dynamic>> photos,
  required Future<List<Map<String, dynamic>>> Function() reload,
  bool canEdit = false,
  String title = 'รูปภาพ',
}) {
  return nxPush<void>(
    context,
    RecordPhotosScreen(
      title: title,
      photos: photos,
      reload: reload,
      module: module,
      id: id,
      canEdit: canEdit,
      onDelete: module == 'job' && canEdit ? (p) => deleteJobPhoto(context, id, p) : null,
    ),
  );
}

class _RecordPhotosScreenState extends State<RecordPhotosScreen> {
  late List<Map<String, dynamic>> _photos = widget.photos;
  PhotoBatch? _batch;
  bool _busy = false;

  @override
  void dispose() {
    _batch?.removeListener(_tick);
    super.dispose();
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    try {
      final list = await widget.reload();
      if (mounted) setState(() => _photos = list);
    } catch (_) {}
  }

  PhotoBatch _newBatch(bool withLocation) {
    final b = newJourneyPhotoBatch(context, module: widget.module!, id: widget.id!, withLocation: withLocation, onFinished: _finished);
    _batch?.removeListener(_tick);
    _batch = b..addListener(_tick);
    return b;
  }

  Future<void> _finished(PhotoBatch b) async {
    final text = await finishJourneyPhotoBatch(context.read<AppConfig>().apiClient, b, module: widget.module!, id: widget.id!);
    await _refresh();
    if (!mounted || text == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)));
  }

  Future<void> _add(PhotoSource source) async {
    if (widget.onAdd != null) {
      setState(() => _busy = true);
      try {
        await widget.onAdd!(source);
      } finally {
        await _refresh();
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    if (widget.module == null || widget.id == null) return;
    await takeJourneyPhotos(context, source, title: widget.title, newBatch: _newBatch);
  }

  Future<bool> _delete(int i, List<Map<String, dynamic>> images, String url) async {
    final del = widget.onDelete;
    if (del == null) return false;
    final ok = await confirmDeleteVisitPhoto(context, url: url, message: 'รูปจะถูกลบออกจากรายการนี้ และกู้คืนไม่ได้');
    if (!ok || !mounted) return false;
    final done = await del(images[i]);
    if (done) await _refresh();
    return done;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final api = context.read<AppConfig>().apiClient;
    final images = _photos.where(nxIsImageAttachment).toList();
    final urls = [for (final a in images) api.absoluteUrl(nxAttachmentUrl(a))];
    final names = [for (final a in images) nxAttachmentName(a)];
    final v = _batch?.value;
    final uploading = v != null && v.busy;
    final canAdd = widget.canEdit && (widget.onAdd != null || widget.module != null);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(64),
        child: SafeArea(
          bottom: false,
          child: NxAppHeader(title: widget.title, subtitle: tr('${images.length} รูป')),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          key: const ValueKey('record-photos-scroll'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (uploading || _busy || (v != null && v.failed > 0))
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Icon(uploading || _busy ? NxI.cloud : NxI.warning, size: 16, color: uploading || _busy ? cs.primary : cs.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          v == null ? tr('กำลังอัปโหลด…') : tr('อัปโหลด ${v.uploaded}/${v.total}'),
                          key: const ValueKey('record-photos-progress'),
                          style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (v != null && v.failed > 0 && !uploading)
                        TextButton(onPressed: () => _batch?.retryFailed(), child: Text(tr('ลองใหม่ (${v.failed})'))),
                    ]),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(value: v == null || v.total == 0 ? null : v.fraction, minHeight: 5),
                    ),
                  ]),
                ),
              ),
            if (images.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(NxI.images, size: 44, color: cs.onSurfaceVariant.withValues(alpha: 0.6)),
                    const SizedBox(height: 10),
                    Text(tr('ยังไม่มีรูป'), style: theme.textTheme.titleSmall),
                    if (canAdd) Text(tr('กดปุ่มด้านล่างเพื่อถ่ายหรือเลือกรูป'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(4, 4, 4, (canAdd ? 96 : 16) + bottom),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 130, mainAxisSpacing: 4, crossAxisSpacing: 4),
                  itemCount: urls.length,
                  itemBuilder: (context, i) => _Thumb(
                    key: ValueKey('record-photo-$i'),
                    url: urls[i],
                    onTap: () => openNxImageViewer(
                      context,
                      urls,
                      i,
                      names: names,
                      onDelete: widget.onDelete == null ? null : (j) => _delete(j, images, urls[j]),
                    ),
                    onLongPress: widget.onDelete == null
                        ? null
                        : () async {
                            HapticFeedback.mediumImpact();
                            final action = await showVisitPhotoActions(context, urls[i]);
                            if (action == 'delete' && context.mounted) await _delete(i, images, urls[i]);
                          },
                  ),
                ),
              ),
          ],
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: canAdd
          ? Material(
              key: const ValueKey('record-photos-add'),
              color: cs.inverseSurface,
              elevation: 10,
              borderRadius: BorderRadius.circular(24),
              child: SizedBox(
                width: (MediaQuery.sizeOf(context).width - 32).clamp(0.0, 420.0),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Row(children: [
                    Expanded(child: _AddButton(id: 'camera', icon: NxI.camera, label: 'ถ่ายรูป', onTap: () => _add(PhotoSource.camera), primary: true)),
                    Expanded(child: _AddButton(id: 'fast', icon: NxI.lightning, label: 'ต่อเนื่อง', onTap: () => _add(PhotoSource.fastTake))),
                    Expanded(child: _AddButton(id: 'gallery', icon: NxI.image, label: 'คลังภาพ', onTap: () => _add(PhotoSource.gallery))),
                  ]),
                ),
              ),
            )
          : null,
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({super.key, required this.url, required this.onTap, this.onLongPress});
  final String url;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, box) {
      final px = (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).round();
      // Placeholder while the thumbnail loads (or when it cannot).
      final placeholder = ColoredBox(
        color: cs.surfaceContainerHighest,
        child: Center(child: Icon(NxI.image, size: 22, color: cs.onSurfaceVariant.withValues(alpha: 0.45))),
      );
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Material(
          color: Colors.transparent,
          child: Ink(
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Image(
                image: ResizeImage(CachedNetworkImageProvider(url), width: px.clamp(64, 600)),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                frameBuilder: (_, child, frame, sync) => frame == null && !sync ? placeholder : child,
                errorBuilder: (_, _, _) => placeholder,
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton({required this.id, required this.icon, required this.label, required this.onTap, this.primary = false});
  final String id;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = primary ? cs.onPrimary : cs.onInverseSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: primary ? cs.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: ValueKey('record-photos-$id'),
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 19, color: fg),
              const SizedBox(width: 6),
              Flexible(child: Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: fg))),
            ]),
          ),
        ),
      ),
    );
  }
}
