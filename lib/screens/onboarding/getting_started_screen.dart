import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_page_route.dart';
import '../../services/device_push_service.dart';
import '../../widgets/nx_color_wheel_sheet.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_sliding_segmented.dart';
import '../../widgets/settings_tiles.dart';
import '../profile/change_password_screen.dart';
import '../profile/notification_prefs_screen.dart';
import '../profile/profile_ui.dart';
import '../profile/theme_settings_screen.dart';
import '../profile_edit_screen.dart';

/// How many accent colours the theme step shows before "ดูเพิ่มเติม".
const kGsAccentCompactCount = 11;

/// The time zone is locked to Thailand (web and app); nobody can pick another.
const kGsLockedTimezone = 'Asia/Bangkok';
const kGsLockedTimezoneLabel = 'ประเทศไทย · Asia/Bangkok (GMT+7)';

/// Asks the OS for notification permission: true granted, false denied
/// (null = could not ask, e.g. web / tests).
typedef GsPermissionRequest = Future<bool?> Function();

/// Registers this device's push token with the server.
typedef GsDeviceRegister = Future<void> Function(AppConfig config);

Future<bool?> _defaultRequestPermission() async {
  try {
    final s = await ph.Permission.notification.request();
    return s.isGranted || s.isProvisional;
  } catch (_) {
    return null;
  }
}

Future<void> _defaultRegisterDevice(AppConfig config) => DevicePushService.instance.sync(config);

/// One step of `GET /api/onboarding`.
class GsStep {
  GsStep(this.raw);
  final Map<String, dynamic> raw;
  String get key => '${raw['key']}';
  String get title => trPair(raw['title'], raw['title_en']);
  String get description => trPair(raw['description'], raw['description_en']);
  bool get required => raw['required'] == true;
  bool get canSkip => raw['supports_skip'] == true;
  String get status => '${raw['status'] ?? 'pending'}';
  bool get done => status == 'completed';
  bool get skipped => status == 'skipped';
  bool get pending => !done && !skipped;
}

IconData gsStepIcon(String key) => switch (key) {
      'profile_updated' => NxI.user,
      'avatar_uploaded' => NxI.camera,
      'theme_changed' => NxI.palette,
      'notifications_enabled' => NxI.bellRinging,
      'password_set' => NxI.password,
      'mobile_app' => NxI.deviceMobile,
      'preferences_set' => NxI.globe,
      _ => NxI.checkCircle,
    };

Color gsStepTint(String key) => switch (key) {
      'profile_updated' => const Color(0xFF6366F1),
      'avatar_uploaded' => const Color(0xFF0EA5E9),
      'theme_changed' => const Color(0xFF8B5CF6),
      'notifications_enabled' => const Color(0xFFF43F5E),
      'password_set' => const Color(0xFF10B981),
      'mobile_app' => const Color(0xFFF59E0B),
      'preferences_set' => const Color(0xFF14B8A6),
      _ => const Color(0xFF64748B),
    };

/// "เริ่มต้น" — the personal account checklist. Same steps, status and %
/// as the web page (`/api/onboarding`); most steps can be done right here.
class GettingStartedScreen extends StatefulWidget {
  const GettingStartedScreen({super.key, this.requestPermission, this.registerDevice, this.isPhoneApp});

  /// Test hooks (default: the OS permission prompt / [DevicePushService]).
  final GsPermissionRequest? requestPermission;
  final GsDeviceRegister? registerDevice;

  /// True when running as the installed phone app (not Flutter web).
  final bool? isPhoneApp;

  @override
  State<GettingStartedScreen> createState() => _GettingStartedScreenState();
}

class _GettingStartedScreenState extends State<GettingStartedScreen> with WidgetsBindingObserver {
  List<GsStep>? _steps;
  Map<String, dynamic> _summary = const {};
  Object? _error;
  bool _unsupported = false;
  String? _open;
  bool _userToggled = false;
  final _busy = <String>{};
  bool _mobileAutoTried = false;
  bool _permissionDenied = false;

