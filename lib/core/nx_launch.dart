import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'i18n.dart';

/// Opens [uri] outside the app. Tries the launch directly rather than asking
/// `canLaunchUrl` first: on Android 11+ that check answers "no" for schemes the
/// manifest doesn't list, which left call / mail / link buttons doing nothing.
/// When nothing can open it, says so instead of failing silently.
Future<bool> nxLaunch(BuildContext? context, Uri uri, {LaunchMode mode = LaunchMode.externalApplication}) async {
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: mode);
  } catch (_) {
    ok = false;
  }
  if (!ok && context != null && context.mounted) {
    final what = switch (uri.scheme) {
      'tel' => 'ไม่พบแอปโทรศัพท์บนเครื่องนี้',
      'mailto' => 'ไม่พบแอปอีเมลบนเครื่องนี้',
      _ => 'เปิดลิงก์นี้ไม่ได้',
    };
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(what))));
  }
  return ok;
}
