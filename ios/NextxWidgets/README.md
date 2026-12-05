# NextxWidgets — วิดเจ็ตบนหน้าจอ iPhone

The Swift files are complete. The **Widget Extension target** must be added in Xcode on a Mac, because hand-editing `project.pbxproj` is easy to break. It takes about 10 minutes.

## Steps (Xcode 15+)
1. Open `ios/Runner.xcworkspace`.
2. **File › New › Target… › Widget Extension**
   - Product Name: `NextxWidgets`
   - Bundle Identifier: `com.moai.nextt.mobile.NextxWidgets`
   - Leave **Include Live Activity** and **Include Configuration App Intent** unticked.
   - When asked "Activate scheme?", choose **Cancel** (keep the Runner scheme).
3. Delete the files Xcode generated in the new `NextxWidgets` group (for example `NextxWidgets.swift`, `NextxWidgetsBundle.swift` and the asset catalog is fine to keep). Then **Add Files to "Runner"…**, pick `ios/NextxWidgets/NextxWidgets.swift`, `NextxCharts.swift`, `NextxCards.swift` and the `Fonts` folder (choose "Create folder references"), and select only the `NextxWidgets` target.
   - `NextxCards.swift` draws each widget exactly like its card on the app's Home screen, from the `view` the server sends with the widget data (the same one Android draws).
   - `Fonts/` holds the app's own fonts (Google Sans, IBM Plex Sans Thai, Lucide icons). They are registered at runtime by `NxFonts`, so no `UIAppFonts` entry is needed; check they are listed under the extension target's **Build Phases › Copy Bundle Resources**.
4. Target **NextxWidgets › Build Settings**:
   - iOS Deployment Target = **17.0**. The app itself stays on 15.5; phones on iOS 15–16 simply do not see the widgets.
   - Info.plist File = `NextxWidgets/Info.plist`
   - Code Signing Entitlements = `NextxWidgets/NextxWidgets.entitlements`
5. **Signing & Capabilities**
   - Target **Runner** and target **NextxWidgets**: choose the same Team, then **+ Capability › App Groups** › tick `group.com.moai.nextt.mobile`.
   - The Runner entitlements files already contain this group.
   - In the Apple Developer portal, add the App Group `group.com.moai.nextt.mobile` to both App IDs (`com.moai.nextt.mobile` and `com.moai.nextt.mobile.NextxWidgets`), then download new provisioning profiles. Xcode does this for you if Automatic signing is on.
6. Check that **Runner › Build Phases › Embed Foundation Extensions** contains `NextxWidgets.appex` (Xcode adds it in step 2).
7. Build and run on an iPhone, sign in to the app, and open the Home screen once. Then long-press the home screen › **+** › search **MOAI NEXT** › add a widget.

## How it works
- The app (`AppDelegate.swift › NxDeviceWidgetsChannel`) writes the widget token, server and data into App Group `group.com.moai.nextt.mobile`.
- The widget calls `GET /api/widgets/data?ids=<section>` with `Authorization: Widget <token>` about every 30 minutes. The token can only read widget data and clock in/out, and it is revoked at logout.
- **Lock screen:** วันนี้ and นัดหมายถัดไป can also be placed on the lock screen (rectangular, circular, inline). They use the system look and show the same facts. Tapping วันนี้ there opens quick punch.
- **Range chips:** the chips on งานของฉัน switch the range right on the widget (an iOS 17 interactive button).
- **The ลงเวลา button** opens `moainext://app/hr/punch?quick=1`. The app clocks in or out at once with no confirm tap, shows ✓, and closes the window by itself. iOS does not allow a widget to read the location, so the app must open for about 2 seconds.
- Tapping a row opens that record in the app (`moainext://app/calendar/<id>`, `/workspace/<board>/<id>`, …).
