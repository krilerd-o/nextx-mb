import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/chat_rules.dart';
import '../core/nx_network.dart';
import 'api_client.dart';
import 'offline_queue.dart';
import 'realtime_service.dart';

/// Chat messages on their way out (optimistic send). Each item has a `client_msg_id`, so a retry
/// after a lost answer is not posted twice (the server returns the original message).
///
/// Network trouble keeps the item queued (kept on the device) and it is sent again when the
/// phone is back online or the socket reconnects; a server refusal marks it failed until the
/// user retries or deletes it.
class ChatOutbox extends ChangeNotifier {
  ChatOutbox._();
  static final ChatOutbox instance = ChatOutbox._();

  @visibleForTesting
  ChatOutbox.forTest();

  final _store = OfflineQueue('chat_outbox_v1');
  final List<Map<String, dynamic>> _items = [];
  final _sent = StreamController<({String clientMsgId, Map<String, dynamic> message})>.broadcast();
  ApiClient? _api;
  bool _loaded = false;
  bool _flushing = false;
  StreamSubscription<RealtimeEvent>? _socketSub;

  List<Map<String, dynamic>> get items => List.unmodifiable(_items);

  /// Tests start from an empty outbox.
  @visibleForTesting
  void resetForTest() {
    _items.clear();
    _loaded = false;
    _flushing = false;
  }

  /// A queued message reached the server (`message` is the server's copy).
  Stream<({String clientMsgId, Map<String, dynamic> message})> get sent => _sent.stream;

  /// Use [api] for sending; resend when the network or the socket comes back.
  Future<void> attach(ApiClient api) async {
    final first = _api == null;
    _api = api;
    if (first) {
      NxNetwork.instance.online.addListener(_onNetwork);
      _socketSub = RealtimeService.instance.on(RealtimeService.connectedEvent).listen((_) => flush());
    }
    await _load();
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final saved = await _store.load();
      for (final i in saved) {
        if (_items.any((x) => x['client_msg_id'] == i['client_msg_id'])) continue;
        // Anything that was in flight when the app closed waits for the next flush.
        _items.add({...i, 'state': i['state'] == chatOutboxFailed ? chatOutboxFailed : chatOutboxQueued});
      }
      if (saved.isNotEmpty) notifyListeners();
    } catch (_) {}
  }

  void _onNetwork() {
    if (NxNetwork.instance.online.value) flush();
  }

  Future<void> _persist() async {
    try {
      await _store.save(_items);
    } catch (_) {}
  }

  List<Map<String, dynamic>> forRoom(String roomId, {String? threadRootId}) => chatOutboxFor(_items, roomId, threadRootId: threadRootId);

  /// Adds a message and sends it now. Returns the server copy, or null while it waits / failed.
  Future<Map<String, dynamic>?> enqueue(Map<String, dynamic> item) async {
    final full = {
      'client_msg_id': item['client_msg_id'] ?? newChatClientMsgId(),
      'created_at': DateTime.now().toUtc().toIso8601String(),
      ...item,
      'state': chatOutboxSending,
    };
    _items.add(full);
    notifyListeners();
    await _persist();
    return _send(full);
  }

  /// Sends a failed / queued item again.
  Future<Map<String, dynamic>?> retry(String clientMsgId) async {
    final i = _items.indexWhere((x) => x['client_msg_id'] == clientMsgId);
    if (i < 0) return null;
    _items[i] = {..._items[i], 'state': chatOutboxSending, 'error': null};
    notifyListeners();
    return _send(_items[i]);
  }

  Future<void> remove(String clientMsgId) async {
    _items.removeWhere((x) => x['client_msg_id'] == clientMsgId);
    notifyListeners();
    await _persist();
  }

  /// Sends every queued item, oldest first (stops at the first network error).
  Future<void> flush() async {
    if (_flushing || _api == null) return;
    _flushing = true;
    try {
      for (final i in [..._items]) {
        if (i['state'] != chatOutboxQueued) continue;
        final idx = _items.indexWhere((x) => x['client_msg_id'] == i['client_msg_id']);
        if (idx < 0) continue;
        _items[idx] = {..._items[idx], 'state': chatOutboxSending};
        notifyListeners();
        final out = await _send(_items[idx]);
        if (out == null && _items.any((x) => x['client_msg_id'] == i['client_msg_id'] && x['state'] == chatOutboxQueued)) break;
      }
    } finally {
      _flushing = false;
    }
  }

  Future<Map<String, dynamic>?> _send(Map<String, dynamic> item) async {
    final api = _api;
    final cid = '${item['client_msg_id']}';
    void setState(String state, {String? error, bool archived = false}) {
      final i = _items.indexWhere((x) => x['client_msg_id'] == cid);
      if (i < 0) return;
      _items[i] = {..._items[i], 'state': state, 'error': error, if (archived) 'archived': true};
      notifyListeners();
    }

    if (api == null) {
      setState(chatOutboxQueued);
      await _persist();
      return null;
    }
    try {
      final mentions = item['mention_user_ids'] is List ? (item['mention_user_ids'] as List).map((e) => int.tryParse('$e')).whereType<int>().toList() : null;
      final attachments = item['attachments'] is List ? (item['attachments'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : null;
      final sent = await api.postChatMessage(
        '${item['room_id']}',
        '${item['body'] ?? ''}',
        attachments: attachments,
        replyToId: item['reply_to_id']?.toString(),
        threadRootId: item['thread_root_id']?.toString(),
        mentionIds: mentions,
        clientMsgId: cid,
        alsoBroadcast: item['also_broadcast'] == true,
      );
      _items.removeWhere((x) => x['client_msg_id'] == cid);
      notifyListeners();
      await _persist();
      final msg = {'client_msg_id': cid, ...sent};
      if (!_sent.isClosed) _sent.add((clientMsgId: cid, message: msg));
      return msg;
    } catch (e) {
      if (chatIsNetworkError(e)) {
        setState(chatOutboxQueued);
      } else {
        final archived = e is ApiEnvelopeException && e.errorCode == 'CHAT_ROOM_ARCHIVED';
        setState(chatOutboxFailed, error: formatApiError(e), archived: archived);
      }
      await _persist();
      return null;
    }
  }

  @override
  void dispose() {
    NxNetwork.instance.online.removeListener(_onNetwork);
    _socketSub?.cancel();
    _sent.close();
    super.dispose();
  }
}
