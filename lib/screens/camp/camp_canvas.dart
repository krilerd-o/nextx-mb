import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_config.dart';
import '../../core/canvas_format.dart';
import '../../core/i18n.dart';
import '../../core/nx_launch.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_markdown.dart';
import '../chat/room/chat_message_bubble.dart' show chatThreadAgo;
import 'camp_canvas_tools.dart';
import 'camp_channel.dart' show campRoomLabel;

/// In-app link to one canvas (opens only for people who may see it), same as the web's `canvasInternalLink`.
String campCanvasInternalLink(String base, Object id) => '${base.replaceAll(RegExp(r'/+$'), '')}/camp?view=canvases&canvas=$id&m=1';

/// List subtitle: `# room · 5 นาทีที่แล้ว · ดูได้` (all canvases) / `5 นาทีที่แล้ว` (one room).
String campCanvasSubtitle(Map<String, dynamic> c, {bool allRooms = false, Map<String, String> roomNames = const {}}) => [
      if (allRooms) c['room_id'] == null ? tr('เดี่ยว') : roomNames['${c['room_id']}'] ?? '# ${c['room_name'] ?? tr('ห้อง')}',
      if (chatThreadAgo(c['updated_at']).isNotEmpty) tr(chatThreadAgo(c['updated_at'])),
      if (c['role'] == 'viewer') tr('ดูได้'),
    ].join(' · ');

/// Canvas pages of a channel (the web can hold many per channel), or every canvas I can open when [room] is null
/// (search, room of each, standalone ones): list → read → edit simple pages. "ที่เก็บถาวร" switches to archived ones.
class CampCanvasScreen extends StatefulWidget {
  const CampCanvasScreen({super.key, this.room, this.roomNames = const {}});
  final Map<String, dynamic>? room;

  /// room id → name, for the all-canvases list.
  final Map<String, String> roomNames;

  @override
  State<CampCanvasScreen> createState() => _CampCanvasScreenState();
}

class _CampCanvasScreenState extends State<CampCanvasScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _list = const [];
  bool _archived = false;
  String _q = '';

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _all => widget.room == null;
  String get _roomId => '${widget.room?['id']}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final l = _all ? await _api.listMyCanvases(q: _q, archived: _archived) : await _api.listRoomCanvases(_roomId, archived: _archived);
      if (!mounted) return;
      setState(() {
        _list = l;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = formatApiError(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _open(Map<String, dynamic> c) async {
    await nxPush<void>(context, CampCanvasPageScreen(canvasId: '${c['id']}', room: widget.room ?? _roomOf(c)));
    if (mounted) _load();
  }

  Map<String, dynamic>? _roomOf(Map<String, dynamic> c) {
    final id = c['room_id'];
    if (id == null) return null;
    return {'id': id, 'name': widget.roomNames['$id'] ?? c['room_name'] ?? '', 'room_type': 'channel'};
  }

  Future<void> _create() async {
    final title = await showDialog<String>(context: context, builder: (_) => const _NewCanvasDialog());
    if (title == null || !mounted) return;
    try {
      final c = _all ? await _api.createCanvas(title: title.trim()) : await _api.createRoomCanvas(_roomId, title: title.trim());
      if (!mounted || c['id'] == null) return;
      await nxPush<void>(context, CampCanvasPageScreen(canvasId: '${c['id']}', room: widget.room, startEditing: true));
      if (mounted) _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_all ? tr('Canvas ทั้งหมด') : 'Canvas'),
            if (!_all || _archived)
              Text(_archived ? tr('ที่เก็บถาวร') : campRoomLabel(widget.room!), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
        actions: [if (!_archived) IconButton(key: const ValueKey('camp-canvas-new'), tooltip: tr('สร้าง Canvas'), icon: const Icon(NxI.plus), onPressed: _create)],
        bottom: !_all
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(56),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: TextField(
                    key: const ValueKey('camp-canvas-search'),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(NxI.magnifyingGlass, size: 20),
                      hintText: tr('ค้นหาชื่อ Canvas'),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onSubmitted: (v) {
                      _q = v.trim();
                      _load();
                    },
                  ),
                ),
              ),
      ),
      bottomNavigationBar: SafeArea(
        child: TextButton.icon(
          key: const ValueKey('camp-canvas-archived'),
          onPressed: () {
            setState(() => _archived = !_archived);
            _load();
          },
          icon: Icon(_archived ? NxI.arrowLeft : NxI.archive, size: 18),
          label: Text(tr(_archived ? 'กลับไปรายการปกติ' : 'ที่เก็บถาวร')),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    TextButton(onPressed: _load, child: Text(tr('ลองใหม่'))),
                  ],
                ),
              ),
            )
          : _list.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(NxI.notePencil, size: 44, color: cs.onSurfaceVariant),
                    const SizedBox(height: 10),
                    Text(tr(_archived ? 'ไม่มี Canvas ที่เก็บถาวร' : _all ? 'ยังไม่มี Canvas' : 'ยังไม่มี Canvas ของช่องนี้'), style: theme.textTheme.titleMedium),
                    if (!_archived) ...[
                      const SizedBox(height: 6),
                      Text(tr('ใช้จดวาระ ลิงก์สำคัญ และข้อตกลงร่วมกันของทีม'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                      const SizedBox(height: 14),
                      FilledButton.icon(onPressed: _create, icon: const Icon(NxI.plus, size: 18), label: Text(tr('สร้าง Canvas'))),
                    ],
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: _list.length,
                separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
                itemBuilder: (context, i) {
                  final c = _list[i];
                  final excerpt = '${c['excerpt'] ?? ''}'.replaceAll('\n', ' ').trim();
                  return ListTile(
                    key: ValueKey('camp-canvas-item-${c['id']}'),
                    leading: Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
                      child: Text('${c['icon'] ?? '📄'}', style: const TextStyle(fontSize: 20)),
                    ),
                    title: Row(
                      children: [
                        Flexible(child: Text('${c['title'] ?? 'Untitled'}', maxLines: 1, overflow: TextOverflow.ellipsis)),
                        if (c['pinned'] == true) ...[const SizedBox(width: 4), Icon(NxI.pushPin, size: 14, color: Colors.amber.shade700)],
                      ],
                    ),
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(campCanvasSubtitle(c, allRooms: _all, roomNames: widget.roomNames), maxLines: 1, overflow: TextOverflow.ellipsis),
                      if (excerpt.isNotEmpty)
                        Text(excerpt, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant.withValues(alpha: 0.8), fontSize: 12)),
                    ]),
                    onTap: () => _open(c),
                  );
                },
              ),
            ),
    );
  }
}

