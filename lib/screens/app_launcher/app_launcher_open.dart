// เปิดแอปจากเมนู "ระบบอื่น"
//   same    → เปิดในแอป (WebView) — เทียบเท่า "สลับไปที่ระบบนั้นในแท็บเดิม" บนเว็บ
//   new_tab → เปิดเบราว์เซอร์ของเครื่อง
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_launch.dart';
import '../../core/nx_page_route.dart';
import 'app_launcher_model.dart';

/// ให้เทสต์เปลี่ยนตัวเปิดได้ (ไม่ต้องมี WebView / url_launcher จริง)
typedef LauncherOpener = Future<void> Function(BuildContext context, AppLauncherItem item);

LauncherOpener? debugLauncherOpener;

/// เปิดแอป + บันทึก "ใช้ล่าสุด" (ไม่รอ — ไม่สำเร็จก็เปิดต่อ); onRecent ได้รายการใหม่จากเซิร์ฟเวอร์
Future<void> openLauncherItem(BuildContext context, AppLauncherItem item, {ValueChanged<List<int>>? onRecent}) async {
  try {
    context.read<AppConfig>().apiClient.markAppLauncherOpened(item.id).then((r) => onRecent?.call(r)).catchError((_) {});
  } catch (_) {}
  if (!context.mounted) return;
  final override = debugLauncherOpener;
  if (override != null) return override(context, item);
  final uri = Uri.tryParse(item.url);
  if (uri == null) return;
  if (item.opensInApp) {
    await nxPush<void>(context, AppLauncherWebScreen(item: item), root: true);
  } else {
    await nxLaunch(context, uri);
  }
}

class AppLauncherWebScreen extends StatefulWidget {
  const AppLauncherWebScreen({super.key, required this.item});
  final AppLauncherItem item;

  @override
  State<AppLauncherWebScreen> createState() => _AppLauncherWebScreenState();
}

class _AppLauncherWebScreenState extends State<AppLauncherWebScreen> {
  late final WebViewController _web;
  int _progress = 0;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (p) => mounted && p != _progress ? setState(() => _progress = p) : null,
        onNavigationRequest: (req) {
          // ลิงก์ที่ไม่ใช่เว็บ (tel:, mailto:, intent:) ให้ระบบเปิด
          final u = Uri.tryParse(req.url);
          if (u != null && u.scheme != 'http' && u.scheme != 'https' && u.scheme != 'about' && u.scheme != 'data') {
            launchUrl(u, mode: LaunchMode.externalApplication);
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ))
      ..loadRequest(Uri.parse(widget.item.url));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _web.canGoBack()) {
          await _web.goBack();
        } else if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            Text(launcherHost(widget.item.url), maxLines: 1, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          ]),
          actions: [
            IconButton(tooltip: tr('โหลดใหม่'), icon: const Icon(LucideIcons300.refreshCw), onPressed: () => _web.reload()),
            IconButton(
              tooltip: tr('เปิดในเบราว์เซอร์'),
              icon: const Icon(LucideIcons300.externalLink),
              onPressed: () async {
                final cur = await _web.currentUrl();
                if (!context.mounted) return;
                await nxLaunch(context, Uri.parse(cur ?? widget.item.url));
              },
            ),
          ],
          bottom: _progress < 100
              ? PreferredSize(preferredSize: const Size.fromHeight(2), child: LinearProgressIndicator(value: _progress / 100, minHeight: 2))
              : null,
        ),
        body: WebViewWidget(controller: _web),
      ),
    );
  }
}
