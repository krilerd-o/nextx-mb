import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/calendar_oauth_launcher.dart';
import '../../core/calendar_sync_models.dart';
import '../../core/i18n.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/nx_launch.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';

/// Why sign-in came back without an account (server `calendar_oauth_error`).
String calOauthErrorText(String code) => switch (code) {
      'access_denied' => 'ยกเลิกการให้สิทธิ์ — ยังไม่ได้เชื่อมต่อปฏิทิน',
      'session_expired' => 'หมดเวลาการเชื่อมต่อ — ลองกดเชื่อมต่ออีกครั้ง',
      'email_mismatch' => 'อีเมลที่ล็อกอินไม่ตรงกับบัญชีเดิม',
      'sync_disabled' => 'ผู้ดูแลระบบปิดการซิงก์ปฏิทินของธุรกิจนี้ไว้',
      _ => 'เชื่อมต่อไม่สำเร็จ — ลองอีกครั้ง',
    };

/// Setup link for an account the user cannot open here (another business, or already removed).
const calNotFoundText = 'ไม่พบบัญชีนี้ — อาจอยู่ในธุรกิจอื่น หรือถูกยกเลิกการเชื่อมต่อไปแล้ว';

/// "แอดมิน สมชาย หยุดซิงก์" — Thai line (already translated).
String calAdminActionText(CalAdminAction a) {
  final who = a.actor?.display ?? '';
  final verb = tr(calHistoryLabel(a.action));
  return who.isEmpty ? '${tr('แอดมิน')} $verb' : '${tr('แอดมิน')} $who $verb';
}

String calWhenShort(String? raw) => _when(raw);

String _when(String? raw) {
  final d = parseThai(raw);
  if (d == null) return 'ยังไม่เคยซิงก์';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
}

/// ปฏิทินที่เชื่อมต่อ — Google Calendar / Outlook sync for the signed-in user.
/// Opened from the calendar's menu, or by the server after sign-in:
/// `moainext://app/calendar-sync?setup=<id>` opens the setup sheet straight away.
class CalendarSyncScreen extends StatefulWidget {
  const CalendarSyncScreen({super.key, this.setupId, this.oauthError, this.focusId});

  final String? setupId;
  final String? oauthError;
  /// `?id=` from a notification ("sync broke", "an admin paused it") → highlight that account.
  final String? focusId;

  @override
  State<CalendarSyncScreen> createState() => _CalendarSyncScreenState();
}

class _CalendarSyncScreenState extends State<CalendarSyncScreen> with WidgetsBindingObserver {
  Map<String, dynamic>? _config;
  List<CalConnection>? _list;
  Object? _error;
  bool _busy = false;
  bool _waitingBrowser = false;
  (String, bool)? _notice; // text, success
  bool _noticeToCalendar = false;
  Timer? _poll;

