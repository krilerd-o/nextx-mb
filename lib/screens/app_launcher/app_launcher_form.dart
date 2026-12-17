// ฟอร์มเพิ่ม / แก้ไขแอปในเมนู "ระบบอื่น" — ช่องเดียวกับเว็บ (AppLauncherItemDialog.jsx)
//   ชื่อ, ลิงก์ (เติม https:// ให้), เมื่อกด (เปิดในแอป / เบราว์เซอร์), ใครเห็น (แอดมิน), ไอคอน + สี + รูปจากคลังภาพ
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../services/api_exceptions.dart';
import 'app_launcher_glyphs.dart';
import 'app_launcher_icon.dart';
import 'app_launcher_model.dart';

const _quickEmoji = ['🚀', '⭐', '🔥', '💼', '📊', '📈', '🛒', '💰', '🧾', '📦', '🚚', '🏭', '🏠', '📅', '✅', '💬', '📞', '📧', '👥', '🎯', '🛠️', '💡', '❤️', '🌿'];

/// ไอคอนที่เลือกได้บนมือถือ (มีครบในชุดของเว็บด้วย)
const _lucideChoices = [
  'Globe', 'Sparkles', 'Layers', 'Bot', 'Rocket', 'LayoutGrid', 'Briefcase', 'Building2', 'ShoppingCart', 'Store',
  'Wallet', 'CreditCard', 'ChartColumn', 'ChartLine', 'ChartPie', 'Calendar', 'Clock', 'Mail', 'MessageCircle', 'Phone',
  'Users', 'UserCheck', 'FileText', 'Folder', 'Database', 'Cloud', 'Server', 'Code', 'Settings', 'Shield',
  'Lock', 'Key', 'BookOpen', 'GraduationCap', 'Headphones', 'Camera', 'Map', 'MapPin', 'Truck', 'Package',
  'Heart', 'Star', 'Bell', 'Zap', 'Target', 'Lightbulb', 'Wrench', 'Home',
];

/// ครอบรูปเป็นสี่เหลี่ยมจัตุรัส → PNG 256 px (ย่อเหลือ 192 / 128 ถ้าใหญ่เกิน 190 KB) — เหมือนเว็บ
Uint8List? squarePng(Uint8List source) {
  final decoded = img.decodeImage(source);
  if (decoded == null) return null;
  Uint8List? out;
  for (final px in const [256, 192, 128]) {
    final sq = img.copyResizeCropSquare(decoded, size: px, interpolation: img.Interpolation.average);
    out = img.encodePng(sq, level: 9);
    if (out.length <= 190 * 1024) return out;
  }
  return out;
}

class AppLauncherFormScreen extends StatefulWidget {
  const AppLauncherFormScreen({super.key, this.item, required this.canManageCompany});

  /// null = เพิ่มใหม่
  final AppLauncherItem? item;
  final bool canManageCompany;

  @override
  State<AppLauncherFormScreen> createState() => _AppLauncherFormScreenState();
}

class _AppLauncherFormScreenState extends State<AppLauncherFormScreen> {
  late final TextEditingController _name = TextEditingController(text: widget.item?.name ?? '');
  late final TextEditingController _url = TextEditingController(text: widget.item?.url ?? '');
  late String _mode = widget.item?.openMode ?? 'new_tab';
  late String _scope = widget.item?.scope ?? (widget.canManageCompany ? 'company' : 'personal');
  late Map<String, dynamic> _style = _initialStyle(widget.item);
  Uint8List? _image;
  bool _imageChanged = false;
  bool _busy = false;
  bool _touched = false;

  bool get _editing => widget.item != null;

  static Map<String, dynamic> _initialStyle(AppLauncherItem? item) {
    final s = item?.style;
    final base = Map<String, dynamic>.from(kLauncherDefaultStyle)..['bg'] = Map<String, dynamic>.from(kLauncherDefaultStyle['bg'] as Map);
    if (s == null || !['lucide', 'emoji', 'image'].contains(s['type'])) return base;
    final out = {...base, ...s};
    out['bg'] = {...base['bg'] as Map<String, dynamic>, if (s['bg'] is Map) ...Map<String, dynamic>.from(s['bg'] as Map)};
    return out;
  }

  Map<String, dynamic> get _bg => Map<String, dynamic>.from(_style['bg'] as Map);
  String get _type => '${_style['type']}';

  @override
  void initState() {
    super.initState();
    final it = widget.item;
    if (it != null && it.hasImage && it.styleType == 'image') {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          final url = await context.read<AppConfig>().apiClient.getAppLauncherImage(it.id);
          final b = decodeDataUrl(url);
          if (mounted && b != null && _image == null) setState(() => _image = b);
        } catch (_) {}
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  void _patch(Map<String, dynamic> p) => setState(() => _style = {..._style, ...p});

  Future<void> _pickImage() async {
    try {
      final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2048, maxHeight: 2048);
      if (x == null) return;
      final png = squarePng(await x.readAsBytes());
      if (png == null) throw const FormatException();
      setState(() {
        _image = png;
        _imageChanged = true;
        _style = {..._style, 'type': 'image'};
      });
    } catch (_) {
      _snack(tr('อ่านรูปนี้ไม่ได้ ลองรูปอื่น'));
    }
  }

