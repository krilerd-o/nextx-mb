import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/canvas_format.dart';
import '../../core/i18n.dart';
import '../../core/nx_launch.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_markdown.dart';
import 'camp_channel.dart' show campRoomLabel;

/// Canvas pages of a channel (the web can hold many per channel): list → read → edit simple pages.
class CampCanvasScreen extends StatefulWidget {
  const CampCanvasScreen({super.key, required this.room});
  final Map<String, dynamic> room;

  @override
  State<CampCanvasScreen> createState() => _CampCanvasScreenState();
}

class _CampCanvasScreenState extends State<CampCanvasScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _list = const [];

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _roomId => '${widget.room['id']}';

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
      final l = await _api.listRoomCanvases(_roomId);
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
    await nxPush<void>(context, CampCanvasPageScreen(canvasId: '${c['id']}', room: widget.room));
    if (mounted) _load();
  }

  Future<void> _create() async {
    final title = await showDialog<String>(context: context, builder: (_) => const _NewCanvasDialog());
    if (title == null || !mounted) return;
    try {
      final c = await _api.createRoomCanvas(_roomId, title: title.trim());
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
            const Text('Canvas'),
            Text(campRoomLabel(widget.room), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
        actions: [IconButton(key: const ValueKey('camp-canvas-new'), tooltip: tr('สร้าง Canvas'), icon: const Icon(NxI.plus), onPressed: _create)],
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
                    Text(tr('ยังไม่มี Canvas ของช่องนี้'), style: theme.textTheme.titleMedium),
                    const SizedBox(height: 6),
                    Text(tr('ใช้จดวาระ ลิงก์สำคัญ และข้อตกลงร่วมกันของทีม'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
                    const SizedBox(height: 14),
                    FilledButton.icon(onPressed: _create, icon: const Icon(NxI.plus, size: 18), label: Text(tr('สร้าง Canvas'))),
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
                  final viewer = c['role'] == 'viewer';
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
                    subtitle: Text(
                      [
                        if ('${c['excerpt'] ?? ''}'.trim().isNotEmpty) '${c['excerpt']}'.replaceAll('\n', ' ').trim(),
                        if (viewer) tr('ดูได้อย่างเดียว'),
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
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
                  else if (_c['archived_at'] == null && !canvasEditableInApp(_html))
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
