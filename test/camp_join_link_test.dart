import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/navigation/app_routes.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';
import 'package:nextx_mobile/screens/camp/camp_room_icons.dart';

void main() {
  test('web invite link opens the join screen', () {
    expect(AppRoutes.campJoin('7.abc_DEF-123'), '/camp/join/7.abc_DEF-123');
    expect(notificationDeepLink('/camp?join=7.abc_DEF-123'), '/camp/join/7.abc_DEF-123');
    // a normal room link still opens the room
    expect(notificationDeepLink('/camp?room=26'), AppRoutes.campRoom('26'));
  });

  test('curated Lucide names from the web resolve', () {
    for (final n in ['Rocket', 'Users', 'ChartBar', 'Megaphone', 'Kanban']) {
      expect(campLucideIcons[n], isNotNull, reason: n);
    }
    expect(campRoomColor({'room_color': '#8b5cf6'})?.toARGB32(), 0xFF8B5CF6);
    expect(campRoomColor({'room_color': 'bad'}), isNull);
  });
}
