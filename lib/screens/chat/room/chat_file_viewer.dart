import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_config.dart';
import '../../../core/i18n.dart';
import '../../../core/nx_page_route.dart';
import '../../../services/api_client.dart';
import '../../../services/file_open.dart';
import '../../../widgets/nx_app_header.dart';
import '../../../widgets/nx_icons.dart';

/// Opens a chat file: PDFs in the app (zoom, print, share), anything else through the phone's
/// share / open-with sheet. Falls back to the browser when the download fails.
Future<void> openChatFile(BuildContext context, {required String url, required String name, String? mime}) async {
  final pdf = (mime ?? '').contains('pdf') || name.toLowerCase().endsWith('.pdf');
  if (pdf) {
    await nxPush<void>(context, ChatPdfScreen(url: url, name: name));
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(SnackBar(content: Text(tr('กำลังเปิด $name…')), duration: const Duration(seconds: 1)));
  try {
    final bytes = await context.read<AppConfig>().apiClient.downloadChatFile(url);
    await shareFileBytes(bytes, name);
  } catch (_) {
    final uri = Uri.tryParse(url);
    if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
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
