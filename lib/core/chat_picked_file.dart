import 'dart:io';
import 'dart:typed_data';

/// A file picked to send in chat: in memory ([bytes] given) or on disk ([path] given).
///
/// Big files stay on disk and are read piece by piece while uploading ([readRange]), so a
/// 1–2 GB video never has to fit in the phone's memory. [bytes] reads a disk file on first use
/// (fine for photos and small files).
class ChatPickedFile {
  ChatPickedFile({Uint8List? bytes, required this.name, this.path, int? size})
      : assert(bytes != null || path != null),
        _bytes = bytes,
        size = size ?? bytes?.length ?? (path == null ? 0 : _lengthOf(path));

  final String name;

  /// File on the phone (picker / camera / recorder), or null for in-memory files.
  final String? path;

  /// Size in bytes (known without reading the file).
  final int size;

  Uint8List? _bytes;

  static int _lengthOf(String p) {
    try {
      return File(p).lengthSync();
    } catch (_) {
      return 0;
    }
  }

  /// The whole file (read from disk the first time for disk files).
  Uint8List get bytes => _bytes ??= File(path!).readAsBytesSync();

  bool get inMemory => _bytes != null;

  /// The file is still there (a disk file can be cleaned away by the system between app runs).
  bool get available => _bytes != null || (path != null && File(path!).existsSync());

  /// Bytes [start, end) — from memory, or read from disk without loading the rest.
  Future<Uint8List> readRange(int start, int end) async {
    final b = _bytes;
    if (b != null) return Uint8List.sublistView(b, start, end);
    final raf = await File(path!).open();
    try {
      await raf.setPosition(start);
      return await raf.read(end - start);
    } finally {
      await raf.close();
    }
  }
}
