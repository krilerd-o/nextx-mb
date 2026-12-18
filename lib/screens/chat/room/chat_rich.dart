import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_config.dart';
import '../../../core/card_layout.dart' show formatMoney;
import '../../../core/entity_display.dart';
import '../../../core/i18n.dart';
import '../../../core/link_provider.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/navigation/notification_deep_link.dart' show campInAppRoute;
import '../../../core/status_labels.dart';
import '../../../core/thai_time.dart';
import '../../../services/api_client.dart';
import '../../../widgets/nx_confirm_sheet.dart' show nxStatusTone;
import '../../../widgets/nx_icons.dart';
import 'camp_mrkdwn_view.dart';
import 'chat_press_menus.dart';
import 'chat_v4.dart' show chatWhenLabel;

// ---- what a message holds -------------------------------------------------------

/// A record shared in chat: `[lead:12]` tokens (web + `/` commands) or a link
/// to a record on this server (`/modules/lead/12`, `/crm/lead/12`).
class ChatRecordRef {
  const ChatRecordRef(this.module, this.id, {this.headline, this.title});
  final String module;
  final String id;

  /// "มีงานใหม่" from a `/` command message.
  final String? headline;

  /// Title written in the message, shown until the record loads.
  final String? title;
}

class ChatGeo {
  const ChatGeo(this.lat, this.lng, this.label);
  final double lat;
  final double lng;
  final String label;
  String get url => 'https://maps.google.com/?q=$lat,$lng';
}

/// A workspace item link (`/workspace/CODE-12`) on this server → item card.
class ChatWsRef {
  const ChatWsRef(this.key, this.url);
  final String key;
  final String url;
}

/// A message body split into what to draw: text, record cards, a link card,
/// a location card, or big emoji.
class ChatRichParts {
  const ChatRichParts({this.text = '', this.records = const [], this.workspace = const [], this.link, this.geo, this.jumbo = 0});
  final String text;
  final List<ChatRecordRef> records;

  /// Workspace items (Code & Link) — at most [chatWorkspaceMax].
  final List<ChatWsRef> workspace;
  final String? link;
  final ChatGeo? geo;

  /// 1–3: only that many emoji (drawn big, no bubble); 0 otherwise.
  final int jumbo;
}

/// Module look: label, icon, colour.
class ChatModuleLook {
  const ChatModuleLook(this.label, this.icon, this.color);
  final String label;
  final IconData icon;
  final Color color;
}

const chatModuleLooks = <String, ChatModuleLook>{
  'activity': ChatModuleLook('กิจกรรม', NxI.calendarCheck, Color(0xFF0EA5E9)),
  'task': ChatModuleLook('งาน', NxI.checkSquare, Color(0xFF10B981)),
  'lead': ChatModuleLook('ผู้มุ่งหวัง', NxI.crosshair, Color(0xFFF97316)),
  'contact': ChatModuleLook('ผู้ติดต่อ', NxI.addressBook, Color(0xFF8B5CF6)),
  'account': ChatModuleLook('ลูกค้า', NxI.buildings, Color(0xFF6366F1)),
  'case': ChatModuleLook('เคส', NxI.headset, Color(0xFFEF4444)),
  'product': ChatModuleLook('สินค้า', NxI.package, Color(0xFFF59E0B)),
  'service': ChatModuleLook('บริการ', NxI.wrench, Color(0xFF14B8A6)),
  'deal': ChatModuleLook('ดีล', NxI.handshake, Color(0xFF22C55E)),
  'quotation': ChatModuleLook('ใบเสนอราคา', NxI.receipt, Color(0xFF3B82F6)),
  'job': ChatModuleLook('งานบริการ', NxI.wrench, Color(0xFF0891B2)),
  'contract': ChatModuleLook('สัญญา', NxI.fileText, Color(0xFF64748B)),
};

ChatModuleLook chatModuleLook(String module) => chatModuleLooks[module] ?? ChatModuleLook(module, NxI.fileText, const Color(0xFF64748B));

final _modulesAlt = chatModuleLooks.keys.join('|');
final _tokenRe = RegExp('(?:(?:กดดูรายละเอียด|ดูรายละเอียด|View details)\\s*:\\s*)?\\[($_modulesAlt):(\\d+)\\]');
final _slashRe = RegExp('^\\s*(\\S+)\\s+([^:\\n]{2,40}):\\s*(.+?)\\.?\\s*(?:กดดูรายละเอียด|View details)\\s*:\\s*\\[($_modulesAlt):(\\d+)\\]\\s*\$');
final _appUrlRe = RegExp(r'https?://([^/\s]+)/(?:modules|crm|fsm)/([a-z_]+)/(?:view/)?(\d+)[^\s]*');
/// Record share links: `/modules/<module>?open=<id>`, `/calendar?open=<id>` (activity).
final _openUrlRe = RegExp(r'https?://([^/\s]+)/(?:modules/([a-z_]+)|calendar)/?\?(?:[^\s#]*&)?open=(\d+)(?=[&#\s]|$)[^\s]*');
/// `/workspace/CODE-N`, `/workspace/CODE/CODE-N`, `/workspace/all-space/CODE-N` (query/hash ok)
final _wsUrlRe = RegExp(r'https?://([^/\s]+)/workspace/(?:all-space/|[A-Za-z0-9]+/)?([A-Za-z][A-Za-z0-9]*-\d+)(?=[/?#\s]|$)[^\s]*');
const chatWorkspaceMax = 50;
final _geoRe = RegExp(r'https?://(?:www\.)?(?:maps\.)?google\.[a-z.]+/(?:maps)?/?\?q=(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)[^\s]*');
final _urlRe = RegExp(r'https?://[^\s<>"]+[^\s<>".,)!?]');
final _emojiOnly = RegExp(r'^(?:\p{Extended_Pictographic}|\p{Emoji_Component}|‍|️|⃣)+$', unicode: true);
final _pictographic = RegExp(r'\p{Extended_Pictographic}', unicode: true);

