import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/omni/omni.dart';
import 'package:nextx_mobile/core/spaces.dart';
import 'package:nextx_mobile/screens/chat/chat_home_screen.dart';
import 'package:nextx_mobile/services/api_client.dart';
import 'package:nextx_mobile/services/device_push_service.dart';
import 'package:nextx_mobile/services/realtime_service.dart';
import 'package:nextx_mobile/services/unread_service.dart';

import 'support/fake_api.dart';

/// Push delivery to every device / every signed-in account (notifications audit).

Space _space(String id, String url, String uid) => Space(
      id: id,
      baseUrl: url,
      userId: uid,
      businessName: 'บริษัท $id',
      bundle: {
        'api_base_url': url,
        'session_user_id': uid,
        'session_business_id': '1',
        'session_business_name': 'บริษัท $id',
        'session_package_code': 'next_x',
        'server_confirmed': true,
      },
    );

/// Two signed-in accounts (a active, b other) and an FCM token on the phone.
Future<(AppConfig, FakeNextxAdapter, FakeNextxAdapter)> _twoAccounts({bool withB = true}) async {
  final a = _space('a', 'https://a.example.com', '1');
  final b = _space('b', 'https://b.example.com', '9');
  SharedPreferences.setMockInitialValues({
    ...a.bundle.map((k, v) => MapEntry('flutter.$k', v as Object)),
    'flutter.spaces_v1': encodeSpaces(withB ? [a, b] : [a]),
    'flutter.spaces_active_v1': 'a',
    'flutter.staff_device_push_token': 'fcm-1',
  });
  FlutterSecureStorage.setMockInitialValues({'access_token': 'tok-a', 'space_token_a': 'tok-a', 'space_token_b': 'tok-b'});
  final apiA = FakeNextxAdapter({
    'POST /api/notifications/device-token': {'ok': true},
    'DELETE /api/notifications/device-token': {'ok': true},
  });
  final apiB = FakeNextxAdapter({
    'POST /api/notifications/device-token': {'ok': true},
    'DELETE /api/notifications/device-token': {'ok': true},
  });
  AppConfig.debugSpaceAdapter = (sp) => sp.id == 'b' ? apiB : null;
  final config = AppConfig();
  config.apiClient.debugSetHttpAdapter(apiA);
  for (var i = 0; i < 50 && !config.isReady; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  DevicePushService.instance.lastToken = null;
  return (config, apiA, apiB);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var deleted = 0;
  setUp(() {
    deleted = 0;
    DevicePushService.debugDeleteDeviceToken = () async => deleted++;
  });
  tearDown(() {
    DevicePushService.debugDeleteDeviceToken = null;
    DevicePushService.debugSkipOtherAccounts = true;
    AppConfig.debugSpaceAdapter = null;
    OmniOpenConversation.id = null;
    _closeRooms();
  });

  group('sign-out keeps the other accounts on push', () {
    test('two accounts: only this account\'s server row goes, the phone token stays', () async {
      final (config, apiA, apiB) = await _twoAccounts();
      expect(config.hasOtherSpaces, isTrue);
      await DevicePushService.instance.unregister(config);
      expect(apiA.callKeys, contains('DELETE /api/notifications/device-token'));
      expect(deleted, 0, reason: 'FCM / HMS token is shared with account b');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('staff_device_push_token'), 'fcm-1');
      expect(apiB.calls, isEmpty);
    });

    test('last account: server row and the phone token both go', () async {
      final (config, apiA, _) = await _twoAccounts(withB: false);
      expect(config.hasOtherSpaces, isFalse);
      await DevicePushService.instance.unregister(config);
      expect(apiA.callKeys, contains('DELETE /api/notifications/device-token'));
      expect(deleted, 1);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('staff_device_push_token'), isNull);
    });
  });

  group('one token, every account', () {
    test('register sends the token to the active and to every other account', () async {
      final (config, apiA, apiB) = await _twoAccounts();
      DevicePushService.debugSkipOtherAccounts = false;
      await DevicePushService.instance.registerEverywhere(config, 'fcm-2', 'android');
      for (final api in [apiA, apiB]) {
        final reg = api.calls.where((c) => c.method == 'POST' && c.path == '/api/notifications/device-token').toList();
        expect(reg, hasLength(1));
        final body = reg.single.data as Map;
        expect(body['token'], 'fcm-2');
        expect(body['platform'], 'android');
      }
      expect(apiB.calls.single.headers['Authorization'], contains('tok-b'));
    });

    test('another account failing does not stop the active one', () async {
      final (config, apiA, apiB) = await _twoAccounts();
      apiB.offline.add('POST /api/notifications/device-token');
      DevicePushService.debugSkipOtherAccounts = false;
      await DevicePushService.instance.registerEverywhere(config, 'fcm-3', 'android');
      expect(apiA.callKeys, contains('POST /api/notifications/device-token'));
    });

    test('device name is the phone model header, not just the OS', () {
      expect(ApiClient.pushDeviceName, isNotEmpty);
    });
  });

  group('no banner for the chat on screen', () {
    test('team chat: only the open room is quiet', () {
      RealtimeService.instance.joinChatRoom('42');
      expect(isPushForOpenChat({'event': 'chat_message', 'url': '/camp?room=42'}), isTrue);
      expect(isPushForOpenChat({'event': 'chat_mention', 'url': '/camp?room=43'}), isFalse);
      expect(isPushForOpenChat({'event': 'task_assigned', 'url': '/tasks?id=42'}), isFalse);
      RealtimeService.instance.leaveChatRoom('42');
      expect(isPushForOpenChat({'event': 'chat_message', 'url': '/camp?room=42'}), isFalse);
    });

    test('Omni Chat: only the open customer conversation is quiet', () {
      OmniOpenConversation.id = '11';
      expect(isPushForOpenChat({'event': 'social_message', 'url': '/social-platform?cv=11'}), isTrue);
      expect(isPushForOpenChat({'event': 'social_message', 'url': '/social-platform?cv=12'}), isFalse);
    });

    test('foreground: open chat counts but shows no banner; another chat shows one', () async {
      RealtimeService.instance.joinChatRoom('42');
      var shown = 0;
      await onForegroundPush({'event': 'chat_message', 'url': '/camp?room=42'}, hasNotification: true, ios: false, show: () async => shown++);
      expect(shown, 0);
      await onForegroundPush({'event': 'chat_message', 'url': '/camp?room=7'}, hasNotification: true, ios: true, show: () async => shown++);
      expect(shown, 1, reason: 'iOS banner comes from the app now (presentation alert off)');
      RealtimeService.instance.leaveChatRoom('42');
    });
  });

  test('room stack: closing a thread / inner room goes back to the room below', () {
    final rt = RealtimeService.instance;
    rt.joinChatRoom('1');
    rt.joinChatRoom('2');
    expect(rt.openChatRoom, '2');
    rt.leaveChatRoom('2');
    expect(rt.openChatRoom, '1');
    rt.joinChatRoom('3');
    rt.joinChatRoom('1');
    expect(rt.openChatRoom, '1', reason: 're-opening moves the room to the top');
    rt.leaveChatRoom('1');
    expect(rt.openChatRoom, '3');
    rt.leaveChatRoom('3');
    expect(rt.openChatRoom, isNull);
  });

  test('chat list refreshes on chat events of any room', () {
    expect(isChatListEvent(const RealtimeEvent('new_message', {'room_id': 9})), isTrue);
    expect(isChatListEvent(const RealtimeEvent('room_updated', {'room_id': 9})), isTrue);
    expect(isChatListEvent(const RealtimeEvent('notification', {'meta': {'event': 'chat_mention'}})), isTrue);
    expect(isChatListEvent(const RealtimeEvent('notification', {'type': 'chat', 'link_path': '/community-chat'})), isTrue);
    expect(isChatListEvent(const RealtimeEvent('notification', {'type': 'task', 'link_path': '/tasks'})), isFalse);
    expect(isChatListEvent(const RealtimeEvent('typing', {'room_id': 9})), isFalse);
    expect(RealtimeService.forwardedEvents, contains('room_updated'));
  });

  group('read state', () {
    test('opening a chat marks its bell rows read and refreshes the badge', () async {
      final fake = FakeNextxAdapter({
        'PATCH /api/notifications/read-by-link': {'count': 2},
        'GET /api/notifications/summary': {'unread': 3},
      });
      final api = ApiClient(dio: Dio(BaseOptions(baseUrl: 'https://a.example.com')))..debugSetHttpAdapter(fake);
      await UnreadNotifications.instance.markReadByLink(api, const ['/camp', '/community-chat'], '42');
      final patches = fake.calls.where((c) => c.method == 'PATCH').toList();
      expect([for (final p in patches) (p.data as Map)['link_path']], ['/camp', '/community-chat']);
      expect([for (final p in patches) (p.data as Map)['link_id']], ['42', '42']);
      expect(fake.callKeys, contains('GET /api/notifications/summary'));
      expect(UnreadNotifications.instance.count, 3);
    });

    test('old server without read-by-link: no crash, badge still refreshes', () async {
      final fake = FakeNextxAdapter({'GET /api/notifications/summary': {'unread': 1}}, statusFor: {'PATCH /api/notifications/read-by-link': 404});
      final api = ApiClient(dio: Dio(BaseOptions(baseUrl: 'https://a.example.com')))..debugSetHttpAdapter(fake);
      await UnreadNotifications.instance.markReadByLink(api, const ['/social-platform'], '11');
      expect(UnreadNotifications.instance.count, 1);
    });

    test('socket reconnect re-reads the unread count', () async {
      final fake = FakeNextxAdapter({'GET /api/notifications/summary': {'unread': 5}});
      final api = ApiClient(dio: Dio(BaseOptions(baseUrl: 'https://a.example.com')))..debugSetHttpAdapter(fake);
      await UnreadNotifications.instance.refresh(api);
      fake.calls.clear();
      fake.replies['GET /api/notifications/summary'] = {'unread': 8};
      RealtimeService.instance.dispatchForTest(RealtimeService.connectedEvent, const <String, dynamic>{});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(fake.callKeys, contains('GET /api/notifications/summary'));
      expect(UnreadNotifications.instance.count, 8);
    });
  });
}

void _closeRooms() {
  for (var i = 0; i < 10; i++) {
    final r = RealtimeService.instance.openChatRoom;
    if (r == null) return;
    RealtimeService.instance.leaveChatRoom(r);
  }
}
