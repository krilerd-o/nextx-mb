import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/cv_fixture.dart';

Map<String, dynamic> _body(Object? data) => data is String ? jsonDecode(data) as Map<String, dynamic> : Map<String, dynamic>.from(data as Map);

Future<void> _openViews(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('crm-cv-row')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('views sheet: plain group names, what each view shows, default badge, current ✓', (tester) async {
    await pumpLeadList(tester);
    await _openViews(tester);
    expect(find.text('มุมมองระบบ · 1'), findsOneWidget, reason: '"ALL" in plain words');
    expect(find.text('ส่วนตัว · 2'), findsOneWidget);
    final sub = tester.widget<Text>(find.byKey(const ValueKey('cv-sub-2'))).data!;
    expect(sub, contains('สถานะ: ใหม่, ติดต่อแล้ว'));
    expect(sub, contains('อีก 1 เงื่อนไข'));
    expect(sub, contains('เดือนนี้'));
    expect(tester.widget<Text>(find.byKey(const ValueKey('cv-sub-3'))).data, contains('เจ้าของ: กฤษฎา'));
    expect(find.byKey(const ValueKey('cv-default-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('cv-search')), findsNothing, reason: 'search only for long lists');
    // Tap a view: the list asks with cv_id.
    await tester.tap(find.byKey(const ValueKey('cv-row-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cv-row-2')), findsNothing);
  });

  testWidgets('actions sheet: make default (PUT is_default) and delete (confirm → DELETE)', (tester) async {
    final (_, api) = await pumpLeadList(tester, replies: {
      'PUT /api/customviews/2': {'id': 2, 'name': 'ลีดร้อน', 'is_default': true},
      'DELETE /api/customviews/3': {'ok': true},
    });
    await _openViews(tester);
    await tester.tap(find.byKey(const ValueKey('cv-more-2')));
    await tester.pumpAndSettle();
    for (final k in ['use', 'edit', 'copy', 'default', 'delete']) {
      expect(find.byKey(ValueKey('cv-act-$k')), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const ValueKey('cv-act-default')));
    await tester.pumpAndSettle();
    final put = api.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/customviews/2');
    expect(_body(put.data), {'is_default': true});

    await _openViews(tester);
    await tester.tap(find.byKey(const ValueKey('cv-more-3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cv-act-default')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cv-act-delete')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cv-delete-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cv-delete-ok')));
    await tester.pumpAndSettle();
    expect(api.callKeys, contains('DELETE /api/customviews/3'));
  });

  testWidgets('duplicate opens the copy in the editor; save updates the copy', (tester) async {
    final copy = {
      'id': 9,
      'name': 'ลีดร้อน (copy)',
      'visibility': 'public',
      'conditions': [
        {'field': 'leadstatus', 'operator': 'in', 'value': ['New']},
      ],
      'can_edit': true,
      'can_delete': true,
    };
    final (_, api) = await pumpLeadList(tester, replies: {
      'POST /api/customviews/2/duplicate': copy,
      'PUT /api/customviews/9': copy,
    });
    await _openViews(tester);
    await tester.tap(find.byKey(const ValueKey('cv-more-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cv-act-copy')));
    await tester.pumpAndSettle();
    expect(find.text('แก้ไขมุมมอง'), findsOneWidget);
    final name = tester.widget<TextField>(find.byKey(const ValueKey('cv-name'))).controller!;
    expect(name.selection.textInside(name.text), 'ลีดร้อน (copy)', reason: 'name selected, ready to type over');
    expect(find.byKey(const ValueKey('cv-cond-0')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('cv-delete')));
    expect(find.byKey(const ValueKey('cv-delete')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('cv-name')), 'ลีดใหม่ทีม A');
    await tester.tap(find.byKey(const ValueKey('cv-save')));
    await tester.pumpAndSettle();
    final put = api.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/customviews/9');
    final body = _body(put.data);
    expect(body['name'], 'ลีดใหม่ทีม A');
    expect(body['conditions'], [
      {'field': 'leadstatus', 'operator': 'in', 'value': ['New']},
    ]);
  });

  testWidgets('create: name required, who sees it as three tiles, quick conditions, more periods', (tester) async {
    final (_, api) = await pumpLeadList(tester, replies: {
      'POST /api/customviews': {'id': 12, 'name': 'ของฉันปีที่แล้ว'},
    });
    await _openViews(tester);
    await tester.tap(find.byKey(const ValueKey('cv-create')));
    await tester.pumpAndSettle();
    expect(find.text('สร้างมุมมอง'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('cv-save')));
    await tester.pumpAndSettle();
    expect(api.callKeys, isNot(contains('POST /api/customviews')), reason: 'no name → not saved');

    await tester.enterText(find.byKey(const ValueKey('cv-name')), 'ของฉันปีที่แล้ว');
    await tester.tap(find.byKey(const ValueKey('cv-vis-public')));
    await tester.ensureVisible(find.byKey(const ValueKey('cv-quick-mine')));
    await tester.tap(find.byKey(const ValueKey('cv-quick-mine')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cv-cond-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('cv-period-lastyear')), findsNothing, reason: 'less common periods folded');
    await tester.ensureVisible(find.byKey(const ValueKey('cv-period-more')));
    await tester.tap(find.byKey(const ValueKey('cv-period-more')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('cv-period-lastyear')));
    await tester.tap(find.byKey(const ValueKey('cv-period-lastyear')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('cv-sort-order')));
    await tester.tap(find.byKey(const ValueKey('cv-sort-order')));
    await tester.tap(find.byKey(const ValueKey('cv-save')));
    await tester.pumpAndSettle();
    final body = _body(api.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/customviews').data);
    expect(body['name'], 'ของฉันปีที่แล้ว');
    expect(body['visibility'], 'public');
    expect(body['conditions'], [
      {'field': 'smownerid', 'operator': 'eq', 'value': '1'},
    ]);
    expect(body['period'], {'field': 'createdtime', 'preset': 'lastyear'});
    expect(body['sort_order'], 'asc');
  });

  testWidgets('editor: a condition from the field picker; leaving with edits asks first', (tester) async {
    await pumpLeadList(tester);
    await _openViews(tester);
    await tester.tap(find.byKey(const ValueKey('cv-create')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('cv-quick-other')));
    await tester.tap(find.byKey(const ValueKey('cv-quick-other')));
    await tester.pumpAndSettle();
    expect(find.text('ใช้บ่อย'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cv-field-lastname')).last);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('cv-cond-field-0')), matching: find.text('นามสกุล')), findsOneWidget);
    // Second condition → "และ" pill switches to "หรือ".
    await tester.tap(find.byKey(const ValueKey('cv-add-cond')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cv-field-leadstatus')).last);
    await tester.pumpAndSettle();
    expect(find.text('ใหม่'), findsWidgets, reason: 'status values as chips');
    await tester.tap(find.byKey(const ValueKey('cv-logic')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('cv-logic')), matching: find.text('หรือ')), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nx-discard-dialog')), findsOneWidget);
  });

  testWidgets('filter sheet: long sheets fold groups; chosen filters become a new view', (tester) async {
    final (_, api) = await pumpLeadList(tester, replies: {
      'POST /api/customviews': {'id': 15, 'name': 'สถานะใหม่'},
    });
    await tester.tap(find.byTooltip('ตัวกรอง').first);
    await tester.pumpAndSettle();
    // First group open, the others folded to their headers.
    expect(find.byKey(const ValueKey('filter-group-pl:leadstatus')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('filter-group-pl:leadstatus')), matching: find.text('ใหม่')), findsOneWidget);
    final sheet = find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.byKey(const ValueKey('filter-head-pl:leadsource')), 120, scrollable: sheet);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('filter-group-pl:leadsource')), matching: find.text('เว็บไซต์')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('filter-head-pl:leadsource')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('filter-group-pl:leadsource')), matching: find.text('เว็บไซต์')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filter-head-pl:leadsource')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('filter-summary-pl:leadsource'))).data, 'เว็บไซต์');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('filter-head-pl:leadstatus')), -120, scrollable: sheet);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('filter-group-pl:leadstatus')), matching: find.text('ใหม่')));
    await tester.pumpAndSettle();
    expect(find.text('ใช้ตัวกรอง (2)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('filter-save-view')));
    await tester.pumpAndSettle();
    expect(find.text('สร้างมุมมอง'), findsWidgets);
    expect(find.byKey(const ValueKey('cv-cond-1')), findsOneWidget, reason: 'both filters prefilled');
    await tester.enterText(find.byKey(const ValueKey('cv-name')), 'สถานะใหม่');
    await tester.tap(find.byKey(const ValueKey('cv-save')));
    await tester.pumpAndSettle();
    final body = _body(api.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/customviews').data);
    expect(body['conditions'], containsAll([
      {'field': 'leadstatus', 'operator': 'in', 'value': ['New']},
      {'field': 'leadsource', 'operator': 'in', 'value': ['Web']},
    ]));
    final last = api.calls.lastWhere((c) => c.path == '/api/entity/lead');
    expect(last.queryParameters['cv_id'], '15');
    expect(last.queryParameters.keys.where((k) => k.startsWith('filter[')), isEmpty, reason: 'temporary filters cleared');
  });
}
