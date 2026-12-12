/// Links into the calendar-sync screen: notification / web URLs and the
/// sign-in return `moainext://app/calendar-sync?setup=<id>&business_id=<b>`.
library;

import 'app_routes.dart';

/// Query keys the screen understands (everything else is dropped).
const _keep = ['id', 'setup', 'calendar_oauth_error'];

/// `/calendar/calendar-sync?id=7` (web page / notification link) → `/calendar-sync?id=7`.
String calendarSyncAppLocation(Map<String, String> query, {bool keepBusiness = false}) {
  final q = <String, String>{
    for (final k in _keep)
      if ((query[k] ?? '').isNotEmpty) k: query[k]!,
    if (keepBusiness && (query['business_id'] ?? '').isNotEmpty) 'business_id': query['business_id']!,
  };
  return Uri(path: AppRoutes.calendarSync, queryParameters: q.isEmpty ? null : q).toString();
}

/// What the router does with a calendar-sync link.
typedef CalendarSyncLinkStep = ({String? remember, String? rememberBusiness, String? go});

/// - Signed out: remember the link (opens after sign-in, in its business) and let sign-in run.
/// - Another business: remember it with that business (the app switches Space, then opens it).
/// - Same business: open it without `business_id`.
/// Returns null for any other location, or a link without `business_id` while signed in.
CalendarSyncLinkStep? calendarSyncLinkStep(Uri uri, {required bool loggedIn, String? businessId}) {
  if (uri.path != AppRoutes.calendarSync) return null;
  final bid = (uri.queryParameters['business_id'] ?? '').trim();
  final clean = calendarSyncAppLocation(uri.queryParameters);
  if (!loggedIn) return (remember: clean, rememberBusiness: bid.isEmpty ? null : bid, go: null);
  if (bid.isEmpty) return null;
  if (bid != (businessId ?? '')) return (remember: clean, rememberBusiness: bid, go: AppRoutes.mainShell);
  return (remember: null, rememberBusiness: null, go: clean);
}
