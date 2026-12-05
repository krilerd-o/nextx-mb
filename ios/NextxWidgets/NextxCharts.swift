// "กราฟ NEXTX": the 13 Home charts as one configurable widget (iOS 17 AppIntent configuration:
// long-press › Edit Widget › Chart + Period). Data = GET /api/widgets/data?ids=chart_x:period:
//   chart: { kind: hbar|vbar|gauge, labels, series:[{name,color,colors?,values}], displays?, stacked?, ratio? }
import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Configuration

enum NxChartKind: String, AppEnum {
  case won = "chart_won", winrate = "chart_winrate", salesTrend = "chart_sales_trend", pipeline = "chart_pipeline"
  case closing = "chart_closing", quote = "chart_quote", leadSource = "chart_lead_source", leadConv = "chart_lead_conv"
  case caseStatus = "chart_case_status", caseSla = "chart_case_sla", activity = "chart_activity", work = "chart_work", leave = "chart_leave"

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "กราฟ"
  static var caseDisplayRepresentations: [NxChartKind: DisplayRepresentation] = [
    .won: "ยอดปิดการขาย", .winrate: "Win rate", .salesTrend: "ยอดขายรายเดือน", .pipeline: "Pipeline ตามขั้น",
    .closing: "ดีลใกล้ปิด", .quote: "ใบเสนอราคาตามสถานะ", .leadSource: "Lead ตามแหล่งที่มา", .leadConv: "Conversion rate",
    .caseStatus: "เคสตามสถานะ", .caseSla: "SLA เคส", .activity: "กิจกรรม / เข้าพบลูกค้า", .work: "งาน: สร้าง vs เคลียร์", .leave: "วันลาคงเหลือ",
  ]

  /// Periods offered by the app for this chart (empty = fixed) and its default.
  var periods: [String] {
    switch self {
    case .salesTrend: return ["m6", "m12", "year"]
    case .closing, .leave: return []
    case .caseSla: return ["d7", "d30", "d90"]
    case .activity: return ["week", "month"]
    case .work: return ["d30", "d90"]
    default: return ["week", "month", "quarter", "year"]
    }
  }

  var defaultPeriod: String {
    switch self {
    case .salesTrend: return "m6"
    case .pipeline, .closing, .leave: return "year"
    case .caseSla, .work: return "d30"
    case .activity: return "week"
    default: return "month"
    }
  }
}

enum NxChartPeriod: String, AppEnum {
  case auto, week, month, quarter, year, m6, m12, d7, d30, d90

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "ช่วงเวลา"
  static var caseDisplayRepresentations: [NxChartPeriod: DisplayRepresentation] = [
    .auto: "ค่าเริ่มต้นของกราฟ", .week: "สัปดาห์นี้", .month: "เดือนนี้", .quarter: "ไตรมาสนี้", .year: "ปีนี้",
    .m6: "6 เดือน", .m12: "12 เดือน", .d7: "7 วัน", .d30: "30 วัน", .d90: "90 วัน",
  ]
}

struct NxChartIntent: WidgetConfigurationIntent {
  static var title: LocalizedStringResource = "กราฟ NEXTX"
  static var description = IntentDescription("เลือกกราฟจากหน้า Home และช่วงเวลา")

  @Parameter(title: "กราฟ", default: .won) var chart: NxChartKind
  @Parameter(title: "ช่วงเวลา", default: .auto) var period: NxChartPeriod

  /// "chart_won:month" (a period the chart does not offer → its default, like the server).
  var key: String {
    let p = chart.periods.contains(period.rawValue) ? period.rawValue : chart.defaultPeriod
    return "\(chart.rawValue):\(p)"
  }
}

// MARK: - Payload

struct NxSeries {
  var name: String
  var color: Color
  var colors: [Color]?
  var values: [Double]
}

struct NxChartData {
  var kind: String
  var labels: [String]
  var series: [NxSeries]
  var displays: [String]
  var stacked: Bool
  var ratio: Double?

  init?(_ j: [String: Any]?) {
    guard let j else { return nil }
    kind = j["kind"] as? String ?? "hbar"
    labels = j["labels"] as? [String] ?? []
    displays = j["displays"] as? [String] ?? []
    stacked = j["stacked"] as? Bool ?? false
    ratio = (j["ratio"] as? NSNumber)?.doubleValue
    series = (j["series"] as? [[String: Any]] ?? []).map { s in
      NxSeries(
        name: s["name"] as? String ?? "",
        color: Color(nxHex: s["color"] as? String),
        colors: (s["colors"] as? [String])?.map { Color(nxHex: $0) },
        values: (s["values"] as? [Any] ?? []).map { ($0 as? NSNumber)?.doubleValue ?? 0 }
      )
    }
  }
}

