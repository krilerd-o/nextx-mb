// NEXTX home-screen widgets (WidgetKit). One widget per Home section, all drawn from the payload
// GET /api/widgets/data sends: { id, template: list|stat|grid, title, updated_at, deeplink, rows?, stat?, shortcuts?, punch? }.
// The app (AppDelegate.swift › NxDeviceWidgetsChannel) writes the widget token, server and data into the
// App Group; the timeline refreshes about every 30 minutes and right away when the app writes new data.
import SwiftUI
import WidgetKit

private let appGroup = "group.com.moai.nextt.mobile"

// MARK: - Payload

struct NxRow: Hashable {
  var title: String
  var sub: String
  var time: String
  var overdue: Bool
  var deeplink: String
}

struct NxMini: Hashable {
  var label: String
  var value: String
  var bad: Bool
}

struct NxShortcut: Hashable {
  var icon: String
  var label: String
  var deeplink: String
}

struct NxPayload {
  var id: String
  var template: String
  var title: String
  var updatedAt: Date?
  var deeplink: String
  var emptyText: String
  var locked: Bool
  var rows: [NxRow] = []
  var statValue = ""
  var statLabel = ""
  var minis: [NxMini] = []
  var shortcuts: [NxShortcut] = []
  var punchState: String?
  var punchLabel: String?

  init(_ j: [String: Any]) {
    id = j["id"] as? String ?? ""
    template = j["template"] as? String ?? "list"
    title = j["title"] as? String ?? "NEXTX"
    deeplink = j["deeplink"] as? String ?? "/main"
    emptyText = j["empty_text"] as? String ?? ""
    locked = (j["locked"] as? Bool ?? false) || (j["error"] as? Bool ?? false)
    if let s = j["updated_at"] as? String { updatedAt = ISO8601DateFormatter.nx.date(from: s) ?? ISO8601DateFormatter().date(from: s) }
    rows = (j["rows"] as? [[String: Any]] ?? []).map {
      NxRow(
        title: $0["title"] as? String ?? "",
        sub: [$0["sub"] as? String ?? "", $0["badge"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
        time: $0["time"] as? String ?? "",
        overdue: $0["overdue"] as? Bool ?? false,
        deeplink: $0["deeplink"] as? String ?? ""
      )
    }
    if let s = j["stat"] as? [String: Any] {
      statValue = s["value"] as? String ?? ""
      statLabel = s["label"] as? String ?? ""
      minis = (s["minis"] as? [[String: Any]] ?? []).map {
        NxMini(label: $0["label"] as? String ?? "", value: $0["value"] as? String ?? "", bad: ($0["tone"] as? String) == "bad")
      }
    }
    shortcuts = (j["shortcuts"] as? [[String: Any]] ?? []).map {
      NxShortcut(icon: $0["icon"] as? String ?? "", label: $0["label"] as? String ?? "", deeplink: $0["deeplink"] as? String ?? "/main")
    }
    if let p = j["punch"] as? [String: Any] {
      punchState = p["state"] as? String
      punchLabel = p["label"] as? String
    }
  }
}

extension ISO8601DateFormatter {
  static let nx: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
  }()
}

// MARK: - Store (App Group) + network

enum NxStore {
  static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }
  static var token: String? { defaults?.string(forKey: "token") }
  static var baseUrl: String? { defaults?.string(forKey: "base_url") }
  static var lang: String { defaults?.string(forKey: "lang") ?? "th" }

  static func payload(_ id: String) -> NxPayload? {
    if id == "recent" { return recent() }
    guard let data = defaults?.data(forKey: "data"),
          let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let w = all[id] as? [String: Any] else { return nil }
    return NxPayload(w)
  }

  static func save(_ list: [[String: Any]]) {
    guard let d = defaults else { return }
    var all = d.data(forKey: "data").flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    for w in list { if let id = w["id"] as? String { all[id] = w } }
    if let data = try? JSONSerialization.data(withJSONObject: all) { d.set(data, forKey: "data") }
  }

  /// "ล่าสุด" rows come from the app (records opened on this phone).
  static func recent() -> NxPayload {
    let rows = (defaults?.string(forKey: "recent")).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [[String: Any]] } ?? []
    let th = lang != "en"
    return NxPayload([
      "id": "recent", "template": "list", "title": th ? "ล่าสุด" : "Recent", "deeplink": "/main", "rows": rows,
      "empty_text": th ? "รายการที่เปิดล่าสุดในแอปจะแสดงที่นี่" : "Records you open in the app show here",
    ])
  }

  /// One request for this widget (WidgetKit asks per widget kind). 304/failure → keep the stored payload.
  static func fetch(_ id: String) async {
    guard id != "recent", let token, let base = baseUrl,
          var c = URLComponents(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/widgets/data") else { return }
    c.queryItems = [URLQueryItem(name: "ids", value: id), URLQueryItem(name: "lang", value: lang)]
    guard let url = c.url else { return }
    var req = URLRequest(url: url, timeoutInterval: 12)
    req.setValue("Widget \(token)", forHTTPHeaderField: "Authorization")
    req.setValue("mobile", forHTTPHeaderField: "X-Nextx-Client")
    guard let (data, resp) = try? await URLSession.shared.data(for: req), let http = resp as? HTTPURLResponse else { return }
    if http.statusCode == 401 {
      for k in ["token", "data"] { defaults?.removeObject(forKey: k) }
      return
    }
    guard http.statusCode == 200,
          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let list = (j["data"] as? [String: Any])?["list"] as? [[String: Any]] else { return }
    save(list)
  }
}

