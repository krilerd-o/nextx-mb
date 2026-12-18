import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/core/doc_form/doc_form_rules.dart';
import 'package:nextx_mobile/core/doc_form/quotation_math.dart';
import 'package:nextx_mobile/screens/doc_form/barcode_scan_sheet.dart';
import 'package:nextx_mobile/screens/doc_form/doc_form_launcher.dart';

import 'support/doc_form_harness.dart';
import 'support/r86_quote_fake.dart';

/// R202 — quotation per template on the app: the "which document?" sheet on
/// create, Template-1 / Template-2 parts, header_json + calc_view kept on
/// duplicate / revise / edit, remark rows and section totals.

final List<Map<String, dynamic>?> results = [];

Widget opener({DocFormMode mode = DocFormMode.create, String? id}) => Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            key: const ValueKey('open'),
            onPressed: () async => results.add(await openDocForm(context, module: 'quotation', mode: mode, id: id)),
            child: const Text('open'),
          ),
        ),
      ),
    );

final ctxWithConditions = {
  ...fakeQuoteContext,
  'condition_templates': [
    {
      'id': 'standard',
      'name': 'มาตรฐาน',
      'is_default': true,
      'conditions': [
        {'th': 'กำหนดยืนราคา {validity_days} วัน', 'en': 'VALIDITY', 'on': true},
        {'th': 'รับประกัน {warranty_months} เดือน', 'en': 'GUARANTEE', 'on': true},
      ],
      'payment': [{'th': '{payment_details}', 'en': '', 'on': true}],
    },
    {
      'id': 'gov',
      'name': 'ราชการ',
      'conditions': [{'th': 'ส่งมอบตามสัญญา', 'en': '', 'on': true}],
      'payment': [{'th': 'ชำระตามงวดงาน', 'en': '', 'on': true}],
    },
  ],
};

/// A Template-2 source: own header, conditions, a section total after line 0.
final source12 = <String, Object?>{
  'GET /api/entity/quotation/12': {
    'id': 12, 'quotation_no': 'QT26-0012', 'quotation_status': 'เปิดใบเสนอราคา', 'revision_no': 0,
    'customer_name': 'บริษัท สยามเทค โซลูชั่น จำกัด', 'related_account_id': 5, 'title_th': 'ระบบกล้อง', 'quote_date': '2026-11-01',
    'valid_until': '2026-12-01', 'validity_days': 30, 'tax_type': 'exclude', 'tax_rate': 7, 'smownerid': 2,
    'template_key': 'template2', 'template_id': 2, 'project_name': 'PR-7788', 'include_installation': 1, 'authorized_user_id': 1,
    'sample_text': '<p>คำนำเก่าของ Template-1</p>',
    'header_json': jsonEncode({'style': 'centered', 'lines': {'name_th': 'บริษัท สาขาชลบุรี จำกัด'}}),
    'document_options': {
      'conditions': {'template_id': 'gov', 'items': [{'th': 'ส่งมอบตามสัญญา', 'en': '', 'on': true}], 'payment': [{'th': 'ชำระตามงวดงาน', 'en': '', 'on': true}]},
      'signers': {'authorizer': {'position': 'กรรมการผู้จัดการ'}},
      'calc_view': {'v': 1, 'mode': 'section', 'breaks': [{'after': 0, 'label': 'งานกล้อง'}], 'selected': []},
    },
  },
  'GET /api/quotation/12/lines': {
    'list': [
      {'id': 1, 'line_no': 1, 'line_type': 'product', 'product_id': 31, 'description': 'กล้อง IP', 'quantity': 4, 'unit': 'ตัว', 'unit_price': 3500, 'discount_type': 'amount', 'discount_amount': 0, 'tax_pct': 7},
      {'id': 2, 'line_no': 2, 'line_type': 'service', 'service_id': 7, 'description': 'ติดตั้ง', 'quantity': 1, 'unit': 'งาน', 'unit_price': 5000, 'discount_type': 'amount', 'discount_amount': 0, 'tax_pct': 7},
    ],
  },
  'GET /api/quotation/12/revisions': {'list': [{'id': 12, 'revision_no': 0}]},
  'POST /api/quotation/12/revise': {'id': 13, 'quotation_no': 'QT26-0012-R1', 'revision_no': 1},
  'POST /api/quotation/save': {'id': 12, 'quotation': {'id': 12, 'quotation_no': 'QT26-0012'}},
  'GET /api/quotation/context': ctxWithConditions,
};

