import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/i18n.dart';
import '../../../widgets/app_bottom_sheet.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_media.dart';

/// A chat link to hand to someone else: drops the app's per-user file token
/// (`ft=`) that [ApiClient.chatFileUrl] adds, so a copied link does not leak it.
String chatShareableUrl(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !u.queryParameters.containsKey('ft')) return url;
  final q = Map.of(u.queryParameters)..remove('ft');
  final s = u.replace(queryParameters: q).toString();
  return q.isEmpty ? s.replaceFirst(RegExp(r'\?$'), '') : s;
}

/// What "copy" puts on the clipboard: the address of a `mailto:` / `tel:` link,
/// the link itself otherwise.
String chatLinkCopyValue(String href) {
  final m = RegExp(r'^(mailto|tel):(.*)$', caseSensitive: false).firstMatch(href.trim());
  if (m == null) return chatShareableUrl(href);
  return Uri.decodeComponent(m.group(2)!.split('?').first);
}

/// `mail`, `tel` or `web`.
String chatLinkKind(String href) {
  final h = href.trim().toLowerCase();
  if (h.startsWith('mailto:')) return 'mail';
  if (h.startsWith('tel:')) return 'tel';
  return 'web';
}

/// The link's own words, when they differ from the address (`[text](url)`).
String? chatDistinctLinkText(String href, String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  String norm(String s) => s.trim().toLowerCase().replaceFirst(RegExp(r'^(https?://|mailto:|tel:)'), '').replaceFirst(RegExp(r'/$'), '');
  return norm(t) == norm(href) || norm(t) == norm(chatLinkCopyValue(href)) ? null : t;
}

/// Test hook: records clipboard writes / share calls instead of the platform ones.
@visibleForTesting
void Function(String kind, String value)? debugChatPressMenuSink;

Future<void> _copy(ScaffoldMessengerState? messenger, String value, String done) async {
  if (debugChatPressMenuSink != null) {
    debugChatPressMenuSink!('copy', value);
  } else {
    await Clipboard.setData(ClipboardData(text: value));
  }
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(tr(done))));
}

Future<void> _share(BuildContext context, String value) async {
  if (debugChatPressMenuSink != null) return debugChatPressMenuSink!('share', value);
  final box = context.findRenderObject() as RenderBox?;
  await Share.share(value, sharePositionOrigin: box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size);
}

class _Head extends StatelessWidget {
  const _Head({required this.icon, required this.title, required this.subtitle});
  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
          child: Icon(icon, color: cs.primary, size: 19),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            if (subtitle.isNotEmpty)
              Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.primary)),
          ]),
        ),
      ]),
    );
  }
}

Widget _row(BuildContext sheet, String key, IconData icon, String label, VoidCallback run) => ListTile(
      key: ValueKey(key),
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(icon, size: 21),
      title: Text(tr(label)),
      onTap: () {
        Navigator.of(sheet).pop();
        run();
      },
    );

/// Long-press menu of a link in a message: open, copy the link (e-mail / phone for
/// `mailto:` / `tel:`), copy the link's words, share. Like the web's right-click menu.
Future<void> showChatLinkMenu(BuildContext context, {required String href, String text = '', required VoidCallback onOpen}) {
  HapticFeedback.mediumImpact();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final kind = chatLinkKind(href);
  final value = chatLinkCopyValue(href);
  final words = chatDistinctLinkText(href, text);
  return showAppBottomSheet<void>(
    context: context,
    title: null,
    child: Builder(
      builder: (sheet) => Column(key: const ValueKey('chat-link-menu'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Head(icon: switch (kind) { 'mail' => NxI.envelope, 'tel' => NxI.phone, _ => NxI.link }, title: words ?? value, subtitle: words == null ? '' : value),
        _row(sheet, 'chat-link-open', switch (kind) { 'mail' => NxI.envelope, 'tel' => NxI.phoneCall, _ => NxI.arrowSquareOut },
            switch (kind) { 'mail' => 'ส่งอีเมล', 'tel' => 'โทร', _ => 'เปิดลิงก์' }, onOpen),
        _row(sheet, 'chat-link-copy', NxI.copySimple, switch (kind) { 'mail' => 'คัดลอกอีเมล', 'tel' => 'คัดลอกเบอร์โทร', _ => 'คัดลอกลิงก์' },
            () => _copy(messenger, value, switch (kind) { 'mail' => 'คัดลอกอีเมลแล้ว', 'tel' => 'คัดลอกเบอร์โทรแล้ว', _ => 'คัดลอกลิงก์แล้ว' })),
        if (words != null) _row(sheet, 'chat-link-copy-text', NxI.textT, 'คัดลอกข้อความลิงก์', () => _copy(messenger, words, 'คัดลอกข้อความแล้ว')),
        if (kind == 'web') _row(sheet, 'chat-link-share', NxI.shareNetwork, 'แชร์', () => _share(context, value)),
      ]),
    ),
  );
}

/// Long-press menu of a picture / video in a message: view, save to the phone,
/// share the file, copy its link (without the app's token), open in the browser.
Future<void> showChatMediaMenu(
  BuildContext context, {
  required String url,
  String? name,
  required bool video,
  VoidCallback? onView,
  String? messageLink,
}) {
  HapticFeedback.mediumImpact();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final link = chatShareableUrl(url);
  final label = (name ?? '').trim().isNotEmpty ? name!.trim() : Uri.decodeComponent(link.split('?').first.split('/').last);
  return showAppBottomSheet<void>(
    context: context,
    title: null,
    child: Builder(
      builder: (sheet) => Column(key: const ValueKey('chat-media-menu'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Head(icon: video ? NxI.videoCamera : NxI.image, title: label, subtitle: tr(video ? 'วิดีโอ' : 'รูปภาพ')),
        if (onView != null) _row(sheet, 'chat-media-view', NxI.eye, video ? 'เล่นวิดีโอ' : 'เปิดดู', onView),
        _row(sheet, 'chat-media-save', NxI.downloadSimple, 'บันทึกลงเครื่อง', () {
          if (debugChatPressMenuSink != null) return debugChatPressMenuSink!('save', url);
          nxSaveMedia(context, url, video: video);
        }),
        _row(sheet, 'chat-media-share', NxI.shareNetwork, 'แชร์', () {
          if (debugChatPressMenuSink != null) return debugChatPressMenuSink!('share-file', url);
          nxShareMediaMany(context, [url]);
        }),
        _row(sheet, 'chat-media-copy-link', NxI.copySimple, 'คัดลอกลิงก์', () => _copy(messenger, link, 'คัดลอกลิงก์แล้ว')),
        if ((messageLink ?? '').isNotEmpty)
          _row(sheet, 'chat-media-copy-msg-link', NxI.link, 'คัดลอกลิงก์ข้อความ', () => _copy(messenger, messageLink!, 'คัดลอกลิงก์แล้ว')),
        _row(sheet, 'chat-media-browser', NxI.globe, 'เปิดในเบราว์เซอร์', () {
          if (debugChatPressMenuSink != null) return debugChatPressMenuSink!('browser', url);
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((Object _) => false);
        }),
      ]),
    ),
  );
}
