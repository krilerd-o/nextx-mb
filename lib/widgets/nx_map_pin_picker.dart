import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart' as fm;
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:google_maps_flutter/google_maps_flutter.dart' as gm;
import 'package:latlong2/latlong.dart' as ll;

import '../core/i18n.dart';
import '../services/geo_address.dart';
import '../services/location_service.dart';
import 'nx_action_snack.dart';
import 'nx_icons.dart';
import 'nx_map_view.dart';

/// Opens the "ปักหมุดบนแผนที่" page; the chosen point, or null.
///
/// Full screen with a fixed pin in the middle: drag the map under it (or tap a spot) and
/// press "ใช้ตำแหน่งนี้". Google Maps where the phone has Google Play services, else
/// OpenStreetMap (Huawei / no-GMS) — both work the same way.
Future<({double lat, double lng})?> showNxMapPinPicker(
  BuildContext context, {
  double? lat,
  double? lng,
  String title = 'ปักหมุดบนแผนที่',
}) {
  return Navigator.of(context, rootNavigator: true).push<({double lat, double lng})>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => NxMapPinPicker(lat: lat, lng: lng, title: title),
    ),
  );
}

/// Map page with a centre pin. Returns `(lat:, lng:)` on "ใช้ตำแหน่งนี้". Shared by the
/// activity form, the address set of create / edit forms and job steps.
class NxMapPinPicker extends StatefulWidget {
  const NxMapPinPicker({super.key, this.lat, this.lng, this.title = 'ปักหมุดบนแผนที่'});
  final double? lat;
  final double? lng;
  final String title;

  @override
  State<NxMapPinPicker> createState() => _NxMapPinPickerState();
}

const _bangkok = (lat: 13.7563, lng: 100.5018);

class _NxMapPinPickerState extends State<NxMapPinPicker> {
  final _osm = fm.MapController();
  gm.GoogleMapController? _google;
  late final NxMapKind _kind = nxMapKind();

  /// Point under the centre pin.
  late ({double lat, double lng}) _center = widget.lat != null && widget.lng != null ? (lat: widget.lat!, lng: widget.lng!) : _bangkok;

  /// The user moved the map: GPS arriving later must not pull it away.
  bool _touched = false;

  /// Map still on the city-wide default (no pin given, no position yet).
  late bool _rough = widget.lat == null || widget.lng == null;
  bool _moving = false;
  bool _locating = false;
  String? _address;
  Timer? _addrTimer;

  @override
  void initState() {
    super.initState();
    _lookupAddress();
    if (_rough) _startLocating();
  }

  @override
  void dispose() {
    _addrTimer?.cancel();
    super.dispose();
  }

  /// No pin yet: the phone's last known position at once, then a fresh fix in the background.
  Future<void> _startLocating() async {
    final last = await LocationService().lastKnown();
    if (last != null && mounted && !_touched) _goTo(last.latitude, last.longitude);
    await _here(quiet: last != null);
  }

