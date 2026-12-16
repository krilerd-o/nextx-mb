import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'chat_picked_file.dart';

/// One file of a send-files job.
enum ChatUploadStatus { queued, uploading, paused, error, done }

class ChatUploadItem {
  ChatUploadItem({required this.id, required this.file, this.status = ChatUploadStatus.queued, this.result, this.error, this.retryable = true, int? sent})
      : sent = sent ?? (status == ChatUploadStatus.done ? file.size : 0);

  final String id;
  final ChatPickedFile file;
  ChatUploadStatus status;

  /// Bytes the server has (progress).
  int sent;

  /// Bytes per second (smoothed) while uploading.
  double speed = 0;

  /// The stored file's attachment map once [ChatUploadStatus.done].
  Map<String, dynamic>? result;

  /// Why it failed (shown under the file).
  String? error;

  /// A failure worth trying again (network, server busy); false = "too big", "no rights", file gone …
  bool retryable;

  String get name => file.name;
  int get size => file.size;
  double get progress => size <= 0 ? 0 : (sent / size).clamp(0, 1).toDouble();
  bool get finished => status == ChatUploadStatus.done;

  /// Kept on the phone: disk files (and finished ones, by their result). In-memory files cannot
  /// outlive the app, so they are left out.
  Map<String, dynamic>? toJson() {
    if (status == ChatUploadStatus.done && result != null) {
      return {'id': id, 'name': name, 'size': size, 'status': 'done', 'result': result};
    }
    if (file.path == null) return null;
    return {'id': id, 'path': file.path, 'name': name, 'size': size, 'status': status == ChatUploadStatus.paused ? 'paused' : 'queued'};
  }

  static ChatUploadItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}';
    final name = '${raw['name'] ?? ''}';
    final size = raw['size'] is num ? (raw['size'] as num).toInt() : null;
    if (raw['status'] == 'done' && raw['result'] is Map) {
      return ChatUploadItem(
        id: id,
        file: _DoneFile(name: name, size: size ?? 0),
        status: ChatUploadStatus.done,
        result: Map<String, dynamic>.from(raw['result'] as Map),
      );
    }
    final path = raw['path'];
    if (path is! String || path.isEmpty) return null;
    return ChatUploadItem(
      id: id,
      file: ChatPickedFile(path: path, name: name, size: size),
      status: raw['status'] == 'paused' ? ChatUploadStatus.paused : ChatUploadStatus.queued,
    );
  }
}

/// A finished file restored from storage: only its name / size are needed (the bytes are on the server).
class _DoneFile extends ChatPickedFile {
  _DoneFile({required super.name, required int size}) : super(path: '', size: size);

  @override
  bool get available => true;
}

/// "Send these files with this text" to one room / thread. The message goes out once every file is
/// on the server; files can be paused, retried or removed meanwhile.
class ChatUploadJob {
  ChatUploadJob({
    required this.key,
    required this.scope,
    required this.roomId,
    this.threadId,
    this.roomName = '',
    this.text = '',
    String? body,
    this.mentionIds = const [],
    this.replyToId,
    this.alsoToChannel = false,
    this.sourceUi = 'community-chat',
    required this.items,
    DateTime? createdAt,
  }) : body = body ?? text,
        createdAt = createdAt ?? DateTime.now();

  final String key;
  final String scope;
  final String roomId;
  final String? threadId;
  final String roomName;
  /// What the sender typed (shown while sending).
  final String text;

  /// [text] with mentions encoded for the server.
  final String body;
  final List<int> mentionIds;
  final String? replyToId;
  final bool alsoToChannel;
  final String sourceUi;
  final List<ChatUploadItem> items;
  final DateTime createdAt;

  /// Being sent as a message (all files up).
  bool sending = false;

  /// The message could not be sent (kept in the room's outbox with "retry").
  String? sendError;

  int get totalBytes => items.fold(0, (a, i) => a + i.size);
  int get sentBytes => items.fold(0, (a, i) => a + (i.finished ? i.size : i.sent));
  double get progress => totalBytes <= 0 ? 0 : (sentBytes / totalBytes).clamp(0, 1).toDouble();
  bool get allDone => items.every((i) => i.finished);
  bool get hasErrors => items.any((i) => i.status == ChatUploadStatus.error);
  int get remaining => items.where((i) => !i.finished).length;

  /// Attachments in the order the files were picked.
  List<Map<String, dynamic>> get attachments => [
        for (final i in items)
          if (i.result != null) i.result!,
      ];

  Map<String, dynamic> toJson() => {
        'scope': scope,
        'room_id': roomId,
        'thread_id': threadId,
        'room_name': roomName,
        'text': text,
        'body': body,
        'mention_ids': mentionIds,
        'reply_to_id': replyToId,
        'also_to_channel': alsoToChannel,
        'source_ui': sourceUi,
        'items': [
          for (final i in items)
            if (i.toJson() != null) i.toJson(),
        ],
        'at': createdAt.millisecondsSinceEpoch,
      };

