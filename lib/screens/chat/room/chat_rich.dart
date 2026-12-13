import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_config.dart';
import '../../../core/card_layout.dart' show formatMoney;
import '../../../core/entity_display.dart';
import '../../../core/i18n.dart';
import '../../../core/navigation/app_routes.dart';
import '../../../core/navigation/notification_deep_link.dart' show campInAppRoute;
import '../../../core/status_labels.dart';
import '../../../core/thai_time.dart';
import '../../../services/api_client.dart';
import '../../../widgets/nx_confirm_sheet.dart' show nxStatusTone;
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_markdown.dart' show NxCodeBlock;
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
final _appUrlRe = RegExp(r'https?://([^/\s]+)/(?:modules|crm|fsm)/([a-z_]+)/(\d+)[^\s]*');
/// /workspace/CODE-N · /workspace/CODE/CODE-N · /workspace/all-space/CODE-N (query/hash ok)
final _wsUrlRe = RegExp(r'https?://([^/\s]+)/workspace/(?:all-space/|[A-Za-z0-9]+/)?([A-Za-z][A-Za-z0-9]*-\d+)(?=[/?#\s]|$)[^\s]*');
const chatWorkspaceMax = 50;
final _geoRe = RegExp(r'https?://(?:www\.)?(?:maps\.)?google\.[a-z.]+/(?:maps)?/?\?q=(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)[^\s]*');
final _urlRe = RegExp(r'https?://[^\s<>"]+[^\s<>".,)!?]');
final _emojiOnly = RegExp(r'^(?:\p{Extended_Pictographic}|\p{Emoji_Component}|‍|️|⃣)+$', unicode: true);
final _pictographic = RegExp(r'\p{Extended_Pictographic}', unicode: true);

/// Text that came in as HTML (web editor) keeps the HTML renderer.
bool chatBodyIsHtml(String body) => RegExp(r'<(p|br|b|i|strong|em|a|div|span|ul|ol|li)\b', caseSensitive: false).hasMatch(body);

