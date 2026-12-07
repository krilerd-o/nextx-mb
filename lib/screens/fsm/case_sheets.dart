import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import 'case_manday.dart';

/// "ติดตามเคส": who follows this case, and follow / stop following.
/// The caller reloads its own follow state afterwards (back closes it too).
Future<bool?> showCaseFollowSheet(BuildContext context, {required String caseId, bool? following}) {
  return showAppBottomSheet<bool>(
    context: context,
    title: tr('ติดตามเคส'),
    child: _CaseFollowSheet(caseId: caseId, following: following),
  );
}

class _CaseFollowSheet extends StatefulWidget {
  const _CaseFollowSheet({required this.caseId, this.following});
  final String caseId;
  final bool? following;

  @override
  State<_CaseFollowSheet> createState() => _CaseFollowSheetState();
}

class _CaseFollowSheetState extends State<_CaseFollowSheet> {
  List<Map<String, dynamic>> _list = const [];
  late bool? _following = widget.following;
  bool _loading = true;
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final w = await context.read<AppConfig>().apiClient.getCaseWatchers(widget.caseId);
      if (!mounted) return;
      setState(() {
        _list = [for (final r in (w['list'] as List? ?? const [])) if (r is Map) Map<String, dynamic>.from(r)];
        _following = w['following'] == true;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e;
        });
      }
    }
  }

  Future<void> _toggle() async {
    final next = !(_following ?? false);
    HapticFeedback.mediumImpact();
    setState(() => _busy = true);
    try {
      await context.read<AppConfig>().apiClient.setCaseFollow(widget.caseId, next);
      if (!mounted) return;
      _following = next;
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final me = '${context.read<AppConfig>().session.userId ?? ''}';
    final on = _following ?? false;
    return Column(key: const ValueKey('case-follow-sheet'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: (on ? const Color(0xFF10B981) : cs.primary).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16)),
          child: Row(children: [
            Icon(on ? NxI.bellRinging : NxI.bell, color: on ? const Color(0xFF10B981) : cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                tr(on ? 'คุณติดตามเคสนี้อยู่ จะได้รับแจ้งเตือนเมื่อสถานะ ความคิดเห็น หรืองานเปลี่ยน' : 'ติดตามเพื่อรับแจ้งเตือนเมื่อสถานะ ความคิดเห็น หรืองานของเคสนี้เปลี่ยน'),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        Text('${tr('ผู้ติดตาม')} (${_list.length})', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        if (_loading)
          const NxSkeletonRows(count: 2)
        else if (_error != null)
          Row(children: [
            Expanded(child: Text(tr(formatApiError(_error!)), style: theme.textTheme.bodySmall?.copyWith(color: cs.error))),
            TextButton(key: const ValueKey('case-follow-retry'), onPressed: () {
                setState(() => _loading = true);
                _load();
              }, child: Text(tr('ลองใหม่'))),
          ])
        else if (_list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(tr('ยังไม่มีใครติดตามเคสนี้'), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          )
        else
          for (final w in _list)
            ListTile(
              key: ValueKey('case-follow-user-${w['user_id']}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: NxAvatar(label: '${w['user_name'] ?? ''}', size: 34),
              title: Text('${w['user_name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              trailing: '${w['user_id']}' == me
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
                      child: Text(tr('คุณ'), style: theme.textTheme.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w800)),
                    )
                  : null,
            ),
        const SizedBox(height: 16),
        on
            ? OutlinedButton.icon(
                key: const ValueKey('case-follow-toggle'),
                onPressed: _busy || _loading ? null : _toggle,
                icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.bellSlash, size: 18),
                label: Text(tr('เลิกติดตาม')),
              )
            : FilledButton.icon(
                key: const ValueKey('case-follow-toggle'),
                onPressed: _busy || _loading ? null : _toggle,
                icon: _busy ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary)) : const Icon(NxI.bellRinging, size: 18),
                label: Text(tr('ติดตามเคสนี้')),
              ),
        const SizedBox(height: 4),
        TextButton(key: const ValueKey('case-follow-close'), onPressed: () => Navigator.of(context).pop(_following), child: Text(tr('ปิด'))),
      ]);
  }
}

/// "แมนเดย์": the case's contract & manday card in a sheet (request hours,
/// approve…), with its own empty state when no contract is linked.
Future<void> showCaseMandaySheet(BuildContext context, {required String caseId, required Map<String, dynamic> row, required bool canEdit}) {
  return showAppBottomSheet<void>(
    context: context,
    title: tr('สัญญาและแมนเดย์'),
    child: KeyedSubtree(
      key: const ValueKey('case-manday-sheet'),
      child: CaseMandayPanel(id: caseId, row: row, canEdit: canEdit, bare: true),
    ),
  );
}
