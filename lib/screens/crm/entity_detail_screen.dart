import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../chat/room/chat_message_actions.dart' show showChatShareRecordSheet;
import '../omni/omni_record_chats_section.dart';
import '../../core/ai_switch.dart';
import '../../core/nx_transitions.dart';
import '../../core/navigation/app_routes.dart';
import '../../widgets/nx_scroll_scaffold.dart';
import '../../widgets/nx_confirm_sheet.dart';
import 'package:provider/provider.dart';

import '../../core/app_config.dart';
import '../../core/entity_display.dart';
import '../../core/menu_access.dart';
import '../../core/session_state.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../../services/photo_pipeline.dart' show PhotoTarget;
import '../../services/photo_upload_center.dart';
import '../../widgets/fields/field_ui_type.dart';
import '../../widgets/fields/nx_entity_form.dart';
import '../../widgets/fields/field_validate.dart';
import '../../core/entity_form_rules.dart';
import '../../widgets/fields/nx_field_value.dart';
import '../../widgets/fields/nx_lift_sheet.dart';
import '../../widgets/fields/nx_pick_option.dart';
import '../../widgets/nx_app_header.dart';
import '../../widgets/nx_hero_cta.dart';
import '../../widgets/fields/nx_field_chrome.dart';
import '../../widgets/nx_icons.dart';
import '../../widgets/case_channel_avatar.dart';
import '../../widgets/record_share_sheet.dart';
import '../../widgets/record_tag_sheet.dart';
import '../fsm/case_sheets.dart';
import '../../core/effects.dart';
import '../../widgets/nx_avatar.dart';
import '../../widgets/nx_skeleton.dart';
import '../../widgets/nx_surface_card.dart';
import '../deep_link_loaders.dart';
import '../jobs/job_inspection_screen.dart';
import 'entity_detail_parts.dart';
import 'entity_record_actions.dart';
import 'lead_convert_sheet.dart';
import 'entity_ops.dart';
import '../../core/error_reporting.dart';
import '../../core/i18n.dart';
import '../../core/recent_records.dart';
import '../../core/detail_fields_pref.dart';
import '../../core/journey_rules.dart';
import '../../core/service_journey.dart';
import '../../core/status_labels.dart';
import '../journey/case_flows.dart';
import '../docs/document_preview.dart';
import '../docs/document_tab.dart';
import '../../core/deal_stage.dart';
import '../fsm/contract_flows.dart';
import '../fsm/case_header.dart';
import '../fsm/case_overview_tab.dart';
import '../fsm/case_work_store.dart';
import '../fsm/case_relations_tab.dart';
import '../fsm/case_work_tab.dart';
import '../fsm/service_more.dart';
import 'entity_share_sheet.dart';
import '../fsm/inspection_lines.dart';
import '../fsm/inspection_summary.dart';
import '../journey/job_journey.dart';
import '../journey/job_report_signatures.dart' show handleJobCloseSignatureError, jobSignerTitle, signJobReport;
import '../journey/job_sign_link.dart' show openJobSignLink;
import '../journey/journey_controller.dart';
import '../journey/journey_widgets.dart';
import '../../widgets/nx_scroll_tabs.dart';
import '../journey/quotation_journey.dart';
import '../calendar/activity_detail_screen.dart';
import '../calendar/activity_form_screen.dart';
import '../../widgets/nx_refresh.dart';
import '../../widgets/nx_refresh_bar.dart';
import '../../core/nx_swr_cache.dart';
import '../lead_register/lead_responses_of_lead_section.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../widgets/nx_attachments.dart' show nxIsImageAttachment, nxAttachmentUrl;
import '../../widgets/nx_record_dock.dart';
import '../../widgets/review/internal_review_sheet.dart';
import '../../widgets/review/request_review_sheet.dart';
import '../../widgets/review/review_summary_section.dart';
import '../../widgets/app_bottom_sheet.dart' show showAppBottomSheet;
import '../docs/doc_email_sheet.dart';
import '../journey/journey_photos.dart' show jobEvidencePhotos;
import '../journey/record_photos_screen.dart';
import 'deal_pipeline_screen.dart';

import 'record_files_screen.dart';

part 'entity_dock_items.dart';

/// [NxSwrCache] key of a record (`GET /api/entity/:module/:id`); deep links and
/// the detail page share it.
String entityRecordCacheKey(String module, String id) => NxSwrCache.key('/api/entity/$module/$id');

/// Everything the record page showed last time (record, comments, tags, schema).
typedef _DetailSnapshot = ({
  Map<String, dynamic> row,
  List<Map<String, dynamic>> comments,
  List<Map<String, dynamic>> tags,
  List<Map<String, dynamic>> catalog,
  List<Map<String, dynamic>> fields,
  Map<String, List<Map<String, dynamic>>> picklists,
});

String _snapshotKey(String module, String id) => NxSwrCache.key('/api/entity/$module/$id', query: const {'view': 'detail'});

class EntityDetailScreen extends StatefulWidget {
  const EntityDetailScreen({super.key, required this.module, required this.row, this.embedded = false, this.onDeleted, this.initialTab, this.focusCommentId});

  /// Open on this tab (e.g. 'approval' from an approval notification).
  final String? initialTab;

  /// Comment to highlight on the comments tab (mention notification).
  final String? focusCommentId;

  final String module;
  final Map<String, dynamic> row;

  /// Embedded (two-pane): close the pane after a delete.
  final VoidCallback? onDeleted;
  final bool embedded;

  @override
  State<EntityDetailScreen> createState() => _EntityDetailScreenState();
}

class _EntityDetailScreenState extends State<EntityDetailScreen> {
  List<Map<String, dynamic>> _comments = [];
  List<Map<String, dynamic>> _tags = [];
  List<Map<String, dynamic>> _catalog = [];
  List<Map<String, dynamic>> _fields = [];
  Map<String, List<Map<String, dynamic>>> _picklists = {};
  bool _loading = true;
  Object? _error;
  late Map<String, dynamic> _row;
  List<Map<String, dynamic>> _timeline = [];
  bool _timelineLoading = false;
  bool _timelineLoaded = false;

  String get _id => strId(widget.row['id']);

  /// Service Journey page (job / quotation on servers that support it).
  bool _journey = false;
  JourneyController? _jc;
  bool _jBusy = false;

  /// Current tab id (tabs differ per module / journey).
  late String _tabId = widget.initialTab ?? (widget.module == 'inspection' ? 'insp-summary' : (widget.module == 'case' ? 'overview' : 'info'));

  /// Comments tab: composer state (sticky at the bottom while the tab is open).
  late final NxCommentsController _commentsCtl;

  /// Answers that came while the page was still sliding in, shown together once it stops —
  /// each one rebuilds the whole record, so one by one they made the opening stutter.
  List<VoidCallback>? _arrived;

  Future<void> _show(VoidCallback change) async {
    final waiting = _arrived;
    if (waiting != null) {
      waiting.add(change);
      return;
    }
    final moving = nxAfterTransition();
    if (moving == null) {
      if (mounted) setState(change);
      return;
    }
    final batch = _arrived = [change];
    await moving;
    _arrived = null;
    if (!mounted) return;
    setState(() {
      for (final c in batch) {
        c();
      }
    });
  }

  /// After posting / editing / deleting a comment: only the comments are fetched again.
  Future<void> _reloadComments() async {
    try {
      final list = await context.read<AppConfig>().apiClient.getEntityComments(widget.module, _id);
      if (mounted) setState(() => _comments = list);
    } catch (e, s) {
      ErrorReporting.report(e, s);
    }
  }