  /// Out-of-range events per account (endless recurring events pulled before the range filter).
  final Map<String, Map<String, dynamic>> _outOfRange = {};
  final Set<String> _pruning = {};
  String _oorKey = '';

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _syncOff => _config?['enabled'] == false;
  bool get _isAdmin => _config?['is_admin'] == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if ((widget.oauthError ?? '').isNotEmpty) _notice = (calOauthErrorText(widget.oauthError!), false);
    _load().then((_) {
      final id = widget.setupId;
      if (id != null && id.isNotEmpty && mounted) {
        setState(() => _notice = ('เชื่อมต่อสำเร็จ — ตั้งค่าการซิงก์ได้เลย', true));
        _openSetup(id);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the browser sign-in without the deep link (closed the tab) → refresh.
    if (state == AppLifecycleState.resumed && _waitingBrowser) {
      _waitingBrowser = false;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final res = await Future.wait<Object>([
        _api.calendarSyncConfig().catchError((_) => <String, dynamic>{}),
        _api.calendarSyncList(),
      ]);
      if (!mounted) return;
      setState(() {
        final cfg = res[0] as Map<String, dynamic>;
        if (cfg.isNotEmpty) _config = cfg;
        _list = [for (final m in res[1] as List<Map<String, dynamic>>) CalConnection.fromJson(m)];
        _error = null;
      });
      _schedulePoll();
      _loadOutOfRange();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Once per sync / range change: how many events sit beyond each account's range.
  Future<void> _loadOutOfRange() async {
    final list = [
      for (final c in _list ?? const <CalConnection>[])
        if (c.status == 'active' && c.settings['direction'] != 'push' && !c.syncing) c,
    ];
    final key = [for (final c in list) '${c.id}|${c.lastSyncAt}|${c.settings['future_days']}|${c.settings['future_until']}'].join(',');
    if (key == _oorKey || _syncOff) return;
    _oorKey = key;
    for (final c in list) {
      try {
        final r = await _api.calendarSyncOutOfRange(c.id);
        if (mounted) setState(() => _outOfRange[c.id] = r);
      } catch (_) {}
    }
  }

  Future<void> _pruneOutOfRange(CalConnection c) async {
    setState(() => _pruning.add(c.id));
    try {
      final r = await _api.calendarSyncPruneOutOfRange(c.id);
      if (!mounted) return;
      final kept = int.tryParse('${r['kept'] ?? 0}') ?? 0;
      setState(() {
        _outOfRange[c.id] = {...?_outOfRange[c.id], 'count': 0};
        _notice = (
          '${tr('ล้างนัดที่เกินช่วงแล้ว')} ${r['removed'] ?? 0} ${tr('รายการ')}${kept > 0 ? ' · ${tr('เก็บไว้')} $kept ${tr('รายการที่มีการแก้ไขหรือคอมเมนต์')}' : ''}',
          true,
        );
      });
    } catch (e) {
      if (mounted) setState(() => _notice = (formatApiError(e), false));
    } finally {
      if (mounted) setState(() => _pruning.remove(c.id));
    }
  }

  void _schedulePoll() {
    _poll?.cancel();
    if ((_list ?? const []).any((c) => c.syncing)) _poll = Timer(const Duration(seconds: 4), _load);
  }

  void _backToCalendar() {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
      return;
    }
    // Opened from the sign-in deep link (nothing below) → go to the calendar.
    GoRouter.maybeOf(context)?.go(AppRoutes.calendar);
  }

  Future<void> _run(Future<void> Function() job, {String? ok}) async {
    setState(() => _busy = true);
    try {
      await job();
      if (ok != null && mounted) setState(() => _notice = (ok, true));
      await _load();
    } catch (e) {
      if (mounted) setState(() => _notice = (formatApiError(e), false));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Sign-in in a window inside the app; the external browser when that is not available.
  Future<void> _connect(String provider, {CalConnection? reconnect}) async {
    setState(() => _busy = true);
    try {
      final r = await _api.calendarSyncAuthStart(provider, reconnectId: reconnect?.id, loginHint: reconnect?.email, appCallback: 'session');
      final url = '${r['authUrl'] ?? ''}';
      if (url.isEmpty || !mounted) return;
      String callback;
      try {
        callback = await CalendarOAuthLauncher.instance.authenticate(url);
      } on CalOAuthCancelled {
        await _load(); // closed the window — nothing to say
        return;
      } catch (e) {
        debugPrint('[calendar-sync] in-app sign-in unavailable: $e');
        await _connectInBrowser(provider, reconnect: reconnect);
        return;
      }
      if (!mounted) return;
      final res = parseCalOAuthCallback(callback);
      if (res.error != null) {
        setState(() => _notice = (calOauthErrorText(res.error!), false));
        await _load();
        return;
      }
      await _load();
      if (res.setup != null && mounted) {
        setState(() => _notice = ('เชื่อมต่อสำเร็จ — ตั้งค่าการซิงก์ได้เลย', true));
        await _openSetup(res.setup!);
      }
    } catch (e) {
      if (mounted) setState(() => _notice = (formatApiError(e), false));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Fallback: the browser comes back through `moainext://app/calendar-sync`.
  Future<void> _connectInBrowser(String provider, {CalConnection? reconnect}) async {
    final r = await _api.calendarSyncAuthStart(provider, reconnectId: reconnect?.id, loginHint: reconnect?.email);
    final url = '${r['authUrl'] ?? ''}';
    if (url.isEmpty || !mounted) return;
    _waitingBrowser = true;
    setState(() => _notice = ('ล็อกอินและอนุญาตการเข้าถึงปฏิทินในเบราว์เซอร์ แล้วระบบจะพากลับมาที่แอป', true));
    await nxLaunch(context, Uri.parse(url));
  }

  Future<void> _pickProvider() async {
    final cfg = _config ?? const {};
    bool configured(String p) => (cfg[p] is Map) ? (cfg[p] as Map)['configured'] != false : true;
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(tr('เลือกผู้ให้บริการ — จะเปิดหน้าล็อกอินให้'), style: Theme.of(ctx).textTheme.bodyMedium),
          ),
          for (final p in const [('google', 'Google Calendar', 'Gmail / Google Workspace'), ('outlook', 'Outlook Calendar', 'Microsoft 365 / Outlook.com')])
            ListTile(
              key: ValueKey('calsync-pick-${p.$1}'),
              enabled: configured(p.$1),
              leading: CalProviderBadge(provider: p.$1),
              title: Text(p.$2),
              subtitle: Text(configured(p.$1) ? p.$3 : tr('ผู้ดูแลระบบยังไม่ได้ตั้งค่าการเชื่อมต่อนี้')),
              trailing: const Icon(NxI.arrowSquareOut, size: 18),
              onTap: () => Navigator.pop(ctx, p.$1),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (picked != null && mounted) await _connect(picked);
  }

  Future<void> _openSetup(String id) async {
    CalConnection conn;
    try {
      conn = CalConnection.fromJson(await _api.calendarSyncGet(id));
    } catch (e) {
      final code = calErrorStatus(e);
      final missing = code == 404 || code == 403;
      if (mounted) setState(() => _notice = (missing ? calNotFoundText : formatApiError(e), false));
      return;
    }
    if (!mounted) return;
    final saved = await showCalSetupSheet(context, conn: conn, api: _api);
    if (saved == true && mounted) {
      setState(() {
        _notice = ('บันทึกแล้ว — กำลังซิงก์นัดหมาย นัดจะขึ้นในปฏิทินเมื่อซิงก์เสร็จ', true);
        _noticeToCalendar = true;
      });
      await _load();
    }
  }

  Future<void> _disconnect(CalConnection c) async {
    final choice = await showCalDisconnectDialog(context, c);
    if (choice == null || !mounted) return;
    await _run(() => _api.calendarSyncDisconnect(c.id, deleteActivities: choice == 'delete'), ok: 'ยกเลิกการเชื่อมต่อแล้ว');
  }

  Future<void> _actions(CalConnection c) async {
    final off = _syncOff;
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(c.email, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(c.providerName), leading: CalProviderBadge(provider: c.provider)),
          const Divider(height: 1),
          if (!off) ...[
            ListTile(key: const ValueKey('calsync-act-setup'), leading: const Icon(NxI.gear), title: Text(tr('ตั้งค่าการซิงก์')), onTap: () => Navigator.pop(ctx, 'setup')),
            if (c.status == 'active') ListTile(key: const ValueKey('calsync-act-sync'), leading: const Icon(NxI.arrowsClockwise), title: Text(tr('ซิงก์เดี๋ยวนี้')), onTap: () => Navigator.pop(ctx, 'sync')),
            if (c.status == 'paused')
              ListTile(key: const ValueKey('calsync-act-resume'), leading: const Icon(NxI.play), title: Text(tr('ซิงก์ต่อ')), onTap: () => Navigator.pop(ctx, 'resume'))
            else if (!c.needsSetup)
              ListTile(key: const ValueKey('calsync-act-pause'), leading: const Icon(NxI.pause), title: Text(tr('หยุดชั่วคราว')), onTap: () => Navigator.pop(ctx, 'pause')),
            if (c.status == 'active') ListTile(key: const ValueKey('calsync-act-resync'), leading: const Icon(NxI.arrowCounterClockwise), title: Text(tr('ซิงก์ใหม่ทั้งหมด…')), onTap: () => Navigator.pop(ctx, 'resync')),
            ListTile(leading: const Icon(NxI.link), title: Text(tr('เชื่อมต่อใหม่')), onTap: () => Navigator.pop(ctx, 'reconnect')),
          ],
          ListTile(key: const ValueKey('calsync-act-history'), leading: const Icon(NxI.clockCounterClockwise), title: Text(tr('ประวัติการจัดการ')), onTap: () => Navigator.pop(ctx, 'history')),
          ListTile(
            key: const ValueKey('calsync-act-disconnect'),
            leading: const Icon(NxI.trash, color: Color(0xFFDC2626)),
            title: Text(tr('ยกเลิกการเชื่อมต่อ…'), style: const TextStyle(color: Color(0xFFDC2626))),
            onTap: () => Navigator.pop(ctx, 'disconnect'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (act == null || !mounted) return;
    switch (act) {
      case 'setup':
        await _openSetup(c.id);
      case 'sync':
        await _run(() => _api.calendarSyncNow(c.id), ok: 'เริ่มซิงก์แล้ว');
      case 'pause':
        await _run(() => _api.calendarSyncPause(c.id), ok: 'หยุดซิงก์ชั่วคราวแล้ว');
      case 'resume':
        await _run(() => _api.calendarSyncResume(c.id), ok: 'ซิงก์ต่อแล้ว');
      case 'resync':
        final mode = await showCalResyncDialog(context);
        if (mode != null && mounted) await _run(() => _api.calendarSyncResync(c.id, mode: mode), ok: 'เริ่มซิงก์ใหม่แล้ว');
      case 'history':
        await showCalHistorySheet(context, api: _api, conn: c);
      case 'reconnect':
        await _connect(c.provider, reconnect: c);
      case 'disconnect':
        await _disconnect(c);
    }
  }

  Widget _noticeBar(ThemeData theme) {
    final (text, ok) = _notice!;
    final dark = theme.brightness == Brightness.dark;
    final fg = ok ? (dark ? const Color(0xFF6EE7B7) : const Color(0xFF047857)) : (dark ? const Color(0xFFFCA5A5) : const Color(0xFFB91C1C));
    final bg = ok ? const Color(0xFF10B981).withValues(alpha: dark ? 0.16 : 0.12) : const Color(0xFFEF4444).withValues(alpha: dark ? 0.16 : 0.12);
    return Container(
      key: const ValueKey('calsync-notice'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Icon(ok ? NxI.checkCircle : NxI.warningCircle, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(child: Text(tr(text), style: theme.textTheme.bodySmall?.copyWith(color: fg, fontWeight: FontWeight.w600))),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: tr('ปิด'),
            icon: Icon(NxI.x, size: 16, color: fg),
            onPressed: () => setState(() {
              _notice = null;
              _noticeToCalendar = false;
            }),
          ),
        ]),
        if (ok && _noticeToCalendar)
          Padding(
            padding: const EdgeInsets.only(left: 28, top: 4, right: 10),
            child: FilledButton.icon(
              key: const ValueKey('calsync-notice-calendar'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669), foregroundColor: Colors.white, visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 14)),
              onPressed: _backToCalendar,
              icon: const Icon(NxI.calendarBlank, size: 16),
              label: Text(tr('กลับไปยังปฏิทิน')),
            ),
          ),
      ]),
    );
  }

  Widget _card(CalConnection c, ThemeData theme) {
    final cs = theme.colorScheme;
    final (label, color) = calStatusLook(c);
    final enabled = c.sources.where((s) => s.enabled).toList();
    final focused = widget.focusId != null && widget.focusId == c.id;
    final act = c.lastAdminAction;
    return Card(
      key: ValueKey('calsync-account-${c.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: focused ? BorderSide(color: cs.primary, width: 1.5) : BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _actions(c),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CalProviderBadge(provider: c.provider),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text('${c.providerName} · ${tr('ซิงก์ล่าสุด')} ${tr(_when(c.lastSyncAt))}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
                    child: Text(tr(label), style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700)),
                  ),
                  for (final s in enabled.take(3))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(999)),
                      child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall),
                    ),
                ]),
                if (c.syncing) ...[
                  const SizedBox(height: 8),
                  Text('${tr('กำลังซิงก์')} · ${c.jobDone} ${tr('นัด')}', style: theme.textTheme.bodySmall?.copyWith(color: cs.primary)),
                  const SizedBox(height: 4),
                  const LinearProgressIndicator(minHeight: 3),
                ],
                if ((int.tryParse('${_outOfRange[c.id]?['count'] ?? 0}') ?? 0) > 0 && !_syncOff) ...[
                  const SizedBox(height: 8),
                  Container(
                    key: ValueKey('calsync-out-of-range-${c.id}'),
                    padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                    decoration: BoxDecoration(color: const Color(0xFFF59E0B).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                    child: Row(children: [
                      Expanded(
                        child: Text(
                          '${tr('พบนัดที่ดึงมาเกินช่วง')} ${_outOfRange[c.id]!['count']} ${tr('รายการ')} — ${tr('ส่วนใหญ่มาจากนัดประจำที่ไม่มีวันสิ้นสุด')}',
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.brightness == Brightness.dark ? const Color(0xFFFCD34D) : const Color(0xFF92400E)),
                        ),
                      ),
                      TextButton(
                        key: ValueKey('calsync-prune-${c.id}'),
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(0, 32)),
                        onPressed: _pruning.contains(c.id) ? null : () => _pruneOutOfRange(c),
                        child: Text(_pruning.contains(c.id) ? tr('กำลังล้าง…') : tr('ล้าง')),
                      ),
                    ]),
                  ),
                ],
                if (c.lastError != null && !c.needsSetup) ...[
                  const SizedBox(height: 8),
                  Text(c.lastError!, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFDC2626))),
                ],
                if (act != null) ...[
                  const SizedBox(height: 8),
                  Row(key: const ValueKey('calsync-admin-action'), children: [
                    Icon(NxI.shieldCheck, size: 14, color: cs.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${calAdminActionText(act)} · ${tr(_when(act.at))}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('calsync-history-link'),
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(0, 32)),
                      onPressed: () => showCalHistorySheet(context, api: _api, conn: c),
                      child: Text(tr('ดูประวัติ')),
                    ),
                  ]),
                ],
              ]),
            ),
            if (c.needsSetup && !_syncOff)
              FilledButton(
                key: ValueKey('calsync-setup-${c.id}'),
                style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 12)),
                onPressed: () => _openSetup(c.id),
                child: Text(tr('ตั้งค่า')),
              )
            else
              IconButton(tooltip: tr('เพิ่มเติม'), icon: const Icon(NxI.dotsThree), onPressed: () => _actions(c)),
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
    return NxScrollScaffold(
      header: NxAppHeader(
        title: 'ปฏิทินที่เชื่อมต่อ',
        actions: [
          IconButton(
            key: const ValueKey('calsync-back-to-calendar'),
            tooltip: tr('กลับไปยังปฏิทิน'),
            icon: const Icon(NxI.calendarBlank),
            onPressed: _backToCalendar,
          ),
        ],
      ),
      body: NxRefresh(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Text(tr('ซิงก์นัดหมายกับ Google Calendar และ Outlook แบบสองทาง — เชื่อมได้หลายบัญชี'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 12),
            if (_notice != null) _noticeBar(theme),
            if (_syncOff)
              Container(
                key: const ValueKey('calsync-disabled'),
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: const Color(0xFFF59E0B).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(14)),
                child: Text(tr('ผู้ดูแลระบบปิดการซิงก์ปฏิทินของธุรกิจนี้ไว้ — ตอนนี้เชื่อมต่อหรือซิงก์ปฏิทินไม่ได้'), style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFB45309), fontWeight: FontWeight.w600)),
              ),
            if (_isAdmin)
              Card(
                key: const ValueKey('calsync-admin-entry'),
                margin: const EdgeInsets.only(bottom: 12),
                elevation: 0,
                color: cs.primary.withValues(alpha: 0.06),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cs.primary.withValues(alpha: 0.25))),
                child: ListTile(
                  leading: Icon(NxI.users, color: cs.primary),
                  title: Text(tr('การเชื่อมต่อของทุกคนในธุรกิจ'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(tr('ผู้ดูแล: ดูสถานะ เปิด/ปิดซิงก์ และจัดการบัญชีของแต่ละคน')),
                  trailing: const Icon(NxI.caretRight, size: 18),
                  onTap: () async {
                    await GoRouter.of(context).push(AppRoutes.calendarSyncAdmin);
                    if (mounted) await _load();
                  },
                ),
              ),
            if (list == null && _error == null)
              const NxSkeletonList(rows: 2)
            else if (list == null)
              Padding(padding: const EdgeInsets.all(24), child: Text(tr(formatApiError(_error!)), textAlign: TextAlign.center))
            else ...[
              for (final c in list) _card(c, theme),
              if (list.isEmpty && !_syncOff)
                Padding(
                  key: const ValueKey('calsync-empty'),
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Column(children: [
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      const CalProviderBadge(provider: 'google', size: 44),
                      Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('⇄', style: theme.textTheme.titleLarge?.copyWith(color: cs.outline))),
                      const CalProviderBadge(provider: 'outlook', size: 44),
                    ]),
                    const SizedBox(height: 14),
                    Text(tr('เชื่อมปฏิทินของคุณ'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(
                      tr('นัดจาก Google / Outlook เข้ามาเป็นกิจกรรมพร้อมผูกลูกค้าให้อัตโนมัติ และกิจกรรมที่สร้างในระบบไปอยู่ในปฏิทินของคุณ'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ]),
                ),
              if (!_syncOff) ...[
                const SizedBox(height: 6),
                FilledButton.icon(
                  key: const ValueKey('calsync-connect'),
                  onPressed: _busy ? null : _pickProvider,
                  icon: const Icon(NxI.plus, size: 18),
                  label: Text(tr('เชื่อมต่อปฏิทิน')),
                ),
              ],
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const ValueKey('calsync-back-bottom'),
                onPressed: _backToCalendar,
                icon: const Icon(NxI.calendarBlank, size: 18),
                label: Text(tr('กลับไปยังปฏิทิน')),
              ),
              const SizedBox(height: 14),
              Text(tr('กฎแปลงประเภทตามคำในชื่อนัด และกฎสถานะ ตั้งได้ในเว็บ ที่ ปฏิทิน › ปฏิทินที่เชื่อมต่อ'), textAlign: TextAlign.center, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }
}

class CalProviderBadge extends StatelessWidget {
  const CalProviderBadge({super.key, required this.provider, this.size = 40});

  final String provider;
  final double size;

  @override
  Widget build(BuildContext context) {
    final outlook = provider == 'outlook';
    final color = outlook ? const Color(0xFF0A64D6) : const Color(0xFF1A73E8);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(size * 0.28)),
      alignment: Alignment.center,
      child: Text(outlook ? 'O' : 'G', style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: size * 0.42)),
    );
  }
}

