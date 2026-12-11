// Chat file links when the server requires a file token (CHAT_FILE_AUTH_REQUIRED=1).
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/services/api_client.dart';

import 'support/fake_api.dart';

ApiClient _client(FakeNextxAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://moainext.moai-crm.com'));
  dio.httpClientAdapter = adapter;
  return ApiClient(dio: dio);
}

int _tokenCalls(FakeNextxAdapter a) => a.calls.where((c) => c.path == '/api/chat/file-token').length;

void main() {
  final exp = DateTime.now().add(const Duration(hours: 12)).toUtc().toIso8601String();

  test('required → /api/chat/upload?ft= first (encoded path), /uploads kept as fallback; one request', () async {
    final a = FakeNextxAdapter({
      'GET /api/chat/file-token': {'token': '3.123.ab+c', 'expires_at': exp, 'required': true},
    });
    final api = _client(a);
    await Future.wait([api.ensureChatFileToken(), api.ensureChatFileToken()]);
    await api.ensureChatFileToken();
    expect(_tokenCalls(a), 1);
    final urls = api.chatFileUrls('chat/3_1733900000000_ab.png');
    expect(urls.first, endsWith('/api/chat/upload/chat/3_1733900000000_ab.png?ft=3.123.ab%2Bc'));
    expect(urls.last, endsWith('/uploads/chat/3_1733900000000_ab.png'));
    expect(api.chatFileUrl('/uploads/chat/x y.pdf'), contains('/api/chat/upload/chat/x%20y.pdf?ft='));
    expect(api.chatFileUrls('boards/1/a.png').first, endsWith('/uploads/boards/1/a.png'), reason: 'not a chat file');
  });

  test('not required, or an older server without the route → links unchanged', () async {
    final off = _client(FakeNextxAdapter({
      'GET /api/chat/file-token': {'token': '3.1.x', 'expires_at': exp, 'required': false},
    }));
    await off.ensureChatFileToken();
    expect(off.chatFileUrls('chat/a.png').first, endsWith('/uploads/chat/a.png'));

    final old = _client(FakeNextxAdapter({}));
    await old.ensureChatFileToken();
    expect(old.chatFileUrls('chat/a.png').first, endsWith('/uploads/chat/a.png'));
  });

  test('a token about to expire is fetched again', () async {
    final soon = DateTime.now().add(const Duration(minutes: 20)).toUtc().toIso8601String();
    final a = FakeNextxAdapter({
      'GET /api/chat/file-token': {'token': '3.1.old', 'expires_at': soon, 'required': true},
    });
    final api = _client(a);
    await api.ensureChatFileToken();
    a.replies['GET /api/chat/file-token'] = {'token': '3.2.new', 'expires_at': exp, 'required': true};
    await api.ensureChatFileToken();
    expect(_tokenCalls(a), 2);
    expect(api.chatFileUrl('chat/a.png'), contains('ft=3.2.new'));
  });
}