/// Text that came in as HTML (web editor) keeps the HTML renderer.
bool chatBodyIsHtml(String body) => RegExp(r'<(p|br|b|i|strong|em|a|div|span|ul|ol|li)\b', caseSensitive: false).hasMatch(body);

/// The link a preview card is made for: the URL up to a Slack `|label` (the web's
/// URL_RE keeps "|label" and the card then shows the wrong page).
String _cardUrl(String url) {
  final bar = url.indexOf('|');
  return bar > 0 ? url.substring(0, bar) : url;
}

/// Port of the web's parseChatRich (components/chat/rich/chatRich.js): shared records
/// become cards, a Google Maps link a location card, the first other link a preview,
/// 1–3 emoji a big emoji; the rest is the text.
/// [keepLinkText] / [noInternalPreview]: Camp (Slack style) — a message that is only a
/// link keeps the link text; links into this app get no preview card.
ChatRichParts parseChatRich(String body, {String? appHost, bool keepLinkText = false, bool noInternalPreview = false}) {
  var text = body;
  final records = <ChatRecordRef>[];
  final seen = <String>{};
  void add(ChatRecordRef r) {
    if (seen.add('${r.module}:${r.id}')) records.add(r);
  }

  // "/" command message: "🎯 มีผู้มุ่งหวังใหม่: สมชาย. กดดูรายละเอียด: [lead:5]" → one card.
  final slash = _slashRe.firstMatch(text.trim());
  if (slash != null) {
    return ChatRichParts(records: [ChatRecordRef(slash[4]!, slash[5]!, headline: '${slash[1]} ${slash[2]!.trim()}', title: slash[3]!.trim())]);
  }
  text = text.replaceAllMapped(_tokenRe, (m) {
    add(ChatRecordRef(m[1]!, m[2]!));
    return ' ';
  });
  final host = appHost?.toLowerCase();
  if (host != null && host.isNotEmpty) {
    text = text.replaceAllMapped(_appUrlRe, (m) {
      if (m[1]!.toLowerCase() != host || !chatModuleLooks.containsKey(m[2])) return m[0]!;
      add(ChatRecordRef(m[2]!, m[3]!));
      return ' ';
    });
    text = text.replaceAllMapped(_openUrlRe, (m) {
      final mod = m[2] ?? 'activity';
      if (m[1]!.toLowerCase() != host || !chatModuleLooks.containsKey(mod)) return m[0]!;
      add(ChatRecordRef(mod, m[3]!));
      return ' ';
    });
  }
  final workspace = <ChatWsRef>[];
  if (host != null && host.isNotEmpty) {
    final wsSeen = <String>{};
    text = text.replaceAllMapped(_wsUrlRe, (m) {
      if (m[1]!.toLowerCase() != host) return m[0]!;
      final key = m[2]!.toUpperCase();
      if (!wsSeen.contains(key) && workspace.length < chatWorkspaceMax) {
        wsSeen.add(key);
        workspace.add(ChatWsRef(key, m[0]!));
      }
      return ' ';
    });
    if (workspace.isNotEmpty) {
      // drop the "KEY" line and the "[CODE]: title" line that came with each link
      final codes = workspace.map((w) => w.key.replaceFirst(RegExp(r'-\d+$'), '')).toSet();
      text = text.split('\n').where((line) {
        final l = line.trim();
        if (l.isEmpty) return true;
        final bare = l.replaceAll(RegExp(r'^`|`$'), '').toUpperCase();
        if (wsSeen.contains(bare)) return false;
        final head = RegExp(r'^\[([A-Za-z0-9]+)\]:\s').firstMatch(l);
        return !(head != null && codes.contains(head[1]!.toUpperCase()));
      }).join('\n');
    }
  }
  ChatGeo? geo;
  final g = _geoRe.firstMatch(text);
  if (g != null) {
    final lat = double.tryParse(g[1]!), lng = double.tryParse(g[2]!);
    if (lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180) {
      final before = text.substring(0, g.start).split('\n').where((l) => l.trim().isNotEmpty).lastOrNull ?? '';
      final label = before.replaceAll('📍', '').trim();
      geo = ChatGeo(lat, lng, label.isEmpty ? 'ตำแหน่ง' : label);
      text = text.replaceFirst(g[0]!, ' ');
      if (label.isNotEmpty) text = text.replaceFirst(before, ' ');
    }
  }

  // a link to a chat message in this app gets Camp's quote card, not a preview of the app itself
  bool isOwnMessageLink(String u) {
    if (host == null) return false;
    final x = Uri.tryParse(u);
    if (x == null || x.host.toLowerCase() != host) return false;
    if (RegExp(r'^/camp/r/\d+').hasMatch(x.path)) return true;
    return RegExp(r'^/(camp|community-chat)/?$').hasMatch(x.path) && x.queryParameters.containsKey('mid');
  }

  bool isInternal(String u) => noInternalPreview && host != null && Uri.tryParse(u)?.host.toLowerCase() == host;
  final link = _urlRe.allMatches(text).map((m) => _cardUrl(m[0]!)).where((u) => !isOwnMessageLink(u) && !isInternal(u)).firstOrNull;
  if (link != null && text.trim() == link && !keepLinkText) text = '';

  // tidy spaces outside ``` fences only — code keeps its indentation
  final tidy = StringBuffer();
  var at = 0;
  for (final f in RegExp(r'```[\s\S]*?```').allMatches(text)) {
    tidy.write(_tidy(text.substring(at, f.start)));
    tidy.write(f[0]);
    at = f.end;
  }
  tidy.write(_tidy(text.substring(at)));
  text = tidy.toString().trim();
  if (records.isNotEmpty || workspace.isNotEmpty) text = text.replaceAll(RegExp(r'[.:·\s]+$'), '').trim();

  var jumbo = 0;
  final t = text.replaceAll(RegExp(r'\s'), '');
  if (t.isNotEmpty && records.isEmpty && workspace.isEmpty && geo == null && _emojiOnly.hasMatch(t)) {
    // per emoji as seen (👨‍👩‍👧 is one), not per code point like the web
    final n = _pictographic.hasMatch(t) ? t.characters.length : 0;
    if (n >= 1 && n <= 3) jumbo = n;
  }
  return ChatRichParts(text: text, records: records, workspace: workspace, link: link, geo: geo, jumbo: jumbo);
}