  bool get _isPhoneApp => widget.isPhoneApp ?? !kIsWeb;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the OS settings (notification permission) → re-check.
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final api = context.read<AppConfig>().apiClient;
    try {
      final data = await api.getOnboarding();
      final list = [
        for (final s in (data['steps'] is List ? data['steps'] as List : const []))
          if (s is Map) GsStep(Map<String, dynamic>.from(s)),
      ];
      if (!mounted) return;
      setState(() {
        _steps = list;
        _summary = data['summary'] is Map ? Map<String, dynamic>.from(data['summary'] as Map) : const {};
        _error = null;
        _unsupported = false;
        if (!_userToggled) _open = _nextKey;
      });
      unawaited(_autoMobileApp());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _unsupported = isMissingEndpoint(e);
      });
    }
  }

  String? get _nextKey {
    final k = _summary['next_step_key'];
    if (k is String && k.isNotEmpty) return k;
    return _steps?.where((s) => s.pending).map((s) => s.key).firstOrNull;
  }

  GsStep? _step(String key) => _steps?.where((s) => s.key == key).firstOrNull;

  /// Using this app means it is installed and signed in: tick it. (No push
  /// registration here — that would pop the OS permission prompt on open;
  /// the notifications step asks for it when the user taps.)
  Future<void> _autoMobileApp() async {
    if (_mobileAutoTried || !_isPhoneApp) return;
    final s = _step('mobile_app');
    if (s == null || !s.pending) return;
    _mobileAutoTried = true;
    final config = context.read<AppConfig>();
    try {
      await config.apiClient.completeOnboardingStep('mobile_app');
    } catch (_) {
      return;
    }
    await _load();
  }

  Future<void> _run(String key, Future<void> Function() action, {String? okText}) async {
    if (_busy.contains(key)) return;
    setState(() => _busy.add(key));
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await action();
      if (okText != null) messenger?.showSnackBar(SnackBar(content: Text(tr(okText))));
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(tr('บันทึกไม่สำเร็จ ลองอีกครั้ง'))));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
    await _load();
  }

  Future<void> _complete(String key, {String? okText}) {
    final api = context.read<AppConfig>().apiClient;
    return _run(key, () => api.completeOnboardingStep(key), okText: okText);
  }

  Future<void> _skip(String key) {
    final api = context.read<AppConfig>().apiClient;
    _userToggled = false;
    return _run(key, () => api.skipOnboardingStep(key));
  }

  /// Opens an existing settings page and re-checks when it closes.
  Future<void> _go(Widget page) async {
    await nxPush<void>(context, page);
    if (mounted) await _load();
  }

  /// Theme picked here → tick the theme step (once).
  void _themeTouched() {
    final s = _step('theme_changed');
    if (s != null && !s.done) unawaited(_complete('theme_changed'));
  }

  Future<void> _enableNotifications() async {
    final config = context.read<AppConfig>();
    await _run('notifications_enabled', () async {
      final granted = await (widget.requestPermission ?? _defaultRequestPermission)();
      if (mounted) setState(() => _permissionDenied = granted == false);
      if (granted == false) return;
      await (widget.registerDevice ?? _defaultRegisterDevice)(config);
    });
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AppConfig>();
    final steps = _steps;
    final children = <Widget>[];
    var i = 0;
    if (steps == null && _error == null) {
      children.add(const _LoadingSkeleton());
    } else if (steps == null) {
      children.add(_ErrorCard(unsupported: _unsupported, onRetry: _load));
    } else {
      final required = steps.where((s) => s.required).toList();
      final optional = steps.where((s) => !s.required).toList();
      children.add(SettingsAppear(index: i++, child: _Header(summary: _summary, steps: steps, nextKey: _nextKey)));
      if (_summary['all_completed'] == true) {
        children.add(SettingsAppear(index: i++, child: const _AllDoneCard()));
      }
      Widget group(String title, String caption, List<GsStep> list) => SettingsAppear(
            index: i++,
            child: SettingsGroup(
              title: title,
              caption: caption,
              children: [
                for (var n = 0; n < list.length; n++)
                  _StepCard(
                    key: ValueKey('gs-step-${list[n].key}'),
                    step: list[n],
                    number: steps.indexOf(list[n]) + 1,
                    total: steps.length,
                    open: _open == list[n].key,
                    busy: _busy.contains(list[n].key),
                    onToggle: () => setState(() {
                      _userToggled = true;
                      _open = _open == list[n].key ? null : list[n].key;
                    }),
                    onSkip: () => _skip(list[n].key),
                    body: _body(list[n]),
                  ),
              ],
            ),
          );
      if (required.isNotEmpty) children.add(group('จำเป็น', 'ทำให้ครบเพื่อเริ่มใช้งานเต็มที่', required));
      if (optional.isNotEmpty) children.add(group('เพิ่มเติม', 'ทำหรือข้ามก็ได้', optional));
    }
    return ProfileSubPage(title: 'เริ่มต้น', onRefresh: _load, children: children);
  }

  Widget _body(GsStep s) {
    switch (s.key) {
      case 'profile_updated':
      case 'avatar_uploaded':
        return _GoRow(stepKey: s.key, label: s.done ? 'แก้ไขโปรไฟล์' : 'ไปตั้งค่า', onTap: () => _go(const ProfileEditScreen()));
      case 'password_set':
        return _GoRow(stepKey: s.key, label: s.done ? 'เปลี่ยนรหัสผ่าน' : 'ไปตั้งค่า', onTap: () => _go(const ChangePasswordScreen()));
      case 'theme_changed':
        return _ThemeBody(
          done: s.done,
          busy: _busy.contains(s.key),
          onTouched: _themeTouched,
          onConfirm: () => _complete('theme_changed', okText: 'บันทึกธีมแล้ว'),
          onMore: () => _go(const ThemeSettingsScreen()),
        );
      case 'notifications_enabled':
        return _NotifyBody(
          done: s.done,
          busy: _busy.contains(s.key),
          denied: _permissionDenied,
          onEnable: _enableNotifications,
          onOpenSettings: () async {
            try {
              await ph.openAppSettings();
            } catch (_) {}
          },
          onPrefs: () => _go(const NotificationPrefsScreen()),
        );
      case 'mobile_app':
        return _MobileBody(done: s.done, isPhoneApp: _isPhoneApp);
      case 'preferences_set':
        return _PrefsBody(
          done: s.done,
          busy: _busy.contains(s.key),
          onSave: () => _run(s.key, () async {
            await context.read<AppConfig>().apiClient.completeOnboardingStep('preferences_set');
          }, okText: 'บันทึกแล้ว'),
        );
    }
    return const SizedBox.shrink();
  }
}

