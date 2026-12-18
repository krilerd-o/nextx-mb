import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_theme.dart';
import '../../core/ai_fill.dart';
import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/menu_access.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/nx_page_route.dart';
import '../../core/omni/omni.dart';
import '../../core/omni/omni_case.dart';
import '../../core/thai_time.dart';
import '../../services/api_client.dart';
import '../../widgets/fields/nx_entity_picker_sheet.dart';
import '../../widgets/fields/nx_pick_option.dart';
import '../../widgets/nx_icons.dart';
import '../crm/entity_create_screen.dart';

/// Case created from a chat: its id and number.
typedef OmniCreatedCase = ({String id, String? caseNo});

/// The new-case form, prefilled from the chat (and the AI suggestion when given). The case is saved
/// with `source_system: omni_chat`. Shows "สร้างเคสแล้ว · case no." with a link to it.
Future<OmniCreatedCase?> openOmniCaseCreate(
  BuildContext context,
  OmniConversation c, {
  OmniCaseSuggestion? suggestion,
  Map<String, OmniSuggestField> extra = const {},
  String title = 'สร้างเคสจากแชท',
  /// Chat messages the case is opened from (saved with the chat ↔ case link).
  List<String>? evidenceIds,
}) async {
  final session = context.read<AppConfig>().session;
  if (!MenuAccess.allow(session, MenuAccess.caseKey)) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('คุณไม่มีสิทธิ์เมนูเคส'))));
    return null;
  }
  final api = context.read<AppConfig>().apiClient;
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.maybeOf(context);
  var received = const <Map<String, dynamic>>[];
  try {
    received = (await api.getFieldSchema('case')).picklists['case_received_on'] ?? const [];
  } catch (_) {}
  if (!context.mounted) return null;
  final pre = omniCasePrefill(c, suggestion: suggestion, extra: extra, receivedOnOptions: received);
  // ลูกค้าที่ผูกกับแชทนี้แล้ว (หรือผู้ส่งข้อความที่เลือกในแชทกลุ่ม) → ค่าเริ่มต้นเสมอ
  try {
    omniCaseApplyCustomer(pre.values, await api.getOmniCaseCustomer(c.id, messageIds: evidenceIds ?? suggestion?.evidence ?? const []));
  } catch (_) {}
  if (!context.mounted) return null;
  String? newId;
  Map<String, dynamic> saved = const {};
  final ok = await nxPush<bool>(
    context,
    EntityCreateScreen(
      module: 'case',
      title: tr(title),
      initialValues: pre.values,
      aiPrefill: pre.aiFilled.isEmpty
          ? null
          : AiFillResult(
              values: {for (final k in pre.aiFilled) k: pre.values[k]},
              filled: pre.aiFilled,
              missing: [for (final m in suggestion?.missingRequired ?? const <({String field, String label})>[]) {'field': m.field, 'label': m.label}],
            ),
      extraPayload: const {'source_system': 'omni_chat'},
      onCreated: (id, values) {
        newId = id;
        saved = values;
      },
    ),
  );
  if (ok != true || newId == null) return null;
  String? caseNo;
  try {
    final r = await api.getEntity('case', newId!);
    final e = r['entity'] is Map ? r['entity'] as Map : r;
    caseNo = '${e['case_no'] ?? r['case_no'] ?? ''}'.trim();
    if (caseNo.isEmpty) caseNo = null;
  } catch (_) {}
  final id = newId!;
  // Remember which chat (and messages) the case came from → "เปิดเคสแล้ว" for the whole team.
  try {
    await api.linkOmniConversationCase(c.id, id,
        messageIds: evidenceIds ?? suggestion?.evidence ?? const [], suggestionKey: suggestion?.raw['key']?.toString(), title: '${pre.values['case_name'] ?? ''}'.trim().isEmpty ? null : '${pre.values['case_name']}');
  } catch (_) {}
  // No contact picked → the customer's Contact (+ Account) is found or created and linked (never replaces a picked one).
  String? party;
  if (!omniCaseHasContact(saved)) {
    try {
      final r = await api.ensureOmniCaseContact(c.id, id, messageIds: evidenceIds ?? suggestion?.evidence ?? const []);
      party = omniCaseContactNote(r);
    } catch (_) {}
  }
  messenger.showSnackBar(SnackBar(
    content: Text('${tr('สร้างเคสแล้ว')}${caseNo == null ? '' : ' · $caseNo'}${party == null ? '' : ' · ${tr(party)}'}'),
    action: router == null ? null : SnackBarAction(label: tr('ดูเคส'), onPressed: () => router.push(AppRoutes.crmRecord('case', id))),
  ));
  HapticFeedback.mediumImpact();
  return (id: id, caseNo: caseNo);
}

