/// Which service a link belongs to (Google Docs / Sheets / Drive …), read from the URL only.
/// A port of the server's `services/linkProviders.js` (and the web's linkProviderMeta.js);
/// the same URLs are checked in `test/fixtures/link_provider_cases.json`.
library;

import 'package:flutter/painting.dart';

class LinkProvider {
  const LinkProvider({required this.key, required this.label, required this.color, required this.google, this.fileId, this.sheetGid});
  final String key;
  final String label;
  final Color color;
  final bool google;
  final String? fileId;
  final String? sheetGid;
}

const _providers = <String, (String, int, bool)>{
  'gdoc': ('Google Docs', 0xFF4285F4, true),
  'gsheet': ('Google Sheets', 0xFF0F9D58, true),
  'gslide': ('Google Slides', 0xFFF4B400, true),
  'gform': ('Google Forms', 0xFF7248B9, true),
  'gdrive_file': ('Google Drive', 0xFF1A73E8, true),
  'gdrive_folder': ('Google Drive', 0xFF5F6368, true),
  'gmaps': ('Google Maps', 0xFF34A853, true),
  'gcal': ('Google Calendar', 0xFF1A73E8, true),
  'gmeet': ('Google Meet', 0xFF00897B, true),
  'gsite': ('Google Sites', 0xFF3F51B5, true),
  'youtube': ('YouTube', 0xFFFF0000, false),
  'github': ('GitHub', 0xFF24292F, false),
  'figma': ('Figma', 0xFFA259FF, false),
};

LinkProvider? detectLinkProvider(String raw) {
  final u = Uri.tryParse(raw.trim());
  if (u == null || (u.scheme != 'http' && u.scheme != 'https') || u.host.isEmpty) return null;
  final h = u.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
  final p = u.path;
  String? key;
  String? fileId;
  String? gid;
  String? idIn(RegExp re) => re.firstMatch(p)?.group(1);
  if (h == 'docs.google.com') {
    if (p.startsWith('/document/')) {
      key = 'gdoc';
    } else if (p.startsWith('/spreadsheets/')) {
      key = 'gsheet';
    } else if (p.startsWith('/presentation/')) {
      key = 'gslide';
    } else if (p.startsWith('/forms/')) {
      key = 'gform';
    } else if (p.startsWith('/file/')) {
      key = 'gdrive_file';
    }
    fileId = idIn(RegExp(r'/d/(?:e/)?([A-Za-z0-9_-]{10,})'));
    if (key == 'gsheet') gid = RegExp(r'[#&?]gid=(\d+)').firstMatch('#${u.fragment}&?${u.query}')?.group(1);
  } else if (h == 'forms.gle') {
    key = 'gform';
  } else if (h == 'drive.google.com') {
    if (p.contains('/folders/')) {
      key = 'gdrive_folder';
      fileId = idIn(RegExp(r'/folders/([A-Za-z0-9_-]{10,})'));
    } else {
      key = 'gdrive_file';
      fileId = idIn(RegExp(r'/d/([A-Za-z0-9_-]{10,})')) ?? u.queryParameters['id'];
    }
  } else if (h == 'maps.google.com' || h == 'maps.app.goo.gl' || (h == 'goo.gl' && p.startsWith('/maps')) || ((h == 'google.com' || RegExp(r'^google\.[a-z.]+$').hasMatch(h)) && p.startsWith('/maps'))) {
    key = 'gmaps';
  } else if (h == 'calendar.google.com' || h == 'calendar.app.google') {
    key = 'gcal';
  } else if (h == 'meet.google.com') {
    key = 'gmeet';
  } else if (h == 'sites.google.com') {
    key = 'gsite';
  } else if (h == 'youtube.com' || h == 'm.youtube.com' || h == 'youtu.be' || h == 'music.youtube.com') {
    key = 'youtube';
  } else if (h == 'github.com' || h == 'gist.github.com') {
    key = 'github';
  } else if (h == 'figma.com') {
    key = 'figma';
  }
  if (key == null) return null;
  final m = _providers[key]!;
  return LinkProvider(key: key, label: m.$1, color: Color(m.$2), google: m.$3, fileId: fileId, sheetGid: gid);
}
