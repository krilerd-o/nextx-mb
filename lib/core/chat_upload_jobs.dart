import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'chat_picked_file.dart';

/// A "send these files" job kept on the phone while it uploads, so closing the app (or the system
/// killing it) mid-upload does not lose the work: the next time the room opens, the job carries on
/// (big files continue from the bytes the server already has).
///
/// One job per room / thread: [text] is the caption, [files] the files still to upload (disk files
/// only — in-memory files cannot outlive the app), [done] the attachments already on the server.
class ChatUploadJob {
  ChatUploadJob({required this.text, required this.files, required this.done});

  final String text;
  final List<ChatPickedFile> files;
  final List<Map<String, dynamic>> done;

  Map<String, dynamic> toJson() => {
        'text': text,
        'files': [
          for (final f in files)
            if (f.path != null) {'path': f.path, 'name': f.name, 'size': f.size},
        ],
        'done': done,
        'at': DateTime.now().millisecondsSinceEpoch,
      };

  static ChatUploadJob? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final files = <ChatPickedFile>[];
    for (final f in (raw['files'] as List? ?? const [])) {
      if (f is! Map || f['path'] is! String || '${f['path']}'.isEmpty) continue;
      files.add(ChatPickedFile(
        path: f['path'] as String,
        name: '${f['name'] ?? ''}',
        size: f['size'] is num ? (f['size'] as num).toInt() : null,
      ));
    }
    final done = <Map<String, dynamic>>[
      for (final d in (raw['done'] as List? ?? const []))
        if (d is Map) Map<String, dynamic>.from(d),
    ];
    return ChatUploadJob(text: '${raw['text'] ?? ''}', files: files, done: done);
  }

  bool get isEmpty => files.isEmpty && done.isEmpty;
}

/// Saved jobs, keyed by business + room (+ thread). Jobs older than [maxAge] are dropped (the
/// server forgets unfinished uploads after 48 hours).
class ChatUploadJobs {
  ChatUploadJobs._();

  static const maxAge = Duration(hours: 48);

  /// Keys whose job is running right now in this app run (the same job never runs twice).
  static final running = <String>{};

  static String key(String scope, String roomId, String? threadId) =>
      'chat_upload_job_${scope}_$roomId${threadId == null || threadId.isEmpty ? '' : '_t$threadId'}';

  static Future<void> save(String key, ChatUploadJob job) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (job.isEmpty) {
        await p.remove(key);
      } else {
        await p.setString(key, jsonEncode(job.toJson()));
      }
    } catch (_) {}
  }

  static Future<void> clear(String key) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(key);
    } catch (_) {}
  }

  static Future<ChatUploadJob?> load(String key, {DateTime? now}) async {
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
      final job = ChatUploadJob.fromJson(raw);
      if (job == null || job.isEmpty) {
        await p.remove(key);
        return null;
      }
      return job;
    } catch (_) {
      return null;
    }
  }
}
