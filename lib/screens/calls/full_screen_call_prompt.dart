import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../services/calls/full_screen_call_permission.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/settings_tiles.dart';

/// One-time card after the first call (Android 14+ without the permission):
/// "let incoming calls cover the screen" → the phone's settings page.
class FullScreenCallToast extends StatelessWidget {
  const FullScreenCallToast({super.key, required this.permission});
  final FullScreenCallPermission permission;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: permission.askAfterCall,
      builder: (context, ask, _) {
        if (!ask) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Positioned(
          left: 12,
          right: 12,
          bottom: MediaQuery.paddingOf(context).bottom + 76,
          child: Material(
            key: const ValueKey('fsi-toast'),
            elevation: 8,
            borderRadius: BorderRadius.circular(20),
            color: theme.colorScheme.surface,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
              child: Row(children: [
                const Icon(NxI.phone, color: Color(0xFF22C55E)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(tr('ให้สายเรียกเข้าขึ้นเต็มจอ'), style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                      tr('ตอนนี้สายเรียกเข้าขึ้นเป็นแถบแจ้งเตือนด้านบน เปิดสิทธิ์เพื่อให้ขึ้นเต็มจอแม้ล็อกเครื่องอยู่'),
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ]),
                ),
                TextButton(
                  key: const ValueKey('fsi-toast-open'),
                  onPressed: () {
                    permission.dismiss();
                    permission.openSettings();
                  },
                  child: Text(tr('เปิดสิทธิ์')),
                ),
                // No tooltip: this toast sits above the navigator's Overlay (a Tooltip needs one).
                Semantics(button: true, label: tr('ปิด'), child: IconButton(key: const ValueKey('fsi-toast-close'), icon: const Icon(NxI.x, size: 18), onPressed: permission.dismiss)),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// "สายเรียกเข้าแบบเต็มจอ" in จัดการการแจ้งเตือน → บนเครื่องนี้. Only shown where the phone
/// asks for it (Android 14+); re-checks when the user comes back from settings.
class FullScreenCallTile extends StatefulWidget {
  const FullScreenCallTile({super.key, this.permission});
  final FullScreenCallPermission? permission;

  @override
  State<FullScreenCallTile> createState() => _FullScreenCallTileState();
}

class _FullScreenCallTileState extends State<FullScreenCallTile> with WidgetsBindingObserver {
  bool? _allowed;
  bool _checked = false;

  FullScreenCallPermission get _p => widget.permission ?? FullScreenCallPermission.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final v = await _p.allowed();
    if (mounted) {
      setState(() {
        _allowed = v;
        _checked = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // iOS / web / Android 13 and older (null) never need it.
    if (!_checked || _allowed == null) return const SizedBox.shrink();
    final on = _allowed!;
    return SettingsTile(
      key: const ValueKey('fsi-tile'),
      icon: NxI.phone,
      tint: on ? const Color(0xFF16A34A) : const Color(0xFFF97316),
      title: 'สายเรียกเข้าแบบเต็มจอ',
      subtitle: on ? 'เปิดแล้ว · สายเรียกเข้าขึ้นเต็มจอแม้ล็อกเครื่อง' : 'ปิดอยู่ · สายเรียกเข้าจะขึ้นเป็นแถบด้านบนแทน',
      trailing: on
          ? null
          : TextButton(
              key: const ValueKey('fsi-tile-open'),
              onPressed: _p.openSettings,
              child: Text(tr('เปิดสิทธิ์')),
            ),
      onTap: on ? null : _p.openSettings,
    );
  }
}
