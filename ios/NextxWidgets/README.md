# NextxWidgets — วิดเจ็ตบนหน้าจอ iPhone

The **Widget Extension target is already in `ios/Runner.xcodeproj`**. It was added by `tool/add_ios_widget_target.rb`, which is safe to run again.

What the target has:
- Bundle id `com.moai.nextt.mobile.NextxWidgets` and iOS 17.0.
- Sources `NextxWidgets.swift`, `NextxCharts.swift`, `NextxCards.swift` and the `Fonts` folder.
- Entitlements `NextxWidgets.entitlements` with App Group `group.com.moai.nextt.mobile`.
- Runner embeds it in **Embed Foundation Extensions**.

Signing works like this:
- Release signing uses the `NX_WIDGET_PROFILE_SPECIFIER` provisioning profile, set by CI through `NextxWidgets-*.xcconfig`.
- For the one-off Apple Developer setup (App Group, widget App ID, two App Store profiles, GitHub secrets), see `docs/IOS_WIDGETS_SETUP.md`.
- For local builds in Xcode, pick your Team on both targets with Automatic signing.

Notes:
- The app itself stays on iOS 15.5. Phones on iOS 15–16 simply do not see the widgets.
- `Fonts/` is registered at runtime by `NxFonts`, so no `UIAppFonts` entry is needed.
- `NextxCards.swift` draws each widget like its Home card, from the server's `view`.

To try it: sign in to the app and open the Home screen once. Then long-press the home screen › **+** › search **MOAI NEXT**.

## How it works
- The app (`AppDelegate.swift › NxDeviceWidgetsChannel`) writes the widget token, server and data into App Group `group.com.moai.nextt.mobile`.
- The widget calls `GET /api/widgets/data?ids=<section>` with `Authorization: Widget <token>` about every 30 minutes. The token can only read widget data and clock in/out, and it is revoked at logout.
- **Lock screen:** วันนี้ and นัดหมายถัดไป can also be placed on the lock screen (rectangular, circular, inline). They use the system look and show the same facts. Tapping วันนี้ there opens quick punch.
- **Range chips:** the chips on งานของฉัน switch the range right on the widget (an iOS 17 interactive button).
- **The ลงเวลา button** opens `moainext://app/hr/punch?quick=1`. The app clocks in or out at once with no confirm tap, shows ✓, and closes the window by itself. iOS does not allow a widget to read the location, so the app must open for about 2 seconds.
- Tapping a row opens that record in the app (`moainext://app/calendar/<id>`, `/workspace/<board>/<id>`, …).
