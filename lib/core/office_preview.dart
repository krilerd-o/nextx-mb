import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'office_legacy.dart';

/// Read-only previews of office files inside the app (same idea as the web viewer):
/// Word (.docx) → paragraphs + tables, Excel (.xlsx) → sheets of cells, CSV / TSV → one sheet.
/// Pure Dart, so it runs in a background isolate (`compute`) and is unit tested.
///
/// Old binary Word / Excel files (.doc / .xls, Office 97–2003) are read in office_legacy.dart (text
/// and cell values only). PowerPoint opens outside the app.

/// `docx`, `xlsx`, `csv`, `doc`, `xls` or null (not previewable in the app).
String? officePreviewKind(String name, [String? mime]) {
  final n = name.toLowerCase();
  final m = (mime ?? '').toLowerCase();
  if (n.endsWith('.docx') || m.contains('wordprocessingml')) return 'docx';
  if (n.endsWith('.xlsx') || n.endsWith('.xlsm') || m.contains('spreadsheetml')) return 'xlsx';
  if (n.endsWith('.csv') || n.endsWith('.tsv') || m == 'text/csv' || m == 'text/tab-separated-values') return 'csv';
  if (n.endsWith('.doc') || n.endsWith('.dot') || m == 'application/msword') return 'doc';
  if (n.endsWith('.xls') || n.endsWith('.xlt') || m == 'application/vnd.ms-excel') return 'xls';
  return null;
}

/// Previews stop here, so a huge sheet cannot freeze the phone.
const officeMaxRows = 1000;
const officeMaxCols = 60;

// ---- Word ------------------------------------------------------------------

class DocRun {
  const DocRun(this.text, {this.bold = false, this.italic = false, this.underline = false});
  final String text;
  final bool bold;
  final bool italic;
  final bool underline;
}

/// A paragraph ([runs], [heading] 1–3 or 0, [bullet] for list items) or a table ([table]).
class DocBlock {
  const DocBlock.paragraph(this.runs, {this.heading = 0, this.bullet = false}) : table = null;
  const DocBlock.table(this.table)
      : runs = const [],
        heading = 0,
        bullet = false;

  final List<DocRun> runs;
  final int heading;
  final bool bullet;
  final List<List<String>>? table;

  String get text => runs.map((r) => r.text).join();
}

List<DocBlock> parseDocx(Uint8List bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  final doc = _zipText(zip, 'word/document.xml');
  if (doc == null) throw const FormatException('not a Word file');
  final body = XmlDocument.parse(doc).findAllElements('w:body').firstOrNull;
  if (body == null) return const [];
  final out = <DocBlock>[];
  for (final el in body.childElements) {
    if (el.name.qualified == 'w:p') {
      out.add(_paragraph(el));
    } else if (el.name.qualified == 'w:tbl') {
      out.add(DocBlock.table(_table(el)));
    }
  }
  // drop runs of empty paragraphs (Word uses them as spacing)
  final trimmed = <DocBlock>[];
  for (final b in out) {
    final empty = b.table == null && b.text.trim().isEmpty;
    if (empty && (trimmed.isEmpty || (trimmed.last.table == null && trimmed.last.text.trim().isEmpty))) continue;
    trimmed.add(b);
  }
  while (trimmed.isNotEmpty && trimmed.last.table == null && trimmed.last.text.trim().isEmpty) {
    trimmed.removeLast();
  }
  return trimmed;
}