Future<DocFormHarness> openForm(WidgetTester tester, {DocFormMode mode = DocFormMode.create, String? id, Map<String, Object?> extra = const {}, bool autoPick = true}) async {
  final h = DocFormHarness(tester)..autoPickQuotationLayout = autoPick;
  await h.pump(opener(mode: mode, id: id), quoteFakeReplies(extra: {'GET /api/quotation/context': ctxWithConditions, ...extra}));
  installQuoteFakeServer(h.adapter);
  await h.tap(const ValueKey('open'));
  await h.settle();
  return h;
}

Future<void> search(DocFormHarness h, String key, String text) async {
  await h.tester.enterText(find.byKey(ValueKey(key)), text);
  await h.tester.pump(const Duration(milliseconds: 350));
  await h.settle();
}

Future<void> customerAndLine(DocFormHarness h) async {
  await h.tap(const ValueKey('qt-customer-pick'));
  await search(h, 'customer-search', 'สยาม');
  await h.tap(const ValueKey('customer-hit-account-5'));
  await h.tap(const ValueKey('docform-next'));
  await h.tap(const ValueKey('qt-add-catalog'));
  await search(h, 'catalog-search', 'kas');
  await h.tap(const ValueKey('catalog-hit-product-31'));
  await h.tap(const ValueKey('catalog-confirm'));
}

Future<void> enter(DocFormHarness h, String key, String text) async {
  final f = find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText));
  final target = f.evaluate().isNotEmpty ? f.first : find.byKey(ValueKey(key)).first;
  await h.tester.ensureVisible(target);
  await h.tester.enterText(target, text);
  await h.settle(3);
}

