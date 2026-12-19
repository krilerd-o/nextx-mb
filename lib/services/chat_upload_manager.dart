import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../core/chat_picked_file.dart';
import '../core/chat_upload_jobs.dart';
import '../core/chat_upload_plan.dart';
import '../core/i18n.dart';
import '../core/nx_network.dart';
import 'api_client.dart';
import 'chat_outbox.dart';

/// Uploads one file once (no retries): big files in resumable chunks read from disk (an older
/// server without them gets the file in one piece, up to its 50 MB), small ones in one request.
typedef ChatFileUploader = Future<Map<String, dynamic>> Function(
  ApiClient api,
  String roomId,
  ChatPickedFile file,
  void Function(int sent, int total) progress,
  CancelToken cancel,
);

Future<Map<String, dynamic>> uploadChatFileOnce(
  ApiClient api,
  String roomId,
  ChatPickedFile f,
  void Function(int sent, int total) progress,
  CancelToken cancel,
) async {
  if (f.size > chatChunkThreshold) {
    try {
      return await api.uploadChatFileChunked(roomId, f, onProgress: progress, cancel: cancel);
    } catch (e) {
      if (cancel.isCancelled || !chatUploadFallbackToSingle(e, f.size)) rethrow;
    }
  }
  final part = f.inMemory || f.path == null
      ? MultipartFile.fromBytes(f.bytes, filename: f.name)
      : await MultipartFile.fromFile(f.path!, filename: f.name);
  return api.uploadChatFile(
    roomId,
    part,
    cancel: cancel,
    onSendProgress: (s, t) => progress(s, t > 0 ? t : f.size),
  );
}

/// Keeps the app alive while files go up with the app in the background / the screen off:
/// Android a foreground service with a progress notification, iOS a background task.
abstract class ChatUploadKeepAlive {
  Future<void> update({required String title, required String body, required int percent});
  Future<void> stop();

  /// "Files sent" / "upload failed" while the app is in the background.
  Future<void> notify(String title, String body);
}

class PlatformChatUploadKeepAlive implements ChatUploadKeepAlive {
  static const _id = 7701;
  static const _doneId = 7702;
  static const _ios = MethodChannel('nx/bg_task');
  static const _details = AndroidNotificationDetails(
    'chat_uploads',
    'อัปโหลดไฟล์แชท',
    channelDescription: 'ความคืบหน้าการส่งไฟล์ในแชท',
    importance: Importance.low,
    priority: Priority.low,
    playSound: false,
    enableVibration: false,
    onlyAlertOnce: true,
    ongoing: true,
    showProgress: true,
    maxProgress: 100,
    icon: '@mipmap/ic_launcher',
  );

  bool _on = false;
  final _plugin = FlutterLocalNotificationsPlugin();

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<void> update({required String title, required String body, required int percent}) async {
    try {
      if (Platform.isAndroid) {
        await _android?.startForegroundService(
          _id,
          title,
          body,
          notificationDetails: AndroidNotificationDetails(
            _details.channelId,
            _details.channelName,
            channelDescription: _details.channelDescription,
            importance: _details.importance,
            priority: _details.priority,
            playSound: false,
            enableVibration: false,
            onlyAlertOnce: true,
            ongoing: true,
            showProgress: true,
            maxProgress: 100,
            progress: percent.clamp(0, 100),
            icon: _details.icon,
          ),
          foregroundServiceTypes: {AndroidServiceForegroundType.foregroundServiceTypeDataSync},
        );
      } else if (Platform.isIOS && !_on) {
        await _ios.invokeMethod<void>('begin');
      }
      _on = true;
    } catch (e) {
      debugPrint('[uploads] keep-alive: $e');
    }
  }

  @override
  Future<void> stop() async {
    if (!_on) return;
    _on = false;
    try {
      if (Platform.isAndroid) {
        await _android?.stopForegroundService();
      } else if (Platform.isIOS) {
        await _ios.invokeMethod<void>('end');
      }
    } catch (e) {
      debugPrint('[uploads] keep-alive stop: $e');
    }
  }

  @override
  Future<void> notify(String title, String body) async {
    try {
      await _plugin.show(
        _doneId,
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails('chat_uploads', 'อัปโหลดไฟล์แชท', importance: Importance.defaultImportance, icon: '@mipmap/ic_launcher'),
          iOS: DarwinNotificationDetails(),
        ),
      );
    } catch (e) {
      debugPrint('[uploads] notify: $e');
    }
  }
}

/// Sends a finished job's message with the room's own pending bubble (the room is open).
typedef ChatUploadDeliver = Future<void> Function(Map<String, dynamic> outboxItem);

