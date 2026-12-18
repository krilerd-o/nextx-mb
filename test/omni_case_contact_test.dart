import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/omni/omni_case.dart';

void main() {
  test('picked contact is detected (id or {id,label})', () {
    expect(omniCaseHasContact({}), isFalse);
    expect(omniCaseHasContact({'related_contact_id': null}), isFalse);
    expect(omniCaseHasContact({'related_contact_id': '12'}), isTrue);
    expect(omniCaseHasContact({'related_contact_id': {'id': '7', 'label': 'X'}}), isTrue);
  });

  test('snackbar note for created / reused contact and account', () {
    expect(omniCaseContactNote({'skipped': 'group_no_sender'}), isNull);
    expect(
      omniCaseContactNote({'contact_name': 'สมชาย ใจดี', 'contact_created': true, 'account_name': 'สมชาย ใจดี', 'account_created': true}),
      'สร้างผู้ติดต่อ สมชาย ใจดี · สร้างบัญชี สมชาย ใจดี',
    );
    expect(omniCaseContactNote({'contact_name': 'Nida', 'contact_created': false, 'account_name': 'Shop'}), 'ผู้ติดต่อ Nida · บัญชี Shop');
    expect(omniCaseContactNote({'contact_name': 'Nida'}), 'ผู้ติดต่อ Nida');
  });
}
