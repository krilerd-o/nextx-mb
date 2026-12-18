import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/screens/mail/mail_case_create.dart';

void main() {
  test('sender email/name from Outlook-style display', () {
    final m = {'from_email': 'Somchai.J@Acme.co.th', 'from_display': '"Jaidee, Somchai (ACME)" <somchai.j@acme.co.th>'};
    expect(mailCaseSenderEmail(m), 'somchai.j@acme.co.th');
    expect(mailCaseSenderName(m), 'Jaidee, Somchai (ACME)');
    expect(mailCaseSenderName({'from': 'x@y.com'}), 'x@y.com');
  });

  test('prefill uses subject, body and existing crm links', () {
    final v = mailCaseInitialValues({
      'subject': 'Printer broken',
      'from_email': 'a@b.com',
      'body_text': 'line1\nline <2>',
      'crm_links': [
        {'module': 'account', 'entity_id': 7, 'name': 'ACME'},
      ],
    });
    expect(v['case_name'], 'Printer broken');
    expect(v['customer_email'], 'a@b.com');
    expect(v['case_received_on'], 'E-mail');
    expect(v['case_description_open'], contains('line1<br>line &lt;2&gt;'));
    expect(v['related_account_id'], {'id': '7', 'label': 'ACME'});
    expect(v['account_name'], 'ACME');
    expect(v.containsKey('related_contact_id'), isFalse);
  });

  test('picked contact is detected (id or {id,label})', () {
    expect(mailCaseHasContact({}), isFalse);
    expect(mailCaseHasContact({'related_contact_id': ''}), isFalse);
    expect(mailCaseHasContact({'related_contact_id': 5}), isTrue);
    expect(mailCaseHasContact({'related_contact_id': {'id': '9', 'label': 'X'}}), isTrue);
  });
}
