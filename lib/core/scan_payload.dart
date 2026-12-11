import 'invite_link.dart';
import 'qr_login.dart';
import 'server_profile.dart';

/// What a scanned QR holds, so every scan button can lead the user on
/// instead of only accepting one kind of code.
sealed class ScanPayload {
  const ScanPayload(this.raw);
  final String raw;
}

/// Web profile QR (`moainext://app/qr-login?s=&c=`): server + one-time sign-in.
class ScanQrLogin extends ScanPayload {
  const ScanQrLogin(super.raw, this.link);
  final QrLoginLink link;
}

/// `https://host/register?invite=…`: server + join a business.
class ScanInvite extends ScanPayload {
  const ScanInvite(super.raw, this.invite);
  final InviteLink invite;
  String get server => invite.server!;
}

/// Any web address (with or without `https://`): may be a MOAI NEXT server.
class ScanWebLink extends ScanPayload {
  const ScanWebLink(super.raw, this.uri);
  final Uri uri;

  /// `https://host[:port]`, the part a server check needs (paths dropped).
  String get origin => normalizeServerUrl('${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}');
}

/// Anything else (plain text, contact card, codes…).
class ScanText extends ScanPayload {
  const ScanText(super.raw);
}

final RegExp _hostLike = RegExp(r'^(localhost|[a-z0-9-]+(\.[a-z0-9-]+)+|\d{1,3}(\.\d{1,3}){3})(:\d+)?(/\S*)?$', caseSensitive: false);

ScanPayload classifyScan(String raw) {
  final text = raw.trim();
  final login = QrLoginLink.parse(text);
  if (login != null) return ScanQrLogin(text, login);
  var uri = Uri.tryParse(text);
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty) {
    final invite = parseInviteLink(uri);
    if (invite != null && invite.server != null) return ScanInvite(text, invite);
    return ScanWebLink(text, uri);
  }
  // "crm.company.com" / "crm.company.com/login" without a scheme.
  if (!text.contains(' ') && !text.contains('://') && _hostLike.hasMatch(text)) {
    uri = Uri.tryParse('https://$text');
    if (uri != null && uri.host.isNotEmpty) return ScanWebLink(text, uri);
  }
  return ScanText(text);
}
