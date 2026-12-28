import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../widgets/nx_icons.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../screens/crm/deal_pipeline_screen.dart';
import '../../screens/reports/reports_hub_screen.dart';
import '../../screens/reports/saved_report_screen.dart';
import '../../screens/ai/assistant/ai_assistant_screen.dart';
import '../../screens/ai/assistant/ai_shared_chat_screen.dart';
import '../../screens/ai/isaac_coming_soon_screen.dart';
import '../../screens/ai/isaac_embed_screen.dart';
import '../../screens/minutes/minute_detail_screen.dart';
import '../../screens/minutes/minutes_home_screen.dart';
import '../../screens/notebook/notebook_home_screen.dart';
import '../../screens/notebook/notebook_screen.dart';
import '../../screens/approvals/approvals_screen.dart';
import '../../screens/commerce/commerce_home_screen.dart';
import '../../screens/app_shell.dart';
import '../../screens/auth/login_screen.dart';
import '../../screens/calendar/calendar_home_screen.dart';
import '../../screens/calendar/calendar_sync_admin_screen.dart';
import '../../screens/calendar/calendar_sync_screen.dart';
import '../../screens/camp/camp_home_screen.dart';
import '../../screens/camp/camp_canvas.dart' show CampCanvasPageScreen;
import '../../screens/camp/camp_join_screen.dart';
import '../../screens/omni/omni_channels_screen.dart';
import '../../screens/omni/omni_conversation_screen.dart';
import '../../screens/omni/omni_inbox_screen.dart';
import '../omni/omni.dart';
import '../../screens/crm/crm_home_screen.dart';
import '../../screens/fsm/fsm_home_screen.dart';
import '../../screens/crm/field_gallery_screen.dart';
import '../../screens/hub/business_hub_screen.dart';
import '../../screens/hr/attendance_screen.dart';
import '../../screens/hr/attendance_report_screen.dart';
import '../../screens/hr/points_screen.dart';
import '../../screens/hr/leave_screen.dart';
import '../../screens/jobs/my_jobs_screen.dart';
import '../../screens/module/module_hub_screen.dart';
import '../../screens/module/menu_group_screen.dart';
import '../../screens/crm/call_log_screen.dart';
import '../../screens/lead_register/lead_form_detail_screen.dart';
import '../../screens/lead_register/lead_form_fill_screen.dart';
import '../../screens/lead_register/lead_register_home_screen.dart';
import '../../screens/comm_ai/call_summary_screen.dart';
import '../../screens/comm_ai/comm_ai_history_screen.dart';
import '../../screens/comm_ai/comm_ai_insights_screen.dart';
import '../../screens/comm_ai/comm_ai_settings_screen.dart';
import '../../screens/notifications/announcement_screen.dart';
import '../../screens/notifications/notification_center_screen.dart';
import '../../screens/whats_new/whats_new_screen.dart';
import '../../screens/settings/devices_screen.dart';
import '../../screens/onboarding/getting_started_screen.dart';
import '../../screens/profile_screen.dart';
import '../../screens/splash_screen.dart';
import '../../screens/workspace/workspace_home_screen.dart';
import '../../screens/deep_link_loaders.dart';
import '../../screens/files/files_home_screen.dart';
import '../../screens/mail/mail_home_screen.dart';
import '../../screens/search/global_search_screen.dart';
import '../app_alice.dart';
import '../app_config.dart';
import '../push_navigation.dart';
import 'push_tap.dart';
import 'app_routes.dart';
import 'calendar_sync_link.dart';
import 'onboarding_redirect.dart';
import '../auth_redirect.dart';
import '../invite_link.dart';
import '../server_profile.dart';
import '../../screens/update_required_screen.dart';
import '../shell_tabs.dart';
import '../../screens/auth/server_screen.dart';
import '../../screens/auth/welcome_screen.dart';
import '../../screens/hr/hr_home_screen.dart';
import '../../screens/hub/package_picker_screen.dart';
import '../../screens/onboarding/role_setup_screen.dart';
import '../../screens/onboarding/tab_setup_screen.dart';
import '../../screens/settings_screen.dart';
import '../../screens/settings/diagnostics_screen.dart';
import 'notification_deep_link.dart';
import '../qr_login.dart';
import 'route_access.dart';
import '../nx_transitions.dart';
import '../../widgets/ai_consent_gate.dart';
import '../../widgets/business_switch_guard.dart';
import '../i18n.dart';
import '../../screens/profile/profile_hub_screen.dart';
import '../../screens/doc_form/doc_form_launcher.dart';
import '../../screens/review/review_queue_screen.dart';

