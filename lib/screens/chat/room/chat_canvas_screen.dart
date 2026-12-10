import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_config.dart';
import '../../../core/i18n.dart';
import '../../../services/api_client.dart';
import '../../../widgets/nx_app_header.dart';
import '../../../widgets/nx_icons.dart';
import '../../../widgets/nx_markdown.dart';

/// The channel's canvas: a shared markdown note (read, then edit and save).
class ChatCanvasScreen extends StatefulWidget {
  const ChatCanvasScreen({super.key, required this.roomId, this.roomName = ''});
  final String roomId;
  final String roomName;

  @override
  State<ChatCanvasScreen> createState() => _ChatCanvasScreenState();
}

class _ChatCanvasScreenState extends State<ChatCanvasScreen> {
  final _body = TextEditingController();
  final _title = TextEditingController();
  bool _loading = true;
  bool _editing = false;
  bool _saving = false;
  String? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _body.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final c = await _api.getChatCanvas(widget.roomId);
      if (!mounted) return;
      setState(() {
        _body.text = '${c['body'] ?? ''}';
        _title.text = '${c['title'] ?? 'Canvas'}';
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

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await _api.saveChatCanvas(widget.roomId, body: _body.text, title: _title.text.trim().isEmpty ? null : _title.text.trim());
      if (!mounted) return;
      setState(() {
        _editing = false;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('บันทึกแคนวาสแล้ว'))));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      appBar: NxAppHeader(
        title: _title.text.isEmpty ? 'แคนวาส' : _title.text,
        subtitle: widget.roomName.isEmpty ? null : widget.roomName,
        actions: [
          if (!_loading && _error == null)
            _editing
                ? TextButton(
                    key: const ValueKey('chat-canvas-save'),
                    onPressed: _saving ? null : _save,
                    child: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('บันทึก')),
                  )
                : IconButton(key: const ValueKey('chat-canvas-edit'), tooltip: tr('แก้ไข'), icon: const Icon(NxI.pencilSimple), onPressed: () => setState(() => _editing = true)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(tr(_error!)))
              : _editing
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: Column(children: [
                        TextField(controller: _title, decoration: InputDecoration(labelText: tr('ชื่อแคนวาส'))),
                        const SizedBox(height: 8),
                        Expanded(
                          child: TextField(
                            key: const ValueKey('chat-canvas-body'),
                            controller: _body,
                            expands: true,
                            maxLines: null,
                            textAlignVertical: TextAlignVertical.top,
                            decoration: InputDecoration(
                              hintText: tr('เขียนด้วย Markdown: # หัวข้อ, - รายการ, **ตัวหนา**'),
                              filled: true,
                              fillColor: cs.surfaceContainerHighest,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                            ),
                          ),
                        ),
                      ]),
                    )
                  : _body.text.trim().isEmpty
                      ? Center(
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(NxI.notePencil, size: 48, color: cs.onSurfaceVariant),
                            const SizedBox(height: 8),
                            Text(tr('แคนวาสยังว่างอยู่'), style: theme.textTheme.titleMedium),
                            const SizedBox(height: 12),
                            FilledButton.tonalIcon(onPressed: () => setState(() => _editing = true), icon: const Icon(NxI.pencilSimple), label: Text(tr('เริ่มเขียน'))),
                          ]),
                        )
                      : ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            NxMarkdown(
                              data: _body.text,
                              onOpenLink: (u) {
                                final uri = Uri.tryParse(u);
                                if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
                              },
                            ),
                          ],
                        ),
    );
  }
}