// MARK: - Timeline

struct NxEntry: TimelineEntry {
  let date: Date
  let section: String
  let payload: NxPayload?
  let signedIn: Bool
}

struct NxProvider: TimelineProvider {
  let section: String

  func placeholder(in context: Context) -> NxEntry { NxEntry(date: .now, section: section, payload: nil, signedIn: true) }

  func getSnapshot(in context: Context, completion: @escaping (NxEntry) -> Void) {
    completion(NxEntry(date: .now, section: section, payload: NxStore.payload(section), signedIn: NxStore.token != nil))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<NxEntry>) -> Void) {
    Task {
      await NxStore.fetch(section)
      let entry = NxEntry(date: .now, section: section, payload: NxStore.payload(section), signedIn: NxStore.token != nil)
      completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
    }
  }
}

// MARK: - Views

private func appURL(_ path: String) -> URL {
  URL(string: "moainext://app" + (path.hasPrefix("/") ? path : "/" + path)) ?? URL(string: "moainext://app/main")!
}

private let iconFor: [String: String] = [
  "clock": "clock.fill", "calendar_check": "calendar.badge.plus", "check_circle": "checkmark.circle.fill", "chat": "bubble.left.and.bubble.right.fill",
  "calendar": "calendar", "wrench": "wrench.and.screwdriver.fill", "mail": "envelope.fill", "robot": "sparkles",
]

struct NxWidgetView: View {
  let entry: NxEntry
  @Environment(\.widgetFamily) var family

  var body: some View {
    if [.accessoryCircular, .accessoryRectangular, .accessoryInline].contains(family) {
      NxLockView(section: entry.section, payload: entry.payload, signedIn: entry.signedIn)
    } else if entry.signedIn, entry.payload?.locked != true, let v = NxStore.sectionView(entry.section) {
      NxViewWidget(view: v, chart: false)
    } else {
      content
        .widgetURL(appURL(entry.payload?.deeplink ?? "/main"))
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }
  }

  @ViewBuilder var content: some View {
    if !entry.signedIn {
      message(NxStore.lang == "en" ? "Open NEXTX to sign in" : "เปิดแอป NEXTX เพื่อเข้าสู่ระบบ")
    } else if let p = entry.payload {
      VStack(alignment: .leading, spacing: 6) {
        header(p)
        if p.locked {
          message(p.emptyText)
        } else {
          switch p.template {
          case "stat": stat(p)
          case "grid": grid(p)
          default: list(p)
          }
        }
        Spacer(minLength: 0)
      }
    } else {
      message(NxStore.lang == "en" ? "Loading…" : "กำลังโหลด…")
    }
  }

  func header(_ p: NxPayload) -> some View {
    HStack {
      Text(p.title).font(.caption.weight(.bold)).foregroundStyle(.indigo).lineLimit(1)
      Spacer()
      if let d = p.updatedAt { Text(d, style: .time).font(.caption2).foregroundStyle(.secondary) }
    }
  }

