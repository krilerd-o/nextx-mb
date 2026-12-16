import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/i18n.dart';
import '../../core/thai_time.dart';
import '../../core/workspace_models.dart';
import '../../widgets/app_bottom_sheet.dart';
import '../../widgets/comments/nx_comment_composer.dart' show NxMentionField, PickedCommentFile, pickCommentFiles, kCommentMaxFileBytes, kCommentMaxFiles;
import '../../widgets/comments/nx_comments_controller.dart';
import '../../widgets/fields/nx_field_chrome.dart';
import '../../widgets/nx_confirm_sheet.dart';
import '../../widgets/nx_hero_cta.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_status_stepper.dart';
import '../../widgets/nx_icon_button_style.dart';


/// Shared status confirm for a workspace item (task / epic / subtask):
/// current → new board status in the board's colours. True = go ahead.
Future<bool> confirmWsStatus(
  BuildContext context, {
  required Map<String, dynamic> item,
  required List<WsStatus> statuses,
  required String to,
}) async {
  final from = statuses.where((s) => s.id == '${item['status_id'] ?? ''}').firstOrNull;
  final target = statuses.where((s) => s.id == to).firstOrNull;
  if (target == null) return true;
  final ok = await showStatusChangeConfirm(
    context,
    recordTitle: wsTitle(item),
    from: from?.label,
    fromColor: from?.color,
    to: target.label,
    toColor: target.color,
    impact: target.isDone
        ? 'นับเป็นงานเสร็จ และแจ้งผู้ที่ติดตามงานนี้'
        : (target.isCancelled ? 'งานนี้จะถูกปิดโดยไม่นับว่าเสร็จ' : null),
    destructive: target.isCancelled,
  );
  return ok != null;
}

/// Orange of a current step in progress when the board gives the status no colour.
const kWsStageProgressOrange = Color(0xFFEA580C);

/// Status stepper: the board's statuses in order, the current one filled.
/// Tapping another step changes the status (with a haptic tick).
class WsStatusStepper extends StatelessWidget {
  const WsStatusStepper({super.key, required this.statuses, required this.current, this.onPick, this.busy = false});

  final List<WsStatus> statuses;
  final String? current;
  final ValueChanged<WsStatus>? onPick;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    // Current step (and an active ยกเลิก) in the colour set in the board's status
    // settings; passed steps green. With no board colour: initial blue, in
    // progress orange, done green, ยกเลิก red.
    final flow = [for (final s in statuses) if (!s.isCancelled) s];
    final hasInitial = flow.any((s) => s.isInitial);
    bool initial(WsStatus s) => hasInitial ? s.isInitial : (flow.isNotEmpty && flow.first.id == s.id);
    Color? colorOf(WsStatus s) {
      final c = s.boardColor;
      if (c != null) return c;
      if (s.isCancelled) return kNxStageCancelRed;
      if (s.isDone || initial(s) || (flow.isNotEmpty && flow.last.id == s.id)) return null;
      return kWsStageProgressOrange;
    }

    return NxStatusStepper(
      steps: [
        for (final s in statuses) NxStep(id: s.id, label: s.label, isDone: s.isDone, isCancel: s.isCancelled, color: colorOf(s)),
      ],
      current: statuses.indexWhere((s) => s.id == current),
      busy: busy,
      solid: true,
      stepKeyPrefix: 'ws-step-',
      doneKeyPrefix: 'ws-step-done-',
      onPick: onPick == null ? null : (i) => onPick!(statuses[i]),
    );
  }
}

/// Ring of spent / estimate with remaining time and the log + timer buttons.
class WsTimeCard extends StatelessWidget {
  const WsTimeCard({
    super.key,
    required this.spent,
    required this.estimate,
    required this.remaining,
    this.onLog,
    this.timer,
  });

