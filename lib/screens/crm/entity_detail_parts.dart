import '../../widgets/nx_scroll_tabs.dart';
import '../../widgets/nx_status_stepper.dart';
import 'package:dio/dio.dart' show MultipartFile;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_config.dart';
import '../../services/api_exceptions.dart';
import '../../widgets/nx_timeline.dart';
import '../../widgets/nx_attachments.dart';
import '../../widgets/comments/nx_link_preview.dart' show openCommentFile, showCommentFileActions;
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_surface_card.dart';
import '../../core/activity_guests.dart' show activityStatusLabel, activityTypeLabel;
import '../../core/i18n.dart';
import '../../widgets/nx_skeleton.dart';
import '../../core/thai_time.dart';
import '../../core/entity_display.dart';
import '../../widgets/fields/field_ui_type.dart';
import '../../widgets/nx_app_header.dart';
import '../../core/history_events.dart';
import '../../widgets/nx_overlay_panel.dart';
import '../../widgets/nx_action_snack.dart';

export 'entity_comments_panel.dart';

/// Field that holds a record's status / stage for [module] (first one present).
String? entityStatusKey(Map<String, dynamic> row, String module) {
  for (final k in [
    '${module}_status',
    '${module}_stage',
    'status',
    'leadstatus',
    'deal_stage',
    'sales_stage',
    'case_status',
    'quotation_status',
    'job_status',
    'inspection_status',
    'account_status',
    'contact_status',
  ]) {
    if (row.containsKey(k)) return k;
  }
  return null;
}

const kStepDoneGreen = kNxStepPassedGreen;

/// Readable green text on the light-green pill (lighter in dark mode).
Color kStepDoneGreenFg(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);

/// A stop status (ยกเลิก / cancelled): shown apart as the red capsule.
bool isCancelStatus(String value, String label) {
  final v = '$value $label'.toLowerCase();
  return v.contains('ยกเลิก') || RegExp(r'\bcancel(l?ed)?\b').hasMatch(v);
}

/// Status bar the user can tap to move the record (like the web status strip).
class EntityStatusStepper extends StatelessWidget {
  const EntityStatusStepper({
    super.key,
    required this.options,
    required this.current,
    required this.onSelect,
  });

  /// `{value, label}` maps from the module picklist.
  final List<({String value, String label})> options;
  final String? current;
  final ValueChanged<String>? onSelect;

  @override
  Widget build(BuildContext context) {
    // Same stepper as Workspace: ordered, joined by lines, shadow not cut.
    return NxStatusStepper(
      steps: [for (final o in options) NxStep(id: o.value, label: o.label, isCancel: isCancelStatus(o.value, o.label))],
      current: options.indexWhere((o) => o.value == current || o.label == current),
      stepKeyPrefix: 'step-',
      doneKeyPrefix: 'step-done-',
      padding: EdgeInsets.zero,
      onPick: onSelect == null ? null : (i) => onSelect!(options[i].value),
    );
  }
}

/// Module name + icon + tint for the record head ("ผู้มุ่งหวัง · LD-0041").
({String label, IconData icon, Color color}) entityModuleStyle(String module) => switch (module) {
      'lead' => (label: 'ผู้มุ่งหวัง', icon: NxI.userPlus, color: const Color(0xFFF97316)),
      'contact' => (label: 'ผู้ติดต่อ', icon: NxI.userCircle, color: const Color(0xFF0EA5E9)),
      'account' => (label: 'บัญชีลูกค้า', icon: NxI.buildings, color: const Color(0xFF6366F1)),
      'deal' => (label: 'ดีล', icon: NxI.handshake, color: const Color(0xFF14B8A6)),
      'quotation' => (label: 'ใบเสนอราคา', icon: NxI.receipt, color: const Color(0xFFF59E0B)),
      'case' => (label: 'เคส', icon: NxI.headset, color: const Color(0xFFEF4444)),
      'job' => (label: 'ใบสั่งงาน', icon: NxI.wrench, color: const Color(0xFF0EA5E9)),
      'inspection' => (label: 'ใบตรวจรับ', icon: NxI.listChecks, color: const Color(0xFF8B5CF6)),
      'activity' => (label: 'กิจกรรม', icon: NxI.calendarBlank, color: const Color(0xFFF97316)),
      'service_contract' => (label: 'สัญญาบริการ', icon: NxI.note, color: const Color(0xFF8B5CF6)),
      'asset' => (label: 'ทรัพย์สิน', icon: NxI.package, color: const Color(0xFF64748B)),
      'product' => (label: 'สินค้า', icon: NxI.package, color: const Color(0xFFEC4899)),
      'service' => (label: 'บริการ', icon: NxI.wrench, color: const Color(0xFF0D9488)),
      _ => (label: '', icon: NxI.fileText, color: const Color(0xFF64748B)),
    };