DocBlock _paragraph(XmlElement p) {
  final style = p.findElements('w:pPr').firstOrNull;
  final styleId = style?.findElements('w:pStyle').firstOrNull?.getAttribute('w:val')?.toLowerCase() ?? '';
  var heading = 0;
  if (styleId == 'title' || styleId == 'heading1' || styleId == '1') {
    heading = 1;
  } else if (styleId == 'heading2' || styleId == 'subtitle' || styleId == '2') {
    heading = 2;
  } else if (styleId.startsWith('heading')) {
    heading = 3;
  }
  final bullet = style?.findElements('w:numPr').isNotEmpty == true || styleId.contains('list');
  final runs = <DocRun>[];
  for (final r in p.findAllElements('w:r')) {
    final pr = r.findElements('w:rPr').firstOrNull;
    bool on(String tag) {
      final e = pr?.findElements(tag).firstOrNull;
      if (e == null) return false;
      final v = e.getAttribute('w:val');
      return v == null || (v != '0' && v != 'false' && v != 'none');
    }

    final buf = StringBuffer();
    for (final c in r.childElements) {
      switch (c.name.qualified) {
        case 'w:t':
          buf.write(c.innerText);
        case 'w:tab':
          buf.write('\t');
        case 'w:br':
        case 'w:cr':
          buf.write('\n');
      }
    }
    if (buf.isEmpty) continue;
    runs.add(DocRun(buf.toString(), bold: on('w:b'), italic: on('w:i'), underline: on('w:u')));
  }
  return DocBlock.paragraph(runs, heading: heading, bullet: bullet);
}

List<List<String>> _table(XmlElement tbl) {
  final rows = <List<String>>[];
  for (final tr in tbl.findElements('w:tr')) {
    rows.add([
      for (final tc in tr.findElements('w:tc'))
        tc.findElements('w:p').map((p) => _paragraph(p).text).where((s) => s.isNotEmpty).join('\n'),
    ]);
  }
  return rows;
}

// ---- Excel / CSV -------------------------------------------------------------

class SheetData {
  const SheetData(this.name, this.rows, {this.truncated = false});
  final String name;

  /// Rows of cell text (ragged rows are padded by the viewer).
  final List<List<String>> rows;

  /// More rows / columns than [officeMaxRows] / [officeMaxCols] — only the first ones are shown.
  final bool truncated;

  int get columns => rows.fold(0, (m, r) => r.length > m ? r.length : m);
}

List<SheetData> parseXlsx(Uint8List bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  final wb = _zipText(zip, 'xl/workbook.xml');
  if (wb == null) throw const FormatException('not an Excel file');
  final rels = <String, String>{};
  final relsXml = _zipText(zip, 'xl/_rels/workbook.xml.rels');
  if (relsXml != null) {
    for (final r in XmlDocument.parse(relsXml).findAllElements('Relationship')) {
      final id = r.getAttribute('Id');
      var target = r.getAttribute('Target') ?? '';
      if (id == null || target.isEmpty) continue;
      target = target.startsWith('/') ? target.substring(1) : 'xl/$target';
      rels[id] = target;
    }
  }
  final shared = <String>[];
  final sst = _zipText(zip, 'xl/sharedStrings.xml');
  if (sst != null) {
    for (final si in XmlDocument.parse(sst).findAllElements('si')) {
      shared.add(si.findAllElements('t').map((t) => t.innerText).join());
    }
  }
  final out = <SheetData>[];
  var index = 0;
  for (final s in XmlDocument.parse(wb).findAllElements('sheet')) {
    index++;
    if ((s.getAttribute('state') ?? '') == 'hidden') continue;
    final name = s.getAttribute('name') ?? 'Sheet$index';
    final rid = s.getAttribute('r:id') ?? '';
    final path = rels[rid] ?? 'xl/worksheets/sheet$index.xml';
    final xml = _zipText(zip, path);
    if (xml == null) continue;
    out.add(_sheet(name, XmlDocument.parse(xml), shared));
  }
  return out;
}

SheetData _sheet(String name, XmlDocument doc, List<String> shared) {
  final rows = <List<String>>[];
  var truncated = false;
  for (final row in doc.findAllElements('row')) {
    final rIndex = int.tryParse(row.getAttribute('r') ?? '') ?? rows.length + 1;
    if (rIndex > officeMaxRows) {
      truncated = true;
      break;
    }
    while (rows.length < rIndex - 1) {
      rows.add(<String>[]);
    }
    final cells = <String>[];
    for (final c in row.findElements('c')) {
      final ref = c.getAttribute('r');
      final col = ref == null ? cells.length : _colIndex(ref);
      if (col >= officeMaxCols) {
        truncated = true;
        continue;
      }
      while (cells.length < col) {
        cells.add('');
      }
      final t = c.getAttribute('t') ?? '';
      final v = c.findElements('v').firstOrNull?.innerText ?? '';
      String text;
      switch (t) {
        case 's':
          final i = int.tryParse(v);
          text = i != null && i < shared.length ? shared[i] : '';
        case 'inlineStr':
          text = c.findAllElements('t').map((e) => e.innerText).join();
        case 'b':
          text = v == '1' ? 'TRUE' : 'FALSE';
        default:
          text = _number(v);
      }
      if (cells.length == col) {
        cells.add(text);
      } else {
        cells[col] = text;
      }
    }
    rows.add(cells);
  }
  while (rows.isNotEmpty && rows.last.every((x) => x.isEmpty)) {
    rows.removeLast();
  }
  return SheetData(name, rows, truncated: truncated);
}

