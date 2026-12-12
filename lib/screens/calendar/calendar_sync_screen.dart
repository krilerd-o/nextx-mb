import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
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
  const CalendarSyncScreen({super.key, this.setupId, this.oauthError});

  final String? setupId;
  final String? oauthError;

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

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _syncOff => _config?['enabled'] == false;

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
    } catch (e) {
      if (mounted) setState(() => _error = e);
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

  Future<void> _connect(String provider, {CalConnection? reconnect}) async {
    setState(() => _busy = true);
    try {
      final r = await _api.calendarSyncAuthStart(provider, reconnectId: reconnect?.id, loginHint: reconnect?.email);
      final url = '${r['authUrl'] ?? ''}';
      if (url.isEmpty || !mounted) return;
      _waitingBrowser = true;
      setState(() => _notice = ('ล็อกอินและอนุญาตการเข้าถึงปฏิทินในเบราว์เซอร์ แล้วระบบจะพากลับมาที่แอป', true));
      await nxLaunch(context, Uri.parse(url));
    } catch (e) {
      if (mounted) setState(() => _notice = (formatApiError(e), false));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
            child: Text(tr('เลือกผู้ให้บริการ — จะเปิดเบราว์เซอร์ให้ล็อกอิน'), style: Theme.of(ctx).textTheme.bodyMedium),
          ),
          for (final p in const [('google', 'Google Calendar', 'Gmail / Google Workspace'), ('outlook', 'Outlook Calendar', 'Microsoft 365 / Outlook.com')])
            ListTile(
              key: ValueKey('calsync-pick-${p.$1}'),
              enabled: configured(p.$1),
              leading: _ProviderBadge(provider: p.$1),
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
      if (mounted) setState(() => _notice = (formatApiError(e), false));
      return;
    }
    if (!mounted) return;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (_) => _SetupSheet(conn: conn, api: _api),
    );
    if (saved == true && mounted) {
      setState(() {
        _notice = ('บันทึกแล้ว — กำลังซิงก์นัดหมาย นัดจะขึ้นในปฏิทินเมื่อซิงก์เสร็จ', true);
        _noticeToCalendar = true;
      });
      await _load();
    }
  }

  Future<void> _disconnect(CalConnection c) async {
    final choice = await showDialog<String>(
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
          ListTile(title: Text(c.email, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(c.providerName), leading: _ProviderBadge(provider: c.provider)),
          const Divider(height: 1),
          if (!off) ...[
            ListTile(key: const ValueKey('calsync-act-setup'), leading: const Icon(NxI.gear), title: Text(tr('ตั้งค่าการซิงก์')), onTap: () => Navigator.pop(ctx, 'setup')),
            if (c.status == 'active') ListTile(key: const ValueKey('calsync-act-sync'), leading: const Icon(NxI.arrowsClockwise), title: Text(tr('ซิงก์เดี๋ยวนี้')), onTap: () => Navigator.pop(ctx, 'sync')),
            if (c.status == 'paused')
              ListTile(key: const ValueKey('calsync-act-resume'), leading: const Icon(NxI.play), title: Text(tr('ซิงก์ต่อ')), onTap: () => Navigator.pop(ctx, 'resume'))
            else if (!c.needsSetup)
              ListTile(key: const ValueKey('calsync-act-pause'), leading: const Icon(NxI.pause), title: Text(tr('หยุดชั่วคราว')), onTap: () => Navigator.pop(ctx, 'pause')),
            ListTile(leading: const Icon(NxI.link), title: Text(tr('เชื่อมต่อใหม่')), onTap: () => Navigator.pop(ctx, 'reconnect')),
          ],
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
    return Card(
      key: ValueKey('calsync-account-${c.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6))),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _actions(c),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _ProviderBadge(provider: c.provider),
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
                if (c.lastError != null && !c.needsSetup) ...[
                  const SizedBox(height: 8),
                  Text(c.lastError!, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFDC2626))),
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
                      const _ProviderBadge(provider: 'google', size: 44),
                      Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('⇄', style: theme.textTheme.titleLarge?.copyWith(color: cs.outline))),
                      const _ProviderBadge(provider: 'outlook', size: 44),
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
              Text(tr('ตั้งค่าละเอียด (กฎแปลงประเภท สถานะ ลิงก์ประชุม) ทำได้ในเว็บ ที่ ปฏิทิน › ปฏิทินที่เชื่อมต่อ'), textAlign: TextAlign.center, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProviderBadge extends StatelessWidget {
  const _ProviderBadge({required this.provider, this.size = 40});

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

/// Short version of the web setup wizard: calendars, direction, default type, range.
class _SetupSheet extends StatefulWidget {
  const _SetupSheet({required this.conn, required this.api});

  final CalConnection conn;
  final ApiClient api;

  @override
  State<_SetupSheet> createState() => _SetupSheetState();
}

class _SetupSheetState extends State<_SetupSheet> {
  late List<CalSource> _sources;
  late String _direction;
  late String _type;
  late int _past;
  late int _future;
  bool _saving = false;
  String? _error;

  static const _pastOptions = [0, 7, 30, 90, 365];
  static const _futureOptions = [30, 90, 180, 365];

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
      final body = calSetupBody(widget.conn, sources: _sources, direction: _direction, defaultType: _type, pastDays: _past, futureDays: _future);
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
              _ProviderBadge(provider: widget.conn.provider, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${tr('ตั้งค่า')} ${widget.conn.providerName}', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(widget.conn.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
            ]),
          ),
          Flexible(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), children: [
              section('เลือกปฏิทินที่จะซิงก์'),
              if (_sources.isEmpty) Text(tr('ไม่พบปฏิทินในบัญชีนี้'), style: theme.textTheme.bodySmall),
              for (var i = 0; i < _sources.length; i++)
                SwitchListTile(
                  key: ValueKey('calsync-src-${_sources[i].id}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _sources[i].enabled,
                  title: Text(_sources[i].name),
                  subtitle: _sources[i].isPrimary ? Text(tr('ปฏิทินหลัก')) : null,
                  onChanged: (v) => setState(() => _sources[i] = _sources[i].copyWith(enabled: v)),
                ),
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
                for (final d in _futureOptions) ChoiceChip(label: Text('$d ${tr('วัน')}'), selected: _future == d, onSelected: (_) => setState(() => _future = d)),
              ]),
              const SizedBox(height: 12),
              Text(tr('ตั้งค่าละเอียด (กฎแปลงประเภท สถานะ ลิงก์ประชุม) ทำได้ในเว็บ'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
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