  final int spent;
  final int? estimate;
  final int? remaining;
  final VoidCallback? onLog;
  final Widget? timer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final est = estimate ?? 0;
    final ratio = est > 0 ? spent / est : (spent > 0 ? 1.0 : 0.0);
    final over = est > 0 && spent > est;
    final color = over ? cs.error : const Color(0xFF10B981);
    final left = remaining ?? (est > 0 ? math.max(0, est - spent) : null);
    // One row: time spent (with a slim bar under it), the stopwatch and "ลงเวลา".
    return Container(
      key: const ValueKey('ws-time-card'),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Icon(NxI.timer, size: 20, color: cs.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(
                  TextSpan(children: [
                    TextSpan(text: formatMinutes(spent), style: const TextStyle(fontWeight: FontWeight.w800)),
                    if (est > 0) TextSpan(text: ' / ${formatMinutes(est)}', style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w500)),
                    if (left != null)
                      TextSpan(
                        text: '  ·  ${over ? tr('เกิน ${formatMinutes(spent - est)}') : tr('คงเหลือ ${formatMinutes(left)}')}',
                        style: TextStyle(fontSize: 12, color: over ? cs.error : cs.onSurfaceVariant, fontWeight: FontWeight.w500),
                      ),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: ratio.clamp(0, 1).toDouble()),
                  duration: const Duration(milliseconds: 700),
                  curve: Curves.easeOutCubic,
                  builder: (context, v, _) => ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(value: est > 0 || spent > 0 ? v : 0, minHeight: 4, color: color, backgroundColor: cs.outlineVariant.withValues(alpha: 0.4)),
                  ),
                ),
              ],
            ),
          ),
          if (timer != null) ...[const SizedBox(width: 4), timer!],
          if (onLog != null) ...[
            const SizedBox(width: 4),
            FilledButton.tonal(
              key: const ValueKey('ws-log-time'),
              onPressed: onLog,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 38), padding: const EdgeInsets.symmetric(horizontal: 14), visualDensity: VisualDensity.compact),
              child: Text(tr('ลงเวลา')),
            ),
          ],
        ],
      ),
    );
  }
}

class WsTaskTimer extends StatefulWidget {
  const WsTaskTimer({super.key, required this.prefsKey, required this.onStop, this.big = false});

  final String prefsKey;

  /// Large button for the task page's bottom bar (start = outlined, running = red with the clock).
  final bool big;

  /// Called with the elapsed minutes (≥ 1) when stopped.
  final ValueChanged<int> onStop;

  @override
  State<WsTaskTimer> createState() => _WsTaskTimerState();
}

class _WsTaskTimerState extends State<WsTaskTimer> {
  DateTime? _started;
  Timer? _tick;

