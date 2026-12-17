// หน้า "ระบบอื่น" — ตารางไอคอนเต็มจอ + โหมดจัดการ (ลากจัดลำดับ, ซ่อน/แสดงแอปบริษัท, แก้ไข, ลบ, เพิ่ม)
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import 'app_launcher_form.dart';
import 'app_launcher_icon.dart';
import 'app_launcher_model.dart';
import 'app_launcher_open.dart';

/// เปิดฟอร์มเพิ่ม/แก้ไข → คืน true ถ้ามีการเปลี่ยนแปลง
Future<bool> openAppLauncherForm(BuildContext context, {AppLauncherItem? item, required bool canManageCompany}) async {
  final res = await nxPush<Object?>(context, AppLauncherFormScreen(item: item, canManageCompany: canManageCompany), root: true);
  return res != null;
}

/// ตารางแบบ Google: กว้างเท่ากันทุกช่อง สูงตามเนื้อหา (ชื่อ 2 บรรทัด / ตัวอักษรขยายได้ ไม่ล้น)
class LauncherGrid extends StatelessWidget {
  const LauncherGrid({super.key, required this.children, this.columns = 4});
  final List<Widget> children;
  final int columns;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth / columns;
      return Wrap(children: [for (final ch in children) SizedBox(width: w, child: ch)]);
    });
  }
}

class AppLauncherTile extends StatelessWidget {
  const AppLauncherTile({super.key, required this.item, required this.onTap, this.size = 52, this.dim = false});
  final AppLauncherItem item;
  final VoidCallback onTap;
  final double size;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Opacity(
      opacity: dim ? 0.5 : 1,
      child: InkWell(
        key: ValueKey('app-launcher-tile-${item.id}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AppLauncherIcon(item: item, size: size),
            const SizedBox(height: 6),
            Text(
              item.name,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.2, color: theme.colorScheme.onSurface),
            ),
          ]),
        ),
      ),
    );
  }
}

class AppLauncherScreen extends StatefulWidget {
  const AppLauncherScreen({super.key, this.initialEditing = false});
  final bool initialEditing;

  @override
  State<AppLauncherScreen> createState() => _AppLauncherScreenState();
}

