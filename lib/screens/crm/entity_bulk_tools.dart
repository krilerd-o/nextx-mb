import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_client.dart';
import '../../services/file_open.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/nx_icons.dart';
import 'custom_views.dart';

/// CRM list tools shared with the web: export the current view to a
/// spreadsheet file, and set one field on many records at once.

/// The web exports at most 500 rows from the list (client-side, 100 per page).
const kEntityExportMax = 500;

enum BulkFieldKind { picklist, text, number, date, yesNo }

/// One field a person may set on many records (`POST /api/entity/:m/bulk-update`).
class BulkField {
  const BulkField(this.name, this.label, this.kind, [this.options = const []]);
  final String name;
  final String label;
  final BulkFieldKind kind;
  final List<({String value, String label})> options;
}

const _skipSystem = {
  'id', 'crmid', 'created_at', 'updated_at', 'date_entered', 'date_modified', 'smcreatorid', 'createdtime', //
  'modifiedby', 'modifiedtime', 'deleted', 'comment', 'owner', 'add_userid', 'add_datetime', 'update_userid',
  'update_datetime', 'password_hash', 'case_status', 'lead_name', 'contact_name', 'tags', 'tag_ids',
};

BulkFieldKind? _kindOf(String t, bool hasOptions) {
  switch (t) {
    case 'Enum' || 'Picklist' || '15' || '16':
      return hasOptions ? BulkFieldKind.picklist : null;
    case 'Text' || 'TextArea' || 'Email' || 'Phone' || 'URL' || 'Url' || '1' || '2' || '11' || '13' || '17' || '19' || '21':
      return BulkFieldKind.text;
    case 'Number' || 'Integer' || 'Currency' || 'Decimal' || 'Percent' || '7' || '9' || '71' || '72':
      return BulkFieldKind.number;
    case 'Date' || '5' || '23':
      return BulkFieldKind.date;
    case 'YesNo' || 'Checkbox' || 'Boolean' || '56':
      return BulkFieldKind.yesNo;
  }
  return null;
}

/// Fields that may be bulk-edited — the same rules as the web
/// (`entityBulkEditFields.js`): no system / counter / running-number /
/// read-only / hidden fields, nothing marked `masseditable: false`, and the
/// status field (when given) only where its own bulk action is not shown.
List<BulkField> bulkEditableFields(ModuleFieldSchema schema, {Set<String> exclude = const {}}) {
  final out = <BulkField>[];
  for (final f in schema.fields) {
    final name = '${f['name'] ?? ''}';
    if (name.isEmpty || _skipSystem.contains(name) || exclude.contains(name)) continue;
    if (name.startsWith('convert_') || name.endsWith('_1st') || RegExp(r'(^|_)no$', caseSensitive: false).hasMatch(name)) continue;
    if (f['access'] == 'hidden' || f['access'] == 'readonly' || f['readonly'] == true || '${f['presence'] ?? 1}' == '0') continue;
    final meta = f['meta_json'];
    if (f['masseditable'] == false || (meta is Map && meta['masseditable'] == false)) continue;
    final t = '${f['type'] ?? f['uitype'] ?? ''}';
    if (t == 'Counter') continue;
    final opts = schema.picklists[name] ?? const [];
    final kind = _kindOf(t, opts.isNotEmpty);
    if (kind == null) continue;
    out.add(BulkField(name, nxLabel(f, fallback: name), kind, [
      if (kind == BulkFieldKind.picklist)
        for (final o in opts) (value: '${o['value'] ?? o['value_th'] ?? ''}', label: nxLabel(o)),
    ]));
  }
  return out;
}

/// Pick a field, then its new value, then apply to [ids]. Returns how many
/// records were updated, or null when the person backed out.
Future<int?> showBulkFieldEdit(BuildContext context, {required String module, required List<BulkField> fields, required List<String> ids}) async {
  final field = await showAppBottomSheet<BulkField>(
    context: context,
    title: tr('แก้ไข ${ids.length} รายการ — เลือกฟิลด์'),
    child: _FieldPicker(fields: fields),
  );
  if (field == null || !context.mounted) return null;
  final value = await showAppBottomSheet<_Picked>(
    context: context,
    title: field.label,
    child: _ValueEditor(field: field),
  );
  if (value == null || !context.mounted) return null;
  final messenger = ScaffoldMessenger.of(context);
  try {
    final n = await context.read<AppConfig>().apiClient.bulkUpdateEntities(module, ids, {field.name: value.value});
    HapticFeedback.lightImpact();
    messenger.showSnackBar(SnackBar(
      content: Text(n >= ids.length
          ? tr('แก้ไข ${ids.length} รายการแล้ว')
          : '${tr('แก้ไขได้ $n จาก ${ids.length} รายการ')} — ${tr('ที่เหลือไม่มีสิทธิ์หรือฟิลด์นี้ถูกล็อก')}'),
    ));
    return n;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    return null;
  }
}