String _tidy(String part) => part.replaceAll(RegExp(r'[ \t]{2,}'), ' ').replaceAll(RegExp(r'[ \t]+\n'), '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n');

/// Opens a record in the app (activities in the calendar).
void chatOpenRecord(BuildContext context, String module, String id) {
  final path = module == 'activity' || module == 'task' ? AppRoutes.activity(id) : AppRoutes.crmRecord(module, id);
  GoRouter.maybeOf(context)?.push(path);
}

Color _cardBg(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return Theme.of(context).brightness == Brightness.dark ? cs.surfaceContainerHigh : cs.surface;
}

/// Shrinks a little while pressed.
class _Pressable extends StatefulWidget {
  const _Pressable({required this.child, required this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  var _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              widget.onTap!();
            },
      child: AnimatedScale(scale: _down ? 0.97 : 1, duration: const Duration(milliseconds: 110), child: widget.child),
    );
  }
}

// ---- text ------------------------------------------------------------------------

/// Chat text: *bold* / **bold**, _italic_, ~strike~ / ~~strike~~, `code`, ``` blocks,
/// > quotes, bullet and numbered lists (nested), @mentions (mine highlighted),
/// `[text](url)` / `<url|text>` links and tappable links, e-mails and phones.
class ChatRichText extends StatelessWidget {
  const ChatRichText({super.key, required this.text, required this.color, required this.onBubble, this.me, this.style, this.linkChip = true});
  final String text;
  final Color color;

  /// On my own (coloured) bubble.
  final bool onBubble;
  final String? me;
  final TextStyle? style;

  /// Bare links as chips (Camp, like the web); off = underlined links.
  final bool linkChip;

  @override
  Widget build(BuildContext context) {
    void open(String target) {
      // Camp links of this app open in the app (room / message / thread), others in the browser
      final inApp = campInAppRoute(target, context.read<AppConfig>().apiBaseUrl);
      if (inApp != null) {
        context.push(inApp);
        return;
      }
      launchUrl(Uri.parse(target), mode: LaunchMode.externalApplication).catchError((Object _) => false);
    }

    return CampMrkdwnView(
      text: text,
      color: color,
      onBubble: onBubble,
      style: style,
      linkChip: linkChip,
      onEntity: (module, id) => chatOpenRecord(context, module, id),
      onOpenUrl: open,
      // long press a link: open / copy link / copy its words / share (the web's right-click menu)
      onLongPressUrl: (url, words) => showChatLinkMenu(context, href: url, text: words, onOpen: () => open(url)),
    );
  }
}

/// Nested list markers like the web: • ◦ ▪ for bullets; 1. a. i. for numbers.
String chatListMarker(String marker, int depth) {
  final n = int.tryParse(marker.replaceAll(RegExp(r'[.)]'), ''));
  if (n == null) return const ['•', '◦', '▪'][depth % 3];
  switch (depth % 3) {
    case 1:
      return '${String.fromCharCode(0x60 + ((n - 1) % 26) + 1)}.';
    case 2:
      const roman = ['i', 'ii', 'iii', 'iv', 'v', 'vi', 'vii', 'viii', 'ix', 'x'];
      return '${n >= 1 && n <= 10 ? roman[n - 1] : n}.';
    default:
      return '$n.';
  }
}

// ---- big emoji -------------------------------------------------------------------

/// 1–3 emoji alone: drawn big; a new one pops in.
class ChatJumboEmoji extends StatelessWidget {
  const ChatJumboEmoji({super.key, required this.text, required this.count, this.fresh = false});
  final String text;
  final int count;
  final bool fresh;

  @override
  Widget build(BuildContext context) {
    final size = switch (count) { 1 => 52.0, 2 => 42.0, _ => 36.0 };
    final t = Text(text.replaceAll(RegExp(r'\s'), ''), key: const ValueKey('chat-jumbo'), style: TextStyle(fontSize: size, height: 1.15));
    if (!fresh) return t;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.4, end: 1),
      duration: const Duration(milliseconds: 520),
      curve: Curves.elasticOut,
      builder: (_, v, child) => Transform.scale(scale: v, child: child),
      child: t,
    );
  }
}

// ---- record card -----------------------------------------------------------------

final Map<String, Future<Map<String, dynamic>>> _recordCache = {};

Future<Map<String, dynamic>> _loadRecord(ApiClient api, String module, String id) {
  final m = module == 'task' ? 'activity' : module;
  final key = '${identityHashCode(api)}|$m|$id';
  return _recordCache.putIfAbsent(key, () {
    final f = api.getEntity(m, id);
    f.catchError((Object _) {
      _recordCache.remove(key);
      return const <String, dynamic>{};
    });
    return f;
  });
}

@visibleForTesting
void debugClearChatRecordCache() => _recordCache.clear();

