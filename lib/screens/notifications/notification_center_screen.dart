import 'dart:async';

import 'package:flutter/material.dart';
import '../../widgets/nx_announcement_popup.dart' show announcementHiddenInApp;
import '../../widgets/nx_scroll_scaffold.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/push_navigation.dart';
import '../../core/app_config.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/navigation/notification_deep_link.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../services/api_client.dart';
import '../../services/realtime_service.dart';
import '../../services/unread_service.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_refresh_bar.dart';
import '../../core/nx_swr_cache.dart';
import '../../widgets/nx_confirm_sheet.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_notification_view.dart';
import '../../core/thai_time.dart';
import '../../core/i18n.dart';
import '../../widgets/nx_list_toolbar.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_split_view.dart';
import '../../core/nx_breakpoint.dart';
import '../deep_link_loaders.dart' show nxPaneForRoute;

/// NEXTX notification categories (backend/src/services/notificationCategory.js);
/// labels and icons from [notifCategoryStyle].
const notificationCategoryKeys = [
  'all', 'work', 'chat', 'case', 'calendar', 'sales', 'quotation', 'contract', //
  'job', 'mail', 'store', 'ai', 'hr', 'social', 'other',
];

final notificationCategories = <String, String>{
  for (final k in notificationCategoryKeys) k: notifCategoryStyle(k).label,
};

IconData notificationIcon(Map<String, dynamic> n) {
  final type = '${n['type'] ?? ''} ${n['link_path'] ?? ''}'.toLowerCase();
  if (type.startsWith('mention ')) return NxI.at;
  if (type.contains('chat') || type.contains('camp')) return NxI.chatCircle;
  if (type.contains('calendar') || type.contains('activity')) return NxI.calendarBlank;
  if (type.contains('workspace') || type.contains('task')) return NxI.kanban;
  if (type.contains('quotation')) return NxI.receipt;
  if (type.contains('mail')) return NxI.envelope;
  if (type.contains('case')) return NxI.headset;
  if (type.contains('job') || type.contains('field')) return NxI.wrench;
  if (type.contains('leave') || type.contains('hr')) return NxI.briefcase;
  return NxI.bell;
}

/// "5 นาทีที่แล้ว" style label.
String relativeTime(dynamic raw, {DateTime? now}) {
  final d = parseThai(raw?.toString() ?? '');
  if (d == null) return '';
  final diff = (now ?? thaiNow()).difference(d);
  if (diff.inMinutes < 1) return 'เมื่อสักครู่';
  if (diff.inMinutes < 60) return '${diff.inMinutes} นาทีที่แล้ว';
  if (diff.inHours < 24) return '${diff.inHours} ชั่วโมงที่แล้ว';
  if (diff.inDays < 7) return '${diff.inDays} วันที่แล้ว';
  return '${d.day}/${d.month}/${uiYear(d.year)}';
}

class NotificationCenterScreen extends StatefulWidget {
  const NotificationCenterScreen({super.key, this.focusId, this.tapText});

  /// Notification to open on arrival (a tapped push about an announcement /
  /// system notice): marked read and shown in full.
  final String? focusId;

  /// A tapped push that arrived without its link: open the row with this text.
  final PushTapText? tapText;

  @override
  State<NotificationCenterScreen> createState() => _NotificationCenterScreenState();
}