extension Color {
  init(nxHex s: String?) {
    var h = (s ?? "").trimmingCharacters(in: .whitespaces)
    if h.hasPrefix("#") { h.removeFirst() }
    guard h.count == 6, let v = UInt32(h, radix: 16) else { self = .indigo; return }
    self = Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
  }
}

// MARK: - Timeline

struct NxChartEntry: TimelineEntry {
  let date: Date
  let key: String
  let payload: [String: Any]?
  let signedIn: Bool
}

struct NxChartProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> NxChartEntry { NxChartEntry(date: .now, key: "chart_won:month", payload: nil, signedIn: true) }

  func snapshot(for configuration: NxChartIntent, in context: Context) async -> NxChartEntry {
    NxChartEntry(date: .now, key: configuration.key, payload: NxChartStore.raw(configuration.key), signedIn: NxStore.token != nil)
  }

  func timeline(for configuration: NxChartIntent, in context: Context) async -> Timeline<NxChartEntry> {
    await NxStore.fetch(configuration.key)
    let e = NxChartEntry(date: .now, key: configuration.key, payload: NxChartStore.raw(configuration.key), signedIn: NxStore.token != nil)
    return Timeline(entries: [e], policy: .after(.now.addingTimeInterval(30 * 60)))
  }
}

enum NxChartStore {
  static func raw(_ key: String) -> [String: Any]? {
    guard let data = NxStore.defaults?.data(forKey: "data"),
          let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return all[key] as? [String: Any]
  }
}

// MARK: - Views

private func chartURL(_ path: String) -> URL {
  URL(string: "moainext://app" + (path.hasPrefix("/") ? path : "/" + path)) ?? URL(string: "moainext://app/main")!
}

struct NxChartView: View {
  let entry: NxChartEntry
  @Environment(\.widgetFamily) var family

  private var th: Bool { NxStore.lang != "en" }
  private var p: [String: Any] { entry.payload ?? [:] }

  var body: some View {
    if entry.signedIn, let v = p["view"] as? [String: Any] {
      NxViewWidget(view: v, chart: true)
    } else {
      content
        .widgetURL(chartURL(p["deeplink"] as? String ?? "/main"))
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }
  }

  @ViewBuilder var content: some View {
    if !entry.signedIn {
      note(th ? "เปิดแอป NEXTX เพื่อเข้าสู่ระบบ" : "Open NEXTX to sign in")
    } else if entry.payload == nil {
      note(th ? "กำลังโหลด…" : "Loading…")
    } else {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 6) {
          Text(p["title"] as? String ?? "NEXTX").font(.caption.weight(.bold)).foregroundStyle(.indigo).lineLimit(1)
          Spacer(minLength: 2)
          if let pl = p["period_label"] as? String, !pl.isEmpty {
            Text(pl).font(.system(size: 10)).foregroundStyle(.indigo)
              .padding(.horizontal, 6).padding(.vertical, 1)
              .background(Color.indigo.opacity(0.12), in: Capsule())
          }
        }
        if (p["locked"] as? Bool ?? false) || (p["error"] as? Bool ?? false) {
          note(p["empty_text"] as? String ?? "")
        } else {
          if let s = p["stat"] as? [String: Any] { stat(s) }
          if let e = p["empty_text"] as? String, !e.isEmpty {
            note(e)
          } else if let c = NxChartData(p["chart"] as? [String: Any]) {
            chart(c).frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
      }
    }
  }

