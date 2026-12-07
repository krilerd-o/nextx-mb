import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_launch.dart';
import '../../widgets/nx_icons.dart';
import 'case_sla.dart';

/// Under the case title (web `CaseDetailShellPane` header): call / e-mail the
/// customer, SLA, where it came from (Mailbox), the parent case and the child
/// cases. Only what the case has is shown.
class CaseHeaderBar extends StatefulWidget {
  const CaseHeaderBar({super.key, required this.caseId, required this.row, required this.onOpenCase, this.now});
  final String caseId;
  final Map<String, dynamic> row;
  final void Function(String id) onOpenCase;
  final DateTime? now;

  @override
  State<CaseHeaderBar> createState() => _CaseHeaderBarState();
}

class _CaseHeaderBarState extends State<CaseHeaderBar> {
  List<Map<String, dynamic>> _children = const [];

  @override
  void initState() {
    super.initState();
    _loadChildren();
  }

  @override
  void didUpdateWidget(CaseHeaderBar old) {
    super.didUpdateWidget(old);
    if (old.caseId != widget.caseId || old.row['modifiedtime'] != widget.row['modifiedtime']) _loadChildren();
  }

  Future<void> _loadChildren() async {
    final config = context.read<AppConfig>();
    if (!config.isLoggedIn || widget.caseId.isEmpty) return;
    try {
      final page = await config.apiClient.getEntityList('case', limit: 20, extra: {'filter_parent_case_id': widget.caseId});
      // Older servers ignore the filter: keep only real children.
      final kids = [for (final r in page.items) if ('${r['parent_case_id'] ?? ''}' == widget.caseId && '${r['id']}' != widget.caseId) r];
      if (mounted) setState(() => _children = kids);
    } catch (_) {}
  }

  String _v(String k) {
    final s = '${widget.row[k] ?? ''}'.trim();
    return s == 'null' ? '' : s;
  }

  Future<void> _showChildren() async {
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: ListView(
            key: const ValueKey('case-head-children-sheet'),
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('${tr('เคสลูก')} (${_children.length})', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              ),
              for (final c in _children)
                ListTile(
                  key: ValueKey('case-head-child-${c['id']}'),
                  leading: const Icon(NxI.gitBranch),
                  title: Text('${c['case_name'] ?? c['case_no'] ?? '#${c['id']}'}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text([c['case_no'], c['case_status']].where((v) => v != null && '$v'.isNotEmpty).join(' · ')),
                  trailing: const Icon(NxI.caretRight, size: 16),
                  onTap: () => Navigator.pop(ctx, '${c['id']}'),
                ),
            ],
          ),
        );
      },
    );
    if (id != null && mounted) widget.onOpenCase(id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final row = widget.row;
    final phone = _v('customer_mobile');
    final email = _v('customer_email');
    final sla = resolveCaseSla(row, now: widget.now);
    final parent = _v('parent_case_id');
    final mailbox = _v('source_system') == 'mailbox' || _v('mail_connection_id').isNotEmpty || _v('mail_from_email').isNotEmpty;
    final mailFrom = _v('mail_from_email').isNotEmpty ? _v('mail_from_email') : email;

    Widget chip(String key, IconData icon, String label, Color color, {VoidCallback? onTap, String? tooltip}) {
      final body = Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w700))),
        ]),
      );
      final w = onTap == null
          ? body
          : Material(
              type: MaterialType.transparency,
              child: InkWell(key: ValueKey(key), borderRadius: BorderRadius.circular(99), onTap: onTap, child: body),
            );
      return KeyedSubtree(
        key: onTap == null ? ValueKey(key) : null,
        child: tooltip == null ? w : Tooltip(message: tooltip, child: w),
      );
    }

    final items = <Widget>[
      if (phone.isNotEmpty) chip('case-head-call', NxI.phone, tr('โทร'), cs.primary, tooltip: phone, onTap: () => nxLaunch(context, Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^0-9+]'), '')))),
      if (email.isNotEmpty) chip('case-head-email', NxI.envelope, tr('อีเมล'), cs.primary, tooltip: email, onTap: () => nxLaunch(context, Uri(scheme: 'mailto', path: email))),
      if (sla.state != 'none' && sla.state != 'closed') chip('case-head-sla', NxI.clock, sla.countdown.isEmpty ? tr(sla.status) : '${tr(sla.status)} · ${tr(sla.countdown)}', sla.tone(cs)),
      if (mailbox) chip('case-head-mailbox', NxI.tray, mailFrom.isEmpty ? tr('มาจาก Mailbox') : '${tr('มาจาก Mailbox')} · $mailFrom', const Color(0xFF0891B2)),
      if (parent.isNotEmpty && parent != '0')
        chip(
          'case-head-parent',
          NxI.treeStructure,
          _v('parent_case_no').isNotEmpty ? '${tr('เคสแม่')} ${_v('parent_case_no')}' : tr('เคสแม่'),
          const Color(0xFF7C3AED),
          onTap: () => widget.onOpenCase(parent),
        ),
      if (_children.isNotEmpty) chip('case-head-children', NxI.gitBranch, '${tr('เคสลูก')} ${_children.length}', const Color(0xFF7C3AED), onTap: _showChildren),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('case-head-bar'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: items),
    );
  }
}