/// All chat file uploads of the app, like the web upload manager: they carry on after leaving the
/// room, with the app in the background (Android foreground service / iOS background task) and after
/// the app is closed (jobs are kept on the phone, big files continue from the bytes the server has).
/// One file goes up at a time; each can be paused, resumed, retried or removed. When every file of a
/// job is up, its message goes out through [ChatOutbox] (kept until the server has it).
class ChatUploadManager extends ChangeNotifier {
  ChatUploadManager._();
  static final ChatUploadManager instance = ChatUploadManager._();

  ApiClient? _api;
  String? _scope;
  final List<ChatUploadJob> _jobs = [];
  final Map<ChatUploadItem, CancelToken> _tokens = {};
  final Map<String, ChatUploadDeliver> _deliverers = {};
  bool _running = false;
  bool _listening = false;
  Timer? _notifyTimer;
  DateTime _lastKeepAlive = DateTime.fromMillisecondsSinceEpoch(0);
  var _seq = 0;
  var _gen = 0;

  @visibleForTesting
  ChatFileUploader uploader = uploadChatFileOnce;

  @visibleForTesting
  ChatUploadKeepAlive keepAlive = PlatformChatUploadKeepAlive();

  /// Waits between automatic retries of one file.
  @visibleForTesting
  List<Duration> backoff = chatUploadBackoff;

  /// Whether the app is in the background (finish / fail notifications only then).
  @visibleForTesting
  bool Function() inBackground = () {
    final s = WidgetsBinding.instance.lifecycleState;
    return s != null && s != AppLifecycleState.resumed;
  };

  List<ChatUploadJob> get jobs => List.unmodifiable(_jobs);

  static String _roomKey(String roomId, String? threadId) => '$roomId|${threadId ?? ''}';

  /// Jobs of one room (or thread), oldest first.
  List<ChatUploadJob> jobsFor(String roomId, String? threadId) =>
      [for (final j in _jobs) if (j.roomId == roomId && (j.threadId ?? '') == (threadId ?? '')) j];

  /// Files still to go (queued / uploading / paused / failed) in the whole app.
  int get activeCount => _jobs.fold(0, (a, j) => a + j.remaining);
  bool get busy => _jobs.any((j) => j.items.any((i) => i.status == ChatUploadStatus.uploading || i.status == ChatUploadStatus.queued));

  /// Starts for the logged-in account: brings back jobs kept on the phone and carries on.
  Future<void> attach(ApiClient api, String scope) async {
    final same = identical(_api, api) && _scope == scope;
    _api = api;
    if (!same && _scope != null && _scope != scope) {
      // another business: its jobs wait on the phone until it is chosen again
      for (final t in _tokens.values) {
        t.cancel('scope');
      }
      _tokens.clear();
      _jobs.clear();
    }
    _scope = scope;
    if (!_listening) {
      _listening = true;
      NxNetwork.instance.online.addListener(_onNetwork);
    }
    if (!same) {
      final kept = await ChatUploadJobs.loadAll(scope);
      for (final j in kept) {
        if (_jobs.any((x) => x.key == j.key)) continue;
        for (final i in j.items) {
          if (!i.finished && !i.file.available) {
            i
              ..status = ChatUploadStatus.error
              ..retryable = false
              ..error = tr('ไฟล์ไม่อยู่ในเครื่องแล้ว');
          }
        }
        _jobs.add(j);
      }
      notifyListeners();
      for (final j in [..._jobs]) {
        if (j.allDone) await _finish(j);
      }
    }
    unawaited(_pump());
  }

  /// The open room sends finished jobs itself (so the message shows with its "sending" bubble).
  void attachRoom(String roomId, String? threadId, ChatUploadDeliver deliver) => _deliverers[_roomKey(roomId, threadId)] = deliver;

  void detachRoom(String roomId, String? threadId, ChatUploadDeliver deliver) {
    final k = _roomKey(roomId, threadId);
    if (identical(_deliverers[k], deliver)) _deliverers.remove(k);
  }

  /// Queues [files] to go to the room, then one message with [text] and all of them.
  Future<ChatUploadJob> enqueue({
    required String roomId,
    String? threadId,
    String roomName = '',
    required List<ChatPickedFile> files,
    String text = '',
    String? body,
    List<int> mentionIds = const [],
    String? replyToId,
    bool alsoToChannel = false,
    String sourceUi = 'community-chat',
  }) async {
    final scope = _scope ?? '';
    final now = DateTime.now();
    final key = '${ChatUploadJobs.key(scope, roomId, threadId)}_j${now.microsecondsSinceEpoch}';
    final job = ChatUploadJob(
      key: key,
      scope: scope,
      roomId: roomId,
      threadId: threadId,
      roomName: roomName,
      text: text,
      body: body,
      mentionIds: mentionIds,
      replyToId: replyToId,
      alsoToChannel: alsoToChannel,
      sourceUi: sourceUi,
      createdAt: now,
      items: [for (final f in files) ChatUploadItem(id: 'u${++_seq}', file: f)],
    );
    _jobs.add(job);
    notifyListeners();
    await ChatUploadJobs.save(job);
    unawaited(_pump());
    return job;
  }

