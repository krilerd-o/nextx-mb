import 'dart:async';

import 'package:dio/dio.dart' show MultipartFile;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/app_theme.dart';
import '../../core/ai_switch.dart';
import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/nx_motion.dart';
import '../../core/nx_network.dart';
import '../../core/nx_page_route.dart';
import '../../core/omni/omni.dart';
import '../../core/omni/omni_case.dart';
import '../../core/omni/omni_case_from_messages.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/thai_time.dart';
import '../../core/business_switch_reload.dart';
import '../../services/api_client.dart';
import '../../services/omni/omni_send_queue.dart';
import '../../services/unread_service.dart';
import '../../services/realtime_service.dart';
import '../../widgets/ai_consent_gate.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_media.dart' show nxSaveMedia;
import '../../widgets/nx_overlay_panel.dart';
import '../../widgets/nx_skeleton.dart';
import '../chat/room/chat_attachments.dart' show ChatNetworkImage;
import '../chat/room/chat_composer.dart';
import '../ai/web_session_screen.dart';
import '../../widgets/nx_attachments.dart' show openNxImageViewer;
import 'omni_composer_extras.dart';
import 'omni_case_sheets.dart';
import 'omni_conversation_info.dart';
import 'omni_member_sheet.dart';
import 'omni_pickers.dart';
import 'omni_message_bubble.dart';
import 'omni_widgets.dart';

/// One customer chat. Loads the newest page (which marks it read), older pages on scroll,
/// realtime messages, sends text / photos / video / voice / files / LINE stickers with
/// optimistic bubbles and retry, "/" quick replies, ✨ AI drafts and summary, in-chat search,
/// and the chatbot banner with "รับช่วงต่อ".
class OmniConversationScreen extends StatefulWidget {
  const OmniConversationScreen({
    super.key,
    required this.conversationId,
    this.initial,
    this.focusMessageId,
    this.highlight,
    this.embedded = false,
    this.onChanged,
  });

  final String conversationId;

  /// The row from the inbox (shown while the conversation loads).
  final Map<String, dynamic>? initial;
  final String? focusMessageId;
  final String? highlight;

  /// Right pane of the two-pane inbox (no back button).
  final bool embedded;

  /// Pin / assignment / chatbot changed here — the inbox row follows.
  final ValueChanged<Map<String, dynamic>>? onChanged;

  @override
  State<OmniConversationScreen> createState() => _OmniConversationScreenState();
}

class _OmniConversationScreenState extends State<OmniConversationScreen> with ReloadOnBusinessSwitch {
  late OmniConversation _conv = OmniConversation({'id': widget.conversationId, ...?widget.initial});
  List<OmniMessage> _messages = const [];
  bool _loading = true;
  bool _loadingOlder = false;
  bool _hasMore = false;
  Object? _error;
  String? _dividerBeforeId;
  String? _highlightId;
  String? _highlightQuery;
  Map<String, dynamic>? _replyTo;
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final List<StreamSubscription<RealtimeEvent>> _subs = [];
  StreamSubscription<({String clientId, String conversationId, Map<String, dynamic> result})>? _queueSub;
  int _newBelow = 0;
  int _localSeq = 0;
  Timer? _readTimer;
  final Set<String> _hydrateTried = {};

  // composer extras
  List<Map<String, dynamic>>? _quickReplies;
  String? _slashQuery;
  bool _aiLoading = false;
  List<String>? _aiSuggestions;

  // AI features the business turned on (GET /api/ai/settings → settings.ai_summarize / ai_suggest_reply).
  // Unknown (not loaded / old server) = shown; the server still checks.
  static final Map<String, ({DateTime at, Map<String, dynamic> flags})> _aiFlags = {};
  Map<String, dynamic>? _ai;
  bool _aiOn(String key) => aiOnNow(context) && (_ai == null || _ai![key] != false);

  // teammates in this chat (collision guard): user id → who / what / when
  final Map<String, ({String name, String state, DateTime at})> _presence = {};
  Timer? _presenceTimer;
  DateTime _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
  late final String _myName = context.read<AppConfig>().session.displayName ?? '';
  late final String? _myId = context.read<AppConfig>().session.userId;

  // help desk
  bool _noteMode = false;
  List<Map<String, dynamic>>? _team;
  OmniDeskSettings? _desk;

  // group members (LINE @mentions, tags) and "only this person's messages"
  List<Map<String, dynamic>> _groupMembers = const [];
  ({String id, String name})? _memberFilter;

  // in-chat search
  bool _searchOpen = false;
  final _searchC = TextEditingController();
  List<Map<String, dynamic>> _searchHits = const [];

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String? _prevOpenConversation;

