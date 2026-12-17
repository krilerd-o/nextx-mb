import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:nextx_mobile/screens/app_launcher/app_launcher_form.dart';
import 'package:nextx_mobile/screens/app_launcher/app_launcher_model.dart';
import 'package:nextx_mobile/screens/app_launcher/app_launcher_open.dart';
import 'package:nextx_mobile/screens/app_launcher/app_launcher_screen.dart';

import 'package:nextx_mobile/widgets/nx_app_header.dart' show NxHubAvatar;

import 'support/profile_harness.dart';

Map<String, Object?> _style(String lucide, String from, String to) => {
      'type': 'lucide',
      'lucide': lucide,
      'bg': {'mode': 'gradient', 'from': from, 'to': to},
      'fg': '#ffffff',
      'shape': 'rounded',
    };

String pngDataUrl() {
  final im = img.Image(width: 64, height: 64);
  img.fill(im, color: img.ColorRgb8(240, 80, 40));
  return 'data:image/png;base64,${base64Encode(img.encodePng(im))}';
}

Map<String, Object?> launcherReplies({bool admin = false, bool hideSmartX = false}) => {
      'GET /api/app-launcher': {
        'items': [
          {'id': 1, 'scope': 'company', 'name': 'ISAAC AI', 'url': 'https://isaac.moai-crm.com', 'open_mode': 'new_tab', 'style': _style('Sparkles', '#7c3aed', '#c026d3'), 'has_image': false, 'rev': '1', 'hidden': false},
          {'id': 3, 'scope': 'personal', 'name': 'Drive ทีม', 'url': 'https://drive.google.com/', 'open_mode': 'same', 'style': {'type': 'image', 'bg': {'mode': 'solid', 'from': '#ffffff', 'to': '#ffffff'}}, 'has_image': true, 'rev': '7', 'hidden': false},
          {'id': 4, 'scope': 'personal', 'name': 'คู่มือ', 'url': 'https://wiki.example.com/', 'open_mode': 'new_tab', 'style': {'type': 'emoji', 'emoji': '📘', 'bg': {'mode': 'solid', 'from': '#059669', 'to': '#059669'}}, 'has_image': false, 'rev': '1', 'hidden': false},
          {'id': 2, 'scope': 'company', 'name': 'SmartX Platform', 'url': 'https://smartx.moai-crm.com', 'open_mode': 'new_tab', 'style': _style('Layers', '#2563eb', '#06b6d4'), 'has_image': false, 'rev': '1', 'hidden': hideSmartX},
        ],
        'order': [],
        'hidden': hideSmartX ? [2] : [],
        'can_manage': admin,
      },
      'GET /api/app-launcher/items/3/image': {'id': 3, 'image': pngDataUrl(), 'rev': '7'},
      'PUT /api/app-launcher/prefs': {'order': <int>[], 'hidden': <int>[]},
      for (final id in [1, 2, 3, 4]) 'POST /api/app-launcher/items/$id/opened': {'recent': [id]},
      'POST /api/app-launcher/items': {
        'item': {'id': 9, 'scope': 'personal', 'name': 'ใหม่', 'url': 'https://new.example.com/', 'open_mode': 'same', 'style': _style('Globe', '#2563eb', '#06b6d4'), 'has_image': false, 'rev': '1'},
      },
    };

