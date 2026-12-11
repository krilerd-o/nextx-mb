// People picker in chat: asks the server for people the loaded list does not have.
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_rules.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_home_screen.dart';
import 'package:nextx_mobile/screens/chat/chat_sheets.dart';

import 'support/fake_api.dart';

const _loaded = [
  {'id': 2, 'first_name': '[QA]', 'last_name': 'Second', 'email1': 'b@x.co'},
  {'id': 3, 'first_name': '[QA]', 'last_name': 'Me', 'email1': 'me@x.co'},
  {'id': 4, 'first_name': '[QA]', 'last_name': 'Third', 'email1': 'c@x.co'},
];
const _far = {'id': 901, 'first_name': 'Wanchai', 'last_name': 'Farfield', 'email1': 'w@x.co'};

/// Like the backend: one word against first name, last name, email, username; at most 20.
List<Map<String, dynamic>> _server(String q, [List<Map<String, dynamic>> people = const [_far, ..._loaded]]) => [
      for (final u in people)
        if (['first_name', 'last_name', 'email1', 'user_name'].any((k) => '${u[k] ?? ''}'.toLowerCase().contains(q))) u,
    ].take(20).toList();

/// `GET /api/users`: the first 500 (no q) are [_loaded]; with `q` it searches like the backend.
FakeNextxAdapter _adapter([Map<String, Object?> extra = const {}]) {
  final a = FakeNextxAdapter({
    'GET /api/users': _loaded,
    'GET /api/chat/rooms': [
      {'id': 1, 'room_type': 'channel', 'name': '[QA] general', 'is_member': true},
    ],
    'GET /api/chat/sidebar': {'sections': [], 'collapsed_builtin': []},
    'GET /api/presence': {'presence': {}},
    'GET /api/chat/drafts': {'list': []},
    'POST /api/chat/rooms/mpim': {
      'id': 88,
      'room_type': 'mpim',
      'mpim_user_ids': [2, 901],
    },
    'GET /api/chat/rooms/88/messages': {'list': [], 'read_receipts': {}},
    ...extra,
  });
  a.onRequest = (o) {
    if (o.path != '/api/users') return;
    final q = '${o.queryParameters['q'] ?? ''}';
    a.replies['GET /api/users'] = q.isEmpty ? _loaded : _server(q);
  };
  return a;
}

List<String> _asked(FakeNextxAdapter a) => [
  for (final c in a.calls)
    if (c.path == '/api/users' && '${c.queryParameters['q'] ?? ''}'.isNotEmpty) '${c.queryParameters['q']}',
];

Future<AppConfig> _config(FakeNextxAdapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  final config = AppConfig();
  config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
  config.apiClient.debugSetHttpAdapter(adapter);
  return config;
}

Future<void> _settle(WidgetTester tester, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// The sheet alone; returns what it pops.
Future<List<Map<String, dynamic>>? Function()> _openSheet(WidgetTester tester, FakeNextxAdapter adapter, {required bool multi}) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final config = await _config(adapter);
  List<Map<String, dynamic>>? result;
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: config,
      child: MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('open'),
                onPressed: () async => result = await showChatUserPicker(context, multi: multi),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open')));
  await _settle(tester);
  return () => result;
}

