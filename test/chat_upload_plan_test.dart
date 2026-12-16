import 'dart:typed_data';

import 'package:dio/dio.dart' show Headers;

import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/chat_format.dart';
import 'package:nextx_mobile/core/chat_upload_plan.dart';
import 'package:nextx_mobile/services/api_client.dart';
import 'package:nextx_mobile/services/api_exceptions.dart';
import 'package:nextx_mobile/widgets/nx_file_type_icon.dart';

import 'support/fake_api.dart';

Uint8List _b(int n, [int v = 1]) => Uint8List(n)..fillRange(0, n, v);

void main() {
  test('planChatUploads: same file once, empty files skipped', () {
    final p = planChatUploads([
      (bytes: _b(10), name: 'a.jpg'),
      (bytes: _b(10), name: 'a.jpg'),
      (bytes: _b(10), name: 'b.jpg'),
      (bytes: Uint8List(0), name: 'empty.txt'),
    ]);
    expect(p.files.map((f) => f.name), ['a.jpg', 'b.jpg']);
    expect(p.duplicates, 1);
    expect(p.empty, ['empty.txt']);
  });

  test('chatUploadRetryable: network / 5xx / 429 yes, 413 / 400 no', () {
    expect(chatUploadRetryable(ApiException(0, 'network')), isTrue);
    expect(chatUploadRetryable(ApiException(503, '')), isTrue);
    expect(chatUploadRetryable(ApiEnvelopeException(429, 'E', 'slow down')), isTrue);
    expect(chatUploadRetryable(ApiEnvelopeException(413, 'E', 'too big')), isFalse);
    expect(chatUploadRetryable(ApiException(400, '')), isFalse);
  });

  test('uniqueChatAttachments drops the same stored file', () {
    final list = uniqueChatAttachments([
      {'file_path': 'chat/1.jpg'},
      {'file_path': 'chat/1.jpg'},
      {'file_path': 'chat/2.jpg'},
      {'file_name': 'no path'},
    ]);
    expect(list.length, 3);
  });

  test('chatBytesFingerprint: stable for the same bytes, differs for others', () {
    expect(chatBytesFingerprint(_b(300000, 7)), chatBytesFingerprint(_b(300000, 7)));
    expect(chatBytesFingerprint(_b(300000, 7)), isNot(chatBytesFingerprint(_b(300000, 8))));
  });

  test('HEIC / TIFF are images, previewed through the server JPEG', () {
    expect(chatAttachmentKind('', 'IMG_1.HEIC'), 'image');
    expect(chatAttachmentKind('', 'scan.tiff'), 'image');
    expect(chatImageDecodable('IMG_1.HEIC'), isFalse);
    expect(chatImageDecodable('photo.jpg'), isTrue);
  });

  test('file type icon groups + labels', () {
    expect(nxFileType('ใบเสนอราคา.pdf'), 'pdf');
    expect(nxFileType('a.docx'), 'word');
    expect(nxFileType('a.xlsx'), 'excel');
    expect(nxFileType('a.zip'), 'archive');
    expect(nxFileType('x', 'video/mp4'), 'video');
    expect(nxFileTypeLabel('a.xlsx', null), 'ตาราง Excel');
    expect(nxFileTypeLabel('a.xlsx', null, thai: false), 'Excel sheet');
  });

  test('uploadChatFileChunked: 8 MB pieces at the server offsets, follows a 409, then completes', () async {
    const mb = 1 << 20;
    final bytes = Uint8List(20 * mb);
    final api = FakeNextxAdapter({
      'POST /api/chat/rooms/7/uploads': {'upload_id': 'u1', 'chunk_size': 8 * mb, 'offset': 0},
      'GET /api/chat/uploads/u1': {'offset': 8 * mb},
      'POST /api/chat/uploads/u1/complete': {'file_path': 'chat/big.bin', 'file_name': 'big.bin', 'file_size': 20 * mb},
    }, statusFor: <String, int>{});
    var conflict = true;
    api.onRequest = (o) {
      if (o.method == 'PUT') {
        final off = int.parse('${o.queryParameters['offset']}');
        final len = int.parse('${o.headers[Headers.contentLengthHeader]}');
        // the 2nd piece is refused once ("server has other bytes"): the client asks for the real offset
        if (off == 8 * mb && conflict) {
          conflict = false;
          api.errorsFor['PUT /api/chat/uploads/u1'] = {'error_code': 'OFFSET', 'message': 'offset', 'offset': 8 * mb};
          api.statusFor['PUT /api/chat/uploads/u1'] = 409;
        } else {
          api.errorsFor.remove('PUT /api/chat/uploads/u1');
          api.statusFor.remove('PUT /api/chat/uploads/u1');
          api.replies['PUT /api/chat/uploads/u1'] = {'offset': off + len};
        }
      }
    };
    final client = ApiClient()..debugSetHttpAdapter(api);
    final seen = <int>[];
    final r = await client.uploadChatFileChunked('7', bytes, 'big.bin', onProgress: (s, _) => seen.add(s));
    expect(r['file_path'], 'chat/big.bin');
    final puts = api.calls.where((c) => c.method == 'PUT').map((c) => '${c.queryParameters['offset']}').toList();
    expect(puts, ['0', '${8 * mb}', '${8 * mb}', '${16 * mb}']);
    expect(api.callKeys.last, 'POST /api/chat/uploads/u1/complete');
    expect(seen.last, 20 * mb);
  });
}