/// Record number shown in the head (LD-0041, QT-2026-0141 …), if the row has one.
String? entityRecordNo(Map<String, dynamic> row, String module) {
  for (final k in ['${module}_no', '${module}_number', '${module}no', 'record_no', 'doc_no', 'code']) {
    final v = row[k]?.toString().trim() ?? '';
    if (v.isNotEmpty && v != 'null') return v;
  }
  return null;
}

/// Record head like a profile page: centred avatar, name, kind · number,
/// people line, a row of square action tiles, the description card and the
/// module's main button. Scrolling up folds it into the top bar.
class EntityDetailHead extends StatelessWidget {
  const EntityDetailHead({
    super.key,
    required this.module,
    required this.row,
    required this.title,
    this.avatar,
    this.people,
    this.lines = const [],
    this.status,
    this.tags = const [],
    this.onTags,
    this.about,
    this.onShare,
    this.onAsk,
    this.cta,
    this.quickActions = true,
  });

  /// Call / mail / map / share tiles under the head (off when a dock has them).
  final bool quickActions;

  final String module;
  final Map<String, dynamic> row;
  final String title;

  /// The avatar (the host animates it while scrolling).
  final Widget? avatar;
  final String? people;

  /// More short lines under the people line (activity: when · where).
  final List<(IconData, String)> lines;

  /// Status label when no stepper shows it.
  final String? status;
  final List<String> tags;
  final VoidCallback? onTags;

  /// Description / notes shown in a card (3 lines, "เพิ่มเติม" opens it all).
  final String? about;
  final VoidCallback? onShare;
  final VoidCallback? onAsk;

  /// The module's one main action (lead: แปลงเป็นลูกค้า), full width.
  final Widget? cta;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final kind = entityKindLine(row, module);
    final quick = EntityQuickActions(row: row, onShare: onShare, onAsk: onAsk);
    return Column(
      key: const ValueKey('detail-head'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (avatar != null) ...[Center(child: avatar!), const SizedBox(height: 12)],
        Text(
          tr(title),
          key: const ValueKey('detail-head-title'),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, height: 1.2),
        ),
        if (kind.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(kind, key: const ValueKey('detail-head-kind'), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ),
        if (people != null && people!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(tr(people!), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ),
        for (final (icon, text) in lines)
          if (text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 15, color: cs.onSurfaceVariant),
                const SizedBox(width: 6),
                Flexible(child: Text(tr(text), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant))),
              ]),
            ),
        if ((status != null && status!.isNotEmpty) || tags.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              if (status != null && status!.isNotEmpty) _Pill(text: status!, color: cs.primary, key: const ValueKey('detail-head-status')),
              for (final t in tags)
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onTags,
                  child: _Pill(text: '#$t', color: cs.onSurfaceVariant, outline: true),
                ),
            ],
          ),
        ],
        if (quickActions && quick.hasAny) ...[const SizedBox(height: 16), quick],
        if (about != null && about!.trim().isNotEmpty) ...[const SizedBox(height: 10), _AboutCard(text: about!)],
        if (cta != null) ...[const SizedBox(height: 10), cta!],
      ],
    );
  }
}

/// "ผู้มุ่งหวัง · LD-0041" — the head's second line and the folded top bar subtitle.
String entityKindLine(Map<String, dynamic> row, String module) {
  final style = entityModuleStyle(module);
  return [if (style.label.isNotEmpty) tr(style.label), ?entityRecordNo(row, module)].join(' · ');
}

class _AboutCard extends StatefulWidget {
  const _AboutCard({required this.text});
  final String text;

  @override
  State<_AboutCard> createState() => _AboutCardState();
}

