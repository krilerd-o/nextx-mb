import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_config.dart';
import '../../../core/i18n.dart';
import '../../../core/nx_page_route.dart';
import '../../../core/office_preview.dart';
import '../../../services/api_client.dart';
import '../../../services/file_open.dart';
import '../../../widgets/nx_app_header.dart';
import '../../../widgets/nx_icons.dart';

/// PDF in a chat message (by mime type or `.pdf` name).
bool chatFileIsPdf(String name, String? mime) => (mime ?? '').toLowerCase().contains('pdf') || name.toLowerCase().endsWith('.pdf');

/// Opens a chat file: PDFs, Word (.docx / .doc), Excel (.xlsx / .xls) and CSV in the app; anything else in the
/// phone's browser / viewer as before.
Future<void> openChatFile(BuildContext context, {required String url, required String name, String? mime}) async {
  if (chatFileIsPdf(name, mime)) {
    await nxPush<void>(context, ChatPdfScreen(url: url, name: name));
    return;
  }
  final office = officePreviewKind(name, mime);
  if (office != null) {
    await nxPush<void>(context, ChatOfficeScreen(url: url, name: name, kind: office));
    return;
  }
  final uri = Uri.tryParse(url);
  if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// In-app PDF preview of a chat file.
class ChatPdfScreen extends StatefulWidget {
  const ChatPdfScreen({super.key, required this.url, required this.name});
  final String url;
  final String name;

  @override
  State<ChatPdfScreen> createState() => _ChatPdfScreenState();
}

class _ChatPdfScreenState extends State<ChatPdfScreen> {
  late final Future<List<int>> _bytes = context.read<AppConfig>().apiClient.downloadChatFile(widget.url);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: NxAppHeader(
        title: widget.name,
        actions: [
          IconButton(
            tooltip: tr('แชร์'),
            icon: const Icon(NxI.shareNetwork),
            onPressed: () async {
              try {
                await shareFileBytes(await _bytes, widget.name);
              } catch (_) {}
            },
          ),
        ],
      ),
      body: FutureBuilder<List<int>>(
        future: _bytes,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(tr(formatApiError(snap.error!))),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication),
                  child: Text(tr('เปิดในเบราว์เซอร์')),
                ),
              ]),
            );
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final bytes = Uint8List.fromList(snap.data!);
          return PdfPreview(
            key: const ValueKey('chat-pdf-preview'),
            build: (_) async => bytes,
            pdfFileName: widget.name,
            canChangeOrientation: false,
            canChangePageFormat: false,
            canDebug: false,
            allowSharing: true,
            allowPrinting: true,
          );
        },
      ),
    );
  }
}

/// In-app preview of a Word / Excel / CSV chat file (read-only, like the web viewer). The file is read
/// in a background isolate; when it cannot be read, it opens outside the app instead.
class ChatOfficeScreen extends StatefulWidget {
  const ChatOfficeScreen({super.key, required this.url, required this.name, required this.kind, this.debugBytes});
  final String url;
  final String name;

  /// `docx`, `xlsx`, `csv`, `doc` or `xls` ([officePreviewKind]).
  final String kind;

  /// Tests: the file's bytes instead of downloading it.
  final Uint8List? debugBytes;

  @override
  State<ChatOfficeScreen> createState() => _ChatOfficeScreenState();
}

class _ChatOfficeScreenState extends State<ChatOfficeScreen> {
  late final Future<Uint8List> _bytes = widget.debugBytes != null
      ? Future.value(widget.debugBytes!)
      : context.read<AppConfig>().apiClient.downloadChatFile(widget.url).then(Uint8List.fromList);
  late final Future<OfficePreview> _preview =
      _bytes.then((b) => widget.debugBytes != null ? readOfficePreview((widget.kind, widget.name, b)) : compute(readOfficePreview, (widget.kind, widget.name, b)));
  int _sheet = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: NxAppHeader(
        title: widget.name,
        actions: [
          IconButton(
            tooltip: tr('แชร์'),
            icon: const Icon(NxI.shareNetwork),
            onPressed: () async {
              try {
                await shareFileBytes(await _bytes, widget.name);
              } catch (_) {}
            },
          ),
          IconButton(
            key: const ValueKey('chat-office-open-out'),
            tooltip: tr('เปิดด้วยแอปอื่น'),
            icon: const Icon(Icons.open_in_new_rounded),
            onPressed: () => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication),
          ),
        ],
      ),
      body: FutureBuilder<OfficePreview>(
        future: _preview,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(
                    snap.error is FormatException ? tr('เปิดดูไฟล์นี้ในแอปไม่ได้') : tr(formatApiError(snap.error!)),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: () => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication),
                    child: Text(tr('เปิดด้วยแอปอื่น')),
                  ),
                ]),
              ),
            );
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final p = snap.data!;
          if (widget.kind == 'docx') return _ChatDocView(blocks: p.blocks);
          if (widget.kind == 'doc') {
            return Column(children: [
              _LegacyNote(text: tr('ไฟล์ Word รุ่นเก่า (.doc): แสดงเฉพาะข้อความและตาราง — กดเปิดด้วยแอปอื่นเพื่อดูรูปแบบเต็ม')),
              Expanded(child: _ChatDocView(blocks: p.blocks)),
            ]);
          }
          if (p.sheets.isEmpty || p.sheets.every((s) => s.rows.isEmpty)) {
            return Center(child: Text(tr('ไฟล์นี้ไม่มีข้อมูล')));
          }
          final i = _sheet.clamp(0, p.sheets.length - 1);
          return Column(children: [
            if (p.sheets.length > 1)
              SizedBox(
                height: 48,
                child: ListView(
                  key: const ValueKey('chat-office-sheets'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  children: [
                    for (var k = 0; k < p.sheets.length; k++)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(p.sheets[k].name),
                          selected: k == i,
                          onSelected: (_) => setState(() => _sheet = k),
                        ),
                      ),
                  ],
                ),
              ),
            if (widget.kind == 'xls') _LegacyNote(text: tr('ไฟล์ Excel รุ่นเก่า (.xls): แสดงค่าในเซลล์ ไม่มีรูปแบบตัวเลข/สี')),
            if (p.sheets[i].truncated)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text(
                  '${tr('แสดงเฉพาะ')} $officeMaxRows ${tr('แถวแรก')} · $officeMaxCols ${tr('คอลัมน์แรก')}',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
            Expanded(child: _ChatSheetView(key: ValueKey('sheet-$i'), sheet: p.sheets[i])),
          ]);
        },
      ),
    );
  }
}

