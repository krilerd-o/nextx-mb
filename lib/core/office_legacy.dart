import 'dart:typed_data';

import 'office_preview.dart';

/// Old binary Office files (Word 97–2003 `.doc`, Excel 97–2003 `.xls`) read in pure Dart, so they
/// preview in the app like .docx / .xlsx: text and tables from Word, cell values from Excel. Layout,
/// pictures and formatting are not shown (the "open in another app" button is still there).
///
/// Both are "compound files" (CFB / OLE2): a little FAT file system inside one file. [CfbFile] reads
/// its streams; [parseDoc] reads the Word text through the piece table; [parseXls] reads BIFF8 records.

// ---- Compound file (CFB / OLE2) ------------------------------------------------

const _endOfChain = 0xFFFFFFFE;
const _freeSect = 0xFFFFFFFF;

class CfbFile {
  CfbFile._(this._b, this._sector, this._fat, this._miniFat, this._mini, this._streams);

  final Uint8List _b;
  final int _sector;
  final List<int> _fat;
  final List<int> _miniFat;
  final Uint8List _mini;

  /// Stream name → (start sector, size), names as stored (e.g. `WordDocument`, `1Table`, `Workbook`).
  final Map<String, (int, int)> _streams;

  static bool looksLike(Uint8List b) =>
      b.length >= 512 && b[0] == 0xD0 && b[1] == 0xCF && b[2] == 0x11 && b[3] == 0xE0 && b[4] == 0xA1 && b[5] == 0xB1 && b[6] == 0x1A && b[7] == 0xE1;

  factory CfbFile.parse(Uint8List b) {
    if (!looksLike(b)) throw const FormatException('not an Office 97–2003 file');
    final h = ByteData.sublistView(b);
    final sector = 1 << h.getUint16(0x1E, Endian.little);
    final miniSector = 1 << h.getUint16(0x20, Endian.little);
    if (sector != 512 && sector != 4096) throw const FormatException('bad sector size');
    final firstDir = h.getUint32(0x30, Endian.little);
    final cutoff = h.getUint32(0x38, Endian.little);
    final firstMiniFat = h.getUint32(0x3C, Endian.little);
    var difatSector = h.getUint32(0x44, Endian.little);
    final perSector = sector ~/ 4;

    int offsetOf(int s) => (s + 1) * sector;
    bool inFile(int s) => s < 0xFFFFFFFA && offsetOf(s) + sector <= b.length;

    // FAT sectors: 109 in the header, the rest in the DIFAT chain
    final fatSectors = <int>[];
    for (var i = 0; i < 109; i++) {
      final s = h.getUint32(0x4C + i * 4, Endian.little);
      if (s == _freeSect || s == _endOfChain) continue;
      fatSectors.add(s);
    }
    var guard = 0;
    while (difatSector != _endOfChain && difatSector != _freeSect && inFile(difatSector) && guard++ < 50000) {
      final o = offsetOf(difatSector);
      for (var i = 0; i < perSector - 1; i++) {
        final s = h.getUint32(o + i * 4, Endian.little);
        if (s != _freeSect && s != _endOfChain) fatSectors.add(s);
      }
      difatSector = h.getUint32(o + (perSector - 1) * 4, Endian.little);
    }
    final fat = <int>[];
    for (final s in fatSectors) {
      if (!inFile(s)) continue;
      final o = offsetOf(s);
      for (var i = 0; i < perSector; i++) {
        fat.add(h.getUint32(o + i * 4, Endian.little));
      }
    }

    Uint8List chain(int start, int? size) {
      final out = BytesBuilder(copy: false);
      var s = start;
      var n = 0;
      while (s != _endOfChain && inFile(s) && n++ <= fat.length) {
        out.add(Uint8List.sublistView(b, offsetOf(s), offsetOf(s) + sector));
        if (s >= fat.length) break;
        s = fat[s];
      }
      final all = out.takeBytes();
      return size == null || size >= all.length ? all : Uint8List.sublistView(all, 0, size);
    }

    // directory: 128-byte entries
    final dir = chain(firstDir, null);
    final dd = ByteData.sublistView(dir);
    final streams = <String, (int, int)>{};
    var rootStart = _endOfChain;
    var rootSize = 0;
    for (var o = 0; o + 128 <= dir.length; o += 128) {
      final type = dir[o + 66];
      if (type == 0) continue;
      final nameLen = dd.getUint16(o + 64, Endian.little);
      final chars = <int>[];
      for (var i = 0; i + 1 < nameLen - 1 && i < 64; i += 2) {
        chars.add(dd.getUint16(o + i, Endian.little));
      }
      final name = String.fromCharCodes(chars);
      final start = dd.getUint32(o + 116, Endian.little);
      final size = dd.getUint32(o + 120, Endian.little);
      if (type == 5) {
        rootStart = start;
        rootSize = size;
      } else if (type == 2) {
        streams.putIfAbsent(name, () => (start, size));
      }
    }
    final mini = rootStart == _endOfChain ? Uint8List(0) : chain(rootStart, rootSize);
    final miniFatBytes = firstMiniFat == _endOfChain ? Uint8List(0) : chain(firstMiniFat, null);
    final md = ByteData.sublistView(miniFatBytes);
    final miniFat = [for (var i = 0; i + 4 <= miniFatBytes.length; i += 4) md.getUint32(i, Endian.little)];
    final file = CfbFile._(b, sector, fat, miniFat, mini, streams);
    file._cutoff = cutoff;
    file._miniSector = miniSector;
    return file;
  }