/// Setup sheet (calendars + types, direction, range, interval, private events, meeting link).
/// [ownerName]: an admin editing someone else's account.
Future<bool?> showCalSetupSheet(BuildContext context, {required CalConnection conn, required ApiClient api, String? ownerName}) => showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (_) => _SetupSheet(conn: conn, api: api, ownerName: ownerName),
    );

/// `'keep'` / `'delete'` (activities synced from it), null = cancelled.
Future<String?> showCalDisconnectDialog(BuildContext context, CalConnection c) => showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ยกเลิกการเชื่อมต่อ')),
        content: Text('${c.email}\n\n${tr('กิจกรรมที่ซิงก์มาจากปฏิทินนี้จะทำอย่างไร?')}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก'))),
          TextButton(key: const ValueKey('calsync-disc-delete'), onPressed: () => Navigator.pop(ctx, 'delete'), child: Text(tr('ลบกิจกรรมด้วย'), style: const TextStyle(color: Color(0xFFDC2626)))),
          FilledButton(key: const ValueKey('calsync-disc-keep'), onPressed: () => Navigator.pop(ctx, 'keep'), child: Text(tr('เก็บกิจกรรมไว้'))),
        ],
      ),
    );

/// Re-sync choice: `'refresh'` (re-apply rules) or `'rebuild'` (re-import), null = cancelled.
Future<String?> showCalResyncDialog(BuildContext context) => showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        Widget option(String key, String title, String hint, IconData icon) => ListTile(
              key: ValueKey('calsync-resync-$key'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon),
              title: Text(tr(title), style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(tr(hint), style: theme.textTheme.bodySmall),
              onTap: () => Navigator.pop(ctx, key),
            );
        return AlertDialog(
          title: Text(tr('ซิงก์ใหม่ทั้งหมด')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            option('refresh', 'ใช้กฎใหม่กับนัดเดิม', 'อัปเดตประเภท สถานะ และการผูกลูกค้าของนัดที่นำเข้าแล้ว — ไม่สร้างซ้ำ', NxI.arrowsClockwise),
            option('rebuild', 'นำเข้าใหม่ตั้งแต่ต้น', 'ลบกิจกรรมที่ซิงก์มาแล้วนำเข้าใหม่ — กิจกรรมที่สร้างในระบบไม่ถูกลบ', NxI.arrowCounterClockwise),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก')))],
        );
      },
    );

