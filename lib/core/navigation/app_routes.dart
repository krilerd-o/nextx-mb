/// Named routes for [GoRouter]
class AppRoutes {
  AppRoutes._();

  static const String splash = '/';
  static const String login = '/login';
  static const String welcome = '/welcome';
  static const String server = '/server';
  static const String register = '/register';
  static const String lineLogin = '/login/line';
  static const String linkConfirm = '/login/link';
  static const String package = '/package';
  static const String roleSetup = '/setup/role';
  static const String tabSetup = '/setup/tabs';
  static const String tabEditor = '/settings/tabs';
  static const String roleEditor = '/settings/role';
  static const String settings = '/settings';
  static const String diagnostics = '/settings/diagnostics';
  static const String updateRequired = '/update-required';
  static const String hrHome = '/hr';
  static const String gettingStartedEdit = '/settings/appearance';
  static const String hub = '/hub';
  static const String gettingStarted = '/getting-started';
  static const String mainShell = '/main';

  static const String globalSearch = '/search';
  static const String notifications = '/notifications';
  static const String whatsNew = '/whats-new';
  static const String devices = '/devices';
  static const String attendance = '/hr/attendance';
  /// Clock in/out from the phone's widget: `/hr/punch?quick=1`.
  static const String quickPunch = '/hr/punch';
  static const String hrPoints = '/hr/points';
  static const String leaveList = '/hr/leave';
  static const String leaveRequest = '/hr/leave/request';

  /// Leave screen on one tab (`balance` | `request` | `mine` | `approve`),
  /// optionally with one request [id] picked out (from a notification).
  static String leave({String? tab, String? id}) {
    final q = {if (tab != null && tab.isNotEmpty) 'tab': tab, if (id != null && id.isNotEmpty) 'id': id};
    return q.isEmpty ? leaveList : Uri(path: leaveList, queryParameters: q).toString();
  }

  /// Notification center, optionally opening one notification ([id]).
  static String notificationsOf(String? id) =>
      (id == null || id.isEmpty) ? notifications : Uri(path: notifications, queryParameters: {'id': id}).toString();

  /// The bell, for a tapped push that carried no link: opens the row with the same text ([PushTapText]).
  static const String notificationsFromTap = '$notifications?tap=1';

  /// One announcement (`GET /api/announcements/:id`); [notificationId] = the
  /// bell row it came from (marked read when the screen opens).
  static const String announcementPattern = '/announcements/:id';
  static String announcement(String id, {String? notificationId}) => Uri(
        path: '/announcements/$id',
        queryParameters: (notificationId == null || notificationId.isEmpty) ? null : {'n': notificationId},
      ).toString();
  static const String attendanceReport = '/hr/attendance-report';

  static const String moduleHub = '/module-hub';
  static const String crmHome = '/crm';
  static const String fsmHome = '/fsm';
  static const String fieldGallery = '/debug/fields';
  static const String workspaceHome = '/workspace';
  static const String campHome = '/camp';

  /// Join a Camp room with an invite link (`/camp?join=<token>` on the web).
  static String campJoin(String token) => '/camp/join/${Uri.encodeComponent(token)}';

  /// A Camp channel / DM, optionally at message [mid].
  static String campRoom(String id, {String? mid, String? thread}) => _roomLink('/camp/$id', mid, thread);

  /// One Canvas page (web `/camp?view=canvases&canvas=<id>`).
  static String campCanvas(String id) => '/camp/canvas/${Uri.encodeComponent(id)}';

  /// `?mid=` scrolls to that message, `&thread=` opens its thread.
  static String _roomLink(String path, String? mid, String? thread) {
    final q = {
      if (mid != null && mid.isNotEmpty) 'mid': mid,
      if (thread != null && thread.isNotEmpty) 'thread': thread,
    };
    return q.isEmpty ? path : Uri(path: path, queryParameters: q).toString();
  }
  static const String aiChat = '/ai';
  static String aiShared(String token) => '/share/ai/${Uri.encodeComponent(token)}';

  /// AI Assistant opening chat [id] (notification "ไอแซคตอบแล้ว").
  static String aiOpenChat(String id) => Uri(path: aiChat, queryParameters: {'chat': id}).toString();

  /// AI Assistant with command [cmd] waiting in the composer (Home shortcut).
  static String aiCommand(String cmd) => Uri(path: aiChat, queryParameters: {'cmd': cmd}).toString();

