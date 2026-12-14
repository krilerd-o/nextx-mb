import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/entity_display.dart' show userDisplayName;
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_attachments.dart' show openNxImageViewer;
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_media.dart' show openNxVideoPlayer;
import '../../widgets/nx_search_field.dart';
import '../chat/room/chat_attachments.dart' show ChatNetworkImage;
import '../chat/room/chat_file_viewer.dart' show openChatFile;
import '../files/files_home_screen.dart' show formatBytes;

/// The file kinds the server filters by (`GET /api/chat/files?kind=`), web Files page order.
const campFileKinds = ['all', 'image', 'video', 'pdf', 'doc', 'sheet', 'slide', 'archive', 'audio', 'other'];

const _kindLabel = {
  'all': 'ทั้งหมด',
  'image': 'รูปภาพ',
  'video': 'วิดีโอ',
  'pdf': 'PDF',
  'doc': 'เอกสาร',
  'sheet': 'ตาราง',
  'slide': 'สไลด์',
  'archive': 'ไฟล์บีบอัด',
  'audio': 'เสียง',
  'other': 'อื่น ๆ',
};

IconData campFileIcon(String kind) => switch (kind) {
  'image' => NxI.image,
  'video' => NxI.videoCamera,
  'pdf' => NxI.filePdf,
  'doc' => NxI.fileText,
  'sheet' => NxI.fileXls,
  'slide' => NxI.linkSlides,
  'archive' => NxI.fileZip,
  'audio' => NxI.speakerHigh,
  _ => NxI.file,
};

Color campFileColor(String kind) => switch (kind) {
  'image' => const Color(0xFF0EA5E9),
  'video' => const Color(0xFF8B5CF6),
  'pdf' => const Color(0xFFE5484D),
  'doc' => const Color(0xFF2563EB),
  'sheet' => const Color(0xFF16A34A),
  'slide' => const Color(0xFFF59E0B),
  'archive' => const Color(0xFF78716C),
  'audio' => const Color(0xFFDB2777),
  _ => const Color(0xFF64748B),
};

/// Filters of the Files screen; [range] is any / today / 7d / 30d / custom.
class CampFilesFilter {
  const CampFilesFilter({this.q = '', this.kind = 'all', this.roomId, this.userId, this.mine = false, this.range = 'any', this.from, this.to, this.sort = 'new'});
  final String q;
  final String kind;
  final String? roomId;
  final String? userId;
  final bool mine;
  final String range;
  final DateTime? from;
  final DateTime? to;
  final String sort;

  CampFilesFilter copy({String? q, String? kind, Object? roomId = _keep, Object? userId = _keep, bool? mine, String? range, Object? from = _keep, Object? to = _keep, String? sort}) =>
      CampFilesFilter(
        q: q ?? this.q,
        kind: kind ?? this.kind,
        roomId: roomId == _keep ? this.roomId : roomId as String?,
        userId: userId == _keep ? this.userId : userId as String?,
        mine: mine ?? this.mine,
        range: range ?? this.range,
        from: from == _keep ? this.from : from as DateTime?,
        to: to == _keep ? this.to : to as DateTime?,
        sort: sort ?? this.sort,
      );

  bool get isDefault => q.isEmpty && kind == 'all' && userId == null && !mine && range == 'any' && sort == 'new';

  /// `from` / `to` sent to the server (ISO, start of day .. end of day) for the chosen range.
  ({String? from, String? to}) dates(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    String iso(DateTime d) => d.toUtc().toIso8601String();
    return switch (range) {
      'today' => (from: iso(today), to: null),
      '7d' => (from: iso(today.subtract(const Duration(days: 6))), to: null),
      '30d' => (from: iso(today.subtract(const Duration(days: 29))), to: null),
      'custom' => (from: from == null ? null : iso(from!), to: to == null ? null : iso(DateTime(to!.year, to!.month, to!.day, 23, 59, 59))),
      _ => (from: null, to: null),
    };
  }
}

const _keep = Object();

