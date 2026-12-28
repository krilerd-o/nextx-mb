import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/widgets/fields/nx_pick_option.dart';
import 'package:nextx_mobile/widgets/fields/field_ui_type.dart';
import 'package:nextx_mobile/screens/crm/custom_views.dart';
import 'package:nextx_mobile/core/workspace_models.dart';
import 'package:nextx_mobile/core/doc_form/job_form_rules.dart';
import 'package:nextx_mobile/core/doc_form/doc_template_fields.dart';
import 'package:nextx_mobile/core/doc_form/doc_form_rules.dart';
import 'package:nextx_mobile/screens/doc_form/doc_form_launcher.dart';

import 'support/doc_form_harness.dart';
import 'support/r89_job_fake.dart';

/// R201: ใบสั่งงานตามรูปแบบเอกสารของธุรกิจ — หน้าต่างเลือกรูปแบบตอนสร้าง,
/// ฟิลด์ Template-1 / Template-2 / Service Request (CR), แก้ไขไม่เปลี่ยนรูปแบบ,
/// ทำซ้ำส่ง duplicate_from_id.

final List<Map<String, dynamic>?> results = [];

Widget opener({DocFormMode mode = DocFormMode.create, String? id}) => Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            key: const ValueKey('open'),
            onPressed: () async => results.add(await openDocForm(context, module: 'job', mode: mode, id: id)),
            child: const Text('open'),
          ),
        ),
      ),
    );

final ctxAll = <String, Object>{
  ...fakeJobContext,
  'picker_layouts': ['template1', 'template2', 'request1'],
  'service_request': {'enabled': true},
  'request_templates': [
    {'id': 9, 'name': 'CR มาตรฐาน', 'layout_key': 'request1', 'layout_json': {'cr_default': true, 'cr': {'modules': ['QUOTATION', 'JOB', 'HR']}}},
  ],
  'document': {
    'new_defaults': <String, Object>{},
    'options': {
      'work_types': [{'key': 'install', 'label_th': 'ติดตั้ง'}, {'key': 'repair', 'label_th': 'ซ่อม'}, {'key': 'other', 'label_th': 'อื่น ๆ'}],
      'system_types': [{'key': 'cctv', 'label_th': 'กล้องวงจรปิด'}],
      'service_results': [{'key': 'done', 'label_th': 'เรียบร้อย'}],
      'service_types': [{'key': 'pm', 'label_th': 'บำรุงรักษา'}, {'key': 'fix', 'label_th': 'แก้ไข'}],
    },
  },
};

Future<DocFormHarness> openJob(WidgetTester tester, {DocFormMode mode = DocFormMode.create, String? id, Map<String, Object?> ctx = const {}, Map<String, Object?> extra = const {}}) async {
  final h = DocFormHarness(tester);
  await h.pump(opener(mode: mode, id: id), jobFakeReplies(extra: {'GET /api/field-service/job-form-context': {...ctxAll, ...ctx}, ...extra}),
      menus: const ['job', 'case', 'service_contract', 'account', 'contact', 'asset'], size: const Size(430, 2400));
  installJobFakeServer(h.adapter);
  await h.tap(const ValueKey('open'));
  await h.settle();
  return h;
}