class _AboutCardState extends State<_AboutCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final text = stripTags(widget.text.replaceAll(RegExp(r'<br\s*/?>|</p>', caseSensitive: false), '\n'));
    return NxSurfaceCard(
      key: const ValueKey('detail-about'),
      radius: 18,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: InkWell(
        onTap: () => setState(() => _open = !_open),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          LayoutBuilder(builder: (context, box) {
            final style = theme.textTheme.bodyMedium;
            final tp = TextPainter(text: TextSpan(text: text, style: style), maxLines: 3, textDirection: TextDirection.ltr)..layout(maxWidth: box.maxWidth);
            final long = tp.didExceedMaxLines;
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(text, maxLines: _open ? null : 3, overflow: _open ? null : TextOverflow.ellipsis, style: style),
              if (long)
                Text(tr(_open ? 'ย่อ' : 'เพิ่มเติม'), key: const ValueKey('detail-about-more'), style: theme.textTheme.labelLarge?.copyWith(color: cs.primary)),
            ]);
          }),
          const SizedBox(height: 4),
          Text(tr('รายละเอียด'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.text, required this.color, this.outline = false});
  final String text;
  final Color color;
  final bool outline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: outline ? null : color.withValues(alpha: 0.12),
        border: outline ? Border.all(color: theme.colorScheme.outlineVariant) : null,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(tr(text), style: theme.textTheme.labelSmall?.copyWith(color: outline ? theme.colorScheme.onSurfaceVariant : color, fontWeight: FontWeight.w600)),
    );
  }
}

/// Square action tiles under the head (like a profile page): โทร / อีเมล /
/// แผนที่ only for data the record has, then แชร์ and ถามไอแซค — at most four.
class EntityQuickActions extends StatelessWidget {
  const EntityQuickActions({super.key, required this.row, this.onShare, this.onAsk});
  final Map<String, dynamic> row;
  final VoidCallback? onShare;
  final VoidCallback? onAsk;

  static String? _first(Map<String, dynamic> row, List<String> keys) {
    for (final k in keys) {
      final v = row[k]?.toString().trim() ?? '';
      if (v.isNotEmpty && v != 'null') return v;
    }
    return null;
  }

  String? get _phone => _first(row, const ['mobile_1st', 'mobile', 'phone', 'phone_1st', 'contact_mobile', 'account_mobile', 'tel']);
  String? get _email => _first(row, const ['email_1st', 'email', 'email1', 'contact_email', 'account_email']);
  String? get _map => _first(row, const ['lead_locationmap', 'locationmap', 'location', 'address_line1']);

  bool get hasAny => _items.isNotEmpty;