/// Files across my conversations (web Files page): name search, type chips, room, sender, date range,
/// mine, sort, paging. With [roomId] it is one room's files (room info tab) and the room filter hides.
class CampFilesScreen extends StatefulWidget {
  const CampFilesScreen({super.key, this.rooms = const [], this.roomId, this.embedded = false, this.onOpenMessage});
  final List<Map<String, dynamic>> rooms;
  final String? roomId;
  final bool embedded;
  final void Function(Map<String, dynamic> file)? onOpenMessage;

  @override
  State<CampFilesScreen> createState() => _CampFilesScreenState();
}

class _CampFilesScreenState extends State<CampFilesScreen> {
  late CampFilesFilter _f = CampFilesFilter(roomId: widget.roomId);
  final _q = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  var _list = <Map<String, dynamic>>[];
  String? _cursor;
  int _total = 0;
  var _loading = true;
  var _more = false;
  Object? _error;
  var _seq = 0;
  Map<String, Map<String, dynamic>> _users = {};

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _loadMore();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      _api.getUsersCached().then((u) {
        if (mounted) setState(() => _users = {for (final x in u) '${x['id']}': x});
      }).catchError((_) {});
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = _f.dates(DateTime.now());
      final out = await _api.listChatFiles(roomId: _f.roomId, userId: _f.userId, mine: _f.mine, kind: _f.kind, q: _f.q, from: d.from, to: d.to, sort: _f.sort);
      if (!mounted || seq != _seq) return;
      setState(() {
        _list = [for (final x in (out['list'] is List ? out['list'] as List : const [])) if (x is Map) Map<String, dynamic>.from(x)];
        _cursor = out['next_cursor']?.toString();
        _total = (out['total'] as num?)?.toInt() ?? _list.length;
        _loading = false;
      });
    } catch (e) {
      if (mounted && seq == _seq) setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_more || _loading || _cursor == null) return;
    final seq = _seq;
    setState(() => _more = true);
    try {
      final d = _f.dates(DateTime.now());
      final out = await _api.listChatFiles(roomId: _f.roomId, userId: _f.userId, mine: _f.mine, kind: _f.kind, q: _f.q, from: d.from, to: d.to, sort: _f.sort, cursor: _cursor);
      if (!mounted || seq != _seq) return;
      setState(() {
        _list = [..._list, for (final x in (out['list'] is List ? out['list'] as List : const [])) if (x is Map) Map<String, dynamic>.from(x)];
        _cursor = out['next_cursor']?.toString();
        _more = false;
      });
    } catch (_) {
      if (mounted) setState(() => _more = false);
    }
  }

  void _set(CampFilesFilter f) {
    setState(() => _f = f);
    _load();
  }

  String _roomName(String? id) {
    for (final r in widget.rooms) {
      if ('${r['id']}' == id) return chatRoomTitle(r);
    }
    return '';
  }

  String _userName(String? id) {
    final u = _users[id];
    return u == null ? '' : userDisplayName(u);
  }

  Future<String?> _pick(String title, List<(String, String)> options, String? current) => showAppBottomSheet<String>(
    context: context,
    title: title,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (id, label) in options)
          ListTile(
            key: ValueKey('camp-files-opt-$id'),
            contentPadding: EdgeInsets.zero,
            title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: id == (current ?? '') ? const Icon(NxI.check) : null,
            onTap: () => Navigator.pop(context, id),
          ),
      ],
    ),
  );

  Future<void> _pickRoom() async {
    final id = await _pick(tr('ห้อง'), [('', tr('ทุกห้อง')), for (final r in widget.rooms) ('${r['id']}', chatRoomTitle(r))], _f.roomId);
    if (id != null) _set(_f.copy(roomId: id.isEmpty ? null : id));
  }

  Future<void> _pickSender() async {
    final people = _users.values.toList()..sort((a, b) => userDisplayName(a).compareTo(userDisplayName(b)));
    final id = await _pick(tr('ผู้ส่ง'), [('', tr('ทุกคน')), for (final u in people) ('${u['id']}', userDisplayName(u))], _f.userId);
    if (id != null) _set(_f.copy(userId: id.isEmpty ? null : id, mine: false));
  }

  Future<void> _pickRange() async {
    final id = await _pick(tr('ช่วงเวลา'), [('any', tr('ทุกช่วงเวลา')), ('today', tr('วันนี้')), ('7d', tr('7 วันล่าสุด')), ('30d', tr('30 วันล่าสุด')), ('custom', tr('กำหนดเอง…'))], _f.range);
    if (id == null || !mounted) return;
    if (id != 'custom') return _set(_f.copy(range: id));
    final now = DateTime.now();
    final r = await showDateRangePicker(context: context, firstDate: DateTime(now.year - 5), lastDate: now, initialDateRange: _f.from == null ? null : DateTimeRange(start: _f.from!, end: _f.to ?? now));
    if (r != null) _set(_f.copy(range: 'custom', from: r.start, to: r.end));
  }

  Future<void> _pickSort() async {
    final id = await _pick(tr('เรียงตาม'), [('new', tr('ใหม่สุด')), ('old', tr('เก่าสุด')), ('name', tr('ชื่อไฟล์')), ('size', tr('ขนาดใหญ่สุด'))], _f.sort);
    if (id != null) _set(_f.copy(sort: id));
  }

  String get _rangeLabel => switch (_f.range) {
    'today' => tr('วันนี้'),
    '7d' => tr('7 วันล่าสุด'),
    '30d' => tr('30 วันล่าสุด'),
    'custom' => '${_f.from == null ? '' : MaterialLocalizations.of(context).formatShortDate(_f.from!)} – ${_f.to == null ? '' : MaterialLocalizations.of(context).formatShortDate(_f.to!)}',
    _ => tr('ช่วงเวลา'),
  };

  String get _sortLabel => switch (_f.sort) {
    'old' => tr('เก่าสุด'),
    'name' => tr('ชื่อไฟล์'),
    'size' => tr('ขนาดใหญ่สุด'),
    _ => tr('ใหม่สุด'),
  };

  Future<void> _open(Map<String, dynamic> f) async {
    final url = _api.chatFileUrl(f['file_path']?.toString());
    final name = '${f['file_name'] ?? ''}';
    final kind = '${f['kind'] ?? ''}';
    if (kind == 'image') {
      final images = [for (final x in _list) if (x['kind'] == 'image') x];
      return openNxImageViewer(context, [for (final x in images) _api.chatFileUrl(x['file_path']?.toString())], images.indexOf(f), names: [for (final x in images) '${x['file_name'] ?? ''}']);
    }
    if (kind == 'video') return openNxVideoPlayer(context, url, name: name);
    return openChatFile(context, url: url, name: name, mime: f['mime_type']?.toString());
  }

  Widget _chip(String key, String label, {bool active = false, IconData? icon, VoidCallback? onTap}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InputChip(
        key: ValueKey(key),
        avatar: icon == null ? null : Icon(icon, size: 16),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        selected: active,
        showCheckmark: false,
        selectedColor: cs.primaryContainer,
        onPressed: onTap,
        deleteIcon: const Icon(NxI.caretDown, size: 14),
        onDeleted: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final body = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: NxSearchField(
            key: const ValueKey('camp-files-q'),
            controller: _q,
            hint: tr('ค้นหาชื่อไฟล์'),
            onChanged: (v) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 300), () => _set(_f.copy(q: v.trim())));
            },
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            key: const ValueKey('camp-files-kinds'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final k in campFileKinds)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: ValueKey('camp-files-kind-$k'),
                    avatar: k == 'all' ? null : Icon(campFileIcon(k), size: 16, color: campFileColor(k)),
                    label: Text(tr(_kindLabel[k]!)),
                    selected: _f.kind == k,
                    showCheckmark: false,
                    onSelected: (_) => _set(_f.copy(kind: k)),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              if (widget.roomId == null)
                _chip('camp-files-room', _f.roomId == null ? tr('ห้อง') : _roomName(_f.roomId), active: _f.roomId != null, icon: NxI.hash, onTap: _pickRoom),
              _chip('camp-files-sender', _f.userId == null ? tr('ผู้ส่ง') : _userName(_f.userId), active: _f.userId != null, icon: NxI.user, onTap: _pickSender),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  key: const ValueKey('camp-files-mine'),
                  label: Text(tr('ของฉัน')),
                  selected: _f.mine,
                  onSelected: (v) => _set(_f.copy(mine: v, userId: null)),
                ),
              ),
              _chip('camp-files-range', _rangeLabel, active: _f.range != 'any', icon: NxI.calendarBlank, onTap: _pickRange),
              _chip('camp-files-sort', _sortLabel, active: _f.sort != 'new', icon: NxI.sortAscending, onTap: _pickSort),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _loading ? tr('กำลังโหลด…') : '${tr('พบ')} $_total ${tr('ไฟล์')}',
                  key: const ValueKey('camp-files-count'),
                  style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              if (!_f.isDefault)
                TextButton(
                  key: const ValueKey('camp-files-reset'),
                  onPressed: () {
                    _q.clear();
                    _set(CampFilesFilter(roomId: widget.roomId));
                  },
                  child: Text(tr('ล้างตัวกรอง')),
                ),
            ],
          ),
        ),
        Expanded(child: _results(theme, cs)),
      ],
    );
    if (widget.embedded) return body;
    return Scaffold(appBar: AppBar(title: Text(tr('ไฟล์'))), body: SafeArea(top: false, child: body));
  }

  Widget _results(ThemeData theme, ColorScheme cs) {
    if (_loading && _list.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(formatApiError(_error!), textAlign: TextAlign.center),
            TextButton(onPressed: _load, child: Text(tr('ลองใหม่'))),
          ],
        ),
      );
    }
    if (_list.isEmpty) {
      return Center(
        key: const ValueKey('camp-files-empty'),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(NxI.paperclip, size: 40, color: cs.onSurfaceVariant),
              const SizedBox(height: 8),
              Text(tr(_f.isDefault ? 'ยังไม่มีไฟล์' : 'ไม่พบไฟล์ที่ตรงกับตัวกรอง'), textAlign: TextAlign.center),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        key: const ValueKey('camp-files-list'),
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
        itemCount: _list.length + (_cursor != null ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(height: 2),
        itemBuilder: (context, i) {
          if (i >= _list.length) {
            return Padding(
              padding: const EdgeInsets.all(12),
              child: Center(
                child: _more ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : TextButton(key: const ValueKey('camp-files-more'), onPressed: _loadMore, child: Text(tr('โหลดเพิ่ม'))),
              ),
            );
          }
          return _row(_list[i], theme, cs);
        },
      ),
    );
  }

  Widget _row(Map<String, dynamic> f, ThemeData theme, ColorScheme cs) {
    final kind = '${f['kind'] ?? 'other'}';
    final color = campFileColor(kind);
    final when = DateTime.tryParse('${f['created_at'] ?? ''}')?.toLocal();
    final room = widget.roomId == null ? _roomName('${f['room_id']}') : '';
    final who = _userName('${f['sender_id']}');
    final size = formatBytes(f['file_size']);
    final meta = [
      if (who.isNotEmpty) who,
      if (room.isNotEmpty) room,
      if (when != null) chatTimeLabel(when),
      if (size.isNotEmpty) size,
    ].join(' · ');
    Widget lead = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
      child: Icon(campFileIcon(kind), color: color, size: 22),
    );
    if (kind == 'image' && '${f['file_path'] ?? ''}'.isNotEmpty) {
      lead = ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(width: 44, height: 44, child: ChatNetworkImage(urls: _api.chatFileUrls(f['file_path']?.toString()))),
      );
    }
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('camp-file-${f['id']}'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => _open(f),
        onLongPress: widget.onOpenMessage == null ? null : () => widget.onOpenMessage!(f),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              lead,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${f['file_name'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                    if (meta.isNotEmpty)
                      Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
              if (who.isNotEmpty) ...[const SizedBox(width: 8), NxAvatar(label: who, size: 24, userId: f['sender_id'])],
            ],
          ),
        ),
      ),
    );
  }
}

/// "วันนี้ 10:24" / "เมื่อวาน 09:10" / "12 ธ.ค. 2026" — short date for file rows.
String chatTimeLabel(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final d = DateTime(t.year, t.month, t.day);
  final today = DateTime(n.year, n.month, n.day);
  final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  if (d == today) return '${tr('วันนี้')} $hm';
  if (d == today.subtract(const Duration(days: 1))) return '${tr('เมื่อวาน')} $hm';
  const th = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
  return '${t.day} ${tr(th[t.month - 1])} ${t.year}';
}