  int _cutoff = 4096;
  int _miniSector = 64;

  bool has(String name) => _streams.containsKey(name);

  /// The whole stream, or null when there is none.
  Uint8List? stream(String name) {
    final e = _streams[name];
    if (e == null) return null;
    final (start, size) = e;
    if (size < _cutoff) {
      final out = BytesBuilder(copy: false);
      var s = start;
      var n = 0;
      while (s != _endOfChain && s < _miniFat.length + 1 && n++ <= _miniFat.length) {
        final o = s * _miniSector;
        if (o + _miniSector > _mini.length) break;
        out.add(Uint8List.sublistView(_mini, o, o + _miniSector));
        if (s >= _miniFat.length) break;
        s = _miniFat[s];
      }
      final all = out.takeBytes();
      return size >= all.length ? all : Uint8List.sublistView(all, 0, size);
    }
    final out = BytesBuilder(copy: false);
    var s = start;
    var n = 0;
    while (s != _endOfChain && s < 0xFFFFFFFA && n++ <= _fat.length) {
      final o = (s + 1) * _sector;
      if (o + _sector > _b.length) {
        if (o < _b.length) out.add(Uint8List.sublistView(_b, o));
        break;
      }
      out.add(Uint8List.sublistView(_b, o, o + _sector));
      if (s >= _fat.length) break;
      s = _fat[s];
    }
    final all = out.takeBytes();
    return size >= all.length ? all : Uint8List.sublistView(all, 0, size);
  }
}

// ---- Word 97–2003 (.doc) ---------------------------------------------------------

/// Windows-1252 0x80–0x9F (8-bit pieces of a .doc); other bytes are Latin-1.
const _cp1252 = {
  0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021, 0x88: 0x02C6,
  0x89: 0x2030, 0x8A: 0x0160, 0x8B: 0x2039, 0x8C: 0x0152, 0x8E: 0x017D, 0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201C,
  0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02DC, 0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A,
  0x9C: 0x0153, 0x9E: 0x017E, 0x9F: 0x0178,
};

