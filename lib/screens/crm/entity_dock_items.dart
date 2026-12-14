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

  /// The record's photos. Comment photos carry where they came from
  /// (`_comment_id`, `created_at`) so they can be deleted and grouped by day.
  List<Map<String, dynamic>> _recordPhotos() {
    if (widget.module == 'job') return jobEvidencePhotos(_row);
    return [
      for (final c in _comments)
        for (final a in commentAttachments(c))
          if (nxIsImageAttachment(a))
            {
              ...a,
              '_comment_id': c['id'],
              if (a['created_at'] == null && (c['created_at'] ?? c['createdtime']) != null) 'created_at': c['created_at'] ?? c['createdtime'],
              if (a['uploaded_by'] == null && (c['user_id'] ?? c['created_by']) != null) 'uploaded_by': c['user_id'] ?? c['created_by'],
            },
    ];
  }

  /// The photos button shows photos not on the server yet (orange).
  List<NxDockItem> _withPendingPhotos(List<NxDockItem> items) {
    final p = PhotoUploadCenter.instance.pendingFor(widget.module, _id);
    final waiting = p.active + p.waiting + p.failed;
    if (waiting == 0) return items;
    return [for (final i in items) i.id == 'photos' ? i.copyWith(warn: true) : i];
  }

  /// Delete photos that came with comments: each comment is saved again
  /// without them (its text stays). One left empty is deleted — or, with
  /// replies, keeps a short note (see [planCommentPhotoDelete]).
  Future<bool> _deleteCommentPhotos(List<Map<String, dynamic>> photos) async {
    final api = context.read<AppConfig>().apiClient;
    final messenger = ScaffoldMessenger.maybeOf(context);
    String key(Map<String, dynamic> a) => '${a['id'] ?? ''}|${nxAttachmentUrl(a)}';
    final steps = planCommentPhotoDelete(_comments, photos, removedNote: tr('ลบรูปแล้ว'), key: key);
    if (steps.isEmpty) return false;
    var ok = 0;
    Object? error;
    for (final s in steps) {
      try {
        if (s.delete) {
          await api.deleteEntityComment(widget.module, _id, s.commentId);
        } else {
          await api.updateEntityComment(widget.module, _id, s.commentId, s.body, attachments: s.keep);
        }
        ok++;
      } catch (err) {
        error = err;
      }
    }
    if (mounted) await _reloadComments();
    if (error != null) messenger?.showSnackBar(SnackBar(content: Text(tr(formatApiError(error)))));
    if (ok > 0) messenger?.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(tr('ลบ ${photos.length} รูปแล้ว'))));
    return ok > 0;
  }

  /// Scroll to a section of the primary tab (switching to it first).
  void _dockScroll(String id) {
    if (widget.module == 'case' && id == 'related') {
      _goTab('related');
      return;
    }
    final key = _dockAnchors[id] ?? _jobSections[id];
    if (!_wide && _tabsResolved() != _primaryTab) _goTab(_primaryTab);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = key?.currentContext;
      if (ctx == null || !mounted) return;
      // Case overview hides an empty manday card: say why instead of scrolling to nothing.
      final box = ctx.findRenderObject();
      if (widget.module == 'case' && id == 'manday' && box is RenderBox && box.hasSize && box.size.height < 24) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('ยังไม่ผูกสัญญาบริการกับเคสนี้'))));
        return;
      }
      Scrollable.ensureVisible(ctx, alignment: 0.06, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    });
  }

  Future<void> _openPhotos(bool canEdit) async {
    final job = widget.module == 'job';
    await openRecordPhotos(
      context,
      module: widget.module,
      id: _id,
      photos: _recordPhotos(),
      canEdit: canEdit,
      title: job ? 'รูปภาพงาน' : 'รูปภาพ',
      onDeleteMany: !canEdit || job ? null : _deleteCommentPhotos,
      // Text under each photo in the document (job): not chosen yet = the
      // template's old look (template 2 shows everything, template 1 the name).
      captionMode: job && '${_row['photo_caption_mode'] ?? ''}'.isNotEmpty ? '${_row['photo_caption_mode']}' : null,
      captionDefault: '${_row['template_key'] ?? ''}'.toLowerCase() == 'template2' ? 'full' : 'name',
      // May run after the photos page (or this page) was closed: an upload
      // that ends in the background.
      reload: () async {
        if (!mounted) return const [];
        await _reload();
        return mounted ? _recordPhotos() : const [];
      },
    );
  }

  /// "ลายเซ็น": sign what is still missing right away (one missing → its
  /// page; both → ask who signs); all signed → show the section.
  Future<void> _signJob(bool canEdit) async {
    final missing = jobReportMissing(_row, slots: _jc?.signatureSlots ?? const []);
    if (!canEdit || missing.isEmpty) {
      if (_journey) return _dockScroll('signatures');
      if (missing.isEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(tr('ลงนามครบแล้ว'))));
      }
      return;
    }
    var role = missing.first;
    if (missing.length > 1) {
      final picked = await showAppBottomSheet<String>(
        context: context,
        title: tr('ใครลงนาม?'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final r in missing)
              ListTile(
                key: ValueKey('job-sign-pick-$r'),
                leading: Icon(r == 'technician' ? NxI.wrench : NxI.user),
                title: Text(tr(jobSignerTitle(r).th)),
                subtitle: Text(jobSignerTitle(r).en),
                trailing: const Icon(NxI.caretRight, size: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                onTap: () => Navigator.of(context).pop(r),
              ),
          ]),
        ),
      );
      if (picked == null || !mounted) return;
      role = picked;
    }
    if (!mounted) return;
    final ok = await signJobReport(context, jobId: _id, row: _row, role: role);
    if (ok && mounted) await _reload();
  }

  Future<void> _openFollow() async {
    await showCaseFollowSheet(context, caseId: _id, following: _following);
    if (mounted) await _loadFollow();
  }

  Future<void> _openFiles() {
    return nxPush<void>(
      context,
      RecordFilesScreen(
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
    final activity = canEdit ? NxDockItem('activity', NxI.calendarPlus, 'นัดหมาย', () => _createLinkedActivity()) : null;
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
      if (aiOnNow(context)) NxDockItem('ask', NxI.sparkle, 'ถามไอแซค', () => context.push(AppRoutes.aiAsk(module: m, id: _id, title: title)), moreOnly: true),
      if (perms.canDelete) NxDockItem('delete', NxI.trash, 'ลบ', _confirmDelete, danger: true),
    ];

    // Customer review (link / on-site score) + internal QA: only when the
    // business has them on, and QA only for reviewers (the server refuses otherwise).
    final reviewItems = [
      if (canEdit && _reviewGate?.config.enabled == true)
        NxDockItem('review-request', NxI.star, 'ขอรีวิว', () async {
          await showRequestReviewSheet(context, module: m, id: _id, data: _reviewGate);
          if (mounted) _loadReviewGate();
        }, moreOnly: true),
      if (_reviewGate?.config.qaEnabled == true && _reviewGate?.canQa == true)
        NxDockItem('review-internal', NxI.shieldCheck, 'รีวิวภายใน', () async {
          await showInternalReviewSheet(context, module: m, id: _id, data: _reviewGate);
          if (mounted) _loadReviewGate();
        }, moreOnly: true),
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
          NxDockItem('signatures', NxI.signature, 'ลายเซ็น', () => _signJob(canEdit)),
          if (_journey) NxDockItem('report', NxI.clipboardText, 'รายงาน', () => _dockScroll('report')) else pdf,
          ?(primary ?? edit),
          if (_journey) NxDockItem('signatures-view', NxI.signature, 'ดูส่วนลายเซ็น', () => _dockScroll('signatures'), moreOnly: true),
          if (canEdit) NxDockItem('sign-link', NxI.link, 'ลิงก์ให้ลูกค้าเซ็น', () => openJobSignLink(context, jobId: _id, row: _row, onCreated: _reload), moreOnly: true),
          if (_journey) NxDockItem('pdf', NxI.filePdf, 'เอกสาร PDF', () => _hasDocumentTab ? _goTab('document') : openRecordDocument(context, m, {..._row, 'id': _id}), moreOnly: true),
          if (canEdit) NxDockItem('email', NxI.envelope, 'ส่งอีเมล', () => showDocEmailSheet(context, kind: 'job', id: _id, docNo: _row['job_no']?.toString()), moreOnly: true),
          if (_journey) ...[
            NxDockItem('activities', NxI.calendarCheck, 'กิจกรรม', () => _dockScroll('activities'), moreOnly: true),
            if (canEdit) NxDockItem('gen-activity', NxI.calendarPlus, 'สร้างกิจกรรม', () => _journeyAction('gen_activity'), moreOnly: true),
            NxDockItem('ops', NxI.wrench, 'งานภาคสนาม', () => _dockScroll('ops'), moreOnly: true),
          ],
          if (canInspect) NxDockItem('inspection', NxI.listChecks, 'ใบตรวจรับ', () => nxPush<void>(context, JobInspectionScreen(job: _row)), moreOnly: true),
          ...reviewItems,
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
          NxDockItem('lines', NxI.listChecks, 'รายการ', () => _journey ? _goTab('lines') : _dockScroll('lines')),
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
        final signed = '${_row['technician_signature'] ?? ''}'.trim().isNotEmpty;
        return [
          NxDockItem('checklist', NxI.listChecks, 'เช็กลิสต์', () => _goTab('checklist')),
          photosItem,
          if (canEdit && !signed)
            NxDockItem('sign', NxI.signature, 'ลายเซ็น', () async {
              if (await useMyInspectionSignature(context, _id) && mounted) await _reload();
            }),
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
          if (canEdit) NxDockItem('quote', NxI.receipt, 'ใบเสนอราคา', () => createDealQuotationFlow(context, _id, _openFromOps)),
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
            NxDockItem('follow', _following! ? NxI.bellRinging : NxI.bell, _following! ? 'กำลังติดตาม' : 'ติดตามเคส', _openFollow, moreOnly: true),
          NxDockItem('manday', NxI.calendarClock, 'แมนเดย์', () => showCaseMandaySheet(context, caseId: _id, row: _row, canEdit: canEdit), moreOnly: true),
          ...reviewItems,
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
          if (aiOnNow(context)) NxDockItem('ask', NxI.sparkle, 'ถามไอแซค', () => context.push(AppRoutes.aiAsk(module: m, id: _id, title: title)), moreOnly: true),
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
