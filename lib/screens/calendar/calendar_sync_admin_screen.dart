import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/calendar_sync_models.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import 'calendar_sync_screen.dart';

/// Admin: every connected calendar in the business — KPIs, search, actions,
/// "ask to reconnect", history, and the business-wide on/off switch.
class CalendarSyncAdminScreen extends StatefulWidget {
  const CalendarSyncAdminScreen({super.key});

  static const pageSize = 30;

  @override
  State<CalendarSyncAdminScreen> createState() => _CalendarSyncAdminScreenState();
}

class _CalendarSyncAdminScreenState extends State<CalendarSyncAdminScreen> {
  Map<String, dynamic>? _config;
  List<CalConnection>? _list;
  int _total = 0;
  CalSummary _summary = const CalSummary();
  String _status = 'all';
  String _q = '';
  Object? _error;
  bool _busy = false;
  bool _loadingMore = false;
  (String, Color)? _notice;
  Timer? _debounce;
  Timer? _poll;
  int _seq = 0;
  final _search = TextEditingController();

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _syncOff => _config?['enabled'] == false;

  static const _ok = Color(0xFF047857);
  static const _bad = Color(0xFFB91C1C);
  static const _warn = Color(0xFFB45309);

  @override
  void initState() {
    super.initState();
    _api.calendarSyncConfig().then((c) {
      if (mounted) setState(() => _config = c);
    }).catchError((_) {});
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _poll?.cancel();
    _search.dispose();
    super.dispose();
  }

