import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

/// One Socket.IO event from the NEXTX backend (`backend/src/socket/index.js`).
class RealtimeEvent {
  const RealtimeEvent(this.type, this.data);

  final String type;
  final Map<String, dynamic> data;

  /// `room_id` for chat events, when the server includes it.
  String? get roomId => data['room_id']?.toString();
}

/// Socket.IO arguments of one notebook audio frame — the only place that knows the key format.
///
/// Calls send `stt:audio (callId, bytes)` (two positional args). A notebook recording is not a call,
/// so its frames carry the recording in one object: `stt:audio ({recording_id, pcm})`, with `pcm`
/// sent as a binary attachment (socket.io keeps nested binary as binary).
Object notebookAudioArgs(String recordingId, Uint8List pcm) => {'recording_id': int.tryParse(recordingId) ?? recordingId, 'pcm': socketBytes(pcm)};

/// [bytes] as its own buffer. socket_io_client sends a binary attachment's whole `.buffer`, so a view
/// (e.g. a 4800-byte frame cut out of a bigger mic chunk by `rechunk`) would go out with the bytes around it.
Uint8List socketBytes(Uint8List bytes) =>
    bytes.offsetInBytes == 0 && bytes.lengthInBytes == bytes.buffer.lengthInBytes ? bytes : Uint8List.fromList(bytes);

class RealtimeService extends ChangeNotifier {
  RealtimeService._();
  static final RealtimeService instance = RealtimeService._();

  /// Server → client events forwarded to [events].
  static const forwardedEvents = [
    'notification',
    'new_message',
    'message_edited',
    'message_deleted',
    'message_reaction',
    'read_receipt',
    'user_typing',
    'user_stopped_typing',
    // Slack-style chat: room settings / list changes, other devices of mine, thread follows.
    'room_updated',
    'room_prefs',
    'sidebar_updated',
    'thread_follow',
    'read_state',
    'room_activity',
    'room_content_updated',
    'presence_updated',
    'calendar:activity_upsert',
    'mail:new',
    'mail:updated',
    'workspace:item_created',
    'workspace:item_updated',
    'workspace:item_deleted',
    'workspace:item_restored',
    'workspace:comment_added',
    'workspace:worklog_added',
    // calls (see services/call_service.dart)
    'rtc:ring',
    'rtc:ring_stop',
    'rtc:joined',
    'rtc:left',
    'rtc:declined',
    'rtc:updated',
    'rtc:media',
    'rtc:signal',
    'rtc:ended',
    // AI การสื่อสาร: คำบรรยายสด + สรุปหลังวางสาย (see services/calls/live_transcription.dart)
    'stt:segment',
    'stt:state',
    'stt:request',
    'stt:moved',
    'ai:call_summary_ready',
    // Same account on several devices (rooms user:<id>): remembered choice, summary status, edits, follow-up ticks.
    'ai:consent_choice',
    'ai:call_summary_status',
    'ai:call_segment_edited',
    'ai:summary_actions',
    // PDPA deletes (refresh / close the open summary) and background exports to every device of mine.
    'ai:call_data_deleted',
    'ai:summary_deleted',
    'ai:export_job',
    // ISAAC Notebook recordings (see services/notebook/notebook_recorder.dart): live captions come as
    // stt:segment / stt:state with `recording_id`; the summary note when processing is done.
    'ai:notebook_recording_ready',
    'ai:notebook_recording_status',
    // ไอแซคบันทึกประชุม (AI Minute Meeting): live translation, processing, rooms (captions / waiting room).
    'minute:segment_tr',
    'ai:minute_status',
    'ai:minute_ready',
    'ai:minute_translation',
    'minute:caption',
    'minute:caption_tr',
    'minute:room_admit',
    'minute:room_waiting',
    // Meeting workspace (notes / checklist / board / sketch), see services/minutes/minute_board_controller.dart.
    'minute:board',
    'minute:board_ink',
    'minute:board_presence',
  ];

  /// Synthetic event sent on every (re)connect.
  static const connectedEvent = '__connected';

  io.Socket? _socket;
  final _events = StreamController<RealtimeEvent>.broadcast();
  String? _currentRoomId;

  /// Every event, in order — unlike [lastNotification] nothing is dropped in a burst.
  Stream<RealtimeEvent> get events => _events.stream;

  Stream<RealtimeEvent> on(String type) => events.where((e) => e.type == type);

  Map<String, dynamic>? lastNotification;
  Map<String, dynamic>? lastChatMessage;
  bool connected = false;

  void connect({
    required String baseUrl,
    required String token,
    String? businessId,
  }) {
    disconnect();
    final origin = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final socket = io.io(
      origin,
      io.OptionBuilder()
          .setPath('/api/socket.io')
          .setTransports(['websocket', 'polling'])
          .setAuth({'token': token})
          .enableReconnection()
          .disableAutoConnect()
          .build(),
    );
    socket.onConnect((_) {
      connected = true;
      final bid = int.tryParse(businessId ?? '');
      if (bid != null) {
        socket.emit('calendar:join', {'business_id': bid});
      }
      // The server forgets room membership on reconnect.
      final room = _currentRoomId;
      if (room != null) socket.emit('join_room', room);
      notifyListeners();
      if (!_events.isClosed) _events.add(RealtimeEvent(connectedEvent, const {}));
    });
    socket.onDisconnect((_) {
      connected = false;
      notifyListeners();
    });
    for (final type in forwardedEvents) {
      socket.on(type, (data) => _dispatch(type, data));
    }
    _socket = socket;
    socket.connect();
  }