String _firstOf(Map<String, dynamic> r, List<String> keys) {
  for (final k in keys) {
    final v = r[k];
    if (v == null) continue;
    final s = v is Map ? '${v['name'] ?? v['label'] ?? ''}' : '$v';
    if (s.trim().isNotEmpty && s != 'null') return s.trim();
  }
  return '';
}

/// Facts shown on a record card: status, when, who, amount.
({String status, String when, String owner, String amount}) chatRecordFacts(String module, Map<String, dynamic> r) {
  final status = _firstOf(r, const ['status', 'activitystatus', 'eventstatus', 'lead_status', 'leadstatus', 'case_status', 'casestatus', 'deal_stage', 'sales_stage', 'stage', 'quotation_status', 'job_status']);
  final rawWhen = _firstOf(r, const ['date_start', 'due_date', 'start_date', 'expected_close_date', 'close_date']);
  var when = '';
  if (rawWhen.isNotEmpty) {
    final d = rawWhen.length > 10 ? DateTime.tryParse(rawWhen.contains('T') ? rawWhen : rawWhen.replaceFirst(' ', 'T')) : null;
    // Zone-less "2026-12-05 10:00:00" is Thai wall time.
    final at = d == null ? null : (rawWhen.contains('T') && RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(rawWhen) ? d : fromThaiWallLocal(d));
    when = at != null ? chatWhenLabel(at) : thaiDate(rawWhen);
  }
  final owner = _firstOf(r, const ['owner_name', 'assigned_to_name', 'assigned_user_name', 'owner_full_name', 'smownerid_name', 'owner']);
  final amt = num.tryParse(_firstOf(r, const ['amount', 'grand_total', 'total_amount', 'unit_price', 'price']).replaceAll(',', ''));
  return (
    status: status.isEmpty ? '' : statusValueLabel(status, module: module == 'task' ? 'activity' : module),
    when: when,
    owner: RegExp(r'^\d+$').hasMatch(owner) ? '' : owner,
    amount: amt == null || amt == 0 ? '' : '฿${formatMoney(amt, decimals: amt % 1 == 0 ? 0 : 2)}',
  );
}

/// Zone-less Thai wall time to the instant.
DateTime fromThaiWallLocal(DateTime w) => DateTime.utc(w.year, w.month, w.day, w.hour, w.minute).subtract(thaiOffset);

/// A shared CRM record as a card: module, title, status, when, owner; tap opens it.
/// One-tap action on a record card: activities / tasks can be marked done or
/// reopened without opening the record (same rule as the web card).
({String key, String field, String value, String label})? chatRecordQuickAction(String module, Map<String, dynamic>? row) {
  if (row == null || (module != 'activity' && module != 'task') || !row.containsKey('status')) return null;
  final done = '${row['status'] ?? ''}'.toLowerCase() == 'completed';
  return done
      ? (key: 'reopen', field: 'status', value: 'Planned', label: 'เปิดงานอีกครั้ง')
      : (key: 'done', field: 'status', value: 'Completed', label: 'ทำเสร็จแล้ว');
}

/// Web link to a record that opens it (`?open=`), from the server address.
String chatRecordShareUrl(String base, String module, String id) {
  final b = base.replaceFirst(RegExp(r'/+$'), '').replaceFirst(RegExp(r'/api$'), '');
  final rid = Uri.encodeQueryComponent(id);
  return module == 'activity' || module == 'task' ? '$b/calendar?open=$rid' : '$b/modules/${Uri.encodeComponent(module)}?open=$rid';
}

class ChatRecordCard extends StatefulWidget {
  const ChatRecordCard({super.key, required this.record});
  final ChatRecordRef record;

  @override
  State<ChatRecordCard> createState() => _ChatRecordCardState();
}

class _ChatRecordCardState extends State<ChatRecordCard> {
  late final Future<Map<String, dynamic>> _f = _loadRecord(context.read<AppConfig>().apiClient, widget.record.module, widget.record.id)
      .catchError((Object _) => const <String, dynamic>{});

  /// The row after a quick action (shown instead of the loaded one).
  Map<String, dynamic>? _patched;
  bool _busy = false;

