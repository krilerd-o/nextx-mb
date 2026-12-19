import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/app_config.dart';
import '../../core/i18n.dart';
import '../../core/menu_access.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/nx_page_route.dart';
import '../../services/api_client.dart';
import '../crm/entity_create_screen.dart';

String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// Sender e-mail only, lower-cased (`''` when unknown).
String mailCaseSenderEmail(Map<String, dynamic> m) {
  final raw = '${m['from_email'] ?? m['from'] ?? ''}';
  return (RegExp(r'[^\s<>"]+@[^\s<>"]+').firstMatch(raw)?.group(0) ?? '').toLowerCase();
}

/// Sender display name (the address itself when the mail has no name).
String mailCaseSenderName(Map<String, dynamic> m) {
  final display = '${m['from_display'] ?? m['from_name'] ?? ''}'.trim();
  if (display.isNotEmpty) return display.replaceAll(RegExp(r'\s*<[^>]*>\s*$'), '').replaceAll('"', '').trim();
  return mailCaseSenderEmail(m);
}

/// Case description: who sent it, when, then the mail body (same idea as the web's buildMailDescriptionHtml).
String mailCaseDescriptionHtml(Map<String, dynamic> m) {
  final from = [mailCaseSenderName(m), mailCaseSenderEmail(m)].where((e) => e.isNotEmpty).toSet().join(' · ');
  final date = '${m['date'] ?? m['received_at'] ?? m['created_at'] ?? ''}'.trim();
  final html = '${m['body_html'] ?? ''}'.trim();
  final text = '${m['body_text'] ?? m['snippet'] ?? ''}'.trim();
  final body = html.isNotEmpty ? html : '<p>${_esc(text).replaceAll('\n', '<br>')}</p>';
  final head = [
    if (from.isNotEmpty) '<strong>จาก:</strong> ${_esc(from)}',
    if (date.isNotEmpty) '<strong>วันที่:</strong> ${_esc(date)}',
  ].join('<br>');
  return head.isEmpty ? body : '<p>$head</p><hr>$body';
}

/// Prefill for the case form from a mail: subject, body, sender, and any CRM links already on the mail.
Map<String, dynamic> mailCaseInitialValues(Map<String, dynamic> m) {
  final subject = '${m['subject'] ?? ''}'.trim();
  final email = mailCaseSenderEmail(m);
  final v = <String, dynamic>{
    'case_name': subject.isEmpty ? 'เคสจากอีเมล' : (subject.length > 200 ? subject.substring(0, 200) : subject),
    'case_description_open': mailCaseDescriptionHtml(m),
    if (email.isNotEmpty) 'customer_email': email,
    'customer_name': mailCaseSenderName(m),
    'case_received_on': 'E-mail',
  };
  final links = m['crm_links'] is List ? m['crm_links'] as List : const [];
  for (final mod in const ['contact', 'account', 'lead']) {
    final l = links.whereType<Map>().where((l) => l['module'] == mod && l['entity_id'] != null).firstOrNull;
    if (l == null) continue;
    final id = '${l['entity_id']}';
    final label = '${l['name'] ?? l['label'] ?? '#$id'}';
    v['related_${mod}_id'] = {'id': id, 'label': label};
    if (mod == 'account') v['account_name'] = label;
  }
  return v;
}

/// True when the saved case form has a contact chosen (value may be an id or `{id, label}`).
bool mailCaseHasContact(Map<String, dynamic> values) {
  final c = values['related_contact_id'];
  final id = c is Map ? c['id'] : c;
  return (int.tryParse('${id ?? ''}') ?? 0) > 0;
}

/// Open the case form prefilled from a Gmail/Outlook mail, save it as a `mailbox` case, link the
/// mail to it, and — when no contact was picked — let the server create (or reuse) the sender's
/// Contact under its Account (Outlook name / company / signature are parsed server-side).
/// A contact picked in the form is never replaced.
Future<String?> openMailCaseCreate(
  BuildContext context, {
  required Map<String, dynamic> mail,
  required MailAccount account,
  required String messageId,
}) async {
  final config = context.read<AppConfig>();
  final messenger = ScaffoldMessenger.of(context);
  if (!MenuAccess.allow(config.session, MenuAccess.caseKey)) {
    messenger.showSnackBar(SnackBar(content: Text(tr('คุณไม่มีสิทธิ์เมนูเคส'))));
    return null;
  }
  final api = config.apiClient;
  final router = GoRouter.maybeOf(context);
  final email = mailCaseSenderEmail(mail);
  final threadId = '${mail['thread_id'] ?? mail['thread_external_id'] ?? ''}'.trim();
  String? newId;
  Map<String, dynamic> saved = const {};
  final ok = await nxPush<bool>(
    context,
    EntityCreateScreen(
      module: 'case',
      title: tr('สร้างเคสจากอีเมล'),
      initialValues: mailCaseInitialValues(mail),
      extraPayload: {
        'source_system': 'mailbox',
        'case_received_on': 'E-mail',
        'mail_connection_id': int.tryParse(account.id) ?? account.id,
        'mail_message_external_id': messageId,
        if (threadId.isNotEmpty) 'mail_thread_external_id': threadId,
        if (email.isNotEmpty) 'mail_from_email': email,
        if (email.isNotEmpty) 'customer_email': email,
      },
      onCreated: (id, values) {
        newId = id;
        saved = values;
      },
    ),
  );
  if (ok != true || newId == null) return null;
  final id = newId!;
  final caseName = '${saved['case_name'] ?? mail['subject'] ?? ''}'.trim();
  var linkFailed = false;
  try {
    await api.linkMailToEntity(
      connectionId: account.id,
      messageId: messageId,
      module: 'case',
      entityId: id,
      email: email.isEmpty ? null : email,
      name: caseName.isEmpty ? null : caseName,
    );
  } catch (_) {
    linkFailed = true;
  }
  String? contactNote;
  if (!mailCaseHasContact(saved) && email.isNotEmpty) {
    try {
      final r = await api.ensureMailCaseContact(
        caseId: id,
        email: email,
        name: mailCaseSenderName(mail),
        connectionId: account.id,
        messageId: messageId,
      );
      final cName = '${r['contact_name'] ?? ''}'.trim();
      final aName = '${r['account_name'] ?? ''}'.trim();
      if (cName.isNotEmpty) {
        final verb = r['contact_created'] == true ? 'สร้างผู้ติดต่อ' : 'ผูกผู้ติดต่อ';
        contactNote = aName.isEmpty ? '$verb $cName' : '$verb $cName · $aName';
      }
    } catch (_) {}
  }
  final parts = [
    tr('สร้างเคสแล้ว'),
    if (contactNote != null) tr(contactNote),
    if (linkFailed) tr('ผูกเมลกับเคสไม่สำเร็จ'),
  ];
  messenger.showSnackBar(SnackBar(
    content: Text(parts.join(' · ')),
    action: router == null ? null : SnackBarAction(label: tr('ดูเคส'), onPressed: () => router.push(AppRoutes.crmRecord('case', id))),
  ));
  HapticFeedback.mediumImpact();
  return id;
}