/// The main text of a Word 97–2003 file, as paragraphs and tables (no formatting).
List<DocBlock> parseDoc(Uint8List bytes) {
  final cfb = CfbFile.parse(bytes);
  final wd = cfb.stream('WordDocument');
  if (wd == null || wd.length < 0x1AA) throw const FormatException('not a Word file');
  final h = ByteData.sublistView(wd);
  if (h.getUint16(0, Endian.little) != 0xA5EC) throw const FormatException('not a Word file');
  final flags = h.getUint16(0x0A, Endian.little);
  if (flags & 0x0100 != 0) throw const FormatException('password-protected document');
  final table = cfb.stream(flags & 0x0200 != 0 ? '1Table' : '0Table');
  if (table == null) throw const FormatException('not a Word file');
  final ccpText = h.getInt32(0x4C, Endian.little);
  final fcClx = h.getUint32(0x1A2, Endian.little);
  final lcbClx = h.getUint32(0x1A6, Endian.little);
  if (fcClx + lcbClx > table.length || lcbClx == 0) throw const FormatException('no text');
  final t = ByteData.sublistView(table);

  // Clx: skip Prc (0x01), then the piece table (0x02)
  var p = fcClx;
  final end = fcClx + lcbClx;
  while (p < end && table[p] == 0x01) {
    p += 3 + t.getInt16(p + 1, Endian.little);
  }
  if (p >= end || table[p] != 0x02) throw const FormatException('no text');
  final lcb = t.getUint32(p + 1, Endian.little);
  p += 5;
  final n = (lcb - 4) ~/ 12;
  final units = <int>[];
  final fcs = <int>[]; // where each character is in WordDocument (for its paragraph properties)
  for (var i = 0; i < n && units.length < ccpText; i++) {
    final cpStart = t.getUint32(p + i * 4, Endian.little);
    final cpEnd = t.getUint32(p + (i + 1) * 4, Endian.little);
    final pcd = p + (n + 1) * 4 + i * 8;
    final fcRaw = t.getUint32(pcd + 2, Endian.little);
    final count = (cpEnd - cpStart).clamp(0, ccpText - units.length);
    if (fcRaw & 0x40000000 != 0) {
      final fc = (fcRaw & 0x3FFFFFFF) ~/ 2;
      for (var k = 0; k < count && fc + k < wd.length; k++) {
        final c = wd[fc + k];
        units.add(_cp1252[c] ?? c);
        fcs.add(fc + k);
      }
    } else {
      for (var k = 0; k < count && fcRaw + k * 2 + 1 < wd.length; k++) {
        units.add(h.getUint16(fcRaw + k * 2, Endian.little));
        fcs.add(fcRaw + k * 2);
      }
    }
  }
  _PapRuns? paps;
  try {
    paps = _PapRuns.read(wd, h, table, t);
  } catch (_) {
    paps = null; // fall back to guessing tables from the cell marks
  }
  return _docBlocks(units, fcs, paps);
}

/// In-table / row-end flags of paragraphs, by file position (from the PAPX FKPs).
class _PapRuns {
  _PapRuns(this.starts, this.ends, this.inTable, this.rowEnd);
  final List<int> starts;
  final List<int> ends;
  final List<bool> inTable;
  final List<bool> rowEnd;

  static _PapRuns read(Uint8List wd, ByteData h, Uint8List table, ByteData t) {
    final fc = h.getUint32(0x102, Endian.little);
    final lcb = h.getUint32(0x106, Endian.little);
    if (lcb < 8 || fc + lcb > table.length) throw const FormatException('no PAPX');
    final n = (lcb - 4) ~/ 8;
    final runs = <(int, int, bool, bool)>[];
    for (var i = 0; i < n; i++) {
      final pn = t.getUint32(fc + (n + 1) * 4 + i * 4, Endian.little) & 0x3FFFFF;
      final o = pn * 512;
      if (o + 512 > wd.length) continue;
      final crun = wd[o + 511];
      for (var k = 0; k < crun; k++) {
        final a = h.getUint32(o + k * 4, Endian.little);
        final b = h.getUint32(o + (k + 1) * 4, Endian.little);
        final bOff = wd[o + (crun + 1) * 4 + k * 13];
        var inTable = false;
        var ttp = false;
        if (bOff != 0) {
          var q = o + bOff * 2;
          var cb = wd[q++];
          int size;
          if (cb == 0) {
            cb = wd[q++];
            size = cb * 2;
          } else {
            size = cb * 2 - 1;
          }
          final stop = (q + size).clamp(0, o + 511);
          q += 2; // istd
          while (q + 2 <= stop) {
            final sprm = h.getUint16(q, Endian.little);
            q += 2;
            final spra = sprm >> 13;
            int len;
            switch (spra) {
              case 0 || 1:
                len = 1;
              case 2 || 4 || 5:
                len = 2;
              case 3:
                len = 4;
              case 7:
                len = 3;
              default:
                if (q >= stop) {
                  len = 0;
                } else if (sprm == 0xC615) {
                  len = wd[q] == 255 ? 0 : wd[q] + 1; // sprmPChgTabs: rare, best effort
                } else {
                  len = wd[q] + 1;
                }
            }
            if (q + len > stop) break;
            if (sprm == 0x2416) inTable = wd[q] != 0;
            if (sprm == 0x2417) ttp = wd[q] != 0;
            if (sprm == 0x6649) inTable = true; // sprmPItap > 0 (nested tables)
            q += len;
          }
        }
        runs.add((a, b, inTable, ttp));
      }
    }
    runs.sort((x, y) => x.$1.compareTo(y.$1));
    return _PapRuns([for (final r in runs) r.$1], [for (final r in runs) r.$2], [for (final r in runs) r.$3], [for (final r in runs) r.$4]);
  }