  Future<void> _runQuick(Map<String, dynamic> row, ({String key, String field, String value, String label}) q) async {
    if (_busy) return;
    final api = context.read<AppConfig>().apiClient;
    final m = widget.record.module == 'task' ? 'activity' : widget.record.module;
    final before = _patched;
    setState(() {
      _busy = true;
      _patched = {...row, q.field: q.value};
    });
    try {
      await api.putEntity(m, widget.record.id, {q.field: q.value});
      _recordCache['${identityHashCode(api)}|$m|${widget.record.id}'] = Future.value({...row, q.field: q.value});
      _toast(q.key == 'done' ? 'ทำเสร็จแล้ว' : 'เปิดงานอีกครั้งแล้ว');
    } catch (_) {
      if (mounted) setState(() => _patched = before);
      _toast('บันทึกไม่สำเร็จ');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(text)), duration: const Duration(seconds: 2)));
  }

  Future<void> _copyLink() async {
    final base = context.read<AppConfig>().apiBaseUrl;
    await Clipboard.setData(ClipboardData(text: chatRecordShareUrl(base, widget.record.module, widget.record.id)));
    _toast('คัดลอกลิงก์แล้ว');
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.record;
    final look = chatModuleLook(r.module);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final tint = dark ? Color.lerp(look.color, Colors.white, 0.25)! : look.color;
    return FutureBuilder<Map<String, dynamic>>(
      future: _f,
      builder: (context, snap) {
        final row = _patched ?? snap.data ?? const <String, dynamic>{};
        final loaded = row.isNotEmpty;
        final quick = loaded ? chatRecordQuickAction(r.module, row) : null;
        final title = loaded ? entityTitle(row, module: r.module == 'task' ? 'activity' : r.module) : (r.title ?? '${tr(look.label)} #${r.id}');
        final facts = loaded ? chatRecordFacts(r.module, row) : (status: '', when: '', owner: '', amount: '');
        final waiting = snap.connectionState != ConnectionState.done;
        Widget chip(IconData? icon, String text, {Color? color}) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: (color ?? cs.onSurfaceVariant).withValues(alpha: 0.10), borderRadius: BorderRadius.circular(999)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, size: 12, color: color ?? cs.onSurfaceVariant), const SizedBox(width: 4)]
                else ...[Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)), const SizedBox(width: 5)],
                Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color ?? cs.onSurfaceVariant))),
              ]),
            );
        final chips = [
          if (facts.status.isNotEmpty) chip(null, facts.status, color: nxStatusTone(cs, facts.status)),
          if (facts.when.isNotEmpty) chip(NxI.clock, facts.when),
          if (facts.amount.isNotEmpty) chip(null, facts.amount, color: const Color(0xFF16A34A)),
          if (facts.owner.isNotEmpty) chip(NxI.user, facts.owner),
        ];
        return _Pressable(
          onTap: () => chatOpenRecord(context, r.module, r.id),
          child: Container(
            key: ValueKey('chat-record-${r.module}-${r.id}'),
            width: double.infinity,
            constraints: const BoxConstraints(maxWidth: 268),
            margin: const EdgeInsets.only(top: 4, bottom: 4),
            decoration: BoxDecoration(
              color: _cardBg(context),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: tint.withValues(alpha: dark ? 0.45 : 0.28)),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.25 : 0.06), blurRadius: 10, offset: const Offset(0, 3))],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [tint.withValues(alpha: dark ? 0.28 : 0.16), tint.withValues(alpha: 0.03)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                ),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (r.headline != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(children: [
                        Icon(NxI.sparkle, size: 13, color: tint),
                        const SizedBox(width: 4),
                        Expanded(child: Text(r.headline!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: tint))),
                      ]),
                    ),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        gradient: LinearGradient(colors: [look.color, Color.lerp(look.color, Colors.black, 0.22)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
                        boxShadow: [BoxShadow(color: look.color.withValues(alpha: 0.35), blurRadius: 8, offset: const Offset(0, 3))],
                      ),
                      child: Icon(look.icon, size: 20, color: Colors.white),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${tr(look.label)} · #${r.id}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.2, color: tint)),
                        const SizedBox(height: 2),
                        Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface, height: 1.25)),
                      ]),
                    ),
                  ]),
                ]),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                alignment: Alignment.topCenter,
                child: chips.isEmpty
                    ? (waiting
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                            child: Row(children: [
                              for (final w in const [56.0, 74.0])
                                Container(width: w, height: 16, margin: const EdgeInsets.only(right: 6), decoration: BoxDecoration(color: cs.onSurface.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(999))),
                            ]),
                          )
                        : const SizedBox(width: double.infinity))
                    : Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: Wrap(spacing: 6, runSpacing: 6, children: chips)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 7),
                child: Row(children: [
                  if (quick != null)
                    Flexible(
                      flex: 3,
                      child: _QuickChip(
                      key: const ValueKey('chat-record-quick'),
                      icon: quick.key == 'done' ? NxI.check : NxI.arrowCounterClockwise,
                      label: tr(quick.label),
                      color: quick.key == 'done' ? const Color(0xFF059669) : cs.onSurfaceVariant,
                      busy: _busy,
                      onTap: () => _runQuick(row, quick),
                    ),
                    ),
                  IconButton(
                    key: const ValueKey('chat-record-copy'),
                    tooltip: tr('คัดลอกลิงก์'),
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    color: cs.onSurfaceVariant,
                    icon: const Icon(NxI.link2),
                    onPressed: _copyLink,
                  ),
                  const Spacer(),
                  Flexible(
                    child: Text(
                      // With a quick action the row is tight: just "เปิด".
                      quick != null ? tr('เปิด') : tr('เปิด${look.label}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: tint),
                    ),
                  ),
                  Icon(NxI.caretRight, size: 16, color: tint),
                ]),
              ),
            ]),
          ),
        );
      },
    );
  }
}

class _QuickChip extends StatelessWidget {
  const _QuickChip({super.key, required this.icon, required this.label, required this.color, required this.onTap, this.busy = false});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => Material(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: busy ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              busy
                  ? SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.6, color: color))
                  : Icon(icon, size: 14, color: color),
              const SizedBox(width: 5),
              Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color))),
            ]),
          ),
        ),
      );
}

