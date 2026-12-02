import 'dart:async';

import 'package:nextx_mobile/core/ai_consent.dart';
import 'package:nextx_mobile/services/device_push_service.dart';

/// Runs before every test file. Tests of other features open AI screens with the AI consent already
/// given; test/r98_store_readiness_test.dart turns it off to test the consent itself.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  AiConsent.debugAssumeGranted = true;
  // Push registration with other signed-in accounts would hit their real servers.
  DevicePushService.debugSkipOtherAccounts = true;
  await testMain();
}
