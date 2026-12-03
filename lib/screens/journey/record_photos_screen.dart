import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../services/photo_pipeline.dart';
import '../../services/photo_upload_center.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_attachments.dart';
import '../../widgets/nx_confirm_sheet.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_media.dart';
import '../../widgets/nx_record_dock.dart';
import '../calendar/visit_photo_flow.dart' show PhotoSource;
import '../calendar/visit_photo_grid.dart' show confirmDeleteVisitPhoto;
import 'journey_photos.dart';

/// Every photo of a record on one page (a job can hold 1,000+): a lazy grid
/// of small copies (only the visible ones load), grouped by the day taken,
/// add by camera / Fast Take / gallery, tap to swipe through them,
/// long-press to select many (share · save · delete).
///
/// Two ways to add:
/// - [module] + [id]: the record photo upload (job evidence photos; other
///   records get the photos as a comment), with live progress; it goes on
///   in the background when the page is closed;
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
    this.onDeleteMany,
    this.onRename,
    this.captionMode,
    this.captionDefault = 'full',
    this.onCaptionMode,
  });

  final String title;
  final List<Map<String, dynamic>> photos;

  /// Fresh photo list (after an upload / delete). May be called after this
  /// page is closed (an upload that ends in the background).
  final Future<List<Map<String, dynamic>>> Function() reload;
  final String? module;
  final String? id;
  final bool canEdit;
  final Future<void> Function(PhotoSource source)? onAdd;

  /// Delete one photo (no confirm: the page asks first).
  final Future<bool> Function(Map<String, dynamic> photo)? onDelete;

  /// Delete many at once (else [onDelete] one by one).
  final Future<bool> Function(List<Map<String, dynamic>> photos)? onDeleteMany;

  /// Name the photos (one or many at once; empty clears). The name shows
  /// under the photo in the document. Null: names cannot be changed here.
  final Future<bool> Function(List<Map<String, dynamic>> photos, String name)? onRename;

  /// What the document shows under each photo: `full` (name + time +
  /// location), `name`, `none`; null = not chosen ([captionDefault]).
  final String? captionMode;
  final String captionDefault;

  /// Save [captionMode] (null: the choice is not offered).
  final Future<bool> Function(String mode)? onCaptionMode;

  @override
  State<RecordPhotosScreen> createState() => _RecordPhotosScreenState();
}

/// Opens [RecordPhotosScreen] for a job / quotation / any CRM record.
/// Job photos are deleted on the job; other records pass [onDeleteMany]
/// (photos that came with comments).
Future<void> openRecordPhotos(
  BuildContext context, {
  required String module,
  required String id,
  required List<Map<String, dynamic>> photos,
  required Future<List<Map<String, dynamic>>> Function() reload,
  bool canEdit = false,
  String title = 'รูปภาพ',
  Future<bool> Function(List<Map<String, dynamic>> photos)? onDeleteMany,
  String? captionMode,
  String captionDefault = 'full',
}) {
  final api = context.read<AppConfig>().apiClient;
  final job = module == 'job' && canEdit;
  return nxPush<void>(
    context,
    RecordPhotosScreen(
      title: title,
      photos: photos,
      reload: reload,
      module: module,
      id: id,
      canEdit: canEdit,
      onDeleteMany: job ? (list) => deleteJobPhotos(api, id, list) : onDeleteMany,
      onRename: job ? (list, name) => renameJobPhotos(api, id, list, name) : null,
      captionMode: captionMode,
      captionDefault: captionDefault,
      onCaptionMode: job
          ? (mode) async {
              await api.editJobPhotos(id, captionMode: mode);
              return true;
            }
          : null,
    ),
  );
}

/// Removes job photos in one call (`PUT /jobs/:id/photos {remove: [...]}`).
Future<bool> deleteJobPhotos(ApiClient api, String jobId, List<Map<String, dynamic>> photos) async {
  final ids = [for (final p in photos) if ('${p['id'] ?? ''}'.isNotEmpty) '${p['id']}'];
  if (ids.isEmpty) return false;
  await api.editJobPhotos(jobId, remove: ids);
  HapticFeedback.mediumImpact();
  return true;
}

/// Names job photos in one call (`PUT /jobs/:id/photos {captions: {...}}`).
Future<bool> renameJobPhotos(ApiClient api, String jobId, List<Map<String, dynamic>> photos, String name) async {
  final ids = [for (final p in photos) if ('${p['id'] ?? ''}'.isNotEmpty) '${p['id']}'];
  if (ids.isEmpty) return false;
  await api.editJobPhotos(jobId, captions: {for (final i in ids) i: name.trim()});
  return true;
}

