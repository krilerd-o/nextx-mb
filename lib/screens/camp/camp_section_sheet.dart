import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_emoji_picker.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_search_field.dart';
import '../chat/home/chat_list_widgets.dart' show ChatRoomAvatar;
import 'camp_channel.dart' show campIsPrivate;
import 'camp_sidebar_model.dart';

/// What the section sheet returns: name, emoji, the rooms ticked and where the section goes.
typedef CampSectionForm = ({String name, String? emoji, List<String> roomIds, bool top});

/// Create / edit a sidebar section (web SectionFormDialog): name (required, unique), emoji,
/// searchable room checklist, position, live preview. [preselect] ticks a room ("ย้ายไป → หมวดใหม่").
Future<CampSectionForm?> showCampSectionSheet(
  BuildContext context, {
  required List<Map<String, dynamic>> rooms,
  required List<CampSection> sections,
  CampSection? editing,
  String? preselect,
}) {
  return showNxSnapSheet<CampSectionForm>(
    context: context,
    snaps: const [0.9],
    title: editing == null ? 'สร้างหมวดหมู่ใหม่' : 'แก้ไขหมวดหมู่',
    builder: (ctx, controller) => _SectionForm(rooms: rooms, sections: sections, editing: editing, preselect: preselect, controller: controller),
  );
}

class _SectionForm extends StatefulWidget {
  const _SectionForm({required this.rooms, required this.sections, required this.controller, this.editing, this.preselect});
  final List<Map<String, dynamic>> rooms;
  final List<CampSection> sections;
  final CampSection? editing;
  final String? preselect;
  final ScrollController controller;

  @override
  State<_SectionForm> createState() => _SectionFormState();
}

class _SectionFormState extends State<_SectionForm> {
  late final _name = TextEditingController(text: widget.editing?.name ?? '');
  final _q = TextEditingController();
  late String? _emoji = widget.editing?.emoji;
  late final Set<String> _picked = {...?widget.editing?.roomIds, ?widget.preselect};
  var _top = false;
  var _tried = false;

  String? get _error {
    final n = _name.text.trim();
    if (n.isEmpty) return tr('กรุณาตั้งชื่อหมวด');
    final dup = widget.sections.any((s) => s != widget.editing && s.name.trim().toLowerCase() == n.toLowerCase());
    if (dup) return tr('มีหมวดชื่อนี้แล้ว');
    return null;
  }

  @override
  void dispose() {
    _name.dispose();
    _q.dispose();
    super.dispose();
  }

  void _save() {
    setState(() => _tried = true);
    if (_error != null) return;
    Navigator.pop<CampSectionForm>(context, (name: _name.text.trim(), emoji: _emoji, roomIds: [..._picked], top: _top));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final q = _q.text.trim().toLowerCase();
    final list = [
      for (final r in campSortFrequent(widget.rooms))
        if (q.isEmpty || chatRoomTitle(r).toLowerCase().contains(q)) r,
    ];
    final err = _tried ? _error : null;
    final me = context.read<AppConfig>().session.userId;
    return Column(
      children: [
        Expanded(
          child: ListView(
            controller: widget.controller,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            children: [
              Text(tr('ชื่อหมวด'), style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              Row(
                children: [
                  InkWell(
                    key: const ValueKey('camp-secform-emoji'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: () async {
                      final e = await showNxEmojiPicker(context, quick: const ['📁', '⭐', '🔥', '💼', '🤝', '📣', '🛠️', '🎯']);
                      if (e != null && mounted) setState(() => _emoji = e);
                    },
                    child: Container(
                      width: 48,
                      height: 48,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(10)),
                      child: _emoji == null ? Icon(NxI.smiley, color: cs.onSurfaceVariant) : Text(_emoji!, style: const TextStyle(fontSize: 22)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('camp-secform-name'),
                      controller: _name,
                      autofocus: widget.editing == null,
                      maxLength: 80,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(hintText: tr('เช่น ลูกค้า VIP, ทีมขาย'), counterText: '', errorText: err),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: Text(tr('ตำแหน่ง'), style: theme.textTheme.labelLarge)),
                  ChoiceChip(key: const ValueKey('camp-secform-top'), label: Text(tr('บนสุด')), selected: _top, onSelected: (_) => setState(() => _top = true)),
                  const SizedBox(width: 6),
                  ChoiceChip(key: const ValueKey('camp-secform-bottom'), label: Text(tr('ล่างสุด')), selected: !_top, onSelected: (_) => setState(() => _top = false)),
                ],
              ),
              const SizedBox(height: 14),
              // live preview
              Container(
                key: const ValueKey('camp-secform-preview'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(12)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('ตัวอย่าง'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 4),
                    Text(
                      '${_emoji ?? ''} ${_name.text.trim().isEmpty ? tr('หมวดใหม่') : _name.text.trim()}'.trim(),
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text('${_picked.length} ${tr('ห้อง')}', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(tr('เลือกห้องที่จะย้ายเข้าหมวดนี้'), style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              NxSearchField(controller: _q, hint: tr('ค้นหาห้อง'), onChanged: (_) => setState(() {})),
              const SizedBox(height: 4),
              for (final r in list)
                CheckboxListTile(
                  key: ValueKey('camp-secform-room-${r['id']}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _picked.contains('${r['id']}'),
                  onChanged: (v) => setState(() => v == true ? _picked.add('${r['id']}') : _picked.remove('${r['id']}')),
                  secondary: SizedBox(width: 28, child: Center(child: _roomIcon(context, r))),
                  title: Text(
                    chatRoomIsSelfDm(r, me) ? '${chatRoomTitle(r)} ${tr('(คุณ)')}' : chatRoomTitle(r).replaceFirst(RegExp(r'^#\s*'), ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(tr('ไม่พบห้อง'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
            child: Row(
              children: [
                Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tr('ยกเลิก')))),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('camp-secform-save'),
                    onPressed: _save,
                    child: Text(tr(widget.editing == null ? 'สร้างหมวด' : 'บันทึก')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _roomIcon(BuildContext context, Map<String, dynamic> r) {
    final cs = Theme.of(context).colorScheme;
    if (chatRoomIsDm(r) || r['room_type'] == 'mpim') return ChatRoomAvatar(room: r, size: 24);
    final emoji = '${r['icon_emoji'] ?? ''}'.trim();
    if (emoji.isNotEmpty) return Text(emoji, style: const TextStyle(fontSize: 16));
    return Icon(campIsPrivate(r) ? NxI.lock : NxI.hash, size: 16, color: cs.onSurfaceVariant);
  }
}