  List<(String, IconData, String, VoidCallback)> get _items {
    final phone = _phone;
    final email = _email;
    final map = _map;
    return [
      if (phone != null) ('call', NxI.phoneCall, 'โทร', () => launchUrl(Uri(scheme: 'tel', path: phone))),
      if (email != null) ('mail', NxI.envelope, 'อีเมล', () => launchUrl(Uri(scheme: 'mailto', path: email))),
      if (map != null)
        (
          'map',
          NxI.mapPin,
          'แผนที่',
          () => launchUrl(
                map.startsWith('http') ? Uri.parse(map) : Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': map}),
                mode: LaunchMode.externalApplication,
              )
        ),
      if (onShare != null) ('share', NxI.shareNetwork, 'แชร์', onShare!),
      if (onAsk != null) ('ask', NxI.sparkle, 'ถามไอแซค', onAsk!),
    ].take(4).toList();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return Row(
      key: const ValueKey('detail-quick'),
      children: [
        for (final (i, (id, icon, label, onTap)) in items.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: Material(
              // Dark: a light lift so the tiles stand off the page (surface tones match the background).
              color: dark ? Color.alphaBlend(Colors.white.withValues(alpha: 0.07), cs.surface) : cs.surface,
              borderRadius: BorderRadius.circular(16),
              // A soft lift so the tiles read as buttons, like the app's other buttons.
              elevation: dark ? 1 : 1.5,
              shadowColor: Colors.black.withValues(alpha: dark ? 0.6 : 0.12),
              child: InkWell(
                key: ValueKey('quick-$id'),
                borderRadius: BorderRadius.circular(16),
                onTap: onTap,
                child: SizedBox(
                  height: 62,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(icon, size: 21, color: cs.primary),
                    const SizedBox(height: 4),
                    Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

bool isImageAttachment(Map<String, dynamic> a) => nxIsImageAttachment(a);

List<Map<String, dynamic>> commentAttachments(Map<String, dynamic> c) {
  final raw = c['attachments'];
  if (raw is! List) return const [];
  return [for (final a in raw) if (a is Map) Map<String, dynamic>.from(a)];
}

/// One step of deleting comment photos (see [planCommentPhotoDelete]).
class CommentPhotoDeleteStep {
  const CommentPhotoDeleteStep.update(this.commentId, this.body, this.keep) : delete = false;
  const CommentPhotoDeleteStep.delete(this.commentId)
      : delete = true,
        body = '',
        keep = const [];
  final Object commentId;
  final bool delete;
  final String body;
  final List<Map<String, dynamic>> keep;
}

/// Same rule as the web: a comment keeps its text and the other files; one
/// left with nothing (no text, no files) is deleted, or — if people replied to
/// it — keeps the thread with [removedNote] (the server refuses an empty comment).
/// [key] matches a photo to the comment's attachment.
List<CommentPhotoDeleteStep> planCommentPhotoDelete(
  List<Map<String, dynamic>> comments,
  List<Map<String, dynamic>> photos, {
  required String removedNote,
  required String Function(Map<String, dynamic> a) key,
}) {
  final byComment = <String, Set<String>>{};
  for (final p in photos) {
    final cid = p['_comment_id']?.toString();
    if (cid == null || cid.isEmpty) continue;
    (byComment[cid] ??= {}).add(key(p));
  }
  final steps = <CommentPhotoDeleteStep>[];
  for (final e in byComment.entries) {
    final c = comments.firstWhere((c) => '${c['id']}' == e.key, orElse: () => const {});
    if (c.isEmpty) continue;
    final keep = [for (final a in commentAttachments(c)) if (!e.value.contains(key(a))) a];
    final body = '${c['body'] ?? c['comment'] ?? ''}';
    final hasText = body.replaceAll(RegExp(r'<[^>]*>'), '').replaceAll('&nbsp;', ' ').trim().isNotEmpty;
    if (hasText || keep.isNotEmpty) {
      steps.add(CommentPhotoDeleteStep.update(c['id'] as Object, body, keep));
    } else if (comments.any((r) => '${r['parent_id'] ?? ''}' == e.key)) {
      steps.add(CommentPhotoDeleteStep.update(c['id'] as Object, removedNote, const []));
    } else {
      steps.add(CommentPhotoDeleteStep.delete(c['id'] as Object));
    }
  }
  return steps;
}

/// Groups flat comments into threads: top-level (newest first) with replies (oldest first).
List<(Map<String, dynamic>, List<Map<String, dynamic>>)> threadComments(List<Map<String, dynamic>> rows) {
  final roots = <Map<String, dynamic>>[];
  final replies = <String, List<Map<String, dynamic>>>{};
  final ids = {for (final r in rows) r['id']?.toString()};
  for (final r in rows) {
    final p = r['parent_id']?.toString();
    if (p != null && p.isNotEmpty && ids.contains(p)) {
      (replies[p] ??= []).add(r);
    } else {
      roots.add(r);
    }
  }
  int cmp(Map<String, dynamic> a, Map<String, dynamic> b) =>
      (DateTime.tryParse(a['created_at']?.toString() ?? '') ?? DateTime(0))
          .compareTo(DateTime.tryParse(b['created_at']?.toString() ?? '') ?? DateTime(0));
  roots.sort((a, b) => cmp(b, a));
  return [
    for (final r in roots) (r, (replies[r['id']?.toString()] ?? [])..sort(cmp)),
  ];
}

/// Picks files from camera / gallery / storage and returns them as uploads.
Future<List<MultipartFile>> pickAttachments(BuildContext context) async {
  final source = await showNxBlurPanel<String>(
    context: context,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(leading: const Icon(NxI.camera), title: Text(tr('ถ่ายรูป')), onTap: () => Navigator.pop(context, 'camera')),
        ListTile(leading: const Icon(NxI.images), title: Text(tr('เลือกรูปจากเครื่อง')), onTap: () => Navigator.pop(context, 'gallery')),
        ListTile(leading: const Icon(NxI.file), title: Text(tr('เลือกไฟล์')), onTap: () => Navigator.pop(context, 'file')),
      ],
    ),
  );
  if (source == null) return const [];
  final out = <MultipartFile>[];
  if (source == 'file') {
    final picked = await FilePicker.platform.pickFiles(withData: true, allowMultiple: true);
    for (final f in picked?.files ?? const <PlatformFile>[]) {
      if (f.bytes != null) out.add(MultipartFile.fromBytes(f.bytes!, filename: f.name));
    }
    return out;
  }
  final picker = ImagePicker();
  // Resize before upload: phone photos are 4–12MB, 1920px is plenty for CRM.
  if (source == 'camera') {
    final x = await picker.pickImage(source: ImageSource.camera, maxWidth: 1920, imageQuality: 82);
    if (x != null) out.add(MultipartFile.fromBytes(await x.readAsBytes(), filename: x.name));
  } else {
    for (final x in await picker.pickMultiImage(maxWidth: 1920, imageQuality: 82)) {
      out.add(MultipartFile.fromBytes(await x.readAsBytes(), filename: x.name));
    }
  }
  return out;
}

/// Comment body as editable text: line breaks kept, HTML tags and inline images dropped.
String commentPlainText(String body) {
  var s = body.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').replaceAll(RegExp(r'</p>\s*<p[^>]*>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<img[^>]*>', caseSensitive: false), '').replaceAll(RegExp(r'<[^>]+>'), '');
  s = s.replaceAll('&nbsp;', ' ').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&#39;', "'").replaceAll('&amp;', '&');
  return s.trim();
}

/// Image thumbnails (tap = full screen) + file cards (tap = preview) — shared
/// [NxAttachmentStrip], same look in every menu.
class AttachmentStrip extends StatelessWidget {
  const AttachmentStrip({super.key, required this.items});
  final List<Map<String, dynamic>> items;

  @override
  Widget build(BuildContext context) => NxAttachmentStrip(
        items: items,
        // PDFs in the document preview; long press = open / share / save.
        onOpenFile: (a) => openCommentFile(context, a),
        onFileActions: (a) => showCommentFileActions(context, a),
      );
}

Future<void> openImageViewer(BuildContext context, List<String> urls, int initial) => openNxImageViewer(context, urls, initial);

/// Every attachment from the record's comments, images first (like the web Files tab).
class EntityFilesPanel extends StatelessWidget {
  const EntityFilesPanel({super.key, required this.comments, required this.onAdd});
  final List<Map<String, dynamic>> comments;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final all = [for (final c in comments) ...commentAttachments(c)];
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: onAdd,
          icon: const Icon(NxI.camera),
          label: Text(tr('ถ่ายรูป / แนบไฟล์')),
        ),
        const SizedBox(height: 12),
        if (all.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(tr('ยังไม่มีไฟล์แนบ'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          )
        else
          NxSurfaceCard(padding: const EdgeInsets.all(12), child: AttachmentStrip(items: all)),
      ],
    );
  }
}

/// Plain-language line for one timeline event (see [describeHistoryEvent]).
({IconData icon, String title, String? detail}) describeTimelineEvent(
  Map<String, dynamic> e, {
  String? module,
  String Function(String field, String value)? valueLabel,
  String Function(String field)? fieldLabel,
}) {
  final d = describeHistoryEvent(e, module: module, valueLabel: valueLabel, fieldLabel: fieldLabel);
  return (icon: d.icon, title: d.title, detail: d.detail);
}

String stripTags(String s) => s.replaceAll(RegExp(r'<[^>]*>'), '').trim();

class EntityHistoryPanel extends StatelessWidget {
  const EntityHistoryPanel({super.key, required this.events, required this.loading, this.valueLabel, this.fieldLabel, this.module});
  final List<Map<String, dynamic>> events;
  final bool loading;

  /// Maps stored picklist values to their Thai labels (`Contacted` → `ติดต่อแล้ว`).
  final String Function(String field, String value)? valueLabel;

  /// Field label from the module's field metadata (`title` → `ชื่องาน`).
  final String Function(String field)? fieldLabel;

  /// Record module (status words differ: a job "Completed" is "ปิดงาน").
  final String? module;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    if (loading) return const NxSkeletonTimeline(key: ValueKey('history-skeleton'));
    if (events.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(tr('ยังไม่มีประวัติ'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: NxTimeline(entries: [
        for (final e in events)
          () {
            final d = describeHistoryEvent(e, module: module, valueLabel: valueLabel, fieldLabel: fieldLabel);
            final who = e['user_name']?.toString().trim();
            final at = parseThai(e['at'] ?? e['created_at'] ?? e['createdtime']);
            final time = at == null ? null : '${NxTimeline.two(at.hour)}:${NxTimeline.two(at.minute)}';
            return NxTimelineEntry(
              at: at,
              icon: d.icon,
              color: d.color,
              // Already in the current language.
              title: Text(d.title),
              body: d.detail == null || d.detail!.trim().isEmpty ? null : Text(d.detail!),
              chip: time == null && (who ?? '').isEmpty ? null : [?time, if (who != null && who.isNotEmpty) who].join(' · '),
              who: who,
              whoImage: e['user_avatar']?.toString() ?? e['avatar']?.toString(),
            );
          }(),
      ]),
    );
  }
}

/// In-page tabs (record detail, activity…): pill tabs that slide left / right
/// with a comfortable touch target — see [NxScrollTabs].
class NxSegmented extends StatelessWidget {
  const NxSegmented({super.key, required this.labels, required this.index, required this.onChanged});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => NxScrollTabs(labels: labels, index: index, onChanged: onChanged, keyPrefix: 'detail-tab-');
}

/// Deletes wait 5 s with an "undo" snackbar before the API call is sent.
/// Lists hide pending ids so the row disappears at once.
class PendingEntityDeletes extends ChangeNotifier {
  PendingEntityDeletes._();
  static final PendingEntityDeletes instance = PendingEntityDeletes._();

  static const window = Duration(seconds: 5);
  final Set<String> _keys = {};

  bool isPending(String module, String id) => _keys.contains('$module:$id');

  /// Schedules deletion of [ids]; [commit] runs after the undo window.
  void schedule({
    required ScaffoldMessengerState messenger,
    required String module,
    required List<String> ids,
    required String label,
    required Future<void> Function() commit,
  }) {
    final keys = [for (final id in ids) '$module:$id'];
    _keys.addAll(keys);
    notifyListeners();
    var undone = false;
    messenger.hideCurrentSnackBar();
    final ctrl = messenger.showSnackBar(nxActionSnackBar(
      duration: window,
      text: tr('ลบ $label แล้ว'),
      actionLabel: 'เลิกทำ',
      onAction: () => undone = true,
    ));
    ctrl.closed.then((_) async {
      if (!undone) {
        try {
          await commit();
        } catch (e) {
          messenger.showSnackBar(SnackBar(content: Text(tr('ลบไม่สำเร็จ: ${formatApiError(e)}'))));
        }
      }
      _keys.removeAll(keys);
      notifyListeners();
    });
  }
}

/// "กิจกรรม" tab: appointments linked to this record (related_module /
/// related_id), newest first, plus a button to book one linked to it.
class EntityActivitiesPanel extends StatefulWidget {
  const EntityActivitiesPanel({
    super.key,
    required this.module,
    required this.id,
    required this.title,
    required this.onOpen,
    required this.onCreate,
  });

  final String module;
  final String id;
  final String title;
  final void Function(Map<String, dynamic> row) onOpen;
  final Future<bool?> Function() onCreate;

  @override
  State<EntityActivitiesPanel> createState() => _EntityActivitiesPanelState();
}

class _EntityActivitiesPanelState extends State<EntityActivitiesPanel> {
  List<Map<String, dynamic>>? _rows;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final page = await context.read<AppConfig>().apiClient.getEntityList(
        'activity',
        limit: 50,
        extra: {
          'filter[related_module]': widget.module,
          'filter[related_id]': widget.id,
          'sort': 'date_start',
          'order': 'desc',
        },
      );
      if (mounted) setState(() => _rows = page.items);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final rows = _rows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.tonalIcon(
          onPressed: () async {
            final ok = await widget.onCreate();
            if (ok == true) _load();
          },
          icon: const Icon(NxI.calendarCheck),
          label: Text(tr('สร้างนัดผูกกับรายการนี้')),
        ),
        const SizedBox(height: 12),
        if (_error != null)
          Text(tr(formatApiError(_error!)), style: TextStyle(color: cs.error))
        else if (rows == null)
          const NxSkeletonRows(count: 2, padded: false, top: 0, leading: NxSkelLeading.icon, leadingSize: 40)
        else if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Center(child: Text(tr('ยังไม่มีกิจกรรมที่ผูกกับรายการนี้'), style: theme.textTheme.bodyMedium)),
          )
        else
          for (final r in rows)
            NxSurfaceCard(
              margin: const EdgeInsets.only(bottom: 10),
              onTap: () => widget.onOpen(r),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                    child: Icon(
                      '${r['checkindate'] ?? ''}'.isNotEmpty ? NxI.checkCircle : NxI.calendarBlank,
                      color: cs.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${r['subject'] ?? entityTitle(r, module: 'activity')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          [
                            _activityWhen(r['date_start']),
                            if ('${r['status'] ?? ''}'.isNotEmpty) activityStatusLabel('${r['status']}'),
                            if ('${r['activitytype'] ?? ''}'.isNotEmpty) tr(activityTypeLabel('${r['activitytype']}')),
                          ].where((e) => e.isNotEmpty).join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Icon(NxI.caretRight, size: 18, color: cs.onSurfaceVariant),
                ],
              ),
            ),
      ],
    );
  }
}

String _activityWhen(dynamic raw) {
  final d = parseWall(raw); // activity date_start = Bangkok wall clock
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.day}/${d.month}/${uiYear(d.year)} ${two(d.hour)}:${two(d.minute)}';
}


