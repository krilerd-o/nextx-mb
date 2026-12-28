import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_config.dart';
import '../../core/canvas_format.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_cached_future.dart' show NxErrorRetry;
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_markdown.dart';
import '../../widgets/nx_skeleton.dart';
import '../chat/room/chat_message_bubble.dart' show chatThreadAgo;
import '../../core/ui_font.dart';

/// Internal share link (business members only), same as the web's `canvasLinkUrl`.
String campCanvasLinkUrl(String base, String token) =>
    '${base.replaceAll(RegExp(r'/+$'), '')}/camp?view=canvases&canvas_link=${Uri.encodeComponent(token)}&m=1';

/// "แก้ไขได้" / "ดูได้".
String campCanvasRoleLabel(String? role) => tr(role == 'viewer' ? 'ดูได้' : 'แก้ไขได้');

void _snack(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

// ── share ───────────────────────────────────────────────────────────────────

/// Who can open / edit a canvas (web CanvasShareDialog): room members / whole business / only people I choose,
/// their default access, extra people and roles, and the internal link. Returns the saved canvas.
Future<Map<String, dynamic>?> showCampCanvasShareSheet(BuildContext context, {required Map<String, dynamic> canvas}) =>
    showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _ShareSheet(canvas: canvas),
    );

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({required this.canvas});
  final Map<String, dynamic> canvas;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  late final Map<String, dynamic> _s = widget.canvas['share'] is Map ? Map<String, dynamic>.from(widget.canvas['share'] as Map) : {};
  late final bool _hasRoom = widget.canvas['room_id'] != null;
  late String _mode = '${_s['mode'] ?? (_hasRoom ? 'room' : 'private')}';
  late String _defaultRole = '${_s['default_role'] ?? 'editor'}';
  late final List<Map<String, dynamic>> _people = [
    for (final u in (_s['users'] is List ? _s['users'] as List : const []))
      if (u is Map) {'user_id': u['user_id'], 'role': '${u['role'] ?? 'editor'}'},
  ];
  late final List<Map<String, dynamic>> _roleGrants = [
    for (final r in (_s['roles'] is List ? _s['roles'] as List : const []))
      if (r is Map) {'role_id': r['role_id'], 'role': '${r['role'] ?? 'viewer'}'},
  ];
  late bool _linkOn = _s['link_enabled'] == true;
  late String _linkRole = '${_s['link_role'] ?? 'viewer'}';
  late String? _token = _s['link_token']?.toString();
  List<Map<String, dynamic>> _users = const [];
  List<Map<String, dynamic>> _roles = const [];
  bool _busy = false;
  String? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _url => campCanvasLinkUrl(context.read<AppConfig>().apiBaseUrl, _token ?? '');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final users = await _api.getUsersCached().catchError((_) => <Map<String, dynamic>>[]);
      final roles = await _api.getRoles().catchError((_) => <Map<String, dynamic>>[]);
      if (mounted) {
        setState(() {
          _users = users;
          _roles = roles;
        });
      }
    });
  }

  String _userName(Object? id) {
    final u = _users.where((u) => '${u['id']}' == '$id').firstOrNull;
    return u == null ? tr('กำลังโหลด…') : userDisplayName(u);
  }

  String _roleName(Object? id) {
    final r = _roles.where((r) => '${r['id']}' == '$id').firstOrNull;
    return r == null ? tr('กำลังโหลด…') : '${r['name'] ?? r['role_name'] ?? '#$id'}';
  }

  Future<void> _save({bool rotate = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final c = await _api.shareCanvas('${widget.canvas['id']}', {
        'mode': _mode,
        'default_role': _defaultRole,
        'users': _people,
        'roles': _roleGrants,
        'link_enabled': _linkOn,
        'link_role': _linkRole,
        'rotate_link': rotate,
      });
      if (!mounted) return;
      final share = c['share'] is Map ? c['share'] as Map : const {};
      setState(() => _token = share['link_token']?.toString());
      if (rotate) {
        _snack(context, tr('สร้างลิงก์ใหม่แล้ว ลิงก์เดิมใช้ไม่ได้อีก'));
      } else {
        _snack(context, tr('บันทึกการแชร์แล้ว'));
        Navigator.pop(context, c);
      }
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addPerson() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _PersonPicker(users: _users, skip: {for (final p in _people) '${p['user_id']}'}),
    );
    if (picked == null || !mounted) return;
    setState(() => _people.add({'user_id': int.tryParse(picked) ?? picked, 'role': 'editor'}));
  }

  Widget _roleSelect(String value, ValueChanged<String> onChanged, {Key? key}) => DropdownButton<String>(
        key: key,
        value: value == 'viewer' ? 'viewer' : 'editor',
        underline: const SizedBox.shrink(),
        items: [
          DropdownMenuItem(value: 'viewer', child: Text(tr('ดูได้'))),
          DropdownMenuItem(value: 'editor', child: Text(tr('แก้ไขได้'))),
        ],
        onChanged: (v) => v == null ? null : onChanged(v),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final modes = [
      if (_hasRoom) ('room', 'สมาชิกห้องนี้'),
      ('business', 'ทุกคนในธุรกิจ'),
      ('private', 'เฉพาะคนที่เลือก'),
    ];
    final freeRoles = _roles.where((r) => !_roleGrants.any((g) => '${g['role_id']}' == '${r['id']}')).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListView(
        key: const ValueKey('canvas-share'),
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Text(tr('แชร์ Canvas'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(tr('เจ้าของ Canvas และเจ้าของธุรกิจจัดการได้เสมอ'), style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            key: const ValueKey('canvas-share-mode'),
            initialValue: modes.any((m) => m.$1 == _mode) ? _mode : modes.first.$1,
            decoration: InputDecoration(labelText: tr('ใครเปิดได้'), border: const OutlineInputBorder()),
            items: [for (final m in modes) DropdownMenuItem(value: m.$1, child: Text(tr(m.$2)))],
            onChanged: (v) => setState(() => _mode = v ?? _mode),
          ),
          if (_mode != 'private') ...[
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: const ValueKey('canvas-share-default'),
              initialValue: _defaultRole == 'viewer' ? 'viewer' : 'editor',
              decoration: InputDecoration(labelText: tr('สิทธิ์ของกลุ่มนี้'), border: const OutlineInputBorder()),
              items: [
                DropdownMenuItem(value: 'viewer', child: Text(tr('ดูได้'))),
                DropdownMenuItem(value: 'editor', child: Text(tr('แก้ไขได้'))),
              ],
              onChanged: (v) => setState(() => _defaultRole = v ?? 'editor'),
            ),
          ],
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: Text(tr('เพิ่มรายคน'), style: theme.textTheme.titleSmall)),
            TextButton.icon(key: const ValueKey('canvas-share-add-person'), onPressed: _addPerson, icon: const Icon(NxI.userPlus, size: 18), label: Text(tr('เลือกคน'))),
          ]),
          for (final p in _people)
            ListTile(
              key: ValueKey('canvas-share-person-${p['user_id']}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(_userName(p['user_id'])),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                _roleSelect('${p['role']}', (v) => setState(() => p['role'] = v)),
                IconButton(tooltip: tr('นำออก'), icon: const Icon(NxI.trash, size: 18), onPressed: () => setState(() => _people.remove(p))),
              ]),
            ),
          const SizedBox(height: 8),
          Text(tr('ตาม Role'), style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            key: const ValueKey('canvas-share-add-role'),
            initialValue: null,
            decoration: InputDecoration(labelText: tr('เพิ่ม Role'), border: const OutlineInputBorder()),
            items: [for (final r in freeRoles) DropdownMenuItem(value: '${r['id']}', child: Text('${r['name'] ?? r['role_name'] ?? '#${r['id']}'}'))],
            onChanged: (v) {
              if (v == null) return;
              setState(() => _roleGrants.add({'role_id': int.tryParse(v) ?? v, 'role': 'viewer'}));
            },
          ),
          for (final g in _roleGrants)
            ListTile(
              key: ValueKey('canvas-share-role-${g['role_id']}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(_roleName(g['role_id'])),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                _roleSelect('${g['role']}', (v) => setState(() => g['role'] = v)),
                IconButton(tooltip: tr('นำออก'), icon: const Icon(NxI.trash, size: 18), onPressed: () => setState(() => _roleGrants.remove(g))),
              ]),
            ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(
                key: const ValueKey('canvas-share-link'),
                contentPadding: EdgeInsets.zero,
                value: _linkOn,
                onChanged: (v) => setState(() => _linkOn = v),
                title: Text(tr('ลิงก์แชร์ภายใน')),
                subtitle: Text(tr('คนในธุรกิจที่มีลิงก์เปิดได้ (คนนอกธุรกิจเปิดไม่ได้) ปิดเมื่อไรลิงก์ใช้ไม่ได้ทันที')),
              ),
              if (_linkOn) ...[
                Row(children: [
                  Expanded(child: Text(tr('สิทธิ์ผ่านลิงก์'))),
                  _roleSelect(_linkRole, (v) => setState(() => _linkRole = v), key: const ValueKey('canvas-share-link-role')),
                ]),
                if (_token != null && _token!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    key: const ValueKey('canvas-share-url'),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
                    child: Text(_url, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: kCodeFont, fontFamilyFallback: kCodeFontFallback, fontSize: 12)),
                  ),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, children: [
                    OutlinedButton.icon(
                      key: const ValueKey('canvas-share-copy'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: _url));
                        if (context.mounted) _snack(context, tr('คัดลอกลิงก์แล้ว'));
                      },
                      icon: const Icon(NxI.copySimple, size: 18),
                      label: Text(tr('คัดลอก')),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('canvas-share-send'),
                      onPressed: () => Share.share('${widget.canvas['icon'] ?? '📄'} ${widget.canvas['title'] ?? 'Canvas'}\n$_url'),
                      icon: const Icon(NxI.shareNetwork, size: 18),
                      label: Text(tr('แชร์')),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('canvas-share-rotate'),
                      onPressed: _busy ? null : () => _save(rotate: true),
                      icon: const Icon(NxI.arrowsClockwise, size: 18),
                      label: Text(tr('สร้างใหม่')),
                    ),
                  ]),
                ] else
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(tr('กดบันทึกเพื่อสร้างลิงก์'), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                  ),
              ],
            ]),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: cs.error))),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(tr('ยกเลิก')))),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                key: const ValueKey('canvas-share-save'),
                onPressed: _busy ? null : _save,
                child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('บันทึก')),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