/// Who did what to this account (`GET /:id/history`).
Future<void> showCalHistorySheet(BuildContext context, {required ApiClient api, required CalConnection conn}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (_) => _HistorySheet(api: api, conn: conn),
    );

class _HistorySheet extends StatefulWidget {
  const _HistorySheet({required this.api, required this.conn});

  final ApiClient api;
  final CalConnection conn;

  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet> {
  List<CalHistoryItem>? _items;
  Object? _error;

  @override
  void initState() {
    super.initState();
    widget.api.calendarSyncHistory(widget.conn.id).then((list) {
      if (mounted) setState(() => _items = [for (final m in list) CalHistoryItem.fromJson(m)]);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = e);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final items = _items;
    final owner = widget.conn.owner?.display ?? '';
    return SafeArea(
      child: ConstrainedBox(
        key: const ValueKey('calsync-history'),
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(children: [
              CalProviderBadge(provider: widget.conn.provider, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('ประวัติการจัดการ'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(
                    owner.isEmpty || widget.conn.isMine ? widget.conn.email : '${widget.conn.email} · ${tr('ของ $owner')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ]),
              ),
            ]),
          ),
          const Divider(height: 1),
          Flexible(
            child: items == null
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: _error != null ? Text(tr(formatApiError(_error!)), textAlign: TextAlign.center) : const Center(child: CircularProgressIndicator()),
                  )
                : items.isEmpty
                    ? Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(tr('ยังไม่มีประวัติ'), style: theme.textTheme.bodySmall)))
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                        itemCount: items.length,
                        itemBuilder: (_, i) {
                          final it = items[i];
                          final dot = it.byAdmin ? const Color(0xFFF59E0B) : cs.primary;
                          return Padding(
                            key: const ValueKey('calsync-history-row'),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Container(margin: const EdgeInsets.only(top: 5), width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                                    Text(
                                      '${it.actor?.display ?? tr('ระบบ')} ${tr(calHistoryLabel(it.action))}',
                                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                                    ),
                                    if (it.byAdmin)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                        decoration: BoxDecoration(color: const Color(0xFFF59E0B).withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
                                        child: Text(tr('แอดมิน'), style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFFB45309), fontWeight: FontWeight.w700)),
                                      ),
                                  ]),
                                  const SizedBox(height: 2),
                                  Text(_when(it.at), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                                ]),
                              ),
                            ]),
                          );
                        },
                      ),
          ),
        ]),
      ),
    );
  }
}