  func note(_ s: String) -> some View {
    Text(s).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).multilineTextAlignment(.center)
  }

  @ViewBuilder func stat(_ s: [String: Any]) -> some View {
    Text(s["value"] as? String ?? "").font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
    let label = [s["label"] as? String ?? "", s["delta"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    if !label.isEmpty {
      let tone = s["tone"] as? String
      Text(label).font(.caption2).foregroundStyle(tone == "good" ? Color.green : tone == "bad" ? Color.red : Color.secondary).lineLimit(1)
    }
    let minis = s["minis"] as? [[String: Any]] ?? []
    if !minis.isEmpty && family != .systemSmall {
      HStack {
        ForEach(Array(minis.prefix(3).enumerated()), id: \.offset) { _, m in
          VStack(alignment: .leading, spacing: 0) {
            Text(m["value"] as? String ?? "").font(.subheadline.weight(.bold)).foregroundStyle((m["tone"] as? String) == "bad" ? .red : .primary)
            Text(m["label"] as? String ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
  }

  @ViewBuilder func chart(_ c: NxChartData) -> some View {
    switch c.kind {
    case "gauge": gauge(c)
    case "vbar": vbar(c)
    default: hbar(c)
    }
  }

  func gauge(_ c: NxChartData) -> some View {
    let color = c.series.first?.color ?? .indigo
    return ZStack {
      Circle().trim(from: 0, to: 0.5).stroke(Color.secondary.opacity(0.15), style: StrokeStyle(lineWidth: 10, lineCap: .round))
      Circle().trim(from: 0, to: 0.5 * min(1, max(0, c.ratio ?? 0))).stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
    }
    .rotationEffect(.degrees(180))
    .aspectRatio(2, contentMode: .fit)
    .offset(y: 12)
    .padding(.horizontal, 8)
  }

  private var maxRows: Int { family == .systemLarge ? 8 : family == .systemSmall ? 3 : 4 }

  func hbar(_ c: NxChartData) -> some View {
    let n = min(c.labels.count, maxRows)
    let totals = (0..<n).map { i in c.stacked ? c.series.reduce(0) { $0 + ($1.values[safe: i] ?? 0) } : (c.series.first?.values[safe: i] ?? 0) }
    let top = max(totals.max() ?? 0, 1e-9)
    return VStack(alignment: .leading, spacing: 4) {
      ForEach(0..<n, id: \.self) { i in
        HStack(spacing: 6) {
          Text(c.labels[i]).font(.caption2).lineLimit(1).frame(width: family == .systemSmall ? 46 : 84, alignment: .leading)
          GeometryReader { g in
            ZStack(alignment: .leading) {
              Capsule().fill(Color.secondary.opacity(0.12))
              HStack(spacing: 0) {
                ForEach(Array((c.stacked ? c.series : Array(c.series.prefix(1))).enumerated()), id: \.offset) { _, s in
                  let v = s.values[safe: i] ?? 0
                  Rectangle().fill(c.stacked ? s.color : (s.colors?[safe: i] ?? s.color))
                    .frame(width: max(0, g.size.width * v / top))
                }
              }
              .clipShape(Capsule())
            }
          }
          .frame(height: 8)
          if family != .systemSmall, let d = c.displays[safe: i] {
            Text(d).font(.caption2).foregroundStyle(.secondary).lineLimit(1).fixedSize()
          }
        }
      }
    }
  }

  func vbar(_ c: NxChartData) -> some View {
    let n = c.labels.count
    let top = max((0..<n).map { i in c.stacked ? c.series.reduce(0) { $0 + ($1.values[safe: i] ?? 0) } : (c.series.map { $0.values[safe: i] ?? 0 }.max() ?? 0) }.max() ?? 0, 1e-9)
    let every = max(1, Int((Double(n) / (family == .systemSmall ? 4 : 8)).rounded(.up)))
    return VStack(spacing: 3) {
      if c.series.filter({ !$0.name.isEmpty }).count > 1 {
        HStack(spacing: 8) {
          ForEach(Array(c.series.enumerated()), id: \.offset) { _, s in
            HStack(spacing: 3) { Circle().fill(s.color).frame(width: 6, height: 6); Text(s.name).font(.system(size: 9)).foregroundStyle(.secondary) }
          }
          Spacer()
        }
      }
      GeometryReader { g in
        HStack(alignment: .bottom, spacing: 2) {
          ForEach(0..<n, id: \.self) { i in
            if c.stacked {
              VStack(spacing: 0) {
                ForEach(Array(c.series.reversed().enumerated()), id: \.offset) { _, s in
                  Rectangle().fill(s.color).frame(height: g.size.height * (s.values[safe: i] ?? 0) / top)
                }
              }
              .clipShape(RoundedRectangle(cornerRadius: 2))
              .frame(maxWidth: .infinity, alignment: .bottom)
            } else {
              HStack(alignment: .bottom, spacing: 1) {
                ForEach(Array(c.series.enumerated()), id: \.offset) { _, s in
                  RoundedRectangle(cornerRadius: 2).fill(s.color).frame(height: max(1, g.size.height * (s.values[safe: i] ?? 0) / top))
                }
              }
              .frame(maxWidth: .infinity)
            }
          }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
      }
      HStack(spacing: 2) {
        ForEach(0..<n, id: \.self) { i in
          Text(i % every == 0 ? c.labels[i] : "").font(.system(size: 8)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity)
        }
      }
    }
  }
}

extension Array {
  subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

struct NxChartWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "nextx.chart", intent: NxChartIntent.self, provider: NxChartProvider()) { NxChartView(entry: $0) }
      .configurationDisplayName("กราฟ NEXTX")
      .description("กราฟจากหน้า Home: ยอดขาย Win rate Pipeline Lead เคส SLA กิจกรรม งาน วันลา — กดค้าง › แก้ไขวิดเจ็ต เพื่อเลือกกราฟ")
      .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}
