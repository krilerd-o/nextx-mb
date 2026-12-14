import 'package:flutter_test/flutter_test.dart';
import 'package:nextx_mobile/core/camp_doc.dart';
import 'package:nextx_mobile/core/camp_mrkdwn.dart';

void main() {
  test('autolink on space: url, www host, e-mail', () {
    expect(campAutoLinkHref('https://a.io/x'), 'https://a.io/x');
    expect(campAutoLinkHref('www.moai-crm.com'), 'https://www.moai-crm.com');
    expect(campAutoLinkHref('sales@moai-crm.com'), 'mailto:sales@moai-crm.com');
    expect(campAutoLinkHref('@here'), isNull);
    expect(campAutoLinkHref('hello'), isNull);
    expect(campAutoLinkHref('a@b'), isNull);
  });

  test('typed e-mail link saves as bare address and renders as mailto link', () {
    final doc = {
      'type': 'doc',
      'content': [
        {
          'type': 'paragraph',
          'content': [
            {'type': 'text', 'text': 'mail '},
            {
              'type': 'text',
              'text': 'a@b.com',
              'marks': [
                {'type': 'link', 'attrs': {'href': 'mailto:a@b.com'}}
              ]
            },
          ]
        }
      ]
    };
    expect(campDocToMrkdwn(doc), 'mail a@b.com');
    final nodes = campInline('mail a@b.com');
    final link = nodes.whereType<CampLink>().single;
    expect(link.href, 'mailto:a@b.com');
  });
}