/// One canvas page: read (Markdown render of the web page), edit simple pages, conflict-safe save.
class CampCanvasPageScreen extends StatefulWidget {
  const CampCanvasPageScreen({super.key, required this.canvasId, this.room, this.startEditing = false});
  final String canvasId;
  final Map<String, dynamic>? room;
  final bool startEditing;

  @override
  State<CampCanvasPageScreen> createState() => _CampCanvasPageScreenState();
}

class _CampCanvasPageScreenState extends State<CampCanvasPageScreen> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  bool _loading = true, _editing = false, _saving = false, _requested = false;
  String? _error;
  String? _errorCode;
  Map<String, dynamic> _c = const {};

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _html => '${_c['html'] ?? ''}';
  bool get _canEdit => _c['role'] == 'editor' || _c['role'] == 'owner';
  bool get _appEditable => _canEdit && _c['archived_at'] == null && canvasEditableInApp(_html);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _errorCode = null;
    });
    try {
      final c = await _api.getCanvas(widget.canvasId);
      if (!mounted) return;
      setState(() {
        _c = c;
        _loading = false;
        if (widget.startEditing && _appEditable && !_editing) _startEdit();
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = formatApiError(e);
          _errorCode = e is ApiEnvelopeException ? e.errorCode : null;
          _loading = false;
        });
      }
    }
  }

  void _startEdit() {
    _title.text = '${_c['title'] ?? ''}';
    _body.text = canvasHtmlToMarkdown(_html);
    _editing = true;
  }

  Future<void> _save({bool force = false}) async {
    setState(() => _saving = true);
    try {
      final c = await _api.saveCanvas(
        widget.canvasId,
        title: _title.text.trim().isEmpty ? 'Untitled' : _title.text.trim(),
        html: canvasMarkdownToHtml(_body.text),
        baseVersion: int.tryParse('${_c['version'] ?? ''}'),
        force: force,
      );
      if (!mounted) return;
      setState(() {
        _c = {..._c, ...c};
        _editing = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('บันทึก Canvas แล้ว'))));
    } on ApiEnvelopeException catch (e) {
      if (!mounted) return;
      if (e.errorCode == 'CAMP_CANVAS_CONFLICT') {
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('มีคนบันทึกก่อนคุณ')),
            content: Text(tr('Canvas นี้ถูกแก้จากที่อื่นระหว่างที่คุณแก้ เลือกว่าจะใช้ฉบับไหน (ระบบไม่บันทึกทับให้เอง)')),
            actions: [
              TextButton(key: const ValueKey('camp-canvas-conflict-reload'), onPressed: () => Navigator.pop(ctx, 'reload'), child: Text(tr('ใช้ฉบับล่าสุด'))),
              FilledButton(key: const ValueKey('camp-canvas-conflict-mine'), onPressed: () => Navigator.pop(ctx, 'mine'), child: Text(tr('บันทึกของฉันทับ'))),
            ],
          ),
        );
        if (!mounted) return;
        if (choice == 'mine') {
          setState(() => _saving = false);
          return _save(force: true);
        }
        if (choice == 'reload') {
          _editing = false;
          await _load();
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _requestEdit() async {
    try {
      final r = await _api.requestCanvasEdit(widget.canvasId);
      if (!mounted) return;
      setState(() => _requested = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(r['already'] == true ? tr('ส่งคำขอไปแล้ว รอเจ้าของตอบ') : tr('ส่งคำขอถึงเจ้าของแล้ว'))),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  bool get _isOwner => _c['role'] == 'owner';
  String get _base => context.read<AppConfig>().apiBaseUrl;

  Future<void> _act(Future<Map<String, dynamic>> Function() run, String done) async {
    try {
      final c = await run();
      if (!mounted) return;
      setState(() => _c = {..._c, ...c});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(done))));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    }
  }

  Future<void> _menu(String key) async {
    final id = widget.canvasId;
    switch (key) {
      case 'share':
        final c = await showCampCanvasShareSheet(context, canvas: _c);
        if (c != null && mounted) setState(() => _c = {..._c, ...c});
      case 'history':
        final restored = await nxPush<bool>(context, CampCanvasHistoryScreen(canvas: _c));
        if (restored == true && mounted) await _load();
      case 'link':
        await Clipboard.setData(ClipboardData(text: campCanvasInternalLink(_base, id)));
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('คัดลอกลิงก์แล้ว (เปิดได้เฉพาะคนที่มีสิทธิ์)'))));
      case 'markdown':
        await Share.share('# ${_c['title'] ?? 'Canvas'}\n\n${canvasHtmlToMarkdown(_html)}', subject: '${_c['title'] ?? 'Canvas'}');
      case 'pin':
        final on = _c['pinned'] != true;
        await _act(() => _api.pinCanvas(id, on), on ? 'ปักหมุดแล้ว' : 'เลิกปักหมุดแล้ว');
      case 'duplicate':
        try {
          final c = await _api.duplicateCanvas(id);
          if (!mounted || c['id'] == null) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('ทำซ้ำแล้ว'))));
          await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => CampCanvasPageScreen(canvasId: '${c['id']}', room: widget.room)));
        } catch (e) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
        }
      case 'archive':
        final on = _c['archived_at'] == null;
        await _act(() => _api.setCanvasArchived(id, on), on ? 'เก็บถาวรแล้ว' : 'กู้คืนแล้ว');
        if (mounted && on) setState(() => _editing = false);
    }
  }

  void _openLink(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    // in-app paths (/workspace/KEY-1, /camp?room=…) open on the web host
    final target = uri.hasScheme ? uri : Uri.parse('${context.read<AppConfig>().apiClient.baseUrl}$url');
    nxLaunch(context, target);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final title = '${_c['icon'] ?? '📄'} ${_c['title'] ?? 'Canvas'}';
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_loading ? 'Canvas' : title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (widget.room != null) Text(campRoomLabel(widget.room!), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
        actions: [
          if (!_loading && _error == null && !_editing && _appEditable)
            IconButton(
              key: const ValueKey('camp-canvas-edit'),
              tooltip: tr('แก้ไข'),
              icon: const Icon(NxI.pencilSimple),
              onPressed: () => setState(_startEdit),
            ),
          if (_editing)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                key: const ValueKey('camp-canvas-save'),
                onPressed: _saving ? null : _save,
                child: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('บันทึก')),
              ),
            ),
          if (!_loading && _error == null && !_editing) ...[
            if (_isOwner) IconButton(key: const ValueKey('camp-canvas-share'), tooltip: tr('แชร์'), icon: const Icon(NxI.shareNetwork), onPressed: () => _menu('share')),
            PopupMenuButton<String>(
              key: const ValueKey('camp-canvas-more'),
              tooltip: tr('เพิ่มเติม'),
              icon: const Icon(NxI.dotsThreeVertical),
              onSelected: _menu,
              itemBuilder: (_) => [
                _item('history', NxI.clockCounterClockwise, 'ประวัติเวอร์ชัน'),
                _item('link', NxI.link, 'คัดลอกลิงก์'),
                _item('markdown', NxI.shareNetwork, 'ส่งออก Markdown'),
                if (_canEdit && _c['archived_at'] == null) _item('pin', NxI.pushPin, _c['pinned'] == true ? 'เลิกปักหมุด' : 'ปักหมุด'),
                _item('duplicate', NxI.copySimple, 'ทำซ้ำ'),
                if (_isOwner) _item('archive', NxI.archive, _c['archived_at'] == null ? 'เก็บถาวร' : 'กู้คืนจากที่เก็บถาวร', danger: _c['archived_at'] == null),
              ],
            ),
          ],
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    if (_errorCode == 'CAMP_CANVAS_FORBIDDEN')
                      FilledButton(onPressed: _requested ? null : _requestEdit, child: Text(_requested ? tr('ส่งคำขอแล้ว') : tr('ขอสิทธิ์')))
                    else
                      TextButton(onPressed: _load, child: Text(tr('ลองใหม่'))),
                  ],
                ),
              ),
            )
          : _editing
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  key: const ValueKey('camp-canvas-title'),
                  controller: _title,
                  style: theme.textTheme.titleLarge,
                  decoration: InputDecoration(hintText: tr('หัวข้อ'), border: InputBorder.none),
                ),
                TextField(
                  key: const ValueKey('camp-canvas-body'),
                  controller: _body,
                  maxLines: null,
                  minLines: 12,
                  decoration: InputDecoration(
                    hintText: tr('เขียนบันทึก วาระ ลิงก์ หรือข้อตกลงของช่อง (รองรับ Markdown เช่น # หัวข้อ, - รายการ, - [ ] เช็กลิสต์)'),
                    border: InputBorder.none,
                  ),
                ),
              ],
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  if (!_canEdit)
                    _Banner(
                      text: tr('คุณดูได้อย่างเดียว'),
                      action: TextButton(
                        key: const ValueKey('camp-canvas-request-edit'),
                        onPressed: _requested ? null : _requestEdit,
                        child: Text(_requested ? tr('ส่งคำขอแล้ว') : tr('ขอสิทธิ์แก้ไข')),
                      ),
                    )
                  else if (_c['archived_at'] != null)
                    _Banner(
                      text: tr('Canvas นี้อยู่ในที่เก็บถาวร'),
                      action: _isOwner ? TextButton(key: const ValueKey('camp-canvas-unarchive'), onPressed: () => _menu('archive'), child: Text(tr('กู้คืน'))) : null,
                    )
                  else if (!canvasEditableInApp(_html))
                    _Banner(text: tr('หน้านี้มีบล็อกพิเศษ (คอลัมน์ วิดีโอ การ์ดงาน ฯลฯ) — แก้ไขได้บนเว็บ')),
                  Text('${_c['title'] ?? ''}', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 12),
                  NxMarkdown(data: canvasHtmlToMarkdown(_html), onOpenLink: _openLink),
                ],
              ),
            ),
    );
  }
}

