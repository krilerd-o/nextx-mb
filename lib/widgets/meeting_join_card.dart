import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import '../core/nx_launch.dart';
import '../core/thai_time.dart';
import 'nx_icons.dart';

/// "เข้าร่วมประชุม" card — the app twin of the web's `MeetingJoinCard.jsx`
/// (+ helpers in `calendarSyncUi.js`): provider logo, short link that copies,
/// a live status (กำลังประชุม / เริ่มใน N นาที / จบแล้ว) and a Join button.

const kMeetingNames = {'meet': 'Google Meet', 'teams': 'Microsoft Teams', 'zoom': 'Zoom', 'webex': 'Webex'};

/// Provider guessed from the URL (old rows have no `meeting_provider`).
String meetingProviderFromUrl(String? url) {
  final u = (url ?? '').toLowerCase();
  if (u.contains('meet.google.com')) return 'meet';
  if (u.contains('teams.microsoft.com') || u.contains('teams.live.com')) return 'teams';
  if (RegExp(r'zoom\.(us|com)').hasMatch(u)) return 'zoom';
  if (u.contains('webex.com')) return 'webex';
  return 'other';
}

String meetingProviderOf(String? provider, String? url) {
  final p = (provider ?? '').trim().toLowerCase();
  return p.isNotEmpty && p != 'other' ? p : meetingProviderFromUrl(url);
}

/// `meet.google.com/abc-defg-hij` — no scheme, no long query.
String shortMeetingUrl(String url) {
  final x = Uri.tryParse(url.trim());
  if (x == null || x.host.isEmpty) {
    final s = url.replaceFirst(RegExp(r'^https?://'), '');
    return s.length > 40 ? s.substring(0, 40) : s;
  }
  var path = x.path;
  if (path.length > 28) path = '${path.substring(0, 26)}…';
  return '${x.host}${path == '/' ? '' : path}';
}

enum MeetingState { live, soon, later, ended }

/// Meeting timing against "now" in Thai wall time (activity times are wall clock).
({MeetingState state, int? minutes}) meetingTiming(dynamic startWall, dynamic endWall, {DateTime? now}) {
  final s = parseWall(startWall);
  if (s == null) return (state: MeetingState.later, minutes: null);
  final e = parseWall(endWall) ?? s.add(const Duration(hours: 1));
  final n = now ?? thaiNow();
  if (!n.isBefore(e)) return (state: MeetingState.ended, minutes: null);
  if (!n.isBefore(s)) return (state: MeetingState.live, minutes: (e.difference(n).inSeconds / 60).ceil());
  final until = (s.difference(n).inSeconds / 60).ceil();
  return (state: until <= 15 ? MeetingState.soon : MeetingState.later, minutes: until);
}

class MeetingJoinCard extends StatefulWidget {
  const MeetingJoinCard({super.key, required this.url, this.provider, this.start, this.end, this.now});

  final String url;
  final String? provider;
  final dynamic start;
  final dynamic end;

  /// Fixed "now" for tests / screenshots.
  final DateTime? now;

  @override
  State<MeetingJoinCard> createState() => _MeetingJoinCardState();
}

class _MeetingJoinCardState extends State<MeetingJoinCard> {
  Timer? _tick;
  bool _copied = false;
  Timer? _copiedOff;

  @override
  void initState() {
    super.initState();
    if (widget.now == null) _tick = Timer.periodic(const Duration(seconds: 30), (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _copiedOff?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.url));
    HapticFeedback.selectionClick();
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedOff?.cancel();
    _copiedOff = Timer(const Duration(milliseconds: 1600), () => mounted ? setState(() => _copied = false) : null);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(tr('คัดลอกลิงก์แล้ว'))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final provider = meetingProviderOf(widget.provider, widget.url);
    final name = kMeetingNames[provider] ?? tr('การประชุมออนไลน์');
    final t = meetingTiming(widget.start, widget.end, now: widget.now);
    final hot = t.state == MeetingState.live || t.state == MeetingState.soon;
    final ended = t.state == MeetingState.ended;
    final status = switch (t.state) {
      MeetingState.live => tr('กำลังประชุม'),
      MeetingState.soon => (t.minutes ?? 0) <= 0 ? tr('เริ่มแล้ว') : tr('เริ่มใน {n} นาที').replaceAll('{n}', '${t.minutes}'),
      MeetingState.ended => tr('การประชุมจบแล้ว'),
      MeetingState.later => null,
    };
    const green = Color(0xFF059669);
    final border = hot
        ? (dark ? const Color(0x6610B981) : const Color(0xFF6EE7B7))
        : (dark ? const Color(0xFF334155) : const Color(0xFFE2E8F0));
    final bg = hot
        ? (dark ? const Color(0x1A10B981) : const Color(0xFFECFDF5))
        : (dark ? const Color(0x99172033) : const Color(0xFFF8FAFC));
    final muted = dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Container(
      key: const ValueKey('meeting-join-card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16), border: Border.all(color: border)),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: dark ? const Color(0xFF0F172A) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: dark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            ),
            child: MeetingProviderLogo(provider: provider, size: 26),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(name, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: cs.onSurface)),
                    if (status != null)
                      Container(
                        key: const ValueKey('meeting-status'),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: hot ? green : (dark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          status,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: hot ? Colors.white : muted),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Semantics(
                  button: true,
                  label: tr('คัดลอกลิงก์'),
                  child: InkWell(
                    key: const ValueKey('meeting-copy'),
                    onTap: _copy,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              shortMeetingUrl(widget.url),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: muted),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(_copied ? NxI.check : NxI.copySimple, size: 14, color: _copied ? green : muted),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ended
              ? OutlinedButton(
                  key: const ValueKey('meeting-join'),
                  onPressed: () => nxLaunch(context, Uri.parse(widget.url)),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 44),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(tr('เข้าร่วม')),
                )
              : FilledButton(
                  key: const ValueKey('meeting-join'),
                  onPressed: () => nxLaunch(context, Uri.parse(widget.url)),
                  style: FilledButton.styleFrom(
                    backgroundColor: hot ? green : null,
                    side: hot ? const BorderSide(color: Color(0xFF047857)) : null,
                    minimumSize: const Size(64, 44),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(tr('เข้าร่วม')),
                ),
        ],
      ),
    );
  }
}

