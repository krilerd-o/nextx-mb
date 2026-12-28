import 'dart:convert';
import '../i18n.dart';

/// Fields per document layout (template1 / template2 / request1) — the
/// server sends them as `template_fields` in the form context
/// (backend services/docTemplateFields.js). A built-in copy keeps an older
/// server working.

const Map<String, Map<String, List<String>>> _kBuiltIn = {
  'job': {
    'template1': ['service_types', 'manday_charged', 'manday_qty'],
    'template2': [
      'work_types', 'work_type_other', 'system_types', 'system_other', 'service_results', 'system_status', 'problem_found', 'work_performed',
      'customer_suggestion', 'acknowledgement_flags', 'acknowledgement_other', 'acknowledgement_note', 'warranty_cycle_index', 'contract_cycle_index',
    ],
    'request1': ['cr_json', 'cr_header_json'],
  },
  'quotation': {
    'template1': ['sample_text', 'qline_remark_before'],
    'template2': ['project_name', 'include_installation'],
  },
};

const Map<String, Map<String, ({String th, String en, String hintTh, String hintEn})>> _kLayoutInfo = {
  'job': {
    'template1': (th: 'Template-1 · Service Report แบบคลาสสิก', en: 'Template-1 · Classic service report', hintTh: 'ประเภทบริการ, Manday, รายละเอียดงาน', hintEn: 'Service types, manday, description'),
    'template2': (th: 'Template-2 · Service Report แบบใหม่', en: 'Template-2 · Modern service report', hintTh: 'ประเภทงาน/ระบบ, ผลการให้บริการ, ปัญหาที่พบ', hintEn: 'Work/system types, results, problem found'),
    'request1': (th: 'Service Request (CR)', en: 'Service Request (CR)', hintTh: 'เลข CR, โมดูล, ระยะเวลา/ค่าใช้จ่าย, การอนุมัติ', hintEn: 'CR no., modules, effort/cost, approval'),
  },
  'quotation': {
    'template1': (th: 'Template-1 · ใบเสนอราคาแบบคลาสสิก', en: 'Template-1 · Classic quotation', hintTh: 'คำนำ, หมายเหตุก่อน/หลังรายการ, เงื่อนไข', hintEn: 'Intro, notes before/after items, terms'),
    'template2': (th: 'Template-2 · ใบเสนอราคาแบบใหม่', en: 'Template-2 · Modern quotation', hintTh: 'โครงการ, เงื่อนไข/การชำระเงิน, ผู้เสนอ/ผู้อนุมัติ, ตารางคำนวณ', hintEn: 'Project, conditions/payment, signers, calc table'),
  },
};

const kCrLayout = 'request1';

String _s(Object? v) => v == null ? '' : '$v'.trim();

/// Job layout key, keeping Service Request (request1).
String normJobLayout(Object? v) {
  final s = _s(v).toLowerCase();
  if (s == 'template2' || s == kCrLayout) return s;
  return 'template1';
}

/// Fields of [layout] by the server's `template_fields` (or the built-in copy).
Map<String, List<String>> templateFieldMap(Map<String, dynamic> ctx, String docType) {
  final raw = ctx['template_fields'];
  final out = <String, List<String>>{};
  if (raw is Map) {
    for (final e in raw.entries) {
      if (e.value is List) out['${e.key}'] = [for (final x in e.value as List) '$x'];
    }
  }
  if (out.length <= 1) {
    for (final e in (_kBuiltIn[docType] ?? const {}).entries) {
      out.putIfAbsent(e.key, () => e.value);
    }
  }
  return out;
}

const _kNonLayoutKeys = {'common', 'layouts', 'option_groups', 'acknowledgement_options', 'document_options'};

/// Fields that belong only to the other layouts — not shown for [layout].
Set<String> foreignTemplateFields(Map<String, dynamic> ctx, String docType, String layout) {
  final map = templateFieldMap(ctx, docType);
  final mine = {...?map['common'], ...?map[layout]};
  return {
    for (final e in map.entries)
      if (!_kNonLayoutKeys.contains(e.key) && e.key != layout)
        for (final f in e.value)
          if (!mine.contains(f)) f,
  };
}

/// Layouts to choose from when creating (job: + Service Request when on).
List<String> pickerLayouts(Map<String, dynamic> ctx, {required String docType}) {
  final p = ctx['picker_layouts'];
  if (p is List && p.isNotEmpty) return [for (final x in p) docType == 'job' ? normJobLayout(x) : _s(x).toLowerCase()].toSet().toList();
  final l = ctx['layouts'];
  final a = l is Map && l['allowed_layouts'] is List ? [for (final x in l['allowed_layouts'] as List) _s(x).toLowerCase()] : <String>['template1'];
  if (docType == 'job') {
    // Older servers: only when Service Request is said to be on.
    final sr = ctx['service_request'];
    if (sr is Map && sr['enabled'] == true && ctx['request_templates'] is List) a.add(kCrLayout);
  }
  return a.toSet().toList();
}

