import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/menu_access.dart';
import '../../core/nx_page_route.dart';
import '../../core/session_state.dart';
import '../../services/api_exceptions.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_cached_future.dart';
import '../../widgets/nx_icons.dart';
import '../crm/deal_pipeline_screen.dart';
import 'dashboard_screen.dart';
import 'report_specs.dart';
import 'saved_report_screen.dart';

/// Menu key of saved reports on the web (`analytics-report`).
const kAnalyticsReportMenu = 'analytics-report';

/// Dashboards this person may open.
List<DashSpec> visibleDashboards(SessionState s, List<DashSpec> all) => [for (final d in all) if (MenuAccess.allow(s, d.menuKey)) d];

/// Whether the Reports hub has anything to show.
bool reportsHubVisible(SessionState s) =>
    visibleDashboards(s, salesDashboards).isNotEmpty ||
    visibleDashboards(s, serviceDashboards).isNotEmpty ||
    MenuAccess.allow(s, kAnalyticsReportMenu) ||
    MenuAccess.allow(s, 'deal');

/// Reports & dashboards: sales and service dashboards, the deal pipeline, and saved reports.
class ReportsHubScreen extends StatefulWidget {
  const ReportsHubScreen({super.key, this.initialTab = 0});

  /// 0 = dashboards, 1 = saved reports.
  final int initialTab;

  @override
  State<ReportsHubScreen> createState() => _ReportsHubScreenState();
}

class _ReportsHubScreenState extends State<ReportsHubScreen> {
  @override
  Widget build(BuildContext context) {
    final session = context.watch<AppConfig>().session;
    final canReports = MenuAccess.allow(session, kAnalyticsReportMenu);
    final dashboards = _Dashboards(session: session);
    return DefaultTabController(
      length: canReports ? 2 : 1,
      initialIndex: canReports ? widget.initialTab.clamp(0, 1) : 0,
      child: Scaffold(
        appBar: PreferredSize(
          preferredSize: Size.fromHeight(canReports ? 112 : 64),
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const NxAppHeader(title: 'รายงานและแดชบอร์ด'),
              if (canReports)
                TabBar(
                  tabs: [Tab(key: const ValueKey('reports-tab-dash'), text: tr('แดชบอร์ด')), Tab(key: const ValueKey('reports-tab-saved'), text: tr('รายงานที่บันทึกไว้'))],
                ),
            ]),
          ),
        ),
        body: canReports ? TabBarView(children: [dashboards, const SavedReportsList()]) : dashboards,
      ),
    );
  }
}

class _Dashboards extends StatelessWidget {
  const _Dashboards({required this.session});
  final SessionState session;

  @override
  Widget build(BuildContext context) {
    final sales = visibleDashboards(session, salesDashboards);
    final service = visibleDashboards(session, serviceDashboards);
    final canDeal = MenuAccess.allow(session, 'deal');
    if (sales.isEmpty && service.isEmpty && !canDeal) {
      return Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(tr('ยังไม่มีแดชบอร์ดที่คุณเปิดได้ — ขอสิทธิ์จากผู้ดูแลระบบ'), textAlign: TextAlign.center)));
    }
    return ListView(
      key: const ValueKey('reports-dashboards'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        if (canDeal || sales.isNotEmpty) _group(context, 'งานขาย'),
        if (canDeal)
          _Tile(
            key: const ValueKey('reports-open-pipeline'),
            icon: NxI.kanban,
            title: 'ไปป์ไลน์ดีล',
            subtitle: 'ลากดีลข้ามขั้น ดูมูลค่าแต่ละขั้น',
            onTap: () => nxPush<void>(context, const DealPipelineScreen()),
          ),
        for (final d in sales) _dashTile(context, d),
        if (service.isNotEmpty) _group(context, 'งานบริการ'),
        for (final d in service) _dashTile(context, d),
      ],
    );
  }

  Widget _group(BuildContext context, String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Text(tr(t), style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );

  Widget _dashTile(BuildContext context, DashSpec d) => _Tile(
        key: ValueKey('reports-open-${d.id}'),
        icon: d.icon,
        title: d.title,
        onTap: () => nxPush<void>(context, DashboardScreen(spec: d)),
      );
}

