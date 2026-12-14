import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../services/chat_presence.dart';
import '../../services/unread_service.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../chat/home/chat_list_widgets.dart';
import 'camp_home_parts.dart';
import 'camp_hub.dart';
import 'camp_lists.dart';

/// Filters of the DM tab.
enum CampDmFilter { all, unread, waiting, groups }

const campDmFilterLabels = {
  CampDmFilter.all: 'ทั้งหมด',
  CampDmFilter.unread: 'ยังไม่อ่าน',
  CampDmFilter.waiting: 'รอฉันตอบ',
  CampDmFilter.groups: 'กลุ่ม',
};

/// The other person's id of a 1:1 DM.
String? campDmPeerId(Map<String, dynamic> r) => ((r['peer'] is Map ? (r['peer'] as Map)['id'] : null) ?? r['peer_user_id'])?.toString();

/// The last message came from someone else and I haven't answered: since when.
DateTime? campDmWaitingSince(Map<String, dynamic> r, String? me) {
  final m = r['last_message'];
  if (m is! Map || m['deleted'] == true) return null;
  final from = m['user_id']?.toString();
  if (from == null || from == me) return null;
  if (m['kind']?.toString() == 'system') return null;
  return parseThai('${m['created_at'] ?? ''}');
}

/// "รอ 5 นาที" / "รอ 2 ชม." / "รอ 3 วัน".
String campWaitLabel(DateTime since, {DateTime? now}) {
  final d = (now ?? thaiNow()).difference(since);
  if (d.inMinutes < 1) return 'เพิ่งส่งมา';
  if (d.inMinutes < 60) return 'รอ ${d.inMinutes} นาที';
  if (d.inHours < 24) return 'รอ ${d.inHours} ชม.';
  return 'รอ ${d.inDays} วัน';
}

/// Apply a filter; starred conversations stay on top (pinned), then newest.
List<Map<String, dynamic>> campDmView(List<Map<String, dynamic>> dms, CampDmFilter f, String? me) {
  final open = [for (final r in dms) if (r['hidden'] != true || chatUnread(r) > 0) r];
  final shown = switch (f) {
    CampDmFilter.all => open,
    CampDmFilter.unread => [for (final r in open) if (chatUnread(r) > 0) r],
    CampDmFilter.waiting => [for (final r in open) if (!chatRoomIsSelfDm(r, me) && campDmWaitingSince(r, me) != null) r],
    CampDmFilter.groups => [for (final r in open) if (!chatRoomIsDm(r)) r],
  };
  final sorted = chatSortRooms(shown);
  if (f == CampDmFilter.waiting) {
    // longest wait first
    sorted.sort((a, b) => (campDmWaitingSince(a, me) ?? DateTime(2100)).compareTo(campDmWaitingSince(b, me) ?? DateTime(2100)));
  }
  return sorted;
}

/// ข้อความ — direct messages like the Slack DMs tab: people strip, filters
/// (incl. "รอฉันตอบ"), swipe to mark read / close, drafts, presence.
class CampDmsScreen extends StatefulWidget {
  const CampDmsScreen({super.key, required this.hub});
  final CampHub hub;

  @override
  State<CampDmsScreen> createState() => _CampDmsScreenState();
}

class _CampDmsScreenState extends State<CampDmsScreen> {
  var _filter = CampDmFilter.all;
  Map<String, String> _drafts = const {};
  final Map<String, Map<String, dynamic>> _overrides = {};
  final Set<String> _closed = {};

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String? get _me => context.read<AppConfig>().session.userId;

  @override
  void initState() {
    super.initState();
    widget.hub.addListener(_hubChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDrafts());
  }

  @override
  void dispose() {
    widget.hub.removeListener(_hubChanged);
    super.dispose();
  }

  void _hubChanged() {
    if (!mounted) return;
    // fresh rooms from the server replace local guesses
    _overrides.clear();
    _closed.removeWhere((id) => chatUnread(widget.hub.roomById(id) ?? const {}) > 0);
    setState(() {});
    _loadDrafts();
  }

  Future<void> _loadDrafts() async {
    try {
      final d = await CampDraftsScreen.load(context.read<AppConfig>().businessScope);
      if (!mounted) return;
      setState(() => _drafts = {for (final x in d) if (x.threadId == null) x.roomId: x.text});
    } catch (_) {}
  }

  List<Map<String, dynamic>> get _dms => [
    for (final r in widget.hub.dms)
      if (!_closed.contains('${r['id']}')) {...r, ...?_overrides['${r['id']}']},
  ];

