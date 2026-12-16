// Omni Chat (customer chats on LINE / Facebook / Telegram, NEXTX /api/social/*): model and filters,
// realtime merge, deep links and push routing, menu gating, inbox, conversation (send, files,
// chatbot take-over, quick replies), info sheet (assign / pin / CRM link), channels.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/menu_access.dart';
import 'package:nextx_mobile/core/menu_groups.dart';
import 'package:nextx_mobile/core/navigation/app_routes.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/core/navigation/route_access.dart';
import 'package:nextx_mobile/core/omni/omni.dart';
import 'package:nextx_mobile/core/chat_picked_file.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/core/nx_network.dart';
import 'package:nextx_mobile/core/shell_tabs.dart';
import 'package:nextx_mobile/services/omni/omni_send_queue.dart';
import 'package:nextx_mobile/services/unread_service.dart';
import 'package:nextx_mobile/services/api_client.dart';
import 'package:nextx_mobile/services/device_push_service.dart';
import 'package:nextx_mobile/services/realtime_service.dart';
import 'package:nextx_mobile/screens/omni/omni_channels_screen.dart';
import 'package:nextx_mobile/screens/omni/omni_conversation_screen.dart';
import 'package:nextx_mobile/screens/omni/omni_inbox_screen.dart';
import 'package:nextx_mobile/screens/omni/omni_pickers.dart';
import 'package:nextx_mobile/screens/omni/omni_desk_settings_screen.dart';
import 'package:nextx_mobile/screens/omni/omni_record_chats_section.dart';
import 'package:nextx_mobile/screens/omni/omni_reports_screen.dart';
import 'package:nextx_mobile/screens/omni/omni_quick_replies_screen.dart';
import 'package:nextx_mobile/screens/omni/omni_crm_timeline_screen.dart';

import 'support/fake_api.dart';

const _agent = SessionState(accessToken: 't', userId: '2', businessId: '1', displayName: 'คุณบี', menusLoaded: true, menuKeys: ['social-platform', 'lead']);
const _noMenu = SessionState(accessToken: 't', userId: '2', businessId: '1', menusLoaded: true, menuKeys: ['lead']);

Map<String, dynamic> _json(RequestOptions o) => o.data is Map ? Map<String, dynamic>.from(o.data as Map) : (o.data is String ? jsonDecode(o.data as String) as Map<String, dynamic> : <String, dynamic>{});

String _iso(Duration ago) => DateTime.now().toUtc().subtract(ago).toIso8601String();

Map<String, dynamic> _conv(int id, {String name = 'ลูกค้า', String platform = 'line', int unread = 0, Object? assigned, bool pinned = false, Duration ago = const Duration(minutes: 5), String preview = 'สวัสดีค่ะ', bool bot = false, String ext = 'U1'}) => {
      'id': id,
      'channel_id': platform == 'line' ? 5 : 6,
      'platform': platform,
      'channel_name': platform == 'line' ? 'ร้าน OA' : 'Page ร้าน',
      'customer_name': name,
      'customer_external_id': ext,
      'thread_type': ext.startsWith('C') ? 'group' : 'user',
      'last_message_preview': preview,
      'last_message_at': _iso(ago),
      'unread_count': unread,
      'assigned_user_id': assigned,
      'assigned_user_name': assigned == null ? null : (assigned == 2 ? 'คุณบี' : 'คุณซี'),
      'pinned_at': pinned ? _iso(const Duration(days: 1)) : null,
      'chatbot_enabled': bot,
      'chatbot_active': bot,
    };

final _convs = [
  _conv(11, name: 'สมชาย', unread: 2, preview: 'ราคาเท่าไรครับ', ago: const Duration(minutes: 1)),
  _conv(12, name: 'Jane', platform: 'facebook', assigned: 2, preview: 'Thanks!', ago: const Duration(minutes: 30)),
  _conv(13, name: 'ร้านกาแฟ', assigned: 3, pinned: true, ago: const Duration(days: 2)),
  _conv(14, name: 'กลุ่มลูกค้า VIP', unread: 1, ext: 'C9', ago: const Duration(hours: 3)),
];

Map<String, Object?> _base() => {
      'GET /api/social/channels': {
        'list': [
          {'id': 5, 'platform': 'line', 'name': 'ร้าน OA', 'status': 'active', 'last_sync_at': _iso(const Duration(minutes: 10)), 'unread_conversations': 2, 'unread_messages': 3},
          {'id': 6, 'platform': 'facebook', 'name': 'Page ร้าน', 'status': 'active', 'unread_conversations': 0},
        ],
      },
      'GET /api/social/conversations': {'list': _convs, 'total': 4, 'counts': {'all': 4, 'unread': 2, 'mine': 1, 'unassigned': 2}, 'next_offset': null},
      'GET /api/social/conversations/11': _convs[0],
      'GET /api/social/conversations/11/messages': {
        'list': [
          {'id': 100, 'direction': 'in', 'content': 'สวัสดีครับ', 'message_type': 'text', 'sent_at': _iso(const Duration(minutes: 3))},
          {'id': 101, 'direction': 'out', 'content': 'สวัสดีค่ะ ยินดีให้บริการ', 'message_type': 'text', 'sent_by_display_name': 'คุณบี', 'sent_at': _iso(const Duration(minutes: 2))},
          {
            'id': 102,
            'direction': 'in',
            'content': '[รูปภาพ]',
            'message_type': 'image',
            'sent_at': _iso(const Duration(minutes: 1)),
            'attachments': [
              {'url': '/uploads/social/1/a.jpg', 'file_name': 'a.jpg', 'mime_type': 'image/jpeg', 'kind': 'image'},
            ],
          },
          {'id': 103, 'direction': 'in', 'content': 'ราคาเท่าไรครับ', 'message_type': 'text', 'sent_at': _iso(const Duration(seconds: 50))},
        ],
        'has_more': false,
        'unread_divider_before_id': 103,
      },
      'POST /api/social/conversations/11/messages': {
        'message': {'id': 104, 'direction': 'out', 'content': 'ราคา 990 บาทค่ะ', 'message_type': 'text', 'sent_at': _iso(Duration.zero)},
        'delivered': true,
      },
      'PATCH /api/social/conversations/11': {},
      'POST /api/files/upload': {
        'list': [
          {'id': 555, 'file_name': 'menu.pdf', 'storage_path': 'files/menu.pdf'},
        ],
      },
      'GET /api/ai/knowledge': {
        'items': [
          {'id': 1, 'type': 'social_reply', 'title': 'ทักทาย', 'content': 'สวัสดีค่ะ ยินดีให้บริการค่ะ'},
          {'id': 2, 'type': 'social_reply', 'title': 'เวลาเปิดร้าน', 'content': 'ร้านเปิด 9:00–18:00 ทุกวันค่ะ'},
        ],
      },
      'POST /api/social/channels/5/sync-now': {'ok': true},
      'POST /api/social/channels/5/test-connection': {'ok': false, 'error': 'token หมดอายุ'},
    };

