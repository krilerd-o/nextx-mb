import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../core/omni/omni.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';
import 'omni_conversation_screen.dart';
import 'omni_widgets.dart';

/// Search in every customer message (server `/api/social/search`), matches highlighted;
/// tapping a result opens the conversation at that message.
class OmniSearchScreen extends StatefulWidget {
  const OmniSearchScreen({super.key, this.initialQuery = '', this.channelId = 'all'});
  final String initialQuery;
  final String channelId;

  @override
  State<OmniSearchScreen> createState() => _OmniSearchScreenState();
}

class _OmniSearchScreenState extends State<OmniSearchScreen> {
  late final _c = TextEditingController(text: widget.initialQuery);
  Timer? _debounce;
  List<Map<String, dynamic>> _results = const [];
  bool _loading = false;
  String _q = '';
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.trim().length >= 2) _run(widget.initialQuery);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _c.dispose();
    super.dispose();
  }

  void _changed(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _run(v));
  }

  Future<void> _run(String v) async {
    final q = v.trim();
    if (q.length < 2) {
      setState(() {
        _results = const [];
        _q = q;
      });
      return;
    }
    setState(() {
      _loading = true;
      _q = q;
      _error = null;
    });
    try {
      final r = await context.read<AppConfig>().apiClient.searchOmni(q, channelId: widget.channelId);
      if (!mounted || _q != q) return;
      setState(() => _results = r);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          key: const ValueKey('omni-msg-search'),
          controller: _c,
          autofocus: true,
          onChanged: _changed,
          textInputAction: TextInputAction.search,
          onSubmitted: _run,
          decoration: InputDecoration(hintText: tr('ค้นหาในข้อความลูกค้า'), border: InputBorder.none, isDense: true),
        ),
        bottom: _loading ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: _error != null
          ? Center(child: Text(formatApiError(_error!)))
          : _results.isEmpty
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(NxI.magnifyingGlass, size: 44, color: cs.onSurfaceVariant),
                    const SizedBox(height: 8),
                    Text(tr(_q.length < 2 ? 'พิมพ์อย่างน้อย 2 ตัวอักษร' : (_loading ? 'กำลังค้นหา…' : 'ไม่พบข้อความ'))),
                  ]),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _results.length,
                  separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
                  itemBuilder: (context, i) {
                    final r = _results[i];
                    // Rows: {kind: conversation|message, conversation_id, message_id, customer_name, snippet, sent_at, platform}.
                    final c = OmniConversation({...r, 'id': r['conversation_id']});
                    final messageId = _str(r['message_id']);
                    final snippet = _str(r['snippet']) ?? _str(r['content']) ?? '';
                    final at = r['sent_at'] == null ? '' : chatRoomTime(r['sent_at'].toString());
                    return ListTile(
                      key: ValueKey('omni-search-hit-$i'),
                      leading: OmniAvatar(conversation: c, size: 40),
                      title: OmniHighlightText(text: _str(r['customer_name']) ?? c.name, query: messageId == null ? _q : '', maxLines: 1, style: theme.textTheme.titleSmall),
                      subtitle: OmniHighlightText(text: messageId == null ? tr('ชื่อลูกค้าตรงกับคำค้น') : snippet, query: messageId == null ? '' : _q),
                      trailing: Text(at, style: theme.textTheme.labelSmall),
                      onTap: () => nxPush<void>(
                        context,
                        OmniConversationScreen(conversationId: c.id, focusMessageId: messageId, highlight: _q),
                      ),
                    );
                  },
                ),
    );
  }
}

String? _str(dynamic v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty || s == 'null') ? null : s;
}
