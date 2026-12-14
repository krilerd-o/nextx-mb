import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/chat_format.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/menu_access.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/nx_page_route.dart';
import '../../core/omni/omni_case.dart' show omniCaseTab;
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../widgets/fields/nx_entity_picker_sheet.dart';
import '../../widgets/fields/nx_pick_option.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_cached_future.dart' show NxErrorRetry;
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import '../chat/room/chat_message_bubble.dart' show chatSenderName;
import '../crm/entity_create_screen.dart';

/// Camp room ↔ customer and cases (web: CustomerPane + CampCaseHost):
/// bind the room to an Account / Contact / Lead, see the room's cases, open a case from
/// chosen messages (their files are copied into the case).

const kCampMaxSelectedMessages = 100;
const _thMonths = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
const kCampCrmModules = [('account', 'ลูกค้า (Account)'), ('contact', 'ผู้ติดต่อ (Contact)'), ('lead', 'ผู้มุ่งหวัง (Lead)')];

String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// A message that can go into a case (saved, not deleted, not a system line).
bool campSelectableMessage(Map<String, dynamic> m) =>
    int.tryParse('${m['id'] ?? ''}') != null && m['deleted_at'] == null && m['pending'] != true && m['failed'] != true && '${m['kind'] ?? ''}' != 'system';

/// Plain text of a Camp message for the case (mentions → @name, links → label (url), no marks).
String campCasePlain(Map<String, dynamic> m) {
  final body = '${m['body'] ?? ''}'
      .replaceAllMapped(RegExp(r'@\[(\d+):([^\]]+)\]'), (x) => '@${x[2]}')
      .replaceAllMapped(RegExp(r'<(https?:[^|>]+)\|([^>]+)>'), (x) => '${x[2]} (${x[1]})');
  return chatMrkdwnPlain(body).trim();
}

List<Map<String, dynamic>> _atts(Map<String, dynamic> m) => [
      for (final a in (m['attachments'] is List ? m['attachments'] as List : const []))
        if (a is Map && a['id'] != null) Map<String, dynamic>.from(a),
    ];

/// "10 ธ.ค. 2569 09:04" (Bangkok time, Buddhist year) — same as the web transcript.
String campCaseTime(Map<String, dynamic> m) {
  final d = parseThai(m['created_at']?.toString());
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.day} ${_thMonths[d.month - 1]} ${d.year + 543} ${two(d.hour)}:${two(d.minute)}';
}

/// Case title: the first words of the chosen messages.
String campCaseTitle(List<Map<String, dynamic>> list) {
  final t = list.map(campCasePlain).firstWhere((x) => x.isNotEmpty, orElse: () => '').replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty) return 'เคสจากแชท';
  return t.length > 80 ? '${t.substring(0, 79).trimRight()}…' : t;
}

/// `c<attachment id>` of every file in the chosen messages (the server copies them into the case).
List<String> campCaseMediaKeys(List<Map<String, dynamic>> list) => [
      for (final m in list)
        for (final a in _atts(m)) 'c${a['id']}',
    ].toSet().take(50).toList();

