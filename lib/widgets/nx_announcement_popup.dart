import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/navigation/notification_deep_link.dart';
import '../core/push_navigation.dart';
import '../core/navigation/push_tap.dart';
import '../screens/notifications/announcement_screen.dart' show announcementBodySpans;
import '../services/api_client.dart';
import 'nx_icons.dart';

/// Meta of an announcement bell row / socket event, or null for other rows.
Map<String, dynamic>? announcementMetaOf(Map<String, dynamic> n) {
  final m = n['meta'];
  if (m is! Map) return null;
  final meta = m.map((k, v) => MapEntry('$k', v));
  return meta['kind'] == 'announcement' ? meta : null;
}

/// The sender left the app out of this announcement (web / push only).
bool announcementHiddenInApp(Map<String, dynamic> n) {
  final ch = announcementMetaOf(n)?['channels'];
  return ch is Map && ch['app'] == false;
}

/// A new announcement the sender marked "show as a popup" for the app.
bool announcementWantsPopup(Map<String, dynamic> n) {
  final meta = announcementMetaOf(n);
  return meta != null && meta['popup'] == true && !announcementHiddenInApp(n);
}

/// Opens an announcement link: https → browser; an app path → that screen.
Future<void> openAnnouncementLink(String link) async {
  final l = link.trim();
  if (l.isEmpty) return;
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(l)) {
    try {
      await pushStoreLauncher(Uri.parse(l));
    } catch (e) {
      debugPrint('[announcement] link: $e');
    }
    return;
  }
  if (l.startsWith('/')) PushNavigation.instance.remember(notificationDeepLink(l));
}

/// Shows the app popups waiting for me (`GET /api/announcements/popups?channel=app`),
/// one after another. Closing one marks it seen in the app; the web shows its own.
/// At most one run at a time; ids already shown in this run are not asked again.
class AnnouncementPopups {
  AnnouncementPopups._();
  static final AnnouncementPopups instance = AnnouncementPopups._();

  bool _running = false;
  final Set<String> _shown = {};

  /// Forget shown ids (sign out / switch business).
  void reset() => _shown.clear();

  Future<void> check(BuildContext context, ApiClient api) async {
    if (_running) return;
    _running = true;
    try {
      List<Map<String, dynamic>> list;
      try {
        list = await api.getAnnouncementPopups();
      } catch (e) {
        // Older server without popups → nothing to show.
        debugPrint('[announcement] popups: $e');
        return;
      }
      for (final p in list) {
        final id = '${p['id'] ?? ''}';
        if (id.isEmpty || _shown.contains(id)) continue;
        if (!context.mounted) return;
        _shown.add(id);
        final openLink = await showDialog<bool>(
          context: context,
          barrierDismissible: true,
          builder: (_) => AnnouncementPopupDialog(item: p),
        );
        try {
          await api.markAnnouncementPopupSeen(id);
        } catch (e) {
          debugPrint('[announcement] seen: $e');
        }
        if (openLink == true) {
          await openAnnouncementLink('${p['link_url'] ?? ''}');
          return;
        }
      }
    } finally {
      _running = false;
    }
  }
}

/// The popup card: megaphone, title, body (scrolls when long), "รับทราบ" and
/// "เปิดลิงก์" when the announcement has a link. Pops `true` for the link.
class AnnouncementPopupDialog extends StatelessWidget {
  const AnnouncementPopupDialog({super.key, required this.item});

  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const accent = Color(0xFF6366F1);
    final title = '${item['title'] ?? ''}'.trim();
    final body = '${item['body'] ?? ''}'.trim();
    final link = '${item['link_url'] ?? ''}'.trim();
    return AlertDialog(
      key: const ValueKey('ann-popup'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      title: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: accent.withValues(alpha: 0.15), shape: BoxShape.circle),
          child: const Icon(NxI.megaphone, color: accent, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('ประกาศจากบริษัท'), style: theme.textTheme.labelMedium?.copyWith(color: accent, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(title, key: const ValueKey('ann-popup-title'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          ]),
        ),
      ]),
      content: body.isEmpty
          ? null
          : ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
              child: SingleChildScrollView(
                child: Text.rich(
                  TextSpan(children: announcementBodySpans(body)),
                  key: const ValueKey('ann-popup-body'),
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.55, color: cs.onSurface),
                ),
              ),
            ),
      actions: [
        if (link.isNotEmpty)
          TextButton.icon(
            key: const ValueKey('ann-popup-link'),
            onPressed: () => Navigator.of(context).pop(true),
            icon: const Icon(NxI.arrowSquareOut, size: 16),
            label: Text(tr('เปิดลิงก์')),
          ),
        FilledButton(
          key: const ValueKey('ann-popup-ack'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(tr('รับทราบ')),
        ),
      ],
    );
  }
}
