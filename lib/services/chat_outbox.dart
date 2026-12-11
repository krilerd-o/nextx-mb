import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/nx_network.dart';
import 'api_client.dart';
import 'realtime_service.dart';

/// Chat messages on their way out, kept on the phone until the server has them: a message
/// typed offline (or when the app is closed mid-send) is sent again later with the same
/// `client_msg_id`, so the server never stores it twice.
///
/// Network trouble keeps an item queued: it goes out when the phone is back online, the
/// socket reconnects or its room is opened again. A server refusal marks it `refused`; it
/// stays (with retry / discard in the room) but is not resent on its own.
class ChatOutbox {
  ChatOutbox._();
  static final ChatOutbox instance = ChatOutbox._();

  @visibleForTesting
  ChatOutbox.forTest();

  static const storageKey = 'chat_outbox_v1';

  /// Fields kept on the phone (the room's local copy also has UI-only ones).
  static const _keep = {
    'client_msg_id', 'scope', 'room_id', 'thread_root_id', 'body', 'display', 'mention_ids', 'reply_to_id', //
    'attachments', 'also_to_channel', 'source_ui', 'queued_at', 'refused',
  };

  final _sent = StreamController<({String clientMsgId, String roomId, Map<String, dynamic> message})>.broadcast();
  final Set<String> _inFlight = {};
  ApiClient? _api;
  String? _scope;
  bool _listening = false;
  bool _flushing = false;

  /// A queued message reached the server (`message` is the server's copy).
  Stream<({String clientMsgId, String roomId, Map<String, dynamic> message})> get sent => _sent.stream;

  /// Network errors keep the message queued; anything else is a refusal.
  static bool isNetworkError(Object e) => (e is ApiException && e.statusCode == 0) || e is TimeoutException || '$e'.contains('SocketException');

  /// Send with [api] for account/business [scope]; resend when the network or socket comes back.
  void attach(ApiClient api, String scope) {
    final changed = _scope != scope;
    _api = api;
    _scope = scope;
    if (!_listening) {
      _listening = true;
      NxNetwork.instance.online.addListener(_onNetwork);
      RealtimeService.instance.on(RealtimeService.connectedEvent).listen((_) => flush());
    }
    if (changed) unawaited(flush());
  }

  void _onNetwork() {
    if (NxNetwork.instance.online.value) flush();
  }

  /// What is kept, loaded once; every change updates it at once and writes it through.
  List<Map<String, dynamic>>? _cache;

  Future<List<Map<String, dynamic>>> _items() async {
    if (_cache != null) return _cache!;
    final loaded = await _read();
    return _cache ??= loaded;
  }

  Future<List<Map<String, dynamic>>> _read() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(storageKey);
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw);
      return list is List ? [for (final e in list) if (e is Map) Map<String, dynamic>.from(e)] : [];
    } catch (_) {
      return [];
    }
  }

  Future<void> _write(List<Map<String, dynamic>> items) async {
    final json = items.isEmpty ? null : jsonEncode(items);
    try {
      final p = await SharedPreferences.getInstance();
      json == null ? await p.remove(storageKey) : await p.setString(storageKey, json);
    } catch (_) {}
  }

  /// Everything waiting (all accounts), oldest first.
  Future<List<Map<String, dynamic>>> all() async => List.of(await _items());

  /// Waiting messages of one room (or one thread) for [scope], oldest first.
  Future<List<Map<String, dynamic>>> forRoom(String scope, String roomId, {String? threadRootId}) async {
    final t = threadRootId ?? '';
    return [
      for (final i in await all())
        if (i['scope'] == scope && '${i['room_id']}' == roomId && '${i['thread_root_id'] ?? ''}' == t) i,
    ];
  }

  /// Keeps (or updates) a message by its `client_msg_id`.
  Future<void> save(Map<String, dynamic> item) async {
    final list = await _items();
    final cid = '${item['client_msg_id']}';
    final keep = {for (final e in item.entries) if (_keep.contains(e.key)) e.key: e.value};
    final i = list.indexWhere((x) => '${x['client_msg_id']}' == cid);
    if (i < 0) {
      list.add({...keep, 'queued_at': keep['queued_at'] ?? DateTime.now().toUtc().toIso8601String()});
    } else {
      list[i] = {...list[i], ...keep};
    }
    await _write(list);
  }

  Future<void> remove(String clientMsgId) async {
    final list = await _items();
    final before = list.length;
    list.removeWhere((x) => '${x['client_msg_id']}' == clientMsgId);
    if (list.length != before) await _write(list);
  }

  bool isSending(String clientMsgId) => _inFlight.contains(clientMsgId);

  /// Sends one kept message now. Returns the server copy; throws on failure (a refusal is
  /// remembered, a network error keeps it queued).
  Future<Map<String, dynamic>> send(ApiClient api, Map<String, dynamic> item) async {
    final cid = '${item['client_msg_id']}';
    _inFlight.add(cid);
    try {
      final atts = item['attachments'] is List ? [for (final a in item['attachments'] as List) if (a is Map) Map<String, dynamic>.from(a)] : const <Map<String, dynamic>>[];
      final mentions = item['mention_ids'] is List ? [for (final x in item['mention_ids'] as List) if (int.tryParse('$x') != null) int.parse('$x')] : null;
      final sent = await api.postChatMessage(
        '${item['room_id']}',
        '${item['body'] ?? ''}',
        attachments: atts.isEmpty ? null : atts,
        replyToId: item['reply_to_id']?.toString(),
        threadRootId: (item['thread_root_id'] ?? '').toString().isEmpty ? null : '${item['thread_root_id']}',
        mentionIds: mentions,
        sourceUi: item['source_ui']?.toString() ?? 'community-chat',
        alsoToChannel: item['also_to_channel'] == true,
        clientMsgId: cid,
      );
      await remove(cid);
      if (!_sent.isClosed) _sent.add((clientMsgId: cid, roomId: '${item['room_id']}', message: sent));
      return sent;
    } catch (e) {
      if (!isNetworkError(e)) await save({...item, 'refused': true});
      rethrow;
    } finally {
      _inFlight.remove(cid);
    }
  }

  /// Sends every queued (not refused) message of the attached account, oldest first;
  /// stops at the first network error.
  Future<void> flush() async {
    final api = _api;
    final scope = _scope;
    if (_flushing || api == null || scope == null) return;
    _flushing = true;
    try {
      for (final i in await all()) {
        if (i['scope'] != scope || i['refused'] == true || _inFlight.contains('${i['client_msg_id']}')) continue;
        try {
          await send(api, i);
        } catch (e) {
          if (isNetworkError(e)) break;
        }
      }
    } finally {
      _flushing = false;
    }
  }

  @visibleForTesting
  void resetForTest() {
    _cache = null;
    _api = null;
    _scope = null;
    _inFlight.clear();
    _flushing = false;
  }
}
