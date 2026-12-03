import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/omni/omni.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import 'omni_message_bubble.dart';
import 'omni_widgets.dart';

/// One time line of every customer chat (LINE, Messenger, Telegram…) linked to a CRM record, oldest at the
/// top like a chat, each message marked with its platform. Notes show as team notes.
class OmniCrmTimelineScreen extends StatefulWidget {
  const OmniCrmTimelineScreen({super.key, required this.module, required this.recordId, this.title});
  final String module;
  final String recordId;
  final String? title;

  @override
  State<OmniCrmTimelineScreen> createState() => _OmniCrmTimelineScreenState();
}

class _OmniCrmTimelineScreenState extends State<OmniCrmTimelineScreen> {
  final List<Map<String, dynamic>> _items = [];
  bool _hasMore = false;
  bool _loading = true;
  Object? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool older = false}) async {
    setState(() => _loading = true);
    try {
      final before = older && _items.isNotEmpty ? '${_items.last['sent_at']}' : null;
      final d = await _api.getOmniCrmTimeline(widget.module, widget.recordId, before: before);
      if (!mounted) return;
      setState(() {
        if (!older) _items.clear();
        _items.addAll(d['list'] as List<Map<String, dynamic>>);
        _hasMore = d['has_more'] == true;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _dayLabel(DateTime? d) {
    if (d == null) return '';
    final now = thaiNow();
    final diff = DateTime(now.year, now.month, now.day).difference(DateTime(d.year, d.month, d.day)).inDays;
    if (diff == 0) return 'วันนี้';
    if (diff == 1) return 'เมื่อวาน';
    const mo = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
    return '${d.day} ${mo[d.month - 1]} ${d.year + 543}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.title == null ? tr('ไทม์ไลน์แชทลูกค้า') : '${tr('ไทม์ไลน์แชท')} · ${widget.title}')),
      body: _error != null && _items.isEmpty
          ? Center(child: Text(formatApiError(_error!)))
          : _loading && _items.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _items.isEmpty
                  ? Center(child: Text(tr('ยังไม่มีข้อความ')))
                  : ListView.builder(
                      key: const ValueKey('omni-crm-timeline'),
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
                      itemCount: _items.length + (_hasMore ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (i == _items.length) {
                          return Center(
                            child: TextButton(onPressed: _loading ? null : () => _load(older: true), child: Text(tr('โหลดเก่ากว่านี้'))),
                          );
                        }
                        final raw = _items[i];
                        final m = OmniMessage(raw);
                        final platform = OmniPlatform.of('${raw['platform']}');
                        final next = i + 1 < _items.length ? _items[i + 1] : null;
                        final newChat = next == null || '${next['conversation_id']}' != '${raw['conversation_id']}';
                        final day = _dayLabel(m.at);
                        final newDay = day.isNotEmpty && (next == null || _dayLabel(OmniMessage(next).at) != day);
                        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          if (newDay)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Center(
                                child: Container(
                                  key: ValueKey('omni-tl-day-$day'),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: theme.brightness == Brightness.dark ? const Color(0xFF2B2B33) : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(tr(day), style: theme.textTheme.labelSmall),
                                ),
                              ),
                            ),
                          if (newChat)
                            Padding(
                              padding: const EdgeInsets.only(top: 12, bottom: 4),
                              child: InkWell(
                                onTap: () => context.push(AppRoutes.omniConversation('${raw['conversation_id']}')),
                                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                                  OmniPlatformBadge(platform: platform, size: 16),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      raw['via_member'] == true
                                          ? '${tr('ในกลุ่ม')} · ${raw['customer_name'] ?? raw['channel_name'] ?? ''}'
                                          : '${platform.label} · ${raw['channel_name'] ?? ''}',
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall?.copyWith(color: raw['via_member'] == true ? const Color(0xFF7C3AED) : platform.color, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ]),
                              ),
                            ),
                          OmniMessageBubble(key: ValueKey('omni-tl-${m.id}'), message: m, platform: platform, group: raw['via_member'] == true),
                        ]);
                      },
                    ),
    );
  }
}