/// Why an Omni AI call failed, in words a user can act on.
String omniAiErrorText(Object e) => switch (_status(e)) {
      403 => 'แอดมินปิดฟีเจอร์ AI “ขั้นตอนถัดไป” ไว้ หรือคุณไม่มีสิทธิ์ Omni Chat',
      402 => 'เครดิต AI หมดแล้ว — ติดต่อแอดมินเพื่อเติมเครดิต',
      429 => 'ใช้ AI ถี่เกินไป ลองใหม่ในอีกสักครู่',
      503 => 'บริการ AI หรือระบบแชทยังไม่พร้อม ลองใหม่ภายหลัง',
      _ => formatApiError(e),
    };

int? _status(Object e) => e is ApiException ? e.statusCode : (e is ApiEnvelopeException ? e.statusCode : null);

String _when(String? iso) {
  final d = parseThai(iso);
  if (d == null) return '';
  const mo = ['ม.ค.', 'ก.พ.', 'มี.ค.', 'เม.ย.', 'พ.ค.', 'มิ.ย.', 'ก.ค.', 'ส.ค.', 'ก.ย.', 'ต.ค.', 'พ.ย.', 'ธ.ค.'];
  return '${d.day} ${mo[d.month - 1]} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

Widget _sheetHead(BuildContext context, {required IconData icon, required String title, String? subtitle, List<Widget> actions = const []}) {
  final theme = Theme.of(context);
  final cs = theme.colorScheme;
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
    child: Row(children: [
      Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, color: cs.onPrimaryContainer, size: 22),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr(title), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (subtitle != null) Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ]),
      ),
      ...actions,
    ]),
  );
}

// ---------------------------------------------------------------- AI case suggestions

/// "AI แนะนำเคส": the AI reads the chat (range / extra context / notes) and lists issues that
/// should become cases. "เปิดเคส" opens the prefilled form; opened ones turn green (kept on this phone).
Future<void> showOmniCaseSuggestions(BuildContext context, {required OmniConversation conversation, ValueChanged<OmniCreatedCase>? onCaseCreated, ValueListenable<int>? incoming}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _SuggestSheet(conversation: conversation, onCaseCreated: onCaseCreated, incoming: incoming),
    );

class _SuggestSheet extends StatefulWidget {
  const _SuggestSheet({required this.conversation, this.onCaseCreated, this.incoming});
  final OmniConversation conversation;
  final ValueChanged<OmniCreatedCase>? onCaseCreated;

  /// Customer messages received since the chat opened: when it grows after an
  /// analysis, the sheet offers to analyse again (web: "มีข้อความใหม่").
  final ValueListenable<int>? incoming;

  @override
  State<_SuggestSheet> createState() => _SuggestSheetState();
}

class _SuggestSheetState extends State<_SuggestSheet> {
  static const _scopeKey = 'omni_case_suggest_scope';
  OmniSuggestScope _scope = const OmniSuggestScope();
  final _extra = TextEditingController();
  var _showOpts = false;
  OmniCaseSuggestResult? _result;
  bool _loading = false;
  Object? _error;
  final Set<String> _dismissed = {};
  var _showOpened = false;

  /// key → {id, case_no, title, at}
  Map<String, Map<String, dynamic>> _opened = {};

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String get _openedKey => 'omni_case_suggest_${context.read<AppConfig>().businessScope}_${widget.conversation.id}';

  @override
  void initState() {
    super.initState();
    widget.incoming?.addListener(_onIncoming);
    _restore();
  }

  @override
  void dispose() {
    widget.incoming?.removeListener(_onIncoming);
    _extra.dispose();
    super.dispose();
  }

  int _seenIncoming = 0;
  void _onIncoming() {
    if (mounted) setState(() {});
  }

  bool get _stale => _result != null && !_loading && (widget.incoming?.value ?? 0) > _seenIncoming;

  Future<void> _restore() async {
    try {
      final p = await SharedPreferences.getInstance();
      final s = p.getString(_scopeKey);
      final o = p.getString(_openedKey);
      if (!mounted) return;
      setState(() {
        if (s != null) _scope = OmniSuggestScope.fromJson(Map<String, dynamic>.from(jsonDecode(s) as Map));
        if (o != null) _opened = {for (final e in (jsonDecode(o) as Map).entries) '${e.key}': Map<String, dynamic>.from(e.value as Map)};
      });
    } catch (_) {}
    if (mounted) _run();
  }

