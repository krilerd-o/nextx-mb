// r115 — comment photos: delete rule (no empty comment) + upload to the record's own folder.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/screens/crm/entity_detail_parts.dart';
import 'package:nextx_mobile/services/api_client.dart';

String _key(Map<String, dynamic> a) => '${a['id'] ?? ''}|${a['url'] ?? ''}';

Map<String, dynamic> _att(String url) => {'url': url, 'name': url.split('/').last, 'mime': 'image/jpeg'};

Map<String, dynamic> _photo(Object commentId, String url) => {..._att(url), '_comment_id': '$commentId'};

class _Adapter implements HttpClientAdapter {
  _Adapter(this.replies);
  final Map<String, (int, Map<String, dynamic>)> replies;
  final calls = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final key = '${o.method.toUpperCase()} ${o.path}';
    calls.add(key);
    final (code, body) = replies[key] ?? (404, {'status': 'E', 'message': 'not found'});
    return ResponseBody.fromString(jsonEncode(body), code, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

ApiClient _client(_Adapter a) {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
  dio.httpClientAdapter = a;
  return ApiClient(dio: dio);
}

List<MultipartFile> _files() => [MultipartFile.fromBytes([1, 2, 3], filename: 'a.jpg')];

void main() {
  group('planCommentPhotoDelete', () {
    final comments = <Map<String, dynamic>>[
      {'id': 1, 'body': '', 'attachments': [_att('/u/a.jpg')]}, // photo only, no replies
      {'id': 2, 'body': '<p></p>', 'attachments': [_att('/u/b.jpg')]}, // photo only, has a reply
      {'id': 3, 'body': '<p>รูปหน้างาน</p>', 'attachments': [_att('/u/c.jpg')]}, // text + photo
      {'id': 4, 'body': '', 'attachments': [_att('/u/d.jpg'), _att('/u/e.jpg')]}, // two photos
      {'id': 5, 'body': 'ตอบกลับ', 'parent_id': 2},
    ];
    List<CommentPhotoDeleteStep> plan(List<Map<String, dynamic>> photos) =>
        planCommentPhotoDelete(comments, photos, removedNote: 'ลบรูปแล้ว', key: _key);

    test('photo-only comment with nothing left is deleted', () {
      final s = plan([_photo(1, '/u/a.jpg')]).single;
      expect(s.delete, isTrue);
      expect(s.commentId, 1);
    });

    test('photo-only comment with replies keeps the thread with a note', () {
      final s = plan([_photo(2, '/u/b.jpg')]).single;
      expect(s.delete, isFalse);
      expect(s.body, 'ลบรูปแล้ว');
      expect(s.keep, isEmpty);
    });

    test('comment with text keeps its text', () {
      final s = plan([_photo(3, '/u/c.jpg')]).single;
      expect(s.delete, isFalse);
      expect(s.body, '<p>รูปหน้างาน</p>');
      expect(s.keep, isEmpty);
    });

    test('removing one of two photos keeps the other', () {
      final s = plan([_photo(4, '/u/d.jpg')]).single;
      expect(s.delete, isFalse);
      expect(s.keep.map((a) => a['url']), ['/u/e.jpg']);
    });

    test('photos across comments → one step per comment; unknown comments skipped', () {
      final steps = plan([_photo(1, '/u/a.jpg'), _photo(4, '/u/d.jpg'), _photo(4, '/u/e.jpg'), _photo(99, '/u/z.jpg')]);
      expect(steps.map((s) => '${s.commentId}:${s.delete}'), ['1:true', '4:true']);
    });
  });

  group('uploadCommentAttachments', () {
    test('with a record → uploads to the record folder, no File Manager', () async {
      final a = _Adapter({
        'POST /api/entity/lead/1/upload': (
          200,
          {
            'status': 'S',
            'data': {
              'list': [
                {'name': 'a.jpg', 'path': 'business/1/entity/lead/1/x.jpg', 'url': '/uploads/business/1/entity/lead/1/x.jpg', 'mime': 'image/jpeg', 'size': 3},
              ],
            },
          },
        ),
      });
      final atts = await _client(a).uploadCommentAttachments(_files(), module: 'lead', recordId: '1');
      expect(a.calls, ['POST /api/entity/lead/1/upload']);
      expect(atts.single, {'url': '/uploads/business/1/entity/lead/1/x.jpg', 'name': 'a.jpg', 'mime': 'image/jpeg', 'size': 3});
    });

    test('url missing → built from path', () async {
      final a = _Adapter({
        'POST /api/entity/case/7/upload': (
          200,
          {
            'status': 'S',
            'data': {
              'list': [
                {'name': 'a.jpg', 'path': 'business/1/entity/case/7/x.jpg'},
              ],
            },
          },
        ),
      });
      final atts = await _client(a).uploadCommentAttachments(_files(), module: 'case', recordId: '7');
      expect(atts.single['url'], '/uploads/business/1/entity/case/7/x.jpg');
    });

    test('record route missing (old server) → falls back to File Manager', () async {
      final a = _Adapter({
        'POST /api/files/upload': (
          200,
          {
            'status': 'S',
            'data': {
              'list': [
                {'id': 5, 'file_name': 'a.jpg', 'storage_path': 'business/1/files/a.jpg', 'mime_type': 'image/jpeg', 'file_size': 3},
              ],
            },
          },
        ),
      });
      final atts = await _client(a).uploadCommentAttachments(_files(), module: 'lead', recordId: '1');
      expect(a.calls, ['POST /api/entity/lead/1/upload', 'POST /api/files/upload']);
      expect(atts.single['url'], '/uploads/business/1/files/a.jpg');
      expect(atts.single['file_id'], 5);
    });

    test('both fail → the record route error is thrown', () async {
      final a = _Adapter({
        'POST /api/entity/lead/1/upload': (403, {'status': 'E', 'message': 'ไม่มีสิทธิ์อัปโหลดไฟล์'}),
        'POST /api/files/upload': (403, {'status': 'E', 'message': 'ไม่มีสิทธิ์ใช้งาน File Manager'}),
      });
      await expectLater(
        _client(a).uploadCommentAttachments(_files(), module: 'lead', recordId: '1'),
        throwsA(predicate((e) => '$e'.contains('ไม่มีสิทธิ์อัปโหลดไฟล์'))),
      );
    });

    test('no record → File Manager as before', () async {
      final a = _Adapter({
        'POST /api/files/upload': (
          200,
          {
            'status': 'S',
            'data': {
              'list': [
                {'id': 1, 'file_name': 'a.jpg', 'storage_path': 'x/a.jpg'},
              ],
            },
          },
        ),
      });
      await _client(a).uploadCommentAttachments(_files());
      expect(a.calls, ['POST /api/files/upload']);
    });
  });
}
