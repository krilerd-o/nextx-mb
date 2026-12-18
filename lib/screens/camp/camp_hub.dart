import 'package:flutter/widgets.dart';

import '../../core/chat_format.dart';

/// What the Camp tabs share (หน้าหลัก · ข้อความ · กิจกรรม · ค้นหา): the room
/// list the home tab loads, unread counts for the floating bar, and the
/// home tab's actions (open a room, new message) so every tab opens rooms
/// the same way.
class CampHub extends ChangeNotifier {
  List<Map<String, dynamic>> rooms = const [];
  Map<String, int> mentionCounts = const {};

  /// Unread items of the activity feed (server `unread`).
  int activityUnread = 0;

  /// Set by the home tab.
  Future<void> Function(Map<String, dynamic> room, {String? focus})? open;
  Future<void> Function()? newDm;

  /// Two-pane (tablet / unfolded): the room shown on the right, opened from
  /// any tab. [selectedFocus] = a message to jump to.
  Map<String, dynamic>? selected;
  String? selectedFocus;

  void select(Map<String, dynamic> room, {String? focus}) {
    selected = room;
    selectedFocus = focus;
    notifyListeners();
  }

  void clearSelection() {
    if (selected == null) return;
    selected = null;
    selectedFocus = null;
    notifyListeners();
  }

  bool isSelected(Map<String, dynamic> r) => selected != null && '${selected!['id']}' == '${r['id']}';
  Future<void> Function()? compose;
  VoidCallback? reload;

  static bool isDm(Map<String, dynamic> r) => chatRoomIsDm(r) || r['room_type'] == 'mpim' || r['room_type'] == 'group_dm';

  List<Map<String, dynamic>> get dms => [for (final r in rooms) if (isDm(r)) r];

  /// Unread messages in direct messages (muted ones don't count).
  int get dmUnread => dms.where((r) => r['muted'] != true).fold(0, (a, r) => a + chatUnread(r));

  /// A channel (not a DM) has something new.
  bool get channelUnread => rooms.any((r) => !isDm(r) && r['muted'] != true && chatUnread(r) > 0);

  String _sig = '';

  /// The home tab publishes what it loaded; listeners hear only real changes.
  void publish(List<Map<String, dynamic>> next, Map<String, int> mentions) {
    final sig = '${next.length}|${[for (final r in next) '${r['id']}:${chatUnread(r)}:${r['muted']}:${r['starred']}:${r['last_message'] is Map ? (r['last_message'] as Map)['id'] : ''}'].join(',')}|$mentions';
    rooms = next;
    mentionCounts = mentions;
    if (sig == _sig) return;
    _sig = sig;
    _notifyLater();
  }

  void setActivityUnread(int n) {
    if (n == activityUnread) return;
    activityUnread = n;
    _notifyLater();
  }

  bool _scheduled = false;
  void _notifyLater() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      notifyListeners();
    });
  }

  Map<String, dynamic>? roomById(String? id) {
    if (id == null) return null;
    for (final r in rooms) {
      if ('${r['id']}' == id) return r;
    }
    return null;
  }
}
