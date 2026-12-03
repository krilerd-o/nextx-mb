import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_theme.dart';
import '../../core/i18n.dart';
import '../../core/omni/omni_case.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../notifications/notification_center_screen.dart' show relativeTime;
import 'omni_member_sheet.dart' show OmniTagChip;

/// LINE group members (port of the web members panel): stats, how complete
/// the list is, search, tag filter, and a row per member that opens the
/// member sheet.
class OmniGroupMembers extends StatefulWidget {
  const OmniGroupMembers({super.key, required this.data, required this.loading, required this.onSync, required this.onTap});

  /// The members API response (list, sync_meta, roster_capability, …).
  final Map<String, dynamic>? data;
  final bool loading;
  final VoidCallback onSync;
  final ValueChanged<Map<String, dynamic>> onTap;

  @override
  State<OmniGroupMembers> createState() => _OmniGroupMembersState();
}

class _OmniGroupMembersState extends State<OmniGroupMembers> {
  final _q = TextEditingController();
  String? _tag;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _pickTag(String? t) {
    HapticFeedback.selectionClick();
    setState(() => _tag = _tag == t ? null : t);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final st = OmniMembersStatus(widget.data);
    final members = st.list;
    final tags = omniMemberTagCounts(members);
    if (_tag != null && !tags.any((t) => t.$1 == _tag)) _tag = null;
    final shown = omniFilterMembers(members, query: _q.text, tag: _tag);
    final notice = st.notice;
    final stats = st.rosterComplete && widget.data?['sync_meta'] != null
        ? '${tr('ทั้งกลุ่ม')} ${st.rosterCount} · ${tr('เคยส่งข้อความ')} ${st.senderCount}'
        : st.activeCount > 0
            ? '${st.activeCount} ${tr('คนกำลังใช้งาน')}'
            : tr('สมาชิกในกลุ่มนี้');
    final synced = st.syncedAt;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 12, 4),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(tr('สมาชิกกลุ่ม'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                _pill(context, '${members.length}', const Color(0xFFF97316), key: 'omni-members-count'),
                if (st.rosterComplete && !st.openchatLimited) _pill(context, tr('ครบจาก LINE'), const Color(0xFF16A34A)),
              ]),
              const SizedBox(height: 2),
              Text(
                [stats, if (synced != null && relativeTime(synced).isNotEmpty) '${tr('ซิงก์')} ${relativeTime(synced)}'].join(' · '),
                key: const ValueKey('omni-members-stats'),
                style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ]),
          ),
          FilledButton.tonalIcon(
            key: const ValueKey('omni-members-sync'),
            onPressed: widget.loading || st.openchatLimited ? null : widget.onSync,
            icon: widget.loading ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(NxI.arrowsClockwise, size: 16),
            label: Text(tr('ดึงล่าสุด')),
          ),
        ]),
      ),
      if (notice != null) _notice(context, notice.$1, notice.$2),
      if (members.length > 4 || _q.text.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: TextField(
            key: const ValueKey('omni-members-search'),
            controller: _q,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              isDense: true,
              hintText: tr('ค้นหาชื่อ ป้าย หรือรายการ CRM'),
              prefixIcon: const Icon(NxI.magnifyingGlass, size: 18),
              suffixIcon: _q.text.isEmpty
                  ? null
                  : IconButton(tooltip: tr('ล้าง'), icon: const Icon(NxI.x, size: 16), onPressed: () => setState(_q.clear)),
              filled: true,
              fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.6),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
        ),
      if (tags.isNotEmpty)
        SizedBox(
          height: 44,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(children: [
              _tagChip(context, null, tr('ทั้งหมด'), members.length),
              for (final (t, n) in tags) _tagChip(context, t, t, n),
            ]),
          ),
        ),
      const SizedBox(height: 4),
      if (widget.loading && members.isEmpty)
        const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
      else if (shown.isEmpty)
        _empty(context, members.isEmpty)
      else
        for (final m in shown) _row(context, m, st.rosterComplete),
    ]);
  }

  Widget _pill(BuildContext context, String text, Color c, {String? key}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      key: key == null ? null : ValueKey(key),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: dark ? 0.22 : 0.12), borderRadius: BorderRadius.circular(99)),
      child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: dark ? Color.lerp(c, Colors.white, 0.45) : Color.lerp(c, Colors.black, 0.25))),
    );
  }

  Widget _notice(BuildContext context, String tone, String text) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final c = switch (tone) { 'error' => const Color(0xFFE11D48), 'warn' => const Color(0xFFD97706), 'info' => const Color(0xFF0284C7), _ => const Color(0xFF16A34A) };
    final icon = switch (tone) { 'error' => NxI.warningCircle, 'warn' => NxI.warningCircle, 'info' => NxI.info, _ => NxI.checkCircle };
    final fg = dark ? Color.lerp(c, Colors.white, 0.5)! : Color.lerp(c, Colors.black, 0.35)!;
    return Container(
      key: ValueKey('omni-members-notice-$tone'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: c.withValues(alpha: dark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.withValues(alpha: dark ? 0.35 : 0.22)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 16, color: fg),
        const SizedBox(width: 8),
        Expanded(child: Text(tr(text), style: TextStyle(fontSize: 12.5, height: 1.35, color: fg))),
      ]),
    );
  }

  Widget _tagChip(BuildContext context, String? tag, String label, int n) {
    final cs = Theme.of(context).colorScheme;
    final on = _tag == tag;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        key: ValueKey(tag == null ? 'omni-members-tag-all' : 'omni-members-tag-$tag'),
        visualDensity: VisualDensity.compact,
        showCheckmark: false,
        avatar: tag == null ? null : Icon(NxI.tag, size: 14, color: on ? cs.onPrimary : cs.onSurfaceVariant),
        label: Text('$label  $n'),
        selected: on,
        onSelected: (_) => _pickTag(tag),
      ),
    );
  }

  Widget _empty(BuildContext context, bool none) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      key: const ValueKey('omni-members-empty'),
      padding: const EdgeInsets.fromLTRB(32, 20, 32, 8),
      child: Column(children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
          child: Icon(NxI.users, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Text(tr(none ? 'ยังไม่มีรายชื่อสมาชิก' : 'ไม่พบสมาชิกที่ตรงกัน'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          tr(none ? 'กด “ดึงล่าสุด” หรือรอให้มีคนส่งข้อความในกลุ่ม' : 'ลองคำค้นอื่น หรือล้างตัวกรองป้าย'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ]),
    );
  }

  Widget _row(BuildContext context, Map<String, dynamic> m, bool rosterComplete) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final id = '${m['line_user_id'] ?? m['user_id'] ?? ''}';
    final pr = OmniMemberProfile(m);
    final name = '${m['display_name_resolved'] ?? m['nickname'] ?? m['line_display_name'] ?? m['display_name'] ?? id}';
    final lineName = m['line_display_name'] ?? m['display_name'];
    final active = m['presence'] == 'active';
    final left = m['left_at'] != null || m['is_left'] == true;
    final sent = m['has_sent_message'] == true || ((m['message_count'] as num?) ?? 0) > 0;
    final never = m['roster_only'] == true || (!sent && rosterComplete);
    final activity = sent
        ? '${(m['message_count'] as num?)?.toInt() ?? 0} ${tr('ข้อความ')}${m['last_active_at'] != null ? ' · ${relativeTime(m['last_active_at'])}' : ''}'
        : tr('ยังไม่เคยส่งข้อความ');
    final pic = m['picture_url']?.toString();
    return Opacity(
      opacity: left ? 0.6 : 1,
      child: InkWell(
        key: ValueKey('omni-member-row-$id'),
        onTap: () => widget.onTap(m),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Stack(clipBehavior: Clip.none, children: [
              NxAvatar(label: omniAvatarLabel(name), size: 40, imageUrl: pic),
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: active ? const Color(0xFF22C55E) : cs.outline,
                    shape: BoxShape.circle,
                    border: Border.all(color: theme.bottomSheetTheme.backgroundColor ?? cs.surface, width: 2),
                  ),
                ),
              ),
            ]),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600))),
                  if (left) ...[
                    const SizedBox(width: 6),
                    _pill(context, tr('ออกจากกลุ่มแล้ว'), const Color(0xFFE11D48), key: 'omni-member-left-$id'),
                  ] else if (never) ...[
                    const SizedBox(width: 6),
                    _pill(context, tr('ยังไม่เคยทัก'), cs.onSurfaceVariant),
                  ],
                ]),
                if (lineName != null && '$lineName' != name)
                  Text('LINE: $lineName', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                Text(activity, key: ValueKey('omni-member-activity-$id'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                if (pr.crmLinks.isNotEmpty || pr.tags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(spacing: 4, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      for (final l in pr.crmLinks)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
                          child: Text('${omniCrmShort(l.module)} · ${l.label}', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: cs.accentInk)),
                        ),
                      for (final t in pr.tags) OmniTagChip(key: ValueKey('omni-member-tagchip-$id-$t'), label: t, dense: true, selected: _tag == t, onTap: () => _pickTag(t)),
                    ]),
                  ),
              ]),
            ),
            Icon(NxI.caretRight, size: 16, color: cs.onSurfaceVariant.withValues(alpha: 0.7)),
          ]),
        ),
      ),
    );
  }
}
