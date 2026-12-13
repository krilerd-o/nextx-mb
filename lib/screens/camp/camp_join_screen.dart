import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/navigation/app_routes.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import 'camp_room_icons.dart';

/// Camp invite link (`/camp?join=<token>` from the web): room preview, then join.
/// Same business only — the server says why a link cannot be used.
class CampJoinScreen extends StatefulWidget {
  const CampJoinScreen({super.key, required this.token});
  final String token;

  @override
  State<CampJoinScreen> createState() => _CampJoinScreenState();
}

const Map<String, String> _reasons = {
  'revoked': 'ลิงก์นี้ถูกยกเลิกแล้ว',
  'expired': 'ลิงก์นี้หมดอายุแล้ว',
  'exhausted': 'ลิงก์นี้ถูกใช้ครบจำนวนแล้ว',
  'other_business': 'ลิงก์นี้ใช้ได้เฉพาะคนในธุรกิจเดียวกัน',
};

class _CampJoinScreenState extends State<CampJoinScreen> {
  ApiClient get _api => context.read<AppConfig>().apiClient;
  Map<String, dynamic>? _info;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await _api.campInvitePreview(widget.token);
      if (mounted) setState(() => _info = d);
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    }
  }

  void _open(Object? roomId) {
    if (roomId == null) return;
    context.go(AppRoutes.campRoom('$roomId'));
  }

  Future<void> _join() async {
    setState(() => _busy = true);
    try {
      final r = await _api.campJoinByLink(widget.token);
      if (!mounted) return;
      _open(r['room_id'] ?? (_info?['room'] as Map?)?['id']);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final room = _info?['room'] is Map ? Map<String, dynamic>.from(_info!['room'] as Map) : null;
    final active = _info?['active'] == true;
    final already = _info?['already_member'] == true;
    final reason = _reasons['${_info?['reason'] ?? ''}'];
    Widget body;
    if (_error != null) {
      body = Text(tr('ลิงก์เชิญไม่ถูกต้องหรือถูกยกเลิกแล้ว'), key: const ValueKey('camp-join-invalid'), textAlign: TextAlign.center);
    } else if (_info == null) {
      body = const CircularProgressIndicator();
    } else if (room == null) {
      body = Text(tr('ลิงก์เชิญไม่ถูกต้องหรือถูกยกเลิกแล้ว'), textAlign: TextAlign.center);
    } else {
      final icon = campRoomCustomIcon(room, size: 36, resolveUrl: _api.absoluteUrl, color: cs.primary) ??
          Icon(room['visibility'] == 'public' ? NxI.hash : NxI.lock, size: 32, color: cs.primary);
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: cs.primaryContainer.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(18)),
            child: icon,
          ),
          const SizedBox(height: 14),
          Text('${room['use_hash_prefix'] == 0 ? '' : '#'}${room['name'] ?? ''}', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800), textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(
            [room['visibility'] == 'public' ? tr('สาธารณะ') : tr('ส่วนตัว'), tr('สมาชิก ${room['member_count'] ?? 0} คน')].join(' · '),
            style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          if ('${room['description'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('${room['description']}', textAlign: TextAlign.center),
          ],
          if (reason != null) ...[
            const SizedBox(height: 12),
            Text(tr(reason), key: const ValueKey('camp-join-reason'), style: TextStyle(color: cs.error, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: already
                ? FilledButton(key: const ValueKey('camp-join-open'), onPressed: () => _open(room['id']), child: Text(tr('เปิดห้อง')))
                : FilledButton(
                    key: const ValueKey('camp-join-submit'),
                    onPressed: active && !_busy ? _join : null,
                    child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('เข้าร่วมห้อง')),
                  ),
          ),
          if (already) ...[
            const SizedBox(height: 8),
            Text(tr('คุณอยู่ในห้องนี้แล้ว'), style: theme.textTheme.bodySmall),
          ],
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(tr('ลิงก์เชิญเข้าห้อง'))),
      body: Center(child: Padding(padding: const EdgeInsets.all(24), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: body))),
    );
  }
}