/// One quiet line above an old-format preview: what is (not) shown.
class _LegacyNote extends StatelessWidget {
  const _LegacyNote({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('chat-office-legacy-note'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        Icon(Icons.info_outline_rounded, size: 16, color: cs.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))),
      ]),
    );
  }
}

class _ChatDocView extends StatelessWidget {
  const _ChatDocView({required this.blocks});
  final List<DocBlock> blocks;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (blocks.isEmpty) return Center(child: Text(tr('ไฟล์นี้ไม่มีข้อมูล')));
    return ListView.builder(
      key: const ValueKey('chat-office-doc'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      itemCount: blocks.length,
      itemBuilder: (context, i) {
        final b = blocks[i];
        if (b.table != null) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Table(
                defaultColumnWidth: const IntrinsicColumnWidth(),
                border: TableBorder.all(color: cs.outlineVariant),
                children: [
                  for (final row in b.table!)
                    TableRow(children: [
                      for (var c = 0; c < b.table!.fold<int>(0, (m, r) => r.length > m ? r.length : m); c++)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 260),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            child: SelectableText(c < row.length ? row[c] : '', style: const TextStyle(fontSize: 13.5)),
                          ),
                        ),
                    ]),
                ],
              ),
            ),
          );
        }
        final size = switch (b.heading) { 1 => 21.0, 2 => 18.0, 3 => 16.0, _ => 15.0 };
        final base = TextStyle(fontSize: size, height: 1.5, color: cs.onSurface, fontWeight: b.heading > 0 ? FontWeight.w700 : FontWeight.w400);
        final text = SelectableText.rich(TextSpan(style: base, children: [
          for (final r in b.runs)
            TextSpan(
              text: r.text,
              style: TextStyle(
                fontWeight: r.bold ? FontWeight.w700 : null,
                fontStyle: r.italic ? FontStyle.italic : null,
                decoration: r.underline ? TextDecoration.underline : null,
              ),
            ),
        ]));
        return Padding(
          padding: EdgeInsets.only(top: b.heading > 0 ? 10 : 2, bottom: 6),
          child: b.bullet
              ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('•  ', style: base),
                  Expanded(child: text),
                ])
              : text,
        );
      },
    );
  }
}

/// Sheet grid: column letters on top, row numbers on the left, scrolls both ways.
class _ChatSheetView extends StatelessWidget {
  const _ChatSheetView({super.key, required this.sheet});
  final SheetData sheet;

  static const _rowH = 34.0;
  static const _numW = 44.0;

  List<double> _widths() {
    final cols = sheet.columns;
    final w = List<double>.filled(cols, 64);
    for (final r in sheet.rows.take(200)) {
      for (var c = 0; c < r.length; c++) {
        final len = r[c].split('\n').first.length;
        final px = (len * 8.0 + 20).clamp(64.0, 240.0);
        if (px > w[c]) w[c] = px;
      }
    }
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final widths = _widths();
    final total = _numW + widths.fold<double>(0, (a, b) => a + b);
    final head = cs.surfaceContainerHighest;
    final line = BorderSide(color: cs.outlineVariant, width: 0.6);
    Widget cell(String t, double w, {bool header = false, TextAlign align = TextAlign.left}) => Container(
          width: w,
          height: _rowH,
          alignment: align == TextAlign.center ? Alignment.center : Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(color: header ? head : null, border: Border(right: line, bottom: line)),
          child: Text(t,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: align,
              style: TextStyle(fontSize: 13, color: header ? cs.onSurfaceVariant : cs.onSurface, fontWeight: header ? FontWeight.w600 : null)),
        );
    return SingleChildScrollView(
      key: const ValueKey('chat-office-sheet'),
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: total,
        child: Column(children: [
          Row(children: [
            cell('', _numW, header: true),
            for (var c = 0; c < widths.length; c++) cell(officeColumnName(c), widths[c], header: true, align: TextAlign.center),
          ]),
          Expanded(
            child: ListView.builder(
              itemCount: sheet.rows.length,
              itemExtent: _rowH,
              itemBuilder: (context, r) {
                final row = sheet.rows[r];
                return Row(children: [
                  cell('${r + 1}', _numW, header: true, align: TextAlign.center),
                  for (var c = 0; c < widths.length; c++)
                    GestureDetector(
                      onLongPress: c < row.length && row[c].isNotEmpty
                          ? () => showDialog<void>(
                                context: context,
                                builder: (_) => AlertDialog(
                                  title: Text('${officeColumnName(c)}${r + 1}'),
                                  content: SelectableText(row[c]),
                                ),
                              )
                          : null,
                      child: cell(c < row.length ? row[c] : '', widths[c]),
                    ),
                ]);
              },
            ),
          ),
        ]),
      ),
    );
  }
}
