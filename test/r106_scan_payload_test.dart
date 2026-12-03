import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/navigation/app_routes.dart';
import 'package:nextx_mobile/core/scan_payload.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/screens/auth/qr_login_scan_screen.dart';
import 'package:nextx_mobile/screens/auth/server_screen.dart';
import 'package:nextx_mobile/services/realtime_service.dart';
import 'package:nextx_mobile/widgets/scan_result_sheet.dart';

import 'support/fake_api.dart';

final _code = 'cd' * 32;
final _loginQr = 'moainext://app/qr-login?s=${Uri.encodeComponent('https://qa.example.com')}&c=$_code';
const _nextx = 'https://moainext.moai-crm.com';

Future<(AppConfig, FakeNextxAdapter)> _pumpServer(WidgetTester tester, {Map<String, int> status = const {}}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  final adapter = FakeNextxAdapter({
    'POST /api/auth/qr/redeem': {
      'token': 'qr-session',
      'user': {'id': 2, 'first_name': 'QA', 'last_name': 'Second', 'email1': 'qa@example.com'},
      'business': {'id': 1, 'business_name': '[QA] Biz'},
    },
  }, statusFor: status);
  config.apiClient.debugSetHttpAdapter(adapter);
  final router = GoRouter(initialLocation: AppRoutes.server, routes: [
    GoRoute(path: AppRoutes.server, builder: (_, _) => const ServerScreen()),
    GoRoute(path: AppRoutes.login, builder: (_, _) => const Scaffold(body: Text('LOGIN-PAGE'))),
    GoRoute(path: AppRoutes.welcome, builder: (_, _) => const Scaffold(body: Text('WELCOME'))),
  ]);
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp.router(routerConfig: router)));
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(find.text('สแกน'));
  await tester.pumpAndSettle();
  return (config, adapter);
}