class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.icon, required this.title, this.subtitle, required this.onTap});
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        minVerticalPadding: 12,
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(12)),
          child: Icon(icon, color: cs.onPrimaryContainer, size: 22),
        ),
        title: Text(tr(title), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: subtitle == null ? null : Text(tr(subtitle!)),
        trailing: Icon(NxI.caretRight, color: cs.onSurfaceVariant),
        onTap: onTap,
      ),
    );
  }
}

/// Saved reports (`/api/analytics-reports`): search, favourites first, tap to run.
class SavedReportsList extends StatefulWidget {
  const SavedReportsList({super.key});

  @override
  State<SavedReportsList> createState() => _SavedReportsListState();
}

class _SavedReportsListState extends State<SavedReportsList> {
  String _q = '';
  bool _favOnly = false;
  Set<String> _fav = {};

  Future<List<Map<String, dynamic>>> _load() async {
    final api = context.read<AppConfig>().apiClient;
    final results = await Future.wait([
      api.getAnalyticsReports(),
      api.getAnalyticsReportFavorites().catchError((Object _) => <String>{}),
    ]);
    _fav = results[1] as Set<String>;
    return results[0] as List<Map<String, dynamic>>;
  }

  Future<void> _toggleFav(String id) async {
    final on = !_fav.contains(id);
    setState(() => on ? _fav.add(id) : _fav.remove(id));
    try {
      await context.read<AppConfig>().apiClient.setAnalyticsReportFavorite(id, on);
    } catch (e) {
      if (!mounted) return;
      setState(() => on ? _fav.remove(id) : _fav.add(id));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Row(children: [
          Expanded(
            child: TextField(
              key: const ValueKey('reports-search'),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(NxI.magnifyingGlass, size: 18),
                hintText: tr('ค้นหารายงาน'),
                filled: true,
                fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
              onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
            ),
          ),
          const SizedBox(width: 8),
          FilterChip(
            key: const ValueKey('reports-fav-only'),
            label: Text(tr('รายการโปรด')),
            avatar: Icon(_favOnly ? NxI.starFill : NxI.star, size: 16),
            selected: _favOnly,
            showCheckmark: false,
            onSelected: (v) => setState(() => _favOnly = v),
          ),
        ]),
      ),
      Expanded(
        child: NxCachedFuture<List<Map<String, dynamic>>>(
          load: _load,
          isEmpty: (l) => l.isEmpty,
          empty: Center(child: Text(tr('ยังไม่มีรายงาน — สร้างรายงานได้บนเว็บ'))),
          builder: (context, all) {
            final list = [
              for (final r in all)
                if ((!_favOnly || _fav.contains('${r['id']}')) &&
                    (_q.isEmpty || '${r['name'] ?? ''} ${r['name_en'] ?? ''} ${r['folder_name'] ?? ''}'.toLowerCase().contains(_q)))
                  r,
            ]..sort((a, b) => (_fav.contains('${b['id']}') ? 1 : 0).compareTo(_fav.contains('${a['id']}') ? 1 : 0));
            if (list.isEmpty) return Center(child: Text(tr('ไม่พบรายงาน')));
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              itemCount: list.length,
              itemBuilder: (context, i) {
                final r = list[i];
                final id = '${r['id']}';
                final fav = _fav.contains(id);
                final sub = [r['folder_name'], _typeLabel('${r['report_type'] ?? ''}'), r['primary_module']].where((e) => e != null && '$e'.isNotEmpty).join(' · ');
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    key: ValueKey('report-row-$id'),
                    leading: Icon(NxI.chartBar, color: cs.primary),
                    title: Text('${r['name'] ?? '-'}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: sub.isEmpty ? null : Text(tr(sub), maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: IconButton(
                      key: ValueKey('report-fav-$id'),
                      tooltip: tr(fav ? 'เอาออกจากรายการโปรด' : 'เพิ่มในรายการโปรด'),
                      icon: Icon(fav ? NxI.starFill : NxI.star, color: fav ? const Color(0xFFF59E0B) : cs.onSurfaceVariant),
                      onPressed: () => _toggleFav(id),
                    ),
                    onTap: () => nxPush<void>(context, SavedReportScreen(id: id, name: '${r['name'] ?? ''}')),
                  ),
                );
              },
            );
          },
        ),
      ),
    ]);
  }

  String _typeLabel(String t) => switch (t) {
        'tabular' => 'ตาราง',
        'summary' => 'สรุป',
        'matrix' => 'เมทริกซ์',
        'dashboard' => 'แดชบอร์ด',
        _ => '',
      };
}