/// Compact preview of the first link in the text being typed (before Send).
class ChatComposerLinkPreview extends StatelessWidget {
  const ChatComposerLinkPreview({super.key, required this.url, required this.onClose});
  final String url;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final api = context.read<AppConfig>().apiClient;
    final cs = Theme.of(context).colorScheme;
    final host = Uri.tryParse(url)?.host.replaceFirst(RegExp(r'^www\.'), '') ?? '';
    return FutureBuilder<Map<String, dynamic>>(
      future: api.getLinkPreview(url).catchError((Object _) => const <String, dynamic>{}),
      builder: (context, snap) {
        final d = snap.data ?? const <String, dynamic>{};
        final g = detectLinkProvider(url);
        final google = g != null && g.google ? g : null;
        var title = '${d['title'] ?? ''}'.trim();
        if (title.isEmpty && google != null) title = chatGoogleFallbackTitle(google, url);
        final img = google != null ? '' : '${d['image'] ?? ''}'.trim();
        final yt = chatYoutubeId(url);
        final thumb = img.isNotEmpty ? img : (yt != null ? 'https://i.ytimg.com/vi/$yt/hqdefault.jpg' : '');
        return Container(
          key: const ValueKey('chat-composer-link-preview'),
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 2),
          padding: const EdgeInsets.fromLTRB(6, 6, 2, 6),
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
          ),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 44,
                height: 44,
                child: google != null
                    ? ColoredBox(color: google.color, child: Icon(chatLinkProviderIcon(google.key), size: 20, color: Colors.white))
                    : thumb.isEmpty
                    ? ColoredBox(color: cs.primary.withValues(alpha: 0.1), child: Icon(NxI.link2, size: 20, color: cs.primary))
                    : CachedNetworkImage(imageUrl: thumb, fit: BoxFit.cover, errorWidget: (_, _, _) => ColoredBox(color: cs.primary.withValues(alpha: 0.1), child: Icon(NxI.link2, size: 20, color: cs.primary))),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(google != null ? '${google.label}${d['restricted'] == true ? ' · ${tr('ต้องมีสิทธิ์เข้าถึง')}' : ''}' : '${d['siteName'] ?? d['site_name'] ?? host}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                Text(
                  title.isNotEmpty ? title : (snap.connectionState == ConnectionState.done ? url : tr('กำลังโหลดตัวอย่างลิงก์…')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cs.onSurface),
                ),
              ]),
            ),
            IconButton(tooltip: tr('ไม่แสดงตัวอย่าง'), visualDensity: VisualDensity.compact, icon: const Icon(NxI.x, size: 16), onPressed: onClose),
          ]),
        );
      },
    );
  }
}

// ---- Google file card -----------------------------------------------------------

IconData chatLinkProviderIcon(String key) => switch (key) {
      'gdoc' => NxI.linkDoc,
      'gsheet' => NxI.linkSheet,
      'gslide' => NxI.linkSlides,
      'gform' => NxI.linkForm,
      'gdrive_file' => NxI.linkDrive,
      'gdrive_folder' => NxI.linkFolder,
      'gmaps' => NxI.linkMap,
      'gcal' => NxI.linkCalendar,
      'gmeet' => NxI.linkMeet,
      'gsite' => NxI.linkSite,
      _ => NxI.link2,
    };

/// abc-defg-hij from a Meet link (null when the link has no meeting code).
String? chatMeetCode(String url) {
  final seg = Uri.tryParse(url)?.pathSegments.where((x) => x.isNotEmpty).firstOrNull ?? '';
  return RegExp(r'^[a-z]{3,4}-[a-z]{3,4}-[a-z]{3,4}$', caseSensitive: false).hasMatch(seg) ? seg.toLowerCase() : null;
}

/// Name to show for a Google link when the file's own title is not readable.
String chatGoogleFallbackTitle(LinkProvider p, String url) {
  return switch (p.key) {
    'gmeet' => tr('ประชุม Google Meet'),
    'gdoc' => tr('เอกสาร Google Docs'),
    'gsheet' => tr('สเปรดชีต Google Sheets'),
    'gslide' => tr('งานนำเสนอ Google Slides'),
    'gform' => tr('แบบฟอร์ม Google Forms'),
    'gdrive_file' => tr('ไฟล์ใน Google Drive'),
    'gdrive_folder' => tr('โฟลเดอร์ Google Drive'),
    'gmaps' => tr('ตำแหน่งบน Google Maps'),
    'gcal' => tr('กิจกรรม Google Calendar'),
    'gsite' => tr('เว็บไซต์ Google Sites'),
    _ => p.label,
  };
}

/// Google Docs / Sheets / Slides / Forms / Drive / Maps / Meet …: the type's icon on its
/// colour, the file name (or "Google Sheets spreadsheet"), and "Access needed" for a
/// private file — the same card as the web's GoogleFileCard.
class ChatGoogleFileCard extends StatelessWidget {
  const ChatGoogleFileCard({super.key, required this.url, required this.provider, this.data = const {}});
  final String url;
  final LinkProvider provider;
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final tone = provider.color;
    final realTitle = '${data['title'] ?? ''}'.trim();
    final restricted = data['restricted'] == true;
    final desc = restricted ? '' : '${data['description'] ?? ''}'.trim();
    final u = Uri.tryParse(url);
    final host = (u?.host ?? '').replaceFirst(RegExp(r'^www\.'), '');
    // a meeting is named by its code (meet.google.com/abc-defg-hij): on the second line, not glued to the title
    final meet = provider.key == 'gmeet' ? chatMeetCode(url) : null;
    final where = realTitle.isNotEmpty
        ? provider.label
        : provider.key == 'gmeet'
            ? (meet != null ? '${tr('รหัส')} $meet' : 'meet.google.com')
            : host;
    final gid = '${data['sheet_gid'] ?? provider.sheetGid ?? ''}';
    final sub = <InlineSpan>[
      TextSpan(text: where, style: TextStyle(color: tone, fontWeight: FontWeight.w600)),
      if (provider.key == 'gsheet' && gid.isNotEmpty && gid != '0') TextSpan(text: ' · ${tr('แท็บ')} gid $gid'),
      if (!restricted && desc.isNotEmpty && desc != realTitle) TextSpan(text: ' · $desc'),
    ];
    return _Pressable(
      onTap: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((Object _) => false),
      child: Container(
        key: ValueKey('chat-gfile-${provider.key}'),
        width: double.infinity,
        constraints: const BoxConstraints(maxWidth: 340),
        margin: const EdgeInsets.only(top: 6, bottom: 2),
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
        decoration: BoxDecoration(
          color: _cardBg(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: dark ? 0.5 : 0.7)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.25 : 0.05), blurRadius: 8, offset: const Offset(0, 2))],
        ),
        child: Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: tone,
              borderRadius: BorderRadius.circular(10),
              border: Border(bottom: BorderSide(color: Colors.black.withValues(alpha: 0.12), width: 2)),
            ),
            child: Icon(chatLinkProviderIcon(provider.key), size: 20, color: Colors.white),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(
                realTitle.isNotEmpty ? realTitle : chatGoogleFallbackTitle(provider, url),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface, height: 1.25),
              ),
              const SizedBox(height: 2),
              Text.rich(TextSpan(children: sub), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              // its own line, so "ต้องมีสิทธิ์เข้าถึง" is never cut off
              if (restricted)
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Row(key: const ValueKey('chat-gfile-restricted'), mainAxisSize: MainAxisSize.min, children: [
                    Icon(NxI.lock, size: 11, color: cs.onSurfaceVariant),
                    const SizedBox(width: 3),
                    Flexible(child: Text(tr('ต้องมีสิทธิ์เข้าถึง'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))),
                  ]),
                ),
            ]),
          ),
          const SizedBox(width: 6),
          // narrow card (bubble on a small phone): the icon alone leaves room for the name
          Builder(builder: (context) {
            final narrow = MediaQuery.sizeOf(context).width < 380;
            return Container(
              padding: EdgeInsets.symmetric(horizontal: narrow ? 6 : 9, vertical: 5),
              decoration: BoxDecoration(color: tone.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(99)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (!narrow) ...[
                  Text(tr('เปิด'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: tone)),
                  const SizedBox(width: 3),
                ],
                Icon(NxI.arrowSquareOut, size: 13, color: tone),
              ]),
            );
          }),
        ]),
      ),
    );
  }
}

