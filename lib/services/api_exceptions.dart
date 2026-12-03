import 'dart:async' show TimeoutException;

/// Parse MOAI NEXT API envelope: { status, messagestatus, data?, error_code?, message? }
class ApiException implements Exception {
  ApiException(this.statusCode, this.body);
  final int statusCode;
  final String body;

  String get userMessage {
    if (statusCode == 0) return 'เชื่อมต่อเซิร์ฟเวอร์ไม่ได้';
    if (statusCode == 401) return 'เซสชันหมดอายุ กรุณาเข้าสู่ระบบใหม่';
    // A plain-text / JSON body with a server message beats a generic line.
    final msg = _bodyMessage(body);
    if (msg != null) return msg;
    return switch (statusCode) {
      403 => 'คุณไม่มีสิทธิ์ทำรายการนี้',
      404 => 'ไม่พบข้อมูลนี้ — อาจถูกลบหรือย้ายไปแล้ว',
      408 || 504 => 'เซิร์ฟเวอร์ตอบช้า ลองใหม่อีกครั้ง',
      409 => 'ข้อมูลเปลี่ยนไปแล้ว — รีเฟรชแล้วลองใหม่',
      413 => 'ไฟล์ใหญ่เกินไป',
      429 => 'ใช้งานถี่เกินไป รอสักครู่แล้วลองใหม่',
      >= 500 => 'เซิร์ฟเวอร์ขัดข้องชั่วคราว ลองใหม่อีกครั้ง',
      _ => 'ทำรายการไม่สำเร็จ (รหัส $statusCode)',
    };
  }

  static String? _bodyMessage(String body) {
    final t = body.trim();
    if (t.isEmpty || t.startsWith('<')) return null; // HTML error pages (proxies)
    final m = RegExp(r'"message"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(t);
    final v = m?.group(1)?.trim();
    if (v == null || v.isEmpty || v.length > 200) return null;
    return v;
  }

  @override
  String toString() => 'ApiException($statusCode): $body';
}

class ApiEnvelopeException implements Exception {
  ApiEnvelopeException(this.statusCode, this.errorCode, this.message, {this.details});
  final int statusCode;
  final String errorCode;
  final String message;

  /// The envelope's `details` (e.g. `{kind, used, limit}` with `QUOTA_EXCEEDED`), when the server sent one.
  final Map<String, dynamic>? details;

  @override
  String toString() => '$errorCode: $message';
}

String formatApiError(Object e) {
  if (e is ApiEnvelopeException) return e.message;
  if (e is ApiException) return e.userMessage;
  if (e is TimeoutException) return 'หมดเวลารอ — ลองใหม่อีกครั้ง';
  if (e is FormatException) return 'ข้อมูลจากเซิร์ฟเวอร์ไม่ถูกต้อง';
  // `Exception('ข้อความ')` reads "Exception: ข้อความ" — show only the message.
  final text = e.toString().replaceFirst(RegExp(r'^(Exception|Error|StateError|Bad state): '), '').trim();
  return text.isEmpty ? 'เกิดข้อผิดพลาด ลองใหม่อีกครั้ง' : text;
}