class _FieldPicker extends StatefulWidget {
  const _FieldPicker({required this.fields});
  final List<BulkField> fields;

  @override
  State<_FieldPicker> createState() => _FieldPickerState();
}

class _FieldPickerState extends State<_FieldPicker> {
  String _q = '';

  static IconData _icon(BulkFieldKind k) => switch (k) {
        BulkFieldKind.picklist => NxI.listBullets,
        BulkFieldKind.number => NxI.hash,
        BulkFieldKind.date => NxI.calendarBlank,
        BulkFieldKind.yesNo => NxI.checkCircle,
        BulkFieldKind.text => NxI.textT,
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shown = [
      for (final f in widget.fields)
        if (_q.isEmpty || f.label.toLowerCase().contains(_q) || f.name.contains(_q)) f,
    ];
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (widget.fields.length > 8)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const ValueKey('bulk-field-search'),
            decoration: InputDecoration(prefixIcon: const Icon(NxI.magnifyingGlass), hintText: tr('ค้นหาฟิลด์'), isDense: true, border: const OutlineInputBorder()),
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
          ),
        ),
      if (widget.fields.isEmpty)
        Padding(padding: const EdgeInsets.all(24), child: Text(tr('ไม่มีฟิลด์ที่แก้หลายรายการได้')))
      else
        Column(mainAxisSize: MainAxisSize.min, children: [
            for (final f in shown)
              ListTile(
                key: ValueKey('bulk-field-${f.name}'),
                leading: Icon(_icon(f.kind), color: cs.primary),
                title: Text(tr(f.label)),
                trailing: const Icon(NxI.caretRight, size: 18),
                onTap: () => Navigator.pop(context, f),
              ),
          ]),
    ]);
  }
}

/// A chosen value; `value: null` clears the field.
typedef _Picked = ({Object? value});

class _ValueEditor extends StatefulWidget {
  const _ValueEditor({required this.field});
  final BulkField field;

  @override
  State<_ValueEditor> createState() => _ValueEditorState();
}

class _ValueEditorState extends State<_ValueEditor> {
  final _text = TextEditingController();
  DateTime? _date;
  bool _yes = true;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Object? get _value => switch (widget.field.kind) {
        BulkFieldKind.text => _text.text.trim(),
        BulkFieldKind.number => num.tryParse(_text.text.replaceAll(',', '').trim()),
        BulkFieldKind.date => _date == null ? null : _ymd(_date!),
        BulkFieldKind.yesNo => _yes ? 1 : 0,
        BulkFieldKind.picklist => null,
      };

  @override
  Widget build(BuildContext context) {
    final f = widget.field;
    final cs = Theme.of(context).colorScheme;
    if (f.kind == BulkFieldKind.picklist) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
          for (final o in f.options)
            ListTile(
              key: ValueKey('bulk-opt-${o.value}'),
              leading: Icon(NxI.flag, color: cs.primary),
              title: Text(tr(o.label.isEmpty ? o.value : o.label)),
              onTap: () => Navigator.pop<_Picked>(context, (value: o.value)),
            ),
          ListTile(
            key: const ValueKey('bulk-opt-clear'),
            leading: Icon(NxI.x, color: cs.onSurfaceVariant),
            title: Text(tr('ล้างค่า')),
            onTap: () => Navigator.pop<_Picked>(context, (value: '')),
          ),
        ]);
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        switch (f.kind) {
          BulkFieldKind.date => OutlinedButton.icon(
              key: const ValueKey('bulk-date'),
              icon: const Icon(NxI.calendarBlank, size: 18),
              label: Text(_date == null ? tr('เลือกวันที่') : _ymd(_date!)),
              onPressed: () async {
                final d = await showDatePicker(context: context, initialDate: _date ?? DateTime.now(), firstDate: DateTime(2000), lastDate: DateTime(2100));
                if (d != null) setState(() => _date = d);
              },
            ),
          BulkFieldKind.yesNo => SwitchListTile(
              key: const ValueKey('bulk-yes'),
              title: Text(_yes ? tr('ใช่') : tr('ไม่ใช่')),
              value: _yes,
              onChanged: (v) => setState(() => _yes = v),
            ),
          _ => TextField(
              key: const ValueKey('bulk-text'),
              controller: _text,
              autofocus: true,
              keyboardType: f.kind == BulkFieldKind.number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
              decoration: InputDecoration(labelText: tr('ค่าใหม่'), hintText: tr('เว้นว่าง = ล้างค่า'), border: const OutlineInputBorder()),
              onChanged: (_) => setState(() {}),
            ),
        },
        const SizedBox(height: 14),
        FilledButton(
          key: const ValueKey('bulk-apply'),
          onPressed: f.kind == BulkFieldKind.number && _text.text.trim().isNotEmpty && _value == null
              ? null
              : () => Navigator.pop<_Picked>(context, (value: _value ?? '')),
          child: Text(tr('ใช้กับทุกรายการที่เลือก')),
        ),
      ]),
    );
  }
}

