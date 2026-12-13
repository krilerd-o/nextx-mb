import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/navigation/notification_deep_link.dart';

void main() {
  test('readable Camp links open the room / message / thread', () {
    expect(notificationDeepLink('/camp/r/26-sales'), '/camp/26');
    expect(notificationDeepLink('/camp/r/26-sales/m/345'), '/camp/26?mid=345');
    expect(notificationDeepLink('/camp/r/26/m/350?thread=345'), '/camp/26?mid=350&thread=345');
    expect(notificationDeepLink('/camp/r/26-%E0%B8%9D%E0%B9%88%E0%B8%B2%E0%B8%A2/m/9'), '/camp/26?mid=9');
    // old form keeps working
    expect(notificationDeepLink('/camp?room=26&mid=345'), '/camp/26?mid=345');
  });

  test('Camp links tapped in a message stay in the app (same host only)', () {
    const base = 'https://app.example.com';
    expect(campInAppRoute('https://app.example.com/camp/r/5-x/m/9?thread=8', base), '/camp/5?mid=9&thread=8');
    expect(campInAppRoute('https://app.example.com/camp?room=5', base), '/camp/5');
    expect(campInAppRoute('https://evil.test/camp/r/5', base), isNull);
    expect(campInAppRoute('https://app.example.com/modules/lead?open=1', base), isNull);
    expect(campInAppRoute('https://app.example.com/camp', base), isNull);
  });
}
