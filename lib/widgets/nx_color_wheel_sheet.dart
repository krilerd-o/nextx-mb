import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_config.dart';
import '../core/i18n.dart';
import 'nx_icons.dart';

/// Suggested colours under the wheel (after the user's recent ones).
const List<String> kNxSuggestedAccentHex = [
  '#16137E', '#0253CD', '#0EA5E9', '#0D9488', '#16A34A', '#CA8A04',
  '#EA580C', '#DC2626', '#DB2777', '#7C3AED', '#475569', '#111827',
];

/// Dark or white text, whichever reads on [c].
Color nxOnColor(Color c) => c.computeLuminance() > 0.4 ? const Color(0xFF111827) : Colors.white;

/// Custom theme colour: hue/saturation wheel, brightness, HEX and RGB, recent
/// colours and a live preview. Returns the colour to apply, or null.
Future<Color?> showNxColorWheelSheet(BuildContext context, {required Color initial, List<String> recent = const []}) {
  return showModalBottomSheet<Color>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => NxColorWheelSheet(initial: initial, recent: recent),
  );
}

class NxColorWheelSheet extends StatefulWidget {
  const NxColorWheelSheet({super.key, required this.initial, this.recent = const []});
  final Color initial;
  final List<String> recent;

  @override
  State<NxColorWheelSheet> createState() => _NxColorWheelSheetState();
}

class _NxColorWheelSheetState extends State<NxColorWheelSheet> {
  late HSVColor _hsv;
  final _hex = TextEditingController();
  final _r = TextEditingController();
  final _g = TextEditingController();
  final _b = TextEditingController();
  bool _hexInvalid = false;