  int _at(int fc) {
    var lo = 0;
    var hi = starts.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (fc < starts[mid]) {
        hi = mid - 1;
      } else if (fc >= ends[mid]) {
        lo = mid + 1;
      } else {
        return mid;
      }
    }
    return -1;
  }

  bool tableAt(int fc) {
    final i = _at(fc);
    return i >= 0 && inTable[i];
  }

  bool rowEndAt(int fc) {
    final i = _at(fc);
    return i >= 0 && rowEnd[i];
  }
}

/// Word's special characters → paragraphs / table rows. `\r` ends a paragraph (inside a cell when
/// its paragraph is "in table"), 0x07 ends a cell, or the row when its paragraph is the row-end
/// mark (without paragraph properties: a second 0x07 right after a cell end). Field codes
/// (0x13 code 0x14 result 0x15) are dropped, their shown result kept.
List<DocBlock> _docBlocks(List<int> u, List<int> fcs, _PapRuns? paps) {
  final out = <DocBlock>[];
  final para = StringBuffer();
  final cell = StringBuffer();
  List<List<String>>? rows;
  var row = <String>[];
  var afterCellEnd = false;
  final inCode = <bool>[];

  void addPara(String txt) {
    final t = txt.trimRight();
    if (t.trim().isEmpty) {
      if (out.isEmpty || (out.last.table == null && out.last.text.isEmpty)) return;
      out.add(const DocBlock.paragraph([DocRun('')]));
      return;
    }
    out.add(DocBlock.paragraph([DocRun(t)]));
  }

  void endTable() {
    if (row.isNotEmpty) (rows ??= []).add(row);
    if (rows != null && rows!.isNotEmpty) out.add(DocBlock.table(rows));
    rows = null;
    row = <String>[];
    cell.clear();
  }

  for (var i = 0; i < u.length; i++) {
    final r = u[i];
    if (r == 0x13) {
      inCode.add(true);
      continue;
    }
    if (r == 0x14) {
      if (inCode.isNotEmpty) inCode[inCode.length - 1] = false;
      continue;
    }
    if (r == 0x15) {
      if (inCode.isNotEmpty) inCode.removeLast();
      continue;
    }
    if (inCode.contains(true)) continue;
    if (r == 0x07) {
      final rowEnd = paps != null ? paps.rowEndAt(fcs[i]) : (afterCellEnd && cell.isEmpty && para.isEmpty);
      if (rowEnd) {
        (rows ??= []).add(row);
        row = <String>[];
        cell.clear();
        para.clear();
        afterCellEnd = false;
        continue;
      }
      if (cell.isNotEmpty && para.isNotEmpty) cell.write('\n');
      cell.write(para.toString());
      para.clear();
      rows ??= [];
      row.add(cell.toString().trim());
      cell.clear();
      afterCellEnd = true;
      continue;
    }
    if (r == 0x0D) {
      if (paps != null && paps.tableAt(fcs[i])) {
        if (cell.isNotEmpty) cell.write('\n');
        cell.write(para.toString());
        para.clear();
        afterCellEnd = false;
        continue;
      }
      if (rows != null) endTable();
      addPara(para.toString());
      para.clear();
      afterCellEnd = false;
      continue;
    }
    afterCellEnd = false;
    switch (r) {
      case 0x0B:
        para.write('\n');
      case 0x09:
        para.write('\t');
      case 0xA0:
        para.write(' ');
      case 0x1E:
        para.write('-');
      default:
        if (r >= 0x20) para.writeCharCode(r); // page / column breaks, pictures, marks dropped
    }
  }
  if (rows != null) endTable();
  if (para.isNotEmpty) addPara(para.toString());
  while (out.isNotEmpty && out.last.table == null && out.last.text.isEmpty) {
    out.removeLast();
  }
  return out;
}

// ---- Excel 97–2003 (.xls, BIFF8) -------------------------------------------------

class _Rec {
  _Rec(this.type, this.data, this.pos);
  final int type;
  final Uint8List data;

  /// Where the record starts in the stream (BOUNDSHEET points here).
  final int pos;
}

List<_Rec> _records(Uint8List s) {
  final d = ByteData.sublistView(s);
  final out = <_Rec>[];
  var p = 0;
  while (p + 4 <= s.length) {
    final type = d.getUint16(p, Endian.little);
    final len = d.getUint16(p + 2, Endian.little);
    if (p + 4 + len > s.length) break;
    out.add(_Rec(type, Uint8List.sublistView(s, p + 4, p + 4 + len), p));
    p += 4 + len;
  }
  return out;
}

