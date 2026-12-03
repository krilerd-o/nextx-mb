import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../widgets/nx_app_header.dart';
import 'entity_detail_parts.dart';

/// Every file of a record on one page (the dock's "ไฟล์").
class RecordFilesScreen extends StatefulWidget {
  const RecordFilesScreen({super.key, required this.title, required this.files, required this.onAdd});
  final String title;
  final List<Map<String, dynamic>> Function() files;
  final Future<void> Function() onAdd;

  @override
  State<RecordFilesScreen> createState() => RecordFilesScreenState();
}

class RecordFilesScreenState extends State<RecordFilesScreen> {
  Future<void> _add() async {
    await widget.onAdd();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const ValueKey('record-files-page'),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(64),
        child: SafeArea(bottom: false, child: NxAppHeader(title: tr('ไฟล์ทั้งหมด'), subtitle: widget.title)),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [EntityFilesPanel(comments: widget.files(), onAdd: _add)],
      ),
    );
  }
}