/// Provider logos drawn from the web's `MeetingProviderIcon` SVGs (24×24 box).
class MeetingProviderLogo extends StatelessWidget {
  const MeetingProviderLogo({super.key, required this.provider, this.size = 24});

  final String provider;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _LogoPainter(provider));
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.provider);
  final String provider;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    Paint p(int c, [double o = 1]) => Paint()..color = Color(c).withValues(alpha: o);
    Path poly(List<double> xy) {
      final path = Path()..moveTo(xy[0], xy[1]);
      for (var i = 2; i < xy.length; i += 2) {
        path.lineTo(xy[i], xy[i + 1]);
      }
      return path..close();
    }

    RRect rr(double l, double t, double r, double b, {double tl = 0, double tr = 0, double br = 0, double bl = 0}) =>
        RRect.fromLTRBAndCorners(l, t, r, b,
            topLeft: Radius.circular(tl), topRight: Radius.circular(tr), bottomRight: Radius.circular(br), bottomLeft: Radius.circular(bl));

    switch (provider) {
      case 'meet':
        canvas.drawRRect(rr(3, 6, 14, 18, tl: 2.2, bl: 2.2), p(0xFF00AC47));
        canvas.drawRRect(rr(3, 6, 8, 10, tl: 2.2), p(0xFF4285F4));
        canvas.drawRRect(rr(3, 14, 8, 18, bl: 2.2), p(0xFF0066DA));
        canvas.drawRect(const Rect.fromLTRB(11.8, 6, 14, 18), p(0xFF00832D));
        canvas.drawPath(poly([14, 10.2, 19.6, 6.1, 21, 6.8, 21, 17.2, 19.6, 17.9, 14, 13.8]), p(0xFF00AC47));
        canvas.drawRect(const Rect.fromLTRB(10, 6, 14, 10), p(0xFFFFBA00));
      case 'teams':
        canvas.drawCircle(const Offset(18.5, 6.5), 2.5, p(0xFF7B83EB));
        canvas.drawRRect(rr(15.5, 10, 22.5, 19.5, tr: 1, br: 3.5, bl: 3.5), p(0xFF7B83EB));
        canvas.drawCircle(const Offset(11.5, 5.5), 3, p(0xFF5059C9));
        canvas.drawRRect(rr(5, 9.5, 18, 21, tr: 1, br: 5, bl: 5), p(0xFF5059C9));
        canvas.drawRRect(RRect.fromLTRBR(1.5, 7, 12.5, 18, const Radius.circular(1.6)), p(0xFF4B53BC));
        canvas.drawRect(const Rect.fromLTRB(4.3, 9.6, 9.7, 10.8), p(0xFFFFFFFF));
        canvas.drawRect(const Rect.fromLTRB(6.4, 10.8, 7.6, 16.2), p(0xFFFFFFFF));
      case 'zoom':
        canvas.drawRRect(RRect.fromLTRBR(1, 1, 23, 23, const Radius.circular(6)), p(0xFF0B5CFF));
        canvas.drawRRect(rr(5.5, 7.5, 15, 16.5, tl: 1.1, tr: 2.2, br: 1.1, bl: 2.2), p(0xFFFFFFFF));
        canvas.drawPath(poly([15.8, 10.6, 18.3, 8.7, 19.2, 9.1, 19.2, 14.9, 18.3, 15.3, 15.8, 13.4]), p(0xFFFFFFFF));
      default:
        final c = provider == 'webex' ? 0xFF07C160 : 0xFF64748B;
        canvas.drawRRect(RRect.fromLTRBR(2, 6, 16, 18, const Radius.circular(3)), p(c));
        canvas.drawPath(poly([16, 10, 22, 6.5, 22, 17.5, 16, 14]), p(c, .75));
    }
  }

  @override
  bool shouldRepaint(_LogoPainter old) => old.provider != provider;
}