/// Lead status funnel, same as the web (`constants/leadStatus.js`):
/// New → Contacted → Qualified → Unqualified → Converted (always last).
const kLeadStatusFunnel = ['New', 'Contacted', 'Qualified', 'Unqualified', 'Converted'];

const _leadAliases = {
  'new': 'New',
  'ใหม่': 'New',
  'contacted': 'Contacted',
  'wait for convert': 'Contacted',
  'qualified': 'Qualified',
  'potentials': 'Qualified',
  'มีโอกาส': 'Qualified',
  'มีศักยภาพ': 'Qualified',
  'unqualified': 'Unqualified',
  'no potentials': 'Unqualified',
  'ไม่มีโอกาส': 'Unqualified',
  'ไม่มีศักยภาพ': 'Unqualified',
  'lost': 'Unqualified',
  'converted': 'Converted',
  'แปลงแล้ว': 'Converted',
  'แปลงเป็นลูกค้าแล้ว': 'Converted',
};

/// Legacy / Thai lead status → the standard value (`Potentials` → `Qualified`).
String? canonicalLeadStatus(String? raw) {
  final s = (raw ?? '').trim();
  if (s.isEmpty) return null;
  return _leadAliases[s.toLowerCase()] ?? _leadAliases[s] ?? s;
}