// ---- link card -------------------------------------------------------------------

String? chatYoutubeId(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return null;
  final h = u.host.replaceFirst(RegExp(r'^(www|m)\.'), '');
  if (h == 'youtu.be') return u.pathSegments.firstOrNull;
  if (h == 'youtube.com') {
    if (u.queryParameters['v'] != null) return u.queryParameters['v'];
    final seg = u.pathSegments;
    if (seg.length >= 2 && (seg.first == 'shorts' || seg.first == 'embed' || seg.first == 'live')) return seg[1];
  }
  return null;
}

Color _hostColor(String host) {
  const palette = [Color(0xFF6366F1), Color(0xFF0EA5E9), Color(0xFF10B981), Color(0xFFF97316), Color(0xFFEC4899), Color(0xFF8B5CF6), Color(0xFF14B8A6), Color(0xFFEF4444)];
  return palette[host.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff) % palette.length];
}

/// Link preview card: big image (YouTube with a play button) or a compact
/// tile; still a tidy card while loading or when the site gives nothing.
class ChatLinkCard extends StatefulWidget {
  const ChatLinkCard({super.key, required this.url});
  final String url;

  /// Screenshots: images without the network.
  @visibleForTesting
  static ImageProvider Function(String url)? debugImage;

  @override
  State<ChatLinkCard> createState() => _ChatLinkCardState();
}

class _ChatLinkCardState extends State<ChatLinkCard> {
  late final Future<Map<String, dynamic>> _f = context.read<AppConfig>().apiClient.getLinkPreview(widget.url).catchError((Object _) => const <String, dynamic>{});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final uri = Uri.tryParse(widget.url);
    final host = (uri?.host ?? widget.url).replaceFirst(RegExp(r'^www\.'), '');
    final yt = chatYoutubeId(widget.url);
    final tone = yt != null ? const Color(0xFFEF4444) : detectLinkProvider(widget.url)?.color ?? _hostColor(host);
    return FutureBuilder<Map<String, dynamic>>(
      future: _f,
      builder: (context, snap) {
        final d = snap.data ?? const <String, dynamic>{};
        final provider = detectLinkProvider(widget.url);
        if (provider != null && provider.google) return ChatGoogleFileCard(url: widget.url, provider: provider, data: d);
        final waiting = snap.connectionState != ConnectionState.done;
        final site = '${d['siteName'] ?? d['site_name'] ?? provider?.label ?? ''}'.trim();
        final favicon = '${d['favicon'] ?? ''}'.trim();
        final title = '${d['title'] ?? ''}'.trim();
        final desc = '${d['description'] ?? ''}'.trim();
        var img = '${d['image'] ?? ''}'.trim();
        if (img.isEmpty && yt != null) img = 'https://img.youtube.com/vi/$yt/hqdefault.jpg';
        final path = uri == null ? '' : '${uri.path == '/' ? '' : uri.path}${uri.hasQuery ? '?…' : ''}';

        final siteRow = Row(children: [
          if (favicon.isNotEmpty && ChatLinkCard.debugImage == null)
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: CachedNetworkImage(
                imageUrl: favicon,
                width: 14,
                height: 14,
                fit: BoxFit.contain,
                errorWidget: (_, _, _) => Icon(yt != null ? NxI.play : NxI.globe, size: 13, color: tone),
              ),
            )
          else
            Icon(yt != null ? NxI.play : NxI.globe, size: 13, color: tone),
          const SizedBox(width: 5),
          Expanded(child: Text(site.isNotEmpty ? site : host, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: tone))),
        ]);
        final titleText = Text(
          title.isNotEmpty ? title : (waiting ? host : (path.isEmpty ? host : '$host$path')),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface, height: 1.25),
        );
        final descText = desc.isEmpty
            ? null
            : Text(desc, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3));

        Widget body;
        if (img.isNotEmpty && title.isNotEmpty || (img.isNotEmpty && yt != null)) {
          body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            AspectRatio(
              aspectRatio: 1.91,
              child: Stack(fit: StackFit.expand, children: [
                if (ChatLinkCard.debugImage != null)
                  Image(image: ChatLinkCard.debugImage!(img), fit: BoxFit.cover)
                else
                CachedNetworkImage(
                  imageUrl: img,
                  fit: BoxFit.cover,
                  placeholder: (_, _) => Container(color: tone.withValues(alpha: 0.12)),
                  errorWidget: (_, _, _) => Container(color: tone.withValues(alpha: 0.12), child: Icon(NxI.globe, color: tone, size: 32)),
                ),
                if (yt != null)
                  Center(
                    child: Container(
                      width: 56,
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 10)],
                      ),
                      child: const CustomPaint(painter: _PlayPainter()),
                    ),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 11),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                siteRow,
                const SizedBox(height: 3),
                titleText,
                if (descText != null) ...[const SizedBox(height: 3), descText],
              ]),
            ),
          ]);
        } else {
          body = Padding(
            padding: const EdgeInsets.all(10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: LinearGradient(colors: [tone, Color.lerp(tone, Colors.black, 0.25)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
                ),
                child: Text(host.isEmpty ? '?' : host.characters.first.toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  siteRow,
                  const SizedBox(height: 2),
                  titleText,
                  if (descText != null) ...[const SizedBox(height: 2), descText],
                  if (waiting && title.isEmpty)
                    Container(width: 120, height: 8, margin: const EdgeInsets.only(top: 6), decoration: BoxDecoration(color: cs.onSurface.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(4))),
                ]),
              ),
            ]),
          );
        }

        return _Pressable(
          onTap: () => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication).catchError((Object _) => false),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: Container(
              key: ValueKey('chat-link-card-${waiting ? 'w' : 'd'}'),
              width: double.infinity,
              constraints: const BoxConstraints(maxWidth: 300),
              margin: const EdgeInsets.only(top: 6, bottom: 2),
              decoration: BoxDecoration(
                color: _cardBg(context),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: cs.outlineVariant.withValues(alpha: dark ? 0.5 : 0.7)),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.25 : 0.05), blurRadius: 10, offset: const Offset(0, 3))],
              ),
              clipBehavior: Clip.antiAlias,
              child: body,
            ),
          ),
        );
      },
    );
  }
}

