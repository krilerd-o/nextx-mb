import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/nx_number.dart';
import '../../services/api_client.dart';
import '../../widgets/nx_icons.dart';

/// Pick an existing file from File Manager (folders, then a file) → the file row (`id`, `file_name`, …).
Future<Map<String, dynamic>?> showOmniFileManagerPicker(BuildContext context) => showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => const _FileManagerSheet(),
    );

class _FileManagerSheet extends StatefulWidget {
  const _FileManagerSheet();

  @override
  State<_FileManagerSheet> createState() => _FileManagerSheetState();
}

class _FileManagerSheetState extends State<_FileManagerSheet> {
  final List<({String? id, String name})> _path = [(id: null, name: 'คลังไฟล์')];
  Future<({List<Map<String, dynamic>> folders, List<Map<String, dynamic>> files, List<Map<String, dynamic>> breadcrumb})>? _future;

  @override
  void initState() {
    super.initState();
    _open();
  }

  void _open() => _future = context.read<AppConfig>().apiClient.getFolderListing(folderId: _path.last.id);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(children: [
        SizedBox(
          height: 40,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (var i = 0; i < _path.length; i++) ...[
              if (i > 0) const Icon(NxI.caretRight, size: 16),
              TextButton(
                onPressed: i == _path.length - 1
                    ? null
                    : () => setState(() {
                          _path.removeRange(i + 1, _path.length);
                          _open();
                        }),
                child: Text(tr(_path[i].name)),
              ),
            ],
          ]),
        ),
        Expanded(
          child: FutureBuilder(
            future: _future,
            builder: (ctx, snap) {
              if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
              if (snap.hasError) return Center(child: Text(formatApiError(snap.error!)));
              final d = snap.data!;
              if (d.folders.isEmpty && d.files.isEmpty) return Center(child: Text(tr('โฟลเดอร์นี้ว่าง')));
              return ListView(children: [
                for (final f in d.folders)
                  ListTile(
                    leading: Icon(NxI.folder, color: theme.colorScheme.primary),
                    title: Text('${f['name'] ?? ''}'),
                    trailing: const Icon(NxI.caretRight, size: 18),
                    onTap: () => setState(() {
                      _path.add((id: '${f['id']}', name: '${f['name'] ?? ''}'));
                      _open();
                    }),
                  ),
                for (final f in d.files)
                  ListTile(
                    key: ValueKey('omni-fm-file-${f['id']}'),
                    leading: Icon('${f['mime_type'] ?? ''}'.startsWith('image/') ? NxI.image : NxI.file),
                    title: Text('${f['file_name'] ?? f['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: f['file_size'] == null ? null : Text(_size(f['file_size'])),
                    onTap: () => Navigator.pop(context, f),
                  ),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}

/// Text for one store coupon, ready to send (same wording as the web content picker, with the discount).
String omniCouponText(Map<String, dynamic> c) {
  final code = '${c['code'] ?? c['coupon_code'] ?? ''}';
  final v = num.tryParse('${c['discount_value'] ?? ''}');
  final pct = '${c['discount_type'] ?? ''}'.toLowerCase().startsWith('percent');
  final discount = v == null ? '' : (pct ? 'ลด ${v % 1 == 0 ? v.toInt() : v}%' : 'ลด ${nxBaht(v)}');
  final min = num.tryParse('${c['min_subtotal'] ?? ''}');
  final ends = DateTime.tryParse('${c['ends_at'] ?? ''}');
  return [
    '🎟️ คูปอง${discount.isEmpty ? '' : ' $discount'}${min != null && min > 0 ? ' (ขั้นต่ำ ${nxBaht(min)})' : ''}',
    'โค้ด: $code',
    if (ends != null) 'ใช้ได้ถึง ${ends.day}/${ends.month}/${ends.year + 543}',
  ].join('\n');
}

/// Store coupons that are still valid → the text to put in the composer.
Future<String?> showOmniCouponPicker(BuildContext context) => showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.6,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: ctx.read<AppConfig>().apiClient.getOmniCoupons(),
          builder: (ctx, snap) {
            if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            final list = snap.data ?? const [];
            if (snap.hasError || list.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(tr(snap.hasError ? 'ร้านค้าออนไลน์ยังไม่ได้เปิด หรือไม่มีสิทธิ์ดูคูปอง' : 'ยังไม่มีคูปองที่ใช้ได้'), textAlign: TextAlign.center),
                ),
              );
            }
            return ListView(children: [
              Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(tr('เลือกคูปองส่งให้ลูกค้า'), style: Theme.of(ctx).textTheme.titleMedium)),
              for (final c in list)
                ListTile(
                  key: ValueKey('omni-coupon-${c['id']}'),
                  leading: const Icon(NxI.ticket),
                  title: Text('${c['code'] ?? ''}'),
                  subtitle: Text(omniCouponText(c).split('\n').first),
                  onTap: () => Navigator.pop(ctx, omniCouponText(c)),
                ),
            ]);
          },
        ),
      ),
    );

String _size(dynamic raw) {
  final n = num.tryParse('${raw ?? ''}') ?? 0;
  if (n >= 1024 * 1024) return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
  if (n >= 1024) return '${(n / 1024).toStringAsFixed(0)} KB';
  return '${n.toInt()} B';
}

/// When closing a chat: pick why (business list), or skip. Null = cancelled; '' = closed without a reason.
Future<String?> showOmniCloseReasonPicker(BuildContext context, List<String> reasons) => showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(tr('ปิดเรื่องเพราะอะไร'), style: Theme.of(ctx).textTheme.titleMedium),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final r in reasons)
                ActionChip(key: ValueKey('omni-close-reason-$r'), label: Text(tr(r)), onPressed: () => Navigator.pop(ctx, r)),
            ]),
          ),
          const SizedBox(height: 8),
          TextButton(key: const ValueKey('omni-close-skip'), onPressed: () => Navigator.pop(ctx, ''), child: Text(tr('ปิดโดยไม่ระบุเหตุผล'))),
          const SizedBox(height: 8),
        ]),
      ),
    );
