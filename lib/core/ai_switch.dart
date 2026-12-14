import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'app_config.dart';

/// Business-wide AI switch (Settings → AI on the web, `/api/me` → `ai_enabled`).
/// Rebuilds the caller when it changes; outside an [AppConfig] provider (tests, previews) AI reads as on.
bool aiOnOf(BuildContext context) {
  try {
    return context.select<AppConfig, bool>((c) => c.session.aiEnabled);
  } on ProviderNotFoundException {
    return true;
  }
}

/// Same, without listening (for callbacks / initState).
bool aiOnNow(BuildContext context) {
  try {
    return context.read<AppConfig>().session.aiEnabled;
  } on ProviderNotFoundException {
    return true;
  }
}