  @override
  void initState() {
    super.initState();
    _prevOpenConversation = OmniOpenConversation.id;
    OmniOpenConversation.id = widget.conversationId;
    // Opening the chat reads its notifications (bell + app badge), like the web.
    unawaited(UnreadNotifications.instance.markReadByLink(_api, const ['/social-platform'], widget.conversationId));
    // Read now: dispose sends 'left' without touching context.
    _myName;
    _myId;
    _highlightQuery = widget.highlight;
    _controller.addListener(_onTyping);
    _scroll.addListener(_onScroll);
    _subs
      ..add(RealtimeService.instance.on('social:message').listen(_onRealtimeMessage))
      ..add(RealtimeService.instance.on('social:conversation_updated').listen(_onRealtimeConversation))
      ..add(RealtimeService.instance.on(RealtimeService.connectedEvent).listen((_) {
        _refreshLatest();
        _sendPresence('viewing');
      }))
      ..add(RealtimeService.instance.on('social:presence').listen(_onPresence));
    _sendPresence('viewing');
    // Keep saying "viewing" and drop teammates who went quiet.
    _presenceTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      _sendPresence('viewing');
      final cut = DateTime.now().subtract(const Duration(seconds: 35));
      if (_presence.values.any((p) => p.at.isBefore(cut)) && mounted) setState(() => _presence.removeWhere((_, p) => p.at.isBefore(cut)));
    });
    _queueSub = OmniSendQueue.instance.sent.listen(_onQueueSent);
    NxNetwork.instance.online.addListener(_onOnline);
    watchBusiness();
    _load(focus: widget.focusMessageId);
    _loadLinkedCases();
    _loadConversation().then((_) {
      if (mounted) _loadOpenCases();
    });
    _loadAiFlags();
    _loadDesk();
    _loadGroupMembers();
    _loadBusiness();
  }

  /// Group members: @mention list (LINE groups) and tags already used in the group.
  Future<void> _loadGroupMembers() async {
    if (!_conv.isGroup && !omniIsLineGroup(_conv)) return;
    try {
      final d = await _api.getOmniMembers(widget.conversationId);
      if (mounted) setState(() => _groupMembers = extractMapList(d['list']));
    } catch (_) {}
  }

  List<String> get _groupTags => omniNormalizeTags([for (final m in _groupMembers) ...OmniMemberProfile(m).tags]);

  /// Member sheet for the sender of [m] (groups) or the customer (1:1).
  Future<void> _openMember({String? memberId, String? name, String? picture}) async {
    final c = _conv;
    final id = memberId ?? '${c.raw['customer_external_id'] ?? ''}';
    if (id.isEmpty || !kOmniMemberIdRe.hasMatch(id)) {
      _snack('ไม่พบรหัสของคนนี้ในแชท');
      return;
    }
    await showOmniMemberSheet(
      context,
      conversation: c,
      memberId: id,
      name: name ?? (c.isGroup ? null : c.name),
      picture: picture,
      groupTags: _groupTags,
      onChanged: () {
        _refreshLatest();
        _loadGroupMembers();
      },
      onFilter: c.isGroup ? (mid, n) => setState(() => _memberFilter = (id: mid, name: n)) : null,
      onOpenConversation: (cid) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OmniConversationScreen(conversationId: cid))),
      onConversationChanged: (patch) {
        if (mounted) _changed(patch);
      },
    );
  }

  /// Customer messages that arrived while this chat is open (suggestions sheet: "new messages").
  final _incoming = ValueNotifier<int>(0);

  Future<void> _openCaseSuggestions() => showOmniCaseSuggestions(context, conversation: _conv, incoming: _incoming, onCaseCreated: (_) => _loadLinkedCases());

  // ---- select messages → create a case

  bool _selectMode = false;
  List<String> _selected = const [];
  String? _selectAnchor;
  Map<String, List<OmniLinkedCase>> _casesByMsg = const {};

  /// Cases opened from this chat (chips under their messages). Old servers: none.
  Future<void> _loadLinkedCases() async {
    try {
      final r = await _api.getOmniConversationCases(widget.conversationId);
      final list = [for (final x in (r['list'] is List ? r['list'] as List : const [])) if (x is Map) OmniLinkedCase(Map<String, dynamic>.from(x))];
      if (mounted) setState(() => _casesByMsg = omniCasesByMessage(list));
    } catch (_) {
      // Not available (older server / no access): no chips.
    }
  }

  void _startSelect([OmniMessage? m]) {
    HapticFeedback.selectionClick();
    setState(() {
      _selectMode = true;
      _replyTo = null;
      _selected = m != null && omniSelectableMessage(m) ? [m.id] : const [];
      _selectAnchor = _selected.isEmpty ? null : m!.id;
    });
  }

  void _exitSelect() => setState(() {
        _selectMode = false;
        _selected = const [];
        _selectAnchor = null;
      });

  /// Tap toggles one message; long-press selects the range from the last tapped one.
  void _toggleSelect(OmniMessage m, {bool range = false}) {
    if (!omniSelectableMessage(m)) return;
    final next = omniToggleSelection(_messages, _selected, m.id, anchorId: _selectAnchor, range: range);
    if (next.length > _selected.length && _selected.length >= kOmniMaxSelectedMessages) {
      _snack('${tr('เลือกได้สูงสุด')} $kOmniMaxSelectedMessages ${tr('ข้อความ')}');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _selected = next;
      _selectAnchor = m.id;
    });
  }

  void _selectWhere(bool Function(OmniMessage m) test) {
    final ids = [for (final m in _messages) if (omniSelectableMessage(m) && test(m)) m.id];
    setState(() => _selected = ids.length > kOmniMaxSelectedMessages ? ids.sublist(ids.length - kOmniMaxSelectedMessages) : ids);
  }

  Future<void> _createCaseFromSelection([List<OmniMessage>? only]) async {
    final list = only ?? omniPickSelected(_messages, _selected);
    if (list.isEmpty) {
      _snack('เลือกข้อความก่อน');
      return;
    }
    final origin = WebSessionScreen.webOrigin(context.read<AppConfig>().apiBaseUrl);
    final chatLink = '$origin/social-platform?ch=${Uri.encodeQueryComponent(_conv.channelId)}&cv=${Uri.encodeQueryComponent(widget.conversationId)}';
    final made = await openOmniCaseCreate(
      context,
      _conv,
      extra: omniSelectionCaseFields(list, _conv, origin: origin, chatLink: chatLink),
      evidenceIds: [for (final m in list) m.id],
      title: list.length == 1 ? 'สร้างเคสจากข้อความนี้' : '${tr('สร้างเคสจาก')} ${list.length} ${tr('ข้อความที่เลือก')}',
    );
    if (made == null || !mounted) return;
    if (only == null) _exitSelect();
    _loadLinkedCases();
    _loadOpenCases();
  }

  /// Replaces the composer while selecting (same layout as the web bar): close, count, "ข้อความที่เลือก"
  /// with customer / team counts, "สร้างเคส"; quick picks scroll on one line below. Nothing wraps.
  Widget _selectionBar() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final picked = omniPickSelected(_messages, _selected);
    final customers = picked.where((m) => !m.outgoing).length;
    final full = picked.length >= kOmniMaxSelectedMessages;
    final sub = full
        ? '${tr('เลือกได้สูงสุด')} $kOmniMaxSelectedMessages ${tr('ข้อความ')}'
        : picked.isEmpty
            ? tr('แตะข้อความเพื่อเลือก')
            : '${tr('ลูกค้า')} $customers · ${tr('ทีม')} ${picked.length - customers}';
    Widget chip(String key, String label, VoidCallback? onTap, {IconData? icon}) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Material(
            color: dark ? cs.surfaceContainerHigh : Colors.white.withValues(alpha: 0.8),
            shape: StadiumBorder(side: BorderSide(color: cs.outlineVariant)),
            child: InkWell(
              key: ValueKey('omni-select-$key'),
              customBorder: const StadiumBorder(),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (icon != null) ...[Icon(icon, size: 14, color: cs.onSurfaceVariant), const SizedBox(width: 4)],
                  Text(tr(label), maxLines: 1, softWrap: false, style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w500)),
                ]),
              ),
            ),
          ),
        );
    return DecoratedBox(
      key: const ValueKey('omni-select-bar'),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [
          cs.primary.withValues(alpha: dark ? 0.14 : 0.07),
          dark ? cs.surface : Colors.white,
          cs.primary.withValues(alpha: dark ? 0.10 : 0.05),
        ]),
        border: Border(top: BorderSide(color: cs.primary.withValues(alpha: 0.25))),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 10, 8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              IconButton(key: const ValueKey('omni-select-close'), tooltip: tr('ยกเลิก'), visualDensity: VisualDensity.compact, icon: const Icon(NxI.x, size: 20), onPressed: _exitSelect),
              Container(
                key: const ValueKey('omni-select-count'),
                constraints: const BoxConstraints(minWidth: 28),
                height: 28,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: cs.primary,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: [BoxShadow(color: cs.primary.withValues(alpha: 0.3), blurRadius: 6, offset: const Offset(0, 2))],
                ),
                child: Text('${picked.length}', style: theme.textTheme.labelLarge?.copyWith(color: cs.onPrimary, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(tr('ข้อความที่เลือก'), maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                  Text(sub, key: const ValueKey('omni-select-sub'), maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const ValueKey('omni-select-create-case'),
                style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                onPressed: picked.isEmpty ? null : () => _createCaseFromSelection(),
                icon: const Icon(NxI.briefcase, size: 18),
                label: Text(tr('สร้างเคส'), maxLines: 1, softWrap: false),
              ),
            ]),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 8),
              child: Row(children: [
                chip('customer', 'เฉพาะลูกค้า', _messages.isEmpty ? null : () => _selectWhere((m) => !m.outgoing), icon: NxI.user),
                chip('all', 'เลือกทั้งหมด', _messages.isEmpty ? null : () => _selectWhere((_) => true), icon: NxI.listChecks),
                if (picked.isNotEmpty) chip('clear', 'ล้าง', () => setState(() => _selected = const [])),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  /// One message row: its case chips and, in select mode, a check circle (tap toggles).
  Widget _messageRow(OmniMessage m, Widget bubble) {
    final cs = Theme.of(context).colorScheme;
    final cases = _casesByMsg[m.id] ?? const <OmniLinkedCase>[];
    Widget body = bubble;
    if (cases.isNotEmpty) {
      body = Column(
        crossAxisAlignment: m.outgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          bubble,
          Padding(
            padding: EdgeInsets.only(left: m.outgoing ? 0 : 44, right: m.outgoing ? 4 : 0, bottom: 4),
            child: Wrap(spacing: 4, runSpacing: 4, alignment: m.outgoing ? WrapAlignment.end : WrapAlignment.start, children: [
              for (final k in cases)
                InkWell(
                  key: ValueKey('omni-msg-case-${m.id}-${k.id}'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: _selectMode ? null : () => context.push(AppRoutes.crmRecord('case', k.id)),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(999)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(NxI.briefcase, size: 12, color: cs.onPrimaryContainer),
                      const SizedBox(width: 4),
                      Text(k.caseNo, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onPrimaryContainer, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
            ]),
          ),
        ],
      );
    }
    if (!_selectMode) return body;
    final can = omniSelectableMessage(m);
    final on = _selected.contains(m.id);
    return GestureDetector(
      key: ValueKey('omni-select-row-${m.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: can ? () => _toggleSelect(m) : null,
      onLongPress: can ? () => _toggleSelect(m, range: true) : null,
      child: AnimatedContainer(
        duration: nxMotion(context, 150),
        margin: const EdgeInsets.symmetric(vertical: 1),
        decoration: BoxDecoration(color: on ? cs.primary.withValues(alpha: 0.10) : Colors.transparent, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          SizedBox(
            width: 32,
            child: can ? Icon(on ? NxI.checkCircle : NxI.circle, key: ValueKey('omni-select-check-${m.id}-$on'), size: 22, color: on ? cs.primary : cs.outline) : null,
          ),
          Expanded(child: IgnorePointer(child: body)),
        ]),
      ),
    );
  }

  Future<void> _openAccountCases() async {
    await showOmniAccountCases(context, conversation: _conv, onChanged: (patch) {
      if (mounted) _changed(patch);
    });
    _loadOpenCases();
  }

  int? _openCases;
  String? _openCasesFor;

  /// Badge on "ลูกค้า & เคส": open cases of the linked Account.
  Future<void> _loadOpenCases() async {
    final c = _conv;
    final key = c.crmModule == 'account' ? c.crmId : null;
    _openCasesFor = key;
    if (key == null) {
      if (_openCases != null && mounted) setState(() => _openCases = null);
      return;
    }
    final n = await omniOpenCaseCount(context, c);
    if (mounted && _openCasesFor == key) setState(() => _openCases = n);
  }

  /// Assignee picker: me first, then the team (A→Z); take it myself or unassign.
  Future<void> _pickAssignee() async {
    final s = context.read<AppConfig>().session;
    final c = _conv;
    if (_team == null) {
      try {
        final users = await _api.getUsers(limit: 200);
        if (mounted) setState(() => _team = [for (final u in users) if ('${u['id']}' != s.userId) {...u, 'user_id': u['id']}]);
      } catch (_) {}
    }
    if (!mounted) return;
    final pick = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _AssigneeSheet(current: c.assignedUserId, currentName: c.assignedUserName, meId: s.userId, meName: s.displayName, team: _team ?? const []),
    );
    if (pick == null || !mounted || pick == (c.assignedUserId ?? '')) return;
    HapticFeedback.mediumImpact();
    final before = {'assigned_user_id': c.raw['assigned_user_id'], 'assigned_user_name': c.raw['assigned_user_name'], 'assigned_at': c.raw['assigned_at']};
    final name = pick.isEmpty ? null : (pick == s.userId ? s.displayName : userDisplayName((_team ?? const []).firstWhere((u) => '${u['id']}' == pick, orElse: () => {'id': pick})));
    final patch = {'assigned_user_id': pick.isEmpty ? null : (int.tryParse(pick) ?? pick), 'assigned_user_name': name};
    _changed({...patch, 'assigned_at': pick.isEmpty ? null : DateTime.now().toIso8601String()});
    try {
      final saved = await _api.patchOmniConversation(widget.conversationId, patch);
      if (saved.isNotEmpty && mounted) _changed(saved);
      _snack(pick.isEmpty ? 'ยกเลิกการมอบหมายแล้ว' : '${tr('มอบหมายแล้ว')}: ${name ?? ''}');
    } catch (e) {
      _changed(before);
      _snack(formatApiError(e));
    }
  }

  Future<void> _patchQuick(Map<String, dynamic> patch, Map<String, dynamic> local, String done) async {
    final before = {for (final k in local.keys) k: _conv.raw[k]};
    _changed(local);
    try {
      await _api.patchOmniConversation(widget.conversationId, patch);
      _snack(done);
    } catch (e) {
      _changed(before);
      _snack(formatApiError(e));
    }
  }

  /// Every image in the loaded chat as a grid; tap opens the full viewer.
  Future<void> _openGallery() async {
    final items = omniChatImages(_messages);
    if (items.isEmpty) return;
    final api = _api;
    final urls = [for (final x in items) api.chatFileUrl(x.image.path!)];
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(children: [
              Expanded(child: Text('${tr('รูปภาพในแชท')} (${items.length})', style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              Text(tr('จากข้อความที่โหลดแล้ว'), style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
            ]),
          ),
          Expanded(
            child: GridView.builder(
              key: const ValueKey('omni-gallery'),
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 4, crossAxisSpacing: 4),
              itemCount: items.length,
              itemBuilder: (ctx, i) => GestureDetector(
                key: ValueKey('omni-gallery-$i'),
                onTap: () => openNxImageViewer(ctx, urls, i, names: [for (final x in items) x.image.name]),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: ColoredBox(
                    color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                    child: ChatNetworkImage(urls: api.chatFileUrls(items[i].image.path!)),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Future<void> _moreMenu() async {
    final c = _conv;
    final me = _myId;
    final muted = c.isMutedBy(me);
    final pick = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) {
        Widget item(String v, IconData icon, String label, {String? hint, Color? color}) => ListTile(
              key: ValueKey('omni-more-$v'),
              leading: Icon(icon, color: color),
              title: Text(tr(label)),
              subtitle: hint == null ? null : Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.pop(ctx, v),
            );
        final cs = Theme.of(ctx).colorScheme;
        final imgs = omniChatImages(_messages).length;
        Widget tile(String v, IconData icon, String label, {bool on = false}) => Expanded(
              child: InkWell(
                key: ValueKey('omni-more-$v'),
                borderRadius: BorderRadius.circular(16),
                onTap: () => Navigator.pop(ctx, v),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: on ? cs.primaryContainer : cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
                      child: Icon(icon, size: 22, color: on ? cs.onPrimaryContainer : cs.accentInk),
                    ),
                    const SizedBox(height: 6),
                    Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(ctx).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: Row(children: [
                  tile('search', NxI.magnifyingGlass, 'ค้นหา'),
                  if (imgs > 0) tile('images', NxI.image, '${tr('รูปภาพ')} $imgs'),
                  if (_messages.isNotEmpty) tile('select', NxI.listChecks, 'เลือกหลายข้อความ'),
                  tile('pin', c.pinned ? NxI.pushPinSlash : NxI.pushPin, c.pinned ? 'เลิกปักหมุด' : 'ปักหมุด', on: c.pinned),
                  tile('mute', muted ? NxI.bellSlash : NxI.bell, muted ? 'เปิดเสียง' : 'ปิดเสียง', on: muted),
                ]),
              ),
              const Divider(height: 8),
              if (_aiOn('ai_next_action')) item('suggest', NxI.sparkle, 'AI แนะนำเคส', hint: tr('ไอแซคอ่านแชทแล้วแยกเรื่องที่ควรเปิดเคส'), color: cs.accentInk),
              if (_aiOn('ai_summarize') && _messages.isNotEmpty) item('summary', NxI.sparkle, 'สรุปแชทด้วย AI', color: cs.accentInk),
              if (omniCanAccountCases(context)) item('cases', NxI.buildings, 'ลูกค้า & เคส', hint: c.crmModule == 'account' ? c.crmLabel : tr('ผูก Account แล้วดูเคสที่ผ่านมา')),
              item('person', NxI.userCircle, c.isGroup ? 'ข้อมูลลูกค้า & สมาชิก' : 'ข้อมูลลูกค้า · ผูก CRM', hint: c.crmLabel),
              item('assign', NxI.userCheck, 'ผู้รับผิดชอบ', hint: c.assignedUserId == null ? tr('ยังไม่มอบหมาย') : (c.isMine(me) ? tr('คุณ') : c.assignedUserName)),
              if (_storeLink != null) ...[
                item('store', NxI.shoppingBag, 'คัดลอกลิงก์ร้าน (ผูกแชทนี้)', hint: tr('ลูกค้าสั่งซื้อแล้วออเดอร์จะผูกกับแชทนี้')),
                item('orders', NxI.receipt, 'ออเดอร์ของแชทนี้'),
              ],
              item('refresh', NxI.arrowsClockwise, 'รีเฟรช'),
            ]),
          ),
        );
      },
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'suggest':
        await _openCaseSuggestions();
      case 'select':
        _startSelect();
      case 'cases':
        await _openAccountCases();
      case 'images':
        await _openGallery();
      case 'search':
        if (!_searchOpen) _toggleSearch();
      case 'store':
        final link = _storeLink;
        if (link != null) {
          await Clipboard.setData(ClipboardData(text: link));
          _snack('คัดลอกลิงก์ร้านแล้ว — ออเดอร์จะผูกกับแชทนี้');
        }
      case 'orders':
        await nxPush<void>(context, WebSessionScreen(path: '/commercial-store/orders?social_conv=${Uri.encodeQueryComponent(widget.conversationId)}', title: tr('ออเดอร์ของแชทนี้')), root: true);
      case 'person':
        c.isGroup ? await _openInfo() : await _openMember();
      case 'assign':
        await _pickAssignee();
      case 'pin':
        await _patchQuick({'pinned': !c.pinned}, {'pinned': !c.pinned, 'pinned_at': c.pinned ? null : DateTime.now().toIso8601String()}, c.pinned ? 'เลิกปักหมุดแล้ว' : 'ปักหมุดแล้ว');
      case 'mute':
        await _patchQuick({'muted': !muted}, {
          'muted_by': !muted ? [...{...((c.raw['muted_by'] as List?) ?? const []).map((e) => '$e'), ?me}] : [for (final x in ((c.raw['muted_by'] as List?) ?? const [])) if ('$x' != me) x],
        }, muted ? 'เปิดแจ้งเตือนแล้ว' : 'ปิดแจ้งเตือนแชทนี้แล้ว');
      case 'summary':
        await _summarize();
      case 'refresh':
        await _refreshLatest(user: true);
        await _loadConversation();
    }
  }

  @override
  void dispose() {
    // Back to the conversation underneath (if any): its pushes stay quiet.
    if (OmniOpenConversation.id == widget.conversationId) OmniOpenConversation.id = _prevOpenConversation;
    for (final s in _subs) {
      s.cancel();
    }
    _queueSub?.cancel();
    _incoming.dispose();
    _presenceTimer?.cancel();
    _sendPresence('left');
    NxNetwork.instance.online.removeListener(_onOnline);
    _readTimer?.cancel();
    OmniUnread.instance.refreshSoon();
    _controller.dispose();
    _scroll.dispose();
    _searchC.dispose();
    super.dispose();
  }

  /// Another business was picked: this customer chat belongs to the old one.
  @override
  void onBusinessSwitched() {
    if (widget.embedded) return; // the inbox clears its own detail pane
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  // ---- loading

  Map<String, dynamic>? _business;

  /// The business record, for the store link / orders items (quiet on failure).
  Future<void> _loadBusiness() async {
    final bid = context.read<AppConfig>().session.businessId;
    if (bid == null) return;
    try {
      final b = await _api.getBusinessDetail(bid);
      if (mounted) setState(() => _business = b);
    } catch (_) {}
  }

  String? get _storeLink => omniStoreLink(WebSessionScreen.webOrigin(context.read<AppConfig>().apiBaseUrl), _business, widget.conversationId);

  Future<void> _loadDesk() async {
    try {
      final d = await _api.getOmniSettings();
      if (mounted) setState(() => _desk = OmniDeskSettings(d));
    } catch (_) {}
  }

  Future<void> _toggleNote(bool on) async {
    HapticFeedback.selectionClick();
    setState(() => _noteMode = on);
    if (on && _team == null) {
      try {
        final me = context.read<AppConfig>().session.userId;
        final users = await _api.getUsers(limit: 200);
        if (mounted) setState(() => _team = [for (final u in users) if ('${u['id']}' != me) {...u, 'user_id': u['id']}]);
      } catch (_) {
        if (mounted) setState(() => _team = const []);
      }
    }
  }

  /// Internal note (team only) with @mentions → POST notes.
  Future<void> _sendNote(String text, Map<String, String> mentions) async {
    final t = text.trim();
    if (t.isEmpty) return;
    final cid = _clientId();
    _controller.clear();
    _addLocal({..._me(), 'direction': 'note', 'message_type': 'note', 'id': cid, 'content': t, '_state': 'sending'});
    try {
      final note = await _api.addOmniNote(widget.conversationId, t, mentions: mentions.values.toList());
      if (!mounted) return;
      setState(() => _messages = omniMergeMessages(_messages, [{...note, 'client_id': cid}]));
    } catch (e) {
      if (!mounted) return;
      _setLocal(cid, {'_state': 'failed', '_note': true});
      _snack(formatApiError(e));
    }
  }

  Future<void> _setStatus(String status) async {
    String? reason;
    if (status == 'closed') {
      reason = await showOmniCloseReasonPicker(context, _desk?.closeReasons ?? const ['ขายได้', 'ไม่สนใจ', 'แก้ปัญหาแล้ว', 'อื่น ๆ']);
      if (reason == null || !mounted) return; // cancelled
    }
    HapticFeedback.mediumImpact();
    final before = _conv.status;
    _changed({'status': status, if (reason != null && reason.isNotEmpty) 'close_reason': reason});
    try {
      await _api.patchOmniConversation(widget.conversationId, {'status': status, if (reason != null && reason.isNotEmpty) 'close_reason': reason});
      _snack(status == 'closed' ? 'ปิดเรื่องแล้ว' : (status == 'pending' ? 'ตั้งเป็นรอดำเนินการแล้ว' : 'เปิดเรื่องอีกครั้งแล้ว'));
    } catch (e) {
      _changed({'status': before});
      _snack(formatApiError(e));
    }
  }

  Future<void> _loadAiFlags() async {
    final biz = context.read<AppConfig>().session.businessId ?? '';
    final hit = _aiFlags[biz];
    if (hit != null && DateTime.now().difference(hit.at) < const Duration(minutes: 10)) {
      setState(() => _ai = hit.flags);
      return;
    }
    try {
      final d = await _api.getAiSettings();
      final flags = d['settings'] is Map ? Map<String, dynamic>.from(d['settings'] as Map) : d;
      _aiFlags[biz] = (at: DateTime.now(), flags: flags);
      if (mounted) setState(() => _ai = flags);
    } catch (_) {}
  }

  Future<void> _loadConversation() async {
    try {
      final c = await _api.getOmniConversation(widget.conversationId);
      if (!mounted || c.isEmpty) return;
      setState(() => _conv = OmniConversation({..._conv.raw, ...c}));
    } catch (_) {
      // The inbox row is enough to chat.
    }
  }

  Future<void> _load({String? focus}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _api.getOmniMessages(widget.conversationId, limit: 40, focusMessageId: focus);
      if (!mounted) return;
      final list = page['list'] as List<Map<String, dynamic>>;
      final s = context.read<AppConfig>().session;
      final queued = await OmniSendQueue.instance.forConversation(widget.conversationId, userId: s.userId, businessId: s.businessId);
      if (!mounted) return;
      setState(() {
        _messages = omniMergeMessages(const [], [
          ...list,
          for (final q in queued)
            {
              ..._me(),
              'id': q['client_id'],
              'content': q['content'] ?? '',
              'message_type': q['sticker'] != null ? 'sticker' : 'text',
              '_state': 'queued',
              if (q['sticker'] is List) ...{
                '_sticker': q['sticker'],
                'attachments': [
                  {'url': omniStickerUrl('${(q['sticker'] as List).last}'), 'kind': 'sticker', 'file_name': 'sticker.png', 'mime_type': 'image/png'},
                ],
              },
            },
        ]);
        _hasMore = page['has_more'] == true;
        _dividerBeforeId = page['unread_divider_before_id']?.toString();
        _loading = false;
        _highlightId = focus;
      });
      if (_conv.unread > 0) _changed({'unread_count': 0});
      OmniUnread.instance.refreshSoon();
      _autoHydrate();
      if (focus != null) {
        Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _highlightId = null);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e;
        });
      }
    }
  }

  /// [user]: the agent asked for it (⋯ → รีเฟรช) — say so when it fails;
  /// background refreshes stay quiet and try again on the next event.
  Future<void> _refreshLatest({bool user = false}) async {
    try {
      final page = await _api.getOmniMessages(widget.conversationId, limit: 30);
      if (!mounted) return;
      setState(() => _messages = omniMergeMessages(_messages, page['list'] as List<Map<String, dynamic>>));
    } catch (e) {
      if (user) _snack('${tr('โหลดข้อความล่าสุดไม่สำเร็จ')} — ${tr(formatApiError(e))}');
    }
  }

  Future<void> _loadOlder() async {
    if (_loadingOlder || !_hasMore || _messages.isEmpty) return;
    final oldest = _messages.firstWhere((m) => m.localState == null, orElse: () => _messages.first);
    setState(() => _loadingOlder = true);
    try {
      final page = await _api.getOmniMessages(widget.conversationId, limit: 40, beforeId: oldest.id);
      if (!mounted) return;
      setState(() {
        _messages = omniMergeMessages(_messages, page['list'] as List<Map<String, dynamic>>);
        _hasMore = page['has_more'] == true;
      });
      _autoHydrate();
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  /// Media the platform keeps only for a while (LINE): fetch it into File Manager as soon as the
  /// message is on screen, instead of waiting for a tap. Once per message per visit.
  Future<void> _autoHydrate() async {
    const media = {'image', 'video', 'audio', 'file'};
    final ids = [
      for (final m in _messages)
        if (!m.outgoing && m.localState == null && !m.unsent && media.contains(m.type) && m.attachments.isEmpty && !_hydrateTried.contains(m.id)) m.id,
    ].take(10).toList();
    if (ids.isEmpty) return;
    _hydrateTried.addAll(ids);
    try {
      await _api.hydrateOmniMediaBatch(widget.conversationId, ids);
      if (mounted) await _refreshLatest();
    } catch (_) {
      // Tap to load still works.
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 400) _loadOlder();
    if (_scroll.offset < 60 && _newBelow > 0) setState(() => _newBelow = 0);
  }

  bool get _atBottom => !_scroll.hasClients || _scroll.offset < 120;

  void _jumpToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(0, duration: nxMotion(context, 320), curve: NxMotion.settleCurve);
    setState(() => _newBelow = 0);
  }

  void _changed(Map<String, dynamic> patch) {
    setState(() => _conv = OmniConversation({..._conv.raw, ...patch}));
    widget.onChanged?.call(patch);
    if (patch.containsKey('crm_related_id') || patch.containsKey('crm_related_module')) _loadOpenCases();
  }

  // ---- realtime

  void _onRealtimeMessage(RealtimeEvent e) {
    if ('${e.data['conversation_id']}' != widget.conversationId) return;
    final m = e.data['message'];
    if (m is! Map) return;
    final raw = Map<String, dynamic>.from(m);
    final incoming = raw['direction'] == 'in' || raw['direction'] == null;
    setState(() {
      _messages = omniMergeMessages(_messages, [raw]);
      if (incoming && !_atBottom) _newBelow++;
    });
    if (incoming) {
      _incoming.value++;
      HapticFeedback.lightImpact();
      // Still on screen: keep it read on the server too (debounced).
      _readTimer?.cancel();
      _readTimer = Timer(const Duration(seconds: 2), () => _api.getOmniMessages(widget.conversationId, limit: 1).catchError((_) => <String, dynamic>{}));
      if (_aiSuggestions != null) setState(() => _aiSuggestions = null);
    }
  }

  // Uses fields read when the screen opened: also called from dispose (no context lookups there).
  void _sendPresence(String state) {
    RealtimeService.instance.emit('social:presence', {
      'conversation_id': int.tryParse(widget.conversationId) ?? widget.conversationId,
      'state': state,
      'name': _myName,
    });
  }

  void _onPresence(RealtimeEvent e) {
    if ('${e.data['conversation_id']}' != widget.conversationId) return;
    final uid = '${e.data['user_id'] ?? ''}';
    if (uid.isEmpty || uid == _myId) return;
    final state = '${e.data['state'] ?? ''}';
    setState(() {
      if (state == 'left') {
        _presence.remove(uid);
      } else {
        _presence[uid] = (name: '${e.data['name'] ?? ''}'.trim().isEmpty ? tr('เพื่อนร่วมทีม') : '${e.data['name']}', state: state, at: DateTime.now());
      }
    });
  }

  Widget _presenceBanner() {
    if (_presence.isEmpty) return const SizedBox(width: double.infinity);
    final typing = _presence.values.where((p) => p.state == 'typing').toList();
    final names = (typing.isNotEmpty ? typing : _presence.values.toList()).map((p) => p.name).toList();
    final who = names.length > 2 ? '${names.take(2).join(', ')} +${names.length - 2}' : names.join(', ');
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('omni-presence'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: (typing.isNotEmpty ? const Color(0xFFF59E0B) : cs.accentInk).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        Icon(typing.isNotEmpty ? NxI.pencilSimple : NxI.eye, size: 16, color: typing.isNotEmpty ? const Color(0xFFB45309) : cs.accentInk),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            typing.isNotEmpty ? '$who ${tr('กำลังพิมพ์ตอบลูกค้า…')}' : '$who ${tr('กำลังดูแชทนี้อยู่')}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: typing.isNotEmpty ? const Color(0xFFB45309) : cs.accentInk),
          ),
        ),
      ]),
    );
  }

  void _onRealtimeConversation(RealtimeEvent e) {
    final c = e.data['conversation'];
    if (c is! Map || '${c['id']}' != widget.conversationId) return;
    final patch = Map<String, dynamic>.from(c)..removeWhere((_, v) => v == null);
    patch.remove('unread_count');
    setState(() => _conv = OmniConversation({..._conv.raw, ...patch}));
  }

  void _onOnline() {
    if (!NxNetwork.instance.online.value) return;
    // Back online: text / stickers wait in the phone's queue; files that failed offline retry here.
    final s = context.read<AppConfig>().session;
    unawaited(OmniSendQueue.instance.flush(_api, userId: s.userId, businessId: s.businessId));
    for (final m in _messages.where((m) => m.failed && m.raw['_offline'] == true).toList()) {
      _retry(m);
    }
  }

  void _onQueueSent(({String clientId, String conversationId, Map<String, dynamic> result}) e) {
    if (!mounted || e.conversationId != widget.conversationId) return;
    final msg = e.result['message'];
    if (msg is Map) {
      setState(() => _messages = omniMergeMessages(_messages, [
            {...Map<String, dynamic>.from(msg), 'client_id': e.clientId, if (e.result['delivered'] == false) '_delivered': false},
          ]));
    } else {
      _setLocal(e.clientId, {'_state': 'failed'});
      if (e.result['error'] != null) _snack('${e.result['error']}');
    }
  }

  // ---- sending

  void _snack(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(t))));
  }

  String _clientId() => 'local-${DateTime.now().microsecondsSinceEpoch}-${_localSeq++}';

  void _addLocal(Map<String, dynamic> raw) {
    setState(() => _messages = omniMergeMessages(_messages, [raw]));
    _jumpToBottom();
  }

  void _setLocal(String clientId, Map<String, dynamic> patch) {
    setState(() {
      _messages = [for (final m in _messages) m.id == clientId ? OmniMessage({...m.raw, ...patch}) : m];
    });
  }

  /// Sends one prepared body; [local] is the optimistic bubble already shown.
  /// [queue] (text / sticker): saved on the phone when offline and sent when back online.
  Future<void> _deliver(String clientId, Future<Map<String, dynamic>> Function() send, {Map<String, dynamic>? queue}) async {
    if (!NxNetwork.instance.online.value) {
      if (queue != null) {
        final s = context.read<AppConfig>().session;
        await OmniSendQueue.instance.add({
          ...queue,
          'client_id': clientId,
          'conversation_id': widget.conversationId,
          'user_id': s.userId,
          'business_id': s.businessId,
          'sent_at': DateTime.now().toIso8601String(),
        });
        _setLocal(clientId, {'_state': 'queued'});
      } else {
        _setLocal(clientId, {'_state': 'failed', '_offline': true});
      }
      return;
    }
    try {
      final res = await send();
      if (!mounted) return;
      final msg = res['message'];
      if (msg is Map) {
        setState(() {
          _messages = omniMergeMessages(_messages, [
            {
              ...Map<String, dynamic>.from(msg),
              'client_id': clientId,
              if (res['delivered'] == false) '_delivered': false,
              if (res['platform_error'] != null) '_platform_error': '${res['platform_error']}',
            },
          ]);
        });
        HapticFeedback.lightImpact();
        if (res['delivered'] == false) _snack('${tr('ส่งถึงลูกค้าไม่สำเร็จ')}: ${res['platform_error'] ?? ''}');
      } else {
        _setLocal(clientId, {'_state': null});
        unawaited(_refreshLatest());
      }
    } catch (e) {
      if (!mounted) return;
      _setLocal(clientId, {'_state': 'failed'});
      _snack(formatApiError(e));
    }
  }

  Map<String, dynamic> _me() {
    final s = context.read<AppConfig>().session;
    return {'direction': 'out', 'sent_by_display_name': s.displayName, 'sent_at': DateTime.now().toIso8601String()};
  }

  Future<void> _sendText(String text, [Map<String, String> picked = const {}]) async {
    final t = text.trim();
    final mentions = omniIsLineGroup(_conv) ? omniMentionsFor(t, picked) : const <Map<String, String>>[];
    if (t.isEmpty) return;
    final cid = _clientId();
    final reply = _replyTo;
    _controller.clear();
    setState(() {
      _replyTo = null;
      _aiSuggestions = null;
    });
    _addLocal({
      ..._me(),
      'id': cid,
      'content': t,
      'message_type': 'text',
      '_state': 'sending',
      '_body': {'content': t, 'reply': reply?['id']},
      if (mentions.isNotEmpty) 'metadata': {'mentions': mentions},
      if (reply != null) 'reply_to': {'content': reply['content'], 'message_type': reply['message_type']},
    });
    await _deliver(cid, () => _api.sendOmniMessage(widget.conversationId, content: t, replyToId: reply?['id']?.toString(), mentions: mentions), queue: {'content': t, 'reply_to': reply?['id']});
  }

  Future<void> _sendFiles(List<ChatPickedFile> files) async {
    for (final f in files) {
      final cid = _clientId();
      final lower = f.name.toLowerCase();
      final kind = RegExp(r'\.(jpe?g|png|gif|webp|heic)$').hasMatch(lower)
          ? 'image'
          : RegExp(r'\.(mp4|mov|m4v)$').hasMatch(lower)
              ? 'video'
              : RegExp(r'\.(m4a|aac|mp3|wav|ogg|opus)$').hasMatch(lower)
                  ? 'audio'
                  : 'file';
      _addLocal({..._me(), 'id': cid, 'content': '', 'message_type': kind, '_state': 'sending', '_file': f, 'attachments': const []});
      await _deliver(cid, () => _uploadAndSend(cid, f));
    }
  }

  /// Upload to File Manager (progress on the bubble), then send with its `file_id`.
  Future<Map<String, dynamic>> _uploadAndSend(String cid, ({Uint8List bytes, String name}) f) async {
    var shown = -1;
    final fileId = await _api.uploadOmniFile(
      MultipartFile.fromBytes(f.bytes, filename: f.name),
      onSendProgress: (sent, total) {
        if (total <= 0 || !mounted) return;
        final pct = (sent * 20 ~/ total); // 5% steps
        if (pct == shown) return;
        shown = pct;
        _setLocal(cid, {'_progress': sent / total});
      },
    );
    if (fileId == null) throw StateError('อัปโหลดไฟล์ไม่สำเร็จ');
    return _api.sendOmniMessage(widget.conversationId, fileId: fileId);
  }

  Future<void> _sendSticker() async {
    final pick = await showOmniStickerPicker(context);
    if (pick == null || !mounted) return;
    final (pkg, sid) = pick;
    final cid = _clientId();
    _addLocal({
      ..._me(),
      'id': cid,
      'content': '',
      'message_type': 'sticker',
      '_state': 'sending',
      '_sticker': [pkg, sid],
      'attachments': [
        {'url': omniStickerUrl(sid), 'kind': 'sticker', 'file_name': 'sticker.png', 'mime_type': 'image/png'},
      ],
    });
    await _deliver(cid, () => _api.sendOmniMessage(widget.conversationId, stickerPackageId: pkg, stickerId: sid), queue: {'sticker': [pkg, sid]});
  }

  /// A file that is already in File Manager: no upload, send by `file_id`.
  Future<void> _sendFromFileManager() async {
    final f = await showOmniFileManagerPicker(context);
    if (f == null || !mounted) return;
    final fileId = f['id'] is num ? (f['id'] as num).toInt() : int.tryParse('${f['id']}');
    if (fileId == null) return;
    final name = '${f['file_name'] ?? f['name'] ?? 'file'}';
    final mime = '${f['mime_type'] ?? ''}';
    final cid = _clientId();
    _addLocal({
      ..._me(),
      'id': cid,
      'content': '',
      'message_type': mime.startsWith('image/') ? 'image' : 'file',
      '_state': 'sending',
      '_fm': fileId,
      'attachments': [
        {'url': f['storage_path'] != null ? '/uploads/${f['storage_path']}' : f['url'], 'file_name': name, 'mime_type': mime, 'file_size': f['file_size']},
      ],
    });
    await _deliver(cid, () => _api.sendOmniMessage(widget.conversationId, fileId: fileId));
  }

  Future<void> _pickCoupon() async {
    final text = await showOmniCouponPicker(context);
    if (text == null || !mounted) return;
    _fillComposer(_controller.text.trim().isEmpty ? text : '${_controller.text.trim()}\n\n$text');
  }

  /// `{{customer_name}}` / `{{business_name}}` in saved replies (same as the web).
  String _applyVars(String text) {
    final s = context.read<AppConfig>().session;
    final vars = {'customer_name': _conv.name, 'business_name': s.businessName ?? ''};
    return text.replaceAllMapped(RegExp(r'\{\{(\w+)\}\}'), (m) => vars[m[1]] ?? m[0]!);
  }

  Future<void> _retry(OmniMessage m) async {
    final cid = m.id;
    _setLocal(cid, {'_state': 'sending', '_offline': false, '_progress': null});
    final body = m.raw['_body'];
    final file = m.raw['_file'];
    final sticker = m.raw['_sticker'];
    final fm = m.raw['_fm'];
    if (m.isNote) {
      setState(() => _messages = [for (final x in _messages) if (x.id != m.id) x]);
      await _sendNote(m.text, const {});
      return;
    }
    if (fm is int) {
      await _deliver(cid, () => _api.sendOmniMessage(widget.conversationId, fileId: fm));
    } else if (body is Map) {
      await _deliver(cid, () => _api.sendOmniMessage(widget.conversationId, content: '${body['content']}', replyToId: body['reply']?.toString()));
    } else if (file is ({Uint8List bytes, String name})) {
      await _deliver(cid, () => _uploadAndSend(cid, file));
    } else if (sticker is List && sticker.length == 2) {
      await _deliver(cid, () => _api.sendOmniMessage(widget.conversationId, stickerPackageId: '${sticker[0]}', stickerId: '${sticker[1]}'));
    }
  }

  // ---- composer extras

  void _onTyping() {
    final t = _controller.text;
    if (!_noteMode && t.trim().isNotEmpty && DateTime.now().difference(_lastTypingSent) > const Duration(seconds: 3)) {
      _lastTypingSent = DateTime.now();
      _sendPresence('typing');
    }
    final q = t.startsWith('/') && !t.contains('\n') ? t.substring(1) : null;
    if (q != _slashQuery) {
      setState(() => _slashQuery = q);
      if (q != null && _quickReplies == null) _loadQuickReplies();
    }
  }

  Future<void> _loadQuickReplies() async {
    try {
      final r = await _api.getOmniQuickReplies();
      if (mounted) setState(() => _quickReplies = r);
    } catch (_) {
      if (mounted) setState(() => _quickReplies = const []);
    }
  }

  void _fillComposer(String text) {
    _controller.text = text;
    _controller.selection = TextSelection.collapsed(offset: text.length);
    setState(() {
      _slashQuery = null;
      _aiSuggestions = null;
    });
  }

  String _transcript({int last = 14}) {
    final msgs = _messages.where((m) => m.localState == null && !m.unsent && !m.isNote).toList();
    final tail = msgs.length > last ? msgs.sublist(msgs.length - last) : msgs;
    return [
      for (final m in tail) '${m.outgoing ? 'เรา' : (m.senderName ?? 'ลูกค้า')}: ${m.text.isNotEmpty ? m.text : omniKindLabel(m.type)}',
    ].join('\n');
  }

  Future<void> _suggest() async {
    if (!await ensureAiConsent(context) || !mounted) return;
    final ctx = _transcript();
    if (ctx.trim().isEmpty) {
      _snack('ยังไม่มีข้อความให้ไอแซคช่วยร่าง');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _aiLoading = true;
      _aiSuggestions = const [];
    });
    final lang = L10n.isEn ? 'en' : 'th';
    final results = await Future.wait([
      _api.suggestOmniReply(ctx, tone: 'professional', language: lang).catchError((_) => ''),
      _api.suggestOmniReply(ctx, tone: 'friendly', language: lang).catchError((_) => ''),
      _api.suggestOmniReply(ctx, tone: 'friendly', language: lang, instruction: 'ตอบสั้นที่สุด 1 ประโยค').catchError((_) => ''),
    ]);
    if (!mounted) return;
    final uniq = <String>[];
    for (final r in results) {
      if (r.isNotEmpty && !uniq.contains(r)) uniq.add(r);
    }
    setState(() {
      _aiLoading = false;
      _aiSuggestions = uniq.isEmpty ? null : uniq;
    });
    if (uniq.isEmpty) _snack('ไอแซคร่างคำตอบไม่สำเร็จ ลองใหม่อีกครั้ง');
  }

  Future<void> _summarize() async {
    if (!await ensureAiConsent(context) || !mounted) return;
    final text = _transcript(last: 60);
    if (text.trim().isEmpty) {
      _snack('ยังไม่มีข้อความให้สรุป');
      return;
    }
    final future = _api.summarizeOmni(text);
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: FutureBuilder<String>(
            future: future,
            builder: (ctx, snap) {
              final theme = Theme.of(ctx);
              return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(NxI.sparkle, color: theme.colorScheme.accentInk),
                  const SizedBox(width: 8),
                  Text(tr('ไอแซคสรุปแชท'), style: theme.textTheme.titleMedium),
                ]),
                const SizedBox(height: 12),
                if (snap.connectionState != ConnectionState.done)
                  const NxSkeleton(child: NxSkeletonRows(count: 3))
                else if (snap.hasError)
                  Text(formatApiError(snap.error!), style: TextStyle(color: theme.colorScheme.error))
                else ...[
                  SelectableText(snap.data ?? '', key: const ValueKey('omni-summary-text'), style: theme.textTheme.bodyLarge),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: snap.data ?? ''));
                        Navigator.pop(ctx);
                        _snack('คัดลอกสรุปแล้ว');
                      },
                      icon: const Icon(NxI.copySimple, size: 18),
                      label: Text(tr('คัดลอก')),
                    ),
                  ),
                ],
              ]);
            },
          ),
        ),
      ),
    );
  }

  // ---- message actions

  Future<void> _messageActions(OmniMessage m) async {
    final media = m.attachments.where((a) => a.kind == 'image' || a.kind == 'video').toList();
    final pick = await showNxBlurPanel<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (m.localState == null && _conv.canSend && !_conv.chatbotOn && !m.isNote)
            ListTile(key: const ValueKey('omni-act-reply'), leading: const Icon(NxI.reply), title: Text(tr('ตอบกลับ')), onTap: () => Navigator.pop(ctx, 'reply')),
          if (m.text.isNotEmpty) ListTile(key: const ValueKey('omni-act-copy'), leading: const Icon(NxI.copySimple), title: Text(tr('คัดลอก')), onTap: () => Navigator.pop(ctx, 'copy')),
          if (m.localState == null && !m.isNote && (m.text.isNotEmpty || m.attachments.isNotEmpty))
            ListTile(key: const ValueKey('omni-act-forward'), leading: const Icon(NxI.shareNetwork), title: Text(tr('ส่งต่อไปแชทลูกค้าอื่น')), onTap: () => Navigator.pop(ctx, 'forward')),
          if (media.isNotEmpty) ListTile(key: const ValueKey('omni-act-save'), leading: const Icon(NxI.downloadSimple), title: Text(tr('บันทึกลงเครื่อง')), onTap: () => Navigator.pop(ctx, 'save')),
          if (omniSelectableMessage(m)) ...[
            ListTile(key: const ValueKey('omni-act-case'), leading: const Icon(NxI.briefcase), title: Text(tr('สร้างเคสจากข้อความนี้')), onTap: () => Navigator.pop(ctx, 'case')),
            ListTile(key: const ValueKey('omni-act-select'), leading: const Icon(NxI.listChecks), title: Text(tr('เลือกหลายข้อความ')), onTap: () => Navigator.pop(ctx, 'select')),
          ],
          if (m.failed) ListTile(key: const ValueKey('omni-act-retry'), leading: const Icon(NxI.arrowsClockwise), title: Text(tr('ส่งใหม่')), onTap: () => Navigator.pop(ctx, 'retry')),
          if (m.failed)
            ListTile(
              key: const ValueKey('omni-act-discard'),
              leading: Icon(NxI.trash, color: Theme.of(ctx).colorScheme.error),
              title: Text(tr('ลบข้อความที่ส่งไม่สำเร็จ')),
              onTap: () => Navigator.pop(ctx, 'discard'),
            ),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'reply':
        setState(() => _replyTo = m.raw);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.text));
        _snack('คัดลอกแล้ว');
      case 'forward':
        await _forward(m);
      case 'save':
        for (final a in media) {
          if (!mounted) break;
          await nxSaveMedia(context, _api.chatFileUrl(a.path), video: a.kind == 'video');
        }
      case 'retry':
        await _retry(m);
      case 'case':
        await _createCaseFromSelection([m]);
      case 'select':
        _startSelect(m);
      case 'discard':
        setState(() => _messages = [for (final x in _messages) if (x.id != m.id) x]);
    }
  }

  Future<void> _forward(OmniMessage m) async {
    List<OmniConversation> list;
    try {
      final page = await _api.getOmniConversations(limit: 200);
      list = [
        for (final c in page['list'] as List<Map<String, dynamic>>)
          if ('${c['id']}' != widget.conversationId) OmniConversation(c),
      ]..sort(omniCompare);
    } catch (e) {
      _snack(formatApiError(e));
      return;
    }
    if (!mounted) return;
    final target = await showModalBottomSheet<OmniConversation>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _ForwardSheet(list: list),
    );
    if (target == null || !mounted) return;
    try {
      final img = m.attachments.where((a) => a.kind == 'image').firstOrNull;
      final fileId = m.attachments.map((a) => a.raw['file_id']).whereType<num>().firstOrNull?.toInt();
      if (fileId != null) {
        await _api.sendOmniMessage(target.id, fileId: fileId);
      } else if (img?.path != null) {
        await _api.sendOmniMessage(target.id, imageUrl: _api.absoluteUrl(img!.path!));
      }
      if (m.text.isNotEmpty) await _api.sendOmniMessage(target.id, content: m.text);
      _snack('${tr('ส่งต่อแล้ว')}: ${target.name}');
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _loadMedia(OmniMessage m) async {
    try {
      await _api.hydrateOmniMedia(widget.conversationId, m.id);
      await _refreshLatest();
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  // ---- chatbot / info

  Future<void> _takeOverFromBot() async {
    HapticFeedback.mediumImpact();
    final before = _conv.raw;
    _changed({'chatbot_enabled': false, 'chatbot_active': false});
    try {
      final saved = await _api.patchOmniConversation(widget.conversationId, {'chatbot_enabled': false});
      if (saved.isNotEmpty && mounted) _changed(saved);
      _snack('รับช่วงต่อจากบอทแล้ว — ตอนนี้คุณตอบลูกค้าเองได้');
    } catch (e) {
      if (mounted) setState(() => _conv = OmniConversation(before));
      _snack(formatApiError(e));
    }
  }

  Future<void> _openInfo() async {
    await showOmniConversationInfo(
      context,
      conversation: _conv,
      onChanged: (patch) {
        if (mounted) _changed(patch);
      },
      onOpenConversation: (id) {
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OmniConversationScreen(conversationId: id)));
      },
      transcript: () => _transcript(last: 40),
    );
  }

  // ---- in-chat search

  Future<void> _runSearch(String q) async {
    if (q.trim().isEmpty) {
      setState(() => _searchHits = const []);
      return;
    }
    try {
      final hits = await _api.searchOmniInConversation(widget.conversationId, q.trim());
      if (mounted) setState(() => _searchHits = hits);
    } catch (e) {
      _snack(formatApiError(e));
    }
  }

  Future<void> _jumpTo(String messageId, {String? query}) async {
    setState(() {
      _searchOpen = false;
      _highlightQuery = query;
    });
    if (_messages.any((m) => m.id == messageId)) {
      setState(() => _highlightId = messageId);
      Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _highlightId = null);
      });
      return;
    }
    await _load(focus: messageId);
  }

  // ---- build

  void _toggleSearch() => setState(() {
        _searchOpen = !_searchOpen;
        if (!_searchOpen) {
          _searchC.clear();
          _searchHits = const [];
          _highlightQuery = null;
        }
      });

  PreferredSizeWidget _header() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = _conv;
    return AppBar(
      automaticallyImplyLeading: !widget.embedded,
      titleSpacing: widget.embedded ? 16 : 0,
      title: InkWell(
        key: const ValueKey('omni-conv-header'),
        onTap: _openInfo,
        borderRadius: BorderRadius.circular(12),
        // Tap the name for customer info (replaces the ⓘ button).
        child: Row(children: [
          OmniAvatar(conversation: c, size: 36),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Flexible(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                if (c.pinned) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(NxI.pushPin, size: 14, color: cs.accentInk)),
                if (c.isMutedBy(_myId)) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(NxI.bellSlash, size: 14, color: cs.onSurfaceVariant)),
                Padding(padding: const EdgeInsets.only(left: 2), child: Icon(NxI.caretRight, size: 14, color: cs.onSurfaceVariant)),
              ]),
              Text(
                [c.platform.label, ?c.channelName, if (c.isGroup) tr('กลุ่ม')].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: c.platform.color, fontWeight: FontWeight.w600),
              ),
            ]),
          ),
        ]),
      ),
      actions: [
        if (_aiOn('ai_next_action'))
          IconButton(key: const ValueKey('omni-conv-cases-ai'), tooltip: tr('AI แนะนำเคส'), icon: Icon(NxI.sparkle, color: cs.accentInk), onPressed: _openCaseSuggestions),
        if (_searchOpen)
          IconButton(key: const ValueKey('omni-conv-search'), tooltip: tr('ปิดการค้นหา'), icon: const Icon(NxI.x), onPressed: _toggleSearch),
        IconButton(key: const ValueKey('omni-conv-more'), tooltip: tr('เพิ่มเติม'), icon: const Icon(NxI.dotsThreeVertical), onPressed: _moreMenu),
      ],
    );
  }

  Widget _contextStrip() {
    final cs = Theme.of(context).colorScheme;
    final c = _conv;
    final me = context.read<AppConfig>().session.userId;
    final statusColor = switch (c.status) { 'closed' => cs.onSurfaceVariant, 'pending' => const Color(0xFFF59E0B), _ => const Color(0xFF16A34A) };
    final chips = <Widget>[
      PopupMenuButton<String>(
        key: const ValueKey('omni-strip-status'),
        tooltip: tr('สถานะ'),
        onSelected: _setStatus,
        itemBuilder: (ctx) => [
          if (!c.isClosed)
            PopupMenuItem(
              key: const ValueKey('omni-strip-close'),
              value: 'closed',
              child: Row(children: [Icon(NxI.archive, size: 18, color: cs.accentInk), const SizedBox(width: 10), Text(tr('ปิดเรื่อง'), style: const TextStyle(fontWeight: FontWeight.w700))]),
            ),
          if (!c.isClosed) const PopupMenuDivider(height: 8),
          for (final (k, l) in kOmniStatuses) CheckedPopupMenuItem(value: k, checked: c.status == k, child: Text(tr(l))),
        ],
        child: Chip(
          avatar: NxDot(color: statusColor),
          label: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(tr(omniStatusLabel(c.status))),
            const SizedBox(width: 2),
            Icon(NxI.caretDown, size: 14, color: cs.onSurfaceVariant),
          ]),
          visualDensity: VisualDensity.compact,
        ),
      ),
      _assigneeChip(c, me),
      if (omniCanAccountCases(context))
        ActionChip(
          key: const ValueKey('omni-strip-cases'),
          avatar: Icon(NxI.buildings, size: 16, color: cs.accentInk),
          label: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(tr('ลูกค้า & เคส')),
            if ((_openCases ?? 0) > 0) ...[
              const SizedBox(width: 6),
              Container(
                key: const ValueKey('omni-strip-cases-badge'),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: const Color(0xFFF59E0B), borderRadius: BorderRadius.circular(99)),
                child: Text('$_openCases', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF3B2300))),
              ),
            ],
          ]),
          visualDensity: VisualDensity.compact,
          onPressed: _openAccountCases,
        ),
      if (c.isClosed && c.closeReason != null)
        Chip(label: Text(tr(c.closeReason!)), avatar: Icon(NxI.archive, size: 14, color: cs.onSurfaceVariant), visualDensity: VisualDensity.compact),
      if (c.csatScore != null)
        Chip(
          key: const ValueKey('omni-strip-csat'),
          avatar: const Icon(NxI.star, size: 14, color: Color(0xFFF59E0B)),
          label: Text('${c.csatScore}/5'),
          visualDensity: VisualDensity.compact,
        ),
      if (c.slaOverdue)
        Chip(
          key: const ValueKey('omni-strip-overdue'),
          avatar: Icon(NxI.clock, size: 16, color: cs.error),
          label: Text(tr('เกินเวลาตอบ'), style: TextStyle(color: cs.error)),
          visualDensity: VisualDensity.compact,
        ),
      for (final l in c.labels)
        Chip(
          label: Text(l, style: TextStyle(color: _desk?.colorOf(l) ?? cs.accentInk, fontWeight: FontWeight.w600)),
          side: BorderSide(color: (_desk?.colorOf(l) ?? cs.accentInk).withValues(alpha: 0.5)),
          visualDensity: VisualDensity.compact,
        ),
      if (c.crmLabel != null && !(c.crmModule == 'account' && omniCanAccountCases(context)))
        ActionChip(
          key: const ValueKey('omni-strip-crm'),
          avatar: Icon(NxI.link, size: 16, color: cs.accentInk),
          label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 180), child: Text(c.crmLabel!, overflow: TextOverflow.ellipsis)),
          visualDensity: VisualDensity.compact,
          onPressed: _openInfo,
        )
      else if (c.crmLabel == null)
        ActionChip(
          key: const ValueKey('omni-strip-link'),
          avatar: Icon(NxI.link, size: 16, color: cs.accentInk),
          label: Text(tr('ผูก CRM')),
          visualDensity: VisualDensity.compact,
          onPressed: _openInfo,
        ),
    ];
    return SizedBox(
      height: 44,
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: Row(children: [for (final w in chips) Padding(padding: const EdgeInsets.only(right: 6), child: w)]),
      ),
    );
  }

  /// "ผู้รับผิดชอบ · ชื่อ (ฉัน)" — tap to change; unassigned: "รับเรื่องเอง" + picker.
  Widget _assigneeChip(OmniConversation c, String? me) {
    final cs = Theme.of(context).colorScheme;
    if (c.assignedUserId == null) {
      return ActionChip(
        key: const ValueKey('omni-strip-take'),
        avatar: const Icon(NxI.userCheck, size: 16, color: Color(0xFF16A34A)),
        label: Text(tr('รับเรื่องเอง')),
        side: BorderSide(color: cs.outline, style: BorderStyle.solid),
        visualDensity: VisualDensity.compact,
        onPressed: () async {
          final s = context.read<AppConfig>().session;
          HapticFeedback.mediumImpact();
          final patch = {'assigned_user_id': int.tryParse(s.userId ?? '') ?? s.userId, 'assigned_user_name': s.displayName};
          _changed({...patch, 'assigned_at': DateTime.now().toIso8601String()});
          try {
            await _api.patchOmniConversation(widget.conversationId, patch);
          } catch (e) {
            _changed({'assigned_user_id': null, 'assigned_user_name': null, 'assigned_at': null});
            _snack(formatApiError(e));
          }
        },
      );
    }
    final mine = c.isMine(me);
    final name = mine ? tr('ฉัน') : (c.assignedUserName ?? '#${c.assignedUserId}');
    final at = c.assignedAt;
    return Tooltip(
      message: at == null ? tr('ผู้รับผิดชอบ') : '${tr('ผู้รับผิดชอบ')} · ${tr('มอบหมายเมื่อ')} ${at.day}/${at.month} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
      child: ActionChip(
        key: const ValueKey('omni-strip-assignee'),
        avatar: NxAvatar(label: c.assignedUserName ?? '?', size: 20),
        label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 140), child: Text(name, overflow: TextOverflow.ellipsis)),
        side: mine ? const BorderSide(color: Color(0xFF16A34A)) : null,
        visualDensity: VisualDensity.compact,
        onPressed: _pickAssignee,
      ),
    );
  }

  Widget _botBanner() {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('omni-bot-banner'),
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [cs.tertiaryContainer, cs.primaryContainer]),
        borderRadius: BorderRadius.circular(18),
      ),
      child: SafeArea(
        top: false,
        child: Row(children: [
          Icon(NxI.robot, color: cs.onTertiaryContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(tr('บอทกำลังตอบลูกค้า'), style: TextStyle(fontWeight: FontWeight.w700, color: cs.onTertiaryContainer)),
              Text(tr('รับช่วงต่อเพื่อพิมพ์ตอบเอง'), style: TextStyle(fontSize: 12, color: cs.onTertiaryContainer.withValues(alpha: 0.8))),
            ]),
          ),
          FilledButton(key: const ValueKey('omni-bot-takeover'), onPressed: _takeOverFromBot, child: Text(tr('รับช่วงต่อ'))),
        ]),
      ),
    );
  }

  Widget _readOnlyBanner() {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        key: const ValueKey('omni-readonly'),
        margin: const EdgeInsets.all(10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Icon(NxI.info, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(child: Text(tr('ช่องทางนี้ยังตอบกลับจากแอปไม่ได้ — ดูข้อความได้อย่างเดียว'))),
        ]),
      ),
    );
  }

  /// "ตอบลูกค้า | โน้ตภายใน" — a small two-way switch; notes go to the team only.
  Widget _modeBar() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    const amber = Color(0xFFF59E0B);
    Widget seg(bool v, IconData icon, String label) {
      final on = _noteMode == v;
      final fg = on ? (v ? (dark ? const Color(0xFFFCD34D) : const Color(0xFF92400E)) : cs.accentInk) : cs.onSurfaceVariant;
      return Semantics(
        selected: on,
        button: true,
        child: InkWell(
          key: ValueKey('omni-mode-${v ? 'note' : 'reply'}'),
          borderRadius: BorderRadius.circular(99),
          onTap: on ? null : () {
            HapticFeedback.selectionClick();
            _toggleNote(v);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: on ? (v ? amber.withValues(alpha: dark ? 0.22 : 0.18) : cs.surface) : Colors.transparent,
              borderRadius: BorderRadius.circular(99),
              boxShadow: on && !v && !dark ? [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 4, offset: const Offset(0, 1))] : null,
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 6),
              Text(tr(label), style: TextStyle(fontSize: 13, fontWeight: on ? FontWeight.w700 : FontWeight.w500, color: fg)),
            ]),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Row(children: [
        Container(
          key: const ValueKey('omni-mode'),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: cs.surfaceContainerHighest.withValues(alpha: dark ? 0.7 : 1), borderRadius: BorderRadius.circular(99)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            seg(false, NxI.chatCircle, 'ตอบลูกค้า'),
            seg(true, NxI.lock, 'โน้ตภายใน'),
          ]),
        ),
        const SizedBox(width: 10),
        if (_noteMode)
          Flexible(
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(NxI.eyeSlash, size: 14, color: cs.onSurfaceVariant),
              const SizedBox(width: 4),
              Flexible(child: Text(tr('ลูกค้าไม่เห็น'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant), overflow: TextOverflow.ellipsis)),
            ]),
          ),
      ]),
    );
  }

  Widget _composer({bool note = false}) {
    final c = _conv;
    if (note) {
      return KeyedSubtree(
        key: const ValueKey('omni-note-composer'),
        child: ChatComposer(
          accent: const Color(0xFFF59E0B),
          controller: _controller,
          draftKey: 'omni_note_${context.read<AppConfig>().businessScope}_${widget.conversationId}',
          members: _team ?? const [],
          formatting: false,
          showLocation: false,
          hintText: 'โน้ตทีม… พิมพ์ @ ถึงเพื่อน',
          onSend: _sendNote,
          onFiles: (_) async => _snack('โน้ตภายในแนบไฟล์ไม่ได้'),
          onVoice: (_, _) async => _snack('โน้ตภายในแนบไฟล์ไม่ได้'),
        ),
      );
    }
    final cs = Theme.of(context).colorScheme;
    final scope = context.read<AppConfig>().businessScope;
    Widget? above;
    if (_slashQuery != null && _quickReplies != null) {
      above = OmniQuickReplyList(items: _quickReplies!, query: _slashQuery!, onPick: (t) => _fillComposer(_applyVars(t)));
    } else if (_aiSuggestions != null) {
      above = OmniSuggestionBar(loading: _aiLoading, suggestions: _aiSuggestions!, onPick: _fillComposer, onClose: () => setState(() => _aiSuggestions = null));
    }
    final lineGroup = omniIsLineGroup(c);
    return ChatComposer(
      controller: _controller,
      draftKey: 'omni_draft_${scope}_${widget.conversationId}',
      // LINE groups: @ mentions a member (sent as a real LINE mention).
      members: lineGroup ? omniMentionCandidates(_groupMembers) : const [],
      formatting: false,
      hintText: lineGroup && _groupMembers.isNotEmpty ? '@ สมาชิก · / คำตอบด่วน' : 'พิมพ์ / ใช้คำตอบด่วน',
      above: above,
      replyTo: _replyTo == null
          ? null
          : {
              'sender_name': OmniMessage(_replyTo!).outgoing ? tr('เรา') : (OmniMessage(_replyTo!).senderName ?? c.name),
              'body': OmniMessage(_replyTo!).text.isEmpty ? tr(omniKindLabel(OmniMessage(_replyTo!).type)) : OmniMessage(_replyTo!).text,
            },
      onCancelReply: () => setState(() => _replyTo = null),
      extraAttach: [
        ChatAttachExtra(key: 'file-manager', icon: NxI.folder, label: 'คลังไฟล์', color: const Color(0xFF6366F1), onTap: _sendFromFileManager),
        ChatAttachExtra(key: 'coupon', icon: NxI.ticket, label: 'คูปอง', color: const Color(0xFFEC4899), onTap: _pickCoupon),
      ],
      extraTools: [
        if (_aiOn('ai_suggest_reply')) IconButton(
          key: const ValueKey('omni-ai-suggest'),
          tooltip: tr('ไอแซคช่วยร่างคำตอบ'),
          visualDensity: VisualDensity.compact,
          icon: Icon(NxI.wandSparkles, size: 20, color: cs.accentInk),
          onPressed: _aiLoading ? null : _suggest,
        ),
        if (c.platformId == 'line')
          IconButton(
            key: const ValueKey('omni-sticker-btn'),
            tooltip: tr('สติกเกอร์'),
            visualDensity: VisualDensity.compact,
            icon: Icon(NxI.sticker, size: 20, color: cs.onSurfaceVariant),
            onPressed: _sendSticker,
          ),
      ],
      onSend: _sendText,
      onFiles: _sendFiles,
      onVoice: (file, _) => _sendFiles([(bytes: file.bytes, name: file.name.endsWith('.m4a') ? file.name : '${file.name}.m4a')]),
    );
  }

  String _dayLabel(DateTime? d) {
    if (d == null) return '';
    final now = thaiNow();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'วันนี้';
    if (diff == 1) return 'เมื่อวาน';
    const mo = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
    return '${d.day} ${mo[d.month - 1]} ${d.year + 543}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = _conv;

    // Rows top → bottom; built lazily by a reversed list.
    final rows = <Widget Function()>[];
    final keys = <String>[];
    String? prevDay;
    String? prevSender;
    final filter = _memberFilter;
    final shownMessages = filter == null ? _messages : [for (final m in _messages) if (!m.outgoing && !m.isNote && m.senderId == filter.id) m];
    for (var i = 0; i < shownMessages.length; i++) {
      final m = shownMessages[i];
      final day = _dayLabel(m.at);
      if (day.isNotEmpty && day != prevDay) {
        keys.add('day:$day');
        rows.add(() => Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: theme.brightness == Brightness.dark ? const Color(0xFF2B2B33) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(tr(day), style: theme.textTheme.labelSmall),
                ),
              ),
            ));
        prevSender = null;
      }
      prevDay = day;
      if (_dividerBeforeId != null && m.id == _dividerBeforeId) {
        keys.add('divider');
        rows.add(() => OmniUnreadDivider(color: c.platform.color));
      }
      final sender = '${m.outgoing}:${m.senderName}';
      final showSender = sender != prevSender;
      prevSender = sender;
      keys.add('m:${m.id}');
      rows.add(() => _messageRow(m, OmniMessageBubble(
            key: ValueKey('omni-msg-${m.id}'),
            message: m,
            platform: c.platform,
            group: c.isGroup,
            showSender: showSender,
            highlighted: _highlightId == m.id,
            highlightQuery: _highlightQuery,
            onLongPress: () => _messageActions(m),
            onRetry: () => _retry(m),
            onLoadMedia: () => _loadMedia(m),
            onSwipeReply: c.canSend && !c.chatbotOn && !m.isNote ? () => setState(() => _replyTo = m.raw) : null,
            onSenderTap: m.outgoing || m.isNote
                ? null
                : c.isGroup
                    ? (m.senderId != null ? () => _openMember(memberId: m.senderId, name: m.senderName, picture: m.senderPicture) : null)
                    : () => _openMember(),
            customer: c.isGroup ? null : (name: c.name, picture: c.pictureUrl),
            onReplyTap: () {
              final rid = m.replyTo?['id']?.toString();
              if (rid != null) _jumpTo(rid);
            },
          )));
    }
    if (_loadingOlder) {
      keys.insert(0, 'loader');
      rows.insert(0, () => const Padding(padding: EdgeInsets.all(8), child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))));
    }
    final index = {for (var i = 0; i < keys.length; i++) keys[i]: i};

    final list = _loading && _messages.isEmpty
        ? const NxSkeletonChat()
        : _error != null && _messages.isEmpty
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(formatApiError(_error!), textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  FilledButton.tonal(onPressed: () => _load(), child: Text(tr('ลองใหม่'))),
                ]),
              )
            : _messages.isEmpty
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(NxI.chatsCircle, size: 48, color: c.platform.color),
                      const SizedBox(height: 8),
                      Text(tr('ยังไม่มีข้อความ'), style: theme.textTheme.bodyLarge),
                    ]),
                  )
                : ListView.builder(
                    key: const ValueKey('omni-messages'),
                    controller: _scroll,
                    reverse: true,
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    itemCount: rows.length,
                    findChildIndexCallback: (key) {
                      if (key is! ValueKey<String>) return null;
                      final i = index[key.value];
                      return i == null ? null : rows.length - 1 - i;
                    },
                    itemBuilder: (context, i) {
                      final j = rows.length - 1 - i;
                      return KeyedSubtree(key: ValueKey<String>(keys[j]), child: rows[j]());
                    },
                  );

    return PopScope(
      canPop: !_selectMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectMode) _exitSelect();
      },
      child: Scaffold(
      appBar: _header(),
      body: Column(children: [
        AnimatedSize(
          duration: nxMotion(context, 180),
          child: _searchOpen
              ? Column(mainAxisSize: MainAxisSize.min, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                    child: TextField(
                      key: const ValueKey('omni-in-chat-search'),
                      controller: _searchC,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onSubmitted: _runSearch,
                      decoration: InputDecoration(hintText: tr('ค้นหาในแชทนี้'), prefixIcon: const Icon(NxI.magnifyingGlass), isDense: true),
                    ),
                  ),
                  if (_searchHits.isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: ListView(shrinkWrap: true, children: [
                        for (final h in _searchHits)
                          ListTile(
                            dense: true,
                            leading: Icon(NxI.chatCircle, size: 18, color: c.platform.color),
                            title: OmniHighlightText(text: '${h['content'] ?? ''}', query: _searchC.text),
                            subtitle: Text(OmniMessage(h).at == null ? '' : _dayLabel(OmniMessage(h).at)),
                            onTap: () => _jumpTo('${h['id']}', query: _searchC.text),
                          ),
                      ]),
                    ),
                ])
              : const SizedBox(width: double.infinity),
        ),
        AnimatedSize(duration: nxMotion(context, 200), child: _presenceBanner()),
        _contextStrip(),
        if (filter != null)
          Material(
            key: const ValueKey('omni-member-filter-bar'),
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
              child: Row(children: [
                Icon(NxI.funnel, size: 16, color: Theme.of(context).colorScheme.onSecondaryContainer),
                const SizedBox(width: 8),
                Expanded(child: Text('${tr('เฉพาะข้อความของ')} ${filter.name} · ${shownMessages.length}', maxLines: 1, overflow: TextOverflow.ellipsis)),
                TextButton(key: const ValueKey('omni-member-filter-clear'), onPressed: () => setState(() => _memberFilter = null), child: Text(tr('แสดงทั้งหมด'))),
              ]),
            ),
          ),
        Expanded(
          child: Stack(children: [
            Positioned.fill(child: list),
            Positioned(
              right: 14,
              bottom: 12,
              child: AnimatedScale(
                scale: _newBelow > 0 ? 1 : 0,
                duration: nxMotion(context, 220),
                curve: Curves.easeOutBack,
                child: FloatingActionButton.small(
                  key: const ValueKey('omni-jump-new'),
                  heroTag: null,
                  backgroundColor: c.platform.color,
                  foregroundColor: Colors.white,
                  onPressed: _jumpToBottom,
                  child: Badge(
                    isLabelVisible: _newBelow > 0,
                    label: Text('$_newBelow'),
                    child: const Icon(NxI.arrowDown),
                  ),
                ),
              ),
            ),
          ]),
        ),
        if (_selectMode)
          _selectionBar()
        else ...[
        _modeBar(),
        if (_noteMode)
          _composer(note: true)
        else if (!c.canSend)
          _readOnlyBanner()
        else if (c.chatbotOn)
          _botBanner()
        else
          _composer(),
        ],
      ]),
    ),
    );
  }
}

