part of 'entity_detail_screen.dart';

/// The record page's floating command dock ([NxRecordDock]): per module, the
/// most used commands one tap away (photos, signatures, next step …) so long
/// pages (a job with hundreds of photos) need no scrolling. Everything else is
/// under "เพิ่มเติม". Same permissions as the header menu.
extension _EntityDock on _EntityDetailScreenState {
  String? _firstValue(List<String> keys) {
    for (final k in keys) {
      final v = _row[k]?.toString().trim() ?? '';
      if (v.isNotEmpty && v != 'null') return v;
    }
    return null;
  }

  List<Map<String, dynamic>> get _commentFiles => [for (final c in _comments) ...commentAttachments(c)];

  List<Map<String, dynamic>> _recordPhotos() =>
      widget.module == 'job' ? jobEvidencePhotos(_row) : _commentFiles.where(nxIsImageAttachment).toList();

  /// Scroll to a section of the primary tab (switching to it first).
  void _dockScroll(String id) {
    final key = _dockAnchors[id] ?? _jobSections[id];
    if (!_wide && _tabsResolved() != _primaryTab) _goTab(_primaryTab);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = key?.currentContext;
      if (ctx == null || !mounted) return;
      Scrollable.ensureVisible(ctx, alignment: 0.06, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    });
  }

  Future<void> _openPhotos(bool canEdit) {
    return openRecordPhotos(
      context,
      module: widget.module,
      id: _id,
      photos: _recordPhotos(),
      canEdit: canEdit,
      title: widget.module == 'job' ? 'รูปภาพงาน' : 'รูปภาพ',
      reload: () async {
        await _reload();
        _jc?.load();
        return _recordPhotos();
      },
    );
  }

  Future<void> _openFiles() {
    return nxPush<void>(
      context,
      _RecordFilesPage(
        title: entityTitle(_row, module: widget.module),
        files: () => _comments,
        onAdd: _quickAttach,
      ),
    );
  }

  List<NxDockItem> _dockItems({required bool canEdit, required bool canConvert, required SessionState session, required EntityRowPerms perms}) {
    final m = widget.module;
    final loggedIn = context.read<AppConfig>().isLoggedIn;
    if (!loggedIn || _loading) return const [];
    final photos = _recordPhotos().length;
    final files = _commentFiles.length;
    final title = entityTitle(_row, module: m);
    final phone = _firstValue(const ['mobile_1st', 'mobile', 'phone', 'phone_1st', 'contact_mobile', 'account_mobile', 'tel']);
    final email = _firstValue(const ['email_1st', 'email', 'email1', 'contact_email', 'account_email']);
    final map = _firstValue(const ['lead_locationmap', 'locationmap', 'location', 'address_line1', 'service_location_map', 'latlng']);

    final call = phone == null ? null : NxDockItem('call', NxI.phoneCall, 'โทร', () => launchUrl(Uri(scheme: 'tel', path: phone)));
    final mail = email == null ? null : NxDockItem('mail', NxI.envelope, 'อีเมล', () => launchUrl(Uri(scheme: 'mailto', path: email)));
    final mapItem = map == null
        ? null
        : NxDockItem(
            'map',
            NxI.mapPin,
            'แผนที่',
            () => launchUrl(
              map.startsWith('http') ? Uri.parse(map) : Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': map}),
              mode: LaunchMode.externalApplication,
            ),
          );
    final photosItem = NxDockItem('photos', NxI.images, 'รูปภาพ', () => _openPhotos(canEdit), badge: photos);
    final activity = canEdit ? NxDockItem('activity', NxI.calendarPlus, 'สร้างกิจกรรม', () => _createLinkedActivity()) : null;
    final edit = canEdit ? NxDockItem('edit', NxI.pencilSimple, 'แก้ไข', () => _openEdit(context)) : null;
    final pdf = NxDockItem('pdf', NxI.filePdf, 'เอกสาร PDF', () => openRecordDocument(context, m, {..._row, 'id': _id}));
    final related = NxDockItem('related', NxI.arrowsLeftRight, 'รายการที่เกี่ยวข้อง', () => _dockScroll('related'), moreOnly: true);

    // Shared tail of "เพิ่มเติม": tags, files, edit, duplicate, share, Isaac, delete.
    List<NxDockItem> tail({bool withFiles = true, bool withEdit = true}) => [
      if (canEdit && _catalog.isNotEmpty) NxDockItem('tags', NxI.tag, 'แท็ก', _pickTags, moreOnly: true),
      if (withFiles) NxDockItem('files', NxI.paperclip, 'ไฟล์', _openFiles, badge: files, moreOnly: true),
      if (withEdit && edit != null) NxDockItem('edit', NxI.pencilSimple, 'แก้ไข', () => _openEdit(context), moreOnly: true),
      if (canEdit) NxDockItem('duplicate', NxI.copySimple, 'ทำซ้ำ', _duplicate, moreOnly: true),
      NxDockItem('share', NxI.shareNetwork, 'แชร์ลิงก์', _shareLink, moreOnly: true),
      NxDockItem('ask', NxI.sparkle, 'ถามไอแซค', () => context.push(AppRoutes.aiAsk(module: m, id: _id, title: title)), moreOnly: true),
      if (perms.canDelete) NxDockItem('delete', NxI.trash, 'ลบ', _confirmDelete, danger: true),
    ];

    switch (m) {
      case 'job':
        final jc = _jc;
        NxDockItem? primary;
        if (_journey && jc != null && canEdit && !_jBusy) {
          final next = jobNextAction(_row, jc.overview, canEdit: canEdit, requireReportSignatures: jc.requireBothSignatures, slots: jc.signatureSlots);
          final a = next.action;
          if (a != null && a != 'open_signatures') {
            primary = NxDockItem(
              'next-$a',
              switch (a) {
                'accept' => NxI.check,
                'close' => NxI.flag,
                'reopen' => NxI.arrowsClockwise,
                'gen_activity' => NxI.calendarPlus,
                'open_activities' => NxI.calendarCheck,
                _ => NxI.arrowRight,
              },
              actionLabel('job', a),
              () => _journeyAction(a),
              primary: true,
            );
          }
        }
        final canInspect = MenuAccess.allow(session, MenuAccess.inspection);
        return [
          photosItem,
          if (_journey) ...[
            NxDockItem('signatures', NxI.signature, 'ลายเซ็น', () => _dockScroll('signatures')),
            NxDockItem('report', NxI.clipboardText, 'รายงาน', () => _dockScroll('report')),
          ] else
            pdf,
          ?(primary ?? edit),
          if (_journey) NxDockItem('pdf', NxI.filePdf, 'เอกสาร PDF', () => _hasDocumentTab ? _goTab('document') : openRecordDocument(context, m, {..._row, 'id': _id}), moreOnly: true),
          if (canEdit) NxDockItem('email', NxI.envelope, 'ส่งอีเมล', () => showDocEmailSheet(context, kind: 'job', id: _id, docNo: _row['job_no']?.toString()), moreOnly: true),
          if (_journey) ...[
            NxDockItem('activities', NxI.calendarCheck, 'กิจกรรม', () => _dockScroll('activities'), moreOnly: true),
            if (canEdit) NxDockItem('gen-activity', NxI.calendarPlus, 'สร้างกิจกรรม', () => _journeyAction('gen_activity'), moreOnly: true),
            NxDockItem('ops', NxI.wrench, 'งานภาคสนาม', () => _dockScroll('ops'), moreOnly: true),
          ],
          if (canInspect) NxDockItem('inspection', NxI.listChecks, 'ใบตรวจรับ', () => nxPush<void>(context, JobInspectionScreen(job: _row)), moreOnly: true),
          ...tail(withEdit: primary != null),
        ];
      case 'quotation':
        final jc = _jc;
        NxDockItem? primary;
        if (_journey && jc != null && canEdit && !_jBusy) {
          final next = quotationNextAction(
            _row,
            meId: int.tryParse(session.userId ?? ''),
            hasJob: jc.linked('jobs').isNotEmpty,
            jobEnabled: MenuAccess.allow(session, MenuAccess.job),
            lineCount: jc.linesLoaded ? jc.lines.length : null,
            canEdit: canEdit,
            approvalRequired: jc.approvalRequired,
            customer: jc.customer,
            staleDays: jc.staleDays,
          );
          final a = next.action;
          if (a != null && a != 'send_email' && a != 'edit') {
            primary = NxDockItem(
              'next-$a',
              switch (a) {
                'submit_approval' || 'resend_approval' => NxI.shieldCheck,
                'approve' => NxI.check,
                'close_sale' || 'record_outcome' => NxI.flag,
                'create_job' || 'open_job' => NxI.wrench,
                'follow_up' => NxI.calendarPlus,
                _ => NxI.arrowRight,
              },
              actionLabel('quotation', a),
              () => _journeyAction(a),
              primary: true,
            );
          }
        }
        return [
          NxDockItem('document', NxI.fileText, 'เอกสาร', () => _hasDocumentTab ? _goTab('document') : openRecordDocument(context, m, {..._row, 'id': _id})),
          if (canEdit) NxDockItem('email', NxI.envelope, 'ส่งอีเมล', () => _journey ? _journeyAction('send_email') : showDocEmailSheet(context, kind: 'quotation', id: _id, docNo: _row['quotation_no']?.toString())),
          NxDockItem('lines', NxI.listChecks, 'รายการสินค้า', () => _journey ? _goTab('lines') : _dockScroll('lines')),
          ?(primary ?? edit),
          if (_journey) ...[
            NxDockItem('public-link', NxI.link, 'ลิงก์ลูกค้า', () => _journeyAction('public_link'), moreOnly: true),
            if (canEdit) ...[
              NxDockItem('edit-quotation', NxI.pencilSimple, 'แก้ไขใบเสนอราคา', () => _journeyAction('edit_quotation'), moreOnly: true),
              NxDockItem('revise', NxI.arrowsClockwise, 'สร้างฉบับแก้ไข', () => _journeyAction('revise'), moreOnly: true),
            ],
            if (jc != null && jc.revisions.length > 1) NxDockItem('compare', NxI.arrowsLeftRight, 'เทียบเวอร์ชัน', () => _journeyAction('compare_versions'), moreOnly: true),
            NxDockItem('approval', NxI.shieldCheck, 'สถานะอนุมัติ', () => _goTab('approval'), moreOnly: true),
          ],
          NxDockItem('photos', NxI.images, 'รูปภาพ', () => _openPhotos(canEdit), badge: photos, moreOnly: true),
          ...tail(withEdit: !_journey && primary != null),
          if (_journey && canEdit && !isQuotationFinished(_row)) NxDockItem('cancel', NxI.x, 'ยกเลิกใบเสนอราคา', () => _journeyAction('cancel'), danger: true),
        ];
      case 'inspection':
        return [
          NxDockItem('checklist', NxI.listChecks, 'เช็กลิสต์', () => _goTab('checklist')),
          photosItem,
          pdf,
          ?edit,
          ...tail(withEdit: false),
        ];
      case 'lead':
        return [
          ?call,
          ?mail,
          ?activity,
          if (canConvert) NxDockItem('convert', NxI.userCheck, 'แปลงเป็นลูกค้า', _convertLead, primary: true),
          ?mapItem,
          if (canEdit) NxDockItem('status', NxI.flag, 'เปลี่ยนสถานะ', _pickStatus, moreOnly: true),
          NxDockItem('photos', NxI.images, 'รูปภาพ', () => _openPhotos(canEdit), badge: photos, moreOnly: true),
          ...tail(),
        ];
      case 'contact':
      case 'account':
        return [
          ?call,
          ?mail,
          ?mapItem,
          ?activity,
          if (m == 'account') NxDockItem('manday', NxI.calendarClock, 'แมนเดย์', () => _dockScroll('manday'), moreOnly: true),
          related,
          NxDockItem('photos', NxI.images, 'รูปภาพ', () => _openPhotos(canEdit), badge: photos, moreOnly: true),
          ...tail(),
        ];
      case 'deal':
        final next = nextDealStage(_row['deal_stage']);
        final open = canEdit && !isClosedDealStage(_row['deal_stage']);
        return [
          if (canEdit) NxDockItem('quote', NxI.receipt, 'สร้างใบเสนอราคา', () => createDealQuotationFlow(context, _id, _openFromOps)),
          NxDockItem('lines', NxI.listChecks, 'สินค้า', () => _dockScroll('lines')),
          ?activity,
          if (open && next != null)
            NxDockItem('next-stage', NxI.arrowRight, 'ขั้นถัดไป', () => _changeStatus('deal_stage', next), primary: true),
          NxDockItem('deal-contacts', NxI.users, 'ผู้ติดต่อในดีล', () => _dockScroll('deal-contacts'), moreOnly: true),
          NxDockItem('pipeline', NxI.kanban, 'ไปป์ไลน์', () => nxPush<void>(context, const DealPipelineScreen()), moreOnly: true),
          NxDockItem('photos', NxI.images, 'รูปภาพ', () => _openPhotos(canEdit), badge: photos, moreOnly: true),
          ...tail(),
          if (open) NxDockItem('close-lost', NxI.x, 'ปิดแพ้', () => _changeStatus('deal_stage', kDealClosedLost), danger: true),
        ];
      case 'case':
        final acts = caseActions(_row['case_status']);
        final first = canEdit ? acts.where((a) => a != 'cancel').firstOrNull : null;
        return [
          if (canEdit)
            NxDockItem('create-job', NxI.wrench, 'สร้างใบสั่งงาน', () => createJobFromParentFlow(context, label: 'สร้างใบสั่งงานจากเคส', parentModule: 'case', parent: _row, onOpen: _openFromOps)),
          ?activity,
          NxDockItem('photos', NxI.images, 'รูป / ไฟล์', () => _openPhotos(canEdit), badge: photos),
          if (first != null)
            NxDockItem('case-$first', switch (first) { 'accept' => NxI.check, 'close' => NxI.flag, 'resume' => NxI.play, 'wait' => NxI.pause, _ => NxI.arrowRight }, caseActionLabel(first), () => _caseAction(first), primary: true),
          if (canEdit)
            for (final a in acts.where((a) => a != first && a != 'cancel'))
              NxDockItem('case-$a', switch (a) { 'wait' => NxI.pause, 'resume' => NxI.play, 'close' => NxI.flag, _ => NxI.arrowRight }, caseActionLabel(a), () => _caseAction(a), moreOnly: true),
          if (_following != null)
            NxDockItem('follow', _following! ? NxI.bellSlash : NxI.bellRinging, _following! ? 'เลิกติดตามเคส' : 'ติดตามเคส', _toggleFollow, moreOnly: true),
          NxDockItem('manday', NxI.calendarClock, 'แมนเดย์', () => _dockScroll('manday'), moreOnly: true),
          ...tail(withFiles: true),
          if (canEdit && acts.contains('cancel')) NxDockItem('case-cancel', NxI.x, caseActionLabel('cancel'), () => _caseAction('cancel'), danger: true),
        ];
      case 'service_contract':
        return [
          if (canEdit)
            NxDockItem(
              'create-job',
              NxI.wrench,
              'สร้างใบสั่งงาน',
              () => createJobFromParentFlow(context, label: 'สร้างใบสั่งงานจากสัญญา', parentModule: 'service_contract', parent: _row, onOpen: _openFromOps),
            ),
          NxDockItem('manday', NxI.calendarClock, 'แมนเดย์', () => _dockScroll('manday')),
          NxDockItem('photos', NxI.images, 'รูป / ไฟล์', () => _openPhotos(canEdit), badge: photos),
          ?edit,
          related,
          ...tail(withEdit: false),
        ];
      case 'asset':
        return [
          if (canEdit) NxDockItem('gen-jobs', NxI.wrench, 'สร้างงานตามรอบ', () => generateAssetJobsFlow(context, _id, _openFromOps)),
          NxDockItem('photos', NxI.images, 'รูป / ไฟล์', () => _openPhotos(canEdit), badge: photos),
          ?mapItem,
          ?edit,
          if (canEdit) NxDockItem('recompute', NxI.arrowClockwise, 'คำนวณรอบใหม่', _recomputeAsset, moreOnly: true),
          ...tail(withEdit: false),
        ];
      default:
        // product / service / service_location / skill / anything else.
        return [
          ?edit,
          if (canEdit) NxDockItem('duplicate', NxI.copySimple, 'ทำซ้ำ', _duplicate),
          NxDockItem('photos', NxI.images, 'รูป / ไฟล์', () => _openPhotos(canEdit), badge: photos),
          ?mapItem,
          if (canEdit && _catalog.isNotEmpty) NxDockItem('tags', NxI.tag, 'แท็ก', _pickTags, moreOnly: true),
          NxDockItem('share', NxI.shareNetwork, 'แชร์ลิงก์', _shareLink, moreOnly: true),
          NxDockItem('ask', NxI.sparkle, 'ถามไอแซค', () => context.push(AppRoutes.aiAsk(module: m, id: _id, title: title)), moreOnly: true),
          if (perms.canDelete) NxDockItem('delete', NxI.trash, 'ลบ', _confirmDelete, danger: true),
        ];
    }
  }

  void _openFromOps(String module, String id, {Map<String, dynamic>? row}) {
    nxPush<void>(context, row != null ? EntityDetailScreen(module: module, row: {...row, 'id': id}) : EntityByIdLoader(module: module, id: id));
  }

  Future<void> _recomputeAsset() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<AppConfig>().apiClient.recomputeAssetCycles(_id);
      messenger.showSnackBar(SnackBar(content: Text(tr('คำนวณรอบ PM / สอบเทียบใหม่แล้ว — ดึงลงเพื่อดูวันครบกำหนดล่าสุด'))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }
}

/// Every file of a record on one page (the dock's "ไฟล์").
class _RecordFilesPage extends StatefulWidget {
  const _RecordFilesPage({required this.title, required this.files, required this.onAdd});
  final String title;
  final List<Map<String, dynamic>> Function() files;
  final Future<void> Function() onAdd;

  @override
  State<_RecordFilesPage> createState() => _RecordFilesPageState();
}

class _RecordFilesPageState extends State<_RecordFilesPage> {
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
