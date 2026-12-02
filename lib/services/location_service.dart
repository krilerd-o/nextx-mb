import 'package:geolocator/geolocator.dart';

class GeoFix {
  const GeoFix({required this.latitude, required this.longitude, this.address, this.accuracy});
  final double latitude;
  final double longitude;
  final String? address;

  /// Horizontal accuracy in metres (null when the platform doesn't say).
  final double? accuracy;
}

/// Why no position could be found — so the screen can say what to do (open settings,
/// turn GPS on, try again) instead of one generic "not found".
enum LocationProblemKind { denied, deniedForever, serviceOff, timeout }

class LocationProblem extends StateError {
  LocationProblem(this.kind, String message) : super(message);
  final LocationProblemKind kind;
}

class LocationService {
  /// Fresh position. High accuracy first; indoors (no GPS fix in time) it falls back to a
  /// network fix, then to the phone's last known position if it is recent.
  Future<GeoFix> currentFix() async {
    const timeLimit = Duration(seconds: 12);
    await _ensureAllowed();
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: timeLimit),
      );
      return _fix(pos);
    } catch (_) {
      // Indoors: a network (Wi-Fi / cell) fix is usually there in a few seconds.
      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 8)),
        );
        return _fix(pos);
      } catch (_) {
        final last = await lastKnown(maxAge: const Duration(minutes: 15));
        if (last != null) return last;
        throw LocationProblem(LocationProblemKind.timeout, 'หาตำแหน่งไม่ทันเวลา ลองออกไปที่โล่งหรือเปิด Wi-Fi แล้วลองใหม่');
      }
    }
  }

  /// The phone's last known position (instant, may be a little old), or null. Never asks
  /// for permission — use it to show the map at once while [currentFix] runs.
  Future<GeoFix?> lastKnown({Duration maxAge = const Duration(hours: 6)}) async {
    try {
      final p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied || p == LocationPermission.deniedForever) return null;
      final pos = await Geolocator.getLastKnownPosition();
      if (pos == null) return null;
      if (DateTime.now().difference(pos.timestamp).abs() > maxAge) return null;
      return _fix(pos);
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureAllowed() async {
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw LocationProblem(LocationProblemKind.deniedForever, 'ไม่ได้รับสิทธิ์ตำแหน่ง — เปิดได้ที่การตั้งค่าแอป');
    }
    if (permission == LocationPermission.denied) {
      throw LocationProblem(LocationProblemKind.denied, 'ไม่ได้รับสิทธิ์ตำแหน่ง');
    }
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw LocationProblem(LocationProblemKind.serviceOff, 'กรุณาเปิด GPS');
    }
  }

  static GeoFix _fix(Position pos) =>
      GeoFix(latitude: pos.latitude, longitude: pos.longitude, accuracy: pos.accuracy > 0 ? pos.accuracy : null);
}