void main() {
  group('people search rules', () {
    test('search words: no @, lower case, any order; #channel is not a person', () {
      expect(chatUserSearchWords('  @Wanchai  Farfield '), ['wanchai', 'farfield']);
      expect(chatUserSearchWords('#general'), isEmpty);
      expect(chatUserMatchesWords(_far, chatUserSearchWords('@wan')), isTrue);
      expect(chatUserMatchesWords(_far, chatUserSearchWords('farfield wan')), isTrue);
      expect(chatUserMatchesWords(_far, chatUserSearchWords('farfield zz')), isFalse);
      expect(chatUserMatchesWords({'id': 7, 'first_name': 'A', 'user_name': 'jdoe'}, ['jdoe']), isTrue);
    });
    test('chatRemoteUserQuery: last word of 2+ letters (the server searches one word)', () {
      expect(chatRemoteUserQuery('  @Wanchai '), 'wanchai');
      expect(chatRemoteUserQuery('somchai jaidee'), 'jaidee');
      expect(chatRemoteUserQuery('somchai j'), 'somchai');
      expect(chatRemoteUserQuery('@@som'), 'som');
      expect(chatRemoteUserQuery('#general'), '');
      expect(chatRemoteUserQuery('   '), '');
      expect(chatRemoteUserQuery('สมชาย ใจดี'), 'ใจดี');
    });
    test('chatShouldAskServerForUsers: 2+ letters and few local hits', () {
      expect(chatShouldAskServerForUsers('w', 0), isFalse);
      expect(chatShouldAskServerForUsers('wa', 0), isTrue);
      expect(chatShouldAskServerForUsers('wa', 4), isTrue);
      expect(chatShouldAskServerForUsers('wa', 5), isFalse);
    });
    test('chatMergeUsers: by id, first list wins, order kept', () {
      final a = [
        {'id': 1, 'n': 'a'},
        {'id': 2, 'n': 'b'},
      ];
      final out = chatMergeUsers(a, [
        {'id': '2', 'n': 'B'},
        {'id': 3, 'n': 'c'},
        {'n': 'no id'},
      ]);
      expect(out.map((u) => u['n']), ['a', 'b', 'c']);
      expect(
        identical(
          chatMergeUsers(a, [
            {'id': 1},
          ]),
          a,
        ),
        isTrue,
      );
    });
  });

  testWidgets('a person outside the loaded list is found on the server and can be picked', (tester) async {
    final adapter = _adapter();
    final result = await _openSheet(tester, adapter, multi: false);
    expect(find.byKey(const ValueKey('chat-user-901')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), '@Wanchai');
    await tester.pump(const Duration(milliseconds: 100));
    expect(_asked(adapter), isEmpty, reason: 'debounced');
    expect(find.byKey(const ValueKey('chat-user-searching')), findsOneWidget, reason: 'waiting, not "not found"');
    expect(find.byKey(const ValueKey('chat-user-empty')), findsNothing);
    await _settle(tester);
    expect(_asked(adapter), ['wanchai']);
    expect(find.byKey(const ValueKey('chat-user-901')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-user-3')), findsNothing, reason: 'me is never offered');
    await tester.tap(find.byKey(const ValueKey('chat-user-901')));
    await _settle(tester);
    expect(result()?.single['id'], 901);
  });

  testWidgets('enough local matches → no server call; the same word is asked once', (tester) async {
    final many = [
      for (var i = 10; i < 16; i++) {'id': i, 'first_name': 'QA$i', 'last_name': 'Team', 'email1': 'q$i@x.co'},
    ];
    final adapter = _adapter();
    adapter.onRequest = (o) {
      if (o.path == '/api/users') adapter.replies['GET /api/users'] = '${o.queryParameters['q'] ?? ''}'.isEmpty ? many : <Object>[];
    };
    await _openSheet(tester, adapter, multi: false);
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), 'qa');
    await _settle(tester);
    expect(_asked(adapter), isEmpty, reason: '6 local matches');
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), 'zz');
    await _settle(tester);
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), 'zzz');
    await _settle(tester);
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), 'zz');
    await _settle(tester);
    expect(_asked(adapter), ['zz', 'zzz']);
    expect(find.byKey(const ValueKey('chat-user-empty')), findsOneWidget);
  });

  testWidgets('server error: says so (not "not found"), keeps the loaded list, retry finds the person', (tester) async {
    final adapter = _adapter();
    var fail = true;
    adapter.onRequest = (o) {
      if (o.path != '/api/users') return;
      final q = '${o.queryParameters['q'] ?? ''}';
      if (q.isNotEmpty && fail) throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
      adapter.replies['GET /api/users'] = q.isEmpty ? _loaded : _server(q);
    };
    await _openSheet(tester, adapter, multi: false);
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), 'second');
    await _settle(tester);
    expect(find.byKey(const ValueKey('chat-user-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-user-searching')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), 'wanchai');
    await _settle(tester);
    expect(find.byKey(const ValueKey('chat-user-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-user-empty')), findsNothing);
    fail = false;
    await tester.tap(find.byKey(const ValueKey('chat-user-retry')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('chat-user-error')), findsNothing);
    expect(find.byKey(const ValueKey('chat-user-901')), findsOneWidget);
    expect(_asked(adapter), ['second', 'wanchai', 'wanchai']);
  });

  testWidgets('last name first, and a common first name narrowed by the last name', (tester) async {
    final many = [for (var i = 100; i < 140; i++) {'id': i, 'first_name': 'Somchai', 'last_name': 'Other$i', 'email1': 's$i@x.co'}];
    const jaidee = {'id': 950, 'first_name': 'Somchai', 'last_name': 'Jaidee', 'email1': 'sj@x.co'};
    final adapter = _adapter();
    adapter.onRequest = (o) {
      if (o.path != '/api/users') return;
      final q = '${o.queryParameters['q'] ?? ''}';
      adapter.replies['GET /api/users'] = q.isEmpty ? _loaded : _server(q, [...many, jaidee, _far]);
    };
    await _openSheet(tester, adapter, multi: false);
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), 'Farfield Wanchai');
    await _settle(tester);
    expect(find.byKey(const ValueKey('chat-user-901')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), 'somchai');
    await _settle(tester);
    expect(find.byKey(const ValueKey('chat-user-950')), findsNothing, reason: 'the server gives the first 20 Somchai only');
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), 'somchai jaidee');
    await _settle(tester);
    expect(find.byKey(const ValueKey('chat-user-950')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-user-101')), findsNothing, reason: 'every word must match');
    expect(_asked(adapter), ['wanchai', 'somchai', 'jaidee']);
  });

  testWidgets('group DM: a picked person stays picked when the search changes; server person in the mpim', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final adapter = _adapter();
    final config = await _config(adapter);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: config,
        child: MaterialApp(theme: AppTheme.light, home: const ChatHomeScreen()),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('chat-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-new-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-user-2')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('chat-user-search')), 'wanchai');
    await _settle(tester);
    expect(find.byKey(const ValueKey('chat-user-2')), findsNothing, reason: 'filtered out of view');
    await tester.tap(find.byKey(const ValueKey('chat-user-901')));
    await tester.pump();
    expect(find.text('ถัดไป (2 คน)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-user-next')));
    await _settle(tester, 12);
    final call = adapter.calls.lastWhere((c) => c.path == '/api/chat/rooms/mpim');
    final body = call.data is String ? jsonDecode(call.data as String) : call.data;
    expect((body as Map)['user_ids'], [2, 901]);
  });
}