/// Last `moainext://app/push-open` link acted on (see the redirect).
String? _handledPushOpen;

GoRouter createAppRouter(AppConfig config) {
  // The redirect below pushes a tapped notification; GoRouter.of(context) throws inside a redirect
  // (go_router: "throws when it is called during redirects"), so keep our own reference.
  late final GoRouter router;
  final navKey = appAliceNavigatorKey ?? GlobalKey<NavigatorState>();
  config.pushSwitchUi = PushSwitchUi(
    confirm: (name) => _confirmPushSwitch(navKey, name),
    closePages: () {
      navKey.currentState?.popUntil((r) => r.isFirst || r.settings.name != null);
      router.go(AppRoutes.mainShell);
    },
    message: (text) {
      WidgetsBinding.instance.addPostFrameCallback((_) => appMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(text))));
      WidgetsBinding.instance.scheduleFrame();
    },
  );
  return router = GoRouter(
    navigatorKey: navKey,
    observers: [NxTransitionObserver()],
    refreshListenable: Listenable.merge([config, PushNavigation.instance]),
    initialLocation: AppRoutes.splash,
    redirect: (context, state) {
      // LINE started with ?app=1 comes back as moainext://app/login?token=… (or ?error=).
      if (state.uri.path == AppRoutes.login && !config.isLoggedIn) {
        final r = parseAuthRedirect(state.uri.toString());
        if (r != null && (r.token != null || r.error != null || r.mergeIntent != null)) {
          config.handleAuthDeepLink(r);
          // Drop the query so later refreshes don't hand the same link over again.
          return AppRoutes.login;
        }
      }
      // Huawei (HMS) push tap: moainext://app/push-open?url=…&id=…&notification_id=…
      if (state.uri.path == '/push-open') {
        final data = pushOpenLinkData(state.uri);
        // Once per link (refreshes re-run this redirect on the same link), and after
        // this redirect: remembering refreshes the router, which must not re-enter it.
        final link = state.uri.toString();
        if (data != null && link != _handledPushOpen) {
          _handledPushOpen = link;
          Future.microtask(() => handlePushTap(data, source: 'hms-link'));
        }
        return config.isLoggedIn ? AppRoutes.mainShell : AppRoutes.login;
      }
      // QR from the web scanned with the phone camera → login screen finishes it.
      final qr = state.uri.path == '/qr-login'
          ? QrLoginLink.parse('moainext://app/qr-login?${state.uri.query}')
          : QrLoginLink.parse(state.uri.toString());
      if (qr != null) {
        config.stashQr(qr);
        return config.isLoggedIn ? AppRoutes.mainShell : AppRoutes.login;
      }
      // Server requires a newer app (GET /api/health → mobile.min_version).
      if (config.isReady && config.updateNeed == UpdateNeed.required) {
        return state.matchedLocation == AppRoutes.updateRequired ? null : AppRoutes.updateRequired;
      }
      if (state.matchedLocation == AppRoutes.updateRequired) return AppRoutes.splash;
      final invite = parseInviteLink(state.uri);
      if (invite != null) {
        config.stashInvite(invite);
        return config.isLoggedIn ? AppRoutes.mainShell : AppRoutes.login;
      }
      // Calendar-sync sign-in return / notification: keep it through sign-in and Space switch.
      final calStep = calendarSyncLinkStep(state.uri, loggedIn: config.isLoggedIn, businessId: config.session.businessId);
      if (calStep != null) {
        if (calStep.remember != null && PushNavigation.instance.pending != calStep.remember) {
          PushNavigation.instance.remember(calStep.remember, businessId: calStep.rememberBusiness);
        }
        if (calStep.go != null) return calStep.go;
      }
      final loc = state.matchedLocation;
      if (kDebugMode &&
          (loc == AppRoutes.fieldGallery ||
              state.uri.path == AppRoutes.fieldGallery ||
              state.uri.fragment == AppRoutes.fieldGallery ||
              state.uri.fragment.endsWith('debug/fields'))) {
        return null;
      }
      final step = onboardingRedirect(
        loc: loc,
        ready: config.isReady,
        loggedIn: config.isLoggedIn,
        serverConfirmed: config.serverConfirmed,
        hasBusiness: config.hasBusinessContext,
        hasPackage: config.hasPackage,
        roleSetupDone: config.roleSetupDone,
      );
      if (step != null) return step;
      if (!config.isLoggedIn || !config.hasBusinessContext || !config.hasPackage || !config.roleSetupDone) {
        return null; // still in the sign-in / setup flow
      }
      // A push from another Space's business: switch Space first, open after.
      if (config.holdPushForSpace()) return accessRedirectFor(config.session, loc);
      final pending = PushNavigation.instance.take();
      if (pending != null && pending.isNotEmpty && pending != loc) {
        // A tapped notification opens ON TOP of the app (home stays below),
        // so back returns into the app instead of closing it.
        final blocked = accessRedirectFor(config.session, pending);
        final target = blocked ?? pending;
        // The role cannot open that menu: say so instead of landing on home silently.
        if (blocked != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => appMessengerKey.currentState?.showSnackBar(
                SnackBar(content: Text(tr('ไม่มีสิทธิ์เปิดเมนูนี้ — ติดต่อผู้ดูแลเพื่อขอสิทธิ์'))),
              ));
        }
        WidgetsBinding.instance.addPostFrameCallback((_) => router.push(target));
        // A refresh that keeps the same route schedules no frame → make sure the push runs now.
        WidgetsBinding.instance.scheduleFrame();
        final current = accessRedirectFor(config.session, loc);
        if (loc == AppRoutes.splash) return AppRoutes.mainShell;
        return current;
      }
      return accessRedirectFor(config.session, loc);
    },
    errorBuilder: (context, state) => _RouteNotFoundScreen(location: state.uri.toString()),
    routes: [
      GoRoute(path: AppRoutes.register, redirect: (_, _) => AppRoutes.login),
      GoRoute(path: AppRoutes.updateRequired, builder: (_, _) => const UpdateRequiredScreen()),
      GoRoute(
        path: AppRoutes.splash,
        builder: (_, _) => const SplashScreen(),
      ),
      GoRoute(
        path: AppRoutes.login,
        builder: (_, _) => const LoginScreen(),
      ),
      GoRoute(
        path: AppRoutes.welcome,
        builder: (_, _) => const WelcomeScreen(),
      ),
      GoRoute(
        path: AppRoutes.server,
        builder: (_, _) => const ServerScreen(),
      ),
      GoRoute(
        path: AppRoutes.package,
        builder: (_, _) => const PackagePickerScreen(),
      ),
      GoRoute(
        path: AppRoutes.roleSetup,
        builder: (_, _) => const RoleSetupScreen(),
      ),
      GoRoute(
        path: AppRoutes.tabSetup,
        builder: (_, state) => TabSetupScreen(initial: state.extra is ShellTabsConfig ? state.extra as ShellTabsConfig : null),
      ),
      GoRoute(
        path: AppRoutes.tabEditor,
        builder: (_, _) => const TabSetupScreen(fromSettings: true),
      ),
      GoRoute(
        path: AppRoutes.roleEditor,
        builder: (_, _) => const RoleSetupScreen(fromSettings: true),
      ),
      GoRoute(
        path: AppRoutes.settings,
        builder: (_, _) => const SettingsScreen(),
      ),
      GoRoute(
        path: AppRoutes.diagnostics,
        builder: (_, _) => const DiagnosticsScreen(),
      ),
      GoRoute(
        path: AppRoutes.hrHome,
        builder: (_, _) => const HrHomeScreen(standalone: true),
      ),
      GoRoute(
        path: AppRoutes.fieldGallery,
        builder: (_, _) => const FieldGalleryScreen(),
      ),
      GoRoute(
        path: AppRoutes.hub,
        builder: (_, _) => const BusinessHubScreen(),
      ),
      GoRoute(
        path: AppRoutes.gettingStarted,
        builder: (_, _) => const GettingStartedScreen(),
      ),
      GoRoute(
        path: AppRoutes.mainShell,
        // A new business / package = a fresh shell: every tab (Home, calendar,
        // lists, search, notifications) reloads for it instead of keeping the
        // previous business's data.
        builder: (_, _) => Selector<AppConfig, String>(
          selector: (_, c) => '${c.session.businessId}|${c.session.packageCode}',
          builder: (_, scope, _) => AppShell(key: ValueKey('shell-$scope')),
        ),
      ),
      GoRoute(
        path: AppRoutes.notifications,
        builder: (_, state) => NotificationCenterScreen(
          focusId: state.uri.queryParameters['id'],
          tapText: state.uri.queryParameters['tap'] == '1' ? PushTapText.take() : null,
        ),
      ),
      // A tapped announcement push / bell row (like the notification center: no menu gate).
      GoRoute(
        path: AppRoutes.announcementPattern,
        builder: (_, state) => AnnouncementScreen(
          id: state.pathParameters['id'] ?? '',
          notificationId: state.uri.queryParameters['n'],
        ),
      ),
      GoRoute(
        path: AppRoutes.devices,
        builder: (_, _) => const DevicesScreen(),
      ),
      GoRoute(
        path: AppRoutes.whatsNew,
        builder: (_, _) => const WhatsNewScreen(),
      ),
      GoRoute(
        path: AppRoutes.attendance,
        builder: (_, _) => const AttendanceScreen(),
      ),
      // Home-screen widget (iOS) → clock in / out at once.
      GoRoute(
        path: AppRoutes.quickPunch,
        builder: (_, state) => AttendanceScreen(quickPunch: state.uri.queryParameters['quick'] == '1'),
      ),
      GoRoute(
        path: AppRoutes.hrPoints,
        builder: (_, _) => const HrPointsScreen(),
      ),
      GoRoute(
        path: AppRoutes.leaveList,
        builder: (_, state) {
          final q = state.uri.queryParameters;
          return LeaveScreen(initialTab: leaveTabIndex(q['tab']), focusId: q['id']);
        },
      ),
      GoRoute(
        path: AppRoutes.attendanceReport,
        builder: (_, _) => const AttendanceReportScreen(),
      ),
      GoRoute(
        path: AppRoutes.leaveRequest,
        builder: (_, _) => const LeaveScreen(initialTab: 1),
      ),
      GoRoute(
        path: AppRoutes.moduleHub,
        builder: (_, _) => const ModuleHubScreen(),
      ),
      GoRoute(
        path: '/menu/:group',
        builder: (_, state) => MenuGroupScreen(groupId: state.pathParameters['group'] ?? ''),
      ),
      GoRoute(
        path: AppRoutes.callLog,
        // `?id=` (a call from a link) opens that call; `?tab=target|report|team`.
        builder: (_, state) {
          final id = state.uri.queryParameters['id'];
          if (id != null && id.isNotEmpty) return CallLogByIdLoader(id: id);
          final tab = const {'target': 1, 'targets': 1, 'report': 2, 'reports': 2, 'team': 3}[state.uri.queryParameters['tab'] ?? ''] ?? 0;
          return CallLogScreen(initialTab: tab);
        },
      ),
      GoRoute(
        path: AppRoutes.reports,
        builder: (_, state) => ReportsHubScreen(initialTab: state.uri.queryParameters['tab'] == 'saved' ? 1 : 0),
      ),
      GoRoute(
        path: '/reports/saved/:id',
        builder: (_, state) => SavedReportScreen(id: state.pathParameters['id'] ?? ''),
      ),
      GoRoute(
        path: AppRoutes.dealPipeline,
        builder: (_, _) => const DealPipelineScreen(),
      ),
      GoRoute(
        path: AppRoutes.serviceReview,
        builder: (_, state) => ReviewQueueScreen(initialView: state.uri.queryParameters['view']),
      ),
      GoRoute(
        path: AppRoutes.leadRegister,
        builder: (_, _) => const LeadRegisterHomeScreen(),
      ),
      // Web link /lead-register/:id (notifications) and /lead-register/:id/fill[?kiosk=1&lead=ID]
      GoRoute(
        path: '${AppRoutes.leadRegister}/:id',
        builder: (_, state) => LeadFormDetailScreen(formId: int.tryParse(state.pathParameters['id'] ?? '') ?? 0),
      ),
      GoRoute(
        path: '${AppRoutes.leadRegister}/:id/fill',
        builder: (_, state) => LeadFormFillScreen(
          formId: int.tryParse(state.pathParameters['id'] ?? '') ?? 0,
          kiosk: state.uri.queryParameters['kiosk'] == '1',
          leadId: int.tryParse(state.uri.queryParameters['lead'] ?? ''),
        ),
      ),
      GoRoute(
        path: AppRoutes.commAi,
        redirect: (_, state) => commAiHistoryRedirect(state.uri),
        builder: (_, state) => CommAiHistoryScreen(initialUserId: state.uri.queryParameters['user'], initialQuery: state.uri.queryParameters['q']),
      ),
      // Web links (notifications, DMs): /comm-ai/history?call=<id> | ?summary=<id>
      GoRoute(
        path: AppRoutes.commAiHistory,
        redirect: (_, state) => commAiHistoryRedirect(state.uri) ?? Uri(path: AppRoutes.commAi, queryParameters: state.uri.queryParameters.isEmpty ? null : state.uri.queryParameters).toString(),
      ),
      GoRoute(
        path: '/comm-ai/calls/:id',
        builder: (_, state) => CallSummaryScreen(callId: state.pathParameters['id'] ?? ''),
      ),
      GoRoute(
        path: '/comm-ai/summaries/:id',
        builder: (_, state) => ChatSummaryDetailScreen(id: state.pathParameters['id'] ?? ''),
      ),
      GoRoute(
        path: AppRoutes.commAiInsights,
        builder: (_, _) => const CommAiInsightsScreen(),
      ),
      GoRoute(
        path: AppRoutes.commAiSettings,
        builder: (_, _) => const CommAiSettingsScreen(),
      ),
      GoRoute(
        path: AppRoutes.crmHome,
        builder: (_, _) => const CrmHomeScreen(),
      ),
      GoRoute(
        path: AppRoutes.fsmHome,
        builder: (_, _) => const FsmHomeScreen(),
      ),
      GoRoute(
        path: AppRoutes.workspaceHome,
        builder: (_, _) => const WorkspaceHomeScreen(),
      ),
      // Team Chat is gone: its links (older notifications, widgets) open the same rooms in Camp.
      GoRoute(path: '/chat', redirect: (_, state) => state.uri.path == '/chat' ? AppRoutes.campHome : null, routes: [
        GoRoute(
          path: ':roomId',
          redirect: (_, state) => AppRoutes.campRoom(
            state.pathParameters['roomId'] ?? '',
            mid: state.uri.queryParameters['mid'],
            thread: state.uri.queryParameters['thread'],
          ),
        ),
      ]),
      GoRoute(
        path: AppRoutes.campHome,
        redirect: (_, state) {
          final join = state.uri.queryParameters['join'];
          return (join != null && join.isNotEmpty) ? AppRoutes.campJoin(join) : null;
        },
        builder: (_, _) => const CampHomeScreen(),
      ),
      // Omni Chat (customer chats). /omni-chat/channels before /omni-chat/:id.
      GoRoute(
        path: AppRoutes.omniChat,
        builder: (_, state) => OmniInboxScreen(key: ValueKey('omni-${state.uri.queryParameters['ch'] ?? ''}'), initialChannelId: state.uri.queryParameters['ch']),
      ),
      GoRoute(path: AppRoutes.omniChannels, builder: (_, _) => const OmniChannelsScreen()),
      GoRoute(
        path: '${AppRoutes.omniChat}/:id',
        builder: (_, state) => OmniConversationScreen(
          key: ValueKey('omni-conv-${state.pathParameters['id']}-${state.uri.queryParameters['m'] ?? ''}'),
          conversationId: state.pathParameters['id'] ?? '',
          focusMessageId: state.uri.queryParameters['m'],
        ),
      ),
      // Web links (/social-platform?ch=&cv=, AI tools ?channel=&conversation=).
      GoRoute(path: '/social-platform', redirect: (_, state) => omniRouteFromWeb(state.uri)),
      GoRoute(
        path: AppRoutes.aiChat,
        builder: (_, state) {
          final q = state.uri.queryParameters;
          return AiConsentGate(child: AiAssistantScreen(contextModule: q['ctx_module'], contextId: q['ctx_id'], contextTitle: q['ctx_title'], initialPrompt: q['prompt'] ?? q['share_text'], initialChatId: q['chat'] ?? q['c'], initialCommand: q['cmd']));
        },
      ),
      GoRoute(
        path: '/share/ai/:token',
        builder: (_, state) => AiSharedChatScreen(token: state.pathParameters['token'] ?? ''),
      ),
      // ISAAC AI (same routes as the web menu group).
      // ISAAC Notebook is native now; old ISAAC / web links land on it.
      GoRoute(path: AppRoutes.isaacNotebook, redirect: (_, _) => AppRoutes.notebook),
      GoRoute(path: AppRoutes.notebook, builder: (_, _) => const AiConsentGate(child: NotebookHomeScreen())),
      GoRoute(
        path: '/notebook/:id',
        // ?recording=<rid>[&note=<nid>]: a finished recording's summary note opens after load.
        builder: (_, state) => AiConsentGate(
          child: NotebookScreen(
            key: ValueKey(state.uri.toString()),
            id: state.pathParameters['id'] ?? '',
            openRecordingId: state.uri.queryParameters['recording'],
            openNoteId: state.uri.queryParameters['note'],
          ),
        ),
      ),
      GoRoute(
        path: '/notebook/:id/source/:sid',
        builder: (_, state) => AiConsentGate(child: NotebookSourceDeepLink(id: state.pathParameters['id'] ?? '', sourceId: state.pathParameters['sid'] ?? '')),
      ),
      GoRoute(path: '/ai/notebook', redirect: (_, _) => AppRoutes.notebook),
      GoRoute(path: '/ai/notebook/:id', redirect: (_, state) => notebookWebRedirect(state.pathParameters['id'] ?? '', state.uri.queryParameters)),
      GoRoute(path: AppRoutes.aiMinuteAuto, builder: (_, _) => const AiConsentGate(child: IsaacEmbedScreen(menu: 'minute_auto'))),
      // AI features ask for consent first (App Store 5.1.2(i)); a meeting join link (/m/:code) does not —
      // its lobby already says what the room transcribes / records.
      GoRoute(path: AppRoutes.aiMinutes, builder: (_, state) => AiConsentGate(child: MinutesHomeScreen(key: ValueKey(state.uri.toString()), initialAction: state.uri.queryParameters['do']))),
      GoRoute(path: '/ai-minutes/:id', builder: (_, state) => AiConsentGate(child: MinuteDetailScreen(key: ValueKey(state.pathParameters['id']), meetingId: state.pathParameters['id'] ?? ''))),
      GoRoute(path: '/m/:code', builder: (_, state) => MinutesHomeScreen(key: ValueKey(state.uri.toString()), initialAction: 'join:${state.pathParameters['code'] ?? ''}')),
      GoRoute(path: AppRoutes.isaacAgent, builder: (_, _) => const IsaacComingSoonScreen(product: 'agent')),
      GoRoute(path: AppRoutes.isaacSocialWatch, builder: (_, _) => const IsaacComingSoonScreen(product: 'social_watch')),
      GoRoute(
        path: AppRoutes.profile,
        builder: (_, _) => const ProfileHubScreen(),
      ),
      GoRoute(
        path: AppRoutes.profileSecurity,
        builder: (_, _) => const ProfileScreen(),
      ),
      GoRoute(
        path: AppRoutes.calendar,
        // `?view=list&due=overdue|today|upcoming` — Home cards open my activities in that bucket.
        builder: (_, state) => CalendarHomeScreen(
          key: ValueKey('cal-${state.uri.query}'),
          initialView: state.uri.queryParameters['view'],
          due: state.uri.queryParameters['due'],
        ),
      ),
      GoRoute(
        path: AppRoutes.calendarSync,
        builder: (_, state) => CalendarSyncScreen(
          setupId: state.uri.queryParameters['setup'],
          oauthError: state.uri.queryParameters['calendar_oauth_error'],
          focusId: state.uri.queryParameters['id'],
        ),
      ),
      GoRoute(
        path: AppRoutes.calendarSyncAdmin,
        builder: (_, _) => const CalendarSyncAdminScreen(),
      ),
      GoRoute(
        path: AppRoutes.jobs,
        builder: (_, _) => const MyJobsScreen(),
      ),
      GoRoute(
        path: AppRoutes.globalSearch,
        builder: (_, _) => const GlobalSearchScreen(),
      ),
      GoRoute(
        path: AppRoutes.files,
        builder: (_, _) => const FilesHomeScreen(),
      ),
      GoRoute(
        path: AppRoutes.mail,
        builder: (_, _) => const MailHomeScreen(),
      ),
      GoRoute(
        path: AppRoutes.approvals,
        builder: (_, _) => const ApprovalsScreen(),
      ),
      GoRoute(
        path: AppRoutes.commerce,
        builder: (_, _) => const CommerceHomeScreen(),
      ),
      // Web-style URLs (`https://<host>/modules/...`) arriving via Android App Links /
      // iOS Universal Links — reuse the push-payload mapper.
      GoRoute(
        path: '/modules/:module',
        redirect: (_, state) => notificationDeepLink(state.uri.toString()),
      ),
      GoRoute(
        path: '/modules/:module/view/:id',
        redirect: (_, state) => notificationDeepLink(state.uri.toString()),
      ),
      GoRoute(
        path: '/modules/:module/:id',
        redirect: (_, state) => notificationDeepLink(state.uri.toString()),
      ),
      GoRoute(
        path: '/modules/:module/:id/edit',
        redirect: (_, state) => notificationDeepLink(state.uri.toString()),
      ),
      // Quotation / job step forms (web form links + in-app links).
      GoRoute(
        path: '/form/:module',
        builder: (_, state) {
          final q = state.uri.queryParameters;
          return DocFormRoutePage(module: state.pathParameters['module'] ?? 'quotation', mode: docFormModeOf(q['mode']), id: q['id']);
        },
      ),
      GoRoute(
        path: '/crm/:module/:id',
        builder: (_, state) => EntityByIdLoader(
          module: state.pathParameters['module'] ?? 'lead',
          id: state.pathParameters['id'] ?? '',
          tab: state.uri.queryParameters['tab'],
          comment: state.uri.queryParameters['comment'],
        ),
      ),
      GoRoute(
        path: '/crm/:module',
        builder: (_, state) => EntityListRoute(module: state.pathParameters['module'] ?? 'lead'),
      ),
      GoRoute(
        path: '/fsm/:module/:id',
        builder: (_, state) => EntityByIdLoader(
          module: state.pathParameters['module'] ?? 'job',
          id: state.pathParameters['id'] ?? '',
          tab: state.uri.queryParameters['tab'],
          comment: state.uri.queryParameters['comment'],
        ),
      ),
      GoRoute(
        path: '/fsm/:module',
        builder: (_, state) => EntityListRoute(module: state.pathParameters['module'] ?? 'job'),
      ),
      // Web page / notification link (`/calendar/calendar-sync?id=…`, `/settings/calendar-sync`).
      GoRoute(path: '/calendar/calendar-sync', redirect: (_, state) => calendarSyncAppLocation(state.uri.queryParameters, keepBusiness: true)),
      GoRoute(path: '/settings/calendar-sync', redirect: (_, state) => calendarSyncAppLocation(state.uri.queryParameters, keepBusiness: true)),
      GoRoute(
        path: '/calendar/:id',
        builder: (_, state) => ActivityByIdLoader(
          id: state.pathParameters['id'] ?? '',
          tab: state.uri.queryParameters['tab'],
          comment: state.uri.queryParameters['comment'],
        ),
      ),
      GoRoute(
        path: '/jobs/:id',
        builder: (_, state) => JobByIdLoader(id: state.pathParameters['id'] ?? ''),
      ),
      GoRoute(
        path: '/workspace/:boardId/:taskId',
        builder: (_, state) => TaskByIdLoader(
          boardId: state.pathParameters['boardId'] ?? '',
          taskId: state.pathParameters['taskId'] ?? '',
        ),
      ),
      GoRoute(
        path: '/workspace/:boardId',
        builder: (_, state) => BoardByIdLoader(boardId: state.pathParameters['boardId'] ?? ''),
      ),
      GoRoute(
        path: '/camp/join/:token',
        builder: (_, state) => CampJoinScreen(token: state.pathParameters['token'] ?? ''),
      ),
      GoRoute(
        path: '/camp/canvas/:id',
        builder: (_, state) => CampCanvasPageScreen(canvasId: state.pathParameters['id'] ?? ''),
      ),
      GoRoute(
        path: '/camp/:roomId',
        builder: (_, state) => ChatByIdLoader(
          roomId: state.pathParameters['roomId'] ?? '',
          focusMessageId: state.uri.queryParameters['mid'],
          threadRootId: state.uri.queryParameters['thread'],
        ),
      ),
    ],
  );
}

