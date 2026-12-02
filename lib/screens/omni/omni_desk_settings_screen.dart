import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/i18n.dart';
import '../../core/omni/omni.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';

/// Omni Chat help desk settings of the business (NEXTX `GET/PUT /api/social/settings`):
/// labels, auto-assign (round-robin among chosen members) and the first-reply time (SLA alert).
/// Owners / admins edit; everyone else sees them read only.
class OmniDeskSettingsScreen extends StatefulWidget {
  const OmniDeskSettingsScreen({super.key});

  @override
  State<OmniDeskSettingsScreen> createState() => _OmniDeskSettingsScreenState();
}

class _OmniDeskSettingsScreenState extends State<OmniDeskSettingsScreen> {
  List<({String name, String color})> _labels = [];
  bool _autoAssign = false;
  Set<String> _members = {};
  bool _slaOn = false;
  int _slaMinutes = 15;
  bool _hoursOn = false;
  Set<int> _days = {1, 2, 3, 4, 5};
  String _start = '09:00';
  String _end = '18:00';
  final _hoursMsg = TextEditingController();
  List<String> _reasons = [];
  bool _csatOn = false;
  final _csatMsg = TextEditingController();
  final _csatThanks = TextEditingController();
  List<Map<String, dynamic>> _users = const [];
  bool _loading = true;
  bool _saving = false;
  Object? _error;

  ApiClient get _api => context.read<AppConfig>().apiClient;
  bool get _canEdit {
    final s = context.read<AppConfig>().session;
    return s.isBusinessAdmin || s.isSuperadmin;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  static String _hex(Color? c) {
    if (c == null) return kOmniLabelColors[4];
    final v = c.toARGB32() & 0xFFFFFF;
    return '#${v.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([_api.getOmniSettings(), _api.getUsers(limit: 200)]);
      final d = OmniDeskSettings(results[0] as Map<String, dynamic>);
      if (!mounted) return;
      setState(() {
        _labels = [for (final l in d.labels) (name: l.name, color: _hex(l.color))];
        _autoAssign = d.autoAssign;
        _members = {...d.memberIds};
        _slaOn = d.slaOn;
        _slaMinutes = d.slaMinutes;
        _hoursOn = d.hours['enabled'] == true;
        _days = {for (final x in (d.hours['days'] is List ? d.hours['days'] as List : const [1, 2, 3, 4, 5])) if (int.tryParse('$x') != null) int.parse('$x')};
        _start = '${d.hours['start'] ?? '09:00'}';
        _end = '${d.hours['end'] ?? '18:00'}';
        _hoursMsg.text = '${d.hours['message'] ?? ''}';
        _reasons = [...d.closeReasons];
        _csatOn = d.csat['enabled'] == true;
        _csatMsg.text = '${d.csat['message'] ?? ''}';
        _csatThanks.text = '${d.csat['thanks'] ?? ''}';
        _users = results[1] as List<Map<String, dynamic>>;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await _api.saveOmniSettings({
        'labels': [for (final l in _labels) {'name': l.name, 'color': l.color}],
        'auto_assign': {'enabled': _autoAssign, 'member_ids': [for (final m in _members) int.tryParse(m) ?? m]},
        'sla': {'enabled': _slaOn, 'first_reply_minutes': _slaMinutes},
        'business_hours': {'enabled': _hoursOn, 'days': (_days.toList()..sort()), 'start': _start, 'end': _end, 'message': _hoursMsg.text.trim()},
        'close_reasons': _reasons,
        'csat': {'enabled': _csatOn, 'message': _csatMsg.text.trim(), 'thanks': _csatThanks.text.trim()},
      });
      HapticFeedback.lightImpact();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('บันทึกการตั้งค่าแล้ว'))));
        Navigator.of(context).maybePop();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(formatApiError(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickTime(bool start) async {
    final cur = (start ? _start : _end).split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.tryParse(cur.first) ?? 9, minute: int.tryParse(cur.last) ?? 0),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null) return;
    final v = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => start ? _start = v : _end = v);
  }