Future<void> toDetails(DocFormHarness h) async {
  await h.type('job_name', 'งานทดสอบรูปแบบ');
  await h.tap(const ValueKey('docform-next'));
  await h.type('cf_gate_code', '#1');
  await h.tap(const ValueKey('docform-next'));
  await h.tap(const ValueKey('docform-next'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(results.clear);

  test('rules: layouts, foreign fields, ticks, CR json', () {
    expect(normJobLayout('REQUEST1'), 'request1');
    expect(normJobLayout('x'), 'template1');
    expect(pickerLayouts(ctxAll, docType: 'job'), ['template1', 'template2', 'request1']);
    // An older server without picker_layouts: Service Request only when said to be on.
    expect(pickerLayouts({'layouts': {'allowed_layouts': ['template1', 'template2']}}, docType: 'job'), ['template1', 'template2']);
    final f1 = foreignTemplateFields(ctxAll, 'job', 'template1');
    expect(f1.containsAll(['work_types', 'system_status', 'cr_json']), isTrue);
    expect(f1.contains('description') || f1.contains('customer_email') || f1.contains('service_types'), isFalse);
    expect(tickList('["a","b"]'), ['a', 'b']);
    expect(tickList(['a']), ['a']);
    expect(tickList('a, b'), ['a', 'b']);
    final cr = crJsonWith('{"info":{"cr_no":"CR1","description":"x"},"sections":[1]}', {'description': 'y'});
    expect(jsonDecode(cr), {'info': {'cr_no': 'CR1', 'description': 'y'}, 'sections': [1]});
    final dup = jobDuplicateValues({'template_key': 'request1', 'job_template_id': 9, 'cr_json': cr, 'job_name': 'A'}, ctx: ctxAll);
    expect([dup['template_key'], dup['job_template_id'], crInfoOf(dup['cr_json'])['cr_no']], ['request1', 9, '']);
    final dup2 = jobDuplicateValues({'template_key': 'request1', 'cr_json': cr}, ctx: fakeJobContext);
    expect([dup2['template_key'], dup2.containsKey('cr_json')], ['template1', false], reason: 'Service Request off → a service job');
  });

  testWidgets('create: the sheet asks which document; Template-2 shows its own ticks and saves them', (tester) async {
    final h = await openJob(tester);
    expect(find.byKey(const ValueKey('joblayout-picker')), findsOneWidget);
    expect(find.text('Template-2 · Service Report แบบใหม่'), findsWidgets);
    expect(find.text('Service Request (CR)'), findsWidgets);
    await h.tap(const ValueKey('joblayout-template2'));
    await toDetails(h);
    expect(find.byKey(const ValueKey('job-template-parts-template2')), findsOneWidget);
    expect(find.byKey(const ValueKey('job-tick-service_types-pm')), findsNothing, reason: 'Template-1 ticks hidden');
    await h.tap(const ValueKey('job-tick-work_types-install'));
    await h.tap(const ValueKey('job-tick-work_types-other'));
    await h.type('work_type_other', 'ย้ายตู้');
    await h.tap(const ValueKey('job-tick-system_types-cctv'));
    await h.tap(const ValueKey('job-choice-system_status-abnormal'));
    await h.tap(const ValueKey('docform-save'), settleFrames: 12);
    final b = h.body('POST', '/api/entity/job');
    expect(b['template_key'], 'template2');
    expect(b['job_template_id'], 2);
    expect(jsonDecode(b['work_types'] as String), ['install', 'other']);
    expect([b['work_type_other'], jsonDecode(b['system_types'] as String), b['system_status']], ['ย้ายตู้', ['cctv'], 'abnormal']);
  });

  // The BA form: system names have only an English label (`label_th` is "", not null).
  const systems = [
    {'key': 'fm200', 'label_th': '', 'label_en': 'FM200 Fire Suppression System'},
    {'key': 'hssd', 'label_th': ' ', 'label_en': 'HSSD'},
    {'key': 'co2', 'label_th': '', 'label_en': ''},
  ];

  test('tick labels: the language asked for, else the other one, else the key', () {
    for (final g in ['work_types', 'system_types', 'service_results', 'service_types', 'acknowledgement']) {
      final ctx = {
        'document': {'options': {g: [...systems, {'key': 'th', 'label_th': 'ไทย', 'label_en': ''}]}},
        'template_fields': {'acknowledgement_options': [...systems, {'key': 'th', 'label_th': 'ไทย', 'label_en': ''}]},
      };
      for (final en in [false, true]) {
        expect([for (final o in docTickOptions(ctx, g, en: en)) o.label], ['FM200 Fire Suppression System', 'HSSD', 'co2', 'ไทย'], reason: '$g en=$en');
      }
    }
    final both = {'document': {'options': {'work_types': [{'key': 'a', 'label_th': 'ติดตั้ง', 'label_en': 'Install'}]}}};
    expect(docTickOptions(both, 'work_types').single.label, 'ติดตั้ง');
    expect(docTickOptions(both, 'work_types', en: true).single.label, 'Install');
  });

  test('an empty Thai label never hides the name elsewhere', () {
    expect(fieldLabel({'name': 'x', 'label_th': '', 'label': 'Site'}), 'Site');
    expect(NxPickOption.fromMap({'value': 'v', 'label_th': '', 'label': 'Label'}).label, 'Label');
    expect(WsStatus({'id': 1, 'label_th': '', 'name': 'Open'}).label, 'Open');
    expect(nxLabel({'value': 'v', 'label_th': '', 'label_en': 'English'}), 'English');
    expect(jobChoices('job_type', {'job_type': [{'value': 'v', 'value_th': '', 'label': 'ป้าย'}]}, const []).single.label, 'ป้าย');
  });

  testWidgets('create: Template-2 system chips show the English name when Thai is empty', (tester) async {
    final doc = (ctxAll['document'] as Map).cast<String, Object>();
    final h = await openJob(tester, ctx: {'document': {...doc, 'options': {...(doc['options'] as Map), 'system_types': systems}}});
    await h.tap(const ValueKey('joblayout-template2'));
    await toDetails(h);
    expect(find.descendant(of: find.byKey(const ValueKey('job-tick-system_types-fm200')), matching: find.text('FM200 Fire Suppression System')), findsOneWidget);
    await h.tap(const ValueKey('job-tick-system_types-fm200'));
    await h.tap(const ValueKey('docform-save'), settleFrames: 12);
    expect(jsonDecode(h.body('POST', '/api/entity/job')['system_types'] as String), ['fm200']);
  });

  testWidgets('create: Template-1 service types + manday', (tester) async {
    final h = await openJob(tester);
    await h.tap(const ValueKey('joblayout-template1'));
    await toDetails(h);
    expect(find.byKey(const ValueKey('job-tick-work_types-install')), findsNothing);
    await h.tap(const ValueKey('job-tick-service_types-pm'));
    await h.tap(const ValueKey('job-choice-manday_charged-charged'));
    await h.type('manday_qty', '1.5');
    await h.tap(const ValueKey('docform-save'), settleFrames: 12);
    final b = h.body('POST', '/api/entity/job');
    expect([b['template_key'], jsonDecode(b['service_types'] as String), b['manday_charged'], '${b['manday_qty']}'], ['template1', ['pm'], 'charged', '1.5']);
  });

  testWidgets('create: Service Request → CR card, job type request, cr_json info; one layout → no sheet', (tester) async {
    final h = await openJob(tester);
    await h.tap(const ValueKey('joblayout-request1'));
    await toDetails(h);
    expect(find.byKey(const ValueKey('job-cr-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('job-template-parts-template2')), findsNothing);
    await h.type('_cr_description', 'เพิ่มรายงานยอดขายรายเดือน');
    await h.tap(const ValueKey('job-cr-module-HR'));
    await h.type('_cr_effort_prog', '3');
    await h.tap(const ValueKey('docform-save'), settleFrames: 12);
    final b = h.body('POST', '/api/entity/job');
    expect([b['template_key'], b['job_template_id'], b['job_type']], ['request1', 9, 'request']);
    final info = crInfoOf(b['cr_json']);
    expect([info['description'], info['modules'], (info['effort'] as Map)['prog']], ['เพิ่มรายงานยอดขายรายเดือน', ['HR'], 3]);

    final h2 = await openJob(tester, ctx: {'picker_layouts': ['template1']});
    expect(find.byKey(const ValueKey('joblayout-picker')), findsNothing);
    expect(h2.called('GET', '/api/field-service/job-form-context'), isTrue);
  });

  testWidgets('CR off for this business/package: no CR in the sheet or the job types', (tester) async {
    final h = await openJob(tester, ctx: {'picker_layouts': ['template1', 'template2'], 'service_request': {'enabled': false}});
    expect(find.byKey(const ValueKey('joblayout-picker')), findsOneWidget);
    expect(find.byKey(const ValueKey('joblayout-template2')), findsOneWidget);
    expect(find.byKey(const ValueKey('joblayout-request1')), findsNothing);
    await h.tap(const ValueKey('joblayout-template1'));
    await h.tap(const ValueKey('job-type-pick'));
    expect(find.byKey(const ValueKey('jobtype-service')), findsOneWidget);
    expect(find.byKey(const ValueKey('jobtype-request')), findsNothing);
    expect(serviceRequestOn({'picker_layouts': ['template1', 'request1']}), isTrue);
    expect(serviceRequestOn({'picker_layouts': ['template1']}), isFalse);
    expect(serviceRequestOn({'service_request': {'enabled': false}}), isFalse);
  });

  testWidgets('one layout (Template-2 only): no sheet, that layout is used', (tester) async {
    final h = await openJob(tester, ctx: {'picker_layouts': ['template2'], 'layouts': {'allowed_layouts': ['template2'], 'default_layout': 'template1'}});
    expect(find.byKey(const ValueKey('joblayout-picker')), findsNothing);
    await toDetails(h);
    expect(find.byKey(const ValueKey('job-template-parts-template2')), findsOneWidget);
    await h.tap(const ValueKey('docform-save'), settleFrames: 12);
    expect(h.body('POST', '/api/entity/job')['template_key'], 'template2');
  });

  testWidgets('edit a Service Request: layout not sent again; duplicate sends duplicate_from_id', (tester) async {
    final cr = {...fakeJob1, 'template_key': 'request1', 'job_template_id': 9, 'job_type': 'request', 'cr_json': '{"info":{"cr_no":"CR2600001","description":"เดิม"}}'};
    final h = await openJob(tester, mode: DocFormMode.edit, id: '1', extra: {'GET /api/entity/job/1': cr});
    expect(find.byKey(const ValueKey('joblayout-picker')), findsNothing);
    await h.tap(const ValueKey('docform-step-3'));
    expect(find.text('CR No. CR2600001'), findsOneWidget);
    await h.type('_cr_description', 'ใหม่');
    await h.tap(const ValueKey('docform-save'), settleFrames: 10);
    final b = h.body('PUT', '/api/entity/job/1');
    expect(b.containsKey('template_key'), isFalse);
    expect(crInfoOf(b['cr_json']), {'cr_no': 'CR2600001', 'description': 'ใหม่'});

    final d = await openJob(tester, mode: DocFormMode.duplicate, id: '1');
    await d.tap(const ValueKey('docform-step-3'));
    await d.tap(const ValueKey('docform-save'), settleFrames: 12);
    final db = d.body('POST', '/api/entity/job');
    expect(db['duplicate_from_id'], 1);
    expect(db['template_key'], 'template2');
  });
}