  func message(_ s: String) -> some View {
    Text(s).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).multilineTextAlignment(.center)
  }

  var maxRows: Int {
    switch family {
    case .systemLarge: return 6
    case .systemMedium, .systemSmall: return 3
    default: return 2
    }
  }

  @ViewBuilder func list(_ p: NxPayload) -> some View {
    if p.rows.isEmpty {
      message(p.emptyText)
    } else {
      ForEach(Array(p.rows.prefix(maxRows).enumerated()), id: \.offset) { _, r in
        Link(destination: appURL(r.deeplink.isEmpty ? p.deeplink : r.deeplink)) {
          HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(.indigo).frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 1) {
              Text(r.title).font(.footnote).lineLimit(1)
              if !r.sub.isEmpty { Text(r.sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            Text(r.time).font(.caption2).foregroundStyle(r.overdue ? .red : .secondary)
          }
        }
      }
    }
  }

  @ViewBuilder func stat(_ p: NxPayload) -> some View {
    Text(p.statValue).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
    if !p.statLabel.isEmpty { Text(p.statLabel).font(.caption2).foregroundStyle(.secondary) }
    if !p.minis.isEmpty && !(family == .systemSmall && p.punchState != nil) {
      HStack(alignment: .top) {
        ForEach(Array(p.minis.prefix(family == .systemSmall ? 2 : 3).enumerated()), id: \.offset) { _, m in
          VStack(alignment: .leading, spacing: 0) {
            Text(m.value).font(.subheadline.weight(.bold)).foregroundStyle(m.bad ? .red : .primary).lineLimit(1)
            Text(m.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    // ลงเวลา: one tap opens the app in quick-punch mode (iOS does not let a widget read the location)
    if let state = p.punchState, state == "in" || state == "out", let label = p.punchLabel {
      Link(destination: appURL("/hr/punch?quick=1")) {
        Text(label)
          .font(.subheadline.weight(.bold))
          .foregroundStyle(.white)
          .frame(maxWidth: .infinity, minHeight: 34)
          .background(state == "in" ? Color.indigo : Color.teal, in: RoundedRectangle(cornerRadius: 10))
      }
    }
  }

  func grid(_ p: NxPayload) -> some View {
    let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
    return LazyVGrid(columns: cols, spacing: 8) {
      ForEach(Array(p.shortcuts.prefix(family == .systemLarge ? 8 : (family == .systemSmall ? 4 : 8)).enumerated()), id: \.offset) { _, s in
        Link(destination: appURL(s.deeplink)) {
          VStack(spacing: 3) {
            Image(systemName: iconFor[s.icon] ?? "circle.grid.2x2")
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(.indigo)
              .frame(width: 34, height: 34)
              .background(Color.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            Text(s.label).font(.system(size: 10)).lineLimit(1)
          }
        }
      }
    }
  }
}

// MARK: - Widgets (one per Home section; kind = "nextx.<section>")

private func nxConfig(_ section: String, _ th: String, _ en: String, _ desc: String, _ families: [WidgetFamily]) -> some WidgetConfiguration {
  StaticConfiguration(kind: "nextx.\(section)", provider: NxProvider(section: section)) { NxWidgetView(entry: $0) }
    .configurationDisplayName(Locale.current.language.languageCode?.identifier == "th" ? th : en)
    .description(desc)
    .supportedFamilies(families)
    .contentMarginsDisabled()
}

struct NxTodayWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("today", "ลงเวลา · วันนี้", "Clock in · Today", "ลงเวลาเข้า-ออกแตะเดียว นัดถัดไป งานวันนี้", [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline]) }
}
struct NxAiWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("ai", "ไอแซคแนะนำ", "Isaac suggests", "สิ่งที่ควรทำวันนี้จากไอแซค", [.systemMedium, .systemLarge]) }
}
struct NxWorkWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("work", "งานของฉัน", "My work", "งาน Workspace และกิจกรรมที่ต้องทำ", [.systemMedium, .systemLarge]) }
}
struct NxPendingWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("pending", "งานค้าง", "Overdue", "งานที่เลยกำหนด", [.systemMedium, .systemLarge]) }
}
struct NxQuickWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("quick", "ทางลัด", "Shortcuts", "ลงเวลา ขอลา ปฏิทิน แชท ในแตะเดียว", [.systemSmall, .systemMedium]) }
}
struct NxRecentWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("recent", "ล่าสุด", "Recent", "รายการที่เปิดล่าสุดในแอป", [.systemMedium, .systemLarge]) }
}
struct NxSalesWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("sales", "ยอดขาย", "Sales", "ปิดการขายเดือนนี้ ดีลเปิด อัตราปิด", [.systemSmall, .systemMedium]) }
}
struct NxCasesWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("cases", "เคส", "Cases", "เคสเปิดอยู่และ SLA", [.systemSmall, .systemMedium]) }
}
struct NxStatsWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("stats", "ภาพรวม", "Overview", "ข้อมูลของฉันในแต่ละโมดูล", [.systemSmall, .systemMedium]) }
}
struct NxBirthdaysWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("birthdays", "วันเกิดลูกค้า", "Customer birthdays", "วันเกิดลูกค้าใน 30 วัน", [.systemMedium, .systemLarge]) }
}
struct NxUpcomingWidget: Widget {
  var body: some WidgetConfiguration { nxConfig("upcoming", "นัดหมายถัดไป", "Upcoming", "นัดหมายที่กำลังจะถึง", [.systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline]) }
}

@main
struct NextxWidgetBundle: WidgetBundle {
  var body: some Widget {
    NxTodayWidget()
    NxAiWidget()
    NxWorkWidget()
    NxPendingWidget()
    NxQuickWidget()
    NxRecentWidget()
    NxSalesWidget()
    NxCasesWidget()
    NxStatsWidget()
    NxBirthdaysWidget()
    NxUpcomingWidget()
    NxChartWidget()
  }
}