/// Reads BIFF8 strings across CONTINUE records (each continuation starts with a new flags byte when
/// it splits the characters).
class _StrReader {
  _StrReader(this.parts);
  final List<Uint8List> parts;
  int part = 0;
  int pos = 0;

  int get _left => parts[part].length - pos;

  void _next() {
    part++;
    pos = 0;
    if (part >= parts.length) throw const FormatException('string past the end');
  }

  int u8() {
    while (_left <= 0) {
      _next();
    }
    return parts[part][pos++];
  }

  int u16() => u8() | (u8() << 8);
  int u32() => u16() | (u16() << 16);

  void skip(int n) {
    while (n > 0) {
      while (_left <= 0) {
        _next();
      }
      final k = n < _left ? n : _left;
      pos += k;
      n -= k;
    }
  }

  /// XLUnicodeRichExtendedString (SST) or XLUnicodeString ([rich] false still reads the flags).
  String str({bool lenIs16 = true}) {
    final cch = lenIs16 ? u16() : u8();
    var flags = u8();
    var high = flags & 0x01 != 0;
    final rich = flags & 0x08 != 0;
    final ext = flags & 0x04 != 0;
    final runs = rich ? u16() : 0;
    final extLen = ext ? u32() : 0;
    final out = StringBuffer();
    var left = cch;
    while (left > 0) {
      if (_left <= 0) {
        _next();
        flags = parts[part][pos++];
        high = flags & 0x01 != 0;
      }
      final avail = high ? _left ~/ 2 : _left;
      final take = left < avail ? left : avail;
      final b = parts[part];
      for (var i = 0; i < take; i++) {
        if (high) {
          out.writeCharCode(b[pos] | (b[pos + 1] << 8));
          pos += 2;
        } else {
          final c = b[pos++];
          out.writeCharCode(c);
        }
      }
      left -= take;
      if (take == 0 && left > 0) {
        // odd byte left in a 16-bit run: should not happen, move on
        _next();
        flags = parts[part][pos++];
        high = flags & 0x01 != 0;
      }
    }
    if (runs > 0) skip(runs * 4);
    if (extLen > 0) skip(extLen);
    return out.toString();
  }
}

double _rk(int rk) {
  double v;
  if (rk & 0x02 != 0) {
    v = (rk >> 2).toSigned(30).toDouble();
  } else {
    final bd = ByteData(8)..setUint32(4, rk & 0xFFFFFFFC, Endian.little);
    v = bd.getFloat64(0, Endian.little);
  }
  return rk & 0x01 != 0 ? v / 100 : v;
}

String _xlNumber(double d) {
  if (d.isNaN || d.isInfinite) return '';
  if (d == d.roundToDouble() && d.abs() < 1e15) return d.toInt().toString();
  final s = d.toStringAsFixed(10).replaceFirst(RegExp(r'0+$'), '');
  return s.endsWith('.') ? s.substring(0, s.length - 1) : s;
}

const _xlErrors = {0x00: '#NULL!', 0x07: '#DIV/0!', 0x0F: '#VALUE!', 0x17: '#REF!', 0x1D: '#NAME?', 0x24: '#NUM!', 0x2A: '#N/A'};