/// Setup sheet body — the web wizard's main choices.
class _SetupSheet extends StatefulWidget {
  const _SetupSheet({required this.conn, required this.api, this.ownerName});

  final CalConnection conn;
  final ApiClient api;
  final String? ownerName;

  @override
  State<_SetupSheet> createState() => _SetupSheetState();
}

class _SetupSheetState extends State<_SetupSheet> {
  late List<CalSource> _sources;
  late String _direction;
  late String _type;
  late int _past;
  late int _future;
  late String _private;
  late bool _autoMeeting;
  late Object _interval;
  bool _saving = false;
  String? _error;

  static const _pastOptions = [0, 7, 30, 90, 365];
  static const _futureOptions = [30, 90, 180, 365, 730];
  static const _futureLabels = {30: '1 เดือน', 90: '3 เดือน', 180: '6 เดือน', 365: '1 ปี', 730: '2 ปี'};

  /// "ถึงวันที่" (YYYY-MM-DD, Bangkok) — null = ใช้จำนวนวัน
  String? _until;

  Future<void> _pickUntil() async {
    final now = DateTime.now();
    final first = DateTime(now.year, now.month, now.day).add(const Duration(days: 7));
    final last = DateTime(now.year, now.month, now.day).add(const Duration(days: 730));
    final cur = calRangeEnd(futureDays: _future, futureUntil: _until);
    var initial = DateTime(cur.year, cur.month, cur.day);
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final d = await showDatePicker(context: context, initialDate: initial, firstDate: first, lastDate: last, helpText: tr('ดึงล่วงหน้าถึงวันที่'));
    if (d != null && mounted) setState(() => _until = calYmd(d));
  }

