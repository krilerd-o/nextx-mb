// Golden screenshots + accessibility checks of the chat screens, drawn with the app's real
// theme (AppTheme.themed with the default accent and UI font from AppConfig, NxUiScale) and the
// bundled fonts, so Thai text renders as in the app.
//
// Regenerate: flutter test --update-goldens test/chat_goldens_test.dart
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_search_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_shell_screen.dart';
import 'package:nextx_mobile/screens/chat/room/chat_room_info_screen.dart';
import 'package:nextx_mobile/services/chat_outbox.dart';
import 'package:nextx_mobile/services/realtime_service.dart';
import 'package:nextx_mobile/widgets/nx_ui_scale.dart';

import 'support/fake_api.dart';

const _phone = Size(390, 844);
const _tablet = Size(834, 1194);

/// Fixed times (more than a week ago) so labels never depend on today's date.
final _base = DateTime.utc(2026, 10, 14, 3, 0); // 10:00 in Thailand
String _at(int minutes) => _base.add(Duration(minutes: minutes)).toIso8601String();

/// Every font in the app's FontManifest (bundled Thai/Latin fonts, Lucide icons, Material icons).
Future<void> _loadAppFonts() async {
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final f in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(f['family'] as String);
    for (final a in (f['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(a['asset'] as String));
    }
    await loader.load();
  }
}

Map<String, dynamic> _user(int id, String first, String last) => {'id': id, 'user_id': id, 'first_name': first, 'last_name': last, 'email1': 'u$id@moai.test'};

final _users = [
  _user(2, 'สมชาย', 'ใจดี'),
  _user(3, 'กานดา', 'ศรีสุข'),
  _user(4, 'Nattapong', 'K.'),
  _user(5, 'วิภาวรรณ', 'ทองคำ'),
];

final _rooms = <Map<String, dynamic>>[
  {
    'id': 1,
    'room_type': 'channel',
    'name': 'ทีมขาย-ภาคเหนือ',
    'topic': 'ยอดขายรายสัปดาห์และนัดลูกค้า',
    'member_count': 12,
    'unread_count': 5,
    'mention_count': 2,
    'starred': true,
    'last_message_at': _at(50),
    'last_message': {'id': 9, 'user_id': 2, 'body': 'ช่วยเช็กใบเสนอราคาลูกค้าเชียงใหม่ให้หน่อยครับ', 'sender_name': 'สมชาย ใจดี'},
  },
  {
    'id': 2,
    'room_type': 'dm',
    'display_name': 'วิภาวรรณ ทองคำ',
    'peer': {'id': 5, 'name': 'วิภาวรรณ ทองคำ'},
    'unread_count': 3,
    'last_message_at': _at(45),
    'last_message': {'id': 31, 'user_id': 5, 'body': 'ได้ค่ะ เดี๋ยวส่งไฟล์สัญญาให้ภายในวันนี้นะคะ'},
  },
  {
    'id': 6,
    'room_type': 'channel',
    'name': 'general',
    'member_count': 48,
    'unread_count': 0,
    'last_message_at': _at(30),
    'last_message': {'id': 40, 'user_id': 4, 'body': 'Town hall moved to Friday 15:00', 'sender_name': 'Nattapong K.'},
  },
  {
    'id': 7,
    'room_type': 'channel',
    'visibility': 'private',
    'name': 'โครงการ-ระบบ-CRM-เฟสสองสำหรับลูกค้าองค์กรขนาดใหญ่',
    'member_count': 6,
    'unread_count': 1,
    'muted': true,
    'last_message_at': _at(-600),
    'last_message': {'id': 41, 'user_id': 3, 'body': 'อัปเดตสถานะ sprint แล้ว', 'sender_name': 'กานดา ศรีสุข'},
  },
  {
    'id': 8,
    'room_type': 'mpim',
    'mpim_user_ids': [2, 4],
    'display_name': 'สมชาย, Nattapong',
    'unread_count': 0,
    'last_message_at': _at(-1500),
    'last_message': {'id': 42, 'user_id': 3, 'body': 'ขอบคุณครับ'},
  },
  {
    'id': 9,
    'room_type': 'dm',
    'display_name': 'Nattapong K.',
    'peer': {'id': 4, 'name': 'Nattapong K.'},
    'unread_count': 0,
    'last_message_at': _at(-3000),
    'last_message': {'id': 43, 'user_id': 4, 'kind': 'call', 'call': {'media': 'voice', 'status': 'missed', 'caller_id': 4, 'missed_ids': [3]}},
  },
];

Map<String, dynamic> _msg(int id, int user, String body, int minute, {Map<String, dynamic> extra = const {}}) {
  final u = _users.firstWhere((x) => x['id'] == user);
  return {
    'id': id,
    'room_id': 1,
    'user_id': user,
    'first_name': u['first_name'],
    'last_name': u['last_name'],
    'body': body,
    'created_at': _at(minute),
    'attachments': <Map<String, dynamic>>[],
    ...extra,
  };
}

final _roomMessages = [
  _msg(1, 2, 'สวัสดีทีม วันนี้มีนัดลูกค้า 3 รายครับ', 0),
  _msg(2, 2, 'รายแรก 10:30 ที่สำนักงานใหญ่', 1),
  _msg(3, 3, 'รับทราบค่ะ เดี๋ยวเตรียม **ใบเสนอราคา** ให้', 5, extra: {'thread_reply_count': 2}),
  _msg(4, 4, 'I can join the second meeting after lunch.', 12, extra: {
    'reply_to_id': 1,
    'reply_to': {'id': 1, 'user_id': 2, 'sender_name': 'สมชาย ใจดี', 'body': 'สวัสดีทีม วันนี้มีนัดลูกค้า 3 รายครับ'},
  }),
  _msg(5, 2, 'ช่วยเช็กใบเสนอราคาลูกค้าเชียงใหม่ให้หน่อยครับ ราคาหน้างานเปลี่ยนนิดหน่อย', 40),
  _msg(6, 5, '', 44, extra: {
    'attachments': [
      {'id': 1, 'file_name': 'ใบเสนอราคา-เชียงใหม่.pdf', 'file_path': 'chat/q.pdf', 'mime_type': 'application/pdf', 'file_size': 245000},
    ],
  }),
  _msg(7, 2, 'ขอบคุณครับ แก้ไขส่วนลดเป็น 7% แล้ว', 50, extra: {'edited_at': _at(51)}),
];

final _threadMessages = [
  _roomMessages[2],
  {..._msg(20, 2, 'ขอเวอร์ชันล่าสุดด้วยนะครับ', 7), 'thread_root_id': 3},
  {..._msg(21, 3, 'ส่งในห้องแล้วค่ะ ดูไฟล์ล่าสุดได้เลย', 9), 'thread_root_id': 3},
];

/// One queued (offline) and one failed message of mine, as the outbox keeps them on the device.
final _outbox = [
  {'client_msg_id': 'm-golden-1', 'room_id': '1', 'body': 'ถึงหน้างานแล้วครับ', 'created_at': _at(52), 'state': 'queued'},
  {'client_msg_id': 'm-golden-2', 'room_id': '1', 'body': 'แนบรูปหน้างานไม่สำเร็จ ลองอีกครั้ง', 'created_at': _at(53), 'state': 'failed'},
];

FakeNextxAdapter _api() {
  final a = FakeNextxAdapter({
    'GET /api/chat/rooms': _rooms,
    'GET /api/chat/badges': {'activity_unread': 4, 'threads_unread': 1},
    'GET /api/chat/sidebar': {'sections': [], 'collapsed_builtin': []},
    'GET /api/presence': {'presence': {'5': {'status': 'online'}}},
    'GET /api/users': _users,
    'GET /api/chat/drafts': {'list': []},
    'GET /api/chat/rooms/1': {..._rooms.first},
    'GET /api/chat/rooms/1/messages': {
      'list': _roomMessages,
      'read_receipts': {},
      'my_last_read_message_id': 4,
      'has_more_before': false,
      'has_more_after': false,
    },
    'GET /api/chat/rooms/1/pins': {'list': []},
    'GET /api/chat/rooms/1/members': {
      'list': [
        for (final u in _users) {...u, if (u['id'] == 2) 'role': 'admin'},
      ],
    },
    'GET /api/chat/rooms/1/files': {
      'list': [
        {'id': 1, 'file_name': 'ใบเสนอราคา-เชียงใหม่.pdf', 'file_path': 'chat/q.pdf', 'mime_type': 'application/pdf', 'file_size': 245000, 'created_at': _at(44)},
      ],
    },
    'GET /api/chat/rooms/1/bookmarks': {'list': []},
    'POST /api/chat/rooms/1/read': {'ok': true},
    'POST /api/chat/rooms/1/threads/3/read': {'ok': true},
    'GET /api/chat/search': {
      'list': [
        {..._roomMessages[4], 'room_id': 1},
        {..._roomMessages[2], 'room_id': 1},
        {..._msg(40, 4, 'ประชุมทีมย้ายไปวันศุกร์ 15:00 นะครับ', -60), 'room_id': 6},
      ],
    },
    'GET /api/chat/unfurl': {},
  }, offline: {'POST /api/chat/rooms/1/messages'});
  a.onRequest = (o) {
    if (o.path == '/api/chat/rooms/1/messages' && o.method == 'GET') {
      final thread = o.queryParameters['thread_root'];
      a.replies['GET /api/chat/rooms/1/messages'] = {
        'list': thread == null ? _roomMessages : _threadMessages,
        'read_receipts': {},
        'my_last_read_message_id': 4,
        'has_more_before': false,
        'has_more_after': false,
        if (thread != null) 'thread_following': true,
      };
    }
  };
  return a;
}

Future<void> _settle(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// The screen inside a MaterialApp built like the app's (theme, locale, UI scale).
Future<void> _pumpApp(WidgetTester tester, Widget home, {required Size size, required Brightness brightness}) async {
  SharedPreferences.setMockInitialValues({'chat_outbox_v1': jsonEncode(_outbox)});
  FlutterSecureStorage.setMockInitialValues({});
  ChatOutbox.instance.resetForTest();
  RealtimeService.instance.connected = true;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig();
  // Let the stored settings load first (it would replace the session below).
  await tester.runAsync(() async {
    for (var i = 0; i < 200 && !config.isReady; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  });
  expect(config.isReady, isTrue);
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(_api());
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: config,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('th', 'TH'),
      supportedLocales: const [Locale('th', 'TH'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.themed(brightness: Brightness.light, accent: config.accentColor, family: config.uiFontFamily),
      darkTheme: AppTheme.themed(brightness: Brightness.dark, accent: config.accentColor, family: config.uiFontFamily),
      themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) => NxUiScale(scale: config.uiScale, child: child!),
      home: home,
    ),
  ));
  await _settle(tester);
}

Future<void> _golden(WidgetTester tester, String name) =>
    expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));