class _AppLauncherScreenState extends State<AppLauncherScreen> {
  AppLauncherData? _data;
  bool _loading = true;
  String? _error;
  late bool _editing = widget.initialEditing;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final j = await context.read<AppConfig>().apiClient.getAppLauncher();
      if (!mounted) return;
      setState(() => _data = AppLauncherData.fromJson(j));
    } catch (_) {
      if (mounted) setState(() => _error = tr('โหลดรายการระบบอื่นไม่สำเร็จ'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _savePrefs(List<AppLauncherItem> next, {required List<int> order, required List<int> hidden}) async {
    final prev = _data!;
    setState(() => _data = AppLauncherData(items: next, canManage: prev.canManage));
    try {
      await context.read<AppConfig>().apiClient.saveAppLauncherPrefs(order: order, hidden: hidden);
    } catch (_) {
      if (!mounted) return;
      setState(() => _data = prev);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('บันทึกไม่สำเร็จ'))));
    }
  }

  void _reorder(int oldIndex, int newIndex) {
    final d = _data!;
    final order = launcherOrderAfterMove(d.visible, d.hiddenItems, oldIndex, newIndex);
    final byId = {for (final i in d.items) i.id: i};
    _savePrefs([for (final id in order) byId[id]!], order: order, hidden: d.hiddenItems.map((i) => i.id).toList());
  }

  void _toggleHidden(AppLauncherItem item) {
    final d = _data!;
    final next = [for (final i in d.items) i.id == item.id ? i.copyWith(hidden: !item.hidden) : i];
    _savePrefs(next, order: next.map((i) => i.id).toList(), hidden: next.where((i) => i.hidden).map((i) => i.id).toList());
  }

  Future<void> _form({AppLauncherItem? item}) async {
    final changed = await openAppLauncherForm(context, item: item, canManageCompany: _data?.canManage ?? false);
    if (changed && mounted) await _load();
  }

  Widget _grid(List<AppLauncherItem> items, {bool dim = false, bool addTile = false}) {
    return LauncherGrid(children: [
      for (final it in items) AppLauncherTile(item: it, dim: dim, onTap: () => openLauncherItem(context, it)),
      if (addTile) _AddTile(onTap: () => _form()),
    ]);
  }

  Widget _editList(AppLauncherData d) {
    final theme = Theme.of(context);
    Widget row(AppLauncherItem it, {Key? key, int? index}) => ListTile(
          key: key,
          leading: AppLauncherIcon(item: it, size: 40),
          title: Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${launcherHost(it.url)} · ${tr(it.isCompany ? 'บริษัท' : 'ของฉัน')} · ${tr(it.opensInApp ? 'เปิดในแอป' : 'เปิดเบราว์เซอร์')}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (it.isCompany)
              IconButton(
                key: ValueKey('app-launcher-hide-${it.id}'),
                tooltip: tr(it.hidden ? 'แสดง' : 'ซ่อน'),
                icon: Icon(it.hidden ? LucideIcons300.eye : LucideIcons300.eyeOff),
                onPressed: () => _toggleHidden(it),
              ),
            if (d.canEdit(it))
              IconButton(
                key: ValueKey('app-launcher-edit-${it.id}'),
                tooltip: tr('แก้ไข'),
                icon: const Icon(LucideIcons300.pencil),
                onPressed: () => _form(item: it),
              ),
            if (index != null)
              ReorderableDragStartListener(index: index, child: const Padding(padding: EdgeInsets.all(8), child: Icon(LucideIcons300.gripVertical))),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Text(tr('ลากเพื่อจัดลำดับ · ซ่อนแอปของบริษัทได้ · แก้ไข/ลบแอปของคุณ'),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ),
      ReorderableListView(
        key: const ValueKey('app-launcher-reorder'),
        shrinkWrap: true,
        buildDefaultDragHandles: false,
        physics: const NeverScrollableScrollPhysics(),
        onReorderItem: _reorder,
        children: [for (final (i, it) in d.visible.indexed) row(it, key: ValueKey('app-launcher-row-${it.id}'), index: i)],
      ),
      if (d.hiddenItems.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(tr('ซ่อนไว้ ({n})').replaceAll('{n}', '${d.hiddenItems.length}'), style: theme.textTheme.labelLarge),
        ),
        for (final it in d.hiddenItems) Opacity(opacity: 0.6, child: row(it, key: ValueKey('app-launcher-row-${it.id}'))),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(_editing ? 'จัดการระบบอื่น' : 'ระบบอื่น')),
        actions: [
          if (d != null)
            TextButton.icon(
              key: const ValueKey('app-launcher-edit-toggle'),
              onPressed: () => setState(() => _editing = !_editing),
              icon: Icon(_editing ? LucideIcons300.check : LucideIcons300.pencil, size: 18),
              label: Text(tr(_editing ? 'เสร็จ' : 'ปรับแต่ง')),
            ),
        ],
      ),
      floatingActionButton: d == null
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('app-launcher-add-fab'),
              shape: const StadiumBorder(),
              onPressed: () => _form(),
              icon: const Icon(LucideIcons300.plus),
              label: Text(tr('เพิ่มแอป')),
            ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
          children: [
            if (d == null && _loading) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
            if (d == null && _error != null)
              Padding(
                padding: const EdgeInsets.all(32),
                child: Column(children: [
                  Text(_error!),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _load, child: Text(tr('ลองใหม่'))),
                ]),
              ),
            if (d != null && _editing) _editList(d),
            if (d != null && !_editing) ...[
              _grid(d.visible, addTile: true),
              if (d.hiddenItems.isNotEmpty) ...[
                const Divider(height: 24),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                  child: Text(tr('ซ่อนไว้ ({n})').replaceAll('{n}', '${d.hiddenItems.length}'),
                      style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ),
                _grid(d.hiddenItems, dim: true),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      key: const ValueKey('app-launcher-add'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: cs.outline, width: 1.5)),
            child: Icon(LucideIcons300.plus, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Text(tr('เพิ่มแอป'), style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}
