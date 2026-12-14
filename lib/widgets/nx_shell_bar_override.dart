import 'package:flutter/widgets.dart';

/// Lets a shell tab show its own floating bar in place of the app's tab bar
/// (Camp: หน้าหลัก · ข้อความ · กิจกรรม · ค้นหา), Slack-style.
///
/// - The tab registers a builder while it is mounted ([register] / [unregister]).
/// - The shell asks [barFor] for the current tab on phones; null → the app bar.
/// - The tab's own "apps" button calls [showAppBar]; choosing a tab in the
///   app bar ([showTabBar]) brings the tab's bar back.
class NxShellBarOverride extends ChangeNotifier {
  NxShellBarOverride._();
  static final instance = NxShellBarOverride._();

  final Map<String, WidgetBuilder> _bars = {};
  final Set<String> _appShown = {};

  /// The tab's own bar, or null when the app's tab bar should show.
  WidgetBuilder? barFor(String tabId) => _appShown.contains(tabId) ? null : _bars[tabId];

  bool hasBar(String tabId) => _bars.containsKey(tabId);

  /// true while [tabId] has a bar but the user brought the app bar back.
  bool appBarShown(String tabId) => _bars.containsKey(tabId) && _appShown.contains(tabId);

  void register(String tabId, WidgetBuilder builder) {
    _bars[tabId] = builder;
    _later();
  }

  void unregister(String tabId, WidgetBuilder builder) {
    if (_bars[tabId] != builder) return;
    _bars.remove(tabId);
    _appShown.remove(tabId);
    _later();
  }

  void showAppBar(String tabId) {
    if (_appShown.add(tabId)) notifyListeners();
  }

  void showTabBar(String tabId) {
    if (_appShown.remove(tabId)) notifyListeners();
  }

  /// The tab's bar changed (selection, badges): rebuild it.
  void refresh() => notifyListeners();

  // Registering happens during build/initState: notify after the frame.
  bool _scheduled = false;
  void _later() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      notifyListeners();
    });
  }

  @visibleForTesting
  void resetForTest() {
    _bars.clear();
    _appShown.clear();
  }
}
