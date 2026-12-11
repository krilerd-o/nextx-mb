import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import '../../core/i18n.dart';
import 'ws_detail_parts.dart';

/// (done, total) over checkable rows — headers don't count, like the web.
(int, int) checklistProgress(List<Map<String, dynamic>> items) {
  final rows = items.where((i) => i['item_kind']?.toString() != 'header').toList();
  return (rows.where((i) => i['status']?.toString() == 'done').length, rows.length);
}

/// Smart checklist of a workspace task
/// (`/api/boards/:b/items/task/:id/smart-checklist`).
class SmartChecklistSection extends StatefulWidget {
  const SmartChecklistSection({super.key, required this.boardId, required this.taskId, this.onCount});

  final String boardId;
  final String taskId;

  /// Number of items after each load / add / delete (the task page hides an empty list).
  final ValueChanged<int>? onCount;

  @override
  State<SmartChecklistSection> createState() => _SmartChecklistSectionState();
}

class _SmartChecklistSectionState extends State<SmartChecklistSection> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _busy = false;
  final _add = TextEditingController();

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _add.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final items = await _api.getSmartChecklist(widget.boardId, widget.taskId);
      if (mounted) setState(() => _items = items);
      widget.onCount?.call(items.length);
    } catch (_) {
      // Feature off / no access: the section simply stays empty.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(Map<String, dynamic> item, bool done) => _run(() async {
    final id = item['id']?.toString() ?? '';
    setState(() => item['status'] = done ? 'done' : 'todo');
    try {
      await _api.updateSmartChecklistItem(widget.boardId, id, {'status': done ? 'done' : 'todo'});
    } catch (_) {
      if (mounted) setState(() => item['status'] = done ? 'todo' : 'done');
      rethrow;
    }
  });

  Future<void> _addItem() async {
    final title = _add.text.trim();
    if (title.isEmpty) return;
    await _run(() async {
      final item = await _api.addSmartChecklistItem(widget.boardId, widget.taskId, title);
      _add.clear();
      if (mounted) setState(() => _items = [..._items, item]);
      widget.onCount?.call(_items.length);
    });
  }

  Future<void> _delete(Map<String, dynamic> item) => _run(() async {
    await _api.deleteSmartChecklistItem(widget.boardId, item['id']?.toString() ?? '');
    if (mounted) setState(() => _items = _items.where((e) => e != item).toList());
    widget.onCount?.call(_items.length);
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (done, total) = checklistProgress(_items);
    const accent = Color(0xFF14B8A6);
    // Same box, header and spacing as "งานย่อย" (WsSection).
    return WsSection(
      title: 'เช็กลิสต์',
      icon: NxI.listChecks,
      color: accent,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (_busy) const Padding(padding: EdgeInsets.only(right: 8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
        if (total > 0) Text('$done/$total', style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800)),
      ]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (total > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: done / total, minHeight: 6, color: accent),
              ),
            ),
          if (_loading) const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator()),
          for (final item in _items)
            if (item['item_kind']?.toString() == 'header')
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 2),
                child: Text(tr(item['title']?.toString() ?? ''), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
              )
            else
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: item['status']?.toString() == 'done',
                onChanged: _busy ? null : (v) => _toggle(item, v ?? false),
                title: Text(
                  tr(item['title']?.toString() ?? ''),
                  style: item['status']?.toString() == 'done' || item['status']?.toString() == 'skipped'
                      ? TextStyle(decoration: TextDecoration.lineThrough, color: cs.onSurfaceVariant)
                      : null,
                ),
                secondary: IconButton(tooltip: tr('ลบ'), icon: const Icon(NxI.x, size: 16), onPressed: _busy ? null : () => _delete(item)),
              ),
          TextField(
            controller: _add,
            enabled: !_busy,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _addItem(),
            decoration: InputDecoration(
              hintText: tr('เพิ่มรายการในเช็กลิสต์ แล้วกด Enter'),
              isDense: true,
              border: InputBorder.none,
              prefixIcon: const Icon(NxI.plus, size: 18),
              suffixIcon: IconButton(tooltip: tr('ส่ง'), icon: const Icon(NxI.paperPlaneTilt, size: 18), onPressed: _busy ? null : _addItem),
            ),
          ),
        ],
      ),
    );
  }
}