/// Columns for the export: fields the list can show, in schema order, by label.
List<({String name, String label})> exportColumns(ModuleFieldSchema schema, List<Map<String, dynamic>> rows) {
  const omit = {'Image', 'File', 'RichText', 'Drawing', 'Video', 'Post', 'LatLong', 'XY', 'AddressMap', 'App'};
  final present = {for (final r in rows) ...r.keys};
  final cols = <({String name, String label})>[];
  for (final f in schema.fields) {
    final name = '${f['name'] ?? ''}';
    if (name.isEmpty || f['access'] == 'hidden' || '${f['presence'] ?? 1}' == '0') continue;
    if (omit.contains('${f['type'] ?? f['uitype'] ?? ''}') || name == 'password_hash' || name == 'deleted') continue;
    if (rows.isNotEmpty && !present.contains(name)) continue;
    cols.add((name: name, label: nxLabel(f, fallback: name)));
  }
  if (cols.isEmpty && rows.isNotEmpty) {
    for (final k in rows.first.keys) {
      cols.add((name: k, label: k));
    }
  }
  return cols;
}

String _csvCell(String s) => RegExp(r'[",\n\r]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;

/// CSV with a UTF-8 BOM, so Excel opens Thai text correctly.
/// Picklist values print as their labels, like the list shows them.
List<int> entityRowsToCsv(List<Map<String, dynamic>> rows, List<({String name, String label})> cols, Map<String, List<Map<String, dynamic>>> picklists) {
  String cell(Map<String, dynamic> r, String name) {
    final v = r['${name}_label'] ?? r['${name}_name'] ?? r[name];
    if (v == null) return '';
    if (v is List) return v.map((e) => e is Map ? nxLabel(e) : '$e').join(', ');
    if (v is Map) return nxLabel(v, fallback: '${v['id'] ?? ''}');
    final s = '$v';
    final opts = picklists[name];
    if (opts != null) {
      final hit = opts.where((o) => '${o['value'] ?? ''}' == s).firstOrNull;
      if (hit != null) return nxLabel(hit, fallback: s);
    }
    return s;
  }

  final b = StringBuffer()..writeln(cols.map((c) => _csvCell(tr(c.label))).join(','));
  for (final r in rows) {
    b.writeln(cols.map((c) => _csvCell(cell(r, c.name))).join(','));
  }
  return [0xEF, 0xBB, 0xBF, ...utf8.encode(b.toString())];
}

/// Pages through the current list view (same search / filters / sort as on
/// screen), up to [kEntityExportMax] rows, then shares a CSV file.
/// Returns the number of rows exported.
Future<int> exportEntityList(
  BuildContext context, {
  required String module,
  required String title,
  String? q,
  Map<String, String>? extra,
}) async {
  final api = context.read<AppConfig>().apiClient;
  final schema = await api.getFieldSchema(module);
  final rows = <Map<String, dynamic>>[];
  for (var page = 1; rows.length < kEntityExportMax; page++) {
    final p = await api.getEntityList(module, limit: 100, page: page, q: q, extra: extra);
    rows.addAll(p.items);
    if (!p.hasMore || p.items.isEmpty) break;
  }
  if (rows.length > kEntityExportMax) rows.removeRange(kEntityExportMax, rows.length);
  final bytes = entityRowsToCsv(rows, exportColumns(schema, rows), schema.picklists);
  final now = DateTime.now();
  final stamp = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
  final base = title.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
  await shareFileBytes(bytes, '${base.isEmpty ? module : base}_$stamp.csv');
  return rows.length;
}