  static ChatUploadJob? fromJson(String key, Object? raw, {String? scope}) {
    if (raw is! Map) return null;
    // jobs saved by the older app had no room fields: they are in the key
    final fromKey = scope == null ? null : ChatUploadJobs.parseKey(key, scope);
    final items = <ChatUploadItem>[
      for (final x in (raw['items'] as List? ?? const []))
        if (ChatUploadItem.fromJson(x) != null) ChatUploadItem.fromJson(x)!,
    ];
    // older saved shape: {files:[{path,name,size}], done:[attachment]}
    for (final d in (raw['done'] as List? ?? const [])) {
      if (d is Map) {
        items.add(ChatUploadItem(
          id: 'd${items.length}',
          file: _DoneFile(name: '${d['file_name'] ?? ''}', size: d['file_size'] is num ? (d['file_size'] as num).toInt() : 0),
          status: ChatUploadStatus.done,
          result: Map<String, dynamic>.from(d),
        ));
      }
    }
    for (final f in (raw['files'] as List? ?? const [])) {
      if (f is Map && f['path'] is String && '${f['path']}'.isNotEmpty) {
        items.add(ChatUploadItem(
          id: 'f${items.length}',
          file: ChatPickedFile(path: f['path'] as String, name: '${f['name'] ?? ''}', size: f['size'] is num ? (f['size'] as num).toInt() : null),
        ));
      }
    }
    final at = raw['at'] is num ? DateTime.fromMillisecondsSinceEpoch((raw['at'] as num).toInt()) : null;
    return ChatUploadJob(
      key: key,
      scope: '${raw['scope'] ?? fromKey?.scope ?? ''}',
      roomId: '${raw['room_id'] ?? fromKey?.roomId ?? ''}',
      threadId: raw.containsKey('room_id')
          ? ((raw['thread_id'] ?? '').toString().isEmpty ? null : '${raw['thread_id']}')
          : fromKey?.threadId,
      roomName: '${raw['room_name'] ?? ''}',
      text: '${raw['text'] ?? ''}',
      body: raw['body'] is String ? raw['body'] as String : null,
      mentionIds: [for (final m in (raw['mention_ids'] as List? ?? const [])) if (int.tryParse('$m') != null) int.parse('$m')],
      replyToId: (raw['reply_to_id'] ?? '').toString().isEmpty ? null : '${raw['reply_to_id']}',
      alsoToChannel: raw['also_to_channel'] == true,
      sourceUi: '${raw['source_ui'] ?? 'community-chat'}',
      items: items,
      createdAt: at,
    );
  }
}

/// Saved jobs, keyed by business + room (+ thread). Jobs older than [maxAge] are dropped (the
/// server forgets unfinished uploads after 48 hours).
class ChatUploadJobs {
  ChatUploadJobs._();

  static const maxAge = Duration(hours: 48);
  static const _prefix = 'chat_upload_job_';

  static String key(String scope, String roomId, String? threadId) =>
      '$_prefix${scope}_$roomId${threadId == null || threadId.isEmpty ? '' : '_t$threadId'}';

  /// scope / room / thread back from a [key] of [scope] (`…_<scope>_<room>[_t<thread>][_j<n>]`).
  static ({String scope, String roomId, String? threadId})? parseKey(String key, String scope) {
    final head = '$_prefix${scope}_';
    if (!key.startsWith(head)) return null;
    final m = RegExp(r'^([^_]+)(?:_t([^_]+))?(?:_j\d+)?$').firstMatch(key.substring(head.length));
    if (m == null) return null;
    return (scope: scope, roomId: m.group(1)!, threadId: m.group(2));
  }

  static Future<void> save(ChatUploadJob job) async {
    try {
      final p = await SharedPreferences.getInstance();
      final json = job.toJson();
      if ((json['items'] as List).isEmpty) {
        await p.remove(job.key);
      } else {
        await p.setString(job.key, jsonEncode(json));
      }
    } catch (_) {}
  }

  static Future<void> clear(String key) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(key);
    } catch (_) {}
  }

  static Future<ChatUploadJob?> load(String key, {DateTime? now, String? scope}) async {
    try {
      final p = await SharedPreferences.getInstance();
      final s = p.getString(key);
      if (s == null) return null;
      final raw = jsonDecode(s);
      final at = raw is Map && raw['at'] is num ? DateTime.fromMillisecondsSinceEpoch((raw['at'] as num).toInt()) : null;
      if (at == null || (now ?? DateTime.now()).difference(at) > maxAge) {
        await p.remove(key);
        return null;
      }
      final job = ChatUploadJob.fromJson(key, raw, scope: scope);
      if (job == null || job.items.isEmpty) {
        await p.remove(key);
        return null;
      }
      return job;
    } catch (_) {
      return null;
    }
  }

  /// Every saved job of [scope] (all rooms), oldest first.
  static Future<List<ChatUploadJob>> loadAll(String scope, {DateTime? now}) async {
    try {
      final p = await SharedPreferences.getInstance();
      final out = <ChatUploadJob>[];
      for (final k in p.getKeys()) {
        if (!k.startsWith('$_prefix${scope}_')) continue;
        final j = await load(k, now: now, scope: scope);
        if (j != null) out.add(j);
      }
      out.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      return out;
    } catch (_) {
      return const [];
    }
  }
}