/// 48dp touch targets (layout at 1x), then text contrast measured at a real phone's pixel
/// density (3x) so 1 px anti-aliasing of thin glyphs does not decide it.
Future<void> _a11y(WidgetTester tester, Size size) async {
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  await _settle(tester, 4);
  await expectLater(tester, meetsGuideline(textContrastGuideline));
}

const _room = {'id': 1, 'room_type': 'channel', 'name': 'ทีมขาย-ภาคเหนือ', 'topic': 'ยอดขายรายสัปดาห์และนัดลูกค้า', 'member_count': 12, 'my_role': 'admin'};

typedef _Scene = ({String name, Widget Function() build, Future<void> Function(WidgetTester tester, Size size)? after});

final List<_Scene> _scenes = [
  (
    name: 'home',
    build: () => const ChatShellScreen(),
    after: (tester, size) async {
      // Tablet: two panes — open a room next to the list.
      if (size.width >= 800) {
        await tester.tap(find.byKey(const ValueKey('chat-room-1')));
        await _settle(tester, 16);
      }
    },
  ),
  (name: 'room', build: () => const ChatRoomScreen(room: _room), after: null),
  (name: 'thread', build: () => ChatRoomScreen(room: _room, threadRoot: _roomMessages[2]), after: null),
  (
    name: 'search',
    build: () => ChatSearchScreen(rooms: _rooms),
    after: (tester, size) async {
      await tester.enterText(find.byKey(const ValueKey('chat-search-input')), 'ใบเสนอราคา');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _settle(tester, 16);
    },
  ),
  (name: 'details', build: () => const ChatRoomInfoScreen(room: _room), after: null),
];

void main() {
  setUpAll(_loadAppFonts);
  tearDownAll(() => RealtimeService.instance.connected = false);

  for (final scene in _scenes) {
    for (final brightness in Brightness.values) {
      for (final (label, size) in [('phone', _phone), ('tablet', _tablet)]) {
        final name = 'chat_${scene.name}_${brightness.name}_$label';
        testWidgets(name, (tester) async {
          // Real soft shadows (tests draw them as hard black outlines by default).
          debugDisableShadows = false;
          try {
            await _pumpApp(tester, scene.build(), size: size, brightness: brightness);
            await scene.after?.call(tester, size);
            await _golden(tester, name);
          } finally {
            debugDisableShadows = true; // also when the golden fails, so later tests are not affected
          }
          // Accessibility on the phone size, both themes.
          if (label == 'phone') await _a11y(tester, size);
          await tester.pumpWidget(const SizedBox.shrink());
          await _settle(tester, 40);
        });
      }
    }
  }
}