bool isLeadConvertedStatus(String? raw) => canonicalLeadStatus(raw) == 'Converted';

/// Value to compare with the options for the current status of [module].
String? statusCurrent(String module, String? raw) => module == 'lead' ? canonicalLeadStatus(raw) : raw;

/// Status steps in their real order.
/// - Lead: the web funnel, aliases merged, "Case" hidden, Converted last.
/// - Product / Service: "ฉบับร่าง" (Draft) first, then the rest in their own order.
List<({String value, String label})> orderStatusOptions(String module, List<({String value, String label})> options, {String? current}) {
  final m = module.toLowerCase();
  if (m == 'lead' || m == 'leads') return _leadStatusOptions(options, current);
  return _draftFirst(m, options);
}

List<({String value, String label})> _leadStatusOptions(List<({String value, String label})> options, String? current) {
  final cur = canonicalLeadStatus(current);
  final byValue = <String, ({String value, String label})>{};
  for (final o in options) {
    final v = o.value.trim();
    if (v.isEmpty || v.toLowerCase() == 'case' || v == 'เคส') continue;
    final canon = canonicalLeadStatus(v)!;
    final standard = kLeadStatusFunnel.contains(canon);
    // Non-standard values only when the record has one (like the web).
    if (!standard && canon != cur) continue;
    final exact = v == canon;
    final have = byValue[canon];
    // Prefer the option whose own value is the standard one (its label).
    if (have == null || exact) byValue[canon] = (value: canon, label: exact || have == null ? o.label : have.label);
  }
  if (byValue.isEmpty) return const [];
  // Converted is the final step even when the picklist lacks it.
  byValue.putIfAbsent('Converted', () => (value: 'Converted', label: 'แปลงเป็นลูกค้าแล้ว'));
  final out = byValue.values.toList();
  int rank(String v) {
    final i = kLeadStatusFunnel.indexOf(v);
    return i < 0 ? 99 : i;
  }
  out.sort((a, b) => rank(a.value).compareTo(rank(b.value)));
  return out;
}