  String get _key => 'ws_timer_${widget.prefsKey}';

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final ms = p.getInt(_key);
      if (ms != null && mounted) _run(DateTime.fromMillisecondsSinceEpoch(ms));
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _run(DateTime from) {
    setState(() => _started = from);
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _toggle() async {
    final p = await SharedPreferences.getInstance();
    HapticFeedback.mediumImpact();
    if (_started == null) {
      final now = DateTime.now();
      await p.setInt(_key, now.millisecondsSinceEpoch);
      _run(now);
      return;
    }
    final mins = math.max(1, (DateTime.now().difference(_started!).inSeconds / 60).round());
    await p.remove(_key);
    _tick?.cancel();
    setState(() => _started = null);
    widget.onStop(mins);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final running = _started != null;
    String two(int n) => n.toString().padLeft(2, '0');
    final d = running ? DateTime.now().difference(_started!) : Duration.zero;
    final label = running ? '${d.inHours > 0 ? '${d.inHours}:' : ''}${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}' : tr('จับเวลา');
    if (widget.big) {
      final style = ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size.fromHeight(50)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
        // Keep the app font (Thai); only size / weight / even-width digits change.
        textStyle: WidgetStatePropertyAll(
          Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      );
      return running
          ? FilledButton.icon(
              key: const ValueKey('ws-timer'),
              onPressed: _toggle,
              style: style.copyWith(backgroundColor: WidgetStatePropertyAll(cs.error), foregroundColor: WidgetStatePropertyAll(cs.onError)),
              icon: const Icon(NxI.stop, size: 18),
              label: Text('${tr('หยุด')} $label'),
            )
          : OutlinedButton.icon(
              key: const ValueKey('ws-timer'),
              onPressed: _toggle,
              style: style.copyWith(side: WidgetStatePropertyAll(BorderSide(color: cs.primary, width: 1.4))),
              icon: const Icon(NxI.play, size: 18),
              label: Text(tr('เริ่มจับเวลา')),
            );
    }
    return Padding(
      padding: EdgeInsets.zero,
      child: TextButton.icon(
        key: const ValueKey('ws-timer'),
        onPressed: _toggle,
        style: TextButton.styleFrom(foregroundColor: running ? cs.error : cs.primary, visualDensity: VisualDensity.compact),
        icon: Icon(running ? NxI.stop : NxI.play, size: 16),
        label: Text(label, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
      ),
    );
  }
}

/// Result of the log-time sheet.
/// ปุ่มเวลาด่วนในหน้าลงเวลา — ชุดเดียวกับเว็บ (TimeTrackingModal): 15m 30m 1h 2h 4h 8h 1d
const wsLogQuickPresets = <(int, String)>[
  (15, '15m'),
  (30, '30m'),
  (60, '1h'),
  (120, '2h'),
  (240, '4h'),
  (480, '8h'),
  (1440, '1d'),
];

class WsWorklogInput {
  const WsWorklogInput({required this.minutes, this.description, this.remaining, this.startedAt, this.statusId, this.updateComment = false});
  final int minutes;
  final String? description;
  final int? remaining;

  /// `YYYY-MM-DD HH:mm:00` in Thai time, like the web.
  final String? startedAt;

  /// "สถานะหลังลงเวลา" — set only when it differs from the item's status.
  final String? statusId;

  /// Edit: also rewrite the comment made with this worklog (web "อัปเดตคอมเมนต์ด้วย").
  final bool updateComment;
}

/// Log (or edit) time like the web's time window (`TimeTrackingModal`):
/// logged / remaining / estimate, time spent with quick chips, remaining worked out from
/// the time spent (until typed over), "สถานะหลังลงเวลา", when it started (+ "ตอนนี้"), and
/// the work description as a comment with @mentions and photos / files ([comment]; posted
/// by the caller after the worklog is saved). Editing offers "อัปเดตคอมเมนต์ด้วย".
Future<WsWorklogInput?> showWsLogTimeSheet(
  BuildContext context, {
  int? minutes,
  String? description,
  int? remaining,
  String? startedAt,
  bool edit = false,
  int? logged,
  int? estimate,
  List<WsStatus> statuses = const [],
  String? currentStatusId,
  String? lockedStatusId,
  NxCommentsController? comment,
  bool? hasComment,
  bool showCommentLink = true,
}) {
  return showAppBottomSheet<WsWorklogInput>(
    context: context,
    title: edit ? tr('แก้ไขการลงเวลา') : tr('ลงเวลาทำงาน'),
    child: _LogTimeBody(
      minutes: minutes,
      description: description,
      remaining: remaining,
      startedAt: startedAt,
      edit: edit,
      logged: logged,
      estimate: estimate,
      statuses: statuses,
      currentStatusId: currentStatusId,
      lockedStatusId: lockedStatusId,
      comment: comment,
      hasComment: hasComment,
      showCommentLink: showCommentLink,
    ),
  );
}

class _LogTimeBody extends StatefulWidget {
  const _LogTimeBody({
    this.minutes,
    this.description,
    this.remaining,
    this.startedAt,
    this.edit = false,
    this.logged,
    this.estimate,
    this.statuses = const [],
    this.currentStatusId,
    this.lockedStatusId,
    this.comment,
    this.hasComment,
    this.showCommentLink = true,
  });
  final int? minutes;
  final String? description;
  final int? remaining;
  final String? startedAt;
  final bool edit;
  final int? logged;
  final int? estimate;
  final List<WsStatus> statuses;
  final String? currentStatusId;
  final String? lockedStatusId;
  final NxCommentsController? comment;
  final bool? hasComment;
  final bool showCommentLink;

  @override
  State<_LogTimeBody> createState() => _LogTimeBodyState();
}

class _LogTimeBodyState extends State<_LogTimeBody> {
  late final _spent = TextEditingController(text: widget.minutes == null ? '' : formatMinutes(widget.minutes));
  late final _desc = TextEditingController(text: widget.description ?? '');
  late final _remain = TextEditingController(text: widget.remaining == null ? '' : formatMinutes(widget.remaining));
  late DateTime _when = parseThai(widget.startedAt) ?? thaiNow();
  late String? _status = widget.lockedStatusId ?? widget.currentStatusId;
  late bool _updateComment = widget.hasComment == true;
  String? _error;

  /// Remaining is worked out from the time spent until the user types their own.
  bool _remainTouched = false;

  bool get _showStatus => !widget.edit && widget.statuses.isNotEmpty;

  /// Starting point for "remaining": the item's remaining, else estimate − logged.
  int? get _remainBase {
    if (widget.edit) return null;
    if (widget.remaining != null) return widget.remaining;
    final est = widget.estimate ?? 0;
    if (est <= 0) return null;
    return math.max(0, est - (widget.logged ?? 0));
  }

  @override
  void initState() {
    super.initState();
    _autoRemain();
  }

  @override
  void dispose() {
    _spent.dispose();
    _desc.dispose();
    _remain.dispose();
    super.dispose();
  }

  void _autoRemain() {
    final base = _remainBase;
    if (_remainTouched || base == null) return;
    final spent = parseDuration(_spent.text) ?? 0;
    _remain.text = formatMinutes(math.max(0, base - spent));
  }

  /// ปุ่มเวลาด่วน — เหมือนเว็บ: กดแล้ว "ตั้งค่า" เป็นค่านั้น (ไม่บวกเพิ่ม)
  void _chip(int m) {
    HapticFeedback.selectionClick();
    setState(() {
      _spent.text = formatMinutes(m);
      _error = null;
      _autoRemain();
    });
  }

  Future<void> _pickWhen() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _when,
      firstDate: DateTime(_when.year - 2),
      lastDate: DateTime(_when.year + 1),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_when));
    setState(() => _when = DateTime(d.year, d.month, d.day, t?.hour ?? _when.hour, t?.minute ?? _when.minute));
  }

  void _submit() {
    final m = parseDuration(_spent.text);
    if (m == null) {
      HapticFeedback.heavyImpact();
      setState(() => _error = tr('รูปแบบเวลา เช่น 2h 30m, 90m, 1d'));
      return;
    }
    final c = widget.comment;
    if (c != null && c.hasUploading) {
      setState(() => _error = tr('รอให้อัปโหลดไฟล์เสร็จก่อน'));
      return;
    }
    final r = _remain.text.trim().isEmpty ? null : parseDuration(_remain.text);
    String two(int n) => n.toString().padLeft(2, '0');
    final w = _when;
    final desc = c != null ? c.text.text.trim() : _desc.text.trim();
    Navigator.pop(
      context,
      WsWorklogInput(
        minutes: m,
        description: desc,
        remaining: r,
        startedAt: '${w.year}-${two(w.month)}-${two(w.day)} ${two(w.hour)}:${two(w.minute)}:00',
        statusId: _showStatus && _status != null && _status != widget.currentStatusId ? _status : null,
        updateComment: widget.edit && widget.hasComment == true && _updateComment,
      ),
    );
  }

  /// "Started" and "remaining" are rarely changed — folded away under "ตัวเลือกเพิ่มเติม".
  bool _more = false;

  bool get _startedNow => thaiNow().difference(_when).inMinutes.abs() < 2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    String two(int n) => n.toString().padLeft(2, '0');
    final spentNow = parseDuration(_spent.text) ?? 0;
    final logged = widget.logged;
    final est = widget.estimate ?? 0;
    final whenText = _startedNow ? tr('ตอนนี้') : '${_when.day}/${_when.month} ${two(_when.hour)}:${two(_when.minute)}';
    final remainText = _remain.text.trim().isEmpty ? '—' : _remain.text.trim();
    Widget label(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(tr(t), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurfaceVariant)),
        );

    return SingleChildScrollView(
      // showAppBottomSheet already lifts the sheet above the keyboard.
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ① How long — one big field, quick amounts right under it.
          TextField(
            key: const ValueKey('ws-log-spent'),
            controller: _spent,
            autofocus: widget.minutes == null && widget.comment == null,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, color: cs.primary),
            decoration: InputDecoration(
              hintText: '0m',
              hintStyle: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, color: cs.outlineVariant),
              errorText: _error,
              errorMaxLines: 2,
              filled: true,
              fillColor: cs.primary.withValues(alpha: 0.06),
              contentPadding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: cs.primary, width: 1.5)),
            ),
            onChanged: (_) => setState(() {
              _error = null;
              _autoRemain();
            }),
          ),
          const SizedBox(height: 8),
          Row(children: [
            for (final (m, l) in wsLogQuickPresets)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Builder(builder: (context) {
                    final on = parseDuration(_spent.text) == m;
                    return InkWell(
                      key: ValueKey('ws-log-add-$m'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _chip(m),
                      child: Container(
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: on ? cs.primary.withValues(alpha: 0.12) : null,
                          border: Border.all(
                            color: on ? cs.primary : cs.outlineVariant.withValues(alpha: 0.8),
                            width: on ? 1.4 : 1,
                          ),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            l,
                            key: on ? ValueKey('ws-log-add-on-$m') : null,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: on ? cs.primary : null,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
          ]),
          if (!widget.edit && logged != null) ...[
            const SizedBox(height: 8),
            Text(
              key: const ValueKey('ws-log-summary'),
              est > 0
                  ? '${tr('รวมแล้ว')} ${formatMinutes(logged + spentNow)} / ${tr('ประมาณ')} ${formatMinutes(est)}'
                  : '${tr('รวมแล้ว')} ${formatMinutes(logged + spentNow)}',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium?.copyWith(
                color: est > 0 && logged + spentNow > est ? cs.error : cs.onSurfaceVariant,
              ),
            ),
          ],

          // ② Status after logging — tap a colour, no extra sheet.
          if (_showStatus) ...[
            const SizedBox(height: 18),
            label('สถานะหลังลงเวลา'),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final s in widget.statuses)
                () {
                  final on = s.id == _status;
                  final locked = widget.lockedStatusId != null && s.id != widget.lockedStatusId;
                  return Opacity(
                    opacity: locked ? 0.4 : 1,
                    child: InkWell(
                      key: ValueKey('ws-log-status-${s.id}'),
                      borderRadius: BorderRadius.circular(18),
                      onTap: locked || widget.lockedStatusId != null
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              setState(() => _status = s.id);
                            },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: on ? s.color : s.color.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (on) ...[const Icon(NxI.check, size: 14, color: Colors.white), const SizedBox(width: 4)],
                          Text(
                            s.label,
                            style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700, color: on ? Colors.white : s.color),
                          ),
                        ]),
                      ),
                    ),
                  );
                }(),
            ]),
          ],

          // ③ What was done — becomes a comment on the task.
          const SizedBox(height: 18),
          label('ทำอะไรไปบ้าง'),
          if (widget.comment != null)
            WsCommentBox(controller: widget.comment!)
          else ...[
            TextField(
              key: const ValueKey('ws-log-desc'),
              controller: _desc,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: tr('รายละเอียดงาน'),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
              ),
            ),
            if (widget.edit && widget.showCommentLink)
              CheckboxListTile(
                key: const ValueKey('ws-log-update-comment'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: widget.hasComment == true && _updateComment,
                onChanged: widget.hasComment == true ? (v) => setState(() => _updateComment = v ?? false) : null,
                title: Text(tr('อัปเดตคอมเมนต์ด้วย')),
                subtitle: widget.hasComment == true ? null : Text(tr('การลงเวลานี้ไม่มีคอมเมนต์ที่ผูกไว้'), style: theme.textTheme.bodySmall),
              ),
          ],

          // ④ Rarely changed: when it started, time remaining.
          const SizedBox(height: 10),
          InkWell(
            key: const ValueKey('ws-log-more'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _more = !_more),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
              child: Row(children: [
                Icon(NxI.slidersHorizontal, size: 16, color: cs.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _more ? tr('ตัวเลือกเพิ่มเติม') : '${tr('เริ่ม')}: $whenText${_remainBase != null || _remain.text.isNotEmpty ? ' · ${tr('คงเหลือ')} $remainText' : ''}',
                    style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
                AnimatedRotation(turns: _more ? 0.5 : 0, duration: const Duration(milliseconds: 180), child: Icon(NxI.caretDown, size: 16, color: cs.onSurfaceVariant)),
              ]),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            alignment: Alignment.topCenter,
            child: !_more
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(children: [
                      Row(children: [
                        Expanded(
                          child: NxOutlinedTapField(
                            label: 'เริ่มทำเมื่อ',
                            isEmpty: false,
                            prefixIcon: const Icon(NxI.calendarBlank, size: 20),
                            onTap: _pickWhen,
                            child: Text('${_when.day}/${_when.month}/${uiYear(_when.year)}  ${two(_when.hour)}:${two(_when.minute)}'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ActionChip(
                          key: const ValueKey('ws-log-now'),
                          avatar: const Icon(NxI.clock, size: 16),
                          label: Text(tr('ตอนนี้')),
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            setState(() => _when = thaiNow());
                          },
                        ),
                      ]),
                      const SizedBox(height: 10),
                      TextField(
                        key: const ValueKey('ws-log-remaining'),
                        controller: _remain,
                        decoration: InputDecoration(
                          labelText: tr('เวลาคงเหลือ'),
                          hintText: '2h',
                          prefixIcon: const Icon(NxI.timer, size: 20),
                          suffixText: _remainBase != null && !_remainTouched ? tr('อัตโนมัติ') : null,
                          suffixStyle: theme.textTheme.labelSmall?.copyWith(color: cs.primary),
                        ),
                        onChanged: (_) => setState(() => _remainTouched = true),
                      ),
                    ]),
                  ),
          ),
          const SizedBox(height: 12),
          KeyedSubtree(
            key: const ValueKey('ws-log-save'),
            child: NxHeroCta(
              label: widget.edit ? 'บันทึก' : (spentNow > 0 ? '${tr('ลงเวลา')} ${formatMinutes(spentNow)}' : 'ลงเวลา'),
              onPressed: _submit,
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact comment box: one rounded field with camera / photos / file / @ inside it,
/// small file chips, and (when [send] is on) a round send button — used on the task
/// page and in the time log (where the comment is posted on save instead).
class WsCommentBox extends StatelessWidget {
  const WsCommentBox({super.key, required this.controller, this.send = false, this.enabled = true, this.hint});
  final NxCommentsController controller;

  /// Show the send button (the task page). Off in the time log.
  final bool send;
  final bool enabled;
  final String? hint;

  Future<void> _attach(BuildContext context, String source) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    List<PickedCommentFile> files;
    try {
      files = await pickCommentFiles(context, source);
    } catch (_) {
      messenger?.showSnackBar(SnackBar(content: Text(tr('เปิดกล้อง / คลังรูปไม่ได้'))));
      return;
    }
    files = files.where((f) => f.bytes.length <= kCommentMaxFileBytes).toList();
    final room = kCommentMaxFiles - controller.uploads.length;
    if (files.length > room) files = files.take(room < 0 ? 0 : room).toList();
    if (files.isNotEmpty) controller.addFiles(files);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.focus]),
      builder: (context, _) {
        final c = controller;
        final p = c.keyPrefix;
        final focused = c.focus.hasFocus;
        final reply = c.replyTo;
        Widget tool(String key, IconData icon, String tip, VoidCallback onTap) => IconButton(
              key: ValueKey(key),
              tooltip: tr(tip),
              visualDensity: VisualDensity.compact,
              iconSize: 19,
              color: cs.onSurfaceVariant,
              onPressed: onTap,
              icon: Icon(icon),
            );
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 2),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: focused ? cs.primary : cs.outlineVariant.withValues(alpha: 0.6), width: focused ? 1.5 : 1),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            if (reply != null)
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 4),
                child: Row(children: [
                  Icon(NxI.arrowBendUpLeft, size: 14, color: cs.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${tr('ตอบกลับ')} ${reply['user_name'] ?? reply['author_name'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
                    ),
                  ),
                  InkResponse(radius: 14, onTap: c.cancelReply, child: Icon(NxI.x, size: 14, color: cs.onSurfaceVariant)),
                ]),
              ),
            if (c.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 4),
                child: Row(children: [
                  Icon(NxI.warningCircle, size: 14, color: cs.error),
                  const SizedBox(width: 6),
                  Expanded(child: Text(tr(c.error!), style: theme.textTheme.labelSmall?.copyWith(color: cs.error))),
                  InkResponse(radius: 14, onTap: c.clearError, child: Icon(NxI.x, size: 14, color: cs.onSurfaceVariant)),
                ]),
              ),
            NxMentionField(
              controller: c,
              text: c.text,
              focus: c.focus,
              enabled: enabled,
              fieldKey: ValueKey('${p}comment-input'),
              hint: hint ?? (send ? 'เขียนคอมเมนต์… พิมพ์ @ เพื่อกล่าวถึง' : 'พิมพ์ @ เพื่อกล่าวถึง (ไม่บังคับ)'),
              suggestionsAbove: false,
              // One box only: the field itself has no frame inside the note box.
              decoration: InputDecoration(
                hintText: tr(hint ?? (send ? 'เขียนคอมเมนต์… พิมพ์ @ เพื่อกล่าวถึง' : 'พิมพ์ @ เพื่อกล่าวถึง (ไม่บังคับ)')),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
            ),
            if (c.uploads.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final u in c.uploads)
                    InputChip(
                      key: ValueKey('ws-log-file-${u.name}'),
                      visualDensity: VisualDensity.compact,
                      avatar: u.status == NxUploadStatus.uploading
                          ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, value: u.progress > 0 ? u.progress : null))
                          : Icon(u.status == NxUploadStatus.failed ? NxI.warningCircle : (u.isImage ? NxI.image : NxI.file), size: 16, color: u.status == NxUploadStatus.failed ? cs.error : null),
                      label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 120), child: Text(u.name, overflow: TextOverflow.ellipsis)),
                      onPressed: u.status == NxUploadStatus.failed ? () => c.retry(u) : null,
                      onDeleted: () => c.remove(u),
                    ),
                ]),
              ),
            Row(children: [
              tool('${p}attach-camera', NxI.camera, 'ถ่ายรูป', () => _attach(context, 'camera')),
              tool('${p}attach-gallery', NxI.images, 'เลือกรูป', () => _attach(context, 'gallery')),
              tool('${p}attach-file', NxI.paperclip, 'แนบไฟล์', () => _attach(context, 'file')),
              if (c.api.mentionUsers != null) tool('${p}mention', NxI.at, 'กล่าวถึง (@)', c.typeAt),
              if (send) ...[
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(right: 2, bottom: 2),
                  child: IconButton.filled(
                    style: nxFilledIconStyle(context, tonal: false),
                    key: ValueKey('${p}comment-send'),
                    tooltip: tr(c.hasUploading ? 'รออัปโหลดให้เสร็จ' : 'ส่ง'),
                    visualDensity: VisualDensity.compact,
                    iconSize: 17,
                    onPressed: enabled && c.canSend ? c.send : null,
                    icon: c.sending
                        ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                        : const Icon(NxI.paperPlaneTilt),
                  ),
                ),
              ] else
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      tr('โพสต์เป็นคอมเมนต์'),
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                ),
            ]),
          ]),
        );
      },
    );
  }
}