/// Choices for the text under each photo in the document.
const recordPhotoCaptionModes = <(String, String, String)>[
  ('full', 'ชื่อรูป + วันเวลา + พิกัด', 'แสดงครบ'),
  ('name', 'ชื่อรูปเท่านั้น', 'ไม่แสดงวันเวลาและพิกัด'),
  ('none', 'ไม่แสดงข้อความใต้รูป', 'มีแต่รูป'),
];

enum _Filter { all, located, mine }

const _thMonths = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];

/// The day a photo was taken (or uploaded), Thai time.
DateTime? recordPhotoDay(Map<String, dynamic> a) {
  final d = parseThai(a['taken_at'] ?? a['uploaded_at'] ?? a['created_at'] ?? a['createdtime']);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

class _RecordPhotosScreenState extends State<RecordPhotosScreen> {
  late List<Map<String, dynamic>> _photos = widget.photos;
  PhotoBatch? _batch;
  bool _busy = false;
  _Filter _filter = _Filter.all;
  late String? _mode = widget.captionMode;

  /// Selected photos (by full-size url).
  final Set<String> _picked = {};
  bool get _selecting => _picked.isNotEmpty;

  // Kept from the start: an upload can end after the page is gone.
  late final ApiClient _api = context.read<AppConfig>().apiClient;
  ScaffoldMessengerState? _messenger;

  bool get _canDelete => widget.canEdit && (widget.onDeleteMany != null || widget.onDelete != null);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
    _api;
  }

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

  /// Runs when the batch ends — also when this page was closed meanwhile:
  /// nothing here may touch this page's context then.
  Future<void> _finished(PhotoBatch b) async {
    final text = await finishJourneyPhotoBatch(_api, b, module: widget.module!, id: widget.id!);
    if (mounted) {
      await _refresh();
    } else {
      try {
        await widget.reload();
      } catch (_) {}
    }
    if (text != null) _messenger?.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)));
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

  Future<bool> _deleteList(List<Map<String, dynamic>> list) async {
    try {
      if (widget.onDeleteMany != null) return await widget.onDeleteMany!(list);
      var any = false;
      for (final p in list) {
        if (await widget.onDelete!(p)) any = true;
      }
      return any;
    } catch (e) {
      _messenger?.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
      return false;
    }
  }

  Future<bool> _deleteOne(Map<String, dynamic> photo, String url) async {
    if (!_canDelete) return false;
    final ok = await confirmDeleteVisitPhoto(context, url: url, message: 'รูปจะถูกลบออกจากรายการนี้ และกู้คืนไม่ได้');
    if (!ok || !mounted) return false;
    final done = await _deleteList([photo]);
    if (done) {
      if (widget.onDeleteMany != null) _messenger?.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(tr('ลบรูปแล้ว'))));
      await _refresh();
    }
    return done;
  }

  /// Name the selected photos (empty = remove the name).
  Future<void> _rename(List<Map<String, dynamic>> picked) async {
    final first = '${picked.first['caption'] ?? ''}';
    final same = picked.every((p) => '${p['caption'] ?? ''}' == first);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => _PhotoNameDialog(initial: same ? first : '', count: picked.length),
    );
    if (name == null || !mounted) return;
    setState(() => _busy = true);
    try {
      if (await widget.onRename!(picked, name)) {
        _messenger?.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(name.trim().isEmpty ? tr('เอาชื่อรูปออกแล้ว') : tr('บันทึกชื่อรูปแล้ว'))));
        _picked.clear();
        await _refresh();
      }
    } catch (e) {
      _messenger?.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(tr('บันทึกชื่อไม่สำเร็จ'))));
    }
    if (mounted) setState(() => _busy = false);
  }

  /// What the document shows under each photo.
  Future<void> _pickCaptionMode() async {
    final current = _mode ?? widget.captionDefault;
    final picked = await showAppBottomSheet<String>(
      context: context,
      title: tr('ข้อความใต้รูปในเอกสาร'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (id, label, hint) in recordPhotoCaptionModes)
            ListTile(
              key: ValueKey('photo-caption-mode-$id'),
              leading: Icon(id == 'none' ? NxI.image : NxI.textT),
              title: Text(tr(label)),
              subtitle: Text(tr(hint)),
              trailing: current == id ? Icon(NxI.check, color: Theme.of(context).colorScheme.primary) : null,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              onTap: () => Navigator.of(context).pop(id),
            ),
        ]),
      ),
    );
    if (picked == null || picked == current || !mounted) return;
    final before = _mode;
    setState(() => _mode = picked);
    try {
      await widget.onCaptionMode!(picked);
      widget.reload().ignore();
    } catch (_) {
      if (mounted) setState(() => _mode = before);
      _messenger?.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(tr('บันทึกไม่สำเร็จ'))));
    }
  }

  Future<void> _deletePicked(List<Map<String, dynamic>> picked) async {
    final ok = await showDeleteConfirm(
      context,
      name: tr('${picked.length} รูป'),
      loses: const ['รูปที่เลือก (กู้คืนไม่ได้)'],
      note: null,
      confirmLabel: tr('ลบ ${picked.length} รูป'),
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final done = await _deleteList(picked);
    if (done) {
      _messenger?.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(tr('ลบ ${picked.length} รูปแล้ว'))));
      _picked.clear();
      await _refresh();
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Leaving while photos are still going up: they keep going in the background.
  Future<void> _confirmLeave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('record-photos-leave'),
        title: Text(tr('ยังอัปโหลดรูปอยู่')),
        content: Text(tr('รูปจะอัปโหลดต่อในเบื้องหลัง และขึ้นในรายการเมื่อเสร็จ')),
        actions: [
          TextButton(key: const ValueKey('record-photos-leave-stay'), onPressed: () => Navigator.pop(ctx, false), child: Text(tr('อยู่หน้านี้'))),
          FilledButton(key: const ValueKey('record-photos-leave-go'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ออก อัปโหลดต่อเบื้องหลัง'))),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.of(context).pop();
  }

  void _toggle(String url) {
    HapticFeedback.selectionClick();
    setState(() => _picked.contains(url) ? _picked.remove(url) : _picked.add(url));
  }

  List<Map<String, dynamic>> _filtered(List<Map<String, dynamic>> images) {
    final me = context.read<AppConfig>().session.userId;
    return switch (_filter) {
      _Filter.all => images,
      _Filter.located => [for (final a in images) if (a['location_lat'] != null && a['location_lng'] != null) a],
      _Filter.mine => [for (final a in images) if (me != null && '${a['uploaded_by'] ?? ''}' == me) a],
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final all = _photos.where(nxIsImageAttachment).toList();
    final images = _filtered(all);
    final urls = [for (final a in images) _api.absoluteUrl(nxAttachmentUrl(a))];
    final thumbs = [for (final a in images) _api.absoluteUrl(nxPhotoThumbUrl(a))];
    final names = [for (final a in images) nxAttachmentName(a)];
    final v = _batch?.value;
    final uploading = v != null && v.busy;
    final canAdd = widget.canEdit && (widget.onAdd != null || widget.module != null);

    // Days, in the order the photos come (only when the photos carry dates).
    final days = <DateTime?, List<int>>{};
    for (var i = 0; i < images.length; i++) {
      (days[recordPhotoDay(images[i])] ??= []).add(i);
    }
    final grouped = days.length > 1 || (days.length == 1 && days.keys.first != null);

    // Filters only when the photos tell where / by whom.
    final hasLoc = all.any((a) => a['location_lat'] != null);
    final hasBy = all.any((a) => a['uploaded_by'] != null);

    final picked = [for (var i = 0; i < images.length; i++) if (_picked.contains(urls[i])) images[i]];
    final pickedUrls = [for (final u in urls) if (_picked.contains(u)) u];

    Widget tile(int i) => _Thumb(
          key: ValueKey('record-photo-$i'),
          url: thumbs[i],
          caption: '${images[i]['caption'] ?? ''}'.trim(),
          selected: _picked.contains(urls[i]),
          selecting: _selecting,
          onTap: () => _selecting
              ? _toggle(urls[i])
              : openNxImageViewer(
                  context,
                  urls,
                  i,
                  names: names,
                  onDelete: !_canDelete ? null : (j) => _deleteOne(images[j], urls[j]),
                ),
          onLongPress: () => _toggle(urls[i]),
        );

    Widget grid(List<int> idx) => SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 130, mainAxisSpacing: 4, crossAxisSpacing: 4),
          itemCount: idx.length,
          itemBuilder: (context, k) => tile(idx[k]),
        );

    // The bottom dock: add photos, or what to do with the selected ones.
    final Widget? dock = _selecting
        ? NxRecordDock(
            key: const ValueKey('record-photos-select-dock'),
            items: [
              NxDockItem('select-share', NxI.shareNetwork, 'แชร์', () => nxShareMediaMany(context, pickedUrls)),
              NxDockItem('select-save', NxI.downloadSimple, 'บันทึกลงเครื่อง', () => nxSaveMediaMany(context, pickedUrls)),
              if (widget.onRename != null && widget.canEdit) NxDockItem('select-rename', NxI.textT, 'ตั้งชื่อ', () => _rename(picked)),
              NxDockItem('select-all', NxI.checks, 'เลือกทั้งหมด', () => setState(() => _picked.addAll(urls))),
              if (_canDelete) NxDockItem('select-delete', NxI.trash, 'ลบ ${picked.length} รูป', () => _deletePicked(picked), primary: true, danger: true),
            ],
          )
        : canAdd
            ? Material(
                key: const ValueKey('record-photos-add'),
                color: cs.inverseSurface,
                elevation: 10,
                borderRadius: BorderRadius.circular(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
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
            : null;

    return PopScope(
      canPop: !_selecting && !uploading,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selecting) {
          setState(_picked.clear);
        } else {
          _confirmLeave();
        }
      },
      child: Scaffold(
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(64),
          child: SafeArea(
            bottom: false,
            child: _selecting
                ? NxAppHeader(
                    key: const ValueKey('record-photos-select-head'),
                    title: tr('เลือก ${_picked.length} รูป'),
                    automaticallyImplyLeading: false,
                    leading: IconButton(
                      key: const ValueKey('record-photos-select-close'),
                      tooltip: tr('ยกเลิกการเลือก'),
                      icon: const Icon(NxI.x),
                      onPressed: () => setState(_picked.clear),
                    ),
                  )
                : NxAppHeader(
                    title: widget.title,
                    subtitle: tr('${all.length} รูป'),
                    actions: [
                      if (widget.onCaptionMode != null && widget.canEdit)
                        IconButton(
                          key: const ValueKey('record-photos-caption-mode'),
                          tooltip: tr('ข้อความใต้รูปในเอกสาร'),
                          icon: const Icon(NxI.textT),
                          onPressed: _pickCaptionMode,
                        ),
                    ],
                  ),
          ),
        ),
        body: NxRecordDockHost(
          dock: dock,
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: CustomScrollView(
              key: const ValueKey('record-photos-scroll'),
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: _PendingBanner(module: widget.module, id: widget.id, api: _api)),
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
                              v == null ? tr('กำลังทำงาน…') : tr('อัปโหลด ${v.uploaded}/${v.total}'),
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
                if (hasLoc || hasBy)
                  SliverToBoxAdapter(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                      child: Row(children: [
                        for (final (f, label) in [
                          (_Filter.all, 'ทั้งหมด'),
                          if (hasLoc) (_Filter.located, 'มีพิกัด'),
                          if (hasBy) (_Filter.mine, 'ของฉัน'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              key: ValueKey('record-photos-filter-${f.name}'),
                              label: Text(tr(label)),
                              selected: _filter == f,
                              onSelected: (_) => setState(() {
                                _filter = f;
                                _picked.clear();
                              }),
                            ),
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
                        Text(tr(all.isEmpty ? 'ยังไม่มีรูป' : 'ไม่มีรูปตามตัวกรองนี้'), style: theme.textTheme.titleSmall),
                        if (canAdd && all.isEmpty) Text(tr('กดปุ่มด้านล่างเพื่อถ่ายหรือเลือกรูป'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                      ]),
                    ),
                  )
                else if (grouped)
                  for (final e in days.entries)
                    SliverMainAxisGroup(slivers: [
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _DayHeader(
                          id: 'record-photos-day-${e.key == null ? 'none' : '${e.key!.year}-${e.key!.month}-${e.key!.day}'}',
                          label: e.key == null
                              ? tr('ไม่ระบุวันที่ · ${e.value.length} รูป')
                              : '${e.key!.day} ${tr(_thMonths[e.key!.month - 1])} ${e.key!.year + 543} · ${tr('${e.value.length} รูป')}',
                          color: theme.scaffoldBackgroundColor,
                          style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
                          onPickAll: () => setState(() => _picked.addAll([for (final i in e.value) urls[i]])),
                          selecting: _selecting,
                        ),
                      ),
                      SliverPadding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 8), sliver: grid(e.value)),
                    ])
                else
                  SliverPadding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 0), sliver: grid([for (var i = 0; i < images.length; i++) i])),
                SliverToBoxAdapter(child: SizedBox(height: (dock == null ? 16 : NxRecordDock.reserveOf(context)) + MediaQuery.paddingOf(context).bottom)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Photos of this record saved on the phone but not sent yet (no signal,
/// app closed mid-upload) or refused: say so, with "ส่งตอนนี้".
class _PendingBanner extends StatelessWidget {
  const _PendingBanner({required this.module, required this.id, required this.api});
  final String? module;
  final String? id;
  final ApiClient api;

  @override
  Widget build(BuildContext context) {
    if (module == null || id == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: PhotoUploadCenter.instance,
      builder: (context, _) {
        final p = PhotoUploadCenter.instance.pendingFor(module!, id!);
        final n = p.waiting + p.failed;
        if (n == 0) return const SizedBox.shrink();
        final cs = Theme.of(context).colorScheme;
        return Container(
          key: const ValueKey('record-photos-pending'),
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
          decoration: BoxDecoration(color: const Color(0xFFF59E0B).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            const Icon(NxI.warning, size: 18, color: Color(0xFFB45309)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                p.failed > 0 ? tr('รอส่ง $n รูป (ส่งไม่สำเร็จ ${p.failed})') : tr('รอส่ง $n รูป — จะส่งเมื่อมีสัญญาณ'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(
              key: const ValueKey('record-photos-pending-send'),
              onPressed: () => PhotoUploadCenter.instance.drain(api, includeFailed: true),
              child: Text(tr('ส่งตอนนี้'), style: TextStyle(color: cs.primary)),
            ),
          ]),
        );
      },
    );
  }
}

class _DayHeader extends SliverPersistentHeaderDelegate {
  _DayHeader({required this.id, required this.label, required this.color, required this.style, required this.onPickAll, required this.selecting});
  final String id;
  final String label;
  final Color color;
  final TextStyle? style;
  final VoidCallback onPickAll;
  final bool selecting;

  @override
  double get minExtent => 40;
  @override
  double get maxExtent => 40;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      key: ValueKey(id),
      color: color,
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
      alignment: Alignment.centerLeft,
      child: Row(children: [
        Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
        if (selecting) TextButton(key: ValueKey('$id-all'), onPressed: onPickAll, child: Text(tr('เลือกทั้งวัน'))),
      ]),
    );
  }

  @override
  bool shouldRebuild(_DayHeader old) => old.label != label || old.color != color || old.selecting != selecting;
}

class _Thumb extends StatelessWidget {
  const _Thumb({super.key, required this.url, required this.onTap, required this.onLongPress, this.selected = false, this.selecting = false, this.caption = ''});
  final String url;

  /// The photo's name (shows under it in the document).
  final String caption;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final bool selected;
  final bool selecting;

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
      return Semantics(
        selected: selected,
        button: true,
        child: GestureDetector(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Stack(fit: StackFit.expand, children: [
            AnimatedPadding(
              duration: const Duration(milliseconds: 140),
              padding: EdgeInsets.all(selected ? 6 : 0),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image(
                  image: ResizeImage(CachedNetworkImageProvider(url), width: px.clamp(64, 600)),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  frameBuilder: (_, child, frame, sync) => frame == null && !sync ? placeholder : child,
                  errorBuilder: (_, _, _) => placeholder,
                ),
              ),
            ),
            if (caption.isNotEmpty)
              Positioned(
                left: selected ? 6 : 0,
                right: selected ? 6 : 0,
                bottom: selected ? 6 : 0,
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(10)),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
                    decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black87])),
                    child: Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            if (selecting)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? cs.primary : Colors.black26,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: selected ? Icon(NxI.check, size: 13, color: cs.onPrimary) : null,
                ),
              ),
          ]),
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

/// Name one or many photos (owns its controller: lives until the dialog's
/// closing animation is done).
class _PhotoNameDialog extends StatefulWidget {
  const _PhotoNameDialog({required this.initial, required this.count});
  final String initial;
  final int count;

  @override
  State<_PhotoNameDialog> createState() => _PhotoNameDialogState();
}

class _PhotoNameDialogState extends State<_PhotoNameDialog> {
  late final _ctl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const ValueKey('photo-name-dialog'),
        title: Text(widget.count == 1 ? tr('ชื่อรูป') : tr('ตั้งชื่อ ${widget.count} รูป')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
              key: const ValueKey('photo-name-field'),
              controller: _ctl,
              autofocus: true,
              maxLength: 120,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(hintText: tr('เช่น หน้าคอยล์ร้อน ก่อนล้าง')),
              onSubmitted: (v) => Navigator.pop(context, v),
            ),
            Text(tr('ไม่บังคับ — แสดงใต้รูปในเอกสาร ลบข้อความเพื่อเอาชื่อออก'), style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('photo-name-save'), onPressed: () => Navigator.pop(context, _ctl.text), child: Text(tr('บันทึก'))),
        ],
      );
}