  @override
  void initState() {
    super.initState();
    final c = widget.conn;
    final first = c.needsSetup;
    // First setup with nothing chosen yet: turn the primary calendar on.
    _sources = [
      for (final s in c.sources) (first && !c.sources.any((x) => x.enabled) && s.isPrimary) ? s.copyWith(enabled: true) : s,
    ];
    final st = c.settings;
    _direction = calDirections.any((d) => d.$1 == st['direction']) ? st['direction'] as String : 'both';
    _type = '${st['default_activity_type'] ?? 'Meeting'}';
    if (!calActivityTypes.any((t) => t.$1 == _type)) _type = 'Meeting';
    int pick(dynamic v, List<int> opts, int fb) {
      final n = int.tryParse('$v') ?? fb;
      return opts.contains(n) ? n : opts.reduce((a, b) => (a - n).abs() <= (b - n).abs() ? a : b);
    }

    _past = pick(st['past_days'], _pastOptions, 30);
    _future = pick(st['future_days'], _futureOptions, 180);
    final u = '${st['future_until'] ?? ''}';
    _until = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(u) ? u : null;
    _private = calPrivateModes.any((m) => m.$1 == st['private_mode']) ? '${st['private_mode']}' : 'busy';
    _autoMeeting = st['auto_meeting'] == calMeetingFor(c.provider).$1;
    final iv = st['sync_interval'];
    _interval = calIntervals.firstWhere((o) => '${o.$1}' == '$iv', orElse: () => calIntervals[2]).$1;
  }