/// One row of the fields card: icon, label, value; tap to edit.
class WsFieldRow extends StatelessWidget {
  const WsFieldRow({super.key, required this.icon, required this.label, required this.value, this.onTap, this.valueWidget});

  final IconData icon;
  final String label;
  final String value;
  final Widget? valueWidget;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final empty = value.isEmpty && valueWidget == null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 10),
            SizedBox(
              width: 112,
              child: Text(tr(label), style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            ),
            Expanded(
              child: valueWidget ??
                  Text(
                    empty ? tr('—') : value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: empty ? null : FontWeight.w600,
                      color: empty ? cs.outline : null,
                    ),
                  ),
            ),
            if (onTap != null) Icon(NxI.caretRight, size: 16, color: cs.outline),
          ],
        ),
      ),
    );
  }
}

/// Rounded section card with a title row and optional trailing action.
class WsSection extends StatelessWidget {
  const WsSection({super.key, required this.title, required this.icon, required this.child, this.trailing, this.color});

  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailing;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = color ?? cs.primary;
    return Container(
      // Standard 16 px inside the box; the header sits clear of the fields.
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 16, color: c),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(tr(title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
              ?trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

/// Long text folded to about [lines] lines with a soft fade and "แสดงเพิ่มเติม" / "ย่อ".
/// Pictures count by height, so a big picture folds too.
class WsReadMore extends StatefulWidget {
  const WsReadMore({super.key, required this.child, this.lines = 6, this.lineHeight = 24});
  final Widget child;
  final int lines;
  final double lineHeight;

  @override
  State<WsReadMore> createState() => _WsReadMoreState();
}

class _WsReadMoreState extends State<WsReadMore> {
  bool _open = false;
  double? _full;

  /// Once the content proved long it stays folded: switching between folded and
  /// open layouts must never feed back into the measurement (that made the
  /// Task page shake every frame when a picture's height followed its width).
  bool _wasLong = false;

  double get _max => widget.lines * widget.lineHeight;

  @override
  void didUpdateWidget(covariant WsReadMore old) {
    super.didUpdateWidget(old);
    if (old.lines != widget.lines || old.lineHeight != widget.lineHeight) _wasLong = false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final long = _wasLong || (_full ?? 0) > _max + widget.lineHeight * 0.5;
    if (long) _wasLong = true;
    final measured = _MeasureSize(
      onSize: (sz) {
        if (_full == null || (sz.height - _full!).abs() > 1) setState(() => _full = sz.height);
      },
      child: widget.child,
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: _open || !long
            ? ConstrainedBox(constraints: BoxConstraints(maxHeight: _open || _full == null ? double.infinity : _max + widget.lineHeight), child: measured)
            : Stack(children: [
                // Full width (a Stack loosens it): the folded child lays out like the open one.
                SizedBox(
                  width: double.infinity,
                  height: _max,
                  child: ClipRect(
                    child: OverflowBox(alignment: Alignment.topCenter, maxHeight: double.infinity, child: measured),
                  ),
                ),
                // Fade the last line into the card.
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: widget.lineHeight * 1.6,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [cs.surface.withValues(alpha: 0), cs.surface],
                        ),
                      ),
                    ),
                  ),
                ),
              ]),
      ),
      if (long)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('ws-read-more'),
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 4)),
            onPressed: () => setState(() => _open = !_open),
            icon: AnimatedRotation(turns: _open ? 0.5 : 0, duration: const Duration(milliseconds: 200), child: const Icon(NxI.caretDown, size: 16)),
            label: Text(tr(_open ? 'ย่อ' : 'แสดงเพิ่มเติม')),
          ),
        ),
    ]);
  }
}

/// Reports its child's laid-out size.
class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onSize, required super.child});
  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasure(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasure renderObject) => renderObject.onSize = onSize;
}

class _RenderMeasure extends RenderProxyBox {
  _RenderMeasure(this.onSize);
  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    final s = child?.size ?? size;
    if (s != _last) {
      _last = s;
      WidgetsBinding.instance.addPostFrameCallback((_) => onSize(s));
    }
  }
}
