import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nextx_mobile/core/app_config.dart';
import 'package:nextx_mobile/core/app_theme.dart';
import 'package:nextx_mobile/core/chat_picked_file.dart';
import 'package:nextx_mobile/core/chat_upload_jobs.dart';
import 'package:nextx_mobile/core/server_profile.dart';
import 'package:nextx_mobile/core/session_state.dart';
import 'package:nextx_mobile/screens/chat/chat_room_screen.dart';

import 'support/fake_api.dart';

final _room = <String, dynamic>{'id': 2, 'name': 'ทีมขาย', 'room_type': 'channel', 'member_count': 3, 'unread_count': 0};

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  testWidgets('files still uploading when the app closed go out the next time the room opens', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = (await tester.runAsync(() => Directory.systemTemp.createTemp('resume')))!;
    final kept = File('${dir.path}/site.pdf');
    await tester.runAsync(() => kept.writeAsBytes(Uint8List(4096)..fillRange(0, 4096, 9)));

    final adapter = FakeNextxAdapter({
      'GET /api/chat/rooms/2/messages': {'list': [], 'read_receipts': {}},
      'GET /api/chat/rooms/2/pins': {'list': []},
      'GET /api/chat/rooms/2/members': {'list': []},
      'POST /api/chat/rooms/2/read': {'ok': true},
      'POST /api/chat/rooms/2/upload': {'file_path': 'chat/site.pdf', 'file_name': 'site.pdf', 'file_size': 4096, 'mime_type': 'application/pdf'},
      'POST /api/chat/rooms/2/messages': {'id': 99, 'room_id': 2, 'user_id': 3, 'body': 'หน้างาน', 'created_at': DateTime.now().toUtc().toIso8601String()},
      'GET /api/chat/unfurl': {},
    });
    final config = AppConfig();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    config.debugOverrideSession(const SessionState(accessToken: 't', userId: '3', businessId: '1'));
    config.apiClient.debugSetHttpAdapter(adapter);
    config.debugSetServerInfo(MobileServerInfo(features: {'chat_v2', 'chat_v3'}));

    // the earlier run: photo 1 was already up, site.pdf was mid-upload, gone.mov was cleaned away
    final key = ChatUploadJobs.key(config.businessScope, '2', null);
    await tester.runAsync(() => ChatUploadJobs.save(
          key,
          ChatUploadJob(text: 'หน้างาน', files: [
            ChatPickedFile(path: kept.path, name: 'site.pdf'),
            ChatPickedFile(path: '${dir.path}/gone.mov', name: 'gone.mov', size: 10),
          ], done: [
            {'file_path': 'chat/1.jpg', 'file_name': '1.jpg', 'file_size': 10, 'mime_type': 'image/jpeg'},
          ]),
        ));

    await tester.pumpWidget(ChangeNotifierProvider.value(value: config, child: MaterialApp(theme: AppTheme.light, home: ChatRoomScreen(room: _room))));
    await _settle(tester);

    expect(adapter.calls.where((c) => c.method == 'POST' && c.path == '/api/chat/rooms/2/upload').length, 1);
    final post = adapter.calls.lastWhere((c) => c.method == 'POST' && c.path == '/api/chat/rooms/2/messages');
    final body = (post.data is String ? jsonDecode(post.data as String) : post.data) as Map;
    expect(body['body'], 'หน้างาน');
    expect((body['attachments'] as List).map((a) => a['file_path']), ['chat/1.jpg', 'chat/site.pdf']);
    // the job is finished: nothing left to resume
    expect(await tester.runAsync(() => ChatUploadJobs.load(key)), isNull);
    await tester.runAsync(() => dir.delete(recursive: true));
  });
}