/// At home with nothing running the switch just happens. With a page open it
/// asks: the page belongs to the current business and closes (unsaved input too).
Future<bool> _confirmPushSwitch(GlobalKey<NavigatorState> navKey, String name) async {
  final nav = navKey.currentState;
  if (nav == null || !nav.mounted) return true;
  if (!nav.canPop()) return confirmBusinessSwitch(nav.context);
  final ok = await showDialog<bool>(
    context: nav.context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('push-switch-confirm'),
      title: Text(tr('สลับไปธุรกิจ $name')),
      content: Text(tr('แจ้งเตือนนี้อยู่ในอีกธุรกิจ หน้าที่เปิดอยู่จะถูกปิด ข้อมูลที่ยังไม่บันทึกจะหายไป')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('สลับธุรกิจ'))),
      ],
    ),
  );
  return ok == true && nav.mounted && await confirmBusinessSwitch(nav.context);
}

class _RouteNotFoundScreen extends StatelessWidget {
  const _RouteNotFoundScreen({required this.location});
  final String location;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('ไม่พบหน้า'))),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(NxI.unlink, size: 48, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: 12),
              Text(tr('ไม่พบหน้าที่ต้องการในแอป'), style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                tr(location),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => context.go(AppRoutes.mainShell),
                child: Text(tr('กลับหน้าหลัก')),
              ),
              const SizedBox(height: 8),
              // Most stray links come from a notification: its text is still readable there.
              TextButton(
                key: const ValueKey('route-not-found-notifications'),
                onPressed: () => context.go(AppRoutes.notifications),
                child: Text(tr('ดูการแจ้งเตือน')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