  /// First page (or every row loaded so far when [keepCount]).
  Future<void> _load({bool keepCount = false}) async {
    final seq = ++_seq;
    final limit = keepCount ? (_list?.length ?? 0).clamp(CalendarSyncAdminScreen.pageSize, 500) : CalendarSyncAdminScreen.pageSize;
    try {
      final d = await _api.calendarSyncListAdmin(q: _q, status: _status, limit: limit);
      if (!mounted || seq != _seq) return;
      final raw = d['list'];
      setState(() {
        _list = [if (raw is List) for (final m in raw) if (m is Map) CalConnection.fromJson(Map<String, dynamic>.from(m))];
        _total = int.tryParse('${d['total'] ?? _list!.length}') ?? _list!.length;
        _summary = CalSummary.fromJson(d['summary'] is Map ? Map<String, dynamic>.from(d['summary'] as Map) : null);
        _error = null;
      });
      _schedulePoll();
    } catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e);
    }
  }

  Future<void> _more() async {
    final list = _list;
    if (list == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final d = await _api.calendarSyncListAdmin(q: _q, status: _status, offset: list.length);
      final raw = d['list'];
      if (!mounted) return;
      setState(() {
        _list = [...list, if (raw is List) for (final m in raw) if (m is Map) CalConnection.fromJson(Map<String, dynamic>.from(m))];
        _total = int.tryParse('${d['total'] ?? _total}') ?? _total;
      });
    } catch (e) {
      if (mounted) setState(() => _notice = (formatApiError(e), _bad));
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _schedulePoll() {
    _poll?.cancel();
    if ((_list ?? const []).any((c) => c.syncing)) _poll = Timer(const Duration(seconds: 6), () => _load(keepCount: true));
  }

  void _setStatus(String key) {
    setState(() {
      _status = (_status == key && key != 'all') ? 'all' : key;
      _list = null;
    });
    _load();
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted || v.trim() == _q) return;
      setState(() {
        _q = v.trim();
        _list = null;
      });
      _load();
    });
  }

  Future<void> _run(Future<void> Function() job, {String? ok}) async {
    setState(() => _busy = true);
    try {
      await job();
      if (ok != null && mounted) setState(() => _notice = (ok, _ok));
      await _load(keepCount: true);
    } catch (e) {
      if (mounted) setState(() => _notice = (formatApiError(e), _bad));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remind(CalConnection c) async {
    setState(() => _busy = true);
    try {
      await _api.calendarSyncRemind(c.id);
      if (mounted) setState(() => _notice = ('แจ้งเจ้าของบัญชีให้เชื่อมต่อใหม่แล้ว', _ok));
      await _load(keepCount: true);
    } catch (e) {
      if (!mounted) return;
      final soon = calErrorStatus(e) == 429;
      setState(() => _notice = soon ? ('แจ้งเจ้าของบัญชีไปแล้วเมื่อไม่นานนี้ — ลองใหม่ได้ในอีกไม่เกิน 1 ชั่วโมง', _warn) : (formatApiError(e), _bad));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleBusiness(bool on) async {
    if (!on) {
      final yes = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (ctx) => AlertDialog(
          title: Text(tr('ปิดการซิงก์ปฏิทินของธุรกิจ?')),
          content: Text(tr('ทุกบัญชีจะหยุดซิงก์ และปุ่มเชื่อมต่อจะหายไปจนกว่าจะเปิดอีกครั้ง — การเชื่อมต่อเดิมยังอยู่')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
            FilledButton(key: const ValueKey('calsync-adm-off-confirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ปิดการซิงก์'))),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    await _run(() async {
      await _api.calendarSyncSetBusinessEnabled(on);
      final c = await _api.calendarSyncConfig().catchError((_) => <String, dynamic>{...?_config, 'enabled': on});
      if (mounted) setState(() => _config = c);
    }, ok: on ? 'เปิดการซิงก์ปฏิทินของธุรกิจแล้ว' : 'ปิดการซิงก์ปฏิทินของธุรกิจแล้ว');
  }

  Future<void> _actions(CalConnection c) async {
    final off = _syncOff;
    final owner = c.owner?.display ?? '';
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: CalProviderBadge(provider: c.provider),
              title: Text(c.email, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(owner.isEmpty ? c.providerName : '${tr('ของ $owner')}${c.isMine ? ' (${tr('คุณ')})' : ''}'),
            ),
            const Divider(height: 1),
            if (!off) ...[
              ListTile(key: const ValueKey('calsync-adm-act-setup'), leading: const Icon(NxI.gear), title: Text(tr('ตั้งค่าการซิงก์')), onTap: () => Navigator.pop(ctx, 'setup')),
              if (c.status == 'active') ListTile(key: const ValueKey('calsync-adm-act-sync'), leading: const Icon(NxI.arrowsClockwise), title: Text(tr('ซิงก์เดี๋ยวนี้')), onTap: () => Navigator.pop(ctx, 'sync')),
              if (c.status == 'paused')
                ListTile(key: const ValueKey('calsync-adm-act-resume'), leading: const Icon(NxI.play), title: Text(tr('ซิงก์ต่อ')), onTap: () => Navigator.pop(ctx, 'resume'))
              else if (!c.needsSetup && c.status != 'error')
                ListTile(key: const ValueKey('calsync-adm-act-pause'), leading: const Icon(NxI.pause), title: Text(tr('หยุดชั่วคราว')), onTap: () => Navigator.pop(ctx, 'pause')),
              if (c.status == 'active') ListTile(key: const ValueKey('calsync-adm-act-resync'), leading: const Icon(NxI.arrowCounterClockwise), title: Text(tr('ซิงก์ใหม่ทั้งหมด…')), onTap: () => Navigator.pop(ctx, 'resync')),
              if (calCanRemind(c)) ListTile(key: const ValueKey('calsync-adm-act-remind'), leading: const Icon(NxI.bellRinging), title: Text(tr('แจ้งให้เชื่อมต่อใหม่')), onTap: () => Navigator.pop(ctx, 'remind')),
            ],
            ListTile(key: const ValueKey('calsync-adm-act-history'), leading: const Icon(NxI.clockCounterClockwise), title: Text(tr('ประวัติการจัดการ')), onTap: () => Navigator.pop(ctx, 'history')),
            ListTile(
              key: const ValueKey('calsync-adm-act-disconnect'),
              leading: const Icon(NxI.trash, color: Color(0xFFDC2626)),
              title: Text(tr('ยกเลิกการเชื่อมต่อ…'), style: const TextStyle(color: Color(0xFFDC2626))),
              onTap: () => Navigator.pop(ctx, 'disconnect'),
            ),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
    if (act == null || !mounted) return;
    switch (act) {
      case 'setup':
        CalConnection full;
        try {
          full = CalConnection.fromJson(await _api.calendarSyncGet(c.id));
        } catch (e) {
          if (mounted) setState(() => _notice = (formatApiError(e), _bad));
          return;
        }
        if (!mounted) return;
        final saved = await showCalSetupSheet(context, conn: full, api: _api, ownerName: c.isMine ? null : owner);
        if (saved == true && mounted) {
          setState(() => _notice = ('บันทึกแล้ว', _ok));
          await _load(keepCount: true);
        }
      case 'sync':
        await _run(() => _api.calendarSyncNow(c.id), ok: 'เริ่มซิงก์แล้ว');
      case 'pause':
        await _run(() => _api.calendarSyncPause(c.id), ok: 'หยุดซิงก์ชั่วคราวแล้ว');
      case 'resume':
        await _run(() => _api.calendarSyncResume(c.id), ok: 'ซิงก์ต่อแล้ว');
      case 'resync':
        final mode = await showCalResyncDialog(context);
        if (mode != null && mounted) await _run(() => _api.calendarSyncResync(c.id, mode: mode), ok: 'เริ่มซิงก์ใหม่แล้ว');
      case 'remind':
        await _remind(c);
      case 'history':
        await showCalHistorySheet(context, api: _api, conn: c);
      case 'disconnect':
        final choice = await showCalDisconnectDialog(context, c);
        if (choice != null && mounted) {
          await _run(() => _api.calendarSyncDisconnect(c.id, deleteActivities: choice == 'delete'), ok: 'ยกเลิกการเชื่อมต่อแล้ว');
        }
    }
  }

  Color _kpiColor(String key, ColorScheme cs) => switch (key) {
        'active' => const Color(0xFF16A34A),
        'error' => const Color(0xFFDC2626),
        'pending_setup' => const Color(0xFF0284C7),
        'paused' => const Color(0xFFD97706),
        'syncing' => const Color(0xFF4F46E5),
        _ => cs.onSurface,
      };

  Widget _kpis(ThemeData theme) {
    final cs = theme.colorScheme;
    return SizedBox(
      key: const ValueKey('calsync-adm-kpis'),
      height: 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: calAdminKpis.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final (key, label) = calAdminKpis[i];
          final selected = _status == key;
          final color = _kpiColor(key, cs);
          final n = _summary.of(key);
          final alarm = key == 'error' && n > 0;
          return Semantics(
            selected: selected,
            button: true,
            child: InkWell(
              key: ValueKey('calsync-adm-kpi-$key'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => _setStatus(key),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                constraints: const BoxConstraints(minWidth: 84),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: selected ? cs.primary.withValues(alpha: 0.10) : (alarm ? const Color(0xFFEF4444).withValues(alpha: 0.08) : cs.surfaceContainerLow),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: selected ? cs.primary : cs.outlineVariant.withValues(alpha: 0.6), width: selected ? 1.5 : 1),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text('$n', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: key == 'all' ? cs.onSurface : color)),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    if (alarm) ...[const Icon(NxI.warningCircle, size: 12, color: Color(0xFFDC2626)), const SizedBox(width: 3)],
                    Text(tr(label), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _row(CalConnection c, ThemeData theme) {
    final cs = theme.colorScheme;
    final (label, color) = calStatusLook(c);
    final owner = c.owner?.display ?? '';
    final act = c.lastAdminAction;
    return Card(
      key: ValueKey('calsync-adm-row-${c.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6))),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _busy ? null : () => _actions(c),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CalProviderBadge(provider: c.provider, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                    child: Text(owner.isEmpty ? c.email : owner, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  if (c.isMine) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(999)),
                      child: Text(tr('คุณ'), style: theme.textTheme.labelSmall),
                    ),
                  ],
                ]),
                const SizedBox(height: 2),
                Text(c.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
                    child: Text(tr(label), style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700)),
                  ),
                  Text('${tr('ซิงก์ล่าสุด')} ${tr(calWhenShort(c.lastSyncAt))}', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
                if (act != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    key: const ValueKey('calsync-adm-last'),
                    '${calAdminActionText(act)} · ${tr(calWhenShort(act.at))}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ]),
            ),
            IconButton(key: ValueKey('calsync-adm-menu-${c.id}'), tooltip: tr('เพิ่มเติม'), icon: const Icon(NxI.dotsThree), onPressed: _busy ? null : () => _actions(c)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final list = _list;
    final dark = theme.brightness == Brightness.dark;
    return NxScrollScaffold(
      header: const NxAppHeader(title: 'การเชื่อมต่อของทุกคน'),
      body: NxRefresh(
        onRefresh: () async {
          await _load(keepCount: true);
          final c = await _api.calendarSyncConfig().catchError((_) => _config ?? <String, dynamic>{});
          if (mounted) setState(() => _config = c);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (_config != null)
              Card(
                key: const ValueKey('calsync-adm-business'),
                margin: const EdgeInsets.only(bottom: 12),
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6))),
                child: SwitchListTile(
                  key: const ValueKey('calsync-adm-business-switch'),
                  value: !_syncOff,
                  onChanged: _busy ? null : _toggleBusiness,
                  title: Text(tr('เปิดใช้การซิงก์ปฏิทินในธุรกิจนี้'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(tr(_syncOff ? 'ปิดอยู่ — ทุกบัญชีหยุดซิงก์ และเชื่อมต่อใหม่ไม่ได้' : 'ทุกคนในธุรกิจเชื่อม Google / Outlook ของตัวเองได้')),
                ),
              ),
            if (_notice != null)
              Container(
                key: const ValueKey('calsync-adm-notice'),
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
                decoration: BoxDecoration(color: _notice!.$2.withValues(alpha: dark ? 0.22 : 0.10), borderRadius: BorderRadius.circular(14)),
                child: Row(children: [
                  Icon(_notice!.$2 == _ok ? NxI.checkCircle : NxI.warningCircle, size: 18, color: dark ? Color.lerp(_notice!.$2, Colors.white, 0.45) : _notice!.$2),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(tr(_notice!.$1), style: theme.textTheme.bodySmall?.copyWith(color: dark ? Color.lerp(_notice!.$2, Colors.white, 0.45) : _notice!.$2, fontWeight: FontWeight.w600)),
                  ),
                  IconButton(visualDensity: VisualDensity.compact, tooltip: tr('ปิด'), icon: const Icon(NxI.x, size: 16), onPressed: () => setState(() => _notice = null)),
                ]),
              ),
            _kpis(theme),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('calsync-adm-search'),
              controller: _search,
              onChanged: _onSearch,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(NxI.magnifyingGlass, size: 18),
                hintText: tr('ค้นหาชื่อ / อีเมล'),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 12),
            if (list == null && _error == null)
              const NxSkeletonList(rows: 3)
            else if (list == null)
              Padding(padding: const EdgeInsets.all(24), child: Text(tr(formatApiError(_error!)), textAlign: TextAlign.center))
            else if (list.isEmpty)
              Padding(
                key: const ValueKey('calsync-adm-empty'),
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Text(tr(_q.isEmpty && _status == 'all' ? 'ยังไม่มีใครเชื่อมต่อปฏิทิน' : 'ไม่พบบัญชีที่ตรงกับตัวกรอง'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('${list.length} / $_total ${tr('บัญชี')}', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              ),
              for (final c in list) _row(c, theme),
              if (list.length < _total)
                OutlinedButton(
                  key: const ValueKey('calsync-adm-more'),
                  onPressed: _loadingMore ? null : _more,
                  child: _loadingMore ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('โหลดเพิ่ม')),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
