import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../widgets/nx_icons.dart';

/// สถานที่ลงเวลา (NEXTX `/api/hr/attendance/places`) — punches outside every
/// office radius are allowed; the server flags them for HR (warn only).

const kAttendanceWarn = Color(0xFFF59E0B);
const kAttendanceOk = Color(0xFF16A34A);

double haversineMeters(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLng = rad(lng2 - lng1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

/// "35 ม." / "2.0 กม." (or m / km in English).
String formatMeters(num m) {
  final en = L10n.isEn;
  if (m < 1000) return '${m.round()} ${en ? 'm' : 'ม.'}';
  return '${(m / 1000).toStringAsFixed(m < 10000 ? 1 : 0)} ${en ? 'km' : 'กม.'}';
}

/// Nearest office (inside a radius wins), same rule as the server's checkLocation.
/// Returns `{place:{name,lat,lng,radius_m}, distance_m, inside}` or null.
Map<String, dynamic>? nearestAttendancePlace(List<Map<String, dynamic>> places, double lat, double lng) {
  Map<String, dynamic>? best;
  for (final p in places) {
    final la = (p['lat'] as num?)?.toDouble() ?? double.tryParse('${p['lat']}');
    final ln = (p['lng'] as num?)?.toDouble() ?? double.tryParse('${p['lng']}');
    final r = (p['radius_m'] as num?)?.toDouble() ?? double.tryParse('${p['radius_m']}') ?? 0;
    if (la == null || ln == null) continue;
    final d = haversineMeters(lat, lng, la, ln);
    final inside = d <= r;
    final bestInside = best?['inside'] == true;
    if (best == null || (inside && !bestInside) || (inside == bestInside && d < (best['distance_m'] as num))) {
      best = {'place': p, 'distance_m': d.round(), 'inside': inside};
    }
  }
  return best;
}

/// Pill: "อยู่ในพื้นที่ สำนักงานใหญ่ · 35 ม." (green) / "นอกพื้นที่ · 2.0 กม." (amber).
class AttendancePlacePill extends StatelessWidget {
  const AttendancePlacePill({super.key, required this.check});

  /// `{place:{name}, distance_m, inside}` (local check or the server's `location_check`).
  final Map<String, dynamic> check;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inside = check['inside'] == true;
    final color = inside ? kAttendanceOk : kAttendanceWarn;
    final place = check['place'] is Map ? '${(check['place'] as Map)['name'] ?? ''}' : '';
    final dist = formatMeters((check['distance_m'] as num?) ?? 0);
    return Container(
      key: const ValueKey('att-place-pill'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(inside ? NxI.mapPin : NxI.warningCircle, size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              inside ? tr('อยู่ในพื้นที่ $place · $dist') : tr('นอกพื้นที่ $place · $dist'),
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}
