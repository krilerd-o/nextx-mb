import 'package:flutter/material.dart';

import '../../../core/chat_upload_jobs.dart';
import '../../../core/i18n.dart';
import '../../../services/chat_upload_manager.dart';
import '../../../widgets/nx_file_type_icon.dart';
import '../../../widgets/nx_icons.dart';

String chatUploadBytes(num n) {
  if (n <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB'];
  var v = n.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v >= 10 || i == 0 ? 0 : 1)} ${units[i]}';
}

/// "2:05 left" from bytes left and speed (bytes / second); empty when unknown.
String chatUploadEta(int left, double speed) {
  if (speed <= 1 || left <= 0) return '';
  final s = (left / speed).ceil();
  if (s < 60) return '${s}s';
  if (s < 3600) return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  return '${s ~/ 3600}h ${(s % 3600) ~/ 60}m';
}

/// Files going up to this room / thread, above the composer (like the web upload chips): each with
/// its icon, name, progress, % · speed · time left, and pause / resume / retry / remove; the job
/// header shows the total and pause-all / cancel. Everything keeps going after leaving the room.
class ChatUploadTray extends StatelessWidget {
  const ChatUploadTray({super.key, required this.roomId, this.threadId, ChatUploadManager? manager}) : _manager = manager;

  final String roomId;
  final String? threadId;
  final ChatUploadManager? _manager;

  @override
  Widget build(BuildContext context) {
    final m = _manager ?? ChatUploadManager.instance;
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        final jobs = [for (final j in m.jobsFor(roomId, threadId)) if (!j.sending) j];
        if (jobs.isEmpty) return const SizedBox.shrink();
        return ConstrainedBox(
          key: const ValueKey('chat-upload-tray'),
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.34),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
            child: Column(children: [for (final j in jobs) _JobCard(job: j, manager: m)]),
          ),
        );
      },
    );
  }
}

class _JobCard extends StatelessWidget {
  const _JobCard({required this.job, required this.manager});

