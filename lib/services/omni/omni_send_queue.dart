import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api_client.dart';

/// Omni Chat messages typed while offline (text and LINE stickers), kept on the phone until they
/// are sent — also after the app is closed. Sent in order per conversation when the network is back
/// ([AppConfig.flushOfflineQueue] and the open conversation). Only the account and business that
/// wrote a message send it.
class OmniSendQueue {
  OmniSendQueue._();
  static final instance = OmniSendQueue._();

  static const prefsKey = 'omni_send_queue_v1';

  /// How many messages wait (all conversations of this phone).
  final ValueNotifier<int> pending = ValueNotifier<int>(0);

  final _sent = StreamController<({String clientId, String conversationId, Map<String, dynamic> result})>.broadcast();

  /// One event per message that went out: the open conversation swaps its bubble.
  Stream<({String clientId, String conversationId, Map<String, dynamic> result})> get sent => _sent.stream;

  Future<int>? _flushing;

  Future<List<Map<String, dynamic>>> _read() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(prefsKey);
      if (raw == null || raw.isEmpty) return [];
      final v = jsonDecode(raw);
      return v is List ? [for (final e in v) if (e is Map) Map<String, dynamic>.from(e)] : [];
    } catch (_) {
      return [];
    }
  }

  Future<void> _write(List<Map<String, dynamic>> items) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(prefsKey, jsonEncode(items));
    pending.value = items.length;
  }

  /// [item]: `{client_id, conversation_id, user_id, business_id, content? | sticker:[pkg,id], reply_to?, sent_at}`.
  Future<void> add(Map<String, dynamic> item) async {
    final list = await _read();
    list.removeWhere((e) => e['client_id'] == item['client_id']);
    list.add(item);
    await _write(list);
  }

  Future<void> remove(String clientId) async {
    final list = await _read();
    list.removeWhere((e) => e['client_id'] == clientId);
    await _write(list);
  }

  /// Waiting messages of one conversation (shown as "รอส่ง" bubbles when it opens).
  Future<List<Map<String, dynamic>>> forConversation(String conversationId, {String? userId, String? businessId}) async => [
        for (final e in await _read())
          if ('${e['conversation_id']}' == conversationId && (userId == null || '${e['user_id']}' == userId) && (businessId == null || '${e['business_id']}' == businessId)) e,
      ];

  /// Sends what this account / business has waiting. One flush at a time; stops at the first
  /// network error (keeps the order). A message the server refuses (4xx) is dropped.
  Future<int> flush(ApiClient api, {required String? userId, required String? businessId}) {
    return _flushing ??= _flush(api, userId: userId, businessId: businessId).whenComplete(() => _flushing = null);
  }

  Future<int> _flush(ApiClient api, {required String? userId, required String? businessId}) async {
    var sent = 0;
    for (final item in await _read()) {
      if ('${item['user_id']}' != '$userId' || '${item['business_id']}' != '$businessId') continue;
      final cid = '${item['client_id']}';
      final conv = '${item['conversation_id']}';
      try {
        final sticker = item['sticker'];
        final res = sticker is List && sticker.length == 2
            ? await api.sendOmniMessage(conv, stickerPackageId: '${sticker[0]}', stickerId: '${sticker[1]}')
            : await api.sendOmniMessage(conv, content: '${item['content'] ?? ''}', replyToId: item['reply_to']?.toString());
        await remove(cid);
        sent++;
        _sent.add((clientId: cid, conversationId: conv, result: res));
      } on ApiException catch (e) {
        if (e.statusCode >= 400 && e.statusCode < 500) {
          await remove(cid);
          _sent.add((clientId: cid, conversationId: conv, result: {'error': e.userMessage}));
          continue;
        }
        break;
      } catch (_) {
        break; // still offline
      }
    }
    return sent;
  }

  @visibleForTesting
  Future<void> clearForTest() async => _write([]);
}