  Future<void> _open(Map<String, dynamic> r) async {
    setState(() => _overrides['${r['id']}'] = {...?_overrides['${r['id']}'], 'unread_count': 0});
    await widget.hub.open?.call(r);
    _loadDrafts();
  }

  Future<void> _markRead(Map<String, dynamic> r) async {
    final id = '${r['id']}';
    final last = r['last_message'] is Map ? '${(r['last_message'] as Map)['id']}' : null;
    HapticFeedback.lightImpact();
    setState(() => _overrides[id] = {...?_overrides[id], 'unread_count': 0});
    try {
      if (last != null) await _api.markChatRead(id, last);
      ChatUnread.instance.refreshSoon();
      widget.hub.reload?.call();
    } catch (e) {
      setState(() => _overrides.remove(id));
      _snack(formatApiError(e));
    }
  }

  Future<void> _close(Map<String, dynamic> r) async {
    final id = '${r['id']}';
    HapticFeedback.mediumImpact();
    setState(() => _closed.add(id));
    try {
      await _api.setChatRoomPrefs(id, hidden: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('ปิดการสนทนาแล้ว — ข้อความใหม่จะเปิดให้อีกครั้ง')),
        action: SnackBarAction(
          label: tr('เลิกทำ'),
          onPressed: () async {
            setState(() => _closed.remove(id));
            try {
              await _api.setChatRoomPrefs(id, hidden: false);
            } catch (_) {}
            widget.hub.reload?.call();
          },
        ),
      ));
      widget.hub.reload?.call();
    } catch (e) {
      setState(() => _closed.remove(id));
      _snack(formatApiError(e));
    }
  }

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _people(List<Map<String, dynamic>> dms) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final people = [for (final r in chatSortRooms(dms)) if (chatRoomIsDm(r) && !chatRoomIsSelfDm(r, _me)) r].take(12).toList();
    if (people.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 92,
      child: ListView.separated(
        key: const ValueKey('camp-dms-people'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        itemCount: people.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, i) {
          final r = people[i];
          final peer = campDmPeerId(r);
          final online = ChatPresence.instance.isOnline(peer);
          final name = chatRoomTitle(r).split(RegExp(r'\s+')).first;
          return InkWell(
            key: ValueKey('camp-dms-person-${r['id']}'),
            borderRadius: BorderRadius.circular(14),
            onTap: () => _open(r),
            child: SizedBox(
              width: 58,
              child: Column(children: [
                Stack(clipBehavior: Clip.none, children: [
                  ChatRoomAvatar(room: r, size: 52),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        color: online ? Colors.green.shade600 : cs.outline,
                        shape: BoxShape.circle,
                        border: Border.all(color: theme.scaffoldBackgroundColor, width: 2.5),
                      ),
                    ),
                  ),
                  if (chatUnread(r) > 0)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Container(width: 12, height: 12, decoration: BoxDecoration(color: const Color(0xFFE5484D), shape: BoxShape.circle, border: Border.all(color: theme.scaffoldBackgroundColor, width: 2))),
                    ),
                ]),
                const SizedBox(height: 5),
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium),
              ]),
            ),
          );
        },
      ),
    );
  }

  Widget _chips(List<Map<String, dynamic>> dms) {
    final cs = Theme.of(context).colorScheme;
    int count(CampDmFilter f) => f == CampDmFilter.all ? 0 : campDmView(dms, f, _me).length;
    return SizedBox(
      height: 44,
      // every chip is built (few of them): taps and counts work even off-screen
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Row(children: [
          for (final f in CampDmFilter.values)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('camp-dms-filter-${f.name}'),
                showCheckmark: false,
                selectedColor: cs.primary,
                labelStyle: TextStyle(color: _filter == f ? cs.onPrimary : null, fontWeight: _filter == f ? FontWeight.w700 : null),
                label: Text(count(f) > 0 ? '${tr(campDmFilterLabels[f]!)} ${count(f)}' : tr(campDmFilterLabels[f]!)),
                selected: _filter == f,
                onSelected: (_) {
                  HapticFeedback.selectionClick();
                  setState(() => _filter = f);
                },
              ),
            ),
        ]),
      ),
    );
  }

  Widget _row(Map<String, dynamic> r) {
    final id = '${r['id']}';
    final cs = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey('camp-dm-$id'),
      background: _swipeBg(NxI.checks, 'อ่านแล้ว', cs.primary, Alignment.centerLeft),
      secondaryBackground: _swipeBg(NxI.x, 'ปิดการสนทนา', cs.error, Alignment.centerRight),
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.startToEnd) {
          await _markRead(r);
          return false;
        }
        return true;
      },
      onDismissed: (_) => _close(r),
      child: _CampDmTile(
        room: r,
        me: _me,
        draft: _drafts[id],
        showWait: _filter == CampDmFilter.waiting,
        onTap: () => _open(r),
        onLongPress: () => _menu(r),
      ),
    );
  }

  Future<void> _menu(Map<String, dynamic> r) async {
    HapticFeedback.mediumImpact();
    final starred = r['starred'] == true;
    final pick = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(chatRoomTitle(r), style: Theme.of(ctx).textTheme.titleMedium)),
          ListTile(key: const ValueKey('camp-dm-menu-star'), leading: Icon(starred ? NxI.starFill : NxI.star), title: Text(tr(starred ? 'เลิกปักหมุด (ติดดาว)' : 'ปักหมุดไว้บนสุด (ติดดาว)')), onTap: () => Navigator.pop(ctx, 'star')),
          if (chatUnread(r) > 0) ListTile(key: const ValueKey('camp-dm-menu-read'), leading: const Icon(NxI.checks), title: Text(tr('ทำเครื่องหมายว่าอ่านแล้ว')), onTap: () => Navigator.pop(ctx, 'read')),
          ListTile(key: const ValueKey('camp-dm-menu-close'), leading: const Icon(NxI.x), title: Text(tr('ปิดการสนทนา')), onTap: () => Navigator.pop(ctx, 'close')),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'star':
        final id = '${r['id']}';
        setState(() => _overrides[id] = {...?_overrides[id], 'starred': !starred});
        try {
          await _api.setChatRoomStarred(id, !starred);
          widget.hub.reload?.call();
        } catch (e) {
          setState(() => _overrides[id]?.remove('starred'));
          _snack(formatApiError(e));
        }
      case 'read':
        await _markRead(r);
      case 'close':
        await _close(r);
    }
  }

  Widget _swipeBg(IconData icon, String label, Color color, Alignment align) => Container(
    color: color.withValues(alpha: 0.12),
    alignment: align,
    padding: const EdgeInsets.symmetric(horizontal: 22),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, color: color, size: 20),
      const SizedBox(width: 6),
      Text(tr(label), style: TextStyle(color: color, fontWeight: FontWeight.w700)),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final dms = _dms;
    final list = campDmView(dms, _filter, _me);
    final pinned = [for (final r in list) if (r['starred'] == true) r];
    final rest = [for (final r in list) if (r['starred'] != true) r];
    final unread = dms.where((r) => chatUnread(r) > 0 && r['muted'] != true).length;
    return NxScrollScaffold(
      header: NxAppHeader(title: 'ข้อความ', subtitle: unread == 0 ? null : '${tr('ยังไม่อ่าน')} $unread', automaticallyImplyLeading: false),
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 72),
        child: FloatingActionButton(
          key: const ValueKey('camp-dms-new'),
          heroTag: 'camp-dms-new',
          tooltip: tr('ข้อความใหม่'),
          onPressed: () => widget.hub.newDm?.call(),
          child: const Icon(NxI.squarePen),
        ),
      ),
      body: ListenableBuilder(
        listenable: ChatPresence.instance,
        builder: (context, _) => NxRefresh(
          onRefresh: () async {
            widget.hub.reload?.call();
            await _loadDrafts();
          },
          child: ListView(
            key: const ValueKey('camp-dms-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(bottom: 96 + MediaQuery.paddingOf(context).bottom),
            children: [
              if (_filter == CampDmFilter.all) _people(dms),
              _chips(dms),
              if (pinned.isNotEmpty) ...[
                const ChatSectionLabel('ปักหมุด'),
                for (final r in pinned) _row(r),
                if (rest.isNotEmpty) const ChatSectionLabel('ล่าสุด'),
              ],
              for (final r in rest) _row(r),
              if (list.isEmpty)
                switch (_filter) {
                  CampDmFilter.all => CampEmptyState(
                    icon: NxI.chatsCircle,
                    title: 'ยังไม่มีข้อความส่วนตัว',
                    text: 'เริ่มคุยกับเพื่อนร่วมงานแบบตัวต่อตัวหรือเป็นกลุ่มเล็ก',
                    action: 'เริ่มคุย',
                    actionKey: const ValueKey('camp-dms-empty-new'),
                    onAction: () => widget.hub.newDm?.call(),
                  ),
                  CampDmFilter.waiting => const CampEmptyState(icon: NxI.checks, title: 'ไม่มีใครรอคุณตอบ 🎉', text: 'ข้อความที่อีกฝ่ายส่งมาล่าสุดจะขึ้นที่นี่'),
                  CampDmFilter.unread => const CampEmptyState(icon: NxI.checks, title: 'อ่านครบแล้ว'),
                  CampDmFilter.groups => CampEmptyState(
                    icon: NxI.users,
                    title: 'ยังไม่มีกลุ่มย่อย',
                    action: 'เริ่มคุยกลุ่ม',
                    onAction: () => widget.hub.compose?.call(),
                  ),
                },
            ],
          ),
        ),
      ),
    );
  }
}

