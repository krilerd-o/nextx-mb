import '../services/realtime_service.dart';

/// Realtime events that change the chat list: a message in the open room,
/// a chat notification (message / mention in any other room), a room change.
bool isChatListEvent(RealtimeEvent e) {
  if (e.type == 'new_message' || e.type == 'room_updated' || e.type == 'room_cleared' || e.type == 'sidebar_updated') return true;
  if (e.type != 'notification') return false;
  final d = e.data;
  final meta = d['meta'] is Map ? d['meta'] as Map : const {};
  final event = '${meta['event'] ?? d['event'] ?? d['notify_event'] ?? ''}';
  if (event.startsWith('chat_')) return true;
  final type = '${d['type'] ?? ''}';
  final link = '${d['link_path'] ?? ''}';
  return (type == 'chat' || type == 'mention' || type == 'file') && (link.startsWith('/camp') || link.startsWith('/community-chat'));
}
