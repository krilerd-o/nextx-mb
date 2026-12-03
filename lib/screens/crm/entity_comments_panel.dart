import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../widgets/comments/nx_comment_composer.dart';
import '../../widgets/comments/nx_comment_thread.dart';
import '../../widgets/comments/nx_comments_controller.dart';
import '../../widgets/comments/nx_link_preview.dart' show openCommentFile, showCommentFileActions;
import '../../widgets/nx_attachments.dart' show NxAttachmentStrip;
import '../../widgets/nx_icons.dart';
import '../../core/i18n.dart';

export '../../widgets/comments/nx_comment_composer.dart' show NxCommentComposer;
export '../../widgets/comments/nx_comments_controller.dart' show NxCommentsController;

/// Controller for a record's comments tab (the web's `/api/entity/:module/:id/comments`):
/// author / business admins edit and delete, @mentions from the business users.
NxCommentsController entityCommentsController(BuildContext context, {required String module, required String id, required Future<void> Function() onChanged}) {
  final config = context.read<AppConfig>();
  final s = config.session;
  return NxCommentsController(
    api: NxCommentsApi.entity(config.apiClient, module, id),
    onChanged: onChanged,
    meId: s.userId,
    isAdmin: s.isBusinessAdmin || s.isSuperadmin,
  );
}

/// Record comments tab: threads like the web (reply → nested thread, collapse,
/// reply quote), mention chips, link previews, file preview, edit / delete.
///
/// With a [controller] the host shows [NxCommentComposer] (sticky at the
/// bottom of the screen); without one the composer sits under the list.
class EntityCommentsPanel extends StatefulWidget {
  const EntityCommentsPanel({
    super.key,
    required this.module,
    required this.id,
    required this.comments,
    required this.onChanged,
    this.controller,
    this.focusCommentId,
    this.onAddFile,
  });

  /// "แนบไฟล์" in the ไฟล์ view (camera / gallery / file → a comment).
  final VoidCallback? onAddFile;

  final String module;
  final String id;
  final List<Map<String, dynamic>> comments;
  final Future<void> Function() onChanged;
  final NxCommentsController? controller;

  /// Comment to scroll to and highlight (mention notification deep link).
  final String? focusCommentId;

  @override
  State<EntityCommentsPanel> createState() => _EntityCommentsPanelState();
}

class _EntityCommentsPanelState extends State<EntityCommentsPanel> {
  NxCommentsController? _own;
  String? _pendingFocus;

  /// ทั้งหมด (threads) or ไฟล์ (every attachment of every comment).
  bool _filesOnly = false;

  NxCommentsController get _ctl =>
      widget.controller ?? (_own ??= entityCommentsController(context, module: widget.module, id: widget.id, onChanged: widget.onChanged));

  @override
  void initState() {
    super.initState();
    _pendingFocus = widget.focusCommentId;
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus());
  }

  @override
  void didUpdateWidget(covariant EntityCommentsPanel old) {
    super.didUpdateWidget(old);
    _own?.onChanged = widget.onChanged;
    if (widget.focusCommentId != old.focusCommentId) _pendingFocus = widget.focusCommentId;
    if (_pendingFocus != null) WidgetsBinding.instance.addPostFrameCallback((_) => _focus());
  }

  void _focus() {
    final id = _pendingFocus;
    if (!mounted || id == null || id.isEmpty) return;
    if (!widget.comments.any((c) => '${c['id']}' == id)) return;
    _pendingFocus = null;
    _ctl.flash(id, duration: const Duration(seconds: 4));
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inline = widget.controller == null;
    final theme = Theme.of(context);
    final files = [for (final c in widget.comments) ...nxCommentFiles(c)];
    Widget chip(String label, bool files, Key key) => ChoiceChip(
          key: key,
          label: Text(tr(label)),
          selected: _filesOnly == files,
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          onSelected: (_) => setState(() => _filesOnly = files),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (files.isNotEmpty || _filesOnly)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Wrap(spacing: 8, children: [
              chip('ทั้งหมด', false, const ValueKey('comments-filter-all')),
              chip('ไฟล์ (${files.length})', true, const ValueKey('comments-filter-files')),
            ]),
          ),
        if (_filesOnly) ...[
          if (files.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(tr('ยังไม่มีไฟล์แนบ'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            )
          else
            NxAttachmentStrip(
              key: const ValueKey('comments-files-grid'),
              items: files,
              columns: 3,
              onOpenFile: (a) => openCommentFile(context, a),
              onFileActions: (a) => showCommentFileActions(context, a),
            ),
          if (widget.onAddFile != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(key: const ValueKey('comments-add-file'), onPressed: widget.onAddFile, icon: const Icon(NxI.paperclip, size: 18), label: Text(tr('แนบไฟล์'))),
            ),
        ] else
          NxCommentThreadView(
            comments: widget.comments,
            controller: _ctl,
            emptyText: 'ยังไม่มีคอมเม้นท์ — เริ่มพิมพ์ด้านล่าง',
          ),
        if (inline) ...[
          const SizedBox(height: 8),
          NxCommentComposer(controller: _ctl),
        ],
      ],
    );
  }
}