class _ForwardSheet extends StatefulWidget {
  const _ForwardSheet({required this.list});
  final List<OmniConversation> list;

  @override
  State<_ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardSheetState extends State<_ForwardSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final rows = widget.list.where((c) => omniTextMatch(c, _q) && c.canSend).toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            autofocus: false,
            onChanged: (v) => setState(() => _q = v),
            decoration: InputDecoration(hintText: tr('ส่งต่อให้ลูกค้า…'), prefixIcon: const Icon(NxI.magnifyingGlass), isDense: true),
          ),
        ),
        Expanded(
          child: ListView(children: [
            for (final c in rows)
              ListTile(
                key: ValueKey('omni-forward-${c.id}'),
                leading: OmniAvatar(conversation: c, size: 36),
                title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(c.channelName ?? c.platform.label),
                onTap: () => Navigator.pop(context, c),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// Who looks after the chat: the owner first, then me, then the team A→Z. '' = unassign.
class _AssigneeSheet extends StatefulWidget {
  const _AssigneeSheet({required this.current, required this.currentName, required this.meId, required this.meName, required this.team});
  final String? current;
  final String? currentName;
  final String? meId;
  final String? meName;
  final List<Map<String, dynamic>> team;

  @override
  State<_AssigneeSheet> createState() => _AssigneeSheetState();
}

class _AssigneeSheetState extends State<_AssigneeSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final people = <({String id, String name})>[
      if (widget.meId != null) (id: widget.meId!, name: widget.meName ?? tr('ฉัน')),
      for (final u in widget.team) (id: '${u['id']}', name: userDisplayName(u)),
    ];
    people.sort((a, b) {
      int rank(({String id, String name}) p) => p.id == widget.current ? 0 : (p.id == widget.meId ? 1 : 2);
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    final q = _q.trim().toLowerCase();
    final shown = [for (final p in people) if (q.isEmpty || p.name.toLowerCase().contains(q)) p];
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.92,
      builder: (ctx, scroll) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Row(children: [
            Expanded(child: Text(tr('ผู้รับผิดชอบแชทนี้'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
            if (widget.meId != null && widget.current != widget.meId)
              FilledButton.tonalIcon(
                key: const ValueKey('omni-assign-me'),
                onPressed: () => Navigator.pop(context, widget.meId),
                icon: const Icon(NxI.userCheck, size: 18),
                label: Text(tr('รับเรื่องเอง')),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            key: const ValueKey('omni-assign-search'),
            onChanged: (v) => setState(() => _q = v),
            decoration: InputDecoration(hintText: tr('ค้นหาชื่อทีม'), prefixIcon: const Icon(NxI.magnifyingGlass), isDense: true),
          ),
        ),
        Expanded(
          child: ListView(controller: scroll, children: [
            for (final p in shown)
              ListTile(
                key: ValueKey('omni-assign-${p.id}'),
                leading: NxAvatar(label: p.name, size: 34),
                title: Text(p.id == widget.meId ? '${p.name} (${tr('ฉัน')})' : p.name),
                trailing: p.id == widget.current ? Icon(NxI.checkCircleFill, color: cs.accentInk) : null,
                onTap: () => Navigator.pop(context, p.id),
              ),
            if (widget.current != null)
              ListTile(
                key: const ValueKey('omni-assign-none'),
                leading: Icon(NxI.xCircle, color: cs.error),
                title: Text(tr('ยกเลิกการมอบหมาย'), style: TextStyle(color: cs.error)),
                onTap: () => Navigator.pop(context, ''),
              ),
          ]),
        ),
      ]),
    );
  }
}
