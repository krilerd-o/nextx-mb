import Flutter
import UIKit
import UserNotifications
import GoogleMaps
import PushKit
import flutter_callkit_incoming
import WidgetKit

@main
@objc class AppDelegate: FlutterAppDelegate, PKPushRegistryDelegate {
  private var voipRegistry: PKPushRegistry?
  private var callMicTap: CallMicTap?
  /// Chat files going up when the app leaves the screen (ChatUploadManager → "nx/bg_task").
  private var uploadTask: UIBackgroundTaskIdentifier = .invalid

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Maps key from Info.plist `GMSApiKey` (set in Xcode / CI, never committed).
    if let key = Bundle.main.object(forInfoDictionaryKey: "GMSApiKey") as? String, !key.isEmpty {
      GMSServices.provideAPIKey(key)
    }
    // Local notifications (foreground chat banners, reminders): taps and
    // foreground display go through flutter_local_notifications.
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    }
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = self.registrar(forPlugin: "CallMicTap") {
      callMicTap = CallMicTap(messenger: registrar.messenger())
    }
    if let registrar = self.registrar(forPlugin: "NxBgTask") {
      let channel = FlutterMethodChannel(name: "nx/bg_task", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "begin":
          self?.beginUploadTask()
          result(nil)
        case "end":
          self?.endUploadTask()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    if let registrar = self.registrar(forPlugin: "NxDeviceWidgets") {
      NxDeviceWidgetsChannel.register(messenger: registrar.messenger())
    }

    // VoIP push (PushKit) → CallKit incoming-call screen, also when the app is closed / the phone is locked.
    let registry = PKPushRegistry(queue: DispatchQueue.main)
    registry.delegate = self
    registry.desiredPushTypes = [PKPushType.voIP]
    voipRegistry = registry

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// iOS gives the app extra time (about 30 seconds, sometimes a few minutes) to finish uploads after it
  /// leaves the screen; anything left carries on from the server's bytes the next time the app opens.
  private func beginUploadTask() {
    guard uploadTask == .invalid else { return }
    uploadTask = UIApplication.shared.beginBackgroundTask(withName: "nx-chat-upload") { [weak self] in
      self?.endUploadTask()
    }
  }

  private func endUploadTask() {
    guard uploadTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(uploadTask)
    uploadTask = .invalid
  }

  func pushRegistry(_ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType) {
    let token = credentials.token.map { String(format: "%02x", $0) }.joined()
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(token)
  }

  func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP("")
  }

  /// Payload from the NEXTX backend (services/callPush.js): type, call_id (UUID), from_name, room_name,
  /// chat_room_id, media ('audio' | 'video'), group ('1' | '0'). iOS requires every VoIP push to report a call.
  func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType, completion: @escaping () -> Void) {
    guard type == .voIP else {
      completion()
      return
    }
    let p = payload.dictionaryPayload
    let callId = (p["call_id"] as? String).flatMap { UUID(uuidString: $0) != nil ? $0 : nil } ?? UUID().uuidString
    let fromName = p["from_name"] as? String ?? "สายเรียกเข้า"
    let roomName = p["room_name"] as? String ?? ""
    let isVideo = (p["media"] as? String) == "video"
    let isGroup = (p["group"] as? String) == "1"
    let data = flutter_callkit_incoming.Data(
      id: callId,
      nameCaller: isGroup && !roomName.isEmpty ? roomName : fromName,
      handle: isGroup ? fromName : (isVideo ? "วิดีโอคอล" : "โทรด้วยเสียง"),
      type: isVideo ? 1 : 0
    )
    data.appName = "MOAI NEXT"
    data.supportsVideo = true
    data.duration = 45000
    data.extra = [
      "call_id": callId,
      "chat_room_id": p["chat_room_id"] as? String ?? "",
      "media": isVideo ? "video" : "audio",
      "from_name": fromName,
      "room_name": roomName,
      "group": isGroup ? "1" : "0",
    ]
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.showCallkitIncoming(data, fromPushKit: true) {
      completion()
    }
  }
}


/// Home-screen widgets ("nx/device_widgets", same calls as Android's NxWidgetChannel.kt):
/// the app writes the widget token, server and data into the App Group the NextxWidgets
/// extension reads, then asks WidgetKit to reload.
enum NxDeviceWidgetsChannel {
  static let group = "group.com.moai.nextt.mobile"
  static var channel: FlutterMethodChannel?

  static func register(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "nx/device_widgets", binaryMessenger: messenger)
    ch.setMethodCallHandler { call, result in
      guard let d = UserDefaults(suiteName: group) else { return result(false) }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "configure":
        guard let token = args["token"] as? String, let base = args["baseUrl"] as? String, !token.isEmpty, !base.isEmpty else {
          return result(FlutterError(code: "args", message: "token and baseUrl are required", details: nil))
        }
        if d.string(forKey: "token") != token { d.removeObject(forKey: "data") }
        d.set(token, forKey: "token")
        d.set(base, forKey: "base_url")
        d.set(args["lang"] as? String ?? "th", forKey: "lang")
        reload()
        result(true)
      case "clear":
        for k in ["token", "base_url", "data", "recent"] { d.removeObject(forKey: k) }
        reload()
        result(true)
      case "hasToken":
        result(d.string(forKey: "token") != nil)
      case "setLang":
        d.set(args["lang"] as? String ?? "th", forKey: "lang")
        result(true)
      case "placed":
        if #available(iOS 14.0, *) {
          WidgetCenter.shared.getCurrentConfigurations { r in
            let kinds = (try? r.get())?.map { $0.kind.replacingOccurrences(of: "nextx.", with: "") } ?? []
            DispatchQueue.main.async { result(Array(Set(kinds))) }
          }
        } else {
          result([String]())
        }
      case "saveData":
        // merge { id: payload } so a partial list keeps the other widgets
        if let s = args["list"] as? String, let list = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [[String: Any]] {
          var all = (d.data(forKey: "data")).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
          for w in list { if let id = w["id"] as? String { all[id] = w } }
          if let data = try? JSONSerialization.data(withJSONObject: all) { d.set(data, forKey: "data") }
          d.set(Date().timeIntervalSince1970, forKey: "fetched_at")
        }
        reload()
        result(true)
      case "saveRecent":
        d.set(args["rows"] as? String ?? "[]", forKey: "recent")
        reload()
        result(true)
      case "refresh":
        reload()
        result(true)
      case "canPin", "pin":
        result(false) // iOS: the user adds widgets from the home screen (steps in the app)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
  }

  static func reload() {
    if #available(iOS 14.0, *) { WidgetCenter.shared.reloadAllTimelines() }
  }
}