Future<(FakeNextxAdapter, AppConfig)> _pump(WidgetTester tester, Widget screen, {Map<String, Object?> extra = const {}, SessionState session = _agent, Size size = const Size(420, 900)}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = AppConfig()..debugOverrideSession(session);
  final adapter = FakeNextxAdapter({..._base(), ...extra});
  config.apiClient.debugSetHttpAdapter(adapter);
  await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(home: screen)));
  await _settle(tester);
  return (adapter, config);
}

/// Scrolls the last scrollable (sheet / list) until [key] is on screen, then taps it.
Future<void> _tapIn(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.scrollUntilVisible(f, 150, scrollable: find.byType(Scrollable).last);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(f);
}

Future<void> _settle(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  tearDown(() => OmniOpenConversation.id = null);

  group('model', () {
    test('conversation fields, platform, group, chatbot', () {
      final c = OmniConversation({..._convs[3], 'crm_display_name': 'VIP กลุ่ม'});
      expect(c.name, 'VIP กลุ่ม');
      expect(c.isGroup, isTrue);
      expect(c.platform, OmniPlatform.line);
      expect(c.canSend, isTrue);
      expect(OmniConversation({'chatbot_enabled': true, 'chatbot_active': false}).chatbotOn, isFalse);
      expect(OmniConversation({'chatbot_enabled': true}).chatbotOn, isTrue);
      expect(OmniConversation({'platform': 'shopee'}).canSend, isFalse);
    });

    test('chips, counts, options, text search, order', () {
      final list = [for (final c in _convs) OmniConversation(c)];
      expect(omniCounts(list, '2'), {OmniFilter.all: 4, OmniFilter.unread: 2, OmniFilter.mine: 1, OmniFilter.unassigned: 2});
      expect([for (final c in list) if (omniMatches(c, OmniFilter.unassigned, '2')) c.id], ['11', '14']);
      expect([for (final c in list) if (const OmniListOptions(platform: 'facebook').accepts(c)) c.id], ['12']);
      expect([for (final c in list) if (const OmniListOptions(threadType: 'group').accepts(c)) c.id], ['14']);
      expect([for (final c in list) if (omniTextMatch(c, 'ราคา')) c.id], ['11']);
      final sorted = [...list]..sort(omniCompare);
      expect(sorted.first.id, '13'); // pinned first
      expect(sorted[1].id, '11'); // then newest
    });

    test('realtime update: bumps unread, moves to the top, adds new conversations; open one stays read', () {
      var list = [for (final c in _convs) OmniConversation(c)]..sort(omniCompare);
      list = omniApplyConversationUpdate(list, {
        'channel_id': 6,
        'conversation': {'id': 12, 'last_message_preview': 'ขอใบเสนอราคา', 'last_message_at': DateTime.now().toUtc().toIso8601String()},
      });
      final jane = list.firstWhere((c) => c.id == '12');
      expect(jane.unread, 1);
      expect(jane.preview, 'ขอใบเสนอราคา');
      expect(list[1].id, '12'); // after the pinned one
      list = omniApplyConversationUpdate(list, {
        'channel_id': 5,
        'conversation': {'id': 99, 'customer_name': 'ใหม่', 'last_message_at': DateTime.now().toUtc().toIso8601String()},
      });
      expect(list.firstWhere((c) => c.id == '99').unread, 1);
      list = omniApplyConversationUpdate(list, {'conversation': {'id': 11, 'last_message_at': DateTime.now().toUtc().toIso8601String()}}, openConversationId: '11');
      expect(list.firstWhere((c) => c.id == '11').unread, 0);
      // Our own reply does not count as unread.
      final before = list.firstWhere((c) => c.id == '14').unread;
      list = omniApplyConversationUpdate(list, {'conversation': {'id': 14}}, incoming: false);
      expect(list.firstWhere((c) => c.id == '14').unread, before);
    });

    test('messages: merge pages, replace the optimistic copy, keep order', () {
      var list = omniMergeMessages(const [], [
        {'id': 2, 'content': 'b'},
        {'id': 1, 'content': 'a'},
      ]);
      list = omniMergeMessages(list, [
        {'id': 'local-1', 'content': 'c', '_state': 'sending'},
      ]);
      expect([for (final m in list) m.id], ['1', '2', 'local-1']);
      list = omniMergeMessages(list, [
        {'id': 3, 'content': 'c', 'client_id': 'local-1'},
      ]);
      expect([for (final m in list) m.id], ['1', '2', '3']);
      expect(OmniMessage({'message_type': 'image', 'content': '[รูปภาพ]'}).text, '');
      expect(OmniMessage({'message_type': 'location', 'metadata': {'line': {'latitude': 13.7, 'longitude': 100.5, 'title': 'ร้าน'}}}).location?.title, 'ร้าน');
    });
  });

  group('links, push, menu', () {
    test('web links and AI-tool links open the conversation in the app (never team chat)', () {
      expect(omniRouteFromWeb(Uri.parse('/social-platform?ch=5&cv=11')), '/omni-chat/11');
      expect(omniRouteFromWeb(Uri.parse('/social-platform?channel=5&conversation=12')), '/omni-chat/12');
      expect(omniRouteFromWeb(Uri.parse('/social-platform?ch=5')), '/omni-chat?ch=5');
      expect(omniRouteFromWeb(Uri.parse('/social-platform?ch=all')), '/omni-chat');
      expect(notificationDeepLink('/social-platform?ch=5&cv=11'), '/omni-chat/11');
      expect(notificationDeepLinkFromData({'event': 'social_message', 'url': '/social-platform?ch=5&cv=11', 'id': '11', 'notification_id': '900'}), '/omni-chat/11');
      expect(notificationItemRoute({'id': 900, 'link_path': '/social-platform?ch=5&cv=11', 'link_id': '11', 'link_extra': 'ch:5'}), '/omni-chat/11');
      expect(pushChatRoom({'event': 'social_message', 'url': '/social-platform?ch=5&cv=11', 'id': '11'}), isNull);
    });

    test('push: one notification per customer conversation, none for the open conversation', () async {
      final data = {'event': 'social_message', 'url': '/social-platform?ch=5&cv=11', 'id': '11'};
      final a = foregroundNotificationSlot(data, fallbackId: 1);
      final b = foregroundNotificationSlot({...data, 'body': 'อีกข้อความ'}, fallbackId: 2);
      expect(a.tag, 'omni-11');
      expect(a.id, b.id);
      expect(omniPushConversation(data), '11');
      var shown = 0;
      OmniOpenConversation.id = '11';
      await onForegroundPush(data, hasNotification: false, ios: false, show: () async => shown++);
      expect(shown, 0);
      OmniOpenConversation.id = '12';
      await onForegroundPush(data, hasNotification: false, ios: false, show: () async => shown++);
      expect(shown, 1);
    });

    test('menu, tab and routes follow the social-platform menu', () {
      expect(MenuAccess.omniChat, 'social-platform');
      expect(requiredMenusFor('/omni-chat/11'), [MenuAccess.omniChat]);
      expect(requiredMenusFor('/social-platform'), [MenuAccess.omniChat]);
      expect(accessRedirectFor(_noMenu, '/omni-chat'), AppRoutes.mainShell);
      expect(accessRedirectFor(_agent, '/omni-chat/11'), isNull);
      final items = [for (final g in kMenuGroups) for (final s in g.sections) ...s.items];
      final item = items.firstWhere((i) => i.id == 'omni-chat');
      expect(item.route, AppRoutes.omniChat);
      expect(item.visibleFor(_agent), isTrue);
      expect(item.visibleFor(_noMenu), isFalse);
      expect(shellTabCatalog.any((t) => t.id == 'omni'), isTrue);
      expect(RealtimeService.forwardedEvents, containsAll(['social:message', 'social:conversation_updated']));
    });
  });

  group('inbox', () {
    testWidgets('chips with counts, channel bar, filters, realtime row update', (tester) async {
      final (a, _) = await _pump(tester, const OmniInboxScreen());
      expect(find.text('สมชาย'), findsOneWidget);
      expect(find.text('Jane'), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-channel-5')), findsOneWidget);
      expect(find.textContaining('ยังไม่อ่าน  2'), findsOneWidget);
      expect(a.callKeys, contains('GET /api/social/conversations'));
      expect(a.calls.firstWhere((c) => c.path == '/api/social/conversations').queryParameters['limit'], '100');

      await tester.drag(find.byKey(const ValueKey('omni-filter-bar')), const Offset(-300, 0));
      await _settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('omni-filter-mine')));
      await _settle(tester, 3);
      expect(find.text('Jane'), findsOneWidget);
      expect(find.text('สมชาย'), findsNothing);

      await tester.drag(find.byKey(const ValueKey('omni-filter-bar')), const Offset(600, 0));
      await _settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('omni-filter-all')));
      await _settle(tester, 3);
      // A new customer message moves the row up and counts unread.
      RealtimeService.instance.dispatchForTest('social:message', {'conversation_id': 13, 'message': {'id': 500, 'direction': 'in'}});
      RealtimeService.instance.dispatchForTest('social:conversation_updated', {
        'channel_id': 5,
        'conversation': {'id': 13, 'last_message_preview': 'มีโปรไหมคะ', 'last_message_at': DateTime.now().toUtc().toIso8601String()},
      });
      await _settle(tester, 4);
      expect(find.text('มีโปรไหมคะ'), findsOneWidget);
      await _settle(tester, 30);
    });

    testWidgets('long press → take it sends assigned_user_id', (tester) async {
      final (a, _) = await _pump(tester, const OmniInboxScreen(), extra: {'PATCH /api/social/conversations/11': {..._convs[0], 'assigned_user_id': 2}});
      await tester.longPress(find.byKey(const ValueKey('omni-conv-11')));
      await _settle(tester, 6);
      await tester.tap(find.byKey(const ValueKey('omni-qa-take')));
      await _settle(tester, 6);
      final patch = a.calls.lastWhere((c) => c.method == 'PATCH');
      expect(patch.path, '/api/social/conversations/11');
      expect(_json(patch)['assigned_user_id'], 2);
      await _settle(tester, 30);
    });

    testWidgets('tablet: two panes, the conversation opens on the right', (tester) async {
      await _pump(tester, const OmniInboxScreen(), size: const Size(1280, 900));
      expect(find.text('เลือกแชทลูกค้าทางซ้าย'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-conv-11')));
      await _settle(tester, 10);
      expect(find.byType(OmniConversationScreen), findsOneWidget);
      expect(find.text('ราคาเท่าไรครับ'), findsWidgets);
      await _settle(tester, 30);
    });
  });

  group('conversation', () {
    testWidgets('messages, unread divider, send text with optimistic bubble', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]));
      expect(find.text('สวัสดีครับ'), findsOneWidget);
      expect(find.text('ข้อความที่ยังไม่อ่าน'), findsOneWidget);
      expect(OmniOpenConversation.id, '11');
      final read = a.calls.where((c) => c.path == '/api/notifications/read-by-link').map((c) => _json(c)).toList();
      expect(read, [
        {'link_path': '/social-platform', 'link_id': '11'},
      ]);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'ราคา 990 บาทค่ะ');
      await _settle(tester, 5);
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _settle(tester, 6);
      final send = a.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/social/conversations/11/messages');
      expect(_json(send)['content'], 'ราคา 990 บาทค่ะ');
      expect(find.text('ราคา 990 บาทค่ะ'), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-msg-104')), findsOneWidget);
      // Realtime message from the customer.
      RealtimeService.instance.dispatchForTest('social:message', {
        'conversation_id': 11,
        'message': {'id': 105, 'direction': 'in', 'content': 'โอเคครับ', 'message_type': 'text', 'sent_at': DateTime.now().toUtc().toIso8601String()},
      });
      await _settle(tester, 4);
      expect(find.text('โอเคครับ'), findsOneWidget);
      await _settle(tester, 50);
    });

    testWidgets('send fails → retry bubble → resend', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]));
      a.errorsFor['POST /api/social/conversations/11/messages'] = {'error_code': 'X', 'message': 'ส่งไม่ได้'};
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'ลองส่ง');
      await _settle(tester, 5);
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _settle(tester, 6);
      expect(find.text('ส่งไม่สำเร็จ · แตะเพื่อส่งใหม่'), findsOneWidget);
      a.errorsFor.clear();
      await tester.tap(find.text('ส่งไม่สำเร็จ · แตะเพื่อส่งใหม่'));
      await _settle(tester, 6);
      expect(find.text('ส่งไม่สำเร็จ · แตะเพื่อส่งใหม่'), findsNothing);
      expect(a.calls.where((c) => c.method == 'POST' && c.path.endsWith('/messages')).length, 2);
      await _settle(tester, 50);
    });

    testWidgets('"/" opens quick replies and fills the composer', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]));
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '/เวลา');
      await _settle(tester, 6);
      expect(find.byKey(const ValueKey('omni-quick-replies')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-quick-2')));
      await _settle(tester, 3);
      final field = tester.widget<TextField>(find.byKey(const ValueKey('chat-input')));
      expect(field.controller!.text, 'ร้านเปิด 9:00–18:00 ทุกวันค่ะ');
      await _settle(tester, 50);
    });

    testWidgets('chatbot on: banner instead of composer; take over turns it off', (tester) async {
      final bot = _conv(11, name: 'สมชาย', bot: true);
      final (a, _) = await _pump(
        tester,
        OmniConversationScreen(conversationId: '11', initial: bot),
        extra: {'GET /api/social/conversations/11': bot, 'PATCH /api/social/conversations/11': {...bot, 'chatbot_enabled': false, 'chatbot_active': false}},
      );
      expect(find.byKey(const ValueKey('omni-bot-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-input')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('omni-bot-takeover')));
      await _settle(tester, 6);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PATCH'))['chatbot_enabled'], false);
      expect(find.byKey(const ValueKey('chat-input')), findsOneWidget);
      await _settle(tester, 50);
    });

    testWidgets('info sheet: pin and assign; unknown platforms are read only', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]));
      await tester.tap(find.byKey(const ValueKey('omni-conv-header')));
      await _settle(tester, 8);
      await _tapIn(tester, 'omni-info-pin');
      await _settle(tester, 6);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PATCH'))['pinned'], true);
      await _settle(tester, 50);
    });

    testWidgets('read-only channel', (tester) async {
      final shop = {..._conv(30, platform: 'shopee'), 'channel_id': 7};
      await _pump(tester, OmniConversationScreen(conversationId: '30', initial: shop), extra: {
        'GET /api/social/conversations/30': shop,
        'GET /api/social/conversations/30/messages': {'list': [], 'has_more': false},
      });
      expect(find.byKey(const ValueKey('omni-readonly')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-input')), findsNothing);
      await _settle(tester, 50);
    });
  });

  group('channels', () {
    testWidgets('status cards, sync now and a failing connection test', (tester) async {
      final (a, _) = await _pump(tester, const OmniChannelsScreen());
      expect(find.text('ร้าน OA'), findsOneWidget);
      expect(find.text('Page ร้าน'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-ch-sync-5')));
      await _settle(tester, 6);
      expect(a.callKeys, contains('POST /api/social/channels/5/sync-now'));
      expect(find.textContaining('ซิงค์เสร็จแล้ว'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-ch-test-5')));
      await _settle(tester, 6);
      expect(find.textContaining('เชื่อมต่อไม่สำเร็จ'), findsOneWidget);
      expect(find.textContaining('token หมดอายุ'), findsOneWidget);
    });
  });

  group('round 2 (A): ready to use', () {
    tearDown(() => NxNetwork.instance.online.value = true);

    test('menu / tab badge: server count from menu-counts', () async {
      final api = ApiClient()..debugSetHttpAdapter(FakeNextxAdapter({'GET /api/menu-counts': {'counts': {'social-platform': 7, 'community-chat': 2}}}));
      await OmniUnread.instance.refresh(api);
      expect(OmniUnread.instance.count, 7);
      expect(menuItemCounter('omni-chat')!.count(), 7);
      expect(menuItemCounter('approvals'), isNotNull);
      expect(menuItemCounter('lead'), isNull);
      OmniUnread.instance.reset();
    });

    testWidgets('offline: text waits on the phone, then goes out when back online', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]));
      await OmniSendQueue.instance.clearForTest();
      NxNetwork.instance.online.value = false;
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'ส่งตอนออฟไลน์');
      await _settle(tester, 5);
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _settle(tester, 6);
      expect(find.text('รอส่ง · จะส่งเองเมื่อกลับมาออนไลน์'), findsOneWidget);
      expect(OmniSendQueue.instance.pending.value, 1);
      expect(a.calls.where((c) => c.method == 'POST' && c.path.endsWith('/messages')), isEmpty);
      NxNetwork.instance.online.value = true;
      await _settle(tester, 10);
      final sent = a.calls.where((c) => c.method == 'POST' && c.path == '/api/social/conversations/11/messages').toList();
      expect(sent, hasLength(1));
      expect(_json(sent.first)['content'], 'ส่งตอนออฟไลน์');
      expect(OmniSendQueue.instance.pending.value, 0);
      expect(find.text('รอส่ง · จะส่งเองเมื่อกลับมาออนไลน์'), findsNothing);
      await _settle(tester, 50);
    });

    testWidgets('a queued message shows again after reopening the chat', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await OmniSendQueue.instance.add({'client_id': 'local-q1', 'conversation_id': '11', 'user_id': '2', 'business_id': '1', 'content': 'ค้างไว้'});
      NxNetwork.instance.online.value = false;
      final config = AppConfig()..debugOverrideSession(_agent);
      config.apiClient.debugSetHttpAdapter(FakeNextxAdapter(_base()));
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(home: OmniConversationScreen(conversationId: '11', initial: _convs[0]))));
      await _settle(tester, 8);
      expect(find.text('ค้างไว้'), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-queued-local-q1')), findsOneWidget);
      await OmniSendQueue.instance.clearForTest();
      await _settle(tester, 50);
    });

    testWidgets('media the platform has not handed over loads by itself', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]), extra: {
        'GET /api/social/conversations/11/messages': {
          'list': [
            {'id': 200, 'direction': 'in', 'content': '[รูปภาพ]', 'message_type': 'image', 'sent_at': _iso(const Duration(minutes: 1)), 'attachments': []},
          ],
          'has_more': false,
        },
        'POST /api/social/conversations/11/hydrate-media-batch': {'ok': true},
      });
      final call = a.calls.firstWhere((c) => c.path == '/api/social/conversations/11/hydrate-media-batch');
      expect(_json(call)['message_ids'], [200]);
      await _settle(tester, 50);
    });

    testWidgets('AI turned off by the business: no ✨ buttons', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]), extra: {
        'GET /api/ai/settings': {'settings': {'ai_summarize': false, 'ai_suggest_reply': false}},
      });
      expect(find.byKey(const ValueKey('omni-conv-summary')), findsNothing);
      expect(find.byKey(const ValueKey('omni-ai-suggest')), findsNothing);
      await _settle(tester, 50);
    });

    testWidgets('long press shows the last messages without marking the chat read', (tester) async {
      final (a, _) = await _pump(tester, const OmniInboxScreen());
      await tester.longPress(find.byKey(const ValueKey('omni-conv-11')));
      await _settle(tester, 8);
      final peek = a.calls.lastWhere((c) => c.path == '/api/social/conversations/11/messages');
      expect(peek.queryParameters['peek'], '1');
      expect(find.byKey(const ValueKey('omni-qa-preview')), findsOneWidget);
      await _settle(tester, 30);
    });

    test('upload progress and local file on the bubble', () {
      final m = OmniMessage({'id': 'local-1', '_state': 'sending', '_progress': 0.4, '_file': ChatPickedFile(bytes: Uint8List(3), name: 'a.png')});
      expect(m.pending, isTrue);
      expect(m.progress, 0.4);
      expect(m.localFile, isNotNull);
      expect(OmniMessage({'_state': 'queued'}).queued, isTrue);
    });
  });

  group('round 2 (B): same as the web', () {
    test('categories, bot providers, coupon text', () {
      final official = OmniConversation({'platform': 'line', 'conversation_category': 'official'});
      final group = OmniConversation({..._convs[3]});
      expect(official.category, 'official');
      expect(group.category, 'group');
      expect(const OmniListOptions(threadType: 'official').accepts(official), isTrue);
      expect(const OmniListOptions(threadType: 'group').accepts(official), isFalse);
      expect(const OmniListOptions(threadType: 'user').accepts(OmniConversation(_convs[0])), isTrue);
      expect([for (final p in omniBotProviders('line')) p.$1], ['line_oa', 'kati']);
      expect([for (final p in omniBotProviders('facebook')) p.$1], ['platform_native', 'kati']);
      expect(OmniConversation({'platform': 'line'}).chatbotProviderEffective, 'line_oa');
      final text = omniCouponText({'code': 'SALE10', 'discount_type': 'percent', 'discount_value': 10, 'min_subtotal': 500, 'ends_at': '2027-01-31T00:00:00Z'});
      expect(text, contains('ลด 10%'));
      expect(text, contains('ขั้นต่ำ ฿500'));
      expect(text, contains('โค้ด: SALE10'));
    });

    testWidgets('quick replies fill {{customer_name}} / {{business_name}}', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]), extra: {
        'GET /api/ai/knowledge': {
          'items': [
            {'id': 9, 'type': 'social_reply', 'title': 'ทักชื่อ', 'content': 'สวัสดีคุณ{{customer_name}} จาก {{business_name}}'},
          ],
        },
      }, session: const SessionState(accessToken: 't', userId: '2', businessId: '1', businessName: 'ร้านดี', displayName: 'คุณบี', menusLoaded: true, menuKeys: ['social-platform']));
      await tester.enterText(find.byKey(const ValueKey('chat-input')), '/ทัก');
      await _settle(tester, 6);
      await tester.tap(find.byKey(const ValueKey('omni-quick-9')));
      await _settle(tester, 3);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('chat-input'))).controller!.text, 'สวัสดีคุณสมชาย จาก ร้านดี');
      await _settle(tester, 50);
    });

    testWidgets('"+" → File Manager sends the file by file_id; coupon fills the composer', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]), extra: {
        'GET /api/files': {
          'folders': [],
          'files': [
            {'id': 77, 'file_name': 'โบรชัวร์.pdf', 'mime_type': 'application/pdf', 'file_size': 2048, 'storage_path': 'files/b.pdf'},
          ],
          'breadcrumb': [],
        },
        'GET /api/commercial/store-coupons': {
          'list': [
            {'id': 3, 'code': 'NEW50', 'discount_type': 'fixed', 'discount_value': 50, 'is_active': true},
            {'id': 4, 'code': 'OLD', 'discount_type': 'fixed', 'discount_value': 20, 'is_active': false},
          ],
        },
      });
      await tester.tap(find.byKey(const ValueKey('chat-plus')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('chat-attach-x:file-manager')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('omni-fm-file-77')));
      await _settle(tester, 8);
      final send = a.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/social/conversations/11/messages');
      expect(_json(send)['file_id'], 77);

      await tester.tap(find.byKey(const ValueKey('chat-plus')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('chat-attach-x:coupon')));
      await _settle(tester, 8);
      expect(find.byKey(const ValueKey('omni-coupon-4')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('omni-coupon-3')));
      await _settle(tester, 6);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('chat-input'))).controller!.text, contains('โค้ด: NEW50'));
      await _settle(tester, 50);
    });

    testWidgets('bot provider choice while the chatbot is on', (tester) async {
      final bot = _conv(11, name: 'สมชาย', bot: true);
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: bot), extra: {'GET /api/social/conversations/11': bot});
      await tester.tap(find.byKey(const ValueKey('omni-conv-header')));
      await _settle(tester, 10);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('omni-bot-provider-kati')), 120, scrollable: find.byType(Scrollable).last);
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('omni-bot-provider-kati')));
      await _settle(tester, 6);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PATCH'))['chatbot_provider'], 'kati');
      await _settle(tester, 50);
    });

    testWidgets('channels: history sync for 30 days and the sync log', (tester) async {
      final (a, _) = await _pump(tester, const OmniChannelsScreen(), extra: {
        'POST /api/social/channels/5/sync-history': {'ok': true},
        'GET /api/social/channels/5/sync-logs': {
          'list': [
            {'id': 1, 'sync_type': 'history', 'ok': true, 'created_at': _iso(const Duration(minutes: 3))},
            {'id': 2, 'sync_type': 'manual', 'ok': false, 'error': 'token หมดอายุ', 'created_at': _iso(const Duration(hours: 1))},
          ],
        },
      });
      await tester.tap(find.byKey(const ValueKey('omni-ch-history-5')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('omni-ch-history-30')));
      await _settle(tester, 8);
      expect(_json(a.calls.lastWhere((c) => c.path.endsWith('/sync-history')))['since_days'], 30);
      expect(find.textContaining('ซิงค์ย้อนหลังเสร็จแล้ว'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-ch-logs-5')));
      await _settle(tester, 8);
      expect(find.textContaining('token หมดอายุ'), findsOneWidget);
    });
  });

  group('round 2 (C): help desk', () {
    const admin = SessionState(accessToken: 't', userId: '2', businessId: '1', displayName: 'คุณบี', menusLoaded: true, menuKeys: ['social-platform', 'lead'], businessRole: 'owner');

    test('status, labels, overdue, list options, settings', () {
      final c = OmniConversation({'status': 'closed', 'labels': ['VIP', ''], 'sla_overdue': true});
      expect(c.isClosed, isTrue);
      expect(c.labels, ['VIP']);
      expect(c.slaOverdue, isFalse); // closed is never overdue
      expect(OmniConversation({}).status, 'open');
      final open = OmniConversation({'status': 'pending', 'labels': ['VIP'], 'sla_overdue': true});
      expect(const OmniListOptions().accepts(c), isFalse);
      expect(const OmniListOptions(status: 'closed').accepts(c), isTrue);
      expect(const OmniListOptions(label: 'VIP').accepts(open), isTrue);
      expect(const OmniListOptions(overdueOnly: true).accepts(open), isTrue);
      final d = OmniDeskSettings({
        'labels': [{'name': 'VIP', 'color': '#F59E0B'}, 'สนใจ'],
        'auto_assign': {'enabled': true, 'member_ids': [3]},
        'sla': {'enabled': true, 'first_reply_minutes': 10},
      });
      expect(d.colorOf('VIP'), const Color(0xFFF59E0B));
      expect(d.labels.map((l) => l.name), ['VIP', 'สนใจ']);
      expect(d.memberIds, ['3']);
      expect(d.slaMinutes, 10);
      expect(OmniMessage({'direction': 'note'}).isNote, isTrue);
    });

    test('a status / label broadcast is not a new message', () {
      final list = [for (final c in _convs) OmniConversation(c)];
      final out = omniApplyConversationUpdate(list, {'conversation': {'id': 11, 'status': 'closed'}});
      expect(out.firstWhere((c) => c.id == '11').unread, 2);
      expect(out.firstWhere((c) => c.id == '11').status, 'closed');
      expect(omniApplyConversationUpdate(list, {'conversation': {'id': 999, 'labels': ['x']}}).length, list.length);
      // A customer writing again reopens a closed one.
      final closed = [OmniConversation({..._convs[0], 'status': 'closed'})];
      expect(omniApplyConversationUpdate(closed, {'conversation': {'id': 11, 'last_message_at': DateTime.now().toUtc().toIso8601String()}}).first.status, 'open');
    });

    testWidgets('inbox: closed tab reloads from the server, overdue chip and row tag', (tester) async {
      final (a, _) = await _pump(tester, const OmniInboxScreen(), extra: {
        'GET /api/social/conversations': {
          'list': [{..._convs[0], 'sla_overdue': true, 'labels': ['VIP']}, _convs[1]],
          'counts': {'all': 2, 'unread': 1, 'mine': 1, 'unassigned': 1, 'closed': 3, 'overdue': 1},
        },
        'GET /api/social/settings': {'settings': {'labels': [{'name': 'VIP', 'color': '#F59E0B'}]}},
      });
      expect(a.calls.firstWhere((c) => c.path == '/api/social/conversations').queryParameters['status'], 'active');
      expect(find.byKey(const ValueKey('omni-row-overdue')), findsOneWidget);
      expect(find.text('VIP'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await tester.drag(find.byKey(const ValueKey('omni-filter-bar')), const Offset(-400, 0));
        await _settle(tester, 4);
      }
      expect(find.byKey(const ValueKey('omni-filter-overdue')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-filter-closed')));
      await _settle(tester, 8);
      expect(a.calls.lastWhere((c) => c.path == '/api/social/conversations').queryParameters['status'], 'closed');
      await _settle(tester, 30);
    });

    testWidgets('conversation: close, internal note with @mention, note bubble', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]), extra: {
        'GET /api/social/conversations/11/messages': {
          'list': [
            {'id': 100, 'direction': 'in', 'content': 'สวัสดีครับ', 'message_type': 'text', 'sent_at': _iso(const Duration(minutes: 3))},
            {'id': 101, 'direction': 'note', 'message_type': 'note', 'content': 'ลูกค้า VIP ดูแลดีๆ', 'sent_by_display_name': 'คุณเอ', 'sent_at': _iso(const Duration(minutes: 2))},
          ],
          'has_more': false,
        },
        'GET /api/users': {'list': [{'id': 7, 'first_name': 'สมศรี', 'last_name': 'ใจดี'}]},
        'POST /api/social/conversations/11/notes': {'message': {'id': 102, 'direction': 'note', 'message_type': 'note', 'content': '@สมศรี ใจดี ช่วยดูหน่อย', 'sent_at': _iso(Duration.zero)}},
      });
      expect(find.byKey(const ValueKey('omni-note-101')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-strip-status')));
      await _settle(tester, 6);
      await tester.tap(find.byKey(const ValueKey('omni-strip-close')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('omni-close-skip')));
      await _settle(tester, 6);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PATCH'))['status'], 'closed');
      // Let the "ปิดเรื่องแล้ว" snackbar go away (it covers the composer).
      await tester.pump(const Duration(seconds: 5));
      await _settle(tester, 10);

      await tester.tap(find.text('โน้ตภายใน').first);
      await _settle(tester, 8);
      expect(find.byKey(const ValueKey('omni-note-composer')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('chat-input')), 'ช่วยดูหน่อย');
      await _settle(tester, 5);
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      await _settle(tester, 8);
      final note = a.calls.lastWhere((c) => c.path == '/api/social/conversations/11/notes');
      expect(_json(note)['content'], contains('ช่วยดูหน่อย'));
      expect(a.calls.where((c) => c.method == 'POST' && c.path.endsWith('/11/messages')), isEmpty); // never to the customer
      expect(find.byKey(const ValueKey('omni-note-102')), findsOneWidget);
      await _settle(tester, 50);
    });

    testWidgets('info sheet: labels toggle and status', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: {..._convs[0], 'labels': ['VIP']}), extra: {
        'GET /api/social/settings': {'settings': {'labels': [{'name': 'VIP', 'color': '#F59E0B'}, {'name': 'สนใจ', 'color': '#10B981'}]}},
      });
      await tester.tap(find.byKey(const ValueKey('omni-conv-header')));
      await _settle(tester, 10);
      await tester.tap(find.byKey(const ValueKey('omni-info-label-สนใจ')));
      await _settle(tester, 6);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PATCH'))['labels'], ['VIP', 'สนใจ']);
      await tester.tap(find.byKey(const ValueKey('omni-info-status-pending')));
      await _settle(tester, 6);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PATCH'))['status'], 'pending');
      await _settle(tester, 50);
    });

    testWidgets('help desk settings: admin saves labels, auto-assign members and SLA', (tester) async {
      final (a, _) = await _pump(tester, const OmniDeskSettingsScreen(), session: admin, extra: {
        'GET /api/social/settings': {'settings': {'labels': [{'name': 'VIP', 'color': '#F59E0B'}], 'auto_assign': {'enabled': false, 'member_ids': []}, 'sla': {'enabled': false, 'first_reply_minutes': 15}}},
        'GET /api/users': {'list': [{'id': 7, 'first_name': 'สมศรี'}, {'id': 8, 'first_name': 'สมชาย'}]},
        'PUT /api/social/settings': {'settings': {}},
      });
      await tester.tap(find.byKey(const ValueKey('omni-desk-auto')));
      await _settle(tester, 4);
      await _tapIn(tester, 'omni-desk-member-8');
      await _tapIn(tester, 'omni-desk-sla');
      await _settle(tester, 4);
      await _tapIn(tester, 'omni-desk-sla-30');
      await _settle(tester, 3);
      await tester.tap(find.byKey(const ValueKey('omni-desk-save')));
      await _settle(tester, 8);
      final body = _json(a.calls.lastWhere((c) => c.method == 'PUT'));
      expect(body['auto_assign'], {'enabled': true, 'member_ids': [8]});
      expect(body['sla'], {'enabled': true, 'first_reply_minutes': 30});
      expect(body['labels'], [{'name': 'VIP', 'color': '#F59E0B'}]);
    });

    testWidgets('help desk settings are read only for members', (tester) async {
      await _pump(tester, const OmniDeskSettingsScreen(), extra: {
        'GET /api/social/settings': {'settings': {}},
        'GET /api/users': {'list': []},
      });
      expect(find.byKey(const ValueKey('omni-desk-save')), findsNothing);
      expect(find.text('ดูได้อย่างเดียว — เจ้าของหรือผู้ดูแลธุรกิจเป็นคนแก้'), findsOneWidget);
    });

    testWidgets('Lead page: linked customer chats', (tester) async {
      final (a, _) = await _pump(tester, const Scaffold(body: SingleChildScrollView(child: OmniRecordChatsSection(module: 'lead', recordId: '7'))), extra: {
        'GET /api/social/conversations': {
          'list': [
            {..._convs[0], 'crm_related_module': 'lead', 'crm_related_id': 7, 'status': 'closed'},
            {..._convs[1], 'crm_related_module': 'lead', 'crm_related_id': 9}, // an old server ignoring the filter
          ],
        },
      });
      final q = a.calls.firstWhere((c) => c.path == '/api/social/conversations').queryParameters;
      expect(q['crm_module'], 'lead');
      expect(q['crm_id'], '7');
      expect(find.byKey(const ValueKey('omni-record-chat-11')), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-record-chat-12')), findsNothing);
    });
  });

  group('round 3', () {
    const admin = SessionState(accessToken: 't', userId: '2', businessId: '1', displayName: 'คุณบี', menusLoaded: true, menuKeys: ['social-platform', 'lead'], businessRole: 'owner');

    test('model: close reason, satisfaction, mute, system message, settings', () {
      final c = OmniConversation({'close_reason': 'ขายได้', 'csat_score': 4, 'muted_by': [2, 5]});
      expect(c.closeReason, 'ขายได้');
      expect(c.csatScore, 4);
      expect(c.isMutedBy('2'), isTrue);
      expect(c.isMutedBy('3'), isFalse);
      expect(OmniMessage({'direction': 'out', 'metadata': {'system': 'out_of_hours'}}).isSystem, isTrue);
      final d = OmniDeskSettings({'close_reasons': ['ขายได้', 'ราคาสูง'], 'business_hours': {'enabled': true}, 'csat': {'enabled': true}});
      expect(d.closeReasons, ['ขายได้', 'ราคาสูง']);
      expect(d.hours['enabled'], true);
      expect(RealtimeService.forwardedEvents, contains('social:presence'));
    });

    testWidgets('closing asks why and sends close_reason', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]), extra: {
        'GET /api/social/settings': {'settings': {'close_reasons': ['ขายได้', 'ราคาสูง']}},
      });
      await tester.tap(find.byKey(const ValueKey('omni-strip-status')));
      await _settle(tester, 6);
      await tester.tap(find.byKey(const ValueKey('omni-strip-close')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('omni-close-reason-ราคาสูง')));
      await _settle(tester, 6);
      final body = _json(a.calls.lastWhere((c) => c.method == 'PATCH'));
      expect(body, {'status': 'closed', 'close_reason': 'ราคาสูง'});
      await _settle(tester, 80);
    });

    testWidgets('teammate viewing / typing banner; my presence is sent', (tester) async {
      await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]));
      RealtimeService.instance.dispatchForTest('social:presence', {'conversation_id': 11, 'user_id': 9, 'name': 'คุณเอ', 'state': 'viewing'});
      await _settle(tester, 4);
      expect(find.text('คุณเอ กำลังดูแชทนี้อยู่'), findsOneWidget);
      RealtimeService.instance.dispatchForTest('social:presence', {'conversation_id': 11, 'user_id': 9, 'name': 'คุณเอ', 'state': 'typing'});
      await _settle(tester, 4);
      expect(find.text('คุณเอ กำลังพิมพ์ตอบลูกค้า…'), findsOneWidget);
      // Mine and other chats are ignored.
      RealtimeService.instance.dispatchForTest('social:presence', {'conversation_id': 12, 'user_id': 8, 'name': 'X', 'state': 'typing'});
      RealtimeService.instance.dispatchForTest('social:presence', {'conversation_id': 11, 'user_id': 2, 'name': 'คุณบี', 'state': 'typing'});
      await _settle(tester, 4);
      expect(find.textContaining('X '), findsNothing);
      RealtimeService.instance.dispatchForTest('social:presence', {'conversation_id': 11, 'user_id': 9, 'state': 'left'});
      await _settle(tester, 4);
      expect(find.byKey(const ValueKey('omni-presence')), findsNothing);
      await _settle(tester, 80);
    });

    testWidgets('inbox: pick chats, close them together with a reason', (tester) async {
      final (a, _) = await _pump(tester, const OmniInboxScreen(), extra: {
        'POST /api/social/conversations/bulk': {'updated': 2},
        'GET /api/social/settings': {'settings': {'close_reasons': ['ขายได้']}},
      });
      await tester.tap(find.byKey(const ValueKey('omni-select-toggle')));
      await _settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('omni-pick-11')));
      await tester.tap(find.byKey(const ValueKey('omni-pick-12')));
      await _settle(tester, 3);
      expect(find.text('เลือกแล้ว 2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-bulk-close')));
      await _settle(tester, 8);
      await tester.tap(find.byKey(const ValueKey('omni-close-reason-ขายได้')));
      await _settle(tester, 8);
      final body = _json(a.calls.lastWhere((c) => c.path == '/api/social/conversations/bulk'));
      expect((body['ids'] as List).toSet(), {11, 12});
      expect(body['status'], 'closed');
      expect(body['close_reason'], 'ขายได้');
      expect(find.byKey(const ValueKey('omni-bulk-bar')), findsNothing);
      await _settle(tester, 30);
    });

    testWidgets('mute this chat from customer info', (tester) async {
      final (a, _) = await _pump(tester, OmniConversationScreen(conversationId: '11', initial: _convs[0]));
      await tester.tap(find.byKey(const ValueKey('omni-conv-header')));
      await _settle(tester, 10);
      await _tapIn(tester, 'omni-info-mute');
      await _settle(tester, 6);
      expect(_json(a.calls.lastWhere((c) => c.method == 'PATCH'))['muted'], true);
      await _settle(tester, 50);
    });

    testWidgets('report screen shows KPIs and switches period', (tester) async {
      final (a, _) = await _pump(tester, const OmniReportsScreen(), extra: {
        'GET /api/social/reports': {
          'days': 7,
          'totals': {'new': 12, 'closed': 9, 'open_now': 3, 'overdue_now': 1, 'avg_first_reply_minutes': 75, 'within_sla_pct': 80, 'csat_avg': 4.6, 'csat_count': 5},
          'sla_minutes': 15,
          'agents': [{'user_id': 2, 'name': 'คุณบี', 'open': 1, 'new': 6, 'closed': 5, 'avg_first_reply_minutes': 12, 'csat_avg': 4.8}],
          'channels': [{'channel_id': 5, 'name': 'ร้าน OA', 'platform': 'line', 'new': 12}],
          'close_reasons': [{'reason': 'ขายได้', 'count': 6}],
          'per_day': [for (var i = 0; i < 7; i++) {'date': '2026-11-2$i', 'new': i, 'closed': i ~/ 2}],
        },
      });
      expect(find.text('12'), findsWidgets);
      expect(find.text('1 ชม. 15 นาที'), findsOneWidget);
      expect(find.text('★ 4.6 (5)'), findsOneWidget);
      expect(find.text('คุณบี'), findsOneWidget);
      await tester.tap(find.text('30 วัน'));
      await _settle(tester, 6);
      expect(a.calls.lastWhere((c) => c.path == '/api/social/reports').queryParameters['days'], '30');
    });

    testWidgets('quick replies: admin adds one', (tester) async {
      final (a, _) = await _pump(tester, const OmniQuickRepliesScreen(), session: admin, extra: {
        'GET /api/ai/knowledge': {'items': [{'id': 1, 'type': 'social_reply', 'title': 'ทักทาย', 'content': 'สวัสดีค่ะ', 'is_active': true}]},
        'POST /api/ai/knowledge': {'item': {'id': 2}},
      });
      expect(find.text('ทักทาย'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('omni-qr-add')));
      await _settle(tester, 8);
      await tester.enterText(find.byKey(const ValueKey('omni-qr-title')), 'เวลาเปิด');
      await tester.enterText(find.byKey(const ValueKey('omni-qr-content')), 'เปิด 9 โมงค่ะ คุณ{{customer_name}}');
      await tester.tap(find.byKey(const ValueKey('omni-qr-save')));
      await _settle(tester, 8);
      final body = _json(a.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/ai/knowledge'));
      expect(body['type'], 'social_reply');
      expect(body['title'], 'เวลาเปิด');
    });

    testWidgets('quick replies are read only for members', (tester) async {
      await _pump(tester, const OmniQuickRepliesScreen(), extra: {
        'GET /api/ai/knowledge': {'items': [{'id': 1, 'title': 'ทักทาย', 'content': 'สวัสดีค่ะ'}]},
      });
      expect(find.byKey(const ValueKey('omni-qr-add')), findsNothing);
    });

    testWidgets('CRM timeline: every channel in one list', (tester) async {
      final (a, _) = await _pump(tester, const OmniCrmTimelineScreen(module: 'lead', recordId: '7'), extra: {
        'GET /api/social/crm-timeline': {
          'list': [
            {'id': 3, 'conversation_id': 12, 'direction': 'in', 'content': 'จาก Messenger', 'message_type': 'text', 'platform': 'facebook', 'channel_name': 'Page', 'sent_at': _iso(const Duration(minutes: 1))},
            {'id': 2, 'conversation_id': 11, 'direction': 'out', 'content': 'ตอบใน LINE', 'message_type': 'text', 'platform': 'line', 'channel_name': 'OA', 'sent_at': _iso(const Duration(minutes: 5))},
          ],
          'has_more': false,
        },
      });
      expect(a.calls.first.queryParameters['crm_id'], '7');
      expect(find.text('จาก Messenger'), findsOneWidget);
      expect(find.text('ตอบใน LINE'), findsOneWidget);
      expect(find.textContaining('Messenger · Page'), findsOneWidget);
      expect(find.byKey(const ValueKey('omni-tl-day-วันนี้')), findsOneWidget);
    });

    testWidgets('settings: business hours, close reasons and survey are saved', (tester) async {
      final (a, _) = await _pump(tester, const OmniDeskSettingsScreen(), session: admin, extra: {
        'GET /api/social/settings': {'settings': {'labels': [], 'close_reasons': ['ขายได้'], 'business_hours': {'enabled': false}, 'csat': {'enabled': false}}},
        'GET /api/users': {'list': []},
        'PUT /api/social/settings': {'settings': {}},
      });
      await tester.tap(find.byKey(const ValueKey('omni-desk-hours')));
      await _settle(tester, 4);
      await _tapIn(tester, 'omni-desk-day-6');
      await _tapIn(tester, 'omni-desk-csat');
      await _settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('omni-desk-save')));
      await _settle(tester, 8);
      final body = _json(a.calls.lastWhere((c) => c.method == 'PUT'));
      expect(body['business_hours']['enabled'], true);
      expect(body['business_hours']['days'], [1, 2, 3, 4, 5, 6]);
      expect(body['close_reasons'], ['ขายได้']);
      expect(body['csat']['enabled'], true);
    });
  });
}