  /// AI Assistant with [prompt] ready in the input (not sent).
  static String aiWithPrompt(String prompt) => Uri(path: aiChat, queryParameters: {'prompt': prompt}).toString();

  /// AI Assistant about one record (web context_module / context_id).
  static String aiAsk({required String module, required String id, String? title}) =>
      Uri(path: aiChat, queryParameters: {'ctx_module': module, 'ctx_id': id, if (title != null && title.isNotEmpty) 'ctx_title': title}).toString();
  /// Legacy ISAAC embed path of the notebook menu; redirects to [notebook].
  static const String isaacNotebook = '/isaac';

  /// Native ISAAC Notebook (NEXTX `/api/ai/notebooks`).
  static const String notebook = '/notebook';
  static String notebookOf(String id) => '/notebook/${Uri.encodeComponent(id)}';
  static const String aiMinuteAuto = '/ai-minute-auto';

  /// ไอแซคบันทึกประชุม (AI Minute Meeting): list, one meeting, quick actions, a room link (`/m/<code>`).
  static const String aiMinutes = '/ai-minutes';
  static String aiMinute(String id) => '/ai-minutes/${Uri.encodeComponent(id)}';
  static String aiMinutesAction(String action) => '/ai-minutes?do=${Uri.encodeQueryComponent(action)}';
  static String minuteRoomLink(String code) => '/m/${Uri.encodeComponent(code)}';
  static const String isaacAgent = '/isaac-ai-agent';
  static const String isaacSocialWatch = '/isaac-social-watch';
  static const String profile = '/profile';
  static const String profileSecurity = '/profile/security';
  static const String calendar = '/calendar';
  /// Google / Outlook calendar sync — also the sign-in return `moainext://app/calendar-sync?setup=<id>`.
  static const String calendarSync = '/calendar-sync';
  /// Admin: every account in the business.
  static const String calendarSyncAdmin = '/calendar-sync/admin';
  static const String jobs = '/jobs';
  static const String files = '/files';
  static const String mail = '/mail';
  static const String approvals = '/approvals';
  static const String commerce = '/commerce';
  static const String callLog = '/call-log';

  /// Reports & dashboards hub (`?tab=saved` opens saved reports).
  static const String reports = '/reports';
  static const String reportsSaved = '/reports?tab=saved';
  static String savedReport(String id) => '/reports/saved/$id';

  /// Deals as a Kanban board.
  static const String dealPipeline = '/deal-pipeline';

  /// Case & job reviews: follow-up / QA queue (`?view=follow_up|qa_pending|qa_fix`).
  static const String serviceReview = '/service-review';
  static const String leadRegister = '/lead-register';
  static const String commAi = '/comm-ai';
  static const String commAiSettings = '/comm-ai/settings';
  static const String commAiInsights = '/comm-ai/insights';
  static const String commAiHistory = '/comm-ai/history';
  static String commAiCall(String callId) => '/comm-ai/calls/${Uri.encodeComponent(callId)}';
  static String commAiSummary(String id) => '/comm-ai/summaries/${Uri.encodeComponent(id)}';

  /// One group of the menu page (web nav rail group), e.g. `/menu/service`.
  static String menuGroup(String id) => '/menu/$id';

  static String crmModule(String module) => '/crm/$module';
  static String crmRecord(String module, String id) => '/crm/$module/$id';
  static String fsmModule(String module) => '/fsm/$module';
  static String fsmRecord(String module, String id) => '/fsm/$module/$id';

  /// Quotation / job step form (`mode`: create | edit | duplicate | revise).
  static String docForm(String module, {String mode = 'create', String? id}) =>
      Uri(path: '/form/$module', queryParameters: {'mode': mode, if (id != null && id.isNotEmpty) 'id': id}).toString();
  static String activity(String id) => '/calendar/$id';
  static String job(String id) => '/jobs/$id';
  static String board(String id) => '/workspace/$id';
  static String task(String boardId, String taskId) => '/workspace/$boardId/$taskId';

  /// Omni Chat (customer chats): inbox, one conversation, channels.
  static const String omniChat = '/omni-chat';
  static const String omniChannels = '/omni-chat/channels';
  static String omniConversation(String id) => '/omni-chat/${Uri.encodeComponent(id)}';
}