ChatRichParts parseChatRich(String body, {String? appHost}) {
  var text = body;
  final records = <ChatRecordRef>[];

  final slash = _slashRe.firstMatch(text.trim());
  if (slash != null) {
    return ChatRichParts(records: [ChatRecordRef(slash[4]!, slash[5]!, headline: '${slash[1]} ${slash[2]!.trim()}', title: slash[3]!.trim())]);
  }
  text = text.replaceAllMapped(_tokenRe, (m) {
    records.add(ChatRecordRef(m[1]!, m[2]!));
    return '';
  });
  if (appHost != null && appHost.isNotEmpty) {
    text = text.replaceAllMapped(_appUrlRe, (m) {
      if (m[1]!.toLowerCase() != appHost.toLowerCase()) return m[0]!;
      records.add(ChatRecordRef(m[2]!, m[3]!));
      return '';
    });
  }
  final workspace = <ChatWsRef>[];
  if (appHost != null && appHost.isNotEmpty) {
    final seen = <String>{};
    text = text.replaceAllMapped(_wsUrlRe, (m) {
      if (m[1]!.toLowerCase() != appHost.toLowerCase()) return m[0]!;
      final key = m[2]!.toUpperCase();
      if (seen.add(key) && workspace.length < chatWorkspaceMax) workspace.add(ChatWsRef(key, m[0]!));
      return ' ';
    });
    if (workspace.isNotEmpty) {
      // drop the "KEY" line and the "[CODE]: title" line that came with each link
      final codes = workspace.map((w) => w.key.replaceFirst(RegExp(r'-\d+$'), '')).toSet();
      text = text.split('\n').where((line) {
        final l = line.trim();
        if (l.isEmpty) return true;
        final bare = l.replaceAll(RegExp(r'^`|`$'), '').toUpperCase();
        if (seen.contains(bare)) return false;
        final head = RegExp(r'^\[([A-Za-z0-9]+)\]:\s').firstMatch(l);
        return !(head != null && codes.contains(head[1]!.toUpperCase()));
      }).join('\n');
    }
  }
  ChatGeo? geo;
  final g = _geoRe.firstMatch(text);
  if (g != null) {
    final lat = double.tryParse(g[1]!), lng = double.tryParse(g[2]!);
    if (lat != null && lng != null) {
      text = text.replaceRange(g.start, g.end, '');
      final label = text.replaceAll('📍', '').trim();
      geo = ChatGeo(lat, lng, label.isEmpty ? 'ตำแหน่ง' : label.split('\n').first);
      text = label.contains('\n') ? label.substring(label.indexOf('\n') + 1) : '';
    }
  }
  text = text.replaceAll(RegExp(r'[ \t]{2,}'), ' ').replaceAll(RegExp(r'[ \t]+\n'), '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  if (records.isNotEmpty || workspace.isNotEmpty) text = text.replaceAll(RegExp(r'[.:·\s]+$'), '').trim();
  final link = _urlRe.firstMatch(text)?[0];
  if (link != null && text == link) text = '';

  var jumbo = 0;
  final t = text.replaceAll(RegExp(r'\s'), '');
  if (records.isEmpty && workspace.isEmpty && geo == null && link == null && t.isNotEmpty && _emojiOnly.hasMatch(t) && _pictographic.hasMatch(t)) {
    final n = t.characters.length;
    if (n <= 3) jumbo = n;
  }
  return ChatRichParts(text: text, records: records, workspace: workspace, link: link, geo: geo, jumbo: jumbo);
}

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
class ChatRichText extends StatefulWidget {
  const ChatRichText({super.key, required this.text, required this.color, required this.onBubble, this.me, this.style});
  final String text;
  final Color color;

  /// On my own (coloured) bubble.
  final bool onBubble;
  final String? me;
  final TextStyle? style;

  @override
  State<ChatRichText> createState() => _ChatRichTextState();
}

/// Inline marks (named groups). Slack style: *bold* and **bold**, _italic_, ~strike~ and
/// ~~strike~~, `code`, `[text](url)` and `<url|text>` links. A marker may not touch an
/// ASCII letter / digit (snake_case, 2*3*4 stay text), but may touch Thai letters
/// (Thai has no spaces between words) — same rules as the web.
final _inlineRe = RegExp(
  r'(?<mention>@\[(?<mid>\d+):(?<mname>(?:[^\[\]]|\[[^\[\]]*\])+)\])'
  r'|(?<mdlink>\[(?<mdtext>[^\]\n]+)\]\((?<mdurl>https?://[^\s)]+)\))'
  r'|(?<slink><(?<surl>https?://[^|>\s]+)\|(?<stext>[^>\n]+)>)'
  r'|(?<b2>\*\*(?<b2t>.+?)\*\*)'
  r'|(?<b1>(?<![A-Za-z0-9*])\*(?<b1t>\S(?:[^*\n]*?\S)?)\*(?![A-Za-z0-9*]))'
  r'|(?<s2>~~(?<s2t>.+?)~~)'
  r'|(?<s1>(?<![A-Za-z0-9~])~(?<s1t>\S(?:[^~\n]*?\S)?)~(?![A-Za-z0-9~]))'
  r'|(?<code>`(?<codet>[^`\n]+)`)'
  r'|(?<it>(?<![A-Za-z0-9_])_(?<itt>\S(?:[^_\n]*?\S)?)_(?![A-Za-z0-9_]))'
  r'|(?<url>https?://[^\s<>"]+[^\s<>".,)!?])'
  r'|(?<email>[\w.+-]+@[\w-]+\.[\w.-]*\w)'
  r'|(?<phone>(?<![\d])0\d{1,2}[- ]?\d{3}[- ]?\d{3,4}(?![\d]))',
);

/// A list line: indent (2 spaces / a tab per level), marker ("-", "*", "•", "1.", "1)"), text.
final _listLineRe = RegExp(r'^(\s*)([-*•]|\d+[.)]) (.*)$');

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

class _ChatRichTextState extends State<ChatRichText> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  TapGestureRecognizer _tap(VoidCallback f) {
    final r = TapGestureRecognizer()..onTap = f;
    _recognizers.add(r);
    return r;
  }

  static String _shortUrl(String url) {
    final u = Uri.tryParse(url);
    if (u == null) return url;
    var s = '${u.host.replaceFirst(RegExp(r'^www\.'), '')}${u.path == '/' ? '' : u.path}';
    if (u.hasQuery) s += '?…';
    return s.length > 42 ? '${s.substring(0, 40)}…' : s;
  }

  List<InlineSpan> _inline(String line, TextStyle base) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = widget.onBubble ? widget.color : (dark ? cs.primary : cs.primary);
    final out = <InlineSpan>[];
    var at = 0;
    TextSpan link(String shown, String target, {bool underline = true}) => TextSpan(
          text: shown,
          style: base.copyWith(
            color: accent,
            fontWeight: FontWeight.w600,
            decoration: underline ? TextDecoration.underline : TextDecoration.none,
            decorationColor: accent.withValues(alpha: 0.45),
          ),
          recognizer: _tap(() {
            // Camp links of this app open in the app (room / message / thread), others in the browser
            final inApp = campInAppRoute(target, context.read<AppConfig>().apiBaseUrl);
            if (inApp != null) {
              context.push(inApp);
              return;
            }
            launchUrl(Uri.parse(target), mode: LaunchMode.externalApplication).catchError((Object _) => false);
          }),
        );
    for (final m in _inlineRe.allMatches(line)) {
      if (m.start > at) out.add(TextSpan(text: line.substring(at, m.start)));
      at = m.end;
      String? g(String name) => m.namedGroup(name);
      if (g('mention') != null) {
        final isMe = widget.me != null && g('mid') == widget.me;
        final bg = isMe ? const Color(0xFFF59E0B).withValues(alpha: widget.onBubble ? 0.45 : 0.28) : accent.withValues(alpha: widget.onBubble ? 0.22 : 0.12);
        out.add(TextSpan(
          text: ' @${g('mname')} ',
          style: base.copyWith(fontWeight: FontWeight.w700, color: widget.onBubble ? widget.color : (isMe ? const Color(0xFFB45309) : accent), backgroundColor: bg),
        ));
      } else if (g('mdlink') != null) {
        out.add(link(g('mdtext')!, g('mdurl')!));
      } else if (g('slink') != null) {
        out.add(link(g('stext')!, g('surl')!));
      } else if (g('b2') != null || g('b1') != null) {
        out.add(TextSpan(text: g('b2t') ?? g('b1t'), style: base.copyWith(fontWeight: FontWeight.w700)));
      } else if (g('s2') != null || g('s1') != null) {
        out.add(TextSpan(text: g('s2t') ?? g('s1t'), style: base.copyWith(decoration: TextDecoration.lineThrough, decorationColor: base.color)));
      } else if (g('code') != null) {
        out.add(TextSpan(
          text: ' ${g('codet')} ',
          style: base.copyWith(
            fontFamily: 'monospace',
            fontSize: (base.fontSize ?? 14) * 0.92,
            color: widget.onBubble ? widget.color : (dark ? const Color(0xFFFCA5A5) : const Color(0xFFBE123C)),
            backgroundColor: (widget.onBubble ? Colors.white : cs.onSurface).withValues(alpha: widget.onBubble ? 0.18 : 0.07),
          ),
        ));
      } else if (g('it') != null) {
        out.add(TextSpan(text: g('itt'), style: base.copyWith(fontStyle: FontStyle.italic)));
      } else {
        final raw = m[0]!;
        final (shown, target) = g('url') != null
            ? (_shortUrl(raw), raw)
            : g('email') != null
                ? (raw, 'mailto:$raw')
                : (raw, 'tel:${raw.replaceAll(RegExp(r'[- ]'), '')}');
        out.add(link(shown, target));
      }
    }
    if (at < line.length) out.add(TextSpan(text: line.substring(at)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    final theme = Theme.of(context);
    final base = (widget.style ?? theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(color: widget.color);
    final blocks = <Widget>[];
    final para = <String>[];
    final quote = <String>[];

    void flushPara() {
      if (para.isEmpty) return;
      final spans = <InlineSpan>[];
      for (var i = 0; i < para.length; i++) {
        if (i > 0) spans.add(const TextSpan(text: '\n'));
        var l = para[i];
        final item = _listLineRe.firstMatch(l);
        if (item != null) {
          // numbered items keep their number ("3." stays 3); nesting by indent like the web
          final depth = item[1]!.replaceAll('\t', '  ').length ~/ 2;
          final marker = chatListMarker(item[2]!, depth);
          final ordered = RegExp(r'\d').hasMatch(item[2]!);
          spans.add(TextSpan(
            text: '${'\u2003' * depth}$marker  ',
            style: base.copyWith(
              fontWeight: ordered ? FontWeight.w600 : FontWeight.w800,
              color: widget.onBubble ? widget.color : (ordered ? widget.color : theme.colorScheme.primary),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ));
          l = item[3]!;
        }
        spans.addAll(_inline(l, base));
      }
      blocks.add(Text.rich(TextSpan(style: base, children: spans)));
      para.clear();
    }

    void flushQuote() {
      if (quote.isEmpty) return;
      final accent = widget.onBubble ? widget.color : theme.colorScheme.primary;
      blocks.add(Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.08),
          border: Border(left: BorderSide(color: accent.withValues(alpha: 0.7), width: 3)),
          borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
        ),
        child: Text.rich(TextSpan(
          style: base.copyWith(color: widget.color.withValues(alpha: 0.85)),
          children: [
            for (var i = 0; i < quote.length; i++) ...[
              if (i > 0) const TextSpan(text: '\n'),
              ..._inline(quote[i], base.copyWith(color: widget.color.withValues(alpha: 0.85))),
            ],
          ],
        )),
      ));
      quote.clear();
    }

    final parts = widget.text.split('```');
    for (var p = 0; p < parts.length; p++) {
      final chunk = parts[p];
      if (p.isOdd && p < parts.length - 1) {
        flushPara();
        flushQuote();
        final nl = chunk.indexOf('\n');
        final lang = nl > 0 && !chunk.substring(0, nl).contains(' ') ? chunk.substring(0, nl).trim() : '';
        final code = (lang.isNotEmpty ? chunk.substring(nl + 1) : chunk).replaceAll(RegExp(r'^\n|\n$'), '');
        blocks.add(Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: NxCodeBlock(code: code, language: lang)));
        continue;
      }
      final text = p.isOdd ? '```$chunk' : chunk;
      final lines = text.split('\n');
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i];
        // Lines around a code block: skip the empty edges.
        if (l.isEmpty && ((i == 0 && p > 0) || (i == lines.length - 1 && p < parts.length - 1))) continue;
        final q = RegExp(r'^(?:>|&gt;) ?(.*)$').firstMatch(l);
        if (q != null) {
          flushPara();
          quote.add(q[1]!);
        } else {
          flushQuote();
          para.add(l);
        }
      }
    }
    flushPara();
    flushQuote();
    if (blocks.length == 1) return blocks.first;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: blocks);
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
        final title = '${d['title'] ?? ''}'.trim();
        final img = '${d['image'] ?? ''}'.trim();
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
                child: thumb.isEmpty
                    ? ColoredBox(color: cs.primary.withValues(alpha: 0.1), child: Icon(NxI.link2, size: 20, color: cs.primary))
                    : CachedNetworkImage(imageUrl: thumb, fit: BoxFit.cover, errorWidget: (_, _, _) => ColoredBox(color: cs.primary.withValues(alpha: 0.1), child: Icon(NxI.link2, size: 20, color: cs.primary))),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text('${d['siteName'] ?? d['site_name'] ?? host}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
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
    final tone = yt != null ? const Color(0xFFEF4444) : _hostColor(host);
    return FutureBuilder<Map<String, dynamic>>(
      future: _f,
      builder: (context, snap) {
        final d = snap.data ?? const <String, dynamic>{};
        final waiting = snap.connectionState != ConnectionState.done;
        final site = '${d['siteName'] ?? d['site_name'] ?? ''}'.trim();
        final title = '${d['title'] ?? ''}'.trim();
        final desc = '${d['description'] ?? ''}'.trim();
        var img = '${d['image'] ?? ''}'.trim();
        if (img.isEmpty && yt != null) img = 'https://img.youtube.com/vi/$yt/hqdefault.jpg';
        final path = uri == null ? '' : '${uri.path == '/' ? '' : uri.path}${uri.hasQuery ? '?…' : ''}';

        final siteRow = Row(children: [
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
            constraints: const BoxConstraints(maxWidth: 268),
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