  Future<void> _save() async {
    if (!_sources.any((s) => s.enabled)) {
      setState(() => _error = 'เลือกอย่างน้อย 1 ปฏิทิน');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final body = calSetupBody(
        widget.conn,
        sources: _sources,
        direction: _direction,
        defaultType: _type,
        pastDays: _past,
        futureDays: _future,
        futureUntil: _until,
        privateMode: _private,
        autoMeeting: _autoMeeting ? calMeetingFor(widget.conn.provider).$1 : 'none',
        syncInterval: _interval,
      );
      await widget.api.calendarSyncSetup(widget.conn.id, settings: Map<String, dynamic>.from(body['settings'] as Map), sources: List<Map<String, dynamic>>.from(body['sources'] as List));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    Widget section(String t) => Padding(padding: const EdgeInsets.fromLTRB(0, 16, 0, 6), child: Text(tr(t), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)));
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.88),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Row(children: [
              CalProviderBadge(provider: widget.conn.provider, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${tr('ตั้งค่า')} ${widget.conn.providerName}', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(
                    (widget.ownerName ?? '').isEmpty ? widget.conn.email : '${widget.conn.email} · ${tr('ของ ${widget.ownerName}')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ]),
              ),
            ]),
          ),
          Flexible(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), children: [
              section('เลือกปฏิทินที่จะซิงก์'),
              if (_sources.isEmpty) Text(tr('ไม่พบปฏิทินในบัญชีนี้'), style: theme.textTheme.bodySmall),
              for (var i = 0; i < _sources.length; i++) ...[
                SwitchListTile(
                  key: ValueKey('calsync-src-${_sources[i].id}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _sources[i].enabled,
                  title: Text(_sources[i].name),
                  subtitle: _sources[i].isPrimary ? Text(tr('ปฏิทินหลัก')) : null,
                  onChanged: (v) => setState(() => _sources[i] = _sources[i].copyWith(enabled: v)),
                ),
                if (_sources[i].enabled)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(children: [
                      Expanded(child: Text(tr('นัดจากปฏิทินนี้เป็นประเภท'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
                      DropdownButton<String>(
                        key: ValueKey('calsync-src-type-${_sources[i].id}'),
                        value: _sources[i].activityType ?? '',
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        icon: const Padding(padding: EdgeInsets.only(left: 4), child: Icon(NxI.caretDown, size: 14)),
                        borderRadius: BorderRadius.circular(12),
                        style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: cs.onSurface),
                        items: [
                          DropdownMenuItem(value: '', child: Text(tr('ตามค่าเริ่มต้น'))),
                          for (final t in calActivityTypes) DropdownMenuItem(value: t.$1, child: Text(tr(t.$2))),
                        ],
                        onChanged: (v) => setState(() => _sources[i] = _sources[i].copyWith(activityType: v ?? '')),
                      ),
                    ]),
                  ),
              ],
              section('ทิศทางการซิงก์'),
              RadioGroup<String>(
                groupValue: _direction,
                onChanged: (v) => setState(() => _direction = v ?? _direction),
                child: Column(children: [
                  for (final d in calDirections)
                    RadioListTile<String>(
                      key: ValueKey('calsync-dir-${d.$1}'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: d.$1,
                      title: Text(tr(d.$2)),
                      subtitle: Text(tr(d.$3)),
                    ),
                ]),
              ),
              section('ประเภทกิจกรรมเริ่มต้น'),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in calActivityTypes)
                  ChoiceChip(key: ValueKey('calsync-type-${t.$1}'), label: Text(tr(t.$2)), selected: _type == t.$1, onSelected: (_) => setState(() => _type = t.$1)),
              ]),
              section('ช่วงเวลาที่ดึงนัด'),
              Text(tr('ย้อนหลัง'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final d in _pastOptions) ChoiceChip(label: Text(d == 0 ? tr('ไม่ย้อนหลัง') : '$d ${tr('วัน')}'), selected: _past == d, onSelected: (_) => setState(() => _past = d)),
              ]),
              const SizedBox(height: 8),
              Text(tr('ล่วงหน้า'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final d in _futureOptions)
                  ChoiceChip(
                    key: ValueKey('calsync-future-$d'),
                    label: Text(tr(_futureLabels[d]!) + (d == 180 ? ' · ${tr('แนะนำ')}' : '')),
                    selected: _until == null && _future == d,
                    onSelected: (_) => setState(() {
                      _future = d;
                      _until = null;
                    }),
                  ),
                ChoiceChip(
                  key: const ValueKey('calsync-future-date'),
                  avatar: const Icon(NxI.calendarBlank, size: 16),
                  label: Text(_until == null ? tr('ถึงวันที่…') : calThaiDate(DateTime.parse('${_until!}T00:00:00Z'))),
                  selected: _until != null,
                  onSelected: (_) => _pickUntil(),
                ),
              ]),
              const SizedBox(height: 8),
              Text(
                '${tr('ดึงนัดล่วงหน้าถึง')} ${calThaiDate(calRangeEnd(futureDays: _future, futureUntil: _until))} — ${tr('นัดประจำที่ไม่มีวันสิ้นสุดจะดึงเฉพาะครั้งที่อยู่ในช่วงนี้ ครั้งถัดไปเข้ามาเองเมื่อถึงช่วง')}',
                key: const ValueKey('calsync-range-end'),
                style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              section('ความถี่ในการซิงก์'),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final o in calIntervals)
                  ChoiceChip(key: ValueKey('calsync-interval-${o.$1}'), label: Text(tr(o.$2)), selected: '$_interval' == '${o.$1}', onSelected: (_) => setState(() => _interval = o.$1)),
              ]),
              section('นัดส่วนตัว'),
              RadioGroup<String>(
                groupValue: _private,
                onChanged: (v) => setState(() => _private = v ?? _private),
                child: Column(children: [
                  for (final m in calPrivateModes)
                    RadioListTile<String>(
                      key: ValueKey('calsync-private-${m.$1}'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: m.$1,
                      title: Text(tr(m.$2)),
                      subtitle: Text(tr(m.$3)),
                    ),
                ]),
              ),
              const SizedBox(height: 4),
              SwitchListTile(
                key: const ValueKey('calsync-auto-meeting'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _autoMeeting,
                title: Text(tr('สร้างลิงก์ ${calMeetingFor(widget.conn.provider).$2} ให้กิจกรรมใหม่อัตโนมัติ')),
                subtitle: Text(tr('เฉพาะกิจกรรมที่ยังไม่มีลิงก์ประชุม')),
                onChanged: (v) => setState(() => _autoMeeting = v),
              ),
              const SizedBox(height: 12),
              Text(tr('กฎแปลงประเภทตามคำในชื่อนัด และกฎสถานะ ตั้งได้ในเว็บ'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(tr(_error!), style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFDC2626))),
              ],
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Row(children: [
              TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: Text(tr('ยกเลิก'))),
              const Spacer(),
              FilledButton(
                key: const ValueKey('calsync-save'),
                onPressed: _saving ? null : _save,
                child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr(widget.conn.needsSetup ? 'เริ่มซิงก์' : 'บันทึก')),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