  ChatUploadJob? _jobOf(ChatUploadItem item) {
    for (final j in _jobs) {
      if (j.items.contains(item)) return j;
    }
    return null;
  }

  /// Stops one file (a big one continues later from the bytes the server has).
  Future<void> pause(ChatUploadItem item) async {
    final job = _jobOf(item);
    if (job == null || item.finished) return;
    if (item.status != ChatUploadStatus.uploading && item.status != ChatUploadStatus.queued) return;
    item
      ..status = ChatUploadStatus.paused
      ..speed = 0;
    _tokens.remove(item)?.cancel('paused');
    notifyListeners();
    await ChatUploadJobs.save(job);
  }

  /// Carries on a paused or failed file.
  Future<void> resume(ChatUploadItem item) async {
    final job = _jobOf(item);
    if (job == null || item.finished || item.status == ChatUploadStatus.uploading) return;
    if (item.status == ChatUploadStatus.error && !item.file.available) return;
    item
      ..status = ChatUploadStatus.queued
      ..error = null
      ..retryable = true;
    notifyListeners();
    await ChatUploadJobs.save(job);
    unawaited(_pump());
  }

  /// Every paused / failed file of [job] again.
  Future<void> resumeAll(ChatUploadJob job) async {
    for (final i in [...job.items]) {
      if (i.status == ChatUploadStatus.paused || (i.status == ChatUploadStatus.error && i.retryable && i.file.available)) await resume(i);
    }
  }

  Future<void> pauseAll(ChatUploadJob job) async {
    for (final i in [...job.items]) {
      await pause(i);
    }
  }

  /// Takes one file out (the rest still go; the message goes without it).
  Future<void> remove(ChatUploadItem item) async {
    final job = _jobOf(item);
    if (job == null) return;
    _tokens.remove(item)?.cancel('removed');
    job.items.remove(item);
    if (job.items.isEmpty) {
      _jobs.remove(job);
      await ChatUploadJobs.clear(job.key);
    } else {
      await ChatUploadJobs.save(job);
    }
    notifyListeners();
    if (job.items.isNotEmpty && job.allDone) await _finish(job);
    _syncKeepAlive(force: true);
  }

  /// Drops the whole job: nothing is sent.
  Future<void> cancel(ChatUploadJob job) async {
    for (final i in job.items) {
      _tokens.remove(i)?.cancel('cancelled');
    }
    _jobs.remove(job);
    await ChatUploadJobs.clear(job.key);
    notifyListeners();
    _syncKeepAlive(force: true);
  }

  void _onNetwork() {
    if (!NxNetwork.instance.online.value) return;
    // back online: files that failed for lack of network carry on by themselves
    var any = false;
    for (final j in _jobs) {
      for (final i in j.items) {
        if (i.status == ChatUploadStatus.error && i.retryable && i.file.available) {
          i
            ..status = ChatUploadStatus.queued
            ..error = null;
          any = true;
        }
      }
    }
    if (any) {
      notifyListeners();
      unawaited(_pump());
    }
  }

  (ChatUploadJob, ChatUploadItem)? _next() {
    for (final j in _jobs) {
      if (j.sending) continue;
      for (final i in j.items) {
        if (i.status == ChatUploadStatus.queued) return (j, i);
      }
    }
    return null;
  }

  Future<void> _pump() async {
    if (_running || _api == null) return;
    _running = true;
    final gen = _gen;
    try {
      for (var n = _next(); n != null && gen == _gen; n = _next()) {
        await _run(n.$1, n.$2);
        if (gen != _gen) return;
        if (n.$1.allDone && _jobs.contains(n.$1)) await _finish(n.$1);
      }
    } finally {
      if (gen == _gen) {
        _running = false;
        _syncKeepAlive(force: true);
      }
    }
  }

  void _changed() {
    if (_notifyTimer?.isActive ?? false) return;
    _notifyTimer = Timer(const Duration(milliseconds: 200), () {
      notifyListeners();
      _syncKeepAlive();
    });
  }