// ---- location card ---------------------------------------------------------------

/// A shared location: drawn map tile with a pin; tap opens Google Maps.
class ChatLocationCard extends StatelessWidget {
  const ChatLocationCard({super.key, required this.geo});
  final ChatGeo geo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return _Pressable(
      onTap: () => launchUrl(Uri.parse(geo.url), mode: LaunchMode.externalApplication).catchError((Object _) => false),
      child: Container(
        key: const ValueKey('chat-geo-card'),
        width: double.infinity,
        constraints: const BoxConstraints(maxWidth: 268),
        margin: const EdgeInsets.only(top: 4, bottom: 2),
        decoration: BoxDecoration(
          color: _cardBg(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: dark ? 0.5 : 0.7)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.25 : 0.05), blurRadius: 10, offset: const Offset(0, 3))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: 120,
            child: Stack(fit: StackFit.expand, children: [
              CustomPaint(painter: _MapPainter(seed: (geo.lat * 1000 + geo.lng * 1000).round(), dark: dark)),
              Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2.5),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 8, offset: const Offset(0, 3))],
                    ),
                    child: const Icon(NxI.mapPin, size: 18, color: Colors.white),
                  ),
                  Container(width: 14, height: 5, margin: const EdgeInsets.only(top: 2), decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(8))),
                ]),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 10, 10),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr(geo.label), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface)),
                  Text('${geo.lat.toStringAsFixed(5)}, ${geo.lng.toStringAsFixed(5)}', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()])),
                ]),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: const Color(0xFF10B981).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(999)),
                child: Text(tr('นำทาง'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF059669))),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter({required this.seed, required this.dark});
  final int seed;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(seed);
    canvas.drawRect(Offset.zero & size, Paint()..color = dark ? const Color(0xFF1E293B) : const Color(0xFFEEF2E6));
    // blocks
    final block = Paint()..color = dark ? const Color(0xFF273449) : const Color(0xFFE2E8D5);
    for (var i = 0; i < 14; i++) {
      final r = Rect.fromLTWH(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height, 18 + rnd.nextDouble() * 40, 12 + rnd.nextDouble() * 26);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(3)), block);
    }
    // park
    canvas.drawCircle(Offset(size.width * (0.15 + rnd.nextDouble() * 0.2), size.height * 0.25), 22, Paint()..color = dark ? const Color(0xFF1F3B2E) : const Color(0xFFCDE8C4));
    // river
    final river = Path()..moveTo(0, size.height * 0.8);
    river.cubicTo(size.width * 0.3, size.height * 0.6, size.width * 0.6, size.height * 1.0, size.width, size.height * 0.7);
    canvas.drawPath(river, Paint()
      ..color = dark ? const Color(0xFF1E3A5F) : const Color(0xFFB9D7F0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9);
    // roads
    final road = Paint()
      ..color = dark ? const Color(0xFF475569) : Colors.white
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 3; i++) {
      final y = size.height * (0.2 + i * 0.3 + rnd.nextDouble() * 0.08);
      canvas.drawLine(Offset(0, y), Offset(size.width, y + (rnd.nextDouble() - 0.5) * 24), road);
    }
    for (var i = 0; i < 4; i++) {
      final x = size.width * (0.12 + i * 0.25 + rnd.nextDouble() * 0.06);
      canvas.drawLine(Offset(x, 0), Offset(x + (rnd.nextDouble() - 0.5) * 30, size.height), road..strokeWidth = i.isEven ? 6 : 3.5);
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) => old.seed != seed || old.dark != dark;
}

class _PlayPainter extends CustomPainter {
  const _PlayPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final path = Path()
      ..moveTo(c.dx - 6, c.dy - 9)
      ..lineTo(c.dx + 10, c.dy)
      ..lineTo(c.dx - 6, c.dy + 9)
      ..close();
    canvas.drawPath(path, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_PlayPainter old) => false;
}