List<({String value, String label})> _draftFirst(String m, List<({String value, String label})> options) {
  if (m != 'product' && m != 'products' && m != 'service' && m != 'services') return options;
  bool isDraft(({String value, String label}) o) {
    final v = o.value.toLowerCase();
    return v == 'draft' || o.label.contains('ร่าง') || o.label.toLowerCase().contains('draft');
  }
  return [...options.where(isDraft), ...options.where((o) => !isDraft(o))];
}


/// Round module icon for records without a photo of their own (activity …).
class EntityIconAvatar extends StatelessWidget {
  const EntityIconAvatar({super.key, required this.module, this.size = 72, this.icon});
  final String module;
  final double size;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final style = entityModuleStyle(module);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: style.color.withValues(alpha: dark ? 0.24 : 0.14), shape: BoxShape.circle),
      child: Icon(icon ?? style.icon, size: size * 0.44, color: dark ? Color.lerp(style.color, Colors.white, 0.35) : style.color),
    );
  }
}

/// The record's own picture (contact photo, company logo, product image), as a
/// server path or URL; null when it has none.
String? entityPhotoPath(Map<String, dynamic> row, {List<Map<String, dynamic>> fields = const []}) {
  String? pick(dynamic v) {
    if (v == null) return null;
    if (v is List) return v.isEmpty ? null : pick(v.first);
    if (v is Map) return pick(v['url'] ?? v['path'] ?? v['file_url']);
    var s = '$v'.trim();
    if (s.startsWith('[') || s.startsWith('{')) {
      final m = RegExp(r'"(?:url|path|file_url)"\s*:\s*"([^"]+)"').firstMatch(s);
      s = m?.group(1) ?? '';
    }
    if (s.isEmpty || s == 'null') return null;
    if (!RegExp(r'\.(png|jpe?g|webp|gif|heic)(\?|$)', caseSensitive: false).hasMatch(s) && !s.startsWith('http')) return null;
    return s;
  }

  for (final k in const ['imagename', 'image', 'photo', 'photo_url', 'avatar_url', 'image_url', 'logo', 'logo_url', 'profile_image', 'product_image']) {
    final p = pick(row[k]);
    if (p != null) return p;
  }
  for (final f in fields) {
    if (resolveFieldUiType(f) != FieldUiType.image) continue;
    final p = pick(row[fieldName(f)]);
    if (p != null) return p;
  }
  return null;
}

/// A server path ("uploads/…", "/uploads/…") or URL → absolute URL.
String entityPhotoUrl(String path, String Function(String) absolute) {
  if (path.startsWith('http')) return path;
  final p = path.startsWith('/') ? path : (path.startsWith('uploads/') ? '/$path' : '/uploads/$path');
  return absolute(p);
}

/// Top bar that shows the record name only after the head has scrolled away
/// (like a profile page); always shown when the page has no scroll (wide).
class EntityFoldingHeader extends StatelessWidget implements PreferredSizeWidget {
  const EntityFoldingHeader({super.key, required this.scroll, required this.builder, this.foldAt = 150});
  final ScrollController scroll;
  final NxAppHeader Function(bool folded) builder;
  final double foldAt;

  @override
  Size get preferredSize => builder(false).preferredSize;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: scroll,
        builder: (context, _) => builder(!scroll.hasClients || scroll.positions.length != 1 || scroll.offset > foldAt),
      );
}