/// HTML for "รายละเอียดเปิดเคส": header, then each message (who, when, text, files), then a link back.
String campCaseTranscriptHtml(
  List<Map<String, dynamic>> list, {
  required String roomName,
  String? customer,
  required String Function(Map<String, dynamic> m) nameOf,
  String Function(String path)? fileUrl,
  String chatLink = '',
}) {
  if (list.isEmpty) return '';
  final first = campCaseTime(list.first), last = campCaseTime(list.last);
  final span = first.isEmpty ? '' : ' · ${_esc(first == last ? first : '$first – $last')}';
  final head = '<p><strong>ข้อความจากแชท ${_esc('Camp #$roomName')}</strong> · ${_esc(customer ?? roomName)} · ${list.length} ข้อความ$span</p>';
  final rows = [
    for (final m in list)
      () {
        final parts = ['<strong>${_esc(nameOf(m))}</strong> <em>(สมาชิก)</em> · ${_esc(campCaseTime(m))}'];
        final text = campCasePlain(m);
        if (text.isNotEmpty) parts.add(_esc(text).replaceAll('\n', '<br>'));
        for (final a in _atts(m).take(10)) {
          final name = '📎 ${a['file_name'] ?? a['name'] ?? 'ไฟล์'}';
          final url = fileUrl == null || a['file_path'] == null ? '' : fileUrl('${a['file_path']}');
          parts.add(url.isEmpty ? _esc(name) : '<a href="${_esc(url)}" target="_blank" rel="noopener noreferrer">${_esc(name)}</a>');
        }
        return '<li>${parts.join('<br>')}</li>';
      }(),
  ];
  final link = chatLink.isEmpty ? '' : '<p><a href="${_esc(chatLink)}" target="_blank" rel="noopener noreferrer">เปิดแชทต้นทาง</a></p>';
  return '$head<ul>${rows.join()}</ul>$link';
}

void _snack(BuildContext context, String text, {SnackBarAction? action}) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(text)), action: action));

/// Case created from a Camp room.
typedef CampCreatedCase = ({String id, String? caseNo, int attached, int failed});

/// The case form, prefilled (title, transcript, the room's customer), saved with `source_system: camp`,
/// then linked to the room and the chosen messages (+ their files).
Future<CampCreatedCase?> openCampCaseCreate(
  BuildContext context, {
  required Map<String, dynamic> room,
  List<Map<String, dynamic>> messages = const [],
  String Function(Map<String, dynamic> m)? nameOf,
}) async {
  final config = context.read<AppConfig>();
  if (!MenuAccess.allow(config.session, MenuAccess.caseKey)) {
    _snack(context, 'คุณไม่มีสิทธิ์เมนูเคส');
    return null;
  }
  final api = config.apiClient;
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.maybeOf(context);
  final roomId = '${room['id']}';
  final roomName = chatRoomTitle(room);
  final base = config.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
  final values = <String, dynamic>{};
  if (messages.isNotEmpty) {
    values['case_name'] = campCaseTitle(messages);
    values['case_description_open'] = campCaseTranscriptHtml(
      messages,
      roomName: roomName,
      customer: room['crm_related_label']?.toString(),
      nameOf: nameOf ?? (m) => chatSenderName(m),
      fileUrl: api.chatFileUrl,
      chatLink: '$base/camp?room=$roomId&mid=${messages.first['id']}',
    );
  }
  final mod = room['crm_related_module']?.toString();
  final cid = room['crm_related_id']?.toString();
  if (mod != null && cid != null && const {'account', 'contact', 'lead'}.contains(mod)) {
    final label = room['crm_related_label']?.toString() ?? '#$cid';
    values['related_${mod}_id'] = {'id': cid, 'label': label};
    if (mod == 'account') values['account_name'] = label;
  }
  String? newId;
  final ok = await nxPush<bool>(
    context,
    EntityCreateScreen(
      module: 'case',
      title: tr(messages.isEmpty ? 'เคสใหม่จาก #$roomName' : messages.length == 1 ? 'สร้างเคสจากข้อความนี้' : 'สร้างเคสจาก ${messages.length} ข้อความ'),
      initialValues: values,
      extraPayload: const {'source_system': 'camp'},
      onCreated: (id, _) => newId = id,
    ),
  );
  if (ok != true || newId == null) return null;
  final id = newId!;
  String? caseNo;
  try {
    final r = await api.getEntity('case', id);
    final e = r['entity'] is Map ? r['entity'] as Map : r;
    caseNo = '${e['case_no'] ?? r['case_no'] ?? ''}'.trim();
    if (caseNo.isEmpty) caseNo = null;
  } catch (_) {}
  final keys = campCaseMediaKeys(messages);
  var attached = 0, failed = 0;
  try {
    final r = await api.linkChatRoomCase(roomId, id,
        messageIds: [for (final m in messages) '${m['id']}'], title: '${values['case_name'] ?? ''}'.trim().isEmpty ? null : '${values['case_name']}', mediaKeys: keys);
    final media = r['media'];
    if (media is Map) {
      attached = (media['attached'] is List ? (media['attached'] as List).length : 0);
      failed = (media['failed'] is List ? (media['failed'] as List).length : 0);
    }
  } catch (_) {}
  final no = caseNo ?? '#$id';
  final text = keys.isEmpty
      ? '${tr('สร้างเคสแล้ว')} · $no'
      : failed > 0
          ? tr('สร้างเคส $no แล้ว · แนบไฟล์ $attached ไฟล์ ($failed ไฟล์แนบไม่ได้)')
          : tr('สร้างเคส $no แล้ว · แนบไฟล์ $attached ไฟล์');
  messenger.showSnackBar(SnackBar(
    content: Text(text),
    action: router == null ? null : SnackBarAction(label: tr('ดูเคส'), onPressed: () => router.push(AppRoutes.crmRecord('case', id))),
  ));
  HapticFeedback.mediumImpact();
  return (id: id, caseNo: caseNo, attached: attached, failed: failed);
}