  void _snack(String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m)));

  Future<void> _save() async {
    setState(() => _touched = true);
    final name = _name.text.trim();
    final url = normalizeLauncherUrl(_url.text);
    if (name.isEmpty || name.runes.length > 60 || url.isEmpty) return;
    if (_type == 'image' && _image == null) {
      _snack(tr('เลือกรูปก่อน'));
      return;
    }
    setState(() => _busy = true);
    final api = context.read<AppConfig>().apiClient;
    try {
      final body = <String, dynamic>{'name': name, 'url': url, 'open_mode': _mode, 'style': _style};
      if (_type == 'image' && (_imageChanged || !_editing)) body['image'] = 'data:image/png;base64,${base64Encode(_image!)}';
      final raw = _editing ? await api.updateAppLauncherItem(widget.item!.id, body) : await api.createAppLauncherItem({...body, 'scope': _scope});
      final saved = AppLauncherItem.fromJson(raw);
      if (saved != null && saved.hasImage && _image != null) rememberLauncherImage(saved.id, saved.rev, _image!);
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } on ApiException catch (e) {
      _snack(e.userMessage);
    } catch (_) {
      _snack(tr('บันทึกไม่สำเร็จ'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('ลบแอปนี้?')),
        content: Text(tr('ลบ “{name}” ออกจากเมนูระบบอื่น').replaceAll('{name}', widget.item!.name)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('ยกเลิก'))),
          FilledButton(
            key: const ValueKey('app-launcher-confirm-delete'),
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600),
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('ลบ')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await context.read<AppConfig>().apiClient.deleteAppLauncherItem(widget.item!.id);
      if (mounted) Navigator.of(context).pop(const AppLauncherDeleted());
    } catch (_) {
      _snack(tr('บันทึกไม่สำเร็จ'));
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _label(String t) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Text(tr(t), style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final urlClean = normalizeLauncherUrl(_url.text);
    final name = _name.text.trim();
    final nameError = _touched && (name.isEmpty || name.runes.length > 60) ? tr('กรอกชื่อแอป (ไม่เกิน 60 ตัวอักษร)') : null;
    final urlError = _touched && urlClean.isEmpty ? tr('ลิงก์ต้องเป็น http:// หรือ https://') : null;
    final preview = AppLauncherItem(id: 0, scope: _scope, name: name.isEmpty ? '?' : name, url: urlClean, openMode: _mode, style: _style);
    final bg = _bg;

    return Scaffold(
      appBar: AppBar(
        title: Text(tr(_editing ? 'แก้ไขแอป' : 'เพิ่มแอป')),
        actions: [
          if (_editing)
            IconButton(
              key: const ValueKey('app-launcher-form-delete'),
              tooltip: tr('ลบ'),
              icon: Icon(LucideIcons300.trash2, color: Colors.red.shade600),
              onPressed: _busy ? null : _delete,
            ),
        ],
      ),
      body: ListView(
        key: const ValueKey('app-launcher-form'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
        children: [
          Center(
            child: Column(children: [
              AppLauncherIcon(item: preview, size: 72, imageBytes: _type == 'image' ? _image : null),
              const SizedBox(height: 8),
              Text(name.isEmpty ? tr('ชื่อแอป') : name, style: theme.textTheme.titleSmall),
              Text(launcherHost(urlClean), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('app-launcher-form-name'),
            controller: _name,
            maxLength: 60,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: tr('ชื่อแอป'), hintText: tr('เช่น ระบบบัญชี'), errorText: nameError, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('app-launcher-form-url'),
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            onChanged: (_) => setState(() {}),
            onEditingComplete: () {
              final c = normalizeLauncherUrl(_url.text);
              if (c.isNotEmpty) _url.text = c;
              FocusScope.of(context).unfocus();
            },
            decoration: InputDecoration(labelText: tr('ลิงก์'), hintText: 'https://', errorText: urlError, border: const OutlineInputBorder()),
          ),
          _label('เมื่อกด'),
          SegmentedButton<String>(
            key: const ValueKey('app-launcher-form-mode'),
            segments: [
              ButtonSegment(value: 'same', label: Text(tr('เปิดในแอป')), icon: const Icon(LucideIcons300.smartphone, size: 18)),
              ButtonSegment(value: 'new_tab', label: Text(tr('เปิดเบราว์เซอร์')), icon: const Icon(LucideIcons300.externalLink, size: 18)),
            ],
            selected: {_mode},
            onSelectionChanged: (v) => setState(() => _mode = v.first),
          ),
          const SizedBox(height: 6),
          Text(
            tr(_mode == 'same' ? 'บนเว็บ: สลับไปที่ระบบนี้ในแท็บเดิม · บนมือถือ: เปิดในแอป' : 'บนเว็บ: เปิดแท็บใหม่ · บนมือถือ: เปิดเบราว์เซอร์'),
            style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (!_editing && widget.canManageCompany) ...[
            _label('ใครเห็น'),
            SegmentedButton<String>(
              key: const ValueKey('app-launcher-form-scope'),
              segments: [
                ButtonSegment(value: 'company', label: Text(tr('ทุกคนในบริษัท'))),
                ButtonSegment(value: 'personal', label: Text(tr('เฉพาะฉัน'))),
              ],
              selected: {_scope},
              onSelectionChanged: (v) => setState(() => _scope = v.first),
            ),
          ],
          _label('สัญลักษณ์'),
          SegmentedButton<String>(
            key: const ValueKey('app-launcher-form-type'),
            segments: [
              ButtonSegment(value: 'lucide', label: Text(tr('ไอคอน'))),
              ButtonSegment(value: 'emoji', label: Text(tr('อีโมจิ'))),
              ButtonSegment(value: 'image', label: Text(tr('รูปภาพ'))),
            ],
            selected: {_type},
            onSelectionChanged: (v) {
              final t = v.first;
              _patch({
                'type': t,
                if (t == 'lucide' && _style['lucide'] == null) 'lucide': 'Globe',
                if (t == 'emoji' && _style['emoji'] == null) 'emoji': '🚀',
              });
            },
          ),
          const SizedBox(height: 10),
          if (_type == 'lucide')
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final n in _lucideChoices)
                if (launcherLucideIcons[n] != null)
                  _Choice(
                    key: ValueKey('app-launcher-lucide-$n'),
                    selected: _style['lucide'] == n,
                    onTap: () => _patch({'lucide': n}),
                    child: Icon(launcherGlyph(n), size: 20),
                  ),
            ]),
          if (_type == 'emoji')
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final e in _quickEmoji)
                _Choice(selected: _style['emoji'] == e, onTap: () => _patch({'emoji': e}), child: Text(e, style: const TextStyle(fontSize: 20))),
            ]),
          if (_type == 'image')
            Row(children: [
              OutlinedButton.icon(
                key: const ValueKey('app-launcher-pick-image'),
                onPressed: _pickImage,
                icon: const Icon(LucideIcons300.imagePlus),
                label: Text(tr('เลือกรูปจากเครื่อง')),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(tr('ครอบเป็นสี่เหลี่ยมจัตุรัสอัตโนมัติ'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
            ]),
          if (_type != 'image') ...[
            _label('สีพื้น'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (i, p) in kLauncherColorPresets.indexed)
                GestureDetector(
                  key: ValueKey('app-launcher-color-$i'),
                  onTap: () => _patch({
                    'bg': {...bg, 'from': p[0], 'to': p[1]},
                    'fg': readableOn(p[0]),
                  }),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: LinearGradient(colors: [hexColor(p[0])!, hexColor(bg['mode'] == 'solid' ? p[0] : p[1])!]),
                      border: Border.all(
                        color: bg['from'] == p[0] && bg['to'] == p[1] ? cs.primary : cs.outlineVariant,
                        width: bg['from'] == p[0] && bg['to'] == p[1] ? 3 : 1,
                      ),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: SegmentedButton<String>(
                  segments: [ButtonSegment(value: 'gradient', label: Text(tr('ไล่สี'))), ButtonSegment(value: 'solid', label: Text(tr('สีเรียบ')))],
                  selected: {bg['mode'] == 'solid' ? 'solid' : 'gradient'},
                  onSelectionChanged: (v) => _patch({'bg': {...bg, 'mode': v.first}}),
                ),
              ),
            ]),
          ],
          _label('รูปทรง'),
          SegmentedButton<String>(
            segments: [ButtonSegment(value: 'rounded', label: Text(tr('มุมมน'))), ButtonSegment(value: 'circle', label: Text(tr('วงกลม')))],
            selected: {_style['shape'] == 'circle' ? 'circle' : 'rounded'},
            onSelectionChanged: (v) => _patch({'shape': v.first}),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            key: const ValueKey('app-launcher-form-save'),
            onPressed: _busy ? null : _save,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(tr(_editing ? 'บันทึก' : 'เพิ่ม')),
          ),
        ),
      ),
    );
  }
}

/// ผลของฟอร์มเมื่อผู้ใช้ลบรายการ
class AppLauncherDeleted {
  const AppLauncherDeleted();
}

class _Choice extends StatelessWidget {
  const _Choice({super.key, required this.selected, required this.onTap, required this.child});
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 42,
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: selected ? cs.primary.withValues(alpha: 0.14) : null,
          border: Border.all(color: selected ? cs.primary : cs.outlineVariant, width: selected ? 2 : 1),
        ),
        child: child,
      ),
    );
  }
}
