// หน้า "ระบบอื่น" — ตารางไอคอนเต็มจอ + โหมดจัดการ (ลากจัดลำดับ, ซ่อน/แสดงแอปบริษัท, แก้ไข, ลบ, เพิ่ม)
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import 'app_launcher_delete_sheet.dart';
import 'app_launcher_form.dart';
import 'app_launcher_icon.dart';
import 'app_launcher_model.dart';
import 'app_launcher_open.dart';

/// เปิดฟอร์มเพิ่ม/แก้ไข → คืนผล (null = ไม่เปลี่ยน, AppLauncherItem, AppLauncherDeleted, AppLauncherHideRequest)
Future<Object?> openAppLauncherForm(BuildContext context, {AppLauncherItem? item, required bool canManageCompany}) {
  return nxPush<Object?>(context, AppLauncherFormScreen(item: item, canManageCompany: canManageCompany), root: true);
}

/// ค้นหาในหน้า: ตรงกับชื่อหรือโดเมน (เหมือนเว็บ filterLauncherItems)
List<AppLauncherItem> filterLauncherItems(List<AppLauncherItem> items, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return items;
  return items.where((i) => i.name.toLowerCase().contains(q) || launcherHost(i.url).toLowerCase().contains(q)).toList();
}

const kLauncherSearchFrom = 10;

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
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            LauncherIconShadow(radius: size * 0.3, child: AppLauncherIcon(item: item, size: size)),
            const SizedBox(height: 8),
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
  bool _showHidden = false;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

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
    setState(() => _data = prev.copyWith(items: next));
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
    final res = await openAppLauncherForm(context, item: item, canManageCompany: _data?.canManage ?? false);
    if (!mounted || res == null) return;
    if (res is AppLauncherHideRequest && item != null) {
      if (!item.hidden) _toggleHidden(item);
      return;
    }
    await _load();
  }

  Future<void> _delete(AppLauncherItem item) async {
    final choice = await showLauncherDeleteSheet(context, item);
    if (choice == null || !mounted) return;
    if (choice == LauncherDeleteChoice.hide) {
      _toggleHidden(item);
      return;
    }
    final d = _data!;
    setState(() => _data = d.copyWith(items: d.items.where((i) => i.id != item.id).toList()));
    try {
      await context.read<AppConfig>().apiClient.deleteAppLauncherItem(item.id);
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('ลบแอปแล้ว'))));
    } catch (_) {
      if (!mounted) return;
      setState(() => _data = d);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('บันทึกไม่สำเร็จ'))));
    }
  }

  Widget _grid(List<AppLauncherItem> items, {bool dim = false, bool addTile = false}) {
    return LauncherGrid(children: [
      for (final it in items) AppLauncherTile(item: it, dim: dim, onTap: () => _open(it)),
      if (addTile) _AddTile(onTap: () => _form()),
    ]);
  }

  void _open(AppLauncherItem it) => openLauncherItem(context, it, onRecent: (r) {
        if (mounted && _data != null) setState(() => _data = _data!.copyWith(recent: r));
      });

  Future<void> _clearRecent() async {
    final prev = _data!;
    setState(() => _data = prev.copyWith(recent: const []));
    try {
      await context.read<AppConfig>().apiClient.saveAppLauncherPrefs(recent: const []);
    } catch (_) {
      if (!mounted) return;
      setState(() => _data = prev);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('บันทึกไม่สำเร็จ'))));
    }
  }

  /// แถว "ใช้ล่าสุด" — เมื่อมีแอปตั้งแต่ 6 ตัว และเคยเปิดแอปแล้ว
  Widget _recentRow(AppLauncherData d) {
    final recent = d.visible.length >= kLauncherRecentFrom ? d.recentItems() : const <AppLauncherItem>[];
    if (recent.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final label = theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        key: const ValueKey('app-launcher-recent'),
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
        decoration: BoxDecoration(
          color: theme.brightness == Brightness.dark ? Colors.white.withValues(alpha: 0.05) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const SizedBox(width: 10),
            Icon(LucideIcons300.clock3, size: 15, color: cs.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(child: Text(tr('ใช้ล่าสุด'), style: label)),
            TextButton(
              key: const ValueKey('app-launcher-recent-clear'),
              onPressed: _clearRecent,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: cs.onSurfaceVariant),
              child: Text(tr('ล้าง')),
            ),
          ]),
          Row(children: [
            for (final it in recent)
              Expanded(
                child: InkWell(
                  key: ValueKey('app-launcher-recent-${it.id}'),
                  onTap: () => _open(it),
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      LauncherIconShadow(radius: 12, child: AppLauncherIcon(item: it, size: 40)),
                      const SizedBox(height: 6),
                      Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ),
              ),
            for (var i = recent.length; i < kLauncherRecentMax; i++) const Expanded(child: SizedBox()),
          ]),
        ]),
      ),
      Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 0), child: Text(tr('แอปทั้งหมด'), style: label)),
    ]);
  }

  Widget _editList(AppLauncherData d) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget action(Key key, String tip, IconData icon, VoidCallback onTap, {Color? color}) => IconButton(
          key: key,
          tooltip: tr(tip),
          visualDensity: VisualDensity.compact,
          icon: Icon(icon, size: 20, color: color ?? cs.onSurfaceVariant),
          onPressed: onTap,
        );
    Widget row(AppLauncherItem it, {required Key key, int? index}) => Padding(
          key: key,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Material(
            color: cs.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6))),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Row(children: [
                if (index != null)
                  ReorderableDragStartListener(
                    index: index,
                    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10), child: Icon(LucideIcons300.gripVertical, size: 18, color: cs.outline)),
                  )
                else
                  const SizedBox(width: 30),
                Opacity(opacity: it.hidden ? 0.45 : 1, child: AppLauncherIcon(item: it, size: 40)),
                const SizedBox(width: 12),
                Expanded(
                  child: Opacity(
                    opacity: it.hidden ? 0.6 : 1,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 1),
                      LauncherScopeLine(item: it),
                    ]),
                  ),
                ),
                if (it.isCompany)
                  action(ValueKey('app-launcher-hide-${it.id}'), it.hidden ? 'แสดง' : 'ซ่อน', it.hidden ? LucideIcons300.eye : LucideIcons300.eyeOff, () => _toggleHidden(it),
                      color: it.hidden ? cs.primary : null),
                if (d.canEdit(it)) ...[
                  action(ValueKey('app-launcher-edit-${it.id}'), 'แก้ไข', LucideIcons300.pencil, () => _form(item: it)),
                  action(ValueKey('app-launcher-delete-${it.id}'), 'ลบ', LucideIcons300.trash2, () => _delete(it)),
                ],
              ]),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        child: Builder(builder: (_) {
          // วาด ⋮⋮ เป็นไอคอนจริง (บางฟอนต์บนมือถือไม่มีอักษร ⋮)
          final style = theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
          final parts = tr('ลาก ⋮⋮ เพื่อจัดลำดับ · ซ่อนแอปของบริษัทได้').split('⋮⋮');
          return Text.rich(TextSpan(style: style, children: [
            TextSpan(text: parts.first),
            if (parts.length > 1) ...[
              WidgetSpan(alignment: PlaceholderAlignment.middle, child: Icon(LucideIcons300.gripVertical, size: 14, color: cs.onSurfaceVariant)),
              TextSpan(text: parts.sublist(1).join('⋮⋮')),
            ],
          ]));
        }),
      ),
      ReorderableListView(
        key: const ValueKey('app-launcher-reorder'),
        shrinkWrap: true,
        buildDefaultDragHandles: false,
        physics: const NeverScrollableScrollPhysics(),
        onReorderItem: _reorder,
        proxyDecorator: (child, _, anim) => Material(color: Colors.transparent, elevation: 6 * anim.value, shadowColor: Colors.black26, child: child),
        children: [for (final (i, it) in d.visible.indexed) row(it, key: ValueKey('app-launcher-row-${it.id}'), index: i)],
      ),
      if (d.hiddenItems.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
          child: Text(tr('ซ่อนไว้ ({n})').replaceAll('{n}', '${d.hiddenItems.length}'),
              style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
        ),
        for (final it in d.hiddenItems) row(it, key: ValueKey('app-launcher-row-${it.id}')),
      ],
    ]);
  }

  Widget _empty() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      key: const ValueKey('app-launcher-empty'),
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 24),
      child: Column(children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
          child: Icon(LucideIcons300.layoutGrid, size: 28, color: cs.primary),
        ),
        const SizedBox(height: 14),
        Text(tr('ยังไม่มีแอป'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(tr('เพิ่มระบบที่ใช้บ่อยไว้ที่นี่ เปิดได้ในคลิกเดียว'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    );
  }

  Widget _gridView(AppLauncherData d) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final q = _search.text;
    final results = filterLauncherItems(d.items, q);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d.items.length >= kLauncherSearchFrom)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: TextField(
            key: const ValueKey('app-launcher-search'),
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: tr('ค้นหาแอป'),
              prefixIcon: const Icon(LucideIcons300.search, size: 18),
              suffixIcon: q.isEmpty ? null : IconButton(tooltip: tr('ล้าง'), icon: const Icon(LucideIcons300.x, size: 16), onPressed: () => setState(_search.clear)),
              isDense: true,
              filled: true,
              fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.5),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
        ),
      if (q.trim().isNotEmpty) ...[
        if (results.isEmpty)
          Padding(padding: const EdgeInsets.all(32), child: Text(tr('ไม่พบแอปที่ค้นหา'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall)),
        _grid(results),
      ] else if (d.items.isEmpty)
        _empty()
      else ...[
        _recentRow(d),
        _grid(d.visible, addTile: true),
        if (d.hiddenItems.isNotEmpty) ...[
          const SizedBox(height: 8),
          Divider(height: 1, indent: 8, endIndent: 8, color: cs.outlineVariant.withValues(alpha: 0.6)),
          InkWell(
            key: const ValueKey('app-launcher-hidden-toggle'),
            onTap: () => setState(() => _showHidden = !_showHidden),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Row(children: [
                Icon(LucideIcons300.eyeOff, size: 16, color: cs.onSurfaceVariant),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(tr('ซ่อนไว้ ({n})').replaceAll('{n}', '${d.hiddenItems.length}'),
                      style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
                ),
                AnimatedRotation(
                  turns: _showHidden ? 0.5 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Icon(LucideIcons300.chevronDown, size: 18, color: cs.onSurfaceVariant),
                ),
              ]),
            ),
          ),
          if (_showHidden) _grid(d.hiddenItems, dim: true),
        ],
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(_editing ? 'จัดการระบบอื่น' : 'ระบบอื่น')),
        actions: [
          if (d != null)
            TextButton.icon(
              key: const ValueKey('app-launcher-edit-toggle'),
              onPressed: () => setState(() {
                _editing = !_editing;
                _search.clear();
              }),
              icon: Icon(_editing ? LucideIcons300.check : LucideIcons300.slidersHorizontal, size: 18),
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
            if (d != null && !_editing) _gridView(d),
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
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: cs.primary.withValues(alpha: 0.06),
              border: Border.all(color: cs.primary.withValues(alpha: 0.35), width: 1.5),
            ),
            child: Icon(LucideIcons300.plus, color: cs.primary),
          ),
          const SizedBox(height: 8),
          Text(tr('เพิ่มแอป'), style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}