  /// Showing the last visit's data while the fresh record loads.
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _row = Map<String, dynamic>.from(widget.row);
    // Visited before: show that page at once and refresh it in the background.
    final snap = NxSwrCache.instance.peek<_DetailSnapshot>(_snapshotKey(widget.module, _id));
    if (snap != null) {
      _row = {...snap.row, ..._row, ...snap.row};
      _comments = snap.comments;
      _tags = snap.tags;
      _catalog = snap.catalog;
      _fields = snap.fields;
      _picklists = snap.picklists;
      _loading = false;
    }
    _commentsCtl = entityCommentsController(context, module: widget.module, id: _id, onChanged: _reloadComments);
    // Photos sent in the background (photos page closed, saved queue drained):
    // refresh the record so its photo count and grid follow.
    _uploadedSub = PhotoUploadCenter.instance.uploaded.listen((t) {
      if (!mounted || t.module != widget.module || t.id != _id) return;
      _uploadReload?.cancel();
      _uploadReload = Timer(const Duration(milliseconds: 600), () {
        if (mounted) _reload();
      });
    });
    _reload();
    // Opened straight on the history tab (deep link / "ดูประวัติ"): load it now,
    // since only switching tabs loads it otherwise.
    if (_tabId == 'history') WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _loadTimeline(); });
    // Review notifications (`?section=review`): jump to the review card.
    // (Cases have their own รีวิว tab: initialTab opens it directly.)
    if (widget.initialTab == 'review' && widget.module != 'case') WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToReviewWhenReady());
    _probeJourney();
    if ((widget.module == 'case' || widget.module == 'job') && context.read<AppConfig>().isLoggedIn && _id.isNotEmpty) _loadReviewGate();
    if (widget.module == 'case') {
      _loadFollow();
      if (context.read<AppConfig>().isLoggedIn && _id.isNotEmpty) {
        _caseWork = CaseWorkStore(api: context.read<AppConfig>().apiClient, caseId: _id)..addListener(_onCaseWork);
        _caseWork!.reload();
        _loadRelatedCount();
      }
    }
    if (context.read<AppConfig>().isLoggedIn) {
      context
          .read<AppConfig>()
          .apiClient
          .getUsersCached()
          .then((u) {
            _show(() => _users = u);
          })
          .catchError((_) {});
    }
  }

  /// Business users (cached) so owner/assignee fields show names, not ids.
  List<Map<String, dynamic>> _users = const [];

  final _heroScroll = ScrollController();
  final _paneScroll = ScrollController();
  final _leftScroll = ScrollController();

  StreamSubscription<PhotoTarget>? _uploadedSub;
  Timer? _uploadReload;

  /// Case: the work shared by ภาพรวม / งาน / the tab badge, the related
  /// count, the work tab's filter and a token that reloads the tabs.
  CaseWorkStore? _caseWork;
  int _caseOpenWork = 0;
  int? _relatedCount;
  String _workFilter = 'all';
  int _caseReloadToken = 0;

  void _onCaseWork() {
    final n = _caseWork?.openCount ?? 0;
    if (n != _caseOpenWork) _show(() => _caseOpenWork = n);
  }

  Future<void> _loadRelatedCount() async {
    final n = await caseRelationsTotal(context.read<AppConfig>().apiClient, _id);
    if (n != null) await _show(() => _relatedCount = n);
  }

  void _openCaseWork(String filter) {
    setState(() {
      _workFilter = filter;
      _tabId = 'work';
    });
  }

  @override
  void dispose() {
    _caseWork?.removeListener(_onCaseWork);
    _caseWork?.dispose();
    _uploadedSub?.cancel();
    _uploadReload?.cancel();
    _heroScroll.dispose();
    _paneScroll.dispose();
    _leftScroll.dispose();
    _jc?.dispose();
    _commentsCtl.dispose();
    super.dispose();
  }

  Future<void> _probeJourney() async {
    if (!ServiceJourney.handles(widget.module)) return;
    final config = context.read<AppConfig>();
    if (!config.isLoggedIn) return;
    final ok = await ServiceJourney.supported(config.apiClient);
    if (!ok || !mounted) return;
    final jc = JourneyController(api: config.apiClient, module: widget.module, id: _id)..addListener(_onJourney);
    final first = widget.initialTab ?? 'summary';
    setState(() {
      _journey = true;
      _jc = jc;
      _tabId = _jobSections.containsKey(first) && widget.module == 'job' ? 'summary' : first;
    });
    jc.load();
    // Opened on a section that now lives in the job summary (old links).
    if (widget.module == 'job' && _jobSections.containsKey(first)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => Future<void>.delayed(const Duration(milliseconds: 400), () => _scrollToSection(first)));
    }
  }

  /// Job summary sections that used to be tabs (ปฏิบัติงาน / กิจกรรม / ลายเซ็น).
  final Map<String, GlobalKey> _jobSections = {
    'ops': GlobalKey(),
    'activities': GlobalKey(),
    'signatures': GlobalKey(),
    'photos': GlobalKey(),
    'report': GlobalKey(),
    'review': GlobalKey(),
  };

  /// Info-tab sections the record dock scrolls to.
  final Map<String, GlobalKey> _dockAnchors = {'lines': GlobalKey(), 'deal-contacts': GlobalKey(), 'manday': GlobalKey(), 'related': GlobalKey(), 'review': GlobalKey()};

  void _scrollToSection(String id) {
    // No "งานสนาม" card (no Workspace / Inspection menu): นัดหมาย / ช่าง go to
    // the activities, where the visit is created.
    final ctx = _jobSections[id]?.currentContext ?? (id == 'ops' ? _jobSections['activities']?.currentContext : null);
    if (ctx == null || !mounted) return;
    Scrollable.ensureVisible(ctx, alignment: 0.06, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
  }

  /// Scroll to the review card once the record (and the card) is laid out:
  /// retries for a few seconds, then once more after the card loaded its data.
  void _scrollToReviewWhenReady([int attempt = 0]) {
    if (!mounted || attempt > 14) return;
    final ctx = _jobSections['review']?.currentContext ?? _dockAnchors['review']?.currentContext;
    if (ctx == null || _loading) {
      Future<void>.delayed(const Duration(milliseconds: 350), () => _scrollToReviewWhenReady(attempt + 1));
      return;
    }
    Scrollable.ensureVisible(ctx, alignment: 0.06, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      final c = _jobSections['review']?.currentContext ?? _dockAnchors['review']?.currentContext;
      if (mounted && c != null && c.mounted) Scrollable.ensureVisible(c, alignment: 0.06, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
    });
  }

  void _onJourney() {
    _show(() {});
  }

  void _goTab(String id) {
    if (_journey && widget.module == 'job' && _jobSections.containsKey(id)) {
      // Merged into the summary: stay there and scroll to the section.
      if (!_wide) setState(() => _tabId = 'summary');
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSection(id));
      return;
    }
    setState(() {
      _tabId = id;
      if (id == 'work') _workFilter = 'all';
    });
    if (id == 'history') _loadTimeline();
  }

  void _openRecord(String module, String id) {
    nxPush<void>(context, module == 'activity' ? ActivityByIdLoader(id: id) : EntityByIdLoader(module: module, id: id));
  }

  List<({String value, String label})> _pickOptions(String key) => [
    for (final o in _picklists[key] ?? const <Map<String, dynamic>>[])
      () {
        final p = NxPickOption.fromMap(o);
        return (value: p.value, label: p.label);
      }(),
  ];

  /// Next-step / stage / bar action on a journey page.
  Future<void> _journeyAction(String action) async {
    final jc = _jc;
    if (jc == null || _jBusy) return;
    setState(() => _jBusy = true);
    var changed = false;
    try {
      if (widget.module == 'job') {
        changed = await runJobAction(context, action: action, row: _row, ctrl: jc, goTab: _goTab);
      } else {
        changed = await runQuotationAction(
          context,
          action: action,
          row: _row,
          ctrl: jc,
          goTab: _goTab,
          open: _openRecord,
          edit: () => _openEdit(context),
          followUp: () => _createLinkedActivity(),
          winReasons: _pickOptions('quotation_win_reason'),
          lostReasons: _pickOptions('quotation_lost_reason'),
        );
      }
    } finally {
      if (mounted) setState(() => _jBusy = false);
    }
    if (changed && mounted) {
      _timelineLoaded = false;
      await _reload();
    }
  }

  /// Tabs: (id, label). Journey pages are shorter and start at "สรุป".
  /// Wide (tablet / unfolded) layout: the primary tab sits in the left pane.
  bool _wide = false;
  String get _primaryTab => _journey ? 'summary' : (widget.module == 'inspection' ? 'insp-summary' : (widget.module == 'case' ? 'overview' : 'info'));

  List<(String, String)> _tabs() {
    final all = _allTabs();
    if (!_wide) return all;
    final rest = all.where((t) => t.$1 != _primaryTab).toList();
    return rest.isEmpty ? all : rest;
  }

  List<(String, String)> _allTabs() {
    const comments = 'คอมเม้นท์';
    // เอกสาร: the web's template document (quotation / job), for users who have the menu.
    final doc = _hasDocumentTab ? [('document', 'เอกสาร')] : const <(String, String)>[];
    if (_journey && widget.module == 'job') {
      // ปฏิบัติงาน / กิจกรรม / ลายเซ็น are sections of the summary page.
      return [('summary', 'สรุป'), ...doc, ('info', 'ข้อมูล'), ('comments', comments), ('history', 'ประวัติ')];
    }
    if (_journey && widget.module == 'quotation') {
      return [('summary', 'สรุป'), ...doc, ('lines', 'รายการ'), ('approval', 'อนุมัติ'), ('activities', 'กิจกรรม'), ('info', 'ข้อมูล'), ('comments', comments), ('history', 'ประวัติ')];
    }
    if (widget.module == 'case') {
      // The web's case tabs (caseDetailTabConfig.js).
      return [('overview', 'ภาพรวม'), ('info', 'รายละเอียด'), ('work', 'งาน'), ('related', 'เกี่ยวข้อง'), ('review', 'รีวิว'), ('history', 'ไทม์ไลน์'), ('comments', 'ความคิดเห็น')];
    }
    return [if (widget.module == 'inspection') ...[('insp-summary', 'สรุป'), ('checklist', 'รายการตรวจ')], ('info', 'ข้อมูล'), ...doc, ('comments', comments), if (widget.module != 'activity') ('activities', 'กิจกรรม'), ('history', 'ประวัติ')];
  }

  bool get _hasDocumentTab =>
      (widget.module == 'quotation' || widget.module == 'job') && MenuAccess.allow(context.read<AppConfig>().session, widget.module);

  /// Case watchers: whether I follow this case (server supports cases only).
  bool? _following;
  Future<Map<String, String>>? _caseUsers;

  /// Review settings and my QA right for this record: "ขอรีวิว" / "รีวิวภายใน"
  /// show only when the business has them on (and I may do internal QA).
  ReviewRecordData? _reviewGate;

  Future<void> _loadReviewGate() async {
    try {
      final d = await context.read<AppConfig>().apiClient.getRecordReview(widget.module, _id);
      await _show(() => _reviewGate = d);
    } catch (_) {}
  }

  Future<void> _loadFollow() async {
    try {
      final w = await context.read<AppConfig>().apiClient.getCaseWatchers(_id);
      await _show(() => _following = w['following'] == true);
    } catch (_) {}
  }

  /// Web link to this record (opens NEXTX on the web, or this app via deep link).
  Future<void> _shareLink() async {
    final base = Uri.tryParse(context.read<AppConfig>().apiBaseUrl);
    if (base == null) return;
    final url = base.replace(path: '/modules/${widget.module}/view/$_id', query: null).toString();
    final title = entityTitle(_row, module: widget.module);
    await showRecordShareSheet(context, title: title, subtitle: '${_row['${widget.module}_no'] ?? ''}'.replaceAll('null', ''), url: url);
  }

  /// Opened records feed Home's "เปิดล่าสุด".
  void _rememberRecent() {
    final config = context.read<AppConfig>();
    RecentRecords.instance.add(
      config.businessScope,
      module: widget.module,
      id: _id,
      title: entityTitle(_row, module: widget.module),
    );
  }

  Future<bool?> _createLinkedActivity() {
    return nxPush<bool>(
      context,
      ActivityFormScreen(
        title: 'สร้างนัดหมาย',
        initial: {
          'related_module': widget.module,
          'related_id': int.tryParse(_id) ?? _id,
          'subject': entityTitle(_row, module: widget.module),
          'customer_name': entityTitle(_row, module: widget.module),
          'activitytype': 'Visit',
          for (final k in const ['email', 'email1', 'email_1st'])
            if (_row[k] != null && '${_row[k]}'.isNotEmpty) 'customer_email': _row[k],
          for (final k in const ['mobile', 'mobile_1st', 'phone'])
            if (_row[k] != null && '${_row[k]}'.isNotEmpty) 'customer_mobile': _row[k],
          if (_row['account_name'] != null) 'account_name': _row['account_name'],
        },
      ),
      root: true,
    );
  }

  void _remember() {
    final cache = NxSwrCache.instance;
    cache.put<Map<String, dynamic>>(entityRecordCacheKey(widget.module, _id), _row);
    cache.put<_DetailSnapshot>(_snapshotKey(widget.module, _id), (
      row: _row,
      comments: _comments,
      tags: _tags,
      catalog: _catalog,
      fields: _fields,
      picklists: _picklists,
    ));
  }

  /// Pull to refresh: the record, and on a case also its work, relations,
  /// worklogs and activities (tabs keep their data between switches otherwise).
  Future<void> _pullRefresh() async {
    if (widget.module == 'case' && _caseWork != null) {
      setState(() => _caseReloadToken++);
      _timelineLoaded = false;
      await Future.wait([_reload(), _caseWork!.reload(), _loadRelatedCount()]);
      return;
    }
    await _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = _comments.isEmpty && _fields.isEmpty;
      _refreshing = !_loading;
      _error = null;
    });
    if (!context.read<AppConfig>().isLoggedIn) {
      setState(() => _loading = false);
      return;
    }
    final api = context.read<AppConfig>().apiClient;
    // All five requests start together (they were awaited one after another); the
    // record shows as soon as it arrives, the rest fills in when it is all in.
    Future<T?> soft<T>(Future<T> f, {bool report = false}) => f.then<T?>((v) => v, onError: (Object e, StackTrace s) {
          if (report) ErrorReporting.report(e, s);
          return null;
        });
    final commentsF = soft(api.getEntityComments(widget.module, _id));
    final tagsF = soft(api.getEntityTags(widget.module, _id));
    final catalogF = soft(api.getTags(module: widget.module), report: true);
    final schemaF = soft(api.getFieldSchema(widget.module), report: true);
    var restIn = false;
    unawaited(Future.wait<Object?>([commentsF, tagsF, catalogF, schemaF]).then((_) => restIn = true));
    final Map<String, dynamic> record;
    try {
      record = await api.getEntity(widget.module, _id);
      if (nxAfterTransition() case final moving?) await moving;
    } catch (e) {
      if (nxAfterTransition() case final moving?) await moving;
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
        _refreshing = false;
      });
      return;
    }
    if (!mounted) return;
    // The journey loads itself when it is first probed; later reloads (after an action) refresh it.
    if (_reloadedOnce) _jc?.load();
    _reloadedOnce = true;
    final schemaReady = _fields.isNotEmpty;
    void showRecord() {
      if (record.isNotEmpty) _row = {..._row, ...record};
      // Fields already known (reload / cached schema): no need to wait for the rest.
      if (schemaReady) _loading = false;
    }

    // Everything already here (the page was still sliding in): one rebuild for all of it.
    final together = restIn;
    if (!together) setState(showRecord);
    _rememberRecent();
    final comments = await commentsF;
    final tags = await tagsF;
    final catalog = await catalogF;
    final schema = await schemaF;
    if (!mounted) return;
    setState(() {
      if (together) showRecord();
      if (comments != null) _comments = comments;
      if (tags != null) _tags = tags;
      if (catalog != null) _catalog = catalog;
      if (schema != null) {
        _fields = schema.fields;
        _picklists = schema.picklists;
      }
      _loading = false;
      _refreshing = false;
    });
    _remember();
  }

  /// The first [_reload] has run (the journey controller loads itself on its first probe).
  bool _reloadedOnce = false;

  Future<void> _loadTimeline({bool force = false}) async {
    if ((_timelineLoaded && !force) || _timelineLoading) return;
    setState(() => _timelineLoading = true);
    try {
      final api = context.read<AppConfig>().apiClient;
      final rows = await api.getEntityTimeline(widget.module, _id);
      if (!mounted) return;
      await _resolveTimelineRefs(api, rows);
      if (!mounted) return;
      setState(() {
        _timeline = rows;
        _timelineLoaded = true;
      });
    } catch (e, s) {
      ErrorReporting.report(e, s);
    } finally {
      if (mounted) setState(() => _timelineLoading = false);
    }
  }

  String _valueLabel(String field, String value) {
    for (final o in _picklists[field] ?? const <Map<String, dynamic>>[]) {
      final p = NxPickOption.fromMap(o);
      if (p.value == value) return p.label;
    }
    final related = _timelineRefModule(field);
    if (related != null) return _refNames['$related:$value'] ?? value;
    return value;
  }

  /// History field label from the module's field metadata ('' when unknown).
  String _historyFieldLabel(String field) {
    for (final f in _fields) {
      if (fieldName(f) == field) return fieldLabel(f);
    }
    return '';
  }

  /// Record names for ids in the history (`1591 → 1592` becomes account names).
  final Map<String, String> _refNames = {};

  /// Module a history field links to (account_id → account), or null.
  String? _timelineRefModule(String field) {
    for (final f in _fields) {
      if (fieldName(f) == field) {
        final m = resolveFieldUiType(f).entityModule;
        if (m != null) return m;
        break;
      }
    }
    return _relatedModuleForField(field);
  }

  /// Looks up the names of linked records whose ids appear in field changes.
  Future<void> _resolveTimelineRefs(ApiClient api, List<Map<String, dynamic>> rows) async {
    final todo = <String, ({String module, String id})>{};
    for (final e in rows) {
      if (e['type']?.toString() != 'field_change') continue;
      final module = _timelineRefModule('${e['field_name'] ?? ''}');
      if (module == null) continue;
      for (final v in [e['old_value'], e['new_value']]) {
        final id = '${v ?? ''}'.trim();
        final key = '$module:$id';
        if (lookLikeId(id) && !_refNames.containsKey(key)) todo[key] = (module: module, id: id);
      }
    }
    if (todo.isEmpty) return;
    void remember(String key, String id, String module, Map<String, dynamic> row) {
      final title = entityTitle(row, module: module);
      if (title.isNotEmpty && title != 'รายการ' && title != 'ID $id') _refNames[key] = title;
    }

    // One `?ids=` list call per module (deduplicated above, name columns only) instead of a
    // record read per id.
    final byModule = <String, List<String>>{};
    for (final t in todo.values) {
      byModule.putIfAbsent(t.module, () => []).add(t.id);
    }
    final found = <String>{};
    await Future.wait(byModule.entries.map((m) async {
      try {
        final rows = await api.getEntitiesByIds(m.key, m.value, cols: _refNameCols);
        for (final r in rows) {
          final id = '${r['id']}';
          found.add('${m.key}:$id');
          remember('${m.key}:$id', id, m.key, r);
        }
      } catch (_) {}
    }));
    // Older servers (no `ids`): the rest one by one, at most 4 at a time and 30 in all.
    final queue = todo.entries.where((t) => !found.contains(t.key)).take(30).toList();
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final t = queue.removeLast();
        try {
          remember(t.key, t.value.id, t.value.module, await api.getEntity(t.value.module, t.value.id));
        } catch (_) {
          // Deleted / no access: keep the id.
        }
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
  }

  /// Columns [entityTitle] reads (unknown names are ignored by the server).
  static const _refNameCols =
      'id,name,subject,account_name,accountname,account_no,contact_firstname,contact_lastname,customer_name,'
      'deal_name,dealname,deal_no,first_name,firstname,last_name,lastname,lead_firstname,lead_lastname,lead_name,'
      'quotation_no,title_th,title_en';

  List<({String value, String label})> _statusOptions(String? key) {
    if (key == null) return const [];
    return orderStatusOptions(widget.module, [
      for (final o in _picklists[key] ?? const <Map<String, dynamic>>[])
        () {
          final p = NxPickOption.fromMap(o);
          return (value: p.value, label: p.label);
        }(),
    ], current: _row[key]?.toString());
  }

  /// Job → save its activities as a reusable template (like the web).
  Future<void> _saveActivitiesAsTemplate() async {
    final name = TextEditingController(text: '${_row['job_name'] ?? ''}'.trim());
    final category = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('บันทึกเป็นเทมเพลตกิจกรรม')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const ValueKey('tpl-name'), controller: name, autofocus: true, decoration: NxFieldStyle.input(context, label: 'ชื่อเทมเพลต', required: true)),
          const SizedBox(height: 8),
          TextField(controller: category, decoration: InputDecoration(labelText: tr('หมวด (ไม่บังคับ)'))),
          const SizedBox(height: 8),
          Text(tr('ชื่องาน/ลูกค้าในหัวข้อกิจกรรมจะถูกแทนด้วยตัวแปร ใช้ซ้ำกับงานอื่นได้'), style: Theme.of(ctx).textTheme.bodySmall),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(key: const ValueKey('tpl-save'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('บันทึก'))),
        ],
      ),
    );
    if (ok != true || !mounted || name.text.trim().isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<AppConfig>().apiClient.saveJobActivitiesAsTemplate(_id, name: name.text.trim(), category: category.text.trim());
      messenger.showSnackBar(SnackBar(content: Text(tr('บันทึกเป็นเทมเพลตแล้ว — เลือกได้ตอนสร้างกิจกรรมของงานถัดไป'))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  /// Status picker sheet (same as the list's long-press "ปรับสถานะ").
  Future<void> _pickStatus() async {
    await EntityRecordActions.changeStatus(
      context,
      module: widget.module,
      row: {..._row, 'id': _id},
      picklists: _picklists.isEmpty ? null : _picklists,
      onChanged: (k, v) {
        if (mounted) setState(() => _row = {..._row, k: v});
      },
    );
  }

  Future<void> _changeStatus(String key, String value) async {
    if (widget.module == 'service_contract') {
      // Workflow only (the server ignores a plain contract_status update).
      final action = await pickContractAction(context, {..._row, 'id': _id});
      if (action == null || !mounted) return;
      final rec = await ContractFlows.run(context, row: {..._row, 'id': _id}, action: action);
      if (rec == null || !mounted) return;
      setState(() => _row = {..._row, ...rec});
      _timelineLoaded = false;
      return;
    }
    // Ask first (current → new, impact; deal "แพ้" needs a reason).
    final options = EntityRecordActions.statusOptions(widget.module, key, _picklists, current: _row[key]?.toString());
    final ok = await EntityRecordActions.confirmStatus(context, module: widget.module, row: _row, options: options, from: _row[key]?.toString(), to: value);
    if (ok == null || !mounted) return;
    Map<String, dynamic> payload = {key: value};
    final before = _row[key];
    Map<String, dynamic> back = {key: before};
    if (widget.module == 'deal' && key == 'deal_stage') {
      payload = dealStagePayload(value, lostReason: value == kDealClosedLost ? ok.note : null);
      if (before != null) back = {...dealStagePayload('$before'), if (_row.containsKey('probability')) 'probability': _row['probability']};
    }
    final messenger = ScaffoldMessenger.of(context);
    final api = context.read<AppConfig>().apiClient;
    final label = options.where((o) => o.value == value).firstOrNull?.label ?? value;
    setState(() => _row = {..._row, ...payload});
    try {
      await api.putEntity(widget.module, _id, payload);
      if (widget.module == 'deal' && value == kDealClosedWon && '${_row['related_board_id'] ?? ''}'.isEmpty && mounted) {
        // Like the web: offer a delivery board right after winning.
        showDealWorkspaceHandoff(context, _id, afterWon: true);
      }
      showNxStatusChangedSnack(
        messenger,
        label: label,
        undo: before == null
            ? null
            : () async {
                if (mounted) setState(() => _row = {..._row, ...back});
                try {
                  await api.putEntity(widget.module, _id, back);
                  _timelineLoaded = false;
                } catch (e) {
                  if (mounted) setState(() => _row = {..._row, ...payload});
                  messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
                }
              },
      );
      _timelineLoaded = false;
      if (_tabId == 'history') _loadTimeline(force: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _row = {..._row, key: before});
      // Job closed by a plain status update: 409 JOB_SIGNATURES_REQUIRED → "เซ็นตอนนี้".
      if (widget.module == 'job' &&
          await handleJobCloseSignatureError(context, e, jobId: _id, row: {..._row, 'id': _id}, openSignatures: () => _goTab('signatures'))) {
        if (mounted) await _reload();
        return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  /// Case: stepper + action buttons; every change goes through the web's
  /// workflow (`/workflow-action`) with its window, never a plain PUT.
  Widget _caseStrip() {
    final st = _row['case_status'];
    final cancelled = classifyCaseStatus(st) == 'cancelled';
    final steps = caseSteps();
    final idx = caseStepIndex(st);
    final options = [for (final s in steps) (value: s.id, label: s.label), if (cancelled) (value: CaseStatus.cancelled, label: tr('ยกเลิก'))];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CaseHeaderBar(caseId: _id, row: _row, onOpenCase: (id) => _openRecord('case', id)),
        EntityStatusStepper(
          options: options,
          current: cancelled ? CaseStatus.cancelled : steps[idx < 0 ? 0 : idx].id,
          onSelect: (v) {
            final i = steps.indexWhere((s) => s.id == v);
            if (i == idx) return;
            final a = caseStepAction(i);
            if (a == null || i < idx) {
              showCaseNotAllowed(context, 'ย้อนสถานะเคสกลับไม่ได้', hint: 'เคสเดินหน้าได้อย่างเดียว: รับเคส → ส่งต่อ → ปิดเคส หรือยกเลิกเคส');
              return;
            }
            _caseAction(a);
          },
        ),
      ],
    );
  }

  Future<void> _caseAction(String action) async {
    final ok = await CaseFlows.run(context, caseId: _id, action: action, row: _row);
    if (ok && mounted) {
      _timelineLoaded = false;
      _reload();
    }
  }

  /// Lead → Account / Contact (+ Deal), same Config as the web.
  Future<void> _convertLead() async {
    final r = await showLeadConvertSheet(context, leadId: _id);
    if (r != null && mounted) _reload();
  }

  Future<void> _duplicate() => EntityRecordActions.duplicate(context, module: widget.module, row: _row, fields: _fields, picklists: _picklists);

  /// Camera / gallery / file → posted as a comment with attachments.
  Future<void> _quickAttach() async {
    final files = await pickAttachments(context);
    if (files.isEmpty || !mounted) return;
    final api = context.read<AppConfig>().apiClient;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(tr('กำลังอัปโหลด…'))));
    try {
      final atts = await api.uploadCommentAttachments(files, module: widget.module, recordId: _id);
      await api.postEntityComment(widget.module, _id, '', attachments: atts);
      messenger.hideCurrentSnackBar();
      await _reload();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  String _labelFor(String key) {
    for (final f in _fields) {
      if (f['name']?.toString() == key) {
        return f['label_th']?.toString() ?? f['label']?.toString() ?? key;
      }
    }
    return key;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = context.select((AppConfig c) => c.session);
    final title = entityTitle(_row, module: widget.module);
    final people = entityPeopleLine(_row);
    final status = entityStatus(_row);

    final loggedIn = context.select((AppConfig c) => c.isLoggedIn);
    final perms = EntityRowPerms.of(widget.module, _row);
    final canEdit = (_editableFields().isNotEmpty || _fields.isEmpty) && perms.canEdit;
    final canConvert = widget.module == 'lead' && perms.canEdit && !EntityRowPerms.leadLocked(_row) && !_loading;
    final statusKey = entityStatusKey(_row, widget.module);
    final statusOptions = _statusOptions(statusKey);
    final reserveBar = _loading && statusOptions.isEmpty && (statusKey != null || ServiceJourney.handles(widget.module));
    final reserveCta = _loading && widget.module == 'lead' && perms.canEdit && !EntityRowPerms.leadLocked(_row);
    final dockItems = _dockItems(canEdit: canEdit, canConvert: canConvert, session: session, perms: perms);
    // Record parts: 'all' (phone), or the left / right pane on wide screens.
    List<Widget> detailParts({String pane = 'all'}) {
      final head = pane != 'right';
      final tabs = pane != 'left';
      final bodyTab = pane == 'left' ? _primaryTab : _tabsResolved();
      return [
        if (head) ...[
          EntityDetailHead(
            module: widget.module,
            row: _row,
            title: title,
            people: people,
            // Like a profile page: the avatar shrinks and fades into the top bar as you scroll.
            avatar: AnimatedBuilder(
              animation: _heroScroll,
              builder: (context, child) {
                if (!Effects.animate(context) || !_heroScroll.hasClients) return child!;
                final t = (_heroScroll.offset / 120).clamp(0.0, 1.0);
                return Opacity(
                  opacity: 1 - t * 0.9,
                  child: Transform.translate(offset: Offset(0, 18 * t), child: Transform.scale(scale: 1 - 0.45 * t, child: child)),
                );
              },
              child: Hero(
                tag: 'entity-${widget.module}-$_id',
                // Case: where it came in (like the web's channel icon), not initials.
                child: widget.module == 'case' && _photoUrl == null
                    ? CaseChannelAvatar(channel: _row['case_received_on'], sourceSystem: _row['source_system'])
                    : NxAvatar(label: title, size: 72, imageUrl: _photoUrl),
              ),
            ),
            about: _aboutKey == null ? null : '${_row[_aboutKey]}',
            // Phone: the record dock carries call / mail / map / share.
            quickActions: _wide || !loggedIn,
            onShare: loggedIn ? _shareLink : null,
            onAsk: loggedIn && aiOnNow(context) ? () => context.push(AppRoutes.aiAsk(module: widget.module, id: _id, title: title)) : null,
            status: status != null && statusOptions.isEmpty && !_journey && !reserveBar && widget.module != 'case' ? statusValueLabel(status, module: widget.module) : null,
            tags: [for (final t in _tags) t['name']?.toString() ?? ''],
            onTags: canEdit && _catalog.isNotEmpty ? _pickTags : null,
            cta: reserveCta
                // The convert button appears once the record is in: keep its room meanwhile.
                ? const SizedBox(key: ValueKey('lead-convert-reserve'), height: 44, child: NxSkeleton(child: NxBone(height: 44, radius: 14)))
                : canConvert
                    ? FilledButton.icon(
                        key: const ValueKey('lead-convert-cta'),
                        icon: const Icon(NxI.userCheck, size: 18),
                        label: Text(tr('แปลงเป็นลูกค้า')),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44), tapTargetSize: MaterialTapTargetSize.shrinkWrap, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                        onPressed: _convertLead,
                      )
                    : null,
          ),
          if (_journey) ...[
            const SizedBox(height: 12),
            _journeyStrip(canEdit),
          ] else if (widget.module == 'case') ...[
            const SizedBox(height: 12),
            _caseStrip(),
          ] else if (reserveBar) ...[
            // Statuses arrive with the field schema: hold the bar's place so the tabs don't jump.
            const SizedBox(height: 12),
            const NxSkeletonChevronBar(key: ValueKey('detail-status-reserve')),
          ] else if (statusOptions.isNotEmpty) ...[
            const SizedBox(height: 12),
            EntityStatusStepper(
              options: statusOptions,
              current: statusKey == null ? null : statusCurrent(widget.module, _row[statusKey]?.toString()),
              onSelect: canEdit
                  ? (v) => widget.module == 'lead' && isLeadConvertedStatus(v)
                        // Converted only through the convert window (creates Account / Contact).
                        ? _convertLead()
                        : _changeStatus(statusKey!, v)
                  : null,
            ),
            if (widget.module == 'deal' && canEdit && !isClosedDealStage(_row['deal_stage'])) ...[
              const SizedBox(height: 8),
              Row(children: [
                if (nextDealStage(_row['deal_stage']) != null)
                  Expanded(
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('deal-next-stage'),
                      onPressed: () => _changeStatus('deal_stage', nextDealStage(_row['deal_stage'])!),
                      icon: const Icon(NxI.arrowRight, size: 18),
                      label: Text('${tr('เลื่อนไป')} ${_pickOptions('deal_stage').where((o) => o.value == nextDealStage(_row['deal_stage'])).firstOrNull?.label ?? nextDealStage(_row['deal_stage'])}', overflow: TextOverflow.ellipsis),
                    ),
                  ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const ValueKey('deal-close-lost'),
                  onPressed: () => _changeStatus('deal_stage', kDealClosedLost),
                  icon: Icon(NxI.x, size: 18, color: theme.colorScheme.error),
                  label: Text(tr('ปิดแพ้'), style: TextStyle(color: theme.colorScheme.error)),
                ),
              ]),
            ],
          ],
        ],
        if (tabs) ...[
          const SizedBox(height: 14),
          KeyedSubtree(key: _tabsAnchor, child: _tabBar()),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 12),
              child: Column(
                children: [
                  Text(tr(formatApiError(_error!)), style: TextStyle(color: theme.colorScheme.error)),
                  TextButton(onPressed: _reload, child: Text(tr('ลองใหม่'))),
                ],
              ),
            ),
        ],
        const SizedBox(height: 14),
        // Tab content only: the head, status bar and tabs above are real (or held).
        if (_loading) const NxSkeletonDetailBody(),
        if (!_loading)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: KeyedSubtree(
              key: ValueKey(bodyTab),
              child: switch (bodyTab) {
                'summary' => _journeySummary(canEdit, session),
                'overview' => CaseOverviewTab(
                  key: ValueKey('case-overview-$_id'),
                  caseId: _id,
                  row: {..._row, 'id': _id},
                  canEdit: canEdit && loggedIn,
                  onAction: _caseAction,
                  onGoTab: _goTab,
                  onOpen: _openRecord,
                  onChanged: _reload,
                  store: _caseWork,
                  onOpenWork: _openCaseWork,
                  reloadToken: _caseReloadToken,
                  reviewAnchor: _dockAnchors['review'],
                  mandayAnchor: _dockAnchors['manday'],
                ),
                'work' => CaseWorkPanel(key: ValueKey('case-work-$_id'), caseId: _id, row: {..._row, 'id': _id}, canEdit: canEdit && loggedIn, store: _caseWork, initialFilter: _workFilter),
                'related' => CaseRelationsPanel(
                  caseId: _id,
                  row: {..._row, 'id': _id},
                  canEdit: canEdit && loggedIn,
                  onOpen: _openRecord,
                  onChanged: _reload,
                  reloadToken: _caseReloadToken,
                  onCounts: (n) {
                    if (n != _relatedCount && mounted) setState(() => _relatedCount = n);
                  },
                ),
                'review' => ReviewSummarySection(module: widget.module, id: _id, reloadToken: _row['modifiedtime'], canEdit: canEdit),
                'document' => RecordDocumentTab(
                  key: ValueKey('doc-tab-${widget.module}-$_id-${_row['modifiedtime'] ?? ''}'),
                  module: widget.module,
                  row: {..._row, 'id': _id},
                  canEmail: perms.canEdit && loggedIn,
                ),
                'lines' => _quotationLines(canEdit),
                'approval' => QuotationApprovalTab(row: _row, ctrl: _jc!, meId: int.tryParse(session.userId ?? ''), canEdit: canEdit, onAction: _journeyAction),
                'checklist' => InspectionLinesEditor(inspectionId: _id, canEdit: canEdit),
                'insp-summary' => InspectionSummary(
                  row: {..._row, 'id': _id},
                  canEdit: canEdit,
                  onGoTab: _goTab,
                  onOpen: _openRecord,
                  onChangeStatus: canEdit ? _pickStatus : null,
                  statusLabel: _pickOptions('inspection_status').where((o) => o.value == '${_row['inspection_status'] ?? ''}').firstOrNull?.label,
                ),
                'comments' => EntityCommentsPanel(
                  module: widget.module,
                  id: _id,
                  comments: _comments,
                  onChanged: _reloadComments,
                  controller: loggedIn ? _commentsCtl : null,
                  focusCommentId: widget.focusCommentId,
                  onAddFile: loggedIn ? _quickAttach : null,
                ),
                'files' => EntityFilesPanel(comments: _comments, onAdd: _quickAttach),
                'history' => EntityHistoryPanel(events: _timeline, loading: _timelineLoading, valueLabel: _valueLabel, fieldLabel: _historyFieldLabel, module: widget.module),
                'activities' => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_journey && widget.module == 'job' && canEdit) ...[
                      FilledButton.tonalIcon(
                        key: const ValueKey('job-gen-activities'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                        onPressed: () => _journeyAction('gen_activity'),
                        icon: const Icon(NxI.calendarPlus),
                        label: Text(tr('สร้างกิจกรรมของงาน (เทมเพลต / ด่วน)')),
                      ),
                      const SizedBox(height: 6),
                      TextButton.icon(
                        key: const ValueKey('job-save-activity-template'),
                        onPressed: _saveActivitiesAsTemplate,
                        icon: const Icon(NxI.copySimple, size: 18),
                        label: Text(tr('บันทึกกิจกรรมของงานนี้เป็นเทมเพลต')),
                      ),
                      const SizedBox(height: 6),
                    ],
                    EntityActivitiesPanel(
                      module: widget.module,
                      id: _id,
                      title: entityTitle(_row, module: widget.module),
                      onOpen: (r) => nxPush<void>(context, ActivityDetailScreen(row: r), root: true),
                      onCreate: _createLinkedActivity,
                    ),
                  ],
                ),
                _ => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Journey jobs open the inspection from the summary page.
                    if (widget.module == 'job' && !_journey && MenuAccess.allow(session, MenuAccess.inspection)) ...[
                      NxHeroCta(
                        label: 'ใบตรวจรับของงานนี้',
                        onPressed: () => nxPush<void>(context, JobInspectionScreen(job: _row)),
                      ),
                      const SizedBox(height: 12),
                    ],
                    ..._fieldSections(canEdit: canEdit && loggedIn, statusKey: statusKey),
                    // Case: ลงเวลาและประวัติสถานะ; work / relations / review have their own tabs.
                    if (widget.module == 'case' && _id.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      FutureBuilder<Map<String, String>>(
                        future: _caseUsers ??= caseUserNames(context.read<AppConfig>().apiClient),
                        builder: (context, snap) => CaseTimeLogCard(
                          caseId: _id,
                          row: _row,
                          canEdit: canEdit && loggedIn,
                          users: snap.data ?? const {},
                          onChanged: _reload,
                          title: 'ลงเวลาและประวัติสถานะ',
                          statusHistory: true,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (widget.module != 'case') EntityOpsSection(
                      module: widget.module,
                      id: _id,
                      row: _row,
                      canEdit: canEdit,
                      journey: _journey,
                      anchors: _dockAnchors,
                      onOpen: (module, id, {row}) {
                        nxPush<void>(context, row != null ? EntityDetailScreen(module: module, row: {...row, 'id': id}) : EntityByIdLoader(module: module, id: id));
                      },
                    ),
                    // Customer review + QA of a case (and a job outside the journey summary).
                    if (widget.module == 'job' && !_journey && _id.isNotEmpty && loggedIn)
                      KeyedSubtree(
                        key: _dockAnchors['review'],
                        child: ReviewSummarySection(module: widget.module, id: _id, reloadToken: _row['modifiedtime'], canEdit: canEdit, margin: const EdgeInsets.only(top: 12)),
                      ),
                    if (widget.module == 'lead' && (int.tryParse(_id) ?? 0) > 0) LeadResponsesOfLeadSection(leadId: int.parse(_id)),
                    if (OmniRecordChatsSection.modules.contains(widget.module) && _id.isNotEmpty) OmniRecordChatsSection(module: widget.module, recordId: _id),
                  ],
                ),
              },
            ),
          ),
      ];
    }

    // The dock: on the record's main tab only (comments have their composer).
    final showDock = dockItems.isNotEmpty && (_wide || _tabsResolved() == _primaryTab);
    final dock = showDock
        ? ListenableBuilder(
            // Photos not on the server yet: orange count on the photos button.
            listenable: PhotoUploadCenter.instance,
            builder: (context, _) => NxRecordDock(items: _withPendingPhotos(dockItems), prefsKey: widget.module),
          )
        : null;

    return NxScrollScaffold(
      insetBody: false,
      // Comments tab: the composer stays at the bottom and rises with the keyboard.
      bottomNavigationBar: loggedIn && !_loading && _tabsResolved() == 'comments' ? NxCommentComposer(controller: _commentsCtl, sticky: true) : null,
      header: EntityFoldingHeader(
        scroll: _heroScroll,
        // Folded (head scrolled away): name + kind / tab line in the top bar.
        builder: (folded) => NxAppHeader(
        title: folded ? title : '',
        subtitle: folded ? _barSubtitle() : '',
        automaticallyImplyLeading: !widget.embedded,
        actions: [
          // The เอกสาร tab already holds the document; the icon is only for pages without it.
          if ((widget.module == 'quotation' || widget.module == 'inspection' || widget.module == 'job') && !_hasDocumentTab)
            IconButton(
              tooltip: tr('ดูเอกสาร PDF'),
              icon: const Icon(NxI.filePdf),
              onPressed: () => openRecordDocument(context, widget.module, {..._row, 'id': _id}),
            ),
          if (canEdit) IconButton(tooltip: tr('แก้ไข'), icon: const Icon(NxI.pencilSimple), onPressed: () => _openEdit(context)),
        ],
        // Share / ask Isaac / follow for everyone signed in; changes only for editors.
        menu: loggedIn && !_loading
            ? [
                NxHeaderMenuItem(label: 'แชร์ลิงก์', icon: NxI.shareNetwork, onTap: _shareLink),
                if (MenuAccess.allow(context.read<AppConfig>().session, MenuAccess.chat) || MenuAccess.allow(context.read<AppConfig>().session, MenuAccess.camp))
                  NxHeaderMenuItem(
                    label: 'แชร์เข้าแชท',
                    icon: NxI.chatCircle,
                    onTap: () async {
                      final n = await showChatShareRecordSheet(context, module: widget.module, id: _id, title: entityTitle(_row, module: widget.module));
                      if (n != null && n > 0 && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('แชร์เข้าแชทแล้ว $n ห้อง'))));
                      }
                    },
                  ),
                NxHeaderMenuItem(label: 'แชร์ให้ผู้ใช้ / Role', icon: NxI.users, onTap: () => showEntityShareSheet(context, module: widget.module, id: _id, title: entityTitle(_row, module: widget.module))),
                if (aiOnNow(context))
                NxHeaderMenuItem(
                  label: 'ถามไอแซค',
                  icon: NxI.sparkle,
                  onTap: () => context.push(
                    AppRoutes.aiAsk(
                      module: widget.module,
                      id: _id,
                      title: entityTitle(_row, module: widget.module),
                    ),
                  ),
                ),
                if (widget.module == 'case') NxHeaderMenuItem(id: 'case-history-btn', label: 'ประวัติสถานะ', icon: NxI.clockCounterClockwise, onTap: () => showCaseStatusHistory(context, _id)),
                if (widget.module == 'case' && _following != null)
                  NxHeaderMenuItem(label: _following! ? 'กำลังติดตาม' : 'ติดตามเคส', icon: _following! ? NxI.bellRinging : NxI.bell, onTap: _openFollow),
                if (canEdit) ...[
                  if (_catalog.isNotEmpty) NxHeaderMenuItem(label: 'แท็ก', icon: NxI.tag, onTap: _pickTags),
                  NxHeaderMenuItem(label: 'ถ่ายรูป / แนบไฟล์', icon: NxI.camera, onTap: _quickAttach),
                  NxHeaderMenuItem(label: 'ทำซ้ำ', icon: NxI.copySimple, onTap: _duplicate),
                ],
                if (perms.canDelete) NxHeaderMenuItem(label: 'ลบ', icon: NxI.trash, onTap: _confirmDelete),
              ]
            : null,
      ),
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 820;
          if (wide != _wide) _wide = wide;
          final bar = Positioned(left: 0, right: 0, top: NxScrollScaffold.topInset(context), child: IgnorePointer(child: NxRefreshBar(visible: _refreshing)));
          if (wide) return Stack(children: [Positioned.fill(child: _wideBody(context, box.maxWidth, detailParts, dock: dock)), bar]);
          return NxRecordDockHost(
            dock: dock,
            recordKey: _id,
            child: Stack(
            children: [
              NxRefresh(
                edgeOffset: NxScrollScaffold.topInset(context),
                color: theme.colorScheme.primary,
                onRefresh: _pullRefresh,
                child: NxSwipeTabs(
                  index: _tabIndex(),
                  count: _tabs().length,
                  onChanged: (i) => _goTab(_tabs()[i].$1),
                  child: ListView(
                    controller: _heroScroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(16, 8 + NxScrollScaffold.topInset(context), 16, dock == null ? 28 : NxRecordDock.reserveOf(context) + MediaQuery.paddingOf(context).bottom),
                    children: detailParts(),
                  ),
                ),
              ),
              // Tabs stay under the header while reading down the page.
              NxStickyTabs(controller: _heroScroll, anchorKey: _tabsAnchor, top: NxScrollScaffold.topInset(context), child: _tabBar()),
              bar,
            ],
          ),
          );
        },
      ),
    );
  }

  /// Two panes: record + primary tab on the left, the other tabs on the right.
  Widget _wideBody(BuildContext context, double width, List<Widget> Function({String pane}) parts, {Widget? dock}) {
    final top = NxScrollScaffold.topInset(context);
    final theme = Theme.of(context);
    final left = (width * 0.42).clamp(360.0, 520.0);
    return Row(
      key: const ValueKey('detail-wide'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: left,
          child: NxRecordDockHost(
            dock: dock,
            recordKey: _id,
            child: NxRefresh(
              edgeOffset: top,
              color: theme.colorScheme.primary,
              onRefresh: _pullRefresh,
              child: ListView(
                key: const ValueKey('detail-pane-left'),
                controller: _leftScroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(16, 8 + top, 8, dock == null ? 28 : NxRecordDock.reserveOf(context) + MediaQuery.paddingOf(context).bottom),
                children: parts(pane: 'left'),
              ),
            ),
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5)),
        Expanded(
          child: Stack(
            children: [
              NxSwipeTabs(
                index: _tabIndex(),
                count: _tabs().length,
                onChanged: (i) => _goTab(_tabs()[i].$1),
                child: ListView(
                  key: const ValueKey('detail-pane-right'),
                  controller: _paneScroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(8, 8 + top - 14, 16, 28),
                  children: parts(pane: 'right'),
                ),
              ),
              NxStickyTabs(controller: _paneScroll, anchorKey: _tabsAnchor, top: top, horizontal: 8, child: _tabBar()),
            ],
          ),
        ),
      ],
    );
  }

  final _tabsAnchor = GlobalKey();

  int _tabIndex() {
    final i = _tabs().indexWhere((t) => t.$1 == _tabsResolved());
    return i < 0 ? 0 : i;
  }

  static const _tabIcons = {
    'summary': NxI.sparkle,
    'info': NxI.info,
    'comments': NxI.chatCircle,
    'files': NxI.paperclip,
    'history': NxI.clockCounterClockwise,
    'activities': NxI.calendarCheck,
    'ops': NxI.wrench,
    'signatures': NxI.penLine,
    'lines': NxI.listChecks,
    'approval': NxI.shieldCheck,
    'checklist': NxI.listChecks,
    'insp-summary': NxI.chartPie,
    'document': NxI.fileText,
    'overview': NxI.sparkle,
    'work': NxI.kanban,
    'related': NxI.link,
    'review': NxI.star,
  };

  Widget _tabBar() {
    final tabs = _tabs();
    return NxScrollTabs(
      keyPrefix: 'detail-tab-',
      labels: [for (final t in tabs) t.$2],
      // Four short tabs fit on a phone as words; icons only when there are more.
      icons: tabs.length <= 4 ? null : [for (final t in tabs) _tabIcons[t.$1]],
      badges: [
        for (final t in tabs)
          switch (t.$1) {
            'comments' => _comments.length,
            // Case: work still to do / everything linked.
            'work' => _caseOpenWork > 0 ? _caseOpenWork : null,
            'related' => (_relatedCount ?? 0) > 0 ? _relatedCount : null,
            _ => null,
          },
      ],
      index: _tabIndex(),
      onChanged: (i) => _goTab(tabs[i].$1),
    );
  }

  String _tabsResolved() {
    final tabs = _tabs();
    if (tabs.any((t) => t.$1 == _tabId)) return _tabId;
    // Wide case page: ภาพรวม sits on the left, the right pane opens on งาน.
    if (widget.module == 'case' && tabs.any((t) => t.$1 == 'work')) return 'work';
    return tabs.first.$1;
  }

  Widget _journeyStrip(bool canEdit) {
    if (widget.module == 'job') {
      final cur = _row['job_status'];
      final allowed = jobWorkflowActions(cur);
      final cancelled = canonicalJobStatus(cur) == 'Cancelled';
      // "ยกเลิกงาน" is the last, terminal stage of the row (not a chip below).
      return JourneyStageStrip(
        steps: jobSteps(),
        current: jobCurrentStep(_row),
        terminal: (
          'Cancelled',
          cancelled ? jobStatusLabel('Cancelled') : tr('ยกเลิกงาน'),
          cancelled,
          canEdit && !_jBusy && allowed.contains('cancel') ? () => _journeyAction('cancel') : null,
        ),
        onPick: !canEdit || _jBusy
            ? null
            : (i) {
                final a = jobStepAction(cur, kJobMain[i]);
                if (a != null && allowed.contains(a)) {
                  _journeyAction(a);
                } else if (a != null) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('ขั้นนี้ทำต่อจากสถานะปัจจุบันไม่ได้'))));
                }
              },
      );
    }
    final jc = _jc!;
    final st = quotationStage(_row, approvalRequired: jc.approvalRequired, customer: jc.customer);
    final finished = isQuotationFinished(_row);
    return JourneyStageStrip(
      steps: quotationSteps(st),
      current: kQuotationStages.indexOf(st.stage),
      skipped: st.skippedApproval ? const {'approval', 'approved'} : const {},
      side: st.side,
      sideLabel: quotationSideLabel(st),
      sideDanger: st.side != 'revised',
      onPick: !canEdit || _jBusy || finished
          ? null
          : (i) {
              final step = kQuotationStages[i];
              if (step == 'approval' && st.stage == 'open') _goTab('approval');
              if (step == 'closed') _journeyAction('close_sale');
            },
      sideChips: [
        if (canEdit && !finished) ('cancel', tr('ยกเลิก'), () => _journeyAction('cancel')),
        if (canEdit && st.side == 'cancelled') ('reopen', tr('เปิดกลับ'), () => _journeyAction('reopen_quotation')),
      ],
    );
  }

  Widget _journeySummary(bool canEdit, SessionState session) {
    final jc = _jc;
    if (jc == null) return const SizedBox.shrink();
    if (widget.module == 'job') {
      return JobSummaryTab(
        row: {..._row, 'id': _id},
        ctrl: jc,
        canEdit: canEdit,
        busy: _jBusy,
        onAction: _journeyAction,
        onGoTab: _goTab,
        onReload: _reload,
        onOpen: _openRecord,
        sectionKeys: _jobSections,
        fieldOps: _jobOps(canEdit, session),
        users: _users,
        picklists: _picklists,
        reloadToken: _row['modifiedtime'],
        onCreateActivity: canEdit
            ? () async {
                final ok = await _createLinkedActivity();
                if (ok == true) {
                  await _reload();
                  jc.load();
                }
              }
            : null,
        onSaveActivityTemplate: canEdit ? _saveActivitiesAsTemplate : null,
      );
    }
    return QuotationSummaryTab(
      row: _row,
      ctrl: jc,
      canEdit: canEdit,
      meId: int.tryParse(session.userId ?? ''),
      comments: _comments,
      busy: _jBusy,
      jobEnabled: MenuAccess.allow(session, MenuAccess.job),
      onAction: _journeyAction,
      onGoTab: _goTab,
      onReload: _reload,
      onOpen: _openRecord,
    );
  }

  /// "งานสนาม" card of the job summary: PDF, schedule, matching technicians,
  /// skills, parts, Workspace and the job's inspection. "ส่งเข้า Workspace"
  /// needs the Workspace menu, "ใบตรวจรับของงานนี้" the Inspection menu; with
  /// neither the whole card is hidden (product owner's rule) — null.
  Widget? _jobOps(bool canEdit, SessionState session) {
    final workspace = MenuAccess.allow(session, MenuAccess.workspace);
    final inspection = MenuAccess.allow(session, MenuAccess.inspection);
    if (!workspace && !inspection) return null;
    return JobExtrasPanel(
      id: _id,
      row: {..._row, 'id': _id},
      canEdit: canEdit,
      sectioned: true,
      workspace: workspace,
      onOpen: (module, id, {row}) => _openRecord(module, id),
      extra: [
        if (canEdit && workspace) ...[const SizedBox(height: 12), Align(alignment: Alignment.centerLeft, child: JobWorkspaceButton(jobId: _id))],
        if (inspection) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('job-inspection-cta'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            onPressed: () => nxPush<void>(context, JobInspectionScreen(job: _row)),
            icon: const Icon(NxI.clipboardText, size: 18),
            label: Text(tr('ใบตรวจรับของงานนี้')),
          ),
        ],
      ],
    );
  }

  Widget _quotationLines(bool canEdit) {
    final theme = Theme.of(context);
    final editable = isQuotationEditable(_row);
    final st = canonicalQuotationStatus(_row['quotation_status']);
    final lockKey = switch (st) {
      QS.pending => 'pending',
      QS.approved => 'approved',
      QS.closed => 'closed',
      QS.cancelled => 'cancelled',
      QS.revised => 'revised',
      _ => null,
    };
    final (String, String)? exit = switch (lockKey) {
      'revised' => ('open_latest', 'ไปฉบับล่าสุด'),
      'closed' || 'cancelled' => ('duplicate', 'ทำสำเนาเป็นใบใหม่'),
      'pending' => ('view_approval', 'ดูการอนุมัติ'),
      'approved' => ('revise', 'Revise (สร้างฉบับแก้ไข)'),
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!editable && lockKey != null) ...[
          Container(
            key: const ValueKey('qt-lines-locked'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFD97706).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
            child: Row(
              children: [
                const Icon(NxI.lock, color: Color(0xFFD97706)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(jt('journey.lines.lock.$lockKey', fallback: 'ใบเสนอราคานี้แก้ไขรายการไม่ได้'), style: theme.textTheme.bodyMedium),
                ),
                if (exit != null && canEdit) TextButton(onPressed: () => _journeyAction(exit.$1), child: Text(tr(exit.$2))),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        QuotationLinesPanel(id: _id, canEdit: canEdit && editable),
        if (isQuotationWon(_row)) ...[const SizedBox(height: 12), QuotationConvertBar(id: _id, onOpen: (module, id, {row}) => _openRecord(module, id))],
      ],
    );
  }

  Future<void> _pickTags() async {
    final api = context.read<AppConfig>().apiClient;
    final messenger = ScaffoldMessenger.of(context);
    var changed = false;
    await showRecordTagSheet(
      context,
      catalog: _catalog,
      selected: {for (final t in _tags) '${t['id']}'},
      onToggle: (tag, add) async {
        final tagId = int.tryParse('${tag['id']}');
        if (tagId == null) return false;
        try {
          add ? await api.assignEntityTag(widget.module, _id, tagId) : await api.removeEntityTag(widget.module, _id, tagId);
          changed = true;
          return true;
        } catch (e) {
          messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
          return false;
        }
      },
    );
    // Closed by back / swipe too: reload once for whatever changed.
    if (changed && mounted) await _reload();
  }

  static const _skipKeys = {'id', 'business_id', '_shared_permission', '_dashboard_unowned'};

  /// "มีข้อมูล" (default, remembered) vs "ทั้งหมด".
  bool _showAllFields = DetailFieldsPref.showAll;

  static bool _hasValue(dynamic v) {
    if (v == null) return false;
    if (v is String) {
      final t = v.trim();
      return t.isNotEmpty && t != 'null' && t != '[]' && t != '{}' && t != '0000-00-00';
    }
    if (v is Iterable) return v.isNotEmpty;
    if (v is Map) return v.isNotEmpty;
    return true;
  }

  bool _showSystem = false;

  /// The record's own picture for the head avatar (initials when none).
  String? get _photoUrl {
    final p = entityPhotoPath(_row, fields: _fields);
    return p == null ? null : entityPhotoUrl(p, context.read<AppConfig>().apiClient.absoluteUrl);
  }

  /// Long description shown in the head card (and left out of the field groups).
  String? get _aboutKey {
    for (final k in ['description', '${widget.module}_description', 'notes']) {
      if (_hasValue(_row[k]) && '${_row[k]}'.trim().isNotEmpty) return k;
    }
    return null;
  }

  /// Top bar line once the head has scrolled away (changes with the tab).
  String _barSubtitle() => switch (_tabsResolved()) {
        'comments' => '${_comments.length} ${tr('คอมเม้นท์')}',
        'history' => tr('ประวัติ'),
        'activities' => tr('กิจกรรม'),
        _ => entityKindLine(_row, widget.module),
      };

  /// System fields (creator, created / modified time, numbers the server sets).
  static final _systemField = RegExp(r'^(created|modified|updated|date_entered|date_modified|createdtime|modifiedtime|modifiedby|smcreatorid|creator|created_by|updated_by|deleted|last_|rollup_)');

  Map<String, Map<String, dynamic>> get _fieldsByName => {
        for (final f in _fields)
          if (fieldName(f).isNotEmpty) fieldName(f): f,
      };

  /// Every field shown on the info tab, in schema order.
  List<String> _fieldKeys() {
    final keys = <String>[];
    if (_fields.isNotEmpty) {
      for (final f in _fields) {
        final name = fieldName(f);
        if (name.isEmpty || _skipKeys.contains(name)) continue;
        if (f['access']?.toString().toLowerCase() == 'hidden') continue;
        keys.add(name);
      }
    } else {
      for (final k in _row.keys) {
        if (_skipKeys.contains(k) || k.startsWith('_')) continue;
        keys.add(k);
      }
    }
    // Product / service discount: the type (บาท / %) is shown with the number, not as its own row.
    keys.removeWhere((k) => RegExp(r'^(product|service)_discount_type$').hasMatch(k));
    return keys;
  }

  bool _isEmptyField(String k) {
    final f = _fieldsByName[k];
    // A yes/no left at "no" is the default, not information.
    if (f != null && resolveFieldUiType(f) == FieldUiType.yesNo) {
      final v = '${_row[k] ?? ''}'.toLowerCase();
      return v.isEmpty || v == '0' || v == 'false' || v == 'no';
    }
    return !_hasValue(_row[k]);
  }

  /// Info tab: one card of label · value rows (compact, as before), empty
  /// fields behind "แสดงช่องที่ว่าง", system fields (and the status, which the
  /// stepper shows) folded at the end. Tap an editable row to change just that field.
  List<Widget> _fieldSections({required bool canEdit, String? statusKey}) {
    final theme = Theme.of(context);
    final byName = _fieldsByName;
    final editable = canEdit ? {for (final f in _editableFields()) fieldName(f)} : const <String>{};
    final system = <String>[];
    final shown = <String>[];
    var hiddenEmpty = 0;
    for (final k in _fieldKeys()) {
      if (k == _aboutKey) continue;
      if (k == statusKey || _systemField.hasMatch(k) || kSkipCreateColumns.contains(k)) {
        if (_hasValue(_row[k])) system.add(k);
        continue;
      }
      if (!_showAllFields && _isEmptyField(k)) {
        hiddenEmpty++;
        continue;
      }
      shown.add(k);
    }
    Widget card(List<String> keys, {bool edit = true, Key? key}) => NxSurfaceCard(
          key: key,
          padding: const EdgeInsets.fromLTRB(16, 2, 12, 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final k in keys) _fieldView(k, onEdit: edit && editable.contains(k) && byName[k] != null ? () => _editField(byName[k]!) : null),
            ],
          ),
        );
    Widget link({required Key key, required IconData icon, required String label, required VoidCallback onTap}) => Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: key,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: onTap,
            icon: Icon(icon, size: 16),
            label: Text(label),
          ),
        );

    return [
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(tr('ยังไม่มีข้อมูล'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        )
      else
        card(shown, key: const ValueKey('detail-fields')),
      Wrap(spacing: 4, children: [
        if (hiddenEmpty > 0 || _showAllFields)
          link(
            key: const ValueKey('detail-show-empty'),
            icon: _showAllFields ? NxI.eyeSlash : NxI.eye,
            label: _showAllFields ? tr('ซ่อนช่องที่ว่าง') : '${tr('แสดงช่องที่ว่าง')} ($hiddenEmpty)',
            onTap: () {
              setState(() => _showAllFields = !_showAllFields);
              DetailFieldsPref.set(_showAllFields);
            },
          ),
        if (system.isNotEmpty)
          link(
            key: const ValueKey('detail-system-toggle'),
            icon: _showSystem ? NxI.caretUp : NxI.caretDown,
            label: tr('ข้อมูลระบบ'),
            onTap: () => setState(() => _showSystem = !_showSystem),
          ),
      ]),
      AnimatedSize(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.topCenter,
        child: _showSystem && system.isNotEmpty ? card(system, edit: false) : const SizedBox(width: double.infinity),
      ),
    ];
  }

  Widget _fieldView(String name, {VoidCallback? onEdit}) {
    final f = _fieldsByName[name];
    var uiType = f == null ? FieldUiType.text : resolveFieldUiType(f);
    final recId = lookupRecordId(_row[name]);
    final related = uiType.entityModule ?? _relatedModuleForField(name);
    if (related != null && uiType.entityModule == null) {
      uiType = _selectTypeForModule(related);
    }
    final discount = catalogDiscountText(name, _row);
    if (discount != null) uiType = FieldUiType.text;
    return NxFieldValueView(
      key: ValueKey('field-$name'),
      onEdit: onEdit,
      uiType: uiType,
      label: _labelFor(name),
      value: discount ?? _row[name],
      fieldName: name,
      module: widget.module,
      relatedModule: related,
      options: [
        for (final o in _picklists[name] ?? const <Map<String, dynamic>>[]) NxPickOption.fromMap(o),
        // Owner / assignee ids → names.
        if (uiType == FieldUiType.picklistUser || uiType == FieldUiType.multiPicklistUser || uiType == FieldUiType.owner || name == 'smownerid')
          for (final u in _users) NxPickOption.fromMap(u),
        if (_row['${name}_name'] != null && _row[name] != null) NxPickOption(value: _row[name].toString(), label: _row['${name}_name'].toString()),
      ],
      onOpen: related != null && recId.isNotEmpty ? () => nxPush<void>(context, EntityByIdLoader(module: related, id: recId)) : null,
    );
  }

  /// Edit one field in a small sheet and save just that value (undo in the snack bar).
  Future<void> _editField(Map<String, dynamic> field) async {
    final name = fieldName(field);
    final api = context.read<AppConfig>().apiClient;
    final picked = await showNxLiftSheet<({dynamic value})>(
      context: context,
      builder: (ctx, scroll) => _FieldEditSheet(
        field: field,
        value: _row[name],
        picklists: _picklists,
        api: api,
        module: widget.module,
        scroll: scroll,
        title: _labelFor(name),
      ),
    );
    if (picked == null || !mounted) return;
    final before = _row[name];
    if ('${before ?? ''}' == '${picked.value ?? ''}') return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _row = {..._row, name: picked.value});
    try {
      await api.putEntity(widget.module, _id, {name: picked.value});
      _timelineLoaded = false;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        key: const ValueKey('field-saved-snack'),
        content: Text('${tr('บันทึก')} ${tr(_labelFor(name))} ${tr('แล้ว')}'),
        action: SnackBarAction(
          label: tr('เลิกทำ'),
          onPressed: () async {
            if (mounted) setState(() => _row = {..._row, name: before});
            try {
              await api.putEntity(widget.module, _id, {name: before});
            } catch (e) {
              if (mounted) setState(() => _row = {..._row, name: picked.value});
              messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
            }
          },
        ),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _row = {..._row, name: before});
      messenger.showSnackBar(SnackBar(content: Text(tr(formatApiError(e)))));
    }
  }

  List<Map<String, dynamic>> _editableFields() => EntityRecordActions.editableFields(_fields, _row);

  String? _relatedModuleForField(String name) {
    switch (name) {
      case 'related_account_id':
      case 'account_id':
      case 'convert_account_id':
        return 'account';
      case 'related_contact_id':
      case 'contact_id':
      case 'convert_contact_id':
        return 'contact';
      case 'related_lead_id':
      case 'lead_id':
        return 'lead';
      case 'related_deal_id':
      case 'deal_id':
      case 'convert_deal_id':
        return 'deal';
      case 'related_job_id':
      case 'job_id':
        return 'job';
      case 'related_case_id':
      case 'case_id':
        return 'case';
      case 'related_contract_id':
      case 'contract_id':
        return 'service_contract';
      case 'related_asset_id':
      case 'asset_id':
        return 'asset';
      case 'related_quotation_id':
      case 'quotation_id':
        return 'quotation';
      case 'related_product_id':
      case 'product_id':
        return 'product';
      case 'related_service_id':
      case 'service_id':
        return 'service';
      case 'related_location_id':
      case 'location_id':
        return 'service_location';
      case 'related_inspection_id':
      case 'inspection_id':
        return 'inspection';
      default:
        return null;
    }
  }

  FieldUiType _selectTypeForModule(String module) {
    switch (module) {
      case 'lead':
        return FieldUiType.leadSelect;
      case 'account':
        return FieldUiType.accountSelect;
      case 'contact':
        return FieldUiType.contactSelect;
      case 'product':
        return FieldUiType.productSelect;
      case 'service':
        return FieldUiType.serviceSelect;
      case 'quotation':
        return FieldUiType.quotationSelect;
      case 'asset':
        return FieldUiType.assetSelect;
      case 'job':
        return FieldUiType.jobSelect;
      case 'service_location':
        return FieldUiType.locationSelect;
      case 'case':
        return FieldUiType.caseSelect;
      case 'service_contract':
        return FieldUiType.contractSelect;
      case 'inspection':
        return FieldUiType.inspectionSelect;
      case 'skill':
        return FieldUiType.skillSelect;
      default:
        return FieldUiType.picklist;
    }
  }

  Future<void> _confirmDelete() async {
    final ok = await EntityRecordActions.delete(context, module: widget.module, row: _row);
    if (!ok || !mounted) return;
    if (widget.embedded) {
      widget.onDeleted?.call();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _openEdit(BuildContext context) async {
    final saved = await EntityRecordActions.edit(context, module: widget.module, row: _row, fields: _fields, picklists: _picklists);
    if (saved && context.mounted) _reload();
  }
}


/// `product_discount` / `service_discount` with its type: "15%" or "฿100" (null for other fields).
String? catalogDiscountText(String field, Map<String, dynamic> row) {
  if (!RegExp(r'^(product|service)_discount$').hasMatch(field)) return null;
  final raw = row[field];
  if (raw == null || '$raw'.trim().isEmpty) return null;
  final n = num.tryParse('$raw'.replaceAll(',', ''));
  if (n == null) return null;
  final text = n == n.roundToDouble() ? n.toInt().toString() : n.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  return '${row['${field}_type'] ?? ''}' == 'percent' ? '$text%' : '฿$text';
}

/// One-field editor for the record detail (tap a field → this sheet → บันทึก).
class _FieldEditSheet extends StatefulWidget {
  const _FieldEditSheet({
    required this.field,
    required this.value,
    required this.picklists,
    required this.api,
    required this.module,
    required this.scroll,
    required this.title,
  });

  final Map<String, dynamic> field;
  final dynamic value;
  final Map<String, List<Map<String, dynamic>>> picklists;
  final ApiClient api;
  final String module;
  final ScrollController scroll;
  final String title;

  @override
  State<_FieldEditSheet> createState() => _FieldEditSheetState();
}

class _FieldEditSheetState extends State<_FieldEditSheet> {
  late final String _name = fieldName(widget.field);
  late dynamic _value = widget.value;
  String? _error;

  void _save() {
    final err = validateFieldValue(resolveFieldUiType(widget.field), _value, required: fieldIsRequired(widget.field));
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.of(context).pop((value: _value));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        Center(
          child: Container(width: 36, height: 4, decoration: BoxDecoration(color: theme.colorScheme.outlineVariant, borderRadius: BorderRadius.circular(2))),
        ),
        const SizedBox(height: 12),
        Text('${tr('แก้ไข')} ${tr(widget.title)}', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        NxEntityForm(
          key: const ValueKey('field-edit-form'),
          fields: [widget.field],
          values: {_name: _value},
          onChanged: (_, v) => setState(() {
            _value = v;
            _error = null;
          }),
          picklists: widget.picklists,
          api: widget.api,
          module: widget.module,
          errors: _error == null ? const {} : {_name: _error!},
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('ยกเลิก')))),
          const SizedBox(width: 10),
          Expanded(child: FilledButton(key: const ValueKey('field-edit-save'), onPressed: _save, child: Text(tr('บันทึก')))),
        ]),
      ],
    );
  }
}