  final ChatUploadJob job;
  final ChatUploadManager manager;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final active = job.items.any((i) => i.status == ChatUploadStatus.uploading || i.status == ChatUploadStatus.queued);
    final stopped = job.items.any((i) => i.status == ChatUploadStatus.paused || (i.status == ChatUploadStatus.error && i.retryable && i.file.available));
    final errors = job.items.where((i) => i.status == ChatUploadStatus.error).length;
    final pct = (job.progress * 100).floor();
    final going = job.remaining - errors;
    final head = going > 0
        ? (active ? '${tr('ส่ง')} $going ${tr('ไฟล์')} · $pct%' : '${tr('หยุดไว้')} · $pct%')
        : errors == 0
            ? '${tr('กำลังส่งข้อความ')}…'
            : '';
    final failed = errors > 0 ? '${head.isEmpty ? '' : ' · '}${tr('ไม่สำเร็จ')} $errors' : '';
    return Container(
      key: ValueKey('chat-upload-job-${job.key}'),
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: errors > 0 ? cs.error.withValues(alpha: .45) : cs.outlineVariant.withValues(alpha: .6)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
          child: Row(children: [
            Icon(errors > 0 ? NxI.warning : NxI.cloud, size: 16, color: errors > 0 ? cs.error : cs.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text.rich(
                TextSpan(text: head, children: [if (failed.isNotEmpty) TextSpan(text: failed, style: TextStyle(color: cs.error))]),
                key: const ValueKey('chat-upload-head'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.labelLarge?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            if (active)
              TextButton(
                key: const ValueKey('chat-upload-pause-all'),
                onPressed: () => manager.pauseAll(job),
                child: Text(tr('หยุดทั้งหมด')),
              )
            else if (stopped)
              TextButton(
                key: const ValueKey('chat-upload-resume-all'),
                onPressed: () => manager.resumeAll(job),
                child: Text(errors > 0 ? tr('ลองใหม่ทั้งหมด') : tr('ต่อทั้งหมด')),
              ),
            IconButton(
              key: const ValueKey('chat-upload-cancel'),
              tooltip: tr('ยกเลิกการส่ง'),
              visualDensity: VisualDensity.compact,
              icon: Icon(NxI.x, size: 18, color: cs.onSurfaceVariant),
              onPressed: () => _confirmCancel(context),
            ),
          ]),
        ),
        if (job.text.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('“${job.text.trim()}”', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ),
          ),
        for (final i in job.items) _ItemRow(item: i, manager: manager),
        const SizedBox(height: 4),
      ]),
    );
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('ยกเลิกการส่งไฟล์?')),
        content: Text(tr('ไฟล์ชุดนี้และข้อความจะไม่ถูกส่ง')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('ส่งต่อ'))),
          FilledButton(key: const ValueKey('chat-upload-cancel-ok'), onPressed: () => Navigator.pop(c, true), child: Text(tr('ยกเลิกการส่ง'))),
        ],
      ),
    );
    if (ok == true) await manager.cancel(job);
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item, required this.manager});

  final ChatUploadItem item;
  final ChatUploadManager manager;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final pct = (item.progress * 100).floor();
    final sub = switch (item.status) {
      ChatUploadStatus.done => '${tr('ขึ้นแล้ว')} · ${chatUploadBytes(item.size)}',
      ChatUploadStatus.queued => '${tr('รอคิว')} · ${chatUploadBytes(item.size)}',
      ChatUploadStatus.paused => '${tr('หยุดไว้')} · $pct% · ${chatUploadBytes(item.sent)} / ${chatUploadBytes(item.size)}',
      ChatUploadStatus.error => item.error ?? tr('อัปโหลดไม่สำเร็จ'),
      ChatUploadStatus.uploading => [
          '$pct%',
          if (item.speed > 1) '${chatUploadBytes(item.speed)}/s',
          if (chatUploadEta(item.size - item.sent, item.speed).isNotEmpty) '${tr('เหลือ')} ${chatUploadEta(item.size - item.sent, item.speed)}',
          '${chatUploadBytes(item.sent)} / ${chatUploadBytes(item.size)}',
        ].join(' · '),
    };
    final color = item.status == ChatUploadStatus.error ? cs.error : cs.primary;
    return Padding(
      key: ValueKey('chat-upload-item-${item.id}'),
      padding: const EdgeInsets.fromLTRB(10, 3, 4, 3),
      child: Row(children: [
        NxFileTypeIcon(name: item.name, size: 30),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
            const SizedBox(height: 3),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: item.status == ChatUploadStatus.queued ? 0 : item.progress,
                minHeight: 4,
                color: item.status == ChatUploadStatus.paused ? cs.outline : color,
                backgroundColor: cs.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 2),
            Text(sub,
                key: ValueKey('chat-upload-sub-${item.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.labelSmall?.copyWith(color: item.status == ChatUploadStatus.error ? cs.error : cs.onSurfaceVariant)),
          ]),
        ),
        if (item.status == ChatUploadStatus.done)
          Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Icon(NxI.checkCircle, size: 20, color: cs.primary))
        else if (item.status == ChatUploadStatus.uploading || item.status == ChatUploadStatus.queued)
          IconButton(
            key: ValueKey('chat-upload-pause-${item.id}'),
            tooltip: tr('หยุดชั่วคราว'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(NxI.pause, size: 18),
            onPressed: () => manager.pause(item),
          )
        else if (item.status == ChatUploadStatus.paused || (item.retryable && item.file.available))
          IconButton(
            key: ValueKey('chat-upload-resume-${item.id}'),
            tooltip: item.status == ChatUploadStatus.error ? tr('ลองใหม่') : tr('ส่งต่อ'),
            visualDensity: VisualDensity.compact,
            icon: Icon(item.status == ChatUploadStatus.error ? NxI.arrowsClockwise : NxI.play, size: 18, color: color),
            onPressed: () => manager.resume(item),
          ),
        if (item.status != ChatUploadStatus.done)
          IconButton(
            key: ValueKey('chat-upload-remove-${item.id}'),
            tooltip: tr('เอาไฟล์นี้ออก'),
            visualDensity: VisualDensity.compact,
            icon: Icon(NxI.x, size: 18, color: cs.onSurfaceVariant),
            onPressed: () => manager.remove(item),
          ),
      ]),
    );
  }
}