  Future<void> _addReason() async {
    final ctrl = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('เหตุผลการปิดเรื่อง')),
        content: TextField(key: const ValueKey('omni-desk-reason-name'), controller: ctrl, autofocus: true, maxLength: 64),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ยกเลิก'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(tr('เพิ่ม'))),
        ],
      ),
    );
    if (v == null || v.isEmpty || _reasons.contains(v)) return;
    setState(() => _reasons = [..._reasons, v]);
  }

  Future<void> _addLabel() async {
    final ctrl = TextEditingController();
    var color = kOmniLabelColors[_labels.length % kOmniLabelColors.length];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(tr('ป้ายกำกับใหม่')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(key: const ValueKey('omni-desk-label-name'), controller: ctrl, autofocus: true, maxLength: 32, decoration: InputDecoration(hintText: tr('เช่น สนใจ, รอชำระ, VIP'))),
            Wrap(spacing: 8, children: [
              for (final c in kOmniLabelColors)
                GestureDetector(
                  onTap: () => setD(() => color = c),
                  child: CircleAvatar(
                    radius: 14,
                    backgroundColor: OmniDeskSettings({'labels': [{'name': 'x', 'color': c}]}).labels.first.color,
                    child: color == c ? const Icon(NxI.check, size: 14, color: Colors.white) : null,
                  ),
                ),
            ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
            FilledButton(key: const ValueKey('omni-desk-label-ok'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('เพิ่ม'))),
          ],
        ),
      ),
    );
    final name = ctrl.text.trim();
    if (ok != true || name.isEmpty || _labels.any((l) => l.name == name)) return;
    setState(() => _labels = [..._labels, (name: name, color: color)]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final edit = _canEdit;
    Widget section(String t, [String? sub]) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr(t), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            if (sub != null) Text(tr(sub), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('ตั้งค่า Help desk')),
        actions: [
          if (edit && !_loading && _error == null)
            TextButton(
              key: const ValueKey('omni-desk-save'),
              onPressed: _saving ? null : _save,
              child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('บันทึก')),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(formatApiError(_error!), textAlign: TextAlign.center)))
              : ListView(padding: const EdgeInsets.only(bottom: 32), children: [
                  if (!edit)
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
                      child: Row(children: [
                        Icon(NxI.info, color: cs.onSurfaceVariant),
                        const SizedBox(width: 8),
                        Expanded(child: Text(tr('ดูได้อย่างเดียว — เจ้าของหรือผู้ดูแลธุรกิจเป็นคนแก้'))),
                      ]),
                    ),
                  section('ป้ายกำกับ', 'ใช้ติดแชท เช่น สนใจ / รอชำระ / VIP แล้วกรองในกล่องแชท'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Wrap(spacing: 8, runSpacing: 6, children: [
                      for (final l in _labels)
                        InputChip(
                          key: ValueKey('omni-desk-label-${l.name}'),
                          avatar: CircleAvatar(backgroundColor: OmniDeskSettings({'labels': [{'name': 'x', 'color': l.color}]}).labels.first.color, radius: 6),
                          label: Text(l.name),
                          onDeleted: edit ? () => setState(() => _labels = [for (final x in _labels) if (x.name != l.name) x]) : null,
                        ),
                      if (edit) ActionChip(key: const ValueKey('omni-desk-label-add'), avatar: const Icon(NxI.plus, size: 16), label: Text(tr('เพิ่มป้าย')), onPressed: _addLabel),
                    ]),
                  ),
                  section('มอบหมายอัตโนมัติ', 'แชทใหม่ที่ยังไม่มีผู้รับ จะวนแจกให้คนที่เลือกทีละคน'),
                  SwitchListTile(
                    key: const ValueKey('omni-desk-auto'),
                    title: Text(tr('เปิดมอบหมายอัตโนมัติ')),
                    value: _autoAssign,
                    onChanged: edit ? (v) => setState(() => _autoAssign = v) : null,
                  ),
                  if (_autoAssign)
                    for (final u in _users)
                      CheckboxListTile(
                        key: ValueKey('omni-desk-member-${u['id']}'),
                        dense: true,
                        title: Text(userDisplayName(u)),
                        value: _members.contains('${u['id']}'),
                        onChanged: edit
                            ? (v) => setState(() => v == true ? _members.add('${u['id']}') : _members.remove('${u['id']}'))
                            : null,
                      ),
                  section('เวลาทำการ', 'นอกเวลา ลูกค้าแชทส่วนตัวได้รับข้อความตอบอัตโนมัติ (ไม่เกิน 1 ครั้งต่อ 12 ชม.)'),
                  SwitchListTile(
                    key: const ValueKey('omni-desk-hours'),
                    title: Text(tr('ตอบอัตโนมัตินอกเวลาทำการ')),
                    value: _hoursOn,
                    onChanged: edit ? (v) => setState(() => _hoursOn = v) : null,
                  ),
                  if (_hoursOn) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Wrap(spacing: 6, children: [
                        for (final (d, l) in const [(1, 'จ.'), (2, 'อ.'), (3, 'พ.'), (4, 'พฤ.'), (5, 'ศ.'), (6, 'ส.'), (7, 'อา.')])
                          FilterChip(
                            key: ValueKey('omni-desk-day-$d'),
                            label: Text(tr(l)),
                            selected: _days.contains(d),
                            onSelected: edit ? (v) => setState(() => v ? _days.add(d) : _days.remove(d)) : null,
                          ),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Row(children: [
                        Expanded(child: OutlinedButton.icon(key: const ValueKey('omni-desk-start'), onPressed: edit ? () => _pickTime(true) : null, icon: const Icon(NxI.clock, size: 16), label: Text('${tr('เปิด')} $_start'))),
                        const SizedBox(width: 8),
                        Expanded(child: OutlinedButton.icon(key: const ValueKey('omni-desk-end'), onPressed: edit ? () => _pickTime(false) : null, icon: const Icon(NxI.clock, size: 16), label: Text('${tr('ปิด')} $_end'))),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: TextField(
                        key: const ValueKey('omni-desk-hours-msg'),
                        controller: _hoursMsg,
                        enabled: edit,
                        minLines: 2,
                        maxLines: 5,
                        decoration: InputDecoration(labelText: tr('ข้อความตอบนอกเวลา')),
                      ),
                    ),
                  ],
                  section('เหตุผลการปิดเรื่อง', 'ให้ทีมเลือกตอนกด "ปิดเรื่อง" แล้วสรุปในรายงาน'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Wrap(spacing: 8, runSpacing: 6, children: [
                      for (final r in _reasons)
                        InputChip(
                          key: ValueKey('omni-desk-reason-$r'),
                          label: Text(r),
                          onDeleted: edit && _reasons.length > 1 ? () => setState(() => _reasons = [for (final x in _reasons) if (x != r) x]) : null,
                        ),
                      if (edit) ActionChip(key: const ValueKey('omni-desk-reason-add'), avatar: const Icon(NxI.plus, size: 16), label: Text(tr('เพิ่มเหตุผล')), onPressed: _addReason),
                    ]),
                  ),
                  section('แบบประเมินความพึงพอใจ', 'ปิดเรื่องแล้วส่งให้ลูกค้าให้คะแนน 1–5 คะแนนขึ้นในรายงาน'),
                  SwitchListTile(
                    key: const ValueKey('omni-desk-csat'),
                    title: Text(tr('ส่งแบบประเมินเมื่อปิดเรื่อง')),
                    value: _csatOn,
                    onChanged: edit ? (v) => setState(() => _csatOn = v) : null,
                  ),
                  if (_csatOn) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                      child: TextField(key: const ValueKey('omni-desk-csat-msg'), controller: _csatMsg, enabled: edit, minLines: 2, maxLines: 4, decoration: InputDecoration(labelText: tr('ข้อความขอคะแนน'))),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: TextField(key: const ValueKey('omni-desk-csat-thanks'), controller: _csatThanks, enabled: edit, decoration: InputDecoration(labelText: tr('ข้อความขอบคุณหลังให้คะแนน'))),
                    ),
                  ],
                  section('เวลาตอบครั้งแรก (SLA)', 'ลูกค้ารอนานเกินกำหนด แจ้งเตือนผู้รับผิดชอบ และขึ้นป้าย "เกินเวลา"'),
                  SwitchListTile(
                    key: const ValueKey('omni-desk-sla'),
                    title: Text(tr('แจ้งเตือนเมื่อลูกค้ารอเกินเวลา')),
                    value: _slaOn,
                    onChanged: edit ? (v) => setState(() => _slaOn = v) : null,
                  ),
                  if (_slaOn)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Wrap(spacing: 8, children: [
                        for (final m in const [5, 10, 15, 30, 60, 120])
                          ChoiceChip(
                            key: ValueKey('omni-desk-sla-$m'),
                            label: Text(m < 60 ? '$m ${tr('นาที')}' : '${m ~/ 60} ${tr('ชั่วโมง')}'),
                            selected: _slaMinutes == m,
                            onSelected: edit ? (_) => setState(() => _slaMinutes = m) : null,
                          ),
                      ]),
                    ),
                ]),
    );
  }
}