  Future<void> _saveScope() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_scopeKey, jsonEncode(_scope.toJson()));
    } catch (_) {}
  }

  Future<void> _run() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // The server knows which cases were opened from this chat and marks them (no exclude list).
      final body = _scope.copyWith(extra: _extra.text).body(widget.conversation.id);
      final seen = widget.incoming?.value ?? 0;
      final d = await _api.getOmniCaseSuggestions(body);
      if (!mounted) return;
      setState(() {
        _seenIncoming = seen;
        _result = OmniCaseSuggestResult(d);
        _dismissed.clear();
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(OmniCaseSuggestion s) async {
    final made = await openOmniCaseCreate(context, widget.conversation, suggestion: s);
    if (made == null || !mounted) return;
    setState(() => _opened[s.key] = {'id': made.id, 'case_no': made.caseNo, 'title': s.title, 'at': DateTime.now().toIso8601String()});
    widget.onCaseCreated?.call(made);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_openedKey, jsonEncode(_opened));
    } catch (_) {}
  }

  Future<void> _pickRange(String r) async {
    if (r != 'custom') {
      setState(() => _scope = _scope.copyWith(range: r));
      _saveScope();
      return _run();
    }
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 3),
      lastDate: now,
      initialDateRange: _scope.since == null ? DateTimeRange(start: now.subtract(const Duration(days: 7)), end: now) : DateTimeRange(start: _scope.since!, end: _scope.until ?? _scope.since!),
    );
    if (picked == null || !mounted) return;
    setState(() => _scope = _scope.copyWith(range: 'custom', since: picked.start, until: picked.end));
    _run();
  }

  String _errorText(Object e) => omniAiErrorText(e);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final r = _result;
    final all = [for (final s in r?.suggestions ?? const <OmniCaseSuggestion>[]) if (!_dismissed.contains(s.key)) s];
    final openedN = all.where((s) => _statusOf(s) == 'opened').length;
    final similarN = all.where((s) => _statusOf(s) == 'similar').length;
    final waiting = all.length - openedN;
    final visible = [for (final s in all) if (_statusOf(s) != 'opened' || !_scope.skipOpened || _showOpened) s];
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.86,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => ListView(controller: scroll, padding: const EdgeInsets.only(bottom: 24), children: [
        _sheetHead(
          context,
          icon: NxI.sparkle,
          title: 'AI แนะนำเคส',
          subtitle: r == null ? tr('ไอแซคอ่านแชทแล้วแยกเรื่องที่ควรเปิดเคส') : '${tr('อ่าน')} ${r.analyzed} ${tr('ข้อความ')} · $waiting ${tr('เรื่องรอเปิด')}',
          actions: [
            IconButton(
              key: const ValueKey('omni-suggest-more'),
              tooltip: tr('บริบทและตัวเลือกเพิ่มเติม'),
              isSelected: _showOpts,
              onPressed: () => setState(() => _showOpts = !_showOpts),
              icon: Icon(NxI.slidersHorizontal, color: _showOpts ? cs.accentInk : null),
            ),
            IconButton(key: const ValueKey('omni-suggest-refresh'), tooltip: tr('วิเคราะห์อีกครั้ง'), onPressed: _loading ? null : _run, icon: const Icon(NxI.arrowsClockwise)),
          ],
        ),
        SizedBox(
          height: 40,
          width: double.infinity,
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(children: [
            for (final (k, l) in kOmniSuggestRanges)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  key: ValueKey('omni-suggest-range-$k'),
                  label: Text(k == 'custom' && _scope.range == 'custom' && _scope.since != null ? '${_scope.since!.day}/${_scope.since!.month} – ${(_scope.until ?? _scope.since!).day}/${(_scope.until ?? _scope.since!).month}' : tr(l)),
                  avatar: k == 'custom' ? const Icon(NxI.calendarBlank, size: 16) : null,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  selected: _scope.range == k,
                  onSelected: _loading ? null : (_) => _pickRange(k),
                ),
              ),
          ])),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topCenter,
          child: !_showOpts
              ? const SizedBox(width: double.infinity)
              : Container(
                  key: const ValueKey('omni-suggest-options'),
                  margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                  decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(16), border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              TextField(
                key: const ValueKey('omni-suggest-extra'),
                controller: _extra,
                maxLength: 500,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(hintText: tr('เช่น ลูกค้ารายนี้เป็นคู่ค้าองค์กร สนใจเฉพาะเรื่องเคลมสินค้า')),
              ),
              CheckboxListTile(
                key: const ValueKey('omni-suggest-notes'),
                contentPadding: EdgeInsets.zero,
                value: _scope.includeNotes,
                title: Text(tr('อ่านโน้ตภายในของทีมด้วย')),
                onChanged: (v) {
                  setState(() => _scope = _scope.copyWith(includeNotes: v ?? true));
                  _saveScope();
                },
              ),
              CheckboxListTile(
                key: const ValueKey('omni-suggest-skip'),
                contentPadding: EdgeInsets.zero,
                value: _scope.skipOpened,
                title: Text(tr('ซ่อนเรื่องที่เปิดเคสแล้ว')),
                onChanged: (v) {
                  setState(() => _scope = _scope.copyWith(skipOpened: v ?? true));
                  _saveScope();
                },
              ),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  key: const ValueKey('omni-suggest-run'),
                  onPressed: _loading ? null : _run,
                  icon: const Icon(NxI.sparkle, size: 18),
                  label: Text(tr('วิเคราะห์ตามตัวเลือกนี้')),
                ),
              ),
            ]),
                ),
        ),
        const SizedBox(height: 6),
        if (_stale)
          Container(
            key: const ValueKey('omni-suggest-stale'),
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
            decoration: BoxDecoration(
              color: const Color(0xFFF59E0B).withValues(alpha: theme.brightness == Brightness.dark ? 0.18 : 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.4)),
            ),
            child: Row(children: [
              Icon(NxI.chatCircle, size: 16, color: theme.brightness == Brightness.dark ? const Color(0xFFFCD34D) : const Color(0xFF92400E)),
              const SizedBox(width: 8),
              Expanded(child: Text(tr('มีข้อความใหม่หลังวิเคราะห์'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: theme.brightness == Brightness.dark ? const Color(0xFFFCD34D) : const Color(0xFF92400E)))),
              TextButton(key: const ValueKey('omni-suggest-rerun'), onPressed: _run, child: Text(tr('วิเคราะห์อีกครั้ง'))),
            ]),
          ),
        if (r != null && !_loading)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: Text(
              [
                if (r.from != null || r.to != null) '${tr('อ่านแล้ว')}: ${_when(r.from)} – ${_when(r.to)}',
                if (r.truncated) '${tr('ตัดเหลือ')} ${r.analyzed} ${tr('ข้อความล่าสุด')}',
                if (r.excluded > 0) '${tr('ข้าม')} ${r.excluded} ${tr('เรื่องที่เปิดแล้ว')}',
              ].join(' · '),
              style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        if (_loading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Column(children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(tr('ไอแซคกำลังอ่านแชท…'), style: theme.textTheme.bodyMedium),
            ]),
          )
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(children: [
              Icon(_status(_error!) == 403 ? NxI.lock : NxI.warningCircle, size: 36, color: cs.onSurfaceVariant),
              const SizedBox(height: 8),
              Text(tr(_errorText(_error!)), key: const ValueKey('omni-suggest-error'), textAlign: TextAlign.center),
              if (_status(_error!) != 403) ...[
                const SizedBox(height: 8),
                OutlinedButton(onPressed: _run, child: Text(tr('ลองใหม่'))),
              ],
            ]),
          )
        else if (r != null && all.isEmpty)
          Padding(
            padding: const EdgeInsets.all(28),
            child: Column(children: [
              Icon(NxI.checkCircle, size: 40, color: cs.accentInk),
              const SizedBox(height: 8),
              Text(tr('ไม่พบเรื่องที่ควรเปิดเคสในช่วงนี้'), key: const ValueKey('omni-suggest-empty'), textAlign: TextAlign.center),
            ]),
          )
        else ...[
          if (r != null) _coverage(context, r, total: all.length, opened: openedN, similar: similarN),
          for (final (i, s) in visible.indexed) _card(context, i + 1, s),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Row(children: [
            Icon(NxI.info, size: 14, color: cs.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(child: Text(tr('AI แค่แนะนำ — เคสจะถูกสร้างเมื่อคุณกดบันทึกเท่านั้น'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant))),
          ]),
        ),
      ]),
    );
  }

  /// opened / similar / new — the server's answer, or this phone's own mark as a fallback.
  String _statusOf(OmniCaseSuggestion s) {
    final ex = s.existing?.status ?? 'new';
    if (ex != 'opened' && _opened.containsKey(s.key)) return 'opened';
    return ex;
  }

  static const _green = Color(0xFF16A34A);
  static const _amber = Color(0xFFD97706);
  static const _violet = Color(0xFF7C3AED);

  Widget _coverage(BuildContext context, OmniCaseSuggestResult r, {required int total, required int opened, required int similar}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final missing = total - opened;
    final tone = missing == 0 ? _green : _amber;
    final dark = theme.brightness == Brightness.dark;
    return Container(
      key: const ValueKey('omni-suggest-coverage'),
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: dark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tone.withValues(alpha: 0.45)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(missing == 0 ? NxI.checkCircle : NxI.warningCircle, size: 18, color: tone),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              missing == 0 ? tr('เปิดเคสครบทุกเรื่องแล้ว') : '${tr('ยังเปิดเคสไม่ครบ — แนะนำให้เปิดอีก')} $missing ${tr('เรื่อง')}',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: dark ? tone.withValues(alpha: 0.95) : tone),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: SizedBox(
            height: 6,
            child: Row(children: [
              for (final (i, s) in (r.suggestions.where((x) => !_dismissed.contains(x.key))).indexed) ...[
                if (i > 0) const SizedBox(width: 2),
                Expanded(child: ColoredBox(color: switch (_statusOf(s)) { 'opened' => _green, 'similar' => _amber, _ => _violet })),
              ],
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 12, runSpacing: 2, children: [
          Text('${tr('พบ')} $total ${tr('เรื่อง')}', style: theme.textTheme.labelSmall),
          _dot(context, _green, '${tr('เปิดแล้ว')} $opened'),
          if (similar > 0) _dot(context, _amber, '${tr('คล้ายเคสเดิม')} $similar'),
          _dot(context, _violet, '${tr('ยังไม่เปิด')} ${missing - similar}'),
        ]),
        if (r.linkedCases.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('${tr('เคสที่เปิดจากแชทนี้')} (${r.linkedCases.length})', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final c in r.linkedCases.take(6))
              ActionChip(
                key: ValueKey('omni-suggest-linked-${c['id']}'),
                visualDensity: VisualDensity.compact,
                avatar: const Icon(NxI.fileText, size: 14),
                label: Text('${c['case_no'] ?? '#${c['id']}'}${c['case_status'] == null ? '' : ' · ${c['case_status']}'}', style: const TextStyle(fontSize: 11.5)),
                onPressed: () => context.push(AppRoutes.crmRecord('case', '${c['id']}')),
              ),
          ]),
        ],
        if (_scope.skipOpened && opened > 0)
          TextButton(
            key: const ValueKey('omni-suggest-show-opened'),
            style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
            onPressed: () => setState(() => _showOpened = !_showOpened),
            child: Text(_showOpened ? tr('ซ่อนเรื่องที่เปิดแล้ว') : '${tr('แสดงเรื่องที่เปิดแล้ว')} ($opened)'),
          ),
      ]),
    );
  }

  Widget _dot(BuildContext context, Color c, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ]);

  Widget _card(BuildContext context, int n, OmniCaseSuggestion s) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final status = _statusOf(s);
    final opened = status == 'opened';
    final similar = status == 'similar';
    final ex = s.existing;
    final local = _opened[s.key];
    final caseId = ex?.caseId ?? (local == null ? null : '${local['id']}');
    final caseNo = ex?.caseNo ?? local?['case_no']?.toString();
    final caseName = ex?.caseName ?? local?['title']?.toString();
    final tone = opened ? _green : (similar ? _amber : _violet);
    final urgencyColor = switch (s.urgency) { 'high' => cs.error, 'low' => cs.onSurfaceVariant, _ => _amber };
    final desc = s.description;
    final statusLabel = opened ? 'เปิดเคสแล้ว' : (similar ? 'อาจซ้ำเคสเดิม' : 'ยังไม่เปิดเคส');
    final statusIcon = opened ? NxI.checkCircle : (similar ? NxI.warningCircle : NxI.circle);
    return Card(
      key: ValueKey('omni-suggest-${s.key}'),
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      color: opened ? _green.withValues(alpha: 0.06) : cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: opened || similar ? tone.withValues(alpha: 0.45) : cs.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(height: 4, color: opened || similar ? tone : urgencyColor),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(
                child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Container(
                key: ValueKey('omni-suggest-status-${s.key}'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: tone.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(statusIcon, size: 12, color: tone),
                  const SizedBox(width: 4),
                  Text(tr(statusLabel), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: tone)),
                ]),
              ),
              if (!opened)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: urgencyColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
                  child: Text(tr(omniUrgencyLabel(s.urgency)), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: urgencyColor)),
                ),
              Text('${tr('เรื่องที่')} $n', style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              if (!opened)
                IconButton(
                  key: ValueKey('omni-suggest-dismiss-${s.key}'),
                  tooltip: tr('ซ่อนเรื่องนี้'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(NxI.eyeSlash, size: 18, color: cs.onSurfaceVariant),
                  onPressed: () => setState(() => _dismissed.add(s.key)),
                ),
            ]),
            const SizedBox(height: 4),
            Text(s.title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            if (s.reason != null && !opened)
              Padding(padding: const EdgeInsets.only(top: 4, right: 6), child: Text('💡 ${s.reason}', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
            if (desc != null && !opened) Padding(padding: const EdgeInsets.only(top: 6, right: 6), child: Text(desc, maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall)),
            if (s.facts.isNotEmpty && !opened)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final f in s.facts)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
                      child: Text(f, style: theme.textTheme.labelSmall),
                    ),
                ]),
              ),
            if ((opened || similar) && caseId != null)
              Padding(
                padding: const EdgeInsets.only(top: 8, right: 6),
                child: Material(
                  color: tone.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    key: ValueKey(opened ? 'omni-suggest-opened-${s.key}' : 'omni-suggest-similar-${s.key}'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => context.push(AppRoutes.crmRecord('case', caseId)),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                      child: Row(children: [
                        Icon(NxI.fileText, size: 18, color: tone),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(
                              opened ? tr('เคสของเรื่องนี้') : (ex?.fromThisChat == true ? tr('คล้ายเคสที่เปิดจากแชทนี้') : tr('คล้ายเคสเดิมของลูกค้า')),
                              style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                            ),
                            Text('${caseNo ?? '#$caseId'}${caseName == null ? '' : ' · $caseName'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700)),
                            if (ex?.caseStatus != null) Text(ex!.caseStatus!, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                          ]),
                        ),
                        Icon(NxI.caretRight, size: 16, color: cs.onSurfaceVariant),
                      ]),
                    ),
                  ),
                ),
              ),
            if (!opened) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: similar
                      ? OutlinedButton.icon(
                          key: ValueKey('omni-suggest-open-${s.key}'),
                          style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: _amber, side: BorderSide(color: _amber.withValues(alpha: 0.6))),
                          onPressed: () => _open(s),
                          icon: const Icon(NxI.plus, size: 18),
                          label: Text(tr('ยังเปิดเคสใหม่')),
                        )
                      : FilledButton.icon(
                          key: ValueKey('omni-suggest-open-${s.key}'),
                          style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, elevation: 0, shadowColor: Colors.transparent),
                          onPressed: () => _open(s),
                          icon: const Icon(NxI.plus, size: 18),
                          label: Text(tr('เปิดเคส')),
                        ),
                ),
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- customer & cases