// ── Header: ring + stats ─────────────────────────────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.summary, required this.steps, required this.nextKey});
  final Map<String, dynamic> summary;
  final List<GsStep> steps;
  final String? nextKey;

  int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final pct = _int(summary['completion_percent']).clamp(0, 100);
    final reqT = _int(summary['required_total']);
    final reqD = _int(summary['required_completed']);
    final optT = _int(summary['optional_total']);
    final optD = _int(summary['optional_done']);
    final next = steps.where((s) => s.key == nextKey).firstOrNull;
    final left = reqT - reqD;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cs.primary.withValues(alpha: 0.16), cs.primary.withValues(alpha: 0.04)],
        ),
        border: Border.all(color: cs.primary.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _Ring(key: const ValueKey('gs-progress'), percent: pct),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('ตั้งค่าบัญชีของคุณ'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(
                      left > 0 ? tr('เหลืออีก {n} ขั้นที่จำเป็น').replaceAll('{n}', '$left') : tr('ขั้นที่จำเป็นครบแล้ว'),
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            key: const ValueKey('gs-stats'),
            spacing: 8,
            runSpacing: 8,
            children: [
              _Stat(label: tr('จำเป็น'), value: '$reqD/$reqT'),
              _Stat(label: tr('เพิ่มเติม'), value: '$optD/$optT'),
              if (next != null) _Stat(label: tr('ขั้นถัดไป'), value: next.title),
            ],
          ),
        ],
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({super.key, required this.percent});
  final int percent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return SizedBox(
      width: 64,
      height: 64,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: percent / 100),
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => Stack(
          fit: StackFit.expand,
          children: [
            CircularProgressIndicator(
              value: v,
              strokeWidth: 6,
              strokeCap: StrokeCap.round,
              backgroundColor: cs.primary.withValues(alpha: 0.14),
              color: percent >= 100 ? const Color(0xFF16A34A) : cs.primary,
            ),
            Center(
              child: Text('$percent%', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(color: cs.surface.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(12)),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: '$label  ', style: TextStyle(color: cs.onSurfaceVariant)),
          TextSpan(text: value, style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall,
      ),
    );
  }
}

class _AllDoneCard extends StatelessWidget {
  const _AllDoneCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const green = Color(0xFF16A34A);
    return Container(
      key: const ValueKey('gs-all-done'),
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: green.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: green.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(NxI.checkCircleFill, color: green, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('ตั้งค่าครบแล้ว 🎉'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  tr('บัญชีของคุณพร้อมใช้งาน กลับมาแก้ไขได้ทุกเมื่อ'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Step card ────────────────────────────────────────────────────────────

class _StepCard extends StatelessWidget {
  const _StepCard({
    super.key,
    required this.step,
    required this.number,
    required this.total,
    required this.open,
    required this.busy,
    required this.onToggle,
    required this.onSkip,
    required this.body,
  });
  final GsStep step;
  final int number;
  final int total;
  final bool open;
  final bool busy;
  final VoidCallback onToggle;
  final VoidCallback onSkip;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tint = gsStepTint(step.key);
    const green = Color(0xFF16A34A);
    final Widget badge = step.done
        ? const Icon(NxI.checkCircleFill, key: ValueKey('done'), color: green, size: 22)
        : step.skipped
            ? Container(
                key: const ValueKey('skipped'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: cs.onSurfaceVariant.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                child: Text(tr('ข้ามแล้ว'), style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              )
            : Text(
                tr('ขั้น {n}/{t}').replaceAll('{n}', '$number').replaceAll('{t}', '$total'),
                key: const ValueKey('todo'),
                style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: ValueKey('gs-toggle-${step.key}'),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: (step.done ? green : tint).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(gsStepIcon(step.key), size: 19, color: step.done ? green : tint),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        step.title,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: step.done ? cs.onSurfaceVariant : null,
                        ),
                      ),
                      if (!open)
                        Text(
                          step.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedSwitcher(duration: const Duration(milliseconds: 220), child: badge),
                const SizedBox(width: 4),
                AnimatedRotation(
                  turns: open ? 0.25 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(NxI.caretRight, size: 18, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !open
              ? const SizedBox(width: double.infinity)
              : Padding(
                  key: ValueKey('gs-body-${step.key}'),
                  padding: const EdgeInsets.fromLTRB(62, 0, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(step.description, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                      const SizedBox(height: 12),
                      body,
                      if (step.canSkip && step.pending) ...[
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            key: ValueKey('gs-skip-${step.key}'),
                            onPressed: busy ? null : onSkip,
                            child: Text(tr('ข้ามขั้นนี้')),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _GoRow extends StatelessWidget {
  const _GoRow({required this.stepKey, required this.label, required this.onTap});
  final String stepKey;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: FilledButton.tonalIcon(
        key: ValueKey('gs-go-$stepKey'),
        onPressed: onTap,
        icon: const Icon(NxI.caretRight, size: 18),
        label: Text(tr(label)),
      ),
    );
  }
}

// ── Theme ────────────────────────────────────────────────────────────────

class _ThemeBody extends StatefulWidget {
  const _ThemeBody({required this.done, required this.busy, required this.onTouched, required this.onConfirm, required this.onMore});
  final bool done;
  final bool busy;
  final VoidCallback onTouched;
  final VoidCallback onConfirm;
  final VoidCallback onMore;

  @override
  State<_ThemeBody> createState() => _ThemeBodyState();
}

class _ThemeBodyState extends State<_ThemeBody> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    final total = AppConfig.accentOptions.length;
    final selected = config.accentIsCustom ? -1 : config.accentIndex;
    final visible = <int>[
      for (var i = 0; i < total; i++)
        if (_showAll || i < kGsAccentCompactCount || i == selected) i,
    ];
    final hidden = total - kGsAccentCompactCount;
    Widget swatch(int i) {
      final on = i == selected;
      final c = AppConfig.accentOptions[i];
      return Semantics(
        button: true,
        selected: on,
        label: tr(AppConfig.accentNames[i]),
        child: GestureDetector(
          key: ValueKey('gs-accent-${AppConfig.accentKeys[i]}'),
          onTap: () async {
            HapticFeedback.selectionClick();
            await config.setAccentIndex(i);
            widget.onTouched();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: 36,
            height: 36,
            padding: EdgeInsets.all(on ? 3 : 0),
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? c : Colors.transparent, width: 2)),
            child: DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, color: c),
              child: on ? Icon(NxI.check, size: 16, color: cs.surface) : null,
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NxSlidingSegmented<ThemeMode>(
          key: const ValueKey('gs-theme-mode'),
          value: config.themeMode,
          options: const [
            (ThemeMode.light, 'สว่าง', NxI.sun),
            (ThemeMode.dark, 'มืด', NxI.moon),
            (ThemeMode.system, 'ตามเครื่อง', NxI.deviceMobile),
          ],
          onChanged: (m) async {
            await config.setThemeMode(m);
            widget.onTouched();
          },
        ),
        const SizedBox(height: 14),
        Text(tr('สีหลัก'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final i in visible) swatch(i),
            NxWheelSwatch(
              size: 36,
              color: config.accentIsCustom ? config.customAccent : null,
              selected: config.accentIsCustom,
              onTap: () async {
                final picked = await showNxColorWheelSheet(context, initial: config.accentColor, recent: config.customAccentRecent);
                if (picked != null) {
                  await config.setCustomAccent(picked);
                  widget.onTouched();
                }
              },
            ),
          ],
        ),
        if (hidden > 0)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('gs-accent-more'),
              onPressed: () => setState(() => _showAll = !_showAll),
              icon: Icon(_showAll ? NxI.caretUp : NxI.caretDown, size: 16),
              label: Text(_showAll ? tr('ย่อ') : tr('ดูเพิ่มเติม ({n})').replaceAll('{n}', '$hidden')),
            ),
          ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!widget.done)
              FilledButton.icon(
                key: const ValueKey('gs-theme-confirm'),
                onPressed: widget.busy ? null : widget.onConfirm,
                icon: const Icon(NxI.check, size: 18),
                label: Text(tr('ใช้แบบนี้')),
              ),
            OutlinedButton(
              key: const ValueKey('gs-go-theme_changed'),
              onPressed: widget.onMore,
              child: Text(tr('ตั้งค่าธีมทั้งหมด')),
            ),
          ],
        ),
      ],
    );
  }
}

// ── Notifications ────────────────────────────────────────────────────────

class _NotifyBody extends StatelessWidget {
  const _NotifyBody({
    required this.done,
    required this.busy,
    required this.denied,
    required this.onEnable,
    required this.onOpenSettings,
    required this.onPrefs,
  });
  final bool done;
  final bool busy;
  final bool denied;
  final VoidCallback onEnable;
  final VoidCallback onOpenSettings;
  final VoidCallback onPrefs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (done)
          _Note(icon: NxI.checkCircle, color: const Color(0xFF16A34A), text: tr('เปิดรับการแจ้งเตือนแล้ว'))
        else if (denied)
          _Note(icon: NxI.bellSlash, color: cs.error, text: tr('เครื่องนี้ยังไม่อนุญาตการแจ้งเตือน เปิดได้ในการตั้งค่าเครื่อง')),
        if (done || denied) const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!done)
              FilledButton.icon(
                key: const ValueKey('gs-notify-enable'),
                onPressed: busy ? null : onEnable,
                icon: busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(NxI.bellRinging, size: 18),
                label: Text(tr('เปิดรับแจ้งเตือนบนเครื่องนี้')),
              ),
            if (denied && !done)
              OutlinedButton(
                key: const ValueKey('gs-notify-os-settings'),
                onPressed: onOpenSettings,
                child: Text(tr('เปิดการตั้งค่าเครื่อง')),
              ),
            OutlinedButton(
              key: const ValueKey('gs-go-notifications_enabled'),
              onPressed: onPrefs,
              child: Text(tr('เลือกเรื่องที่จะแจ้งเตือน')),
            ),
          ],
        ),
      ],
    );
  }
}