class _NotificationCenterScreenState extends State<NotificationCenterScreen> {
  /// Two-pane: record opened beside the list.
  String? _paneRoute;
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _items = [];
  String? _cursor;
  bool _loading = true;
  bool _loadingMore = false;
  bool _unreadOnly = false;
  String _category = 'all';
  Object? _error;
  StreamSubscription<RealtimeEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _tapText = widget.tapText;
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300) _loadMore();
    });
    _sub = RealtimeService.instance.on('notification').listen((e) {
      if (!mounted) return;
      final id = e.data['id']?.toString();
      if (id == null || _items.any((n) => n['id']?.toString() == id)) return;
      // Announcement the sender did not send to the app (web / push only).
      if (announcementHiddenInApp(e.data)) return;
      setState(() => _items = [e.data, ..._items]);
    });
    _reload();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  ApiClient get _api => context.read<AppConfig>().apiClient;

  /// [NxSwrCache] key of the first page for this category / unread filter (also on disk).
  String get _listKey => NxSwrCache.key('/api/notifications', query: {'cat': _category, 'unread': _unreadOnly ? 1 : null});

  /// Showing the last copy while the fresh page loads.
  bool _refreshing = false;

  Future<void> _reload() async {
    if (_items.isEmpty) {
      final hit = NxSwrCache.instance.peek<List<Map<String, dynamic>>>(_listKey);
      if (hit != null) _items = hit;
    }
    setState(() {
      _loading = _items.isEmpty;
      _refreshing = _items.isNotEmpty;
      _error = null;
    });
    try {
      final page = await _api.getNotificationsPage(category: _category, unreadOnly: _unreadOnly);
      if (!mounted) return;
      setState(() {
        _items = page.items;
        _cursor = page.nextCursor;
        _loading = false;
        _refreshing = false;
      });
      NxSwrCache.instance.put(_listKey, page.items, persist: true);
      UnreadNotifications.instance.refresh(_api);
      _openFocusOnce();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _cursor == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _api.getNotificationsPage(cursor: _cursor, category: _category, unreadOnly: _unreadOnly);
      if (!mounted) return;
      final seen = _items.map((n) => n['id']?.toString()).toSet();
      setState(() {
        _items = [..._items, ...page.items.where((n) => !seen.contains(n['id']?.toString()))];
        _cursor = page.nextCursor;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _markLocalRead(Map<String, dynamic> n) {
    if (n['read_at'] != null) return;
    setState(() {
      _items = [
        for (final it in _items)
          if (it['id'] == n['id']) {...it, 'read_at': thaiNow().toIso8601String()} else it,
      ];
    });
    UnreadNotifications.instance.markedRead();
  }

  bool _focusDone = false;

  /// Kept here: the route builder hands it over once, later rebuilds have none.
  late final PushTapText? _tapText;

  /// Rows with the tapped text: opened only when they all lead to the same place.
  void _openTapTextOnce() {
    final text = _tapText;
    if (_focusDone || text == null) return;
    _focusDone = true;
    final rows = _items.where(text.matches).toList();
    if (rows.isEmpty || {for (final r in rows) notificationItemRoute(r)}.length != 1) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open(rows.first);
    });
  }

  void _openFocusOnce() {
    _openTapTextOnce();
    final id = widget.focusId;
    if (_focusDone || id == null || id.isEmpty) return;
    _focusDone = true;
    final item = _items.where((n) => n['id']?.toString() == id).firstOrNull;
    if (item != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _open(item);
      });
      return;
    }
    // Tapped push whose row is not on the first page (or arrived without its link):
    // fetch that one notification and open where it points.
    _api.getNotification(id).then((row) {
      if (mounted && row != null) _open(row);
    }).catchError((Object e) {
      debugPrint('[notif] focus $id: $e');
    });
  }

  void _open(Map<String, dynamic> item) {
    final id = item['id']?.toString() ?? '';
    if (notifUnread(item) && id.isNotEmpty) {
      _api.markNotificationRead(id).catchError((Object e) {
        debugPrint('[notif] read: $e');
      });
      _markLocalRead(item);
    }
    final route = notificationItemRoute(item);
    // No record behind it (announcement, system notice): read it right here.
    if (Uri.tryParse(route)?.path == AppRoutes.notifications) {
      showNotificationReader(context, item);
      return;
    }
    // Tablet / unfolded: open the record beside the list.
    if (NxBreakpoint.of(context).twoPane && nxPaneForRoute(route) != null) {
      setState(() => _paneRoute = route);
      return;
    }
    context.push(route);
  }

  Future<void> _delete(Map<String, dynamic> item) async {
    final id = item['id']?.toString() ?? '';
    final index = _items.indexOf(item);
    setState(() => _items = [..._items]..remove(item));
    if (notifUnread(item)) UnreadNotifications.instance.markedRead();
    try {
      await _api.deleteNotification(id);
    } catch (e) {
      if (!mounted) return;
      setState(() => _items = [..._items]..insert(index.clamp(0, _items.length), item));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  Future<void> _readAll() async {
    try {
      await _api.markAllNotificationsRead();
      if (!mounted) return;
      final now = thaiNow().toIso8601String();
      setState(() => _items = [for (final it in _items) {...it, 'read_at': it['read_at'] ?? now}]);
      UnreadNotifications.instance.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
      }
    }
  }

  Widget _tile(Map<String, dynamic> it) {
    final cs = Theme.of(context).colorScheme;
    final unread = notifUnread(it);
    return Dismissible(
      key: ValueKey('n-${it['id']}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        color: cs.errorContainer,
        child: Icon(NxI.trash, color: cs.onErrorContainer),
      ),
      // Ask first (accidental swipe); cancel snaps the row back.
      confirmDismiss: (_) => showDeleteConfirm(
        context,
        name: '${it['title'] ?? ''}'.trim().isEmpty ? tr('การแจ้งเตือนนี้') : '${it['title']}'.trim(),
        loses: const ['การแจ้งเตือนนี้จะหายจากรายการ'],
        note: null,
      ),
      onDismissed: (_) => _delete(it),
      child: Material(
        color: unread ? cs.primaryContainer.withValues(alpha: 0.25) : Colors.transparent,
        child: NxNotifTile(
          item: it,
          timeLabel: relativeTime(it['created_at']),
          onOpen: () => _open(it),
          onOpenLink: (path) => context.push(notificationDeepLink(path)),
        ),
      ),
    );
  }

  /// Category + unread go to the server; search and sort apply locally.
  NxListQuery _query = const NxListQuery();

  List<Map<String, dynamic>> get _shown => nxApplyLocalQuery<Map<String, dynamic>>(
        _items,
        _query.copyWith(filters: const {}),
        text: (n) => '${n['title'] ?? ''} ${n['body'] ?? ''}',
        sorts: {
          'old': (a, b) => '${a['created_at'] ?? ''}'.compareTo('${b['created_at'] ?? ''}'),
        },
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = _shown;
    Widget body;
    if (_loading) {
      // Flat rows with hairlines under day headings, like the list (≈72 px rows).
      body = const NxSkeletonRows(
        key: ValueKey('notif-skeleton'),
        count: 9,
        style: NxSkelRowStyle.divided,
        leadingSize: 40,
        trailing: NxSkelTrailing.none,
        dayHeaders: 4,
        minHeight: 72,
        top: 0,
      );
    } else if (_error != null && _items.isEmpty) {
      body = ListView(children: [
        const SizedBox(height: 80),
        Center(child: Text(tr(formatApiError(_error!)))),
        Center(child: TextButton(onPressed: _reload, child: Text(tr('ลองใหม่')))),
      ]);
    } else if (shown.isEmpty) {
      body = ListView(children: [
        const SizedBox(height: 100),
        Icon(NxI.bellSimple, size: 56, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(height: 12),
        Center(child: Text(tr(_unreadOnly ? 'อ่านครบทุกรายการแล้ว' : 'ไม่มีการแจ้งเตือน'), style: theme.textTheme.titleMedium)),
      ]);
    } else {
      body = ListView.separated(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: shown.length + (_cursor != null ? 1 : 0),
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, i) {
          if (i >= shown.length) {
            return const NxSkeletonRow(style: NxSkelRowStyle.flat, leadingSize: 40, trailing: NxSkelTrailing.none, minHeight: 72);
          }
          final day = notifDayBucket(shown[i]['created_at']);
          final first = i == 0 || notifDayBucket(shown[i - 1]['created_at']) != day;
          if (!first) return _tile(shown[i]);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                child: Text(tr(day), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800)),
              ),
              _tile(shown[i]),
            ],
          );
        },
      );
    }

    return NxScrollScaffold(
      header: NxAppHeader(
        title: 'การแจ้งเตือน',
        menu: [
          NxHeaderMenuItem(label: 'อ่านทั้งหมด', icon: NxI.checkCircle, onTap: _readAll),
        ],
      ),
      body: NxSplitView(
        onClose: () => setState(() => _paneRoute = null),
        detail: _paneRoute == null
            ? null
            : NxPaneHost(
                key: ValueKey('notif-pane-$_paneRoute'),
                onPopRoot: () => setState(() => _paneRoute = null),
                child: nxPaneForRoute(_paneRoute!)!,
              ),
        list: Column(
        children: [
          NxListToolbar(
            query: _query,
            liveSearch: true,
            searchHint: 'ค้นหาการแจ้งเตือน',
            quickGroup: 'cat',
            groups: [
              NxFilterGroup(
                key: 'cat',
                label: 'หมวด',
                multi: false,
                options: [
                  for (final k in notificationCategoryKeys)
                    if (k != 'all') NxFilterOption(k, notifCategoryStyle(k).label, icon: notifCategoryStyle(k).icon),
                ],
              ),
              const NxFilterGroup(
                key: 'state',
                label: 'สถานะ',
                multi: false,
                options: [NxFilterOption('unread', 'ยังไม่อ่าน')],
              ),
            ],
            sorts: const [NxSortOption('new', 'ใหม่ → เก่า'), NxSortOption('old', 'เก่า → ใหม่')],
            onChanged: (q) {
              final reload = q.single('cat') != _query.single('cat') || q.has('state', 'unread') != _query.has('state', 'unread');
              setState(() {
                _query = q;
                _category = q.single('cat') ?? 'all';
                _unreadOnly = q.has('state', 'unread');
              });
              if (reload) _reload();
            },
          ),
          NxRefreshBar(visible: _refreshing),
          Expanded(child: NxRefresh(onRefresh: _reload, child: body)),
        ],
      ),
      ),
    );
  }
}

/// Full text of one notification (announcements are longer than a row shows).
Future<void> showNotificationReader(BuildContext context, Map<String, dynamic> item) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  final style = notifCategoryStyle(notifCategory(item));
  final body = notifBodyText(item).trim();
  final when = relativeTime(item['created_at']);
  return showAppBottomSheet<void>(
    context: context,
    title: null,
    child: Column(
      key: const ValueKey('notif-reader'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: style.color.withValues(alpha: 0.14), shape: BoxShape.circle),
            child: Icon(style.icon, size: 19, color: style.color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(tr(style.label), style: theme.textTheme.labelLarge?.copyWith(color: style.color, fontWeight: FontWeight.w700)),
          ),
          if (when.isNotEmpty) Text(tr(when), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
        ]),
        const SizedBox(height: 14),
        Text.rich(
          TextSpan(children: boldSpans(tr('${item['title'] ?? ''}'))),
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (body.isNotEmpty) ...[
          const SizedBox(height: 8),
          SelectableText.rich(
            TextSpan(children: boldSpans(tr(body))),
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.5, color: cs.onSurface),
          ),
        ],
      ],
    ),
  );
}