Future<void> _scan(WidgetTester tester, String code) async {
  await tester.tap(find.byKey(ValueKey('fake-scan-$code')));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  late List<String> checked;
  late List<Uri> opened;
  final codes = {
    'login': _loginQr,
    'web': 'https://example.com/menu?a=1',
    'nextx-path': '$_nextx/modules/crm?x=1',
    'invite': '$_nextx/register?invite=INV-9',
    'text': 'MECARD:N:Oit,Krilerd;TEL:0812345678;;',
  };
  setUp(() {
    checked = [];
    opened = [];
    Widget fake(ValueChanged<String> onCode) => Column(children: [
          for (final e in codes.entries)
            TextButton(key: ValueKey('fake-scan-${e.key}'), onPressed: () => onCode(e.value), child: Text(e.key)),
        ]);
    Future<ServerCheckResult> verify(String input) async {
      checked.add(input);
      return input.contains('moai-crm.com')
          ? const ServerCheckResult(url: _nextx, ok: true)
          : const ServerCheckResult(url: '', ok: false, message: 'เซิร์ฟเวอร์นี้ไม่ใช่ระบบ MOAI NEXT');
    }

    ServerScreen.scannerOverride = fake;
    ServerScreen.verifyOverride = verify;
    QrLoginScanScreen.scannerOverride = fake;
    QrLoginScanScreen.verifyOverride = verify;
    scanLinkLauncher = (uri) async {
      opened.add(uri);
      return true;
    };
  });
  tearDown(() {
    ServerScreen.scannerOverride = null;
    ServerScreen.verifyOverride = null;
    QrLoginScanScreen.scannerOverride = null;
    QrLoginScanScreen.verifyOverride = null;
  });

  test('classifyScan tells every kind of QR apart', () {
    final login = classifyScan(_loginQr);
    expect(login, isA<ScanQrLogin>());
    expect((login as ScanQrLogin).link.server, 'https://qa.example.com');
    final invite = classifyScan('$_nextx/register?invite=INV-9');
    expect(invite, isA<ScanInvite>());
    expect((invite as ScanInvite).server, _nextx);
    expect(invite.invite.token, 'INV-9');
    final web = classifyScan('$_nextx/modules/crm?x=1');
    expect((web as ScanWebLink).origin, _nextx);
    expect((classifyScan('crm.company.co.th/login') as ScanWebLink).origin, 'https://crm.company.co.th');
    expect((classifyScan('moainext.moai-crm.com') as ScanWebLink).origin, _nextx);
    expect((classifyScan('http://10.0.0.5:3001/') as ScanWebLink).origin, 'http://10.0.0.5:3001');
    expect(classifyScan('MECARD:N:Oit;;'), isA<ScanText>());
    expect(classifyScan('hello world'), isA<ScanText>());
    expect(classifyScan('ABC123'), isA<ScanText>());
    // A login QR with a bad code is not a login QR (and not a web link either).
    expect(classifyScan('moainext://app/qr-login?s=https://x.com&c=123'), isA<ScanText>());
  });

  testWidgets('first screen: web profile QR → server of the QR, signed in, no password', (tester) async {
    final (config, adapter) = await _pumpServer(tester);
    await _scan(tester, 'login');
    expect(find.byType(QrLoginScanScreen), findsOneWidget);
    final call = adapter.calls.singleWhere((c) => c.path == '/api/auth/qr/redeem');
    expect(Map<String, dynamic>.from(call.data as Map)['code'], _code);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(config.isLoggedIn, isTrue);
    expect(config.apiBaseUrl, 'https://qa.example.com');
    expect(config.serverConfirmed, isTrue);
    expect(checked, isEmpty, reason: 'the QR carries its own server');
    RealtimeService.instance.disconnect();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('first screen: expired web QR → message + rescan, back to the scan tab', (tester) async {
    final (config, _) = await _pumpServer(tester, status: {'POST /api/auth/qr/redeem': 401});
    await _scan(tester, 'login');
    expect(find.textContaining('QR หมดอายุหรือถูกใช้แล้ว'), findsOneWidget);
    expect(config.isLoggedIn, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ServerScreen), findsOneWidget);
    await _scan(tester, 'login');
    expect(find.byType(QrLoginScanScreen), findsOneWidget, reason: 'scanning works again');
  });

  testWidgets('first screen: copied web address with a path → connects to its server', (tester) async {
    final (config, _) = await _pumpServer(tester);
    await _scan(tester, 'nextx-path');
    await tester.pumpAndSettle();
    expect(checked, [_nextx]);
    expect(find.text('LOGIN-PAGE'), findsOneWidget);
    expect(config.apiBaseUrl, _nextx);
  });

  testWidgets('first screen: invite link → its server + pending invite', (tester) async {
    final (config, _) = await _pumpServer(tester);
    await _scan(tester, 'invite');
    await tester.pumpAndSettle();
    expect(find.text('LOGIN-PAGE'), findsOneWidget);
    expect(config.pendingInvite?.token, 'INV-9');
  });

  testWidgets('first screen: other web link → link sheet, opens in the browser', (tester) async {
    await _pumpServer(tester);
    await _scan(tester, 'web');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan-link-sheet')), findsOneWidget);
    expect(find.text('https://example.com/menu?a=1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('scan-link-open')));
    await tester.pumpAndSettle();
    expect(opened.single.toString(), 'https://example.com/menu?a=1');
    expect(find.byKey(const ValueKey('scan-link-sheet')), findsNothing);
    expect(find.text('LOGIN-PAGE'), findsNothing);
  });

  testWidgets('first screen: plain text → text sheet with copy', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _pumpServer(tester);
    await _scan(tester, 'text');
    await tester.pumpAndSettle();
    expect(find.text('ข้อความใน QR'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-link-open')), findsNothing);
    expect(checked, isEmpty);
    await tester.tap(find.byKey(const ValueKey('scan-link-copy')));
    await tester.pump();
    expect(copied.single, startsWith('MECARD:'));
  });

  testWidgets('login scan: a server QR switches this login to that server (after asking)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final config = AppConfig();
    config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({}));
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: config,
      child: MaterialApp(home: Builder(builder: (ctx) => TextButton(onPressed: () => Navigator.push(ctx, MaterialPageRoute<void>(builder: (_) => const QrLoginScanScreen())), child: const Text('open')))),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await _scan(tester, 'nextx-path');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('qr-server-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('qr-server-use')));
    await tester.pumpAndSettle();
    expect(config.apiBaseUrl, _nextx);
    expect(find.byType(QrLoginScanScreen), findsNothing);
  });

  testWidgets('login scan: other link → link sheet instead of a dead end', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final config = AppConfig();
    config.apiClient.debugSetHttpAdapter(FakeNextxAdapter({}));
    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: const MaterialApp(home: QrLoginScanScreen())));
    await tester.pumpAndSettle();
    await _scan(tester, 'web');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan-link-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('scan-link-rescan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fake-scan-web')), findsOneWidget);
  });
}