void main() {
  tearDown(() => debugLauncherOpener = null);

  group('model', () {
    test('url: adds https://, only http(s)', () {
      expect(normalizeLauncherUrl('isaac.moai-crm.com'), 'https://isaac.moai-crm.com/');
      expect(normalizeLauncherUrl(' http://a.b/x?y=1 '), 'http://a.b/x?y=1');
      for (final bad in ['javascript:alert(1)', 'data:text/html,x', 'ftp://a.b', 'https://u:p@a.b', 'a b.c', '']) {
        expect(normalizeLauncherUrl(bad), '', reason: bad);
      }
      expect(launcherInitial('  ระบบ'), 'ร');
      expect(readableOn('#ffffff'), '#0f172a');
      expect(readableOn('#2563eb'), '#ffffff');
    });

    test('parse + order after move keeps hidden last', () {
      final d = AppLauncherData.fromJson(launcherReplies(hideSmartX: true)['GET /api/app-launcher']! as Map<String, dynamic>);
      expect(d.visible.map((i) => i.id), [1, 3, 4]);
      expect(d.hiddenItems.map((i) => i.id), [2]);
      expect(launcherOrderAfterMove(d.visible, d.hiddenItems, 2, 0), [4, 1, 3, 2]);
      expect(d.canEdit(d.items.first), isFalse); // company app, not admin
      expect(d.canEdit(d.items[1]), isTrue); // personal
    });

    test('squarePng crops to a square ≤ 256 px', () {
      final wide = img.Image(width: 600, height: 300);
      final out = squarePng(Uint8List.fromList(img.encodePng(wide)))!;
      final back = img.decodePng(out)!;
      expect(back.width, 256);
      expect(back.height, 256);
    });
  });

  testWidgets('grid shows apps, hidden section, tap opens with its mode', (tester) async {
    final opened = <String>[];
    debugLauncherOpener = (_, item) async => opened.add('${item.name}:${item.openMode}');
    await pumpProfilePage(tester, const AppLauncherScreen(), launcherReplies(hideSmartX: true), size: const Size(420, 900));
    expect(find.text('ISAAC AI'), findsOneWidget);
    expect(find.text('Drive ทีม'), findsOneWidget);
    expect(find.text('ซ่อนไว้ (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('app-launcher-add')), findsOneWidget);
    // uploaded image is fetched once and drawn
    expect(find.descendant(of: find.byKey(const ValueKey('app-launcher-icon-3')), matching: find.byType(Image)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-launcher-tile-1')));
    await tester.tap(find.byKey(const ValueKey('app-launcher-tile-3')));
    await tester.pumpAndSettle();
    expect(opened, ['ISAAC AI:new_tab', 'Drive ทีม:same']);
  });

  testWidgets('member: hide a company app saves prefs; no edit button on company apps', (tester) async {
    final (_, adapter) = await pumpProfilePage(tester, const AppLauncherScreen(), launcherReplies(), size: const Size(420, 1000));
    await tester.tap(find.byKey(const ValueKey('app-launcher-edit-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-launcher-edit-1')), findsNothing);
    expect(find.byKey(const ValueKey('app-launcher-edit-3')), findsOneWidget);
    expect(find.byKey(const ValueKey('app-launcher-hide-3')), findsNothing); // personal apps can't be hidden
    await tester.tap(find.byKey(const ValueKey('app-launcher-hide-2')));
    await tester.pumpAndSettle();
    final put = adapter.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/app-launcher/prefs');
    expect((put.data as Map)['hidden'], [2]);
    expect(find.text('ซ่อนไว้ (1)'), findsOneWidget);
  });

  testWidgets('add form: https:// added, same mode, admin picks scope', (tester) async {
    final (_, adapter) = await pumpProfilePage(tester, const AppLauncherFormScreen(canManageCompany: true), launcherReplies(admin: true), size: const Size(420, 1400));
    expect(find.byKey(const ValueKey('app-launcher-form-scope')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-launcher-form-save')));
    await tester.pumpAndSettle();
    expect(find.text('กรอกชื่อแอป (ไม่เกิน 60 ตัวอักษร)'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('app-launcher-form-name')), 'ใหม่');
    await tester.enterText(find.byKey(const ValueKey('app-launcher-form-url')), 'new.example.com');
    await tester.tap(find.text('เปิดในแอป'));
    await tester.tap(find.text('เฉพาะฉัน'));
    await tester.ensureVisible(find.byKey(const ValueKey('app-launcher-color-5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('app-launcher-color-5')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('app-launcher-form-save')));
    await tester.pumpAndSettle();
    final post = adapter.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/app-launcher/items');
    final body = post.data as Map;
    expect(body['url'], 'https://new.example.com/');
    expect(body['open_mode'], 'same');
    expect(body['scope'], 'personal');
    expect((body['style'] as Map)['bg'], {'mode': 'gradient', 'from': '#f59e0b', 'to': '#ef4444'});
  });

  testWidgets('delete sheet: company app offers hide instead; personal app deletes', (tester) async {
    final replies = {...launcherReplies(admin: true), 'DELETE /api/app-launcher/items/4': {'ok': true}};
    final (_, adapter) = await pumpProfilePage(tester, const AppLauncherScreen(), replies, size: const Size(420, 1000));
    await tester.tap(find.byKey(const ValueKey('app-launcher-edit-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('app-launcher-delete-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-launcher-hide-instead')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-launcher-hide-instead')));
    await tester.pumpAndSettle();
    final put = adapter.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/app-launcher/prefs');
    expect((put.data as Map)['hidden'], [1]);
    expect(adapter.calls.where((c) => c.method == 'DELETE'), isEmpty);
    await tester.tap(find.byKey(const ValueKey('app-launcher-delete-4')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-launcher-hide-instead')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('app-launcher-confirm-delete')));
    await tester.pumpAndSettle();
    expect(adapter.calls.where((c) => c.method == 'DELETE' && c.path == '/api/app-launcher/items/4'), hasLength(1));
    expect(find.byKey(const ValueKey('app-launcher-row-4')), findsNothing);
  });

  test('search filter matches name or host', () {
    final d = AppLauncherData.fromJson(launcherReplies()['GET /api/app-launcher']! as Map<String, dynamic>);
    expect(filterLauncherItems(d.items, 'drive').map((i) => i.id), [3]);
    expect(filterLauncherItems(d.items, 'MOAI').map((i) => i.id), [1, 2]);
    expect(filterLauncherItems(d.items, '  ').length, 4);
  });

  test('recent items + default style detection', () {
    final d = AppLauncherData.fromJson({
      ...(launcherReplies(hideSmartX: true)['GET /api/app-launcher']! as Map<String, dynamic>),
      'recent': [2, 9, 4, 1, 4],
    });
    expect(d.recentItems().map((i) => i.id), [4, 1]); // 2 hidden, 9 gone, duplicates skipped
    expect(d.copyWith(recent: const []).recentItems(), isEmpty);
    expect(isDefaultLauncherStyle(Map<String, dynamic>.from(kLauncherDefaultStyle)), isTrue);
    expect(isDefaultLauncherStyle({...kLauncherDefaultStyle, 'lucide': 'Rocket'}), isFalse);
    expect(isDefaultLauncherStyle(Map<String, dynamic>.from(kLauncherDefaultStyle), hasImage: true), isFalse);
  });

  Map<String, Object?> manyReplies({List<int> recent = const [5, 1, 6]}) {
    final base = launcherReplies();
    final list = Map<String, dynamic>.from(base['GET /api/app-launcher']! as Map);
    list['items'] = [
      ...(list['items'] as List),
      for (final (i, n) in ['Slack', 'Figma', 'LINE'].indexed)
        {'id': 5 + i, 'scope': 'personal', 'name': n, 'url': 'https://${n.toLowerCase()}.com/', 'open_mode': 'new_tab', 'style': _style('Globe', '#2563eb', '#06b6d4'), 'has_image': false, 'rev': '1', 'hidden': false},
    ];
    list['recent'] = recent;
    return {
      ...base,
      'GET /api/app-launcher': list,
      'POST /api/app-launcher/items/7/opened': {'recent': [7, 5, 1, 6]},
    };
  }

  testWidgets('recent row: shown with ≥6 apps, tap records + reorders, clear saves []', (tester) async {
    final opened = <String>[];
    debugLauncherOpener = (_, item) async => opened.add(item.name);
    final (_, adapter) = await pumpProfilePage(tester, const AppLauncherScreen(), manyReplies(), size: const Size(420, 1100));
    final row = find.byKey(const ValueKey('app-launcher-recent'));
    expect(row, findsOneWidget);
    List<String> recentKeys() => tester.widgetList<InkWell>(find.descendant(of: row, matching: find.byType(InkWell)))
        .map((w) => '${(w.key as ValueKey?)?.value}').where((k) => k.startsWith('app-launcher-recent-') && k != 'app-launcher-recent-clear').toList();
    expect(recentKeys(), ['app-launcher-recent-5', 'app-launcher-recent-1', 'app-launcher-recent-6']);
    await tester.tap(find.byKey(const ValueKey('app-launcher-tile-7')));
    await tester.pumpAndSettle();
    expect(opened, ['LINE']);
    expect(adapter.calls.where((c) => c.method == 'POST' && c.path == '/api/app-launcher/items/7/opened'), hasLength(1));
    expect(recentKeys().first, 'app-launcher-recent-7');
    await tester.tap(find.byKey(const ValueKey('app-launcher-recent-clear')));
    await tester.pumpAndSettle();
    final put = adapter.calls.lastWhere((c) => c.method == 'PUT' && c.path == '/api/app-launcher/prefs');
    expect((put.data as Map)['recent'], <int>[]);
    expect(row, findsNothing);
  });

  testWidgets('recent row hidden when few apps', (tester) async {
    final replies = launcherReplies();
    (replies['GET /api/app-launcher']! as Map<String, dynamic>)['recent'] = [1, 3];
    await pumpProfilePage(tester, const AppLauncherScreen(), replies, size: const Size(420, 1000));
    expect(find.byKey(const ValueKey('app-launcher-recent')), findsNothing);
  });

  testWidgets('form: leaving the URL field fetches the site icon + name (add only, default icon)', (tester) async {
    final replies = {
      ...launcherReplies(),
      'GET /api/app-launcher/favicon': {'image': pngDataUrl(), 'title': 'GitHub', 'source': 'https://github.com/favicon.ico'},
    };
    final (_, adapter) = await pumpProfilePage(tester, const AppLauncherFormScreen(canManageCompany: false), replies, size: const Size(420, 1400));
    await tester.enterText(find.byKey(const ValueKey('app-launcher-form-url')), 'github.com');
    await tester.tap(find.byKey(const ValueKey('app-launcher-form-name')));
    await tester.pumpAndSettle();
    final fav = adapter.calls.where((c) => c.path == '/api/app-launcher/favicon').toList();
    expect(fav, hasLength(1));
    expect(fav.first.queryParameters['url'], 'https://github.com/');
    expect(find.byKey(const ValueKey('app-launcher-fetched-from')), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('app-launcher-form-name'))).controller!.text, 'GitHub');
    // leaving the field again with the same URL does not refetch
    await tester.tap(find.byKey(const ValueKey('app-launcher-form-url')));
    await tester.tap(find.byKey(const ValueKey('app-launcher-form-name')));
    await tester.pumpAndSettle();
    expect(adapter.calls.where((c) => c.path == '/api/app-launcher/favicon'), hasLength(1));
    await tester.tap(find.byKey(const ValueKey('app-launcher-form-save')));
    await tester.pumpAndSettle();
    final body = adapter.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/app-launcher/items').data as Map;
    expect((body['style'] as Map)['type'], 'image');
    expect('${body['image']}', startsWith('data:image/png;base64,'));
    expect(body['name'], 'GitHub');
  });

  testWidgets('form: editing never auto-fetches; button fetches on demand', (tester) async {
    final replies = {
      ...launcherReplies(),
      'GET /api/app-launcher/favicon': {'image': pngDataUrl(), 'title': 'Wiki', 'source': 'x'},
    };
    final item = AppLauncherItem.fromJson((replies['GET /api/app-launcher']! as Map)['items'][0])!;
    final (_, adapter) = await pumpProfilePage(tester, AppLauncherFormScreen(item: item, canManageCompany: true), replies, size: const Size(420, 1400));
    await tester.tap(find.byKey(const ValueKey('app-launcher-form-url')));
    await tester.tap(find.byKey(const ValueKey('app-launcher-form-name')));
    await tester.pumpAndSettle();
    expect(adapter.calls.where((c) => c.path == '/api/app-launcher/favicon'), isEmpty);
    await tester.ensureVisible(find.byKey(const ValueKey('app-launcher-fetch-icon')));
    await tester.tap(find.byKey(const ValueKey('app-launcher-fetch-icon')));
    await tester.pumpAndSettle();
    expect(adapter.calls.where((c) => c.path == '/api/app-launcher/favicon'), hasLength(1));
    expect(find.byKey(const ValueKey('app-launcher-fetched-from')), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('app-launcher-form-name'))).controller!.text, 'ISAAC AI'); // name kept
  });

  testWidgets('member form has no scope choice', (tester) async {
    await pumpProfilePage(tester, const AppLauncherFormScreen(canManageCompany: false), launcherReplies(), size: const Size(420, 1400));
    expect(find.byKey(const ValueKey('app-launcher-form-scope')), findsNothing);
  });

  testWidgets('profile drawer: "ระบบอื่น" grid above help; tap tile opens app, "all" opens screen', (tester) async {
    final opened = <String>[];
    debugLauncherOpener = (_, item) async => opened.add(item.name);
    final replies = {
      ...launcherReplies(hideSmartX: true),
      'GET /api/me/businesses': [
        {'id': 1, 'business_name': 'QA Co', 'business_code': 'QA', 'role': 'member', 'is_default': true},
      ],
      'GET /api/me/sessions': {'current_sid': 'me', 'list': [{'sid': 'me'}]},
    };
    await pumpProfilePage(tester, const Scaffold(body: Center(child: NxHubAvatar(key: ValueKey('avatar')))), replies, size: const Size(430, 1600));
    await tester.tap(find.byKey(const ValueKey('avatar')));
    await tester.pumpAndSettle();
    final section = find.byKey(const ValueKey('drawer-app-launcher'));
    await tester.scrollUntilVisible(section, 200, scrollable: find.descendant(of: find.byKey(const ValueKey('profile-drawer')), matching: find.byType(Scrollable)).last);
    await tester.pumpAndSettle();
    expect(find.descendant(of: section, matching: find.text('ISAAC AI')), findsOneWidget);
    expect(find.descendant(of: section, matching: find.text('SmartX Platform')), findsNothing); // hidden
    // section sits above "การตั้งค่าทั้งหมด"
    expect(tester.getTopLeft(section).dy, lessThan(tester.getTopLeft(find.byKey(const ValueKey('drawer-settings'))).dy));
    await tester.tap(find.descendant(of: section, matching: find.byKey(const ValueKey('app-launcher-tile-1'))));
    await tester.pumpAndSettle();
    expect(opened, ['ISAAC AI']);
  });
}