/// "ลูกค้า & เคส": link the chat to an Account, then see its cases by status and open a new one.
/// Whether "ลูกค้า & เคส" makes sense for this user (account or case menu).
bool omniCanAccountCases(BuildContext context) {
  final s = context.read<AppConfig>().session;
  return MenuAccess.allow(s, 'account') || MenuAccess.allow(s, MenuAccess.caseKey);
}

/// Open (not done / cancelled) cases of the chat's Account, or null when not
/// linked, no case right, or the lookup failed.
Future<int?> omniOpenCaseCount(BuildContext context, OmniConversation c) async {
  if (c.crmModule != 'account' || c.crmId == null) return null;
  if (!MenuAccess.allow(context.read<AppConfig>().session, MenuAccess.caseKey)) return null;
  try {
    final r = await context.read<AppConfig>().apiClient.getOmniAccountCases(c.crmId!);
    return r.list.where((x) => const {'open', 'active'}.contains(omniCaseTab('${x['case_status'] ?? ''}'))).length;
  } catch (_) {
    return null;
  }
}

Future<void> showOmniAccountCases(BuildContext context, {required OmniConversation conversation, required ValueChanged<Map<String, dynamic>> onChanged}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _AccountCasesSheet(conversation: conversation, onChanged: onChanged),
    );

