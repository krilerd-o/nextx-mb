// เมนู "ระบบอื่น" (ตารางไอคอนแบบ Google) — ข้อมูลชุดเดียวกับเว็บ
// backend: NEXTX backend/src/routes/appLauncher.js (GET /api/app-launcher)
import 'package:flutter/material.dart';

class AppLauncherItem {
  const AppLauncherItem({
    required this.id,
    required this.scope,
    required this.name,
    required this.url,
    required this.openMode,
    required this.style,
    this.hasImage = false,
    this.rev = '',
    this.hidden = false,
  });

  final int id;

  /// 'company' (แอดมินจัดการ ทุกคนเห็น) | 'personal' (ของฉัน)
  final String scope;
  final String name;
  final String url;

  /// 'same' (เปิดในแอป) | 'new_tab' (เปิดเบราว์เซอร์)
  final String openMode;
  final Map<String, dynamic> style;
  final bool hasImage;
  final String rev;
  final bool hidden;

  bool get isCompany => scope == 'company';
  bool get opensInApp => openMode == 'same';
  String get styleType => '${style['type'] ?? ''}';

  static AppLauncherItem? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = int.tryParse('${raw['id']}');
    if (id == null) return null;
    final st = raw['style'];
    return AppLauncherItem(
      id: id,
      scope: '${raw['scope']}' == 'company' ? 'company' : 'personal',
      name: '${raw['name'] ?? ''}',
      url: '${raw['url'] ?? ''}',
      openMode: '${raw['open_mode']}' == 'same' ? 'same' : 'new_tab',
      style: st is Map ? Map<String, dynamic>.from(st) : <String, dynamic>{},
      hasImage: raw['has_image'] == true,
      rev: '${raw['rev'] ?? ''}',
      hidden: raw['hidden'] == true,
    );
  }

  AppLauncherItem copyWith({bool? hidden}) => AppLauncherItem(
        id: id,
        scope: scope,
        name: name,
        url: url,
        openMode: openMode,
        style: style,
        hasImage: hasImage,
        rev: rev,
        hidden: hidden ?? this.hidden,
      );
}

class AppLauncherData {
  const AppLauncherData({required this.items, required this.canManage, this.recent = const []});
  final List<AppLauncherItem> items;
  final bool canManage;

  /// id ที่เปิดล่าสุด (ล่าสุดก่อน) — จาก backend `recent`
  final List<int> recent;

  AppLauncherData copyWith({List<AppLauncherItem>? items, List<int>? recent}) =>
      AppLauncherData(items: items ?? this.items, canManage: canManage, recent: recent ?? this.recent);

  /// แอปที่ใช้ล่าสุด (ไม่รวมที่ซ่อน / ถูกลบ)
  List<AppLauncherItem> recentItems({int max = kLauncherRecentMax}) {
    final byId = {for (final i in items) if (!i.hidden) i.id: i};
    final out = <AppLauncherItem>[];
    for (final id in recent) {
      final it = byId[id];
      if (it != null && !out.contains(it)) out.add(it);
      if (out.length >= max) break;
    }
    return out;
  }

  List<AppLauncherItem> get visible => items.where((i) => !i.hidden).toList();
  List<AppLauncherItem> get hiddenItems => items.where((i) => i.hidden).toList();

  static AppLauncherData fromJson(Map<String, dynamic> j) {
    final raw = j['items'];
    return AppLauncherData(
      items: raw is List ? raw.map(AppLauncherItem.fromJson).whereType<AppLauncherItem>().toList() : const [],
      canManage: j['can_manage'] == true,
      recent: j['recent'] is List ? (j['recent'] as List).map((e) => int.tryParse('$e') ?? 0).where((e) => e > 0).toList() : const [],
    );
  }

  bool canEdit(AppLauncherItem item) => !item.isCompany || canManage;
}