/// Can this business create Service Request (CR) jobs? Business/package layouts + job settings (server decides).
bool serviceRequestOn(Map<String, dynamic> ctx) {
  final sr = ctx['service_request'];
  if (sr is Map && sr['enabled'] == false) return false;
  final p = ctx['picker_layouts'];
  if (p is List && p.isNotEmpty) return p.map((x) => normJobLayout(x)).contains(kCrLayout);
  return true;
}

String layoutTitle(Map<String, dynamic> ctx, String docType, String layout, {bool en = false}) {
  final info = _serverInfo(ctx, layout);
  if (info != null) return firstText([trPair(info['th'], info['en'], english: en), layout]);
  final b = _kLayoutInfo[docType]?[layout];
  return b == null ? layout : (en ? b.en : b.th);
}

String layoutHint(Map<String, dynamic> ctx, String docType, String layout, {bool en = false}) {
  final info = _serverInfo(ctx, layout);
  if (info != null) return trPair(info['hint_th'], info['hint_en'], english: en);
  final b = _kLayoutInfo[docType]?[layout];
  return b == null ? '' : (en ? b.hintEn : b.hintTh);
}

Map? _serverInfo(Map<String, dynamic> ctx, String layout) {
  final tf = ctx['template_fields'];
  final l = tf is Map ? tf['layouts'] : null;
  final i = l is Map ? l[layout] : null;
  return i is Map ? i : null;
}

/// JSON-array tick values (`["a","b"]`, list, or comma text).
List<String> tickList(Object? v) {
  Object? x = v;
  if (x is Map && x.containsKey('id')) x = x['id'];
  if (x is String) {
    final t = x.trim();
    if (t.isEmpty) return const [];
    if (t.startsWith('[')) {
      try {
        x = jsonDecode(t);
      } catch (_) {
        return const [];
      }
    } else {
      return [for (final p in t.split(',')) if (p.trim().isNotEmpty) p.trim()];
    }
  }
  if (x is List) return [for (final e in x) if (_s(e is Map ? e['key'] ?? e['value'] : e).isNotEmpty) _s(e is Map ? e['key'] ?? e['value'] : e)];
  return const [];
}

/// Tick options from `document.options[group]` (job-form-context).
List<({String key, String label})> docTickOptions(Map<String, dynamic> ctx, String group, {bool en = false}) {
  // System names have only an English label (`label_th: ""`) on some servers.
  String tick(Map o) => firstText([trPair(o['label_th'], o['label_en'], english: en), o['key']]);
  if (group == 'acknowledgement') {
    final tf = ctx['template_fields'];
    final raw = tf is Map ? tf['acknowledgement_options'] : null;
    if (raw is List) return [for (final o in raw) if (o is Map) (key: _s(o['key']), label: tick(o))];
    return const [];
  }
  final d = ctx['document'];
  final opts = d is Map ? d['options'] : null;
  final list = opts is Map ? opts[group] : null;
  if (list is! List) return const [];
  return [
    for (final o in list)
      if (o is Map && _s(o['key']).isNotEmpty) (key: _s(o['key']), label: tick(o))
      else if (o is String && o.isNotEmpty) (key: o, label: o),
  ];
}

// ───────────────────────────────────────────── Service Request (cr_json)

Map<String, dynamic> _map(Object? v) {
  if (v is Map) return Map<String, dynamic>.from(v);
  if (v is String && v.trim().startsWith('{')) {
    try {
      final d = jsonDecode(v);
      if (d is Map) return Map<String, dynamic>.from(d);
    } catch (_) {}
  }
  return <String, dynamic>{};
}

/// `cr_json.info` of a job (empty when none).
Map<String, dynamic> crInfoOf(Object? crJson) => _map(_map(crJson)['info']);

/// cr_json with [patch] merged into `info` (sections etc. kept).
String crJsonWith(Object? crJson, Map<String, dynamic> patch) {
  final cr = _map(crJson);
  final info = {..._map(cr['info']), ...patch};
  return jsonEncode({...cr, 'info': info});
}

/// CR modules offered by the CR template (`layout_json.cr.modules`) or the defaults.
List<String> crModulesOf(Map<String, dynamic>? template) {
  final lj = _map(template?['layout_json']);
  final cr = _map(lj['cr']);
  final m = cr['modules'];
  if (m is List && m.isNotEmpty) return [for (final x in m) if (_s(x).isNotEmpty) _s(x)];
  return const ['QUOTATION', 'SALES VISIT', 'JOB', 'SERVICE', 'CASE', 'CONTRACT'];
}

/// Default CR template (`layout_json.cr_default`), else the first.
Map<String, dynamic>? defaultCrTemplate(Map<String, dynamic> ctx) {
  final raw = ctx['request_templates'];
  if (raw is! List || raw.isEmpty) return null;
  final list = [for (final t in raw) if (t is Map) Map<String, dynamic>.from(t)];
  return list.where((t) => _map(t['layout_json'])['cr_default'] == true).firstOrNull ?? list.firstOrNull;
}

// ───────────────────────────────────────── Quotation Template-2 parts