class _CampDmTile extends StatelessWidget {
  const _CampDmTile({required this.room, required this.me, required this.onTap, this.onLongPress, this.draft, this.showWait = false});
  final Map<String, dynamic> room;
  final bool showWait;
  final String? me;
  final String? draft;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final id = '${room['id']}';
    final unread = chatUnread(room);
    final muted = room['muted'] == true;
    final bold = unread > 0 && !muted;
    final self = chatRoomIsSelfDm(room, me);
    final peer = chatRoomIsDm(room) ? campDmPeerId(room) : null;
    final status = peer == null || self ? null : ChatPresence.instance.label(peer);
    final dnd = peer == null || self ? null : ChatPresence.instance.dndUntil(peer);
    final waiting = self ? null : campDmWaitingSince(room, me);
    final preview = chatRoomPreview(room, me);
    final hasDraft = (draft ?? '').trim().isNotEmpty;
    final lm = room['last_message'] is Map ? room['last_message'] as Map : null;
    final when = chatRoomTime(lm?['created_at'] ?? room['updated_at']);
    final sub = theme.textTheme.bodyMedium?.copyWith(color: bold ? cs.onSurface : cs.onSurfaceVariant, fontWeight: bold ? FontWeight.w600 : null);
    String hhmm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return InkWell(
      key: ValueKey('camp-dm-tile-$id'),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Stack(clipBehavior: Clip.none, children: [
            ChatRoomAvatar(room: room, size: 46),
            if (peer != null && !self)
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  width: 13,
                  height: 13,
                  decoration: BoxDecoration(
                    color: ChatPresence.instance.isOnline(peer) ? Colors.green.shade600 : cs.outline,
                    shape: BoxShape.circle,
                    border: Border.all(color: theme.scaffoldBackgroundColor, width: 2.5),
                  ),
                ),
              ),
          ]),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(
                    self ? '${chatRoomTitle(room)} ${tr('(คุณ)')}' : chatRoomTitle(room),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: bold ? FontWeight.w800 : FontWeight.w600),
                  ),
                ),
                if (room['starred'] == true) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(NxI.starFill, size: 13, color: Colors.amber.shade600)),
                if (muted) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(NxI.bellSlash, size: 13, color: cs.onSurfaceVariant)),
                const SizedBox(width: 6),
                Text(tr(when), style: theme.textTheme.labelSmall?.copyWith(color: bold ? cs.primary : cs.onSurfaceVariant, fontWeight: bold ? FontWeight.w700 : null)),
              ]),
              if (status != null || dnd != null)
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    [?status, if (dnd != null) '${tr('ห้ามรบกวนถึง')} ${hhmm(dnd)}'].join(' · '),
                    key: ValueKey('camp-dm-status-$id'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              const SizedBox(height: 2),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: hasDraft
                      ? Text.rich(
                          TextSpan(children: [
                            TextSpan(text: '✎ ${tr('ร่าง')}: ', style: TextStyle(color: cs.error, fontWeight: FontWeight.w700)),
                            TextSpan(text: draft!.replaceAll(RegExp(r'\s+'), ' ')),
                          ]),
                          key: ValueKey('camp-dm-draft-$id'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: sub,
                        )
                      : Text(tr(preview), maxLines: 2, overflow: TextOverflow.ellipsis, style: sub),
                ),
                if (bold)
                  Container(
                    key: ValueKey('camp-dm-unread-$id'),
                    margin: const EdgeInsets.only(left: 8, top: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: const Color(0xFFE5484D), borderRadius: BorderRadius.circular(10)),
                    child: Text(unread > 99 ? '99+' : '$unread', style: theme.textTheme.labelSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                  ),
              ]),
              if (showWait && waiting != null && !hasDraft)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Container(
                    key: ValueKey('camp-dm-waiting-$id'),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: const Color(0xFFF59E0B).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(NxI.clock, size: 11, color: Color(0xFFB45309)),
                      const SizedBox(width: 4),
                      Text(tr(campWaitLabel(waiting)), style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFFB45309), fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
