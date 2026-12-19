import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/office_legacy.dart';
import 'package:nextx_mobile/core/office_preview.dart';
import 'package:nextx_mobile/screens/chat/room/chat_file_viewer.dart';

Uint8List _f(String n) => File('test/fixtures/office/$n').readAsBytesSync();

void main() {
  test('kind by name / mime: docx, xlsx, csv, and old doc / xls', () {
    expect(officePreviewKind('งาน.DOCX'), 'docx');
    expect(officePreviewKind('x', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'), 'xlsx');
    expect(officePreviewKind('a.tsv'), 'csv');
    expect(officePreviewKind('old.doc'), 'doc');
    expect(officePreviewKind('OLD.XLS'), 'xls');
    expect(officePreviewKind('x', 'application/msword'), 'doc');
    expect(officePreviewKind('x', 'application/vnd.ms-excel'), 'xls');
    expect(officePreviewKind('deck.ppt'), isNull);
    expect(officeColumnName(0), 'A');
    expect(officeColumnName(27), 'AB');
  });

  test('Word: headings, bold / italic runs, bullets, table; blank paragraphs folded', () {
    final b = parseDocx(_f('report.docx'));
    expect(b.first.heading, 1);
    expect(b.first.text, 'ใบสรุปงานติดตั้ง');
    final customer = b.firstWhere((x) => x.text.startsWith('ลูกค้า'));
    expect(customer.runs.firstWhere((r) => r.text.contains('สยามพลัส')).bold, isTrue);
    expect(customer.runs.firstWhere((r) => r.text.contains('ศุกร์')).italic, isTrue);
    expect(b.where((x) => x.bullet).map((x) => x.text), ['แอร์ 18000 BTU', 'ท่อน้ำยา 4 เมตร']);
    final table = b.firstWhere((x) => x.table != null).table!;
    expect(table[1], ['แอร์', '2', '45,000']);
    final i = b.indexWhere((x) => x.table != null);
    // two empty paragraphs after the table become one
    expect(b.skip(i + 1).where((x) => x.text.isEmpty).length, 1);
    expect(b.last.text, 'หมายเหตุ: ชำระภายใน 30 วัน');
  });

  test('Excel: visible sheets, shared strings, numbers, booleans, cells by address', () {
    final s = parseXlsx(_f('sales.xlsx'));
    expect(s.map((x) => x.name), ['ยอดขาย', 'ทีม']); // hidden sheet left out
    expect(s[0].rows[0], ['เดือน', 'ยอดขาย', 'ปิดดีล']);
    expect(s[0].rows[1], ['ม.ค.', '125000.5', 'TRUE']);
    expect(s[0].rows[2], ['ก.พ.', '98000', 'FALSE']);
    expect(s[0].rows[5][4], 'ไกลออกไป'); // E6
    expect(s[0].columns, 5);
    expect(s[1].rows[1], ['Alice', 'ขาย']);
  });

  test('CSV: BOM, quoted comma / new line / "" and CRLF', () {
    final s = parseCsv(_f('leads.csv'));
    expect(s.rows[0], ['ชื่อ', 'เบอร์', 'หมายเหตุ']);
    expect(s.rows[1], ['สมชาย, ใจดี', '0812345678', 'บอกว่า "สนใจ"\nโทรกลับพรุ่งนี้']);
    expect(s.rows[2], ['Alice', '0899999999', '']);
    expect(s.rows.length, 3);
    expect(parseCsv(Uint8List.fromList('a\tb\n1\t2'.codeUnits)).rows, [
      ['a', 'b'],
      ['1', '2'],
    ]);
  });

  test('old Word (.doc): paragraphs in order, table rows / cells, blank lines folded', () {
    final b = parseDoc(_f('report.doc'));
    expect(b.first.text, 'ใบสรุปงานติดตั้ง');
    expect(b[1].text, 'ลูกค้า: บริษัท สยามพลัส จำกัด (นัดวันศุกร์)');
    expect(b.where((x) => x.table != null).single.table, [
      ['รายการ', 'จำนวน', 'ราคา'],
      ['แอร์', '2', '45,000'],
      ['ค่าแรง', '1', '3,500'],
    ]);
    expect(b.last.text, 'หมายเหตุ: ชำระภายใน 30 วัน');
    expect(b.where((x) => x.table == null && x.text.isEmpty).length, 1);
  });

  test('old Word (.doc), longer file: 8-bit and Unicode text, a two-line cell, heading right before nothing merges', () {
    final b = parseDoc(_f('long.doc'));
    expect(b.first.text, 'Big report “quotes” — café');
    expect(b[1].text, 'บรรทัด 1: รายละเอียดงานติดตั้งหน้างาน line 1');
    expect(b.where((x) => x.text.startsWith('บรรทัด ')).length, 150);
    final t = b.firstWhere((x) => x.table != null).table!;
    expect(t[0], ['หัวข้อ', 'ค่า']);
    expect(t[1], ['สองบรรทัด\nบรรทัดที่สอง', '']);
    expect(b.last.text, 'จบ');
  });

  test('old Excel (.xls): visible sheets, shared strings, numbers, booleans, cells by address', () {
    final s = parseXls(_f('sales.xls'));
    expect(s.map((x) => x.name), ['ยอดขาย', 'ทีม']); // hidden sheet left out
    expect(s[0].rows[0], ['เดือน', 'ยอดขาย', 'ปิดดีล']);
    expect(s[0].rows[1], ['ม.ค.', '125000.5', 'TRUE']);
    expect(s[0].rows[2], ['ก.พ.', '98000', 'FALSE']);
    expect(s[0].rows[5][4], 'ไกลออกไป');
    expect(s[1].rows[1], ['Alice', 'ขาย']);
  });

  test('old Excel (.xls), longer file: strings across CONTINUE records, formula results, RK numbers', () {
    final rows = parseXls(_f('long.xls')).single.rows;
    expect(rows.length, 600);
    expect(rows[0], ['ลูกค้ารายที่ 1 บริษัทตัวอย่าง จำกัด', '1.5', '1', 'ลูกค้ารายที่ 1 บริษัทตัวอย่าง จำกัด ok', '-42']);
    expect(rows[1], ['ลูกค้ารายที่ 2 บริษัทตัวอย่าง จำกัด', '3', '2', '6', '0.07']);
    expect(rows[2][3], '#DIV/0!');
    expect(rows[599], ['ลูกค้ารายที่ 600 บริษัทตัวอย่าง จำกัด', '900', '600']);
  });

  test('a broken or foreign file is reported as not readable', () {
    expect(() => parseDoc(Uint8List.fromList([1, 2, 3])), throwsA(isA<FormatException>()));
    expect(() => parseXls(_f('report.doc')), throwsA(isA<FormatException>())); // a Word file is no workbook
    expect(() => parseDoc(_f('sales.xls')), throwsA(isA<FormatException>()));
    expect(() => parseDoc(_f('report.docx')), throwsA(isA<FormatException>()));
  });

  test('a broken file is reported, not crashed on', () {
    expect(() => parseDocx(Uint8List.fromList([1, 2, 3])), throwsA(anything));
  });

  Future<void> open(WidgetTester tester, String name, String kind) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bytes = _f(name);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: AppConfig(),
      child: MaterialApp(theme: AppTheme.light, home: ChatOfficeScreen(key: ValueKey(name), url: 'https://x/$name', name: name, kind: kind, debugBytes: bytes)),
    ));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('viewer: Word document', (tester) async {
    await open(tester, 'report.docx', 'docx');
    expect(find.byKey(const ValueKey('chat-office-doc')), findsOneWidget);
    expect(find.text('ใบสรุปงานติดตั้ง', findRichText: true), findsWidgets);
    expect(find.text('45,000'), findsOneWidget);
  });

  testWidgets('viewer: Excel sheets switch', (tester) async {
    await open(tester, 'sales.xlsx', 'xlsx');
    expect(find.byKey(const ValueKey('chat-office-sheets')), findsOneWidget);
    expect(find.text('125000.5'), findsOneWidget);
    await tester.tap(find.text('ทีม'));
    await tester.pump();
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('125000.5'), findsNothing);
  });

  testWidgets('viewer: old .doc and .xls with the "text only" note', (tester) async {
    await open(tester, 'report.doc', 'doc');
    expect(find.byKey(const ValueKey('chat-office-legacy-note')), findsOneWidget);
    expect(find.text('45,000'), findsOneWidget);
    await open(tester, 'sales.xls', 'xls');
    expect(find.byKey(const ValueKey('chat-office-legacy-note')), findsOneWidget);
    expect(find.text('125000.5'), findsOneWidget);
  });

  testWidgets('viewer: CSV', (tester) async {
    await open(tester, 'leads.csv', 'csv');
    expect(find.byKey(const ValueKey('chat-office-sheet')), findsOneWidget);
    expect(find.text('0899999999'), findsOneWidget);
  });
}
