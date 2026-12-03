import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/board_branding.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/comments/nx_comment_composer.dart' show pickCommentFiles;
import '../../widgets/nx_hero_cta.dart';
import '../../widgets/nx_icons.dart';

/// Board colours offered on the phone (same family as the web's board settings).
const kWsBoardColors = ['#6366F1', '#0EA5E9', '#10B981', '#F59E0B', '#EF4444', '#EC4899', '#8B5CF6', '#64748B'];

/// Cover picture (camera / photos / remove), icon and colour of a board — like the web's
/// board look editor. Saves with `POST /api/boards/upload-cover` + `PUT /api/boards/:id`.
/// Returns the board with the new look, or null when nothing was saved.
Future<Map<String, dynamic>?> showWsBoardLookSheet(BuildContext context, {required ApiClient api, required Map<String, dynamic> board}) {
  return showAppBottomSheet<Map<String, dynamic>>(
    context: context,
    title: tr('รูปปกและไอคอนบอร์ด'),
    child: _LookBody(api: api, board: board),
  );
}

class _LookBody extends StatefulWidget {
  const _LookBody({required this.api, required this.board});
  final ApiClient api;
  final Map<String, dynamic> board;

  @override
  State<_LookBody> createState() => _LookBodyState();
}

class _LookBodyState extends State<_LookBody> {
  late String? _icon = '${widget.board['icon'] ?? ''}'.isEmpty ? null : '${widget.board['icon']}';
  late String? _color = '${widget.board['color'] ?? ''}'.isEmpty ? null : '${widget.board['color']}';
  late String? _image = '${widget.board['image_url'] ?? ''}'.isEmpty ? null : '${widget.board['image_url']}';

  /// A new picture picked on this phone (uploaded on save).
  ({String name, Uint8List bytes})? _picked;
  bool _saving = false;
  String? _error;

  Map<String, dynamic> get _preview => {
        ...widget.board,
        'icon': _icon,
        'color': _color,
        'image_url': _picked != null ? null : _image,
      };

  Future<void> _pick(String source) async {
    try {
      final files = await pickCommentFiles(context, source);
      if (files.isEmpty || !mounted) return;
      final f = files.first;
      if (f.bytes.length > 10 * 1024 * 1024) {
        setState(() => _error = tr('รูปใหญ่เกิน 10 MB'));
        return;
      }
      HapticFeedback.selectionClick();
      setState(() {
        _picked = (name: f.name, bytes: f.bytes);
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = tr('เปิดกล้อง / คลังรูปไม่ได้'));
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final body = <String, dynamic>{};
      var image = _image;
      if (_picked != null) {
        image = await widget.api.uploadBoardCover(MultipartFile.fromBytes(_picked!.bytes, filename: _picked!.name));
      }
      String? norm(Object? v) => '${v ?? ''}'.isEmpty ? null : '$v';
      if (norm(image) != norm(widget.board['image_url'])) body['image_url'] = image;
      if (norm(_icon) != norm(widget.board['icon'])) body['icon'] = _icon;
      if (norm(_color) != norm(widget.board['color'])) body['color'] = _color;
      if (body.isEmpty) {
        if (mounted) Navigator.pop(context);
        return;
      }
      await widget.api.updateBoard('${widget.board['id']}', body);
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.pop(context, {...widget.board, ...body});
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = formatApiError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hasPicture = _picked != null || _image != null;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        // Live preview — one picture, like the board card.
        ClipRRect(
          key: const ValueKey('ws-look-preview'),
          borderRadius: BorderRadius.circular(20),
          child: AspectRatio(
            aspectRatio: 2.2,
            child: _picked != null
                ? Image.memory(
                    _picked!.bytes,
                    fit: BoxFit.cover,
                    // A file the phone can't decode: keep the icon preview instead of an error box.
                    errorBuilder: (_, _, _) => WsBoardVisual(board: {..._preview, 'image_url': null}, resolve: widget.api.absoluteUrl),
                  )
                : WsBoardVisual(board: _preview, resolve: widget.api.absoluteUrl),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              key: const ValueKey('ws-look-camera'),
              onPressed: _saving ? null : () => _pick('camera'),
              icon: const Icon(NxI.camera, size: 18),
              label: Text(tr('ถ่ายรูป')),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              key: const ValueKey('ws-look-gallery'),
              onPressed: _saving ? null : () => _pick('gallery'),
              icon: const Icon(NxI.images, size: 18),
              label: Text(tr('เลือกรูป')),
            ),
          ),
          if (hasPicture) ...[
            const SizedBox(width: 8),
            IconButton.outlined(
              key: const ValueKey('ws-look-remove'),
              tooltip: tr('เอารูปปกออก'),
              onPressed: _saving
                  ? null
                  : () => setState(() {
                        _picked = null;
                        _image = null;
                      }),
              icon: Icon(NxI.trash, size: 18, color: cs.error),
            ),
          ],
        ]),
        const SizedBox(height: 18),
        Text(tr('ไอคอน'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        Text(
          tr(hasPicture ? 'แสดงเมื่อไม่มีรูปปก และในแถบนำทาง' : 'แสดงบนการ์ดบอร์ด'),
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _iconTile(null, 'Aa'),
          for (final e in kBoardIconEmoji.entries) _iconTile(e.key, e.value),
        ]),
        const SizedBox(height: 18),
        Text(tr('สีบอร์ด'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (final c in kWsBoardColors)
            InkResponse(
              key: ValueKey('ws-look-color-$c'),
              radius: 22,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _color = c);
              },
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: boardColor(c, cs.primary),
                  shape: BoxShape.circle,
                  border: Border.all(color: (_color ?? '').toUpperCase() == c ? cs.onSurface : Colors.transparent, width: 2.5),
                ),
                child: (_color ?? '').toUpperCase() == c ? const Icon(NxI.check, size: 16, color: Colors.white) : null,
              ),
            ),
        ]),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: cs.error)),
        ],
        const SizedBox(height: 18),
        KeyedSubtree(
          key: const ValueKey('ws-look-save'),
          child: NxHeroCta(label: _saving ? 'กำลังบันทึก…' : 'บันทึก', onPressed: _saving ? null : _save),
        ),
      ]),
    );
  }

  Widget _iconTile(String? key, String symbol) {
    final cs = Theme.of(context).colorScheme;
    final on = _icon == key;
    return InkWell(
      key: ValueKey('ws-look-icon-${key ?? 'none'}'),
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _icon = key);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 48,
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? cs.primaryContainer : cs.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: on ? cs.primary : Colors.transparent, width: 2),
        ),
        child: key == 'board'
            ? Icon(NxI.kanban, size: 22, color: cs.onSurfaceVariant)
            : Text(
                symbol,
                style: TextStyle(fontSize: key == null ? 16 : 22, fontWeight: FontWeight.w800, color: cs.onSurfaceVariant, fontFamilyFallback: kEmojiFallback),
              ),
      ),
    );
  }
}