  Future<void> _run(ChatUploadJob job, ChatUploadItem item) async {
    final api = _api!;
    item
      ..status = ChatUploadStatus.uploading
      ..error = null;
    notifyListeners();
    _syncKeepAlive(force: true);
    var lastAt = DateTime.now();
    var lastSent = item.sent;
    void progress(int sent, int total) {
      if (!identical(_tokens[item], null) && item.status == ChatUploadStatus.uploading) {
        final now = DateTime.now();
        final ms = now.difference(lastAt).inMilliseconds;
        if (ms >= 500) {
          final rate = (sent - lastSent) * 1000 / ms;
          if (rate >= 0) item.speed = item.speed == 0 ? rate : item.speed * 0.6 + rate * 0.4;
          lastAt = now;
          lastSent = sent;
        }
        item.sent = sent.clamp(0, item.size);
        _changed();
      }
    }

    for (var attempt = 0;; attempt++) {
      final token = CancelToken();
      _tokens[item] = token;
      try {
        final r = await uploader(api, job.roomId, item.file, progress, token);
        if (!identical(_tokens[item], token)) return; // paused / removed meanwhile
        _tokens.remove(item);
        item
          ..result = r
          ..status = ChatUploadStatus.done
          ..sent = item.size
          ..speed = 0;
        notifyListeners();
        await ChatUploadJobs.save(job);
        return;
      } catch (e) {
        if (!identical(_tokens[item], token) || token.isCancelled) return; // paused / removed
        final retry = chatUploadRetryable(e);
        final offline = !NxNetwork.instance.online.value;
        if (retry && !offline && attempt < backoff.length) {
          item.speed = 0;
          _changed();
          await Future<void>.delayed(backoff[attempt]);
          if (!identical(_tokens[item], token) || item.status != ChatUploadStatus.uploading) return;
          continue;
        }
        _tokens.remove(item);
        item
          ..status = ChatUploadStatus.error
          ..retryable = retry
          ..speed = 0
          ..error = offline ? tr('ไม่มีสัญญาณเน็ต — จะส่งต่อเมื่อกลับมาออนไลน์') : formatApiError(e);
        notifyListeners();
        await ChatUploadJobs.save(job);
        if (inBackground()) {
          unawaited(keepAlive.notify(tr('อัปโหลดไม่สำเร็จ'), '${item.name} — ${item.error}'));
        }
        return;
      }
    }
  }

  /// Every file is up: the message goes out (kept in the outbox until the server has it).
  Future<void> _finish(ChatUploadJob job) async {
    if (job.sending) return;
    job.sending = true;
    final atts = uniqueChatAttachments(job.attachments);
    final item = <String, dynamic>{
      'client_msg_id': 'mb-up-${job.createdAt.microsecondsSinceEpoch}-${job.roomId}',
      'scope': job.scope,
      'room_id': job.roomId,
      'thread_root_id': job.threadId,
      'body': job.body,
      'display': job.text,
      'mention_ids': job.mentionIds,
      'reply_to_id': job.replyToId,
      'attachments': atts,
      'also_to_channel': job.alsoToChannel,
      'source_ui': job.sourceUi,
    };
    await ChatOutbox.instance.save(item);
    _jobs.remove(job);
    await ChatUploadJobs.clear(job.key);
    notifyListeners();
    if (inBackground()) {
      final where = job.roomName.isEmpty ? '' : ' — ${job.roomName}';
      unawaited(keepAlive.notify(tr('ส่งไฟล์แล้ว'), '${atts.length} ${tr('ไฟล์')}$where'));
    }
    final deliver = _deliverers[_roomKey(job.roomId, job.threadId)];
    if (deliver != null) {
      await deliver(item);
      return;
    }
    final api = _api;
    if (api == null) return;
    try {
      await ChatOutbox.instance.send(api, item);
    } catch (_) {
      // kept in the outbox: it goes out when the network is back / the room is opened
    }
  }

  void _syncKeepAlive({bool force = false}) {
    final now = DateTime.now();
    if (!busy) {
      unawaited(keepAlive.stop());
      return;
    }
    if (!force && now.difference(_lastKeepAlive) < const Duration(milliseconds: 1500)) return;
    _lastKeepAlive = now;
    final total = _jobs.fold<int>(0, (a, j) => a + j.totalBytes);
    final sent = _jobs.fold<int>(0, (a, j) => a + j.sentBytes);
    final pct = total <= 0 ? 0 : (sent * 100 ~/ total);
    final left = activeCount;
    unawaited(keepAlive.update(
      title: tr('กำลังส่งไฟล์'),
      body: '$left ${tr('ไฟล์')} · $pct%',
      percent: pct,
    ));
  }

  @visibleForTesting
  void resetForTest() {
    _gen++;
    for (final t in _tokens.values) {
      t.cancel('reset');
    }
    _tokens.clear();
    _jobs.clear();
    _deliverers.clear();
    _api = null;
    _scope = null;
    _running = false;
    _notifyTimer?.cancel();
    uploader = uploadChatFileOnce;
    backoff = chatUploadBackoff;
    if (_listening) NxNetwork.instance.online.removeListener(_onNetwork);
    _listening = false;
  }
}