class _PersonPicker extends StatefulWidget {
  const _PersonPicker({required this.users, required this.skip});
  final List<Map<String, dynamic>> users;
  final Set<String> skip;

  @override
  State<_PersonPicker> createState() => _PersonPickerState();
}

class _PersonPickerState extends State<_PersonPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final list = [
      for (final u in widget.users)
        if (!widget.skip.contains('${u['id']}') &&
            (_q.isEmpty || userDisplayName(u).toLowerCase().contains(_q) || (userEmail(u) ?? '').toLowerCase().contains(_q)))
          u,
    ];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const ValueKey('canvas-share-person-search'),
            autofocus: true,
            decoration: InputDecoration(prefixIcon: const Icon(NxI.magnifyingGlass), hintText: tr('ค้นหาชื่อหรืออีเมล'), border: const OutlineInputBorder()),
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: ListView(children: [
            for (final u in list.take(80))
              ListTile(
                key: ValueKey('canvas-share-pick-${u['id']}'),
                title: Text(userDisplayName(u)),
                subtitle: userEmail(u) == null ? null : Text(userEmail(u)!),
                onTap: () => Navigator.pop(context, '${u['id']}'),
              ),
          ]),
        ),
      ]),
    );
  }
}

// ── version history ─────────────────────────────────────────────────────────