/// Bottom bar while choosing messages (replaces the composer): close, count, "สร้างเคส".
class CampSelectionBar extends StatelessWidget {
  const CampSelectionBar({super.key, required this.count, required this.onClose, required this.onCreate, this.onCopy});
  final int count;
  final VoidCallback onClose;
  final VoidCallback? onCreate;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final full = count >= kCampMaxSelectedMessages;
    return SafeArea(
      top: false,
      child: Container(
        key: const ValueKey('camp-select-bar'),
        margin: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
        decoration: BoxDecoration(color: cs.primaryContainer.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          IconButton(key: const ValueKey('camp-select-close'), tooltip: tr('ยกเลิกการเลือก'), icon: const Icon(NxI.x), onPressed: onClose),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(tr('เลือก $count ข้อความ'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              Text(
                tr(full ? 'เลือกได้สูงสุด $kCampMaxSelectedMessages ข้อความ' : count == 0 ? 'แตะข้อความเพื่อเลือก' : 'ไฟล์ในข้อความจะแนบเข้าเคสด้วย'),
                style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ]),
          ),
          if (onCopy != null)
            IconButton(key: const ValueKey('camp-select-copy'), tooltip: tr('คัดลอก'), icon: const Icon(NxI.copySimple), onPressed: count == 0 ? null : onCopy),
          FilledButton.icon(
            key: const ValueKey('camp-select-case'),
            onPressed: count == 0 ? null : onCreate,
            icon: const Icon(NxI.headset, size: 18),
            label: Text(tr('สร้างเคส')),
          ),
        ]),
      ),
    );
  }
}

// ── customer & cases screen ─────────────────────────────────────────────────

/// "ลูกค้าและเคส" of a room: the bound customer (bind / change / unbind for room admins) and the room's cases.
class CampCustomerScreen extends StatefulWidget {
  const CampCustomerScreen({super.key, required this.room, this.onChanged, this.initialTab = 0});
  final Map<String, dynamic> room;
  final ValueChanged<Map<String, dynamic>>? onChanged;
  final int initialTab;
  @override
  State<CampCustomerScreen> createState() => _CampCustomerScreenState();
}

class _CampCustomerScreenState extends State<CampCustomerScreen> {
  late Map<String, dynamic> _room = {...widget.room};
  late Future<Map<String, dynamic>> _cases = _api.getChatRoomCases(_id);
  bool _canManage = false;
  bool _busy = false;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _id => '${widget.room['id']}';

  @override
  void initState() {
    super.initState();
    _api.getChatRoomDetail(_id).then((r) {
      if (!mounted || r.isEmpty) return;
      setState(() {
        _canManage = r['can_manage'] == true;
        for (final k in const ['crm_related_module', 'crm_related_id', 'crm_related_label']) {
          if (r.containsKey(k)) _room[k] = r[k];
        }
      });
    }).catchError((Object _) {});
  }