/// Visible sheets of an Excel 97–2003 workbook: cell values as text (numbers as stored, no number
/// formats), up to [officeMaxRows] × [officeMaxCols].
List<SheetData> parseXls(Uint8List bytes) {
  final cfb = CfbFile.parse(bytes);
  final wb = cfb.stream('Workbook') ?? cfb.stream('Book');
  if (wb == null) throw const FormatException('not an Excel file');
  final recs = _records(wb);
  if (recs.isEmpty || recs.first.type != 0x0809) throw const FormatException('not an Excel file');
  final firstBof = ByteData.sublistView(recs.first.data);
  if (recs.first.data.length >= 2 && firstBof.getUint16(0, Endian.little) != 0x0600) {
    throw const FormatException('Excel 5/95 files are not supported');
  }
  if (recs.any((r) => r.type == 0x002F)) throw const FormatException('password-protected workbook');

  // workbook globals: sheets + shared strings
  final sheets = <(String, int)>[];
  final sst = <String>[];
  for (var i = 0; i < recs.length; i++) {
    final r = recs[i];
    if (r.type == 0x000A) break; // end of globals
    if (r.type == 0x0085 && r.data.length >= 8) {
      final d = ByteData.sublistView(r.data);
      final pos = d.getUint32(0, Endian.little);
      final hidden = r.data[4] & 0x03;
      final kind = r.data[5];
      final name = _StrReader([Uint8List.sublistView(r.data, 6)]).str(lenIs16: false);
      if (hidden == 0 && kind == 0) sheets.add((name, pos));
    } else if (r.type == 0x00FC) {
      final parts = [r.data];
      for (var j = i + 1; j < recs.length && recs[j].type == 0x003C; j++) {
        parts.add(recs[j].data);
      }
      final rd = _StrReader(parts);
      rd.u32();
      final unique = rd.u32();
      try {
        for (var k = 0; k < unique; k++) {
          sst.add(rd.str());
        }
      } on FormatException {
        // a broken table: keep what was read
      }
    }
  }

  final byPos = {for (var i = 0; i < recs.length; i++) recs[i].pos: i};
  final out = <SheetData>[];
  for (final (name, pos) in sheets) {
    final start = byPos[pos];
    if (start == null) continue;
    final cells = <int, Map<int, String>>{};
    var truncated = false;
    void put(int row, int col, String v) {
      if (row >= officeMaxRows || col >= officeMaxCols) {
        truncated = true;
        return;
      }
      if (v.isEmpty) return;
      (cells[row] ??= {})[col] = v;
    }

    (int, int)? pendingString;
    for (var i = start + 1; i < recs.length; i++) {
      final r = recs[i];
      if (r.type == 0x000A) break;
      final d = ByteData.sublistView(r.data);
      int u16(int o) => d.getUint16(o, Endian.little);
      switch (r.type) {
        case 0x00FD when r.data.length >= 10: // LABELSST
          final isst = d.getUint32(6, Endian.little);
          put(u16(0), u16(2), isst < sst.length ? sst[isst] : '');
        case 0x0204 when r.data.length >= 8: // LABEL
          final parts = [Uint8List.sublistView(r.data, 6)];
          put(u16(0), u16(2), _StrReader(parts).str());
        case 0x0203 when r.data.length >= 14: // NUMBER
          put(u16(0), u16(2), _xlNumber(d.getFloat64(6, Endian.little)));
        case 0x027E when r.data.length >= 10: // RK
          put(u16(0), u16(2), _xlNumber(_rk(d.getUint32(6, Endian.little))));
        case 0x00BD when r.data.length >= 6: // MULRK
          final row = u16(0);
          final first = u16(2);
          final count = (r.data.length - 6) ~/ 6;
          for (var k = 0; k < count; k++) {
            put(row, first + k, _xlNumber(_rk(d.getUint32(4 + k * 6 + 2, Endian.little))));
          }
        case 0x0205 when r.data.length >= 8: // BOOLERR
          final v = r.data[6];
          put(u16(0), u16(2), r.data[7] == 0 ? (v != 0 ? 'TRUE' : 'FALSE') : (_xlErrors[v] ?? '#ERR'));
        case 0x0006 when r.data.length >= 14: // FORMULA: its last result
          final row = u16(0);
          final col = u16(2);
          if (r.data[12] == 0xFF && r.data[13] == 0xFF) {
            switch (r.data[6]) {
              case 0:
                pendingString = (row, col);
              case 1:
                put(row, col, r.data[8] != 0 ? 'TRUE' : 'FALSE');
              case 2:
                put(row, col, _xlErrors[r.data[8]] ?? '#ERR');
            }
          } else {
            put(row, col, _xlNumber(d.getFloat64(6, Endian.little)));
          }
        case 0x0207: // STRING (result of the formula before it)
          final at = pendingString;
          pendingString = null;
          if (at != null) {
            final parts = [r.data];
            for (var j = i + 1; j < recs.length && recs[j].type == 0x003C; j++) {
              parts.add(recs[j].data);
            }
            try {
              put(at.$1, at.$2, _StrReader(parts).str());
            } on FormatException {
              // ignore a broken string
            }
          }
      }
    }
    final rowCount = cells.isEmpty ? 0 : cells.keys.reduce((a, b) => a > b ? a : b) + 1;
    final rows = <List<String>>[];
    for (var rI = 0; rI < rowCount; rI++) {
      final m = cells[rI];
      if (m == null || m.isEmpty) {
        rows.add(<String>[]);
        continue;
      }
      final width = m.keys.reduce((a, b) => a > b ? a : b) + 1;
      rows.add([for (var c = 0; c < width; c++) m[c] ?? '']);
    }
    out.add(SheetData(name, rows, truncated: truncated));
  }
  return out;
}
