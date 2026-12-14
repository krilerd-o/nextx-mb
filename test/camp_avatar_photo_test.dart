import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nextx_mobile/screens/chat/home/chat_list_widgets.dart';
import 'package:nextx_mobile/widgets/nx_avatar.dart';

/// 1×1 PNG so the override can hand back a real image.
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01,
  0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0, 0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00,
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  late List<String> loaded;
  setUp(() {
    nxUserPhotos.clear();
    nxPhotoBase = (p) => 'https://api.test$p';
    loaded = [];
    nxAvatarImageOverride = (url) {
      loaded.add(url);
      return MemoryImage(_png);
    };
  });
  tearDown(() => nxAvatarImageOverride = null);

  test('stored photo paths become upload URLs like the web (buildUploadsFileUrl)', () {
    expect(nxPhotoUrl('avatars/avatar_2_1.png'), 'https://api.test/uploads/avatars/avatar_2_1.png');
    expect(nxPhotoUrl('/uploads/uploads/avatars/a b.png'), 'https://api.test/uploads/avatars/a%20b.png');
    expect(nxPhotoUrl('https://cdn.test/x.png'), 'https://cdn.test/x.png');
    for (final none in [null, '', ' ', 'null', 'undefined']) {
      expect(nxPhotoUrl(none), isNull, reason: '$none');
    }
  });

  test('nxPhotoOf reads every API shape and remembers the photo by user id', () {
    expect(nxPhotoOf({'id': 2, 'avatar': 'avatars/u2.png'}), 'https://api.test/uploads/avatars/u2.png');
    expect(nxPhotoOf({'id': 3, 'imagename': 'avatars/u3.png'}), 'https://api.test/uploads/avatars/u3.png');
    expect(nxPhotoOf({'user_id': 5, 'body': 'hi', 'sender': {'id': 5, 'avatar': 'avatars/u5.png'}}), 'https://api.test/uploads/avatars/u5.png');
    // a later row that only has the id (e.g. a forwarded card) gets the photo seen before
    expect(nxPhotoOf({'user_id': 2, 'user_name': 'สมชาย'}), 'https://api.test/uploads/avatars/u2.png');
    expect(nxPhotoOf(null, id: 3), 'https://api.test/uploads/avatars/u3.png');
    // nobody has a photo → null (initials)
    expect(nxPhotoOf({'id': 9, 'avatar': null, 'imagename': ''}), isNull);
  });

  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: child))));
    await tester.pump();
  }

  CircleAvatar circle(WidgetTester tester) => tester.widget<CircleAvatar>(find.byType(CircleAvatar).first);

  testWidgets('DM row avatar shows the peer\'s real photo', (tester) async {
    await pump(tester, const ChatRoomAvatar(room: {'id': 8, 'room_type': 'dm', 'name': 'สมชาย ใจดี', 'peer': {'id': 2, 'name': 'สมชาย ใจดี', 'avatar': 'avatars/avatar_2_1797255069528.png'}}));
    expect(circle(tester).foregroundImage, isNotNull);
    expect(loaded, ['https://api.test/uploads/avatars/avatar_2_1797255069528.png']);
  });

  testWidgets('no photo → the initials as before', (tester) async {
    await pump(tester, const ChatRoomAvatar(room: {'id': 9, 'room_type': 'dm', 'name': 'สมหญิง รักงาน', 'peer': {'id': 4, 'name': 'สมหญิง รักงาน', 'avatar': null}}));
    expect(circle(tester).foregroundImage, isNull);
    expect(loaded, isEmpty);
    expect(find.text('สร'), findsOneWidget);
  });

  testWidgets('message sender: imagename on the message, or a photo seen earlier via userId', (tester) async {
    await pump(tester, Column(children: [
      NxAvatar(label: 'วิชัย', imageUrl: nxPhotoOf({'id': 130, 'user_id': 3, 'imagename': 'avatars/u3.png'})),
      const NxAvatar(label: 'วิชัย', userId: 3),
      const NxAvatar(label: 'ไม่มีรูป', userId: 99),
    ]));
    final c = tester.widgetList<CircleAvatar>(find.byType(CircleAvatar)).toList();
    expect(c[0].foregroundImage, isNotNull);
    expect(c[1].foregroundImage, isNotNull);
    expect(c[2].foregroundImage, isNull);
    expect(loaded.toSet(), {'https://api.test/uploads/avatars/u3.png'});
  });
}
