import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart' show Headers;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nextx_mobile/core/chat_picked_file.dart';
import 'package:nextx_mobile/core/chat_upload_jobs.dart';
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
      ChatPickedFile(bytes: _b(10), name: 'a.jpg'),
      ChatPickedFile(bytes: _b(10), name: 'a.jpg'),
      ChatPickedFile(bytes: _b(10), name: 'b.jpg'),
      ChatPickedFile(bytes: Uint8List(0), name: 'empty.txt'),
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

  test('older server without chunked uploads: ≤ 50 MB falls back to one piece', () {
    expect(chatUploadFallbackToSingle(ApiException(404, ''), 20 << 20), isTrue);
    expect(chatUploadFallbackToSingle(ApiEnvelopeException(404, 'E', 'nf'), 50 << 20), isTrue);
    expect(chatUploadFallbackToSingle(ApiException(404, ''), 60 << 20), isFalse);
    expect(chatUploadFallbackToSingle(ApiException(503, ''), 20 << 20), isFalse);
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
    final r = await client.uploadChatFileChunked('7', ChatPickedFile(bytes: bytes, name: 'big.bin'), onProgress: (s, _) => seen.add(s));
    expect(r['file_path'], 'chat/big.bin');
    final puts = api.calls.where((c) => c.method == 'PUT').map((c) => '${c.queryParameters['offset']}').toList();
    expect(puts, ['0', '${8 * mb}', '${8 * mb}', '${16 * mb}']);
    expect(api.callKeys.last, 'POST /api/chat/uploads/u1/complete');
    expect(seen.last, 20 * mb);
  });

  test('disk file: size without reading, ranges read from disk, same fingerprint as in memory', () async {
    final dir = await Directory.systemTemp.createTemp('pick');
    final data = Uint8List(300000);
    for (var i = 0; i < data.length; i++) {
      data[i] = (i * 31) & 0xff;
    }
    final f = File('${dir.path}/clip.mp4')..writeAsBytesSync(data);
    final disk = ChatPickedFile(path: f.path, name: 'clip.mp4');
    expect(disk.size, 300000);
    expect(disk.inMemory, isFalse);
    expect(await disk.readRange(1000, 1010), data.sublist(1000, 1010));
    expect(disk.inMemory, isFalse); // a range read does not load the file
    expect(await chatFileFingerprint(disk), chatBytesFingerprint(data));
    expect(disk.available, isTrue);
    f.deleteSync();
    expect(disk.available, isFalse);
    await dir.delete(recursive: true);
  });

  test('uploadChatFileChunked from a disk file sends every byte once, in order', () async {
    const mb = 1 << 20;
    final dir = await Directory.systemTemp.createTemp('pick');
    final f = File('${dir.path}/big.bin')..writeAsBytesSync(Uint8List(17 * mb)..fillRange(0, 17 * mb, 5));
    final api = FakeNextxAdapter({
      'POST /api/chat/rooms/7/uploads': {'upload_id': 'u2', 'chunk_size': 8 * mb, 'offset': 8 * mb}, // resumes
      'POST /api/chat/uploads/u2/complete': {'file_path': 'chat/big.bin'},
    }, statusFor: <String, int>{});
    final sizes = <int>[];
    api.onRequest = (o) {
      if (o.method == 'PUT') {
        final off = int.parse('${o.queryParameters['offset']}');
        final len = int.parse('${o.headers[Headers.contentLengthHeader]}');
        sizes.add(len);
        api.replies['PUT /api/chat/uploads/u2'] = {'offset': off + len};
      }
    };
    final client = ApiClient()..debugSetHttpAdapter(api);
    final r = await client.uploadChatFileChunked('7', ChatPickedFile(path: f.path, name: 'big.bin'));
    expect(r['file_path'], 'chat/big.bin');
    // the server already had 8 MB: only the rest goes up (8 MB + 1 MB)
    expect(sizes, [8 * mb, 1 * mb]);
    await dir.delete(recursive: true);
  });

  test('ChatUploadJobs: kept between app runs, disk files only, old jobs dropped', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('pick');
    final f = File('${dir.path}/a.mov')..writeAsBytesSync(_b(50));
    final key = '${ChatUploadJobs.key('srv_3|b1', '54', null)}_j1';
    expect(ChatUploadJobs.key('b1', '54', 't9'), 'chat_upload_job_b1_54_tt9');
    await ChatUploadJobs.save(ChatUploadJob(key: key, scope: 'srv_3|b1', roomId: '54', roomName: 'ทีมขาย', text: 'งานชิ้นที่ 2', body: 'งานชิ้นที่ 2', items: [
      ChatUploadItem(id: 'a', file: ChatPickedFile(path: f.path, name: 'a.mov'), status: ChatUploadStatus.paused),
      ChatUploadItem(id: 'b', file: ChatPickedFile(bytes: _b(3), name: 'voice.m4a')), // in memory: cannot outlive the app
      ChatUploadItem(id: 'c', file: ChatPickedFile(bytes: _b(10), name: '1.jpg'), status: ChatUploadStatus.done, result: {'file_path': 'chat/1.jpg', 'file_name': '1.jpg'}),
    ]));
    final job = await ChatUploadJobs.load(key);
    expect(job!.text, 'งานชิ้นที่ 2');
    expect(job.roomId, '54');
    expect(job.roomName, 'ทีมขาย');
    expect(job.items.map((x) => '${x.name}:${x.size}:${x.status.name}'), ['a.mov:50:paused', '1.jpg:10:done']);
    expect(job.attachments.single['file_path'], 'chat/1.jpg');
    expect((await ChatUploadJobs.loadAll('srv_3|b1')).single.key, key);
    expect(await ChatUploadJobs.loadAll('other'), isEmpty);
    // after 48 hours the server has forgotten the upload: the job is dropped
    expect(await ChatUploadJobs.load(key, now: DateTime.now().add(const Duration(hours: 49))), isNull);
    expect(await ChatUploadJobs.load(key), isNull);
    await dir.delete(recursive: true);
  });

  test('ChatUploadJobs: a job saved by the older app (files + done, room in the key) still loads', () async {
    final key = ChatUploadJobs.key('srv_3|b1', '54', '77');
    SharedPreferences.setMockInitialValues({
      key: jsonEncode({
        'text': 'เก่า',
        'files': [
          {'path': '/nowhere/x.pdf', 'name': 'x.pdf', 'size': 9},
        ],
        'done': [
          {'file_path': 'chat/1.jpg', 'file_name': '1.jpg', 'file_size': 4},
        ],
        'at': DateTime.now().millisecondsSinceEpoch,
      }),
    });
    final job = (await ChatUploadJobs.loadAll('srv_3|b1')).single;
    expect((job.scope, job.roomId, job.threadId, job.text, job.body), ('srv_3|b1', '54', '77', 'เก่า', 'เก่า'));
    expect(job.items.map((i) => '${i.name}:${i.status.name}'), ['1.jpg:done', 'x.pdf:queued']);
    expect(ChatUploadJobs.parseKey('${key}_j123', 'srv_3|b1'), (scope: 'srv_3|b1', roomId: '54', threadId: '77'));
  });
}