/// Saved versions of a canvas (web "ประวัติเวอร์ชัน"): pick one to read it, put it back if you can edit.
/// Pops `true` after a restore.
class CampCanvasHistoryScreen extends StatefulWidget {
  const CampCanvasHistoryScreen({super.key, required this.canvas});
  final Map<String, dynamic> canvas;

  @override
  State<CampCanvasHistoryScreen> createState() => _CampCanvasHistoryScreenState();
}

class _CampCanvasHistoryScreenState extends State<CampCanvasHistoryScreen> {
  late Future<List<Map<String, dynamic>>> _list = _api.listCanvasVersions(_id);

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _id => '${widget.canvas['id']}';
  bool get _canEdit => const {'owner', 'editor'}.contains('${widget.canvas['role']}') && widget.canvas['archived_at'] == null;

  Future<void> _open(Map<String, dynamic> v) async {
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => _VersionScreen(canvasId: _id, version: v, canRestore: _canEdit),
    ));
    if (done == true && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: NxAppHeader(title: tr('ประวัติเวอร์ชัน'), subtitle: '${widget.canvas['icon'] ?? '📄'} ${widget.canvas['title'] ?? ''}'),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _list,
        builder: (context, snap) {
          if (snap.hasError) return NxErrorRetry(error: snap.error!, onRetry: () => setState(() => _list = _api.listCanvasVersions(_id)));
          if (!snap.hasData) return const NxSkeletonRows(count: 5, style: NxSkelRowStyle.flat, trailing: NxSkelTrailing.none);
          final list = snap.data!;
          if (list.isEmpty) return Center(child: Text(tr('ยังไม่มีเวอร์ชันที่บันทึก'), style: TextStyle(color: cs.onSurfaceVariant)));
          final current = int.tryParse('${widget.canvas['version'] ?? ''}');
          return ListView.separated(
            key: const ValueKey('canvas-versions'),
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
            itemBuilder: (context, i) {
              final v = list[i];
              final note = '${v['note'] ?? ''}';
              final isNow = current != null && '${v['version']}' == '$current';
              return ListTile(
                key: ValueKey('canvas-version-${v['id']}'),
                leading: CircleAvatar(backgroundColor: cs.surfaceContainerHighest, child: Text('v${v['version'] ?? ''}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                title: Text(chatThreadAgo(v['at']).isEmpty ? '—' : tr(chatThreadAgo(v['at']))),
                subtitle: Text([
                  '${tr('โดย')} ${v['by_name'] ?? tr('ไม่ทราบ')}',
                  if (note == 'created') tr('สร้าง'),
                  if (note == 'before_restore') tr('ก่อนย้อนกลับ'),
                  if (isNow) tr('ฉบับปัจจุบัน'),
                ].join(' · ')),
                trailing: const Icon(NxI.caretRight),
                onTap: () => _open(v),
              );
            },
          );
        },
      ),
    );
  }
}

