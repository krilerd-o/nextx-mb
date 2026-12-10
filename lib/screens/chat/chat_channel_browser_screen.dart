import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_search_debounce.dart';
import '../../widgets/nx_skeleton.dart';
import 'chat_sheets.dart';

/// Public channels of the company I have not joined: search, preview, join (returns the joined room).
class ChatChannelBrowserScreen extends StatefulWidget {
  const ChatChannelBrowserScreen({super.key});

  @override
  State<ChatChannelBrowserScreen> createState() => _ChatChannelBrowserScreenState();
}

class _ChatChannelBrowserScreenState extends State<ChatChannelBrowserScreen> {
  final _q = TextEditingController();
  final _wait = NxSearchDebounce();
  List<Map<String, dynamic>>? _list;
  String? _error;
  final Set<String> _joining = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _wait.dispose();
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await chatApi(context).browseChatChannels(q: _q.text);
      if (mounted) setState(() => _list = list);
    } catch (e) {
      if (mounted) setState(() => _error = formatApiError(e));
    }
  }

  Future<void> _join(Map<String, dynamic> c) async {
    final id = '${c['id']}';
    setState(() => _joining.add(id));
    try {
      await chatApi(context).joinChatChannel(id);
      if (!mounted) return;
      Navigator.pop(context, {...c, 'room_type': 'channel', 'visibility': 'public'});
    } catch (e) {
      if (!mounted) return;
      setState(() => _joining.remove(id));
      chatSnack(context, formatApiError(e));
    }
  }

  Future<void> _create() async {
    final room = await showChatCreateChannelSheet(context);
    if (room != null && mounted) Navigator.pop(context, room);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final list = _list;
    return Scaffold(
      appBar: const NxAppHeader(title: 'เรียกดูแชนแนล'),
      floatingActionButton: FloatingActionButton.extended(
        shape: const StadiumBorder(),
        key: const ValueKey('chat-browse-create'),
        heroTag: 'chat-browse-create',
        onPressed: _create,
        icon: const Icon(NxI.plus),
        label: Text(tr('สร้างแชนแนล')),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            key: const ValueKey('chat-browse-search'),
            controller: _q,
            textInputAction: TextInputAction.search,
            onChanged: (_) => _wait.schedule(() {
              if (mounted) _load();
            }),
            decoration: InputDecoration(
              hintText: tr('ค้นหาแชนแนล'),
              prefixIcon: const Icon(NxI.magnifyingGlass),
              filled: true,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(
          child: _error != null
              ? ChatEmptyState(icon: NxI.warningCircle, title: _error!)
              : list == null
                  ? const NxSkeletonRows(count: 6, style: NxSkelRowStyle.flat, leading: NxSkelLeading.icon, leadingSize: 40, trailing: NxSkelTrailing.none)
                  : list.isEmpty
                      ? ChatEmptyState(
                          icon: NxI.hash,
                          title: 'ไม่มีแชนแนลให้เข้าร่วม',
                          body: 'คุณอยู่ในทุกแชนแนลสาธารณะแล้ว หรือสร้างแชนแนลใหม่ได้เลย',
                          action: FilledButton.tonalIcon(onPressed: _create, icon: const Icon(NxI.plus), label: Text(tr('สร้างแชนแนล'))),
                        )
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView.builder(
                            padding: const EdgeInsets.only(bottom: 96),
                            itemCount: list.length,
                            itemBuilder: (_, i) {
                              final c = list[i];
                              final id = '${c['id']}';
                              return ListTile(
                                key: ValueKey('chat-browse-$id'),
                                minTileHeight: 64,
                                leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(NxI.hash, color: cs.onPrimaryContainer)),
                                title: Text('${c['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  tr([
                                    if ((c['description']?.toString() ?? '').isNotEmpty) c['description'].toString(),
                                    '${c['member_count'] ?? 0} สมาชิก',
                                  ].join(' · ')),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: FilledButton.tonal(
                                  key: ValueKey('chat-join-$id'),
                                  onPressed: _joining.contains(id) ? null : () => _join(c),
                                  child: _joining.contains(id)
                                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                      : Text(tr('เข้าร่วม')),
                                ),
                              );
                            },
                          ),
                        ),
        ),
      ]),
    );
  }
}
