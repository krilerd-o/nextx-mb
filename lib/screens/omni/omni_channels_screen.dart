import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/business_switch_reload.dart';
import '../../core/i18n.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/nx_page_route.dart';
import '../../core/omni/omni.dart';
import '../../core/chat_format.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_skeleton.dart';
import '../ai/web_session_screen.dart';
import 'omni_desk_settings_screen.dart';
import 'omni_quick_replies_screen.dart';
import 'omni_reports_screen.dart';
import 'omni_widgets.dart';

/// Connected channels (LINE OA / Facebook Page / Telegram bot): status, last sync, unread, and simple
/// actions — sync now, test the connection, health check, bot profile. Connecting a channel and its
/// tokens stay on the web (opened signed in).
class OmniChannelsScreen extends StatefulWidget {
  const OmniChannelsScreen({super.key});

  @override
  State<OmniChannelsScreen> createState() => _OmniChannelsScreenState();
}

class _OmniChannelsScreenState extends State<OmniChannelsScreen> with ReloadOnBusinessSwitch {
  List<OmniChannel>? _channels;
  Object? _error;
  final Map<String, String> _busy = {}; // channel → action running
  final Map<String, ({bool ok, String text})> _result = {};

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    watchBusiness();
    _load();
  }

  @override
  void onBusinessSwitched() {
    setState(() => _channels = null);
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await _api.getOmniChannels();
      if (mounted) {
        setState(() {
          _channels = [for (final c in list) OmniChannel(c)];
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(OmniChannel ch, String action) async {
    if (_busy.containsKey(ch.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _busy[ch.id] = action);
    try {
      final r = switch (action) {
        'sync' => await _api.omniSyncNow(ch.id),
        'test' => await _api.omniTestConnection(ch.id),
        _ => await _api.omniHealthCheck(ch.id),
      };
      final ok = r['ok'] != false;
      final msg = (r['message'] ?? r['error'] ?? '').toString();
      final label = switch (action) {
        'sync' => ok ? 'ซิงค์เสร็จแล้ว' : 'ซิงค์บางส่วนไม่สำเร็จ',
        'test' => ok ? 'เชื่อมต่อสำเร็จ' : 'เชื่อมต่อไม่สำเร็จ',
        _ => ok ? 'ช่องทางพร้อมใช้งาน' : 'พบปัญหาช่องทาง',
      };
      if (!mounted) return;
      HapticFeedback.lightImpact();
      setState(() => _result[ch.id] = (ok: ok, text: msg.isEmpty ? tr(label) : '${tr(label)} — $msg'));
      if (action == 'sync') await _load();
    } catch (e) {
      if (mounted) setState(() => _result[ch.id] = (ok: false, text: formatApiError(e)));
    } finally {
      if (mounted) setState(() => _busy.remove(ch.id));
    }
  }

  /// Older messages / media of the last N days (the web's "ซิงค์ย้อนหลัง").
  Future<void> _syncHistory(OmniChannel ch) async {
    final days = await showModalBottomSheet<int>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 4), child: Text(tr('ซิงค์ย้อนหลัง'), style: Theme.of(ctx).textTheme.titleMedium)),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(tr('ดึงรูป/ไฟล์และข้อมูลที่ยังไม่ได้เก็บจากแพลตฟอร์ม อาจใช้เวลาหลายนาที'), style: Theme.of(ctx).textTheme.bodySmall),
          ),
          for (final d in const [7, 14, 30])
            ListTile(key: ValueKey('omni-ch-history-$d'), leading: const Icon(NxI.clock), title: Text('$d ${tr('วันล่าสุด')}'), onTap: () => Navigator.pop(ctx, d)),
        ]),
      ),
    );
    if (days == null || !mounted) return;
    setState(() => _busy[ch.id] = 'history');
    try {
      final r = await _api.omniSyncHistory(ch.id, sinceDays: days);
      final ok = r['ok'] != false;
      if (mounted) setState(() => _result[ch.id] = (ok: ok, text: tr(ok ? 'ซิงค์ย้อนหลังเสร็จแล้ว' : 'ซิงค์ย้อนหลังไม่สำเร็จ')));
    } catch (e) {
      if (mounted) setState(() => _result[ch.id] = (ok: false, text: formatApiError(e)));
    } finally {
      if (mounted) setState(() => _busy.remove(ch.id));
    }
  }

  Future<void> _logs(OmniChannel ch) async {
    final future = _api.getOmniSyncLogs(ch.id, limit: 20);
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.6,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: future,
          builder: (ctx, snap) {
            if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            final rows = snap.data ?? const [];
            if (rows.isEmpty) return Center(child: Text(tr(snap.hasError ? 'โหลดประวัติไม่สำเร็จ' : 'ยังไม่มีประวัติการซิงค์')));
            return ListView(children: [
              Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(tr('ประวัติการซิงค์'), style: Theme.of(ctx).textTheme.titleMedium)),
              for (final r in rows)
                ListTile(
                  dense: true,
                  leading: Icon(r['ok'] == false || r['ok'] == 0 ? NxI.warningCircle : NxI.checkCircle,
                      color: r['ok'] == false || r['ok'] == 0 ? Theme.of(ctx).colorScheme.error : const Color(0xFF16A34A)),
                  title: Text(tr(switch ('${r['sync_type']}') { 'history' => 'ซิงค์ย้อนหลัง', 'health' => 'ตรวจสุขภาพ', 'test' => 'ทดสอบการเชื่อมต่อ', _ => 'ซิงค์' })),
                  subtitle: Text([
                    if (r['created_at'] != null) chatRoomTime('${r['created_at']}'),
                    if ('${r['error'] ?? ''}'.isNotEmpty) '${r['error']}' else if (r['summary'] is String && '${r['summary']}'.isNotEmpty) '${r['summary']}',
                  ].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
            ]);
          },
        ),
      ),
    );
  }

  Future<void> _botProfile(OmniChannel ch) async {
    final future = _api.getOmniBotProfile(ch.id, refresh: true);
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: FutureBuilder<Map<String, dynamic>>(
            future: future,
            builder: (ctx, snap) {
              if (snap.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
              if (snap.hasError) return Text(formatApiError(snap.error!));
              final p = snap.data ?? const {};
              final pic = p['picture_url']?.toString();
              return Column(mainAxisSize: MainAxisSize.min, children: [
                CircleAvatar(
                  radius: 36,
                  backgroundColor: ch.platform.color.withValues(alpha: 0.15),
                  backgroundImage: pic != null && pic.startsWith('http') ? NetworkImage(pic) : null,
                  child: pic != null && pic.startsWith('http') ? null : OmniPlatformBadge(platform: ch.platform, size: 34),
                ),
                const SizedBox(height: 10),
                Text('${p['display_name'] ?? ch.name}', style: Theme.of(ctx).textTheme.titleMedium),
                if (p['basic_id'] != null) ...[
                  const SizedBox(height: 4),
                  SelectableText('${p['basic_id']}', style: Theme.of(ctx).textTheme.bodyMedium),
                ],
              ]);
            },
          ),
        ),
      ),
    );
  }

  void _openWeb() => nxPush<void>(context, const WebSessionScreen(path: '/social-platform', title: 'Omni Chat', subtitle: 'เชื่อมช่องทาง / แก้ Token บนเว็บ'));

  Widget _card(OmniChannel ch) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final busy = _busy[ch.id];
    final result = _result[ch.id];
    final status = result != null ? (result.ok ? 'ok' : 'bad') : (ch.active ? 'ok' : 'warn');
    final dot = switch (status) { 'ok' => const Color(0xFF16A34A), 'warn' => const Color(0xFFF59E0B), _ => cs.error };
    final sync = ch.lastSyncAt;
    return Card(
      key: ValueKey('omni-channel-card-${ch.id}'),
      elevation: 0,
      color: cs.surfaceContainerLow,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: ch.platform.color.withValues(alpha: 0.35))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            OmniPlatformBadge(platform: ch.platform, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(ch.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Row(children: [
                  Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '${ch.platform.label} · ${tr(ch.active ? 'เชื่อมต่ออยู่' : ch.status)}${sync == null ? '' : ' · ${tr('ซิงค์')} ${chatRoomTime(sync.toIso8601String())}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ]),
              ]),
            ),
            if (ch.unreadConversations > 0)
              InkWell(
                onTap: () => context.push(Uri(path: AppRoutes.omniChat, queryParameters: {'ch': ch.id}).toString()),
                child: OmniCountPill(count: ch.unreadConversations, color: ch.platform.color),
              ),
          ]),
          if (busy != null) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(minHeight: 3)),
          if (result != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                Icon(result.ok ? NxI.checkCircle : NxI.warningCircle, size: 16, color: result.ok ? const Color(0xFF16A34A) : cs.error),
                const SizedBox(width: 6),
                Expanded(child: Text(result.text, style: theme.textTheme.bodySmall)),
              ]),
            ),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 4, children: [
            ActionChip(key: ValueKey('omni-ch-sync-${ch.id}'), avatar: const Icon(NxI.arrowsClockwise, size: 16), label: Text(tr('ซิงค์ตอนนี้')), onPressed: busy == null ? () => _run(ch, 'sync') : null),
            ActionChip(key: ValueKey('omni-ch-test-${ch.id}'), avatar: const Icon(NxI.plug, size: 16), label: Text(tr('ทดสอบการเชื่อมต่อ')), onPressed: busy == null ? () => _run(ch, 'test') : null),
            ActionChip(key: ValueKey('omni-ch-health-${ch.id}'), avatar: const Icon(NxI.heartbeat, size: 16), label: Text(tr('ตรวจสุขภาพ')), onPressed: busy == null ? () => _run(ch, 'health') : null),
            ActionChip(key: ValueKey('omni-ch-history-${ch.id}'), avatar: const Icon(NxI.clock, size: 16), label: Text(tr('ซิงค์ย้อนหลัง')), onPressed: busy == null ? () => _syncHistory(ch) : null),
            ActionChip(key: ValueKey('omni-ch-logs-${ch.id}'), avatar: const Icon(NxI.listFilter, size: 16), label: Text(tr('ประวัติการซิงค์')), onPressed: () => _logs(ch)),
            if (ch.platformId == 'line' || ch.platformId == 'telegram')
              ActionChip(key: ValueKey('omni-ch-bot-${ch.id}'), avatar: const Icon(NxI.robot, size: 16), label: Text(tr('โปรไฟล์บอท')), onPressed: () => _botProfile(ch)),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final list = _channels;
    return NxScrollScaffold(
      header: NxAppHeader(
        title: 'ช่องทาง Omni Chat',
        actions: [IconButton(key: const ValueKey('omni-ch-web'), tooltip: tr('เชื่อมช่องทางใหม่บนเว็บ'), icon: const Icon(NxI.plus), onPressed: _openWeb)],
      ),
      body: list == null && _error == null
          ? const NxSkeleton(child: NxSkeletonRows(count: 4))
          : list == null
              ? Center(child: Text(formatApiError(_error!)))
              : NxRefresh(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: 32),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                        child: Material(
                          color: cs.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(20),
                          child: ListTile(
                            key: const ValueKey('omni-ch-desk'),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            leading: CircleAvatar(backgroundColor: cs.primary.withValues(alpha: 0.12), child: Icon(NxI.headset, color: cs.primary)),
                            title: Text(tr('ตั้งค่า Help desk'), style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(tr('ป้ายกำกับ · มอบหมายอัตโนมัติ · เวลาตอบครั้งแรก')),
                            trailing: const Icon(NxI.caretRight),
                            onTap: () => nxPush<void>(context, const OmniDeskSettingsScreen()),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                        child: Row(children: [
                          Expanded(
                            child: Card(
                              elevation: 0,
                              color: cs.surfaceContainerLow,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                              child: ListTile(
                                key: const ValueKey('omni-ch-quick'),
                                leading: Icon(NxI.lightning, color: cs.primary),
                                title: Text(tr('คำตอบด่วน'), style: const TextStyle(fontWeight: FontWeight.w700)),
                                onTap: () => nxPush<void>(context, const OmniQuickRepliesScreen()),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Card(
                              elevation: 0,
                              color: cs.surfaceContainerLow,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                              child: ListTile(
                                key: const ValueKey('omni-ch-reports'),
                                leading: Icon(NxI.chartBar, color: cs.primary),
                                title: Text(tr('รายงาน'), style: const TextStyle(fontWeight: FontWeight.w700)),
                                onTap: () => nxPush<void>(context, const OmniReportsScreen()),
                              ),
                            ),
                          ),
                        ]),
                      ),
                      for (final ch in list) _card(ch),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                        child: Material(
                          color: cs.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(20),
                          child: InkWell(
                            key: const ValueKey('omni-ch-connect'),
                            borderRadius: BorderRadius.circular(20),
                            onTap: _openWeb,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Row(children: [
                                Icon(NxI.plus, color: cs.primary),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(tr('เชื่อมช่องทางใหม่ / แก้ Token'), style: const TextStyle(fontWeight: FontWeight.w700)),
                                    Text(tr('ทำบนเว็บ (เปิดในแอป เข้าสู่ระบบให้แล้ว)'), style: Theme.of(context).textTheme.bodySmall),
                                  ]),
                                ),
                                const Icon(NxI.arrowSquareOut),
                              ]),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }
}