PopupMenuItem<String> _item(String key, IconData icon, String label, {bool danger = false}) => PopupMenuItem(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      key: ValueKey('camp-canvas-menu-$key'),
      value: key,
      child: Builder(builder: (context) {
        final c = danger ? Theme.of(context).colorScheme.error : null;
        return Row(children: [Icon(icon, size: 20, color: c), const SizedBox(width: 12), Flexible(child: Text(tr(label), overflow: TextOverflow.ellipsis, style: TextStyle(color: c)))]);
      }),
    );

class _Banner extends StatelessWidget {
  const _Banner({required this.text, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          Expanded(child: Text(text, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13))),
          ?action,
        ],
      ),
    );
  }
}

class _NewCanvasDialog extends StatefulWidget {
  const _NewCanvasDialog();

  @override
  State<_NewCanvasDialog> createState() => _NewCanvasDialogState();
}

class _NewCanvasDialogState extends State<_NewCanvasDialog> {
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('สร้าง Canvas')),
    content: TextField(
      key: const ValueKey('camp-canvas-new-title'),
      controller: _ctl,
      autofocus: true,
      decoration: InputDecoration(labelText: tr('ชื่อ Canvas')),
      onSubmitted: (v) => Navigator.pop(context, v),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('ยกเลิก'))),
      FilledButton(key: const ValueKey('camp-canvas-new-create'), onPressed: () => Navigator.pop(context, _ctl.text), child: Text(tr('สร้าง'))),
    ],
  );
}
