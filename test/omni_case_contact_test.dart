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

  test('customer bound to the chat fills the form without replacing a pick', () {
    final v = <String, dynamic>{};
    omniCaseApplyCustomer(v, {'account': {'id': 7, 'label': 'บริษัท สมชาย จำกัด'}, 'contact': null});
    expect(v['related_account_id'], {'id': '7', 'label': 'บริษัท สมชาย จำกัด'});
    expect(v['account_name'], 'บริษัท สมชาย จำกัด');
    expect(v.containsKey('related_contact_id'), isFalse);

    final picked = <String, dynamic>{'related_account_id': {'id': '3', 'label': 'A'}};
    omniCaseApplyCustomer(picked, {'account': {'id': 7, 'label': 'B'}, 'contact': {'id': 4, 'label': 'Somchai'}});
    expect(picked['related_account_id'], {'id': '3', 'label': 'A'});
    expect(picked['related_contact_id'], {'id': '4', 'label': 'Somchai'});

    final none = <String, dynamic>{};
    omniCaseApplyCustomer(none, null);
    omniCaseApplyCustomer(none, {'account': null, 'contact': null});
    expect(none, isEmpty);
  });
}