/// "12.5000000001" → "12.5" (floating point noise from Excel).
String _number(String v) {
  final d = double.tryParse(v);
  if (d == null || v.contains('E') || v.contains('e')) return v;
  if (d == d.roundToDouble() && d.abs() < 1e15) return d.toInt().toString();
  final s = d.toStringAsFixed(10).replaceFirst(RegExp(r'0+$'), '');
  return s.endsWith('.') ? s.substring(0, s.length - 1) : s;
}

/// "AB12" → 27 (zero-based column).
int _colIndex(String ref) {
  var n = 0;
  for (final u in ref.toUpperCase().codeUnits) {
    if (u < 65 || u > 90) break;
    n = n * 26 + (u - 64);
  }
  return n - 1;
}

/// Column name for the header row: 0 → A, 26 → AA.
String officeColumnName(int i) {
  var n = i + 1;
  var out = '';
  while (n > 0) {
    out = String.fromCharCode(65 + (n - 1) % 26) + out;
    n = (n - 1) ~/ 26;
  }
  return out;
}

/// CSV / TSV (UTF-8, with or without BOM; quoted cells with commas / new lines / "" inside).
SheetData parseCsv(Uint8List bytes, {String name = 'CSV'}) {
  var text = utf8.decode(bytes, allowMalformed: true);
  if (text.startsWith('﻿')) text = text.substring(1);
  final firstLine = text.split('\n').first;
  final sep = _countOf(firstLine, '\t') > _countOf(firstLine, ',')
      ? '\t'
      : (_countOf(firstLine, ';') > _countOf(firstLine, ',') ? ';' : ',');
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  var truncated = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(ch);
      }
      continue;
    }
    if (ch == '"' && cell.isEmpty) {
      quoted = true;
    } else if (ch == sep) {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row.length > officeMaxCols ? row.sublist(0, officeMaxCols) : row);
      if (row.length > officeMaxCols) truncated = true;
      row = <String>[];
      if (rows.length >= officeMaxRows) {
        truncated = i + 1 < text.length;
        break;
      }
    } else {
      cell.write(ch);
    }
  }
  if (rows.length < officeMaxRows && (cell.isNotEmpty || row.isNotEmpty)) {
    row.add(cell.toString());
    rows.add(row);
  }
  return SheetData(name, rows, truncated: truncated);
}

int _countOf(String s, String c) => c.allMatches(s).length;

String? _zipText(Archive zip, String path) {
  final f = zip.findFile(path);
  if (f == null) return null;
  return utf8.decode(f.readBytes() ?? Uint8List(0), allowMalformed: true);
}

/// Result of reading a file for the viewer (built in a background isolate).
class OfficePreview {
  const OfficePreview({this.blocks = const [], this.sheets = const []});
  final List<DocBlock> blocks;
  final List<SheetData> sheets;
}

/// Entry point for `compute`: (kind, name, bytes) → preview.
OfficePreview readOfficePreview((String, String, Uint8List) a) {
  final (kind, name, bytes) = a;
  switch (kind) {
    case 'docx':
      return OfficePreview(blocks: parseDocx(bytes));
    case 'xlsx':
      return OfficePreview(sheets: parseXlsx(bytes));
    case 'doc':
      return OfficePreview(blocks: parseDoc(bytes));
    case 'xls':
      return OfficePreview(sheets: parseXls(bytes));
    default:
      return OfficePreview(sheets: [parseCsv(bytes, name: name)]);
  }
}