  Color get _color => _hsv.toColor();

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initial.withAlpha(0xFF));
    _syncFields();
  }

  @override
  void dispose() {
    _hex.dispose();
    _r.dispose();
    _g.dispose();
    _b.dispose();
    super.dispose();
  }

  void _syncFields({bool hex = true}) {
    final c = _color;
    if (hex) _hex.text = nxColorHex(c);
    _r.text = '${(c.r * 255).round()}';
    _g.text = '${(c.g * 255).round()}';
    _b.text = '${(c.b * 255).round()}';
    _hexInvalid = false;
  }

  void _setHsv(HSVColor v) => setState(() {
        _hsv = v;
        _syncFields();
      });

  void _setColor(Color c, {bool hex = true}) => setState(() {
        _hsv = HSVColor.fromColor(c);
        _syncFields(hex: hex);
      });

  void _pick(Offset local, double size) {
    final r = size / 2;
    final d = local - Offset(r, r);
    final dist = math.min(r, d.distance);
    final hue = (math.atan2(d.dy, d.dx) * 180 / math.pi + 360) % 360;
    _setHsv(HSVColor.fromAHSV(1, hue, dist / r, _hsv.value < 0.08 ? 1 : _hsv.value));
  }

  void _rgbChanged() {
    int v(TextEditingController c) => (int.tryParse(c.text) ?? 0).clamp(0, 255);
    final c = Color.fromARGB(255, v(_r), v(_g), v(_b));
    setState(() {
      _hsv = HSVColor.fromColor(c);
      _hex.text = nxColorHex(c);
      _hexInvalid = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = _color;
    final on = nxOnColor(c);
    final chips = <String>[
      ...widget.recent,
      ...kNxSuggestedAccentHex.where((h) => !widget.recent.contains(h)),
    ].take(12).toList();
    const wheel = 232.0;
    final markerR = wheel / 2 * _hsv.saturation;
    final markerA = _hsv.hue * math.pi / 180;
    final fullHue = HSVColor.fromAHSV(1, _hsv.hue, _hsv.saturation, 1).toColor();

    InputDecoration deco(String label) => InputDecoration(
          labelText: label,
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        key: const ValueKey('nx-color-wheel-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('สีธีมกำหนดเอง'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(tr('ลากบนวงล้อ หรือพิมพ์รหัส HEX'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 14),
            Center(
              child: Semantics(
                label: tr('วงล้อสี'),
                value: nxColorHex(c),
                child: GestureDetector(
                  key: const ValueKey('nx-color-wheel'),
                  onPanDown: (d) => _pick(d.localPosition, wheel),
                  onPanUpdate: (d) => _pick(d.localPosition, wheel),
                  child: SizedBox(
                    width: wheel,
                    height: wheel,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        const Positioned.fill(child: CustomPaint(painter: _WheelPainter())),
                        // Brightness: darken the whole wheel.
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: 1 - _hsv.value)),
                          ),
                        ),
                        Positioned(
                          left: wheel / 2 + markerR * math.cos(markerA) - 13,
                          top: wheel / 2 + markerR * math.sin(markerA) - 13,
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: c,
                              border: Border.all(color: Colors.white, width: 3),
                              boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 6, offset: Offset(0, 2))],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Text(tr('ความสว่าง'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                const Spacer(),
                Text('${(_hsv.value * 100).round()}%', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              height: 28,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                gradient: LinearGradient(colors: [Colors.black, fullHue]),
              ),
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 0,
                  activeTrackColor: Colors.transparent,
                  inactiveTrackColor: Colors.transparent,
                  thumbColor: Colors.white,
                  overlayShape: SliderComponentShape.noOverlay,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 11, elevation: 3),
                ),
                child: Slider(
                  key: const ValueKey('nx-color-brightness'),
                  value: _hsv.value,
                  onChanged: (v) => _setHsv(_hsv.withValue(v)),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  flex: 7,
                  child: TextField(
                    key: const ValueKey('nx-color-hex'),
                    controller: _hex,
                    maxLength: 7,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]'))],
                    style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()], letterSpacing: 0.5),
                    decoration: deco('HEX').copyWith(counterText: '', errorText: _hexInvalid ? tr('รหัสสีไม่ถูกต้อง') : null),
                    onChanged: (v) {
                      final p = nxParseHex(v);
                      if (p != null && v.replaceFirst('#', '').length == 6) {
                        _setColor(p, hex: false);
                      } else {
                        setState(() => _hexInvalid = false);
                      }
                    },
                    onSubmitted: (v) {
                      final p = nxParseHex(v);
                      if (p == null) {
                        setState(() => _hexInvalid = true);
                        return;
                      }
                      Navigator.of(context).pop(p);
                    },
                  ),
                ),
                for (final e in [('R', _r), ('G', _g), ('B', _b)]) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 4,
                    child: TextField(
                      key: ValueKey('nx-color-${e.$1.toLowerCase()}'),
                      controller: e.$2,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                      decoration: deco(e.$1),
                      onChanged: (_) => _rgbChanged(),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            Text(tr(widget.recent.isEmpty ? 'สีแนะนำ' : 'ล่าสุด และแนะนำ'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final h in chips)
                  GestureDetector(
                    key: ValueKey('nx-color-chip-$h'),
                    onTap: () => _setColor(nxParseHex(h)!),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: nxParseHex(h),
                        border: Border.all(color: nxColorHex(c) == h ? cs.onSurface : Colors.transparent, width: 2),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            // Preview as it will look in the app.
            Container(
              key: const ValueKey('nx-color-preview'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(10)),
                    child: Text(tr('ปุ่มหลัก'), style: TextStyle(color: on, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
                    child: Text(tr('ป้ายกำกับ'), style: TextStyle(color: c, fontWeight: FontWeight.w600, fontSize: 12)),
                  ),
                  const Spacer(),
                  Text(nxColorHex(c), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                    child: Text(tr('ยกเลิก')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    key: const ValueKey('nx-color-apply'),
                    onPressed: () => Navigator.of(context).pop(c),
                    style: FilledButton.styleFrom(
                      backgroundColor: c,
                      foregroundColor: on,
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: Icon(NxI.check, size: 18, color: on),
                    label: Text(tr('ใช้สีนี้')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Hue around the circle, saturation from the centre (white) to the edge.
class _WheelPainter extends CustomPainter {
  const _WheelPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = rect.center;
    final r = size.shortestSide / 2;
    final hues = [for (var h = 0; h <= 360; h += 30) HSVColor.fromAHSV(1, h % 360.0, 1, 1).toColor()];
    canvas.drawCircle(center, r, Paint()..shader = SweepGradient(colors: hues).createShader(rect));
    canvas.drawCircle(
      center,
      r,
      Paint()..shader = const RadialGradient(colors: [Colors.white, Color(0x00FFFFFF)]).createShader(rect),
    );
    canvas.drawCircle(center, r - 0.5, Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0x1A000000));
  }

  @override
  bool shouldRepaint(covariant _WheelPainter oldDelegate) => false;
}
