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
import 'app_launcher_delete_sheet.dart';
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
  bool _fetching = false;
  String _fetchedFrom = ''; // โดเมนที่ดึงไอคอนมาล่าสุด
  String _autoTried = '';
  late final FocusNode _urlFocus = FocusNode()..addListener(_onUrlFocus);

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
    _urlFocus.dispose();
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

  /// เพิ่มแอปใหม่: ออกจากช่องลิงก์ และยังไม่ได้เลือกไอคอนเอง → ดึงไอคอนเว็บให้ครั้งเดียวต่อลิงก์ (เหมือนเว็บ)
  void _onUrlFocus() {
    if (_urlFocus.hasFocus) return;
    final url = normalizeLauncherUrl(_url.text);
    if (url.isEmpty) return;
    if (_url.text != url) _url.text = url;
    if (_editing || _autoTried == url || !isDefaultLauncherStyle(_style, hasImage: _image != null)) return;
    _autoTried = url;
    _fetchIcon(auto: true);
  }

  /// เซิร์ฟเวอร์ดึงไอคอนของเว็บ → ใช้เป็นรูปไอคอน; ยังไม่มีชื่อ → ใส่ชื่อเว็บให้. auto: เงียบเมื่อหาไม่เจอ
  Future<void> _fetchIcon({bool auto = false}) async {
    final url = normalizeLauncherUrl(_url.text);
    if (url.isEmpty || _fetching) return;
    setState(() => _fetching = true);
    try {
      final r = await context.read<AppConfig>().apiClient.getAppLauncherFavicon(url);
      final bytes = decodeDataUrl('${r['image'] ?? ''}');
      if (!mounted) return;
      if (bytes == null) throw const FormatException();
      setState(() {
        _image = bytes;
        _imageChanged = true;
        _style = {..._style, 'type': 'image', 'bg': {'mode': 'solid', 'from': '#ffffff', 'to': '#ffffff'}};
        _fetchedFrom = launcherHost(url);
        final title = '${r['title'] ?? ''}'.trim();
        if (_name.text.trim().isEmpty && title.isNotEmpty) _name.text = String.fromCharCodes(title.runes.take(60));
      });
      if (!auto) _snack(tr('ใช้ไอคอนจากเว็บแล้ว'));
    } on ApiException catch (e) {
      if (!auto && mounted) _snack(e.userMessage);
    } catch (_) {
      if (!auto && mounted) _snack(tr('ไม่พบไอคอนของเว็บนี้'));
    } finally {
      if (mounted) setState(() => _fetching = false);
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
    final choice = await showLauncherDeleteSheet(context, widget.item!);
    if (choice == null || !mounted) return;
    if (choice == LauncherDeleteChoice.hide) {
      Navigator.of(context).pop(const AppLauncherHideRequest());
      return;
    }
    setState(() => _busy = true);
    try {
      await context.read<AppConfig>().apiClient.deleteAppLauncherItem(widget.item!.id);
      if (mounted) Navigator.of(context).pop(const AppLauncherDeleted());
    } catch (_) {
      _snack(tr('บันทึกไม่สำเร็จ'));
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _section(String title, List<Widget> children, {Key? key}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      key: key,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr(title), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        ...children,
      ]),
    );
  }

  Widget _sub(String t) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(tr(t), style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
    );
  }

  Widget _hero(AppLauncherItem preview, String name, String urlClean) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final bg = _bg;
    final from = hexColor('${bg['from']}') ?? cs.primary;
    final to = hexColor('${bg['mode'] == 'solid' ? bg['from'] : bg['to']}') ?? from;
    return Container(
      key: const ValueKey('app-launcher-form-hero'),
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [from.withValues(alpha: dark ? 0.28 : 0.16), to.withValues(alpha: dark ? 0.10 : 0.05)],
        ),
      ),
      child: Column(children: [
        LauncherIconShadow(radius: 22, child: AppLauncherIcon(item: preview, size: 76, imageBytes: _type == 'image' ? _image : null)),
        const SizedBox(height: 12),
        Text(
          name.isEmpty ? tr('ชื่อแอป') : name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: name.isEmpty ? cs.onSurfaceVariant : null),
        ),
        const SizedBox(height: 2),
        urlClean.isEmpty
            ? Text(tr('ยังไม่ได้ใส่ลิงก์'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))
            : LauncherScopeLine(item: preview, center: true),
      ]),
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
    final scope = _editing ? widget.item!.scope : _scope;
    final preview = AppLauncherItem(id: 0, scope: scope, name: name.isEmpty ? '?' : name, url: urlClean, openMode: _mode, style: _style);
    final bg = _bg;
    InputDecoration deco(String label, String hint, String? error, IconData icon, {String? helper}) => InputDecoration(
          labelText: tr(label),
          hintText: hint,
          errorText: error,
          helperText: helper,
          suffixIcon: Icon(icon, size: 18, color: cs.onSurfaceVariant),
          filled: true,
          fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.35),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: cs.outlineVariant)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: cs.outlineVariant)),
        );

    return Scaffold(
      backgroundColor: theme.brightness == Brightness.dark ? null : const Color(0xFFF6F7F9),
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
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: [
          _hero(preview, name, urlClean),
          _section('ข้อมูลแอป', [
            TextField(
              key: const ValueKey('app-launcher-form-name'),
              controller: _name,
              maxLength: 60,
              onChanged: (_) => setState(() {}),
              decoration: deco('ชื่อแอป', tr('เช่น ระบบบัญชี'), nameError, LucideIcons300.type),
            ),
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('app-launcher-form-url'),
              controller: _url,
              focusNode: _urlFocus,
              keyboardType: TextInputType.url,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
              onEditingComplete: () {
                final c = normalizeLauncherUrl(_url.text);
                if (c.isNotEmpty) _url.text = c;
                FocusScope.of(context).unfocus();
              },
              decoration: deco('ลิงก์', 'isaac.moai-crm.com', urlError, LucideIcons300.link2, helper: tr('ใส่แค่โดเมนก็ได้ ระบบเติม https:// ให้')),
            ),
          ]),
          _section('เมื่อกดเปิด', [
            _OptionCards(
              key: const ValueKey('app-launcher-form-mode'),
              keyPrefix: 'app-launcher-form-mode',
              value: _mode,
              onChanged: (v) => setState(() => _mode = v),
              options: [
                _Opt('same', LucideIcons300.smartphone, tr('เปิดในแอป'), tr('บนเว็บ: สลับไปที่ระบบนี้ในแท็บเดิม · บนมือถือ: เปิดในแอป')),
                _Opt('new_tab', LucideIcons300.externalLink, tr('เปิดเบราว์เซอร์'), tr('บนเว็บ: เปิดแท็บใหม่ · บนมือถือ: เปิดเบราว์เซอร์')),
              ],
            ),
          ]),
          if (!_editing && widget.canManageCompany)
            _section('ใครเห็นแอปนี้', [
              _OptionCards(
                key: const ValueKey('app-launcher-form-scope'),
                keyPrefix: 'app-launcher-form-scope',
                value: _scope,
                onChanged: (v) => setState(() => _scope = v),
                options: [
                  _Opt('company', LucideIcons300.building2, tr('ทุกคนในบริษัท'), tr('สมาชิกทุกคนเห็นแอปนี้')),
                  _Opt('personal', LucideIcons300.user, tr('เฉพาะฉัน'), tr('เห็นคนเดียว ไม่กระทบคนอื่น')),
                ],
              ),
            ]),
          _section('ไอคอน', [
            Row(children: [
              Expanded(
                child: _fetchedFrom.isNotEmpty && _type == 'image' && _image != null
                    ? Row(key: const ValueKey('app-launcher-fetched-from'), children: [
                        Icon(LucideIcons300.check, size: 16, color: Colors.green.shade600),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            tr('ใช้ไอคอนจาก {host}').replaceAll('{host}', _fetchedFrom),
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                      ])
                    : const SizedBox.shrink(),
              ),
              OutlinedButton.icon(
                key: const ValueKey('app-launcher-fetch-icon'),
                onPressed: urlClean.isEmpty || _fetching ? null : () => _fetchIcon(),
                icon: _fetching
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(LucideIcons300.globe, size: 16),
                label: Text(tr(_fetching ? 'กำลังดึงไอคอน…' : 'ดึงไอคอนจากเว็บ')),
                style: OutlinedButton.styleFrom(shape: const StadiumBorder(), visualDensity: VisualDensity.compact),
              ),
            ]),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              key: const ValueKey('app-launcher-form-type'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: 'lucide', label: Text(tr('ไอคอน')), icon: const Icon(LucideIcons300.shapes, size: 16)),
                ButtonSegment(value: 'emoji', label: Text(tr('อีโมจิ')), icon: const Icon(LucideIcons300.smile, size: 16)),
                ButtonSegment(value: 'image', label: Text(tr('รูปภาพ')), icon: const Icon(LucideIcons300.image, size: 16)),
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
            const SizedBox(height: 12),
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
              InkWell(
                key: const ValueKey('app-launcher-pick-image'),
                onTap: _pickImage,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: cs.outlineVariant, width: 1.5),
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
                  ),
                  child: Row(children: [
                    _image != null
                        ? ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(_image!, width: 44, height: 44, fit: BoxFit.cover))
                        : Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                            child: Icon(LucideIcons300.imagePlus, color: cs.primary),
                          ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(tr(_image == null ? 'เลือกรูปจากเครื่อง' : 'เปลี่ยนรูป'), style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                        Text(tr('ครอบเป็นสี่เหลี่ยมจัตุรัสอัตโนมัติ'), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                      ]),
                    ),
                    Icon(LucideIcons300.chevronRight, color: cs.onSurfaceVariant),
                  ]),
                ),
              ),
            if (_type != 'image') ...[
              _sub('สีพื้น'),
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (final (i, p) in kLauncherColorPresets.indexed)
                  _Swatch(
                    key: ValueKey('app-launcher-color-$i'),
                    from: hexColor(p[0])!,
                    to: hexColor(bg['mode'] == 'solid' ? p[0] : p[1])!,
                    selected: bg['from'] == p[0] && (bg['mode'] == 'solid' || bg['to'] == p[1]),
                    onTap: () => _patch({
                      'bg': {...bg, 'from': p[0], 'to': p[1]},
                      'fg': readableOn(p[0]),
                    }),
                  ),
              ]),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [ButtonSegment(value: 'gradient', label: Text(tr('ไล่สี'))), ButtonSegment(value: 'solid', label: Text(tr('สีเรียบ')))],
                selected: {bg['mode'] == 'solid' ? 'solid' : 'gradient'},
                onSelectionChanged: (v) => _patch({'bg': {...bg, 'mode': v.first}}),
              ),
            ],
            _sub('รูปทรง'),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: 'rounded', label: Text(tr('มุมมน')), icon: const Icon(LucideIcons300.square, size: 16)),
                ButtonSegment(value: 'circle', label: Text(tr('วงกลม')), icon: const Icon(LucideIcons300.circle, size: 16)),
              ],
              selected: {_style['shape'] == 'circle' ? 'circle' : 'rounded'},
              onSelectionChanged: (v) => _patch({'shape': v.first}),
            ),
          ]),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(color: theme.scaffoldBackgroundColor, border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)))),
          child: FilledButton(
            key: const ValueKey('app-launcher-form-save'),
            onPressed: _busy ? null : _save,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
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

/// ผลของฟอร์มเมื่อผู้ใช้เลือก "ซ่อนแทน" ตอนจะลบแอปของบริษัท
class AppLauncherHideRequest {
  const AppLauncherHideRequest();
}

class _Opt {
  const _Opt(this.value, this.icon, this.title, this.desc);
  final String value;
  final IconData icon;
  final String title;
  final String desc;
}

/// การ์ดตัวเลือกแบบ radio — ไอคอน + หัวข้อ + คำอธิบาย (เหมือนเว็บ)
class _OptionCards extends StatelessWidget {
  const _OptionCards({super.key, required this.keyPrefix, required this.value, required this.onChanged, required this.options});
  final String keyPrefix;
  final String value;
  final ValueChanged<String> onChanged;
  final List<_Opt> options;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(children: [
      for (final (i, o) in options.indexed) ...[
        if (i > 0) const SizedBox(height: 8),
        Semantics(
          inMutuallyExclusiveGroup: true,
          checked: value == o.value,
          child: InkWell(
            key: ValueKey('$keyPrefix-${o.value}'),
            onTap: () => onChanged(o.value),
            borderRadius: BorderRadius.circular(16),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: value == o.value ? cs.primary.withValues(alpha: 0.07) : null,
                border: Border.all(color: value == o.value ? cs.primary : cs.outlineVariant, width: value == o.value ? 1.6 : 1),
              ),
              child: Row(children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: value == o.value ? cs.primary : cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(o.icon, size: 19, color: value == o.value ? cs.onPrimary : cs.onSurfaceVariant),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(o.title, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 1),
                    Text(o.desc, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
                const SizedBox(width: 8),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: value == o.value ? cs.primary : null,
                    border: Border.all(color: value == o.value ? cs.primary : cs.outline, width: 1.5),
                  ),
                  child: value == o.value ? Icon(LucideIcons300.check, size: 13, color: cs.onPrimary) : null,
                ),
              ]),
            ),
          ),
        ),
      ],
    ]);
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({super.key, required this.from, required this.to, required this.selected, required this.onTap});
  final Color from;
  final Color to;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: selected ? cs.primary : Colors.transparent, width: 2),
        ),
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [from, to]),
          ),
          child: selected ? const Icon(LucideIcons300.check, size: 16, color: Colors.white) : null,
        ),
      ),
    );
  }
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