  void _reload() => setState(() {
        _cases = _api.getChatRoomCases(_id);
      });

  void _open(String module, String id) => GoRouter.maybeOf(context)?.push(AppRoutes.crmRecord(module, id));

  Future<void> _bind() async {
    final module = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(tr('ผูกห้องกับ'), style: Theme.of(ctx).textTheme.titleMedium)),
          for (final (k, l) in kCampCrmModules)
            ListTile(key: ValueKey('camp-bind-$k'), leading: Icon(k == 'account' ? NxI.buildings : k == 'contact' ? NxI.user : NxI.crosshair), title: Text(tr(l)), onTap: () => Navigator.pop(ctx, k)),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (module == null || !mounted) return;
    final opt = await showNxEntityPickerSheet(
      context: context,
      title: tr('เลือก${kCampCrmModules.firstWhere((e) => e.$1 == module).$2}'),
      search: (q) async {
        final page = await _api.getEntityList(module, q: q, limit: 40);
        return [for (final row in page.items) NxPickOption(value: strId(row['id']), label: entityTitle(row, module: module))];
      },
    );
    if (opt == null || !mounted) return;
    await _save(module, opt.value);
  }

  Future<void> _save(String? module, String? id) async {
    setState(() => _busy = true);
    try {
      final r = await _api.setChatRoomCrmLink(_id, module, id);
      if (!mounted) return;
      setState(() {
        _room = {..._room, 'crm_related_module': r['crm_related_module'], 'crm_related_id': r['crm_related_id'], 'crm_related_label': r['crm_related_label']};
        _cases = _api.getChatRoomCases(_id);
      });
      widget.onChanged?.call(_room);
      _snack(context, module == null ? 'เลิกผูกลูกค้าแล้ว' : 'ผูกลูกค้าแล้ว');
    } catch (e) {
      if (mounted) _snack(context, formatApiError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _newCase() async {
    final made = await openCampCaseCreate(context, room: _room);
    if (made != null && mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab.clamp(0, 1),
      child: Scaffold(
        appBar: NxAppHeader(title: tr('ลูกค้าและเคส'), subtitle: '#${chatRoomTitle(_room)}'),
        body: Column(children: [
          TabBar(tabs: [Tab(key: const ValueKey('camp-customer-tab-customer'), text: tr('ลูกค้า')), Tab(key: const ValueKey('camp-customer-tab-cases'), text: tr('เคส'))]),
          Expanded(child: TabBarView(children: [_customerTab(), _casesTab()])),
        ]),
      ),
    );
  }

  Widget _customerTab() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final module = _room['crm_related_module']?.toString();
    final id = _room['crm_related_id']?.toString();
    final bound = module != null && id != null && id.isNotEmpty;
    final dm = chatRoomIsDm(_room);
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (bound)
        Card(
          key: const ValueKey('camp-customer-card'),
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(module == 'account' ? NxI.buildings : module == 'contact' ? NxI.user : NxI.crosshair, color: cs.onPrimaryContainer)),
            title: Text('${_room['crm_related_label'] ?? '#$id'}', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(tr(kCampCrmModules.firstWhere((e) => e.$1 == module, orElse: () => (module, module)).$2)),
            trailing: const Icon(NxI.caretRight),
            onTap: () => _open(module, id),
          ),
        )
      else
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(children: [
            Icon(NxI.briefcase, size: 40, color: cs.onSurfaceVariant),
            const SizedBox(height: 8),
            Text(tr('ห้องนี้ยังไม่ได้ผูกกับลูกค้า'), style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(tr('ผูกห้องกับ Account / Contact / Lead แล้วเคสที่เปิดจากห้องจะผูกลูกค้าให้อัตโนมัติ'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
          ]),
        ),
      const SizedBox(height: 12),
      if (_canManage && !dm) ...[
        FilledButton.tonalIcon(
          key: const ValueKey('camp-customer-bind'),
          onPressed: _busy ? null : _bind,
          icon: const Icon(NxI.link, size: 18),
          label: Text(tr(bound ? 'เปลี่ยนลูกค้า' : 'ผูกลูกค้า')),
        ),
        if (bound)
          TextButton.icon(
            key: const ValueKey('camp-customer-unbind'),
            onPressed: _busy ? null : () => _save(null, null),
            style: TextButton.styleFrom(foregroundColor: cs.error),
            icon: const Icon(NxI.unlink, size: 18),
            label: Text(tr('เลิกผูก')),
          ),
      ] else if (!dm)
        Text(tr('เฉพาะผู้ดูแลห้องที่ผูกหรือเปลี่ยนลูกค้าได้'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      const SizedBox(height: 12),
      OutlinedButton.icon(key: const ValueKey('camp-customer-newcase'), onPressed: _newCase, icon: const Icon(NxI.plus, size: 18), label: Text(tr('เปิดเคสใหม่'))),
    ]);
  }

  Widget _casesTab() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return FutureBuilder<Map<String, dynamic>>(
      future: _cases,
      builder: (context, snap) {
        if (snap.hasError) return NxErrorRetry(error: snap.error!, onRetry: _reload);
        if (!snap.hasData) return const NxSkeletonRows(count: 5, style: NxSkelRowStyle.flat, trailing: NxSkelTrailing.none);
        final d = snap.data!;
        final list = extractMapList(d['list']);
        final related = extractMapList(d['related']);
        final hidden = int.tryParse('${d['hidden_count'] ?? 0}') ?? 0;
        bool closed(Map<String, dynamic> c) => const {'done', 'cancelled'}.contains(omniCaseTab('${c['case_status'] ?? ''}'));
        final open = list.where((c) => !closed(c)).toList();
        final done = list.where(closed).toList();
        Widget group(String text) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(tr(text), style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
            );
        return RefreshIndicator(
          onRefresh: () async {
            _reload();
            await _cases;
          },
          child: ListView(key: const ValueKey('camp-room-cases'), padding: const EdgeInsets.only(bottom: 24), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: FilledButton.icon(key: const ValueKey('camp-case-new'), onPressed: _newCase, icon: const Icon(NxI.plus, size: 18), label: Text(tr('เปิดเคสใหม่'))),
            ),
            if (list.isEmpty)
              Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(tr('ยังไม่มีเคสที่เปิดจากห้องนี้'), style: TextStyle(color: cs.onSurfaceVariant)))),
            if (open.isNotEmpty) group('เปิดอยู่ ${open.length}'),
            for (final c in open) _caseTile(c),
            if (done.isNotEmpty) group('ปิดแล้ว ${done.length}'),
            for (final c in done) _caseTile(c),
            if (hidden > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(tr('อีก $hidden เคสที่คุณไม่มีสิทธิ์ดู'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ),
            if (related.isNotEmpty) group('เคสอื่นของ ${_room['crm_related_label'] ?? ''}'),
            for (final c in related) _caseTile(c, related: true),
          ]),
        );
      },
    );
  }

  Widget _caseTile(Map<String, dynamic> c, {bool related = false}) {
    final cs = Theme.of(context).colorScheme;
    final id = '${c['id']}';
    final no = '${c['case_no'] ?? ''}'.trim().isEmpty ? '#$id' : '${c['case_no']}';
    final status = '${c['case_status'] ?? ''}'.trim();
    final n = c['message_ids'] is List ? (c['message_ids'] as List).length : 0;
    final by = '${c['created_by_name'] ?? ''}'.trim();
    return ListTile(
      key: ValueKey('camp-case-${related ? 'r' : ''}$id'),
      leading: Icon(NxI.headset, color: related ? cs.onSurfaceVariant : cs.primary),
      title: Text('$no · ${c['case_name'] ?? c['title'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (status.isNotEmpty) status,
          if (n > 0) tr('จาก $n ข้อความ'),
          if (by.isNotEmpty) tr('เปิดโดย $by'),
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(NxI.caretRight, size: 18),
      onTap: () => _open('case', id),
    );
  }
}