class _VersionScreen extends StatefulWidget {
  const _VersionScreen({required this.canvasId, required this.version, required this.canRestore});
  final String canvasId;
  final Map<String, dynamic> version;
  final bool canRestore;

  @override
  State<_VersionScreen> createState() => _VersionScreenState();
}

class _VersionScreenState extends State<_VersionScreen> {
  late final Future<Map<String, dynamic>> _v = context.read<AppConfig>().apiClient.getCanvasVersion(widget.canvasId, '${widget.version['id']}');
  bool _busy = false;

  Future<void> _restore() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('ย้อนกลับเป็นเวอร์ชันนี้')),
        content: Text(tr('เนื้อหาปัจจุบันจะถูกเก็บเป็นเวอร์ชันหนึ่งก่อน จึงย้อนกลับมาได้อีก')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('canvas-restore-confirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('ย้อนกลับ'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await context.read<AppConfig>().apiClient.restoreCanvasVersion(widget.canvasId, '${widget.version['id']}');
      if (!mounted) return;
      _snack(context, tr('ย้อนกลับแล้ว'));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _snack(context, formatApiError(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: NxAppHeader(title: 'v${widget.version['version'] ?? ''}', subtitle: '${tr('โดย')} ${widget.version['by_name'] ?? tr('ไม่ทราบ')} · ${chatThreadAgo(widget.version['at'])}'),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _v,
        builder: (context, snap) {
          if (snap.hasError) return NxErrorRetry(error: snap.error!, onRetry: () {});
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final v = snap.data!;
          return ListView(key: const ValueKey('canvas-version-view'), padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
            Text('${v['title'] ?? ''}', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            NxMarkdown(data: canvasHtmlToMarkdown('${v['html'] ?? ''}')),
          ]);
        },
      ),
      bottomNavigationBar: widget.canRestore
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: FilledButton.icon(
                  key: const ValueKey('canvas-restore'),
                  onPressed: _busy ? null : _restore,
                  icon: const Icon(NxI.arrowCounterClockwise, size: 18),
                  label: Text(tr('ย้อนกลับเป็นเวอร์ชันนี้')),
                ),
              ),
            )
          : null,
    );
  }
}