/// ช่องลิงก์: เติม https:// ให้, รับเฉพาะ http(s); คืน '' ถ้าใช้ไม่ได้
String normalizeLauncherUrl(String input) {
  var s = input.trim();
  if (s.isEmpty || RegExp(r'[\s<>"]').hasMatch(s)) return '';
  if (!RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false).hasMatch(s)) s = 'https://${s.replaceFirst(RegExp(r'^/+'), '')}';
  final u = Uri.tryParse(s);
  if (u == null || (u.scheme != 'http' && u.scheme != 'https') || u.host.isEmpty || u.userInfo.isNotEmpty) return '';
  if (s.length > 2000) return '';
  return u.path.isEmpty && u.query.isEmpty && u.fragment.isEmpty ? '$s/' : s;
}

String launcherHost(String url) => Uri.tryParse(url)?.host ?? '';

String launcherInitial(String name) {
  final t = name.trim();
  if (t.isEmpty) return '?';
  return String.fromCharCode(t.runes.first).toUpperCase();
}

/// ลำดับเต็มหลังย้าย (แสดงก่อน แล้วซ่อนต่อท้าย) — newIndex = ตำแหน่งสุดท้ายหลังเอาตัวที่ย้ายออก (onReorderItem)
List<int> launcherOrderAfterMove(List<AppLauncherItem> visible, List<AppLauncherItem> hidden, int oldIndex, int newIndex) {
  final ids = visible.map((i) => i.id).toList();
  final moved = ids.removeAt(oldIndex);
  ids.insert(newIndex.clamp(0, ids.length), moved);
  return [...ids, ...hidden.map((i) => i.id)];
}

Color? hexColor(dynamic v) {
  final s = '$v';
  if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(s)) return null;
  return Color(int.parse('FF${s.substring(1)}', radix: 16));
}

String colorHex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// ชุดสีพื้นเดียวกับเว็บ (AppLauncherItemDialog / menuAppIconStyle.js)
const List<List<String>> kLauncherColorPresets = [
  ['#2563eb', '#06b6d4'],
  ['#7c3aed', '#c026d3'],
  ['#4f46e5', '#7c3aed'],
  ['#059669', '#84cc16'],
  ['#0f766e', '#4f46e5'],
  ['#f59e0b', '#ef4444'],
  ['#e11d48', '#9333ea'],
  ['#db2777', '#f97316'],
  ['#0f172a', '#475569'],
  ['#ffffff', '#e2e8f0'],
  ['#fde68a', '#fca5a5'],
];

/// แถว "ใช้ล่าสุด" แสดงเมื่อมีแอปที่ไม่ได้ซ่อนตั้งแต่เท่านี้ (เหมือนเว็บ)
const kLauncherRecentFrom = 6;
const kLauncherRecentMax = 4;

/// ไอคอนยังเป็นค่าเริ่มต้น → ดึงไอคอนเว็บให้อัตโนมัติได้
bool isDefaultLauncherStyle(Map<String, dynamic> style, {bool hasImage = false}) {
  if (hasImage) return false;
  final bg = style['bg'] is Map ? style['bg'] as Map : const {};
  final d = kLauncherDefaultStyle['bg'] as Map;
  return style['type'] == 'lucide' && style['lucide'] == kLauncherDefaultStyle['lucide'] && bg['from'] == d['from'] && bg['to'] == d['to'] && bg['mode'] == d['mode'];
}

const Map<String, dynamic> kLauncherDefaultStyle = {
  'type': 'lucide',
  'lucide': 'Globe',
  'bg': {'mode': 'gradient', 'from': '#2563eb', 'to': '#06b6d4'},
  'fg': '#ffffff',
  'shape': 'rounded',
  'logo': false,
};

/// สีสัญลักษณ์ที่อ่านออกบนพื้น (เหมือนเว็บ readableOn)
String readableOn(String hex) {
  final c = hexColor(hex);
  if (c == null) return '#ffffff';
  final l = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b;
  return l > 0.6 ? '#0f172a' : '#ffffff';
}
