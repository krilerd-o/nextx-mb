import '../services/api_exceptions.dart';
import 'chat_picked_file.dart';

/// Files bigger than this go up in resumable chunks (same as the web).
const chatChunkThreshold = 8 << 20;

/// Waits before trying a failed upload again.
const chatUploadBackoff = [Duration(seconds: 1), Duration(seconds: 3), Duration(seconds: 8)];

/// Picked files → what to upload: the same file picked twice (name + size) counts once,
/// empty files are skipped (they cannot be sent) and reported by name.
({List<ChatPickedFile> files, List<String> empty, int duplicates}) planChatUploads(
  List<ChatPickedFile> picked,
) {
  final seen = <String>{};
  final files = <ChatPickedFile>[];
  final empty = <String>[];
  var dup = 0;
  for (final f in picked) {
    if (f.size <= 0) {
      empty.add(f.name);
      continue;
    }
    if (!seen.add('${f.name}|${f.size}')) {
      dup++;
      continue;
    }
    files.add(f);
  }
  return (files: files, empty: empty, duplicates: dup);
}

/// Worth trying again: no connection, timeouts, rate limits and server errors (not "too big" etc.).
bool chatUploadRetryable(Object e) {
  final code = e is ApiEnvelopeException ? e.statusCode : (e is ApiException ? e.statusCode : -1);
  return code == 0 || code == 408 || code == 409 || code == 425 || code == 429 || code >= 500;
}

/// The server has no resumable upload route (an older backend answers 404): files the old single
/// upload accepts (≤ 50 MB) go up that way instead.
bool chatUploadFallbackToSingle(Object e, int size) {
  final code = e is ApiEnvelopeException ? e.statusCode : (e is ApiException ? e.statusCode : -1);
  return code == 404 && size <= 50 << 20;
}

/// Attachments of one message: the same stored file once (older messages can hold it twice).
List<Map<String, dynamic>> uniqueChatAttachments(List<Map<String, dynamic>> list) {
  final seen = <String>{};
  return [
    for (final a in list)
      if ((a['file_path']?.toString() ?? '').isEmpty || seen.add(a['file_path'].toString())) a,
  ];
}