Finder byKeyPrefix(String prefix) => find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith(prefix));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    results.clear();
    DocFormHooks.reset();
  });

  group('rules', () {
    test('calc_view: flags on load ⇄ indexes on save (blank rows dropped)', () {
      final lines = applyCalcViewToLines(
        [{'description': 'a'}, {'description': 'b'}, {'description': 'c'}],
        {'mode': 'section', 'breaks': [{'after': 1, 'label': 'ชุด 1'}], 'selected': [2]},
      );
      expect([lines[1]['_sec_break'], lines[1]['_sec_label'], lines[2]['_sel']], [true, 'ชุด 1', true]);
      final withBlank = [lines[0], blankQuotationLine(), lines[1], lines[2]];
      final cv = buildCalcView('section', withBlank, isBlank: isBlankQuotationLine);
      expect(cv, {'v': 1, 'mode': 'section', 'breaks': [{'after': 1, 'label': 'ชุด 1'}], 'selected': [2]});
      expect(calcViewModeOf({'calc_view': {'mode': 'weird'}}), 'document');
      final payload = quotationLinesPayload(withBlank);
      expect(payload.any((l) => l.keys.any((k) => k.startsWith('_'))), isFalse, reason: 'client flags never reach the API');
    });

    test('header_json: blank lines dropped, empty → null, other keys kept', () {
      expect(headerJsonPayload(null), isNull);
      expect(headerJsonPayload({'lines': {'name_th': '  '}}), isNull);
      final s = headerJsonPayload('{"style":"centered","lines":{"name_th":" ชื่อ ","tel":""}}');
      expect(jsonDecode(s!), {'style': 'centered', 'lines': {'name_th': 'ชื่อ'}});
    });

    test('conditions: per document → template set; legacy payment {th,en} read as a line', () {
      expect(conditionsOf({'conditions': {'payment': {'th': 'เครดิต', 'en': ''}}})['payment'], [{'th': 'เครดิต', 'en': '', 'on': true}]);
      final c = conditionsFromTemplate(Map<String, dynamic>.from((ctxWithConditions['condition_templates'] as List)[1] as Map));
      expect([c['template_id'], (c['items'] as List).single['th']], ['gov', 'ส่งมอบตามสัญญา']);
    });

    test('remark rows are never priced; template fields split by layout', () {
      final r = {...remarkQuotationLine(), 'description': 'ราคานี้ไม่รวมค่าขนส่ง', 'unit_price': 999};
      expect(computeLineAmounts(r).afterDisc, 0);
      expect(quotationLinesPayload([r]).single['line_type'], 'remark');
      expect(foreignTemplateFields(const {}, 'quotation', 'template1'), containsAll(['project_name', 'include_installation']));
      expect(foreignTemplateFields(const {}, 'quotation', 'template2'), containsAll(['sample_text', 'qline_remark_before']));
    });
  });

  testWidgets('create: the sheet offers both layouts; Template-2 parts are saved, Template-1 text is not', (tester) async {
    final h = await openForm(tester, autoPick: false);
    expect(find.byKey(const ValueKey('qtlayout-template1')), findsOneWidget);
    expect(find.byKey(const ValueKey('qtlayout-template2')), findsOneWidget);
    expect(find.text('Template-2 · ใบเสนอราคาแบบใหม่'), findsOneWidget);
    await h.tap(const ValueKey('qtlayout-template2'));
    await customerAndLine(h);
    await h.tap(const ValueKey('docform-next'));
    expect(find.byKey(const ValueKey('qt-template-parts-template2')), findsOneWidget);
    expect(find.byKey(const ValueKey('qt-template-parts-template1')), findsNothing);
    await h.type('project_name', 'PR-1001');
    await h.settle(3);
    await h.tap(const ValueKey('qt-include-installation'));
    await h.tap(const ValueKey('qt-cond-tpl-gov'));
    await h.tap(const ValueKey('qt-cond-add'));
    await enter(h, 'qt-cond-1-th#${2}', 'ราคารวมค่าขนส่ง');
    await enter(h, 'qt-signer-authorizer-position#2', 'กรรมการผู้จัดการ');
    await tester.ensureVisible(find.byKey(const ValueKey('qt-calc-view')));
    await tester.tap(find.text('ตารางเต็ม'));
    await h.settle(3);
    await h.tap(const ValueKey('qt-header-json'));
    await enter(h, 'qt-header-name_th#2', 'บริษัท สาขาระยอง จำกัด');
    await h.tap(const ValueKey('docform-next'));
    await h.tap(const ValueKey('docform-save'), settleFrames: 10);
    final f = Map<String, dynamic>.from(h.body('POST', '/api/quotation/save')['fields'] as Map);
    expect([f['template_key'], f['template_id'], f['project_name'], f['include_installation']], ['template2', 2, 'PR-1001', 1]);
    expect(f.containsKey('sample_text'), isFalse, reason: 'Template-1 intro is not sent for Template-2');
    final opts = Map<String, dynamic>.from(f['document_options'] as Map);
    final conds = Map<String, dynamic>.from(opts['conditions'] as Map);
    expect(conds['template_id'], 'gov');
    expect([for (final i in conds['items'] as List) i['th']], ['ส่งมอบตามสัญญา', 'ราคารวมค่าขนส่ง']);
    expect((opts['signers'] as Map)['authorizer'], {'position': 'กรรมการผู้จัดการ'});
    expect((opts['calc_view'] as Map)['mode'], 'full');
    expect(jsonDecode(f['header_json'] as String), {'lines': {'name_th': 'บริษัท สาขาระยอง จำกัด'}});
  });

  testWidgets('create: Template-1 shows intro / notes, not the Template-2 parts', (tester) async {
    final h = await openForm(tester, autoPick: false);
    await h.tap(const ValueKey('qtlayout-template1'));
    await customerAndLine(h);
    await h.tap(const ValueKey('docform-next'));
    expect(find.byKey(const ValueKey('qt-template-parts-template1')), findsOneWidget);
    expect(find.byKey(const ValueKey('qt-include-installation')), findsNothing);
    expect(find.byKey(const ValueKey('qt-calc-view')), findsNothing);
    await h.tap(const ValueKey('docform-next'));
    await h.tap(const ValueKey('docform-save'), settleFrames: 10);
    final f = Map<String, dynamic>.from(h.body('POST', '/api/quotation/save')['fields'] as Map);
    expect(f['template_key'], 'template1');
    expect([f.containsKey('project_name'), f.containsKey('include_installation')], [false, false]);
    expect((f['document_options'] as Map).containsKey('calc_view'), isFalse);
  });

  testWidgets('create: a single allowed layout skips the sheet', (tester) async {
    await openForm(tester, autoPick: false, extra: {
      'GET /api/quotation/context': {...ctxWithConditions, 'layouts': {'allowed_layouts': ['template2'], 'default_layout': 'template2'}},
    });
    expect(byKeyPrefix('qtlayout-'), findsNothing);
    expect(find.byKey(const ValueKey('docform-next')), findsOneWidget);
  });

  testWidgets('duplicate (Template-2): header, conditions, signers and the section total are copied', (tester) async {
    final h = await openForm(tester, mode: DocFormMode.duplicate, id: '12', extra: source12);
    expect(byKeyPrefix('qtlayout-'), findsNothing, reason: 'no sheet when copying');
    await h.tap(const ValueKey('docform-step-1'));
    expect(find.byKey(const ValueKey('qline-0-section')), findsOneWidget);
    await h.tap(const ValueKey('docform-step-3'));
    await h.tap(const ValueKey('docform-save'), settleFrames: 10);
    final b = h.body('POST', '/api/quotation/save');
    expect(b.containsKey('id'), isFalse);
    final f = Map<String, dynamic>.from(b['fields'] as Map);
    expect([f['template_key'], f['project_name'], f['include_installation'], f['authorized_user_id']], ['template2', 'PR-7788', 1, 1]);
    expect(jsonDecode(f['header_json'] as String), {'style': 'centered', 'lines': {'name_th': 'บริษัท สาขาชลบุรี จำกัด'}});
    expect(f.containsKey('sample_text'), isFalse);
    final opts = Map<String, dynamic>.from(f['document_options'] as Map);
    expect((opts['conditions'] as Map)['template_id'], 'gov');
    expect(opts['calc_view'], {'v': 1, 'mode': 'section', 'breaks': [{'after': 0, 'label': 'งานกล้อง'}], 'selected': []});
  });

  testWidgets('revise (Template-2): header + calc_view go to /revise', (tester) async {
    final h = await openForm(tester, mode: DocFormMode.revise, id: '12', extra: source12);
    await h.tap(const ValueKey('docform-step-3'));
    await h.type('revision_note', 'ปรับราคา');
    await h.settle(3);
    await h.tap(const ValueKey('docform-save'), settleFrames: 10);
    final b = h.body('POST', '/api/quotation/12/revise');
    final f = Map<String, dynamic>.from(b['fields'] as Map);
    expect(jsonDecode(f['header_json'] as String)['style'], 'centered');
    expect(((f['document_options'] as Map)['calc_view'] as Map)['breaks'], [{'after': 0, 'label': 'งานกล้อง'}]);
  });

  testWidgets('edit (Template-2): a remark row + moving the section total re-index calc_view', (tester) async {
    final h = await openForm(tester, mode: DocFormMode.edit, id: '12', extra: source12);
    await h.tap(const ValueKey('docform-step-1'));
    // Remove the break after line 0, put one after line 1.
    await h.tap(const ValueKey('qline-0-menu'));
    await h.tap(const ValueKey('qline-menu-section'));
    expect(find.byKey(const ValueKey('qline-0-section')), findsNothing);
    await h.tap(const ValueKey('qline-1-menu'));
    await h.tap(const ValueKey('qline-menu-section'));
    await tester.enterText(find.byKey(const ValueKey('qt-section-label')), 'งานติดตั้ง');
    await h.tap(const ValueKey('qt-section-ok'));
    expect(find.byKey(const ValueKey('qline-1-section')), findsOneWidget);
    await h.tap(const ValueKey('qt-add-remark-line'));
    await h.type('qline-2-desc', 'ราคานี้ไม่รวมค่าขนส่ง');
    await h.settle(3);
    expect(find.byKey(const ValueKey('qline-2-price')), findsNothing, reason: 'remark rows have no price');
    await h.tap(const ValueKey('docform-step-3'));
    await h.tap(const ValueKey('docform-save'), settleFrames: 10);
    final b = h.body('POST', '/api/quotation/save');
    expect(b['id'], '12');
    final f = Map<String, dynamic>.from(b['fields'] as Map);
    expect((f['document_options'] as Map)['calc_view'], {'v': 1, 'mode': 'section', 'breaks': [{'after': 1, 'label': 'งานติดตั้ง'}], 'selected': []});
    expect(f.containsKey('template_key'), isTrue);
    final lines = [for (final l in b['lines'] as List) Map<String, dynamic>.from(l as Map)];
    expect([for (final l in lines) l['line_type']], ['product', 'service', 'remark']);
    expect([lines[2]['description'], lines[2]['quantity'], lines[2]['unit_price']], ['ราคานี้ไม่รวมค่าขนส่ง', 0, 0]);
  });
}