class _AccountCasesSheet extends StatefulWidget {
  const _AccountCasesSheet({required this.conversation, required this.onChanged});
  final OmniConversation conversation;
  final ValueChanged<Map<String, dynamic>> onChanged;

  @override
  State<_AccountCasesSheet> createState() => _AccountCasesSheetState();
}

class _AccountCasesSheetState extends State<_AccountCasesSheet> {
  late OmniConversation _c = widget.conversation;
  Map<String, dynamic>? _account;
  List<Map<String, dynamic>>? _cases;
  int _total = 0;
  String _tab = 'all';
  bool _busy = false;
  Object? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  String? get _accountId => _c.crmModule == 'account' ? _c.crmId : null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _canCases => MenuAccess.allow(context.read<AppConfig>().session, MenuAccess.caseKey);

  /// Account and cases load on their own: a missing right (or a failure) on
  /// one leaves the other usable instead of blanking the sheet.
  Future<void> _load() async {
    final id = _accountId;
    if (id == null) return;
    setState(() => _error = null);
    final acc = _api.getEntity('account', id).then((a) {
      if (mounted) setState(() => _account = a['entity'] is Map ? Map<String, dynamic>.from(a['entity'] as Map) : a);
    }).catchError((Object _) {});
    if (!_canCases) {
      await acc;
      return;
    }
    try {
      final cases = await _api.getOmniAccountCases(id);
      if (mounted) {
        setState(() {
          _cases = cases.list;
          _total = cases.total;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
    await acc;
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(t))));

  Future<void> _patch(Map<String, dynamic> patch, String done) async {
    final before = _c;
    setState(() {
      _busy = true;
      _c = OmniConversation({..._c.raw, ...patch});
      _account = null;
      _cases = null;
    });
    widget.onChanged(patch);
    try {
      final saved = await _api.patchOmniConversation(_c.id, patch);
      if (!mounted) return;
      if (saved.isNotEmpty) {
        setState(() => _c = OmniConversation({..._c.raw, ...saved}));
        widget.onChanged(saved);
      }
      _snack(done);
      HapticFeedback.lightImpact();
      _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _c = before);
      widget.onChanged(before.raw);
      _snack(formatApiError(e));
      _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _link() async {
    final pick = await showNxEntityPickerSheet(
      context: context,
      title: tr(_accountId == null ? 'ผูกแชทกับ Account' : 'เปลี่ยน Account ของแชทนี้'),
      // 1:1 chats: start from the customer's name (like the web).
      initialQuery: _c.isGroup ? '' : _c.name.length > 40 ? _c.name.substring(0, 40) : _c.name,
      search: (q) async {
        final page = await _api.getEntityList('account', limit: 8, q: q.trim().isEmpty ? null : q.trim());
        return [
          for (final r in page.items)
            NxPickOption(
              value: '${r['id']}',
              label: entityTitle(r, module: 'account'),
              subtitle: [r['account_no'], r['email_1st'] ?? r['email'], r['mobile_1st'] ?? r['phone']].where((x) => x != null && '$x'.trim().isNotEmpty).join(' · '),
            ),
        ];
      },
    );
    if (pick == null || !mounted) return;
    await _patch({'crm_related_module': 'account', 'crm_related_id': int.tryParse(pick.value) ?? pick.value, 'crm_related_label': pick.label}, '${tr('ผูกแล้ว')}: ${pick.label}');
  }

  Future<void> _newCase() async {
    final made = await openOmniCaseCreate(context, _c, title: 'เคสใหม่จากแชท');
    if (made != null && mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final id = _accountId;
    final cases = _cases ?? const <Map<String, dynamic>>[];
    final counts = {for (final (k, _) in kOmniCaseTabs) k: k == 'all' ? cases.length : cases.where((r) => omniCaseTab('${r['case_status'] ?? ''}') == k).length};
    final shown = _tab == 'all' ? cases : [for (final r in cases) if (omniCaseTab('${r['case_status'] ?? ''}') == _tab) r];
    final openCount = (counts['open'] ?? 0) + (counts['active'] ?? 0);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => RefreshIndicator(
        onRefresh: _load,
        child: ListView(controller: scroll, physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.only(bottom: 24), children: [
        _sheetHead(context, icon: NxI.buildings, title: 'ลูกค้า & เคส', subtitle: id == null ? null : '${tr('เคสค้างอยู่')} $openCount · ${tr('ทั้งหมด')} $_total'),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        if (id == null) _unlinked(context) else ...[
          _accountCard(context),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: Row(children: [
              Expanded(child: Text(tr('เคสของลูกค้ารายนี้'), style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant))),
              if (_canCases) FilledButton.tonalIcon(key: const ValueKey('omni-cases-new'), style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, elevation: 0, shadowColor: Colors.transparent), onPressed: _newCase, icon: const Icon(NxI.plus, size: 18), label: Text(tr('เคสใหม่'))),
            ]),
          ),
          SizedBox(
            height: 40,
            child: SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(children: [
              for (final (k, l) in kOmniCaseTabs)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: ValueKey('omni-cases-tab-$k'),
                    label: Text('${tr(l)} ${counts[k] ?? 0}'),
                    selected: _tab == k,
                    onSelected: (_) => setState(() => _tab = k),
                  ),
                ),
            ])),
          ),
          if (!_canCases)
            _emptyState(context, NxI.lock, 'คุณไม่มีสิทธิ์ดูเคส', 'ขอสิทธิ์เมนูเคสจากแอดมินเพื่อดูและเปิดเคสของลูกค้า', key: 'omni-cases-noaccess')
          else if (_error != null)
            _emptyState(context, NxI.warningCircle, 'โหลดเคสไม่สำเร็จ', formatApiError(_error!), key: 'omni-cases-error')
          else if (_cases == null)
            const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator()))
          else if (shown.isEmpty)
            _emptyState(context, NxI.lifeBuoy, 'ยังไม่มีเคสในกลุ่มนี้', 'กด “เคสใหม่” เพื่อเปิดเคสจากแชทนี้', key: 'omni-cases-empty')
          else
            for (final r in shown) _caseRow(context, r),
        ],
      ]),
      ),
    );
  }

  Widget _emptyState(BuildContext context, IconData icon, String title, String hint, {required String key}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      key: ValueKey(key),
      padding: const EdgeInsets.fromLTRB(32, 28, 32, 12),
      child: Column(children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, shape: BoxShape.circle),
          child: Icon(icon, color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Text(tr(title), textAlign: TextAlign.center, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(tr(hint), textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    );
  }

  Widget _unlinked(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final other = _c.crmModule != null && _c.crmModule != 'account';
    return Container(
      key: const ValueKey('omni-cases-unlinked'),
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant, width: 1.4),
        color: cs.surfaceContainerLow,
      ),
      child: Column(children: [
        Icon(NxI.buildings, size: 36, color: cs.accentInk),
        const SizedBox(height: 8),
        Text(tr('แชทนี้ยังไม่ผูกกับ Account'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          other ? '${tr('ตอนนี้ผูกกับ')} ${omniCrmShort(_c.crmModule!)}: ${_c.crmLabel ?? ''} — ${tr('ผูก Account เพื่อดูเคสทั้งหมดของลูกค้า')}' : tr('ผูก Account เพื่อดูเคสทั้งหมดของลูกค้า และเปิดเคสใหม่จากแชท'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          FilledButton.icon(key: const ValueKey('omni-cases-link'), onPressed: _busy ? null : _link, icon: const Icon(NxI.link, size: 18), label: Text(tr('ผูก Account'))),
          OutlinedButton.icon(key: const ValueKey('omni-cases-new-unlinked'), onPressed: _newCase, icon: const Icon(NxI.plus, size: 18), label: Text(tr('เคสใหม่'))),
        ]),
      ]),
    );
  }

  Widget _accountCard(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final a = _account;
    final name = a == null ? (_c.crmLabel ?? '#${_c.crmId}') : entityTitle(a, module: 'account');
    final meta = a == null ? '' : [a['account_no'], a['contact_name_1st'], a['email_1st'] ?? a['mobile_1st']].where((x) => x != null && '$x'.trim().isNotEmpty).join(' · ');
    return Card(
      key: const ValueKey('omni-cases-account'),
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      elevation: 0,
      color: cs.primaryContainer.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('omni-cases-open-account'),
        onTap: () => context.push(AppRoutes.crmRecord('account', _c.crmId!)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
          child: Row(children: [
            CircleAvatar(radius: 20, backgroundColor: cs.primary, child: Icon(NxI.buildings, color: cs.onPrimary, size: 20)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                if (meta.isNotEmpty) Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ]),
            ),
            PopupMenuButton<String>(
              key: const ValueKey('omni-cases-account-menu'),
              tooltip: tr('เพิ่มเติม'),
              enabled: !_busy,
              icon: Icon(NxI.dotsThreeVertical, color: cs.onSurfaceVariant),
              onSelected: (v) {
                if (v == 'open') context.push(AppRoutes.crmRecord('account', _c.crmId!));
                if (v == 'change') _link();
                if (v == 'unlink') _patch({'crm_related_module': null, 'crm_related_id': null, 'crm_related_label': null}, 'เลิกผูกแล้ว');
              },
              itemBuilder: (ctx) => [
                PopupMenuItem(value: 'open', child: Row(children: [const Icon(NxI.arrowSquareOut, size: 18), const SizedBox(width: 10), Text(tr('เปิด Account'))])),
                PopupMenuItem(key: const ValueKey('omni-cases-change'), value: 'change', child: Row(children: [const Icon(NxI.arrowsLeftRight, size: 18), const SizedBox(width: 10), Text(tr('เปลี่ยน Account'))])),
                PopupMenuItem(
                  key: const ValueKey('omni-cases-unlink'),
                  value: 'unlink',
                  child: Row(children: [Icon(NxI.unlink, size: 18, color: cs.error), const SizedBox(width: 10), Text(tr('เลิกผูก'), style: TextStyle(color: cs.error))]),
                ),
              ],
            ),
          ]),
        ),
      ),
    );
  }

  Widget _caseRow(BuildContext context, Map<String, dynamic> r) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final status = '${r['case_status'] ?? ''}';
    final tab = omniCaseTab(status);
    final color = switch (tab) { 'open' => const Color(0xFF0EA5E9), 'active' => const Color(0xFFF59E0B), 'done' => const Color(0xFF16A34A), _ => cs.onSurfaceVariant };
    final pr = '${r['case_priority'] ?? ''}';
    final prColor = RegExp(r'สูง|ด่วน|high|urgent', caseSensitive: false).hasMatch(pr) ? cs.error : (RegExp(r'ต่ำ|low', caseSensitive: false).hasMatch(pr) ? cs.onSurfaceVariant : const Color(0xFFD97706));
    return ListTile(
      key: ValueKey('omni-case-${r['id']}'),
      leading: NxDot(color: prColor),
      minLeadingWidth: 12,
      title: Text('${r['case_name'] ?? r['case_no'] ?? '#${r['id']}'}', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [r['case_no'], _when('${r['createdtime'] ?? r['created_at'] ?? ''}'), r['case_type'], r['case_received_on']].where((x) => x != null && '$x'.trim().isNotEmpty).join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
        child: Text(status.isEmpty ? tr('เปิด') : status, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
      ),
      onTap: () => context.push(AppRoutes.crmRecord('case', '${r['id']}')),
    );
  }
}