/// Calc table views of Template-2 (web quotationCalcModel.js CALC_VIEW_MODES).
const kCalcViewModes = ['document', 'full', 'section'];

/// The saved calc view mode (anything else = document).
String calcViewModeOf(Object? documentOptions) {
  final cv = _map(_map(documentOptions)['calc_view']);
  final m = _s(cv['mode']);
  return kCalcViewModes.contains(m) ? m : 'document';
}

/// Flags from `document_options.calc_view` onto loaded lines (same order as saved):
/// `_sec_break` / `_sec_label` (a section total after the line), `_sel` (selected).
List<Map<String, dynamic>> applyCalcViewToLines(List<Map<String, dynamic>> lines, Object? calcView) {
  final cv = _map(calcView);
  final breaks = <int, String>{};
  if (cv['breaks'] is List) {
    for (final b in cv['breaks'] as List) {
      final i = int.tryParse(_s(b is Map ? b['after'] : null));
      if (i != null && i >= 0 && i < lines.length) breaks[i] = _s(b is Map ? b['label'] : '');
    }
  }
  final selected = <int>{if (cv['selected'] is List) for (final x in cv['selected'] as List) ?int.tryParse(_s(x))};
  if (breaks.isEmpty && selected.isEmpty) return lines;
  return [
    for (var i = 0; i < lines.length; i++)
      {
        ...lines[i],
        if (breaks.containsKey(i)) '_sec_break': true,
        if ((breaks[i] ?? '').isNotEmpty) '_sec_label': breaks[i],
        if (selected.contains(i)) '_sel': true,
      },
  ];
}

/// `calc_view` for the lines being saved — indexes after blank rows are dropped
/// (the server re-inserts the lines on every save, so ids are not stable).
Map<String, dynamic> buildCalcView(String mode, List<Map<String, dynamic>> lines, {required bool Function(Map<String, dynamic>) isBlank}) {
  final breaks = <Map<String, dynamic>>[];
  final selected = <int>[];
  var i = 0;
  for (final l in lines) {
    if (isBlank(l)) continue;
    if (l['_sec_break'] == true) {
      final label = _s(l['_sec_label']);
      breaks.add({'after': i, if (label.isNotEmpty) 'label': label.length > 120 ? label.substring(0, 120) : label});
    }
    if (l['_sel'] == true) selected.add(i);
    i++;
  }
  return {'v': 1, 'mode': kCalcViewModes.contains(mode) ? mode : 'document', 'breaks': breaks, 'selected': selected};
}

/// Per-document header override (`header_json`) as a map (null when none).
Map<String, dynamic>? headerJsonOf(Object? v) {
  final m = _map(v);
  return m.isEmpty ? null : m;
}

const kHeaderLineKeys = ['name_th', 'name_en', 'address', 'tel', 'fax', 'email', 'website', 'tax_id'];

/// header_json for the API (web sanitizeHeader): empty → null; text lines trimmed.
String? headerJsonPayload(Object? v) {
  final h = headerJsonOf(v);
  if (h == null) return null;
  final out = <String, dynamic>{...h};
  final lines = <String, String>{};
  final raw = _map(h['lines']);
  for (final k in kHeaderLineKeys) {
    final s = _s(raw[k]);
    if (s.isNotEmpty) lines[k] = s.length > 500 ? s.substring(0, 500) : s;
  }
  if (lines.isEmpty) {
    out.remove('lines');
  } else {
    out['lines'] = lines;
  }
  out.removeWhere((_, x) => x == null);
  return out.isEmpty ? null : jsonEncode(out);
}

/// One condition / payment line `{th, en, on}`.
typedef CondLine = Map<String, dynamic>;

List<CondLine> _condLines(Object? v) => [
      if (v is List)
        for (final x in v)
          if (x is Map && (_s(x['th']).isNotEmpty || _s(x['en']).isNotEmpty || x['_new'] == true))
            {'th': _s(x['th']), 'en': _s(x['en']), 'on': x['on'] != false},
    ];

/// `document_options.conditions` → `{template_id, items, payment}` (web quotationConditions.js).
Map<String, dynamic> conditionsOf(Object? documentOptions) {
  final c = _map(_map(documentOptions)['conditions']);
  final pay = c['payment'];
  return {
    'template_id': c['template_id'],
    'items': _condLines(c['items']),
    'payment': pay is Map ? _condLines([pay]) : _condLines(pay),
  };
}

/// The business's condition sets (`condition_templates` of the quotation context).
List<Map<String, dynamic>> conditionTemplatesOf(Map<String, dynamic> ctx) => [
      if (ctx['condition_templates'] is List)
        for (final t in ctx['condition_templates'] as List)
          if (t is Map) Map<String, dynamic>.from(t),
    ];

/// The conditions copied from a condition set.
Map<String, dynamic> conditionsFromTemplate(Map<String, dynamic> t) => {
      'template_id': t['id'],
      'items': _condLines(t['conditions']),
      'payment': _condLines(t['payment']),
    };
