import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';

/// Quick replies ("/" in Omni Chat) — AI knowledge `social_reply`. Owners / admins add, edit, turn off and
/// delete; everyone else reads. `{{customer_name}}` / `{{business_name}}` are filled in when used.
class OmniQuickRepliesScreen extends StatefulWidget {
  const OmniQuickRepliesScreen({super.key});

  @override
  State<OmniQuickRepliesScreen> createState() => _OmniQuickRepliesScreenState();
}

class _OmniQuickRepliesScreenState extends State<OmniQuickRepliesScreen> {
  List<Map<String, dynamic>>? _items;
  Object? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _canEdit {
    final s = context.read<AppConfig>().session;
    return s.isBusinessAdmin || s.isSuperadmin;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = _dataList(await _api.getOmniKnowledgeAll());
      if (mounted) setState(() => _items = d);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  static List<Map<String, dynamic>> _dataList(List<Map<String, dynamic>> l) => l;

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(t))));

  Future<void> _edit([Map<String, dynamic>? item]) async {
    final title = TextEditingController(text: '${item?['title'] ?? ''}');
    final content = TextEditingController(text: '${item?['content'] ?? ''}');
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(ctx).bottom + 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr(item == null ? 'คำตอบด่วนใหม่' : 'แก้คำตอบด่วน'), style: Theme.of(ctx).textTheme.titleMedium),
          const SizedBox(height: 12),
          TextField(key: const ValueKey('omni-qr-title'), controller: title, maxLength: 80, decoration: InputDecoration(labelText: tr('ชื่อ (ใช้ค้นหาหลัง /)'))),
          TextField(
            key: const ValueKey('omni-qr-content'),
            controller: content,
            minLines: 3,
            maxLines: 8,
            decoration: InputDecoration(labelText: tr('ข้อความ'), helperText: tr('ใส่ {{customer_name}} หรือ {{business_name}} ได้')),
          ),
          const SizedBox(height: 14),
          FilledButton(key: const ValueKey('omni-qr-save'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('บันทึก'))),
        ]),
      ),
    );
    if (ok != true || title.text.trim().isEmpty || content.text.trim().isEmpty) return;
    try {
      if (item == null) {
        await _api.createOmniQuickReply(title.text.trim(), content.text.trim());
      } else {
        await _api.updateOmniQuickReply('${item['id']}', title: title.text.trim(), content: content.text.trim());
      }
      HapticFeedback.lightImpact();
      await _load();
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _toggle(Map<String, dynamic> item, bool on) async {
    try {
      await _api.updateOmniQuickReply('${item['id']}', active: on);
      await _load();
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _delete(Map<String, dynamic> item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ลบคำตอบด่วนนี้?')),
        content: Text('${item['title']}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ลบ'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.deleteOmniQuickReply('${item['id']}');
      await _load();
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: Text(tr('คำตอบด่วน'))),
      floatingActionButton: _canEdit ? FloatingActionButton.extended(key: const ValueKey('omni-qr-add'), onPressed: _edit, icon: const Icon(NxI.plus), label: Text(tr('เพิ่ม'))) : null,
      body: items == null
          ? Center(child: _error != null ? Text(formatApiError(_error!)) : const CircularProgressIndicator())
          : items.isEmpty
              ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(tr('ยังไม่มีคำตอบด่วน — ใช้ในแชทโดยพิมพ์ /'), textAlign: TextAlign.center)))
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 96),
                  itemCount: items.length + (_canEdit ? 0 : 1),
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    if (i == items.length) {
                      return Padding(padding: const EdgeInsets.all(16), child: Text(tr('ดูได้อย่างเดียว — เจ้าของหรือผู้ดูแลธุรกิจเป็นคนแก้'), style: TextStyle(color: cs.onSurfaceVariant)));
                    }
                    final r = items[i];
                    final on = r['is_active'] != false && r['is_active'] != 0;
                    return ListTile(
                      key: ValueKey('omni-qr-${r['id']}'),
                      leading: Icon(NxI.lightning, color: on ? cs.primary : cs.onSurfaceVariant),
                      title: Text('${r['title'] ?? ''}', style: TextStyle(color: on ? null : cs.onSurfaceVariant)),
                      subtitle: Text('${r['content'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
                      onTap: _canEdit ? () => _edit(r) : null,
                      trailing: _canEdit
                          ? Row(mainAxisSize: MainAxisSize.min, children: [
                              Switch(value: on, onChanged: (v) => _toggle(r, v)),
                              IconButton(tooltip: tr('ลบ'), icon: Icon(NxI.trash, color: cs.error), onPressed: () => _delete(r)),
                            ])
                          : null,
                    );
                  },
                ),
    );
  }
}