  Future<void> _here({bool quiet = false, bool fromButton = false}) async {
    if (fromButton) _touched = false;
    setState(() => _locating = true);
    try {
      final fix = await LocationService().currentFix();
      if (!mounted) return;
      if (!_touched || fromButton) _goTo(fix.latitude, fix.longitude);
    } on LocationProblem catch (e) {
      if (!mounted || (quiet && e.kind == LocationProblemKind.timeout)) return;
      _explain(e);
    } catch (_) {
      if (mounted && !quiet) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('หาตำแหน่งปัจจุบันไม่ได้ — เลื่อนแผนที่ไปยังจุดที่ต้องการได้เลย'))));
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Says why and offers the fix (settings / GPS / try again).
  void _explain(LocationProblem e) {
    switch (e.kind) {
      case LocationProblemKind.deniedForever:
        showNxActionSnack(context, text: tr(e.message), actionLabel: 'ตั้งค่า', onAction: Geolocator.openAppSettings);
      case LocationProblemKind.serviceOff:
        showNxActionSnack(context, text: tr('GPS ปิดอยู่'), actionLabel: 'เปิด GPS', onAction: Geolocator.openLocationSettings);
      case LocationProblemKind.denied:
        showNxActionSnack(context, text: tr(e.message), actionLabel: 'ขออีกครั้ง', onAction: () => _here(fromButton: true));
      case LocationProblemKind.timeout:
        showNxActionSnack(context, text: tr('หาตำแหน่งไม่ทันเวลา — เลื่อนแผนที่ไปจุดที่ต้องการได้'), actionLabel: 'ลองใหม่', onAction: () => _here(fromButton: true));
    }
  }

  void _goTo(double lat, double lng, {double zoom = 17}) {
    setState(() {
      _center = (lat: lat, lng: lng);
      _rough = false;
    });
    try {
      switch (_kind) {
        case NxMapKind.google:
          _google?.animateCamera(gm.CameraUpdate.newLatLngZoom(gm.LatLng(lat, lng), zoom));
        case NxMapKind.osm:
          _osm.move(ll.LatLng(lat, lng), zoom);
        case NxMapKind.card:
          break;
      }
    } catch (_) {
      // Map not ready yet: it opens on _center anyway.
    }
    _lookupAddress();
  }

  void _moved(double lat, double lng, {required bool byUser}) {
    if (byUser) {
      _touched = true;
      _rough = false;
    }
    _center = (lat: lat, lng: lng);
    if (!_moving) setState(() => _moving = true);
  }

  void _settled() {
    if (!mounted) return;
    setState(() => _moving = false);
    _lookupAddress();
  }

  /// Place name under the pin (phone geocoder; coordinates when it can't tell).
  void _lookupAddress() {
    _addrTimer?.cancel();
    _addrTimer = Timer(const Duration(milliseconds: 500), () async {
      final c = _center;
      final a = await GeoAddress.lookup(c.lat, c.lng, timeout: const Duration(seconds: 4));
      if (mounted && c == _center) setState(() => _address = a);
    });
  }

  Widget _map(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final zoom = _rough ? 11.0 : 17.0;
    switch (_kind) {
      case NxMapKind.google:
        return gm.GoogleMap(
          key: const ValueKey('pin-map-google'),
          initialCameraPosition: gm.CameraPosition(target: gm.LatLng(_center.lat, _center.lng), zoom: zoom),
          onMapCreated: (c) => _google = c,
          myLocationEnabled: true,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          mapToolbarEnabled: false,
          compassEnabled: false,
          onCameraMoveStarted: () => _touched = true,
          onCameraMove: (p) => _moved(p.target.latitude, p.target.longitude, byUser: true),
          onCameraIdle: _settled,
          onTap: (p) => _goTo(p.latitude, p.longitude, zoom: 17),
        );
      case NxMapKind.osm:
        return fm.FlutterMap(
          key: const ValueKey('pin-map-osm'),
          mapController: _osm,
          options: fm.MapOptions(
            initialCenter: ll.LatLng(_center.lat, _center.lng),
            initialZoom: zoom,
            maxZoom: 19,
            interactionOptions: const fm.InteractionOptions(flags: fm.InteractiveFlag.all & ~fm.InteractiveFlag.rotate),
            onPositionChanged: (cam, hasGesture) => _moved(cam.center.latitude, cam.center.longitude, byUser: hasGesture),
            onMapEvent: (e) {
              if (e is fm.MapEventMoveEnd || e is fm.MapEventFlingAnimationEnd || e is fm.MapEventDoubleTapZoomEnd) _settled();
            },
            onTap: (_, p) => _goTo(p.latitude, p.longitude, zoom: _osm.camera.zoom < 15 ? 17 : _osm.camera.zoom),
          ),
          children: [
            nxOsmTileLayer(),
            // OpenStreetMap licence: attribution must stay visible.
            const fm.SimpleAttributionWidget(source: Text('© OpenStreetMap contributors')),
          ],
        );
      case NxMapKind.card:
        return ColoredBox(
          key: const ValueKey('pin-map-card'),
          color: cs.surfaceContainerHighest,
          child: Center(child: Text('${_center.lat.toStringAsFixed(5)}, ${_center.lng.toStringAsFixed(5)}')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final coords = '${_center.lat.toStringAsFixed(5)}, ${_center.lng.toStringAsFixed(5)}';
    return Scaffold(
      appBar: AppBar(title: Text(tr(widget.title))),
      body: Stack(children: [
        Positioned.fill(child: _map(context)),
        // Fixed centre pin: lifts while the map moves, its tip marks the point.
        IgnorePointer(
          child: Center(
            child: AnimatedSlide(
              duration: const Duration(milliseconds: 150),
              offset: Offset(0, _moving ? -0.62 : -0.5),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(NxI.mapPin, key: const ValueKey('pin-center'), size: 48, color: cs.error, shadows: const [Shadow(blurRadius: 8, color: Color(0x66000000))]),
              ]),
            ),
          ),
        ),
        IgnorePointer(
          child: Center(
            child: Container(width: 6, height: 6, decoration: BoxDecoration(color: cs.error.withValues(alpha: 0.6), shape: BoxShape.circle)),
          ),
        ),
        // My position.
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.small(
            key: const ValueKey('pin-here'),
            heroTag: null,
            tooltip: tr('ใช้ตำแหน่งปัจจุบัน'),
            backgroundColor: cs.surface,
            foregroundColor: cs.primary,
            onPressed: _locating
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    _here(fromButton: true);
                  },
            child: _locating
                ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary))
                : const Icon(NxI.crosshair),
          ),
        ),
        if (_rough && _locating)
          Positioned(
            top: 12,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(color: cs.inverseSurface.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(18)),
                child: Text(tr('กำลังหาตำแหน่งของคุณ… เลื่อนแผนที่เองได้เลย'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onInverseSurface)),
              ),
            ),
          ),
      ]),
      bottomNavigationBar: Material(
        color: cs.surface,
        elevation: 8,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(NxI.mapPin, size: 18, color: cs.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      _moving ? tr('กำลังเลื่อน…') : (_address?.split('\n').first ?? tr('ตำแหน่งที่เลือก')),
                      key: const ValueKey('pin-address'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(coords, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
              ]),
              const SizedBox(height: 4),
              Text(tr('เลื่อนแผนที่ให้หมุดอยู่ตรงจุดที่ต้องการ หรือแตะบนแผนที่'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 10),
              FilledButton.icon(
                key: const ValueKey('pin-done'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                onPressed: () {
                  HapticFeedback.mediumImpact();
                  Navigator.of(context).pop((lat: _center.lat, lng: _center.lng));
                },
                icon: const Icon(NxI.check, size: 18),
                label: Text(tr('ใช้ตำแหน่งนี้')),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