  @visibleForTesting
  void dispatchForTest(String type, dynamic data) => _dispatch(type, data);

  /// A change made on this device that other screens should see at once, as if the server had
  /// sent it (e.g. "mark unread" in a room → the room list badge).
  void emitLocal(String type, Map<String, dynamic> data) => _dispatch(type, data);

  void _dispatch(String type, dynamic data) {
    if (data is! Map) return;
    final map = Map<String, dynamic>.from(data);
    if (type == 'notification') lastNotification = map;
    if (type == 'new_message') lastChatMessage = map;
    if (!_events.isClosed) _events.add(RealtimeEvent(type, map));
    if (type == 'notification' || type == 'new_message') notifyListeners();
  }

  @visibleForTesting
  set currentChatRoomIdForTest(String? id) => _currentRoomId = id;

  void joinChatRoom(String roomId) {
    _currentRoomId = roomId;
    _socket?.emit('join_room', roomId);
  }

  void leaveChatRoom(String roomId) {
    if (_currentRoomId == roomId) _currentRoomId = null;
    _socket?.emit('leave_room', roomId);
  }

  /// Board room for `workspace:item_*` events (NEXTX `workspace:join`).
  void joinWorkspaceBoard(String boardId, {String? businessId}) {
    _socket?.emit('workspace:join', {
      'boardId': int.tryParse(boardId) ?? boardId,
      'businessId': int.tryParse(businessId ?? '') ?? 0,
      'viewType': 'board',
    });
  }

  void leaveWorkspaceBoard(String boardId, {String? businessId}) {
    _socket?.emit('workspace:leave', {
      'boardId': int.tryParse(boardId) ?? boardId,
      'businessId': int.tryParse(businessId ?? '') ?? 0,
    });
  }

  /// The chat room open on screen (no in-app banner / sound for its messages).
  String? get currentChatRoomId => _currentRoomId;

  /// Typing in a room, or in one thread of it ([threadRootId]).
  void typing(String roomId, {required bool active, String? threadRootId}) {
    _socket?.emit(active ? 'typing_start' : 'typing_stop', {
      'room_id': int.tryParse(roomId) ?? roomId,
      if (threadRootId != null) 'thread_root_id': int.tryParse(threadRootId) ?? threadRootId,
    });
  }

  void markRead(String roomId, String messageId) {
    _socket?.emit('mark_read', {
      'room_id': int.tryParse(roomId) ?? roomId,
      'message_id': int.tryParse(messageId) ?? messageId,
    });
  }

  /// Socket id of this connection (calls address peers by socket).
  String? get socketId => _socket?.id;

  void emit(String event, Map<String, dynamic> data) => _socket?.emit(event, data);

  /// Live captions audio: `stt:audio (callId, bytes)` as a binary frame. Dropped while offline (never queued).
  void emitAudio(String callId, Uint8List pcm) {
    final s = _socket;
    if (s == null || !connected) return;
    s.emit('stt:audio', [callId, socketBytes(pcm)]);
  }

  /// Notebook recording audio (`stt:audio` keyed by recording, see [notebookAudioArgs]). Dropped while offline.
  void emitNotebookAudio(String recordingId, Uint8List pcm) {
    final s = _socket;
    if (s == null || !connected) return;
    s.emit('stt:audio', notebookAudioArgs(recordingId, pcm));
  }

  /// AI Minute Meeting recording audio (`stt:audio {meeting_id, pcm}`). Dropped while offline.
  void emitMinuteAudio(String meetingId, Uint8List pcm) {
    final s = _socket;
    if (s == null || !connected) return;
    s.emit('stt:audio', {'meeting_id': int.tryParse(meetingId) ?? meetingId, 'pcm': socketBytes(pcm)});
  }

  /// AI Minute Meeting room: my microphone for live captions (`minute:room_audio`, after `minute:room_stt`).
  void emitRoomAudio(Uint8List pcm) {
    final s = _socket;
    if (s == null || !connected) return;
    s.emit('minute:room_audio', socketBytes(pcm));
  }

  /// Emit and wait for the server's acknowledgement (`{ok, ...}`); `{ok: false, error: 'timeout'}` after [timeout].
  Future<Map<String, dynamic>> emitAck(String event, Map<String, dynamic> data, {Duration timeout = const Duration(seconds: 10)}) {
    final socket = _socket;
    if (socket == null || !connected) return Future.value({'ok': false, 'error': 'no_socket'});
    final c = Completer<Map<String, dynamic>>();
    socket.emitWithAck(event, data, ack: (dynamic res) {
      if (c.isCompleted) return;
      final v = res is List && res.isNotEmpty ? res.first : res;
      c.complete(v is Map ? Map<String, dynamic>.from(v) : {'ok': false, 'error': 'server_error'});
    });
    return c.future.timeout(timeout, onTimeout: () => {'ok': false, 'error': 'timeout'});
  }

  void disconnect() {
    _socket?.dispose();
    _socket = null;
    connected = false;
  }
}