class _MobileBody extends StatelessWidget {
  const _MobileBody({required this.done, required this.isPhoneApp});
  final bool done;
  final bool isPhoneApp;

  @override
  Widget build(BuildContext context) {
    return _Note(
      icon: done || isPhoneApp ? NxI.checkCircle : NxI.deviceMobile,
      color: done || isPhoneApp ? const Color(0xFF16A34A) : Theme.of(context).colorScheme.primary,
      text: done || isPhoneApp
          ? tr('คุณใช้งานแอปบนเครื่องนี้อยู่แล้ว')
          : tr('ติดตั้งแอป NEXTX จาก App Store หรือ Google Play แล้วเข้าสู่ระบบ'),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.color, required this.text});
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}

// ── Language + time zone ─────────────────────────────────────────────────

class _PrefsBody extends StatelessWidget {
  const _PrefsBody({required this.done, required this.busy, required this.onSave});
  final bool done;
  final bool busy;
  final Future<void> Function() onSave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final config = context.watch<AppConfig>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('ภาษา'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        NxSlidingSegmented<String>(
          key: const ValueKey('gs-pref-lang'),
          translate: false,
          value: config.uiLocaleCode,
          options: const [('th', 'ไทย', null), ('en', 'English', null)],
          onChanged: config.setUiLocaleCode,
        ),
        const SizedBox(height: 14),
        Text(tr('เขตเวลา'), style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        // Locked: shown, never editable.
        Semantics(
          readOnly: true,
          label: '${tr('เขตเวลา')} ${tr(kGsLockedTimezoneLabel)}',
          child: Container(
            key: const ValueKey('gs-pref-tz'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: cs.onSurface.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
            ),
            child: Row(
              children: [
                Icon(NxI.clock, size: 18, color: cs.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(child: Text(tr(kGsLockedTimezoneLabel), style: theme.textTheme.bodyMedium)),
                Icon(NxI.lock, size: 16, color: cs.onSurfaceVariant),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4, left: 4),
          child: Text(tr('ล็อกเป็นเวลาประเทศไทย เปลี่ยนไม่ได้'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            key: const ValueKey('gs-pref-save'),
            onPressed: busy ? null : onSave,
            icon: const Icon(NxI.check, size: 18),
            label: Text(tr('บันทึก')),
          ),
        ),
      ],
    );
  }
}

// ── Loading / error ──────────────────────────────────────────────────────

class _LoadingSkeleton extends StatelessWidget {
  const _LoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return NxSkeleton(
      child: Column(
      children: [
        const SizedBox(height: 8),
        const NxBone(height: 130, radius: 22),
        for (var i = 0; i < 5; i++) ...[
          const SizedBox(height: 12),
          const NxBone(height: 58, radius: 16),
        ],
      ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.unsupported, required this.onRetry});
  final bool unsupported;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 40),
      child: Column(
        children: [
          ProfileHeroIcon(icon: NxI.rocket, color: theme.colorScheme.primary),
          const SizedBox(height: 16),
          Text(
            unsupported ? tr('เซิร์ฟเวอร์นี้ยังไม่รองรับหน้าเริ่มต้น') : tr('โหลดไม่สำเร็จ'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          if (!unsupported) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: Text(tr('ลองอีกครั้ง'))),
          ],
        ],
      ),
    );
  }
}

/// Small helper the profile hub uses to show "60%" next to "เริ่มต้น".
int gsPercent(Map<String, dynamic> data) {
  final s = data['summary'];
  if (s is! Map) return 0;
  final v = s['completion_percent'];
  return math.max(0, math.min(100, v is num ? v.toInt() : int.tryParse('$v') ?? 0));
}
