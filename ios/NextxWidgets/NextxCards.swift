// NEXTX widgets drawn exactly like their cards on the app's Home screen.
// The server sends a `view` with every widget (the same one the Android painter draws):
//   section: { frame: 'card'|'page', pad: [l,t,r,b], link, blocks: [{ t: 'header'|'chips'|'attend'|… }] }
//   chart:   { chart: 'won'|'ring'|'semi'|'columns'|'line'|'stack'|'bars'|'donut'|'leave'|'empty', icon, color, title, pill, caret, link, data }
// Fonts (GoogleSans + IBM Plex Sans Thai, Lucide icons) are the app's own, bundled in NextxWidgets/Fonts.
import AppIntents
import CoreText
import SwiftUI
import UIKit
import WidgetKit

typealias NxJSON = [String: Any]

// MARK: - Fonts

enum NxFonts {
  /// file name (no extension) → PostScript name, filled once when the fonts are registered.
  private static var names: [String: String] = [:]
  private static let registered: Bool = {
    let urls = (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? [])
      + (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [])
    for url in urls {
      CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
      if let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider), let ps = font.postScriptName {
        names[url.deletingPathExtension().lastPathComponent] = ps as String
      }
    }
    return true
  }()

  private static func ps(_ file: String) -> String {
    _ = registered
    return names[file] ?? file
  }

  /// The app's weights: 400 Regular, 500 Medium, 600 SemiBold, 700+ Bold (Flutter picks the nearest one we ship).
  private static func weightName(_ w: Int) -> String {
    switch w {
    case ..<450: return "Regular"
    case ..<550: return "Medium"
    case ..<650: return "SemiBold"
    default: return "Bold"
    }
  }

  /// GoogleSans with IBM Plex Sans Thai for Thai (the app's font fallback).
  static func text(_ size: CGFloat, _ weight: Int) -> Font {
    let n = weightName(weight)
    let thai = UIFontDescriptor(name: ps("IBMPlexSansThai-\(n)"), size: size)
    let desc = UIFontDescriptor(name: ps("GoogleSans-\(n)"), size: size).addingAttributes([.cascadeList: [thai]])
    return Font(UIFont(descriptor: desc, size: size))
  }

  static func icon(_ size: CGFloat, bold: Bool) -> Font {
    Font.custom(ps(bold ? "LucideVariable-w500" : "LucideVariable-w300"), fixedSize: size)
  }
}

/// Lucide code points (the same icons the app's Home cards use) — mirror of NxIcons in NxKit.kt.
enum NxIcons {
  private static let map: [String: (Int, Bool)] = [
    "sun": (57720, false), "check_square": (58713, false), "warning_circle": (57463, false), "lightning": (57780, false),
    "history": (57845, false), "handshake": (58816, false), "headset": (58813, false), "chart_bar": (58019, false),
    "cake": (58180, false), "party": (58179, false), "calendar_blank": (57443, false), "sparkle": (58386, true),
    "clock": (57479, false), "check_circle": (57894, false), "caret_right": (57455, false), "caret_down": (57453, false),
    "caret_up": (57456, false), "trend_up": (57745, false), "users": (57764, false), "receipt": (58796, false),
    "buildings": (58000, false), "address_book": (57500, false), "note": (58115, false), "wrench": (57777, false),
    "cake_fill": (58180, true), "bug": (57868, false), "bookmark": (57440, false), "subtask": (58376, false),
    "list_checks": (57808, false), "refresh": (57669, false),
    "q_clock": (57479, true), "q_calendar_check": (58039, true), "q_circle_check": (57894, true), "q_chat": (57622, true),
    "q_calendar": (57443, true), "q_wrench": (57777, true), "q_mail": (57615, true), "q_bot": (57787, true),
    "q_chart": (58019, true), "q_mic": (57624, false),
    "trophy": (58227, false), "target": (57728, false), "chart_line": (58021, false), "funnel": (58464, false),
    "timer": (58116, false), "megaphone": (57451, false), "gauge": (57791, false), "shield_check": (57855, false),
    "calendar_check": (58039, false), "kanban": (57712, false), "calendar_clock": (58116, false), "chart_pie": (57451, false),
  ]

  static func view(_ name: String?, _ size: CGFloat, _ color: Color) -> some View {
    let e = map[name ?? ""] ?? (58019, false)
    let s = String(UnicodeScalar(UInt32(e.0)).map(Character.init) ?? " ")
    return Text(s).font(NxFonts.icon(size, bold: e.1)).foregroundStyle(color).frame(width: size, height: size)
  }
}

// MARK: - Theme (the app's light / dark colours)

struct NxTheme {
  let dark: Bool
  init(_ scheme: ColorScheme) { dark = scheme == .dark }

  var scaffold: Color { hex(dark ? 0x111114 : 0xF6F7FB) }
  var onSurface: Color { hex(dark ? 0xE7E7EA : 0x1C1C1E) }
  var muted: Color { hex(dark ? 0xA1A1AA : 0x6B7280) }
  var primary: Color { hex(dark ? 0x5450E5 : 0x16137E) }
  var error: Color { hex(dark ? 0xF87171 : 0xB00020) }
  var surface: Color { hex(dark ? 0x111114 : 0xFFFFFF) }
  var surfaceHighest: Color { hex(dark ? 0x1E1F28 : 0xF6F7FB) }
  var outlineVariant: Color { hex(dark ? 0x2A2A31 : 0xE5E7EB) }
  var chipBg: Color { hex(dark ? 0x2A2B36 : 0xF2F2F7) }
  var chipBorder: Color { hex(dark ? 0x3A3B46 : 0xE2E2E8) }
  var good: Color { hex(dark ? 0x34C77B : 0x0F9D58) }
  var bad: Color { hex(dark ? 0xF07171 : 0xD93B3B) }
  var series: [Color] {
    (dark ? [0x3987E5, 0xD95926, 0x199E70, 0xC98500, 0xD55181, 0x9085E9] : [0x2A78D6, 0xEB6834, 0x1BAF7A, 0xEDA100, 0xE87BA4, 0x6250D6]).map { hex($0) }
  }
  /// homeCardDecoration as Flutter paints it (measured): milky gradient + hairline border.
  var cardFrom: Color { dark ? Color(red: 35 / 255, green: 35 / 255, blue: 41 / 255) : Color(red: 253 / 255, green: 253 / 255, blue: 254 / 255) }
  var cardTo: Color { dark ? Color(red: 20 / 255, green: 21 / 255, blue: 26 / 255) : Color(red: 242 / 255, green: 243 / 255, blue: 246 / 255) }
  var cardBorder: Color { Color.white.opacity(dark ? 0.09 : 0.85) }

  func color(_ name: String?, _ fallback: Color? = nil) -> Color {
    switch name ?? "" {
    case "": return fallback ?? primary
    case "primary": return primary
    case "error": return error
    case "muted": return muted
    case "text": return onSurface
    case "good": return good
    case "bad": return bad
    case let s where s.count == 2 && s.hasPrefix("s"): return series[(Int(String(s.last!)) ?? 0) % series.count]
    case let s where s.hasPrefix("#"):
      return UInt32(s.dropFirst(), radix: 16).map { hex(Int($0)) } ?? (fallback ?? primary)
    default: return fallback ?? primary
    }
  }
}

func hex(_ v: Int) -> Color { Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255) }

/// Theme text styles (size, weight, letter spacing) of the app.
struct NxStyle {
  let size: CGFloat
  let weight: Int
  let spacing: CGFloat
  static let titleMedium = NxStyle(size: 16, weight: 600, spacing: 0.15)
  static let titleSmall = NxStyle(size: 14, weight: 500, spacing: 0.1)
  static let labelLarge = NxStyle(size: 16, weight: 600, spacing: 0.1)
  static let labelMedium = NxStyle(size: 12, weight: 500, spacing: 0.5)
  static let labelSmall = NxStyle(size: 11, weight: 500, spacing: 0.5)
  static let bodyLarge = NxStyle(size: 16, weight: 400, spacing: 0.5)
  static let bodyMedium = NxStyle(size: 15, weight: 400, spacing: 0.25)
  static let bodySmall = NxStyle(size: 13, weight: 400, spacing: 0.4)
  static let headlineSmall = NxStyle(size: 24, weight: 400, spacing: 0)
  func w(_ weight: Int) -> NxStyle { NxStyle(size: size, weight: weight, spacing: spacing) }
}

extension Text {
  func nx(_ s: NxStyle, _ color: Color) -> some View {
    self.font(NxFonts.text(s.size, s.weight)).tracking(s.spacing).foregroundStyle(color)
  }
}

func nxURL(_ path: String) -> URL {
  if path.hasPrefix("punch:") { return URL(string: "moainext://app/hr/punch?quick=1&action=\(path.dropFirst(6))")! }
  return URL(string: "moainext://app" + (path.hasPrefix("/") ? path : "/" + path)) ?? URL(string: "moainext://app/main")!
}

/// A tappable part of the card (Link works on medium / large widgets; small widgets open the card link).
struct NxTap<Content: View>: View {
  let link: String?
  @ViewBuilder let content: () -> Content
  var body: some View {
    if let l = link, !l.isEmpty, l != "configure" {
      Link(destination: nxURL(l)) { content() }
    } else {
      content()
    }
  }
}

private extension Dictionary where Key == String, Value == Any {
  func s(_ k: String, _ d: String = "") -> String { (self[k] as? String) ?? (self[k].map { "\($0)" } ?? d) }
  func d(_ k: String, _ v: Double = 0) -> Double { (self[k] as? NSNumber)?.doubleValue ?? Double(self.s(k)) ?? v }
  func arr(_ k: String) -> [NxJSON] { self[k] as? [NxJSON] ?? [] }
  func strs(_ k: String) -> [String] { (self[k] as? [Any] ?? []).map { "\($0)" } }
  func nums(_ k: String) -> [Double] { (self[k] as? [Any] ?? []).map { ($0 as? NSNumber)?.doubleValue ?? 0 } }
  func has(_ k: String) -> Bool { self[k] != nil && !(self[k] is NSNull) }
}

// MARK: - Card frame

struct NxCardBackground: View {
  let t: NxTheme
  var radius: CGFloat = 24
  var page = false
  var body: some View {
    if page {
      t.scaffold
    } else {
      RoundedRectangle(cornerRadius: radius, style: .continuous)
        .fill(LinearGradient(colors: [t.cardFrom, t.cardTo], startPoint: .topLeading, endPoint: .bottomTrailing))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(t.cardBorder, lineWidth: t.dark ? 1 : 1.2))
    }
  }
}

// MARK: - Section card (view.blocks)

struct NxCardView: View {
  let view: NxJSON
  @Environment(\.colorScheme) var scheme

  var body: some View {
    let t = NxTheme(scheme)
    let pad = (view["pad"] as? [Any] ?? []).map { CGFloat(($0 as? NSNumber)?.doubleValue ?? 16) }
    let l = pad.count > 0 ? pad[0] : 16, top = pad.count > 1 ? pad[1] : 16
    let r = pad.count > 2 ? pad[2] : 16, b = pad.count > 3 ? pad[3] : 12
    GeometryReader { geo in
      let w = geo.size.width - l - r
      let shown = fit(view.arr("blocks"), width: w, height: geo.size.height - top - b)
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(shown.enumerated()), id: \.offset) { _, blk in NxBlock(b: blk.0, rows: blk.1, w: w, t: t) }
        Spacer(minLength: 0)
      }
      .padding(EdgeInsets(top: top, leading: l, bottom: b, trailing: r))
      .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
      .clipped()
    }
  }

  /// The blocks (and list rows) that fit the widget — same estimates as the Android painter.
  private func fit(_ blocks: [NxJSON], width: CGFloat, height: CGFloat) -> [(NxJSON, Int)] {
    var y: CGFloat = 0
    var out: [(NxJSON, Int)] = []
    for b in blocks {
      let rows = b.arr("rows")
      if let rowH = NxBlock.rowHeight(b) {
        var n = 0
        while n < rows.count && y + rowH <= height + 0.5 { y += rowH; n += 1 }
        if n == 0 { break }
        out.append((b, n))
        if n < rows.count { break }
        continue
      }
      let h = NxBlock.height(b, w: width)
      if y + h > height + 0.5 { break }
      y += h
      out.append((b, rows.count))
    }
    return out
  }
}

struct NxBlock: View {
  let b: NxJSON
  let rows: Int
  let w: CGFloat
  let t: NxTheme

  static func rowHeight(_ b: NxJSON) -> CGFloat? {
    switch b.s("t") {
    case "worklines": return 34.02
    case "pendrows": return 54
    case "listrows": return 69.31
    case "bdrows": return 64
    default: return nil
    }
  }

  static func height(_ b: NxJSON, w: CGFloat) -> CGFloat {
    switch b.s("t") {
    case "gap": return CGFloat(b.d("h", 8))
    case "header": return b.s("caret") == "right" ? 40 : 34
    case "chips", "links": return 40
    case "attend": return 48
    case "divider": return 24
    case "dotrow": return max(42, 15.96 + 20.02 + (b.s("sub").isEmpty ? 0 : 17.29))
    case "pills": return 24 + 31.92 + 15.96
    case "grid":
      let n = b.arr("items").count
      let cols = w >= 560 ? 8 : 4
      return CGFloat(min(2, (n + cols - 1) / cols)) * 93.96
    case "figures": return 73.9
    case "empty": return b.s("icon").isEmpty ? CGFloat(b.d("pv", 12)) * 2 + 20.25 : 34
    case "title": return 48
    case "statcards": return 175.21
    case "recent": return 136
    case "isaac": return b.arr("items").isEmpty ? 70 : 200
    case "bdhead": return 60
    case "sub": return 90
    case "note": return 25.29
    default: return 0
    }
  }

  var body: some View {
    switch b.s("t") {
    case "gap": Color.clear.frame(height: CGFloat(b.d("h", 8)))
    case "header": header
    case "chips": chips
    case "attend": attend
    case "divider": Rectangle().fill(t.outlineVariant).frame(height: 0.6).padding(.vertical, 11.7)
    case "dotrow": dotRow
    case "pills": pills
    case "worklines": VStack(spacing: 0) { ForEach(0..<rows, id: \.self) { workLine(b.arr("rows")[$0]) } }
    case "pendrows": VStack(spacing: 0) { ForEach(0..<rows, id: \.self) { pendRow(b.arr("rows")[$0]) } }
    case "links": links
    case "grid": grid
    case "figures": figures
    case "empty": empty
    case "title": sectionTitle
    case "listrows": VStack(spacing: 8) { ForEach(0..<rows, id: \.self) { listRow(b.arr("rows")[$0]) } }.padding(.bottom, 8)
    case "statcards": statCards
    case "recent": recent
    case "isaac": isaac
    case "bdhead": bdHead
    case "bdrows": VStack(spacing: 0) { ForEach(0..<rows, id: \.self) { bdRow(b.arr("rows")[$0]) } }
    case "sub": Text(b.s("text")).nx(NxStyle.labelMedium.w(800), t.muted).padding(EdgeInsets(top: 8, leading: 16, bottom: 2, trailing: 16))
    case "note": Text(b.s("text")).nx(.bodySmall, t.muted).padding(.horizontal, 16).padding(.bottom, 8)
    default: EmptyView()
    }
  }

  private func dot(_ color: Color, _ icon: String, _ d: CGFloat = 42, _ size: CGFloat = 20, _ a: Double = 0.12) -> some View {
    ZStack {
      Circle().fill(color.opacity(a))
      NxIcons.view(icon, size, color)
    }
    .frame(width: d, height: d)
  }

  // HomeBoxHeader: 34 icon chip, title, count badge, caret.
  private var header: some View {
    let col = t.color(b.s("color"))
    let caret = b.s("caret")
    return NxTap(link: b.s("link")) {
      HStack(spacing: 0) {
        ZStack {
          RoundedRectangle(cornerRadius: 10).fill(col.opacity(0.12))
          NxIcons.view(b.s("icon"), 19, col)
        }
        .frame(width: 34, height: 34)
        Text(b.s("title")).nx(NxStyle.titleMedium.w(700), t.onSurface).lineLimit(1).padding(.leading, 10)
        Spacer(minLength: 8)
        if b.has("count") {
          Text(b.s("count")).nx(.labelLarge, .white).padding(.horizontal, 10).padding(.vertical, 3)
            .background(col, in: RoundedRectangle(cornerRadius: 12))
            .padding(.trailing, caret.isEmpty ? 0 : 8)
        }
        if caret == "right" {
          NxIcons.view("caret_right", 18, t.muted).frame(width: 40, height: 40)
        } else if caret == "down" {
          NxIcons.view("caret_down", 18, t.muted).padding(.leading, 6)
        }
      }
      .frame(height: caret == "right" ? 40 : 34)
    }
    .padding(.horizontal, CGFloat(b.d("inset", 0)))
  }

  // HomeChips (ChoiceChip compact: a 32 chip in its 40 tap row).
  private var chips: some View {
    let sel = Int(b.d("sel", -1))
    let items = b.strs("items")
    let links = b.strs("links")
    return HStack(spacing: 6) {
      ForEach(Array(items.enumerated()), id: \.offset) { i, label in
        let on = i == sel
        let chip = Text(label).nx(NxStyle(size: 14, weight: 600, spacing: 0.1), on ? .white : t.onSurface).lineLimit(1).fixedSize()
          .padding(.horizontal, 16).frame(height: 32)
          .background(Capsule().fill(on ? t.primary : t.chipBg))
          .overlay(Capsule().stroke(on ? t.primary : t.chipBorder, lineWidth: 1))
        if i < links.count, links[i].hasPrefix("range:"), let section = b["section"] as? String {
          // งานของฉัน: switch the range right on the widget (every range is in the stored payload).
          Button(intent: NxSetRangeIntent(section: section, range: String(links[i].dropFirst(6)))) { chip }.buttonStyle(.plain)
        } else {
          chip
        }
      }
    }
    .frame(width: w, height: 40, alignment: .leading)
    .clipped()
  }

  private func twoLines(_ label: String, _ title: String, _ sub: String?) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(label).nx(.labelMedium, t.muted).lineLimit(1)
      Text(title).nx(NxStyle.titleSmall.w(700), t.onSurface).lineLimit(1)
      if let s = sub, !s.isEmpty { Text(s).nx(.bodySmall, t.onSurface).lineLimit(1) }
    }
  }

  // ลงเวลาวันนี้: status dot, two lines, the dark FilledButton (one tap opens quick punch).
  private var attend: some View {
    let action = b.s("action")
    let link = action == "in" || action == "out" ? "punch:\(action)" : b.s("link")
    return HStack(spacing: 0) {
      dot(t.color(b.s("color")), b.s("icon", "clock"))
      twoLines(b.s("label"), b.s("status"), nil).padding(.leading, 12)
      Spacer(minLength: 8)
      NxTap(link: link) {
        Text(b.s("cta")).nx(.labelLarge, t.surface).lineLimit(1).padding(.horizontal, 18).frame(height: 40)
          .background(Capsule().fill(t.onSurface))
      }
    }
    .frame(height: 48)
  }

  private var dotRow: some View {
    NxTap(link: b.s("link")) {
      HStack(spacing: 0) {
        dot(t.color(b.s("color")), b.s("icon", "calendar_blank"))
        twoLines(b.s("label"), b.s("title"), b.s("sub")).padding(.leading, 12)
        Spacer(minLength: 8)
        NxIcons.view("caret_right", 18, t.muted)
      }
      .frame(minHeight: 42)
    }
  }

  // _CountPill × 3.
  private var pills: some View {
    HStack(spacing: 8) {
      ForEach(Array(b.arr("items").enumerated()), id: \.offset) { _, it in
        let col = t.color(it.s("color"))
        VStack(alignment: .leading, spacing: 0) {
          Text(it.s("v")).nx(NxStyle.headlineSmall.w(700), col).lineLimit(1)
          Text(it.s("label")).nx(.labelMedium, t.onSurface).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(col.opacity(0.12)))
      }
    }
  }

  // _WorkLine: type icon · title  board · status pill.
  private func workLine(_ r: NxJSON) -> some View {
    NxTap(link: r.s("link")) {
      HStack(spacing: 0) {
        NxIcons.view(r.s("icon", "check_square"), 17, t.color(r.s("color")))
        (Text(r.s("title", "—")).font(NxFonts.text(14, 500)).foregroundColor(t.onSurface)
          + Text(r.s("board").isEmpty ? "" : "  " + r.s("board")).font(NxFonts.text(13, 400)).foregroundColor(t.muted))
          .lineLimit(1).padding(.leading, 10)
        Spacer(minLength: 8)
        if !r.s("status").isEmpty {
          Text(r.s("status")).nx(.labelSmall, t.onSurface).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 8).fill(t.surfaceHighest))
        }
      }
      .frame(height: 34.02)
    }
  }

  private func pendRow(_ r: NxJSON) -> some View {
    NxTap(link: r.s("link")) {
      HStack(spacing: 0) {
        RoundedRectangle(cornerRadius: 2).fill(t.color(r.s("bar"), t.error)).frame(width: 4, height: 38)
        NxIcons.view(r.s("icon", "check_square"), 18, t.color(r.s("icolor"), t.muted)).padding(.leading, 10)
        VStack(alignment: .leading, spacing: 0) {
          Text(r.s("title")).nx(.titleSmall, t.onSurface).lineLimit(1)
          Text(r.s("sub")).nx(.bodySmall, t.muted).lineLimit(1)
        }
        .padding(.leading, 10)
        Spacer(minLength: 8)
        NxIcons.view("caret_right", 16, t.muted)
      }
      .frame(height: 54)
    }
  }

  private var links: some View {
    HStack(spacing: 0) {
      Spacer(minLength: 0)
      ForEach(Array(b.arr("items").enumerated()), id: \.offset) { _, it in
        NxTap(link: it.s("link")) {
          Text(it.s("label")).nx(.labelLarge, t.primary).lineLimit(1).padding(.horizontal, 12).frame(minWidth: 64, minHeight: 40)
        }
      }
    }
  }

  // ทางลัด: 4 columns of 54 tinted tiles (two rows at most).
  private var grid: some View {
    let cols = w >= 560 ? 8 : 4
    let items = Array(b.arr("items").prefix(cols * 2))
    return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: cols), spacing: 0) {
      ForEach(Array(items.enumerated()), id: \.offset) { _, it in
        let col = t.color(it.s("color"))
        NxTap(link: it.s("link")) {
          VStack(spacing: 6) {
            ZStack {
              RoundedRectangle(cornerRadius: 18).fill(col.opacity(t.dark ? 0.22 : 0.12))
              RoundedRectangle(cornerRadius: 18).stroke(col.opacity(0.18), lineWidth: 1)
              NxIcons.view(it.s("icon"), 24, col)
            }
            .frame(width: 54, height: 54)
            Text(it.s("label")).nx(.labelMedium, t.onSurface).lineLimit(1)
          }
          .padding(.vertical, 8)
        }
      }
    }
  }

  // _FigureGrid: tinted tiles, 3 per row (one row on a widget).
  private var figures: some View {
    HStack(alignment: .top, spacing: 8) {
      ForEach(Array(b.arr("items").prefix(3).enumerated()), id: \.offset) { _, it in
        let col = t.color(it.s("color"))
        VStack(alignment: .leading, spacing: 0) {
          Text(it.s("v")).nx(NxStyle.titleMedium.w(800), col).lineLimit(1).minimumScaleFactor(0.6)
          Text(it.s("label")).nx(.labelSmall, t.onSurface).lineLimit(1)
          if !it.s("hint").isEmpty { Text(it.s("hint")).nx(.labelSmall, t.muted).lineLimit(1) }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(col.opacity(0.09)))
      }
      ForEach(0..<max(0, 3 - b.arr("items").count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
    }
  }

  private var empty: some View {
    let style: NxStyle = b.s("style") == "plain" ? NxStyle(size: 15, weight: 400, spacing: 0.25) : b.s("style") == "title" ? .titleSmall : .bodyMedium
    return Group {
      if !b.s("icon").isEmpty {
        HStack(spacing: 10) {
          dot(t.color(b.s("color")), b.s("icon"), 34, 19)
          Text(b.s("text")).nx(style, t.onSurface).lineLimit(2)
        }
      } else {
        Text(b.s("text")).nx(style, b.s("style") == "title" ? t.onSurface : t.muted).lineLimit(3)
          .padding(.vertical, CGFloat(b.d("pv", 12)))
      }
    }
  }

  private var sectionTitle: some View {
    HStack(spacing: 0) {
      Text(b.s("text")).nx(NxStyle.titleMedium.w(700), t.onSurface).lineLimit(1)
      Spacer(minLength: 8)
      if let a = b["action"] as? NxJSON {
        NxTap(link: a.s("link")) { Text(a.s("label")).nx(.labelLarge, t.primary).padding(.horizontal, 12).frame(minWidth: 64, minHeight: 40) }
      }
    }
    .frame(height: b["action"] == nil ? 24 : 40)
    .padding(.bottom, 8)
  }

  // _ListRow: a small card per appointment.
  private func listRow(_ r: NxJSON) -> some View {
    NxTap(link: r.s("link")) {
      HStack(spacing: 12) {
        NxIcons.view(r.s("icon", "calendar_blank"), 22, t.primary)
        VStack(alignment: .leading, spacing: 0) {
          Text(r.s("title")).nx(.titleSmall, t.onSurface).lineLimit(1)
          if !r.s("sub").isEmpty { Text(r.s("sub")).nx(.bodySmall, t.muted).lineLimit(1) }
        }
        Spacer(minLength: 0)
        if !r.s("link").isEmpty { NxIcons.view("caret_right", 18, t.muted) }
      }
      .padding(.horizontal, 14).padding(.vertical, 12)
      .background(NxCardBackground(t: t, radius: 20))
    }
  }

  private var statCards: some View {
    HStack(spacing: 12) {
      ForEach(Array(b.arr("items").enumerated()), id: \.offset) { _, it in
        let col = t.color(it.s("color"))
        NxTap(link: it.s("link")) {
          VStack(alignment: .leading, spacing: 0) {
            dot(col, it.s("icon"), 38, 19, t.dark ? 0.22 : 0.12)
            Text(it.s("v")).nx(NxStyle(size: 24, weight: 800, spacing: -0.5), t.onSurface).lineLimit(1).padding(.top, 14)
            Text(it.s("label")).nx(.bodySmall, t.muted).lineLimit(1).padding(.top, 2)
            Group {
              if !it.s("added").isEmpty {
                Text(it.s("added")).nx(NxStyle(size: 11.5, weight: 700, spacing: 0.25), t.good).padding(.horizontal, 7).padding(.vertical, 2)
                  .background(Capsule().fill(t.good.opacity(0.12)))
              } else {
                Text(it.s("mine")).nx(.labelSmall, t.muted.opacity(0.8))
              }
            }
            .padding(.top, 8)
          }
          .padding(14)
          .frame(width: 156, alignment: .leading)
          .background(NxCardBackground(t: t, radius: 24))
        }
      }
    }
    .frame(width: w, alignment: .leading)
    .clipped()
  }

  // RecentStrip: 148-wide cards.
  private var recent: some View {
    HStack(spacing: 10) {
      ForEach(Array(b.arr("rows").enumerated()), id: \.offset) { _, it in
        let col = t.color(it.s("color"))
        NxTap(link: it.s("link")) {
          VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
              ZStack { RoundedRectangle(cornerRadius: 8).fill(col.opacity(0.14)); NxIcons.view(it.s("icon"), 15, col) }.frame(width: 26, height: 26)
              Text(it.s("label")).nx(NxStyle.labelSmall.w(700), col).lineLimit(1)
            }
            Text(it.s("title")).nx(NxStyle(size: 14, weight: 500, spacing: 0.1), t.onSurface).lineLimit(2).padding(.top, 8)
            Spacer(minLength: 0)
            Text(it.s("time")).nx(.labelSmall, t.muted).lineLimit(1)
          }
          .padding(12)
          .frame(width: 148, height: 112, alignment: .topLeading)
          .background(NxCardBackground(t: t, radius: 20))
        }
      }
    }
    .frame(width: w, alignment: .leading)
    .clipped()
    .padding(.bottom, 24)
  }

  // ไอแซคแนะนำ: avatar, title + suggestion, round toggle; the summary items below.
  private var isaac: some View {
    let items = b.arr("items")
    let open = !items.isEmpty
    return VStack(alignment: .leading, spacing: 0) {
      NxTap(link: b.s("link")) {
        HStack(spacing: 12) {
          ZStack {
            Circle().fill(LinearGradient(colors: [hex(0x1E1B4B), hex(0x0F172A)], startPoint: .topLeading, endPoint: .bottomTrailing))
            NxIcons.view("sparkle", 22, .white)
              .overlay(LinearGradient(colors: [hex(0xF9A8D4), hex(0xA5B4FC)], startPoint: .leading, endPoint: .trailing).mask(NxIcons.view("sparkle", 22, .white)))
          }
          .frame(width: 46, height: 46)
          VStack(alignment: .leading, spacing: 2) {
            Text(b.s("title")).nx(NxStyle(size: 16, weight: 800, spacing: 0.1), t.onSurface).lineLimit(1)
            Text(open ? b.s("open_text", b.s("text")) : b.s("text")).nx(.bodyMedium, t.muted).lineLimit(2)
          }
          Spacer(minLength: 0)
          ZStack {
            Circle().fill(t.dark ? Color.white : hex(0x0F172A))
            NxIcons.view(open ? "caret_up" : "caret_down", 18, t.dark ? hex(0x0F172A) : .white)
          }
          .frame(width: 40, height: 40)
        }
        .padding(12)
      }
      if open {
        Rectangle().fill(t.outlineVariant.opacity(0.5)).frame(height: 1).padding(.horizontal, 14)
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(items.prefix(3).enumerated()), id: \.offset) { _, it in
            HStack(alignment: .top, spacing: 10) {
              Circle().fill(hex(0x8B5CF6)).frame(width: 7, height: 7).padding(.top, 8)
              Text(it.s("text")).nx(.bodyMedium, t.onSurface).lineLimit(3)
            }
            .padding(.vertical, 7)
          }
          if !b.s("at").isEmpty { Text(b.s("at")).nx(.labelSmall, t.muted).padding(.top, 4) }
        }
        .padding(.horizontal, 16).padding(.top, 10)
      }
    }
  }

  private var bdHead: some View {
    let pink = hex(0xEC4899)
    return HStack(spacing: 10) {
      ZStack { Circle().fill(pink.opacity(0.14)); NxIcons.view(b.s("icon", "cake"), 18, pink) }.frame(width: 34, height: 34)
      VStack(alignment: .leading, spacing: 0) {
        Text(b.s("title")).nx(NxStyle(size: 14, weight: 800, spacing: 0.1), t.onSurface).lineLimit(1)
        Text(b.s("sub")).nx(.bodySmall, t.muted).lineLimit(1)
      }
      Spacer(minLength: 0)
      if let a = b["action"] as? NxJSON {
        NxTap(link: a.s("link")) { Text(a.s("label")).nx(.labelLarge, t.primary).padding(.horizontal, 12).frame(minWidth: 64, minHeight: 40) }
      }
    }
    .padding(EdgeInsets(top: 14, leading: 16, bottom: 6, trailing: 8))
  }

  private func bdRow(_ r: NxJSON) -> some View {
    let pink = hex(0xEC4899)
    let tcol = t.color(r.s("tcolor"), hex(0x10B981))
    return NxTap(link: r.s("link")) {
      HStack(spacing: 12) {
        ZStack(alignment: .bottomTrailing) {
          Circle().fill(LinearGradient(colors: [hex(0xF472B6), hex(0xFB923C)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 40, height: 40)
          Circle().fill(hex(0xFCE7F3)).frame(width: 36, height: 36).padding(2)
            .overlay(Text(r.s("initial", "?")).nx(NxStyle(size: 14.4, weight: 800, spacing: 0), pink))
          ZStack { Circle().fill(t.surface); NxIcons.view("cake_fill", 11.5, pink) }.frame(width: 17.5, height: 17.5).offset(x: 3, y: 3)
        }
        .frame(width: 40, height: 40)
        VStack(alignment: .leading, spacing: 2) {
          Text(r.s("name")).nx(NxStyle.bodyLarge.w(700), t.onSurface).lineLimit(1)
          HStack(spacing: 6) {
            Text(r.s("type")).nx(NxStyle(size: 10, weight: 800, spacing: 0), tcol).padding(.horizontal, 6).padding(.vertical, 1)
              .background(Capsule().fill(tcol.opacity(0.14))).overlay(Capsule().stroke(tcol.opacity(0.5), lineWidth: 0.8))
            if !r.s("org").isEmpty { Text(r.s("org")).nx(.bodySmall, t.muted).lineLimit(1) }
          }
        }
        Spacer(minLength: 8)
        Text(r.s("when")).nx(NxStyle.labelMedium.w(700), pink).lineLimit(2).multilineTextAlignment(.trailing).frame(maxWidth: 130, alignment: .trailing)
      }
      .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 12))
    }
  }
}

// MARK: - Chart card (HomeChartCard)

struct NxChartCardView: View {
  let view: NxJSON
  @Environment(\.colorScheme) var scheme

  var body: some View {
    let t = NxTheme(scheme)
    let col = t.color(view.s("color"))
    GeometryReader { geo in
      let half = geo.size.width < 300
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          ZStack { Circle().fill(col.opacity(0.12)); NxIcons.view(view.s("icon", "chart_bar"), 15, col) }.frame(width: 28, height: 28)
          Text(view.s("title")).nx(NxStyle.titleSmall.w(700), t.onSurface).lineLimit(1)
        }
        if !view.s("pill").isEmpty {
          HStack(spacing: 2) {
            Text(view.s("pill")).nx(NxStyle(size: 12, weight: 600, spacing: 0.25), t.muted).lineLimit(1)
            if (view["caret"] as? Bool) == true { NxIcons.view("caret_down", 12, t.muted) }
          }
          .padding(.horizontal, 9).padding(.vertical, 3)
          .background(Capsule().fill(t.dark ? t.chipBg : Color.clear))
          .padding(.top, 6)
        }
        NxChartBody(kind: view.s("chart"), d: view["data"] as? NxJSON ?? [:], half: half, t: t)
          .padding(.top, 8)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
      .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
      .clipped()
    }
  }
}

struct NxChartBody: View {
  let kind: String
  let d: NxJSON
  let half: Bool
  let t: NxTheme

  var body: some View {
    switch kind {
    case "won": won
    case "ring", "semi": ring(semi: kind == "semi")
    case "columns": columns
    case "line", "stack": series(stacked: kind == "stack")
    case "bars": bars
    case "donut": donut
    case "leave": leave
    default: emptyText(d.s("text", d.s("empty_text")))
    }
  }

  private func emptyText(_ s: String) -> some View {
    Text(s).nx(NxStyle(size: 13, weight: 400, spacing: 0.25), t.muted).multilineTextAlignment(.center)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // ── chart_won ──
  private var won: some View {
    let delta: Double? = d.has("delta") ? d.d("delta") : nil
    let up = (delta ?? 0) >= 0
    let col = up ? t.good : t.bad
    let spark = d.nums("spark")
    return VStack(alignment: .leading, spacing: 4) {
      Text(d.s("amount_text")).nx(NxStyle(size: 24, weight: 800, spacing: -0.5), t.onSurface).lineLimit(1).minimumScaleFactor(0.5)
      HStack(spacing: 6) {
        if let dl = delta {
          HStack(spacing: 3) {
            NxIcons.view("trend_up", 13, col).scaleEffect(x: 1, y: up ? 1 : -1)
            Text("\(up ? "+" : "−")\(Int(abs(dl).rounded()))%").nx(NxStyle(size: 11.5, weight: 700, spacing: 0.25), col)
          }
          .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(col.opacity(0.12)))
        }
        Text(d.s("count_text")).nx(NxStyle(size: 12, weight: 400, spacing: 0.25), t.muted)
        if !half && delta != nil { Text(d.s("compare_text")).nx(NxStyle(size: 12, weight: 400, spacing: 0.25), t.muted) }
      }
      if spark.count >= 2 && spark.contains(where: { $0 > 0 }) {
        GeometryReader { g in
          let h = min(half ? 38 : 64, g.size.height)
          if h >= 18 {
            NxSpark(values: spark, color: t.series[2]).frame(height: h).frame(maxHeight: .infinity, alignment: .bottom)
          }
        }
      } else if d.d("amount") == 0 {
        Spacer(minLength: 0)
        Text(d.s("empty_text")).nx(NxStyle(size: 12, weight: 400, spacing: 0.25), t.muted).lineLimit(2)
      }
    }
  }

  // ── winrate / case_sla (ring), lead_conv (semi) ──
  private func ring(semi: Bool) -> some View {
    Group {
      if !d.has("rate") {
        emptyText(d.s("empty_text"))
      } else {
        let rate = min(1, max(0, d.d("rate")))
        let col = semi ? t.series[2] : t.series[0]
        VStack(spacing: 6) {
          ZStack {
            NxArc(from: semi ? 0.5 : 0, span: semi ? 0.5 : 1).stroke(t.outlineVariant, style: StrokeStyle(lineWidth: semi ? 12 : 9, lineCap: .round))
            NxArc(from: semi ? 0.5 : 0.75, span: (semi ? 0.5 : 1) * rate).stroke(col, style: StrokeStyle(lineWidth: semi ? 12 : 9, lineCap: .round))
            Text("\(Int((rate * 100).rounded()))%").nx(NxStyle(size: half ? 18 : 22, weight: 800, spacing: -0.3), t.onSurface)
              .offset(y: semi ? 10 : 0)
          }
          .aspectRatio(semi ? 2 : 1, contentMode: .fit)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          legend([(col, d.s("a_label"), d.s("a")), (t.outlineVariant, d.s("b_label"), d.s("b"))], wrap: semi || half)
        }
      }
    }
  }

  private func legend(_ items: [(Color, String, String)], wrap: Bool) -> some View {
    let layout = wrap ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 10))
    return layout {
      ForEach(Array(items.enumerated()), id: \.offset) { _, i in
        HStack(spacing: 5) {
          Circle().fill(i.0).frame(width: 7, height: 7)
          Text("\(i.1) \(i.2)").nx(NxStyle(size: 11.5, weight: 400, spacing: 0.25), t.muted).lineLimit(1)
        }
      }
    }
    .frame(maxWidth: .infinity)
  }

  // ── sales_trend: rounded columns on a track, the latest highlighted with its value ──
  private var columns: some View {
    let labels = d.strs("labels")
    let values = d.nums("values")
    let tips = d.strs("tips")
    let maxV = max(values.max() ?? 0, 1)
    return Group {
      if values.allSatisfy({ $0 <= 0 }) {
        emptyText(d.s("empty_text"))
      } else {
        VStack(spacing: 4) {
          HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
              let last = i == values.count - 1
              GeometryReader { g in
                ZStack(alignment: .bottom) {
                  Capsule().fill(t.outlineVariant.opacity(0.6))
                  Capsule().fill(last ? AnyShapeStyle(LinearGradient(colors: [t.series[0].opacity(0.75), t.series[0]], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(t.series[0].opacity(0.25)))
                    .frame(height: max(g.size.width, g.size.height * v / maxV))
                }
                .overlay(alignment: .top) {
                  if last, i < tips.count {
                    Text(tips[i]).nx(NxStyle(size: 11, weight: 700, spacing: 0), .white).fixedSize().padding(.horizontal, 7).padding(.vertical, 3)
                      .background(Capsule().fill(t.dark ? hex(0xE7E7EA) : hex(0x2F3036)))
                      .foregroundStyle(t.dark ? hex(0x1C1C1E) : .white)
                      .offset(y: g.size.height - g.size.height * v / maxV - 26)
                  }
                }
              }
            }
          }
          HStack(spacing: 8) {
            ForEach(Array(labels.enumerated()), id: \.offset) { i, l in
              Text(l).nx(NxStyle(size: 10, weight: i == labels.count - 1 ? 700 : 400, spacing: 0), i == labels.count - 1 ? t.onSurface : t.muted).lineLimit(1).frame(maxWidth: .infinity)
            }
          }
        }
      }
    }
  }

  // ── work (line) / activity (stack) ──
  private func series(stacked: Bool) -> some View {
    let labels = d.strs("labels")
    let ser = d.arr("series")
    let names = ser.map { $0.s("name") }
    let data = ser.map { $0.nums("values") }
    let colors: [Color] = stacked ? [t.good, t.bad, t.series[0]] : [t.series[0], t.series[1]]
    return Group {
      if labels.isEmpty || data.allSatisfy({ $0.allSatisfy { $0 <= 0 } }) {
        emptyText(d.s("empty_text"))
      } else {
        VStack(spacing: 6) {
          HStack(spacing: 10) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, n in
              HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 1).fill(colors[i % colors.count]).frame(width: 10, height: 3)
                Text(n).nx(NxStyle(size: 11, weight: 400, spacing: 0.25), t.muted)
              }
            }
          }
          GeometryReader { g in
            let n = labels.count
            let totals = (0..<n).map { j in stacked ? data.reduce(0) { $0 + ($1.count > j ? $1[j] : 0) } : (data.map { $0.count > j ? $0[j] : 0 }.max() ?? 0) }
            let maxV = max(totals.max() ?? 1, 1)
            let ch = g.size.height - 16
            ZStack(alignment: .topLeading) {
              ForEach(0..<3, id: \.self) { k in
                Rectangle().fill(t.outlineVariant.opacity(0.6)).frame(height: 0.6).offset(y: ch * CGFloat(k) / 2)
              }
              if stacked {
                HStack(alignment: .bottom, spacing: 0) {
                  ForEach(0..<n, id: \.self) { j in
                    VStack(spacing: 0) {
                      Spacer(minLength: 0)
                      ForEach((0..<data.count).reversed(), id: \.self) { s in
                        let v = data[s].count > j ? data[s][j] : 0
                        if v > 0 { Rectangle().fill(colors[s % colors.count]).frame(width: 14, height: ch * v / maxV) }
                      }
                    }
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 7, topTrailingRadius: 7))
                    .frame(maxWidth: .infinity, maxHeight: ch)
                  }
                }
              } else {
                ForEach(Array(data.enumerated()), id: \.offset) { s, vals in
                  let pts = vals.enumerated().map { CGPoint(x: n > 1 ? g.size.width * CGFloat($0.offset) / CGFloat(n - 1) : 0, y: ch - ch * $0.element / maxV) }
                  NxCurve(points: pts).stroke(colors[s % colors.count], style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                  ForEach(Array(pts.enumerated()), id: \.offset) { _, p in
                    Circle().fill(colors[s % colors.count]).frame(width: 6, height: 6).position(p)
                  }
                }
              }
              HStack(spacing: 0) {
                ForEach(Array(labels.enumerated()), id: \.offset) { _, l in Text(l).nx(NxStyle(size: 10, weight: 400, spacing: 0), t.muted).lineLimit(1).frame(maxWidth: .infinity) }
              }
              .offset(y: ch + 3)
            }
          }
        }
      }
    }
  }

  // ── pipeline / closing / activity statuses ──
  private var bars: some View {
    let rows = d.arr("rows")
    let maxV = max(rows.map { $0.d("value") }.max() ?? 1, 1)
    let firstBad = (d["first_bad"] as? Bool) == true
    return Group {
      if rows.isEmpty {
        emptyText(d.s("empty_text"))
      } else {
        VStack(spacing: 0) {
          ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
            let col = firstBad ? (i == 0 ? t.bad : t.series[0].opacity(i == 1 ? 1 : 0.7)) : t.series[5].opacity(1 - Double(i) * 0.12)
            HStack(spacing: 8) {
              Text(r.s("label")).nx(NxStyle(size: 12, weight: 400, spacing: 0.25), t.muted).lineLimit(1).frame(width: 84, alignment: .leading)
              GeometryReader { g in
                RoundedRectangle(cornerRadius: 3).fill(col).frame(width: max(4, g.size.width * r.d("value") / maxV), height: 12)
                  .frame(maxHeight: .infinity)
              }
              Text(r.s("text")).nx(NxStyle(size: 11.5, weight: 600, spacing: 0), t.onSurface).lineLimit(1).fixedSize()
            }
            .frame(maxHeight: 30)
          }
        }
      }
    }
  }

  // ── quote / lead_source / case_status ──
  private var donut: some View {
    let slices = d.arr("slices")
    let values = slices.map { $0.d("value") }
    let total = values.reduce(0, +)
    let cols = t.series
    let shown = Array(slices.prefix(half ? 3 : 5))
    return Group {
      if total <= 0 {
        emptyText(d.s("empty_text"))
      } else {
        HStack(spacing: 12) {
          ZStack {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
              let start = values.prefix(i).reduce(0, +) / total
              NxArc(from: 0.75 + start, span: v / total).stroke(cols[i % cols.count], style: StrokeStyle(lineWidth: half ? 11 : 14))
            }
            VStack(spacing: 0) {
              Text(d.s("total_text")).nx(NxStyle(size: half ? 15 : 18, weight: 800, spacing: 0), t.onSurface)
              if !half { Text(d.s("total_label")).nx(NxStyle(size: 10, weight: 400, spacing: 0), t.muted) }
            }
          }
          .aspectRatio(1, contentMode: .fit)
          .padding(half ? 6 : 7)
          VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, s in
              HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(cols[i % cols.count]).frame(width: 8, height: 8)
                Text(s.s("label")).nx(NxStyle(size: 11.5, weight: 400, spacing: 0.25), t.muted).lineLimit(1)
                Spacer(minLength: 4)
                Text(s.s("text", String(Int(s.d("value"))))).nx(NxStyle(size: 11.5, weight: 600, spacing: 0), t.onSurface)
              }
            }
            if half && !d.s("more_text").isEmpty {
              Text(d.s("more_text")).nx(NxStyle(size: 11, weight: 400, spacing: 0.25), t.muted).frame(maxWidth: .infinity)
            }
          }
        }
        .frame(maxHeight: .infinity)
      }
    }
  }

  // ── leave balance ──
  private var leave: some View {
    let rows = Array(d.arr("rows").prefix(half ? 3 : 5))
    return Group {
      if rows.isEmpty {
        emptyText(d.s("empty_text"))
      } else {
        VStack(spacing: 0) {
          ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
            VStack(spacing: 3) {
              HStack {
                Text(r.s("name")).nx(NxStyle(size: 12, weight: 400, spacing: 0.25), t.muted).lineLimit(1)
                Spacer(minLength: 6)
                Text(r.s("text")).nx(NxStyle(size: 11.5, weight: 600, spacing: 0), t.onSurface)
              }
              GeometryReader { g in
                ZStack(alignment: .leading) {
                  Capsule().fill(t.outlineVariant)
                  Capsule().fill(t.series[5]).frame(width: g.size.width * min(1, max(0, r.d("ratio"))))
                }
              }
              .frame(height: 6)
            }
            .frame(maxHeight: .infinity)
          }
        }
      }
    }
  }
}

/// An arc of a circle: [from] and [span] in turns (0 = 3 o'clock, clockwise).
struct NxArc: Shape {
  var from: Double
  var span: Double
  func path(in rect: CGRect) -> Path {
    var p = Path()
    let r = min(rect.width, rect.height * (span <= 0.5 && from == 0.5 ? 2 : 1)) / 2 - 7
    let c = from == 0.5 && span <= 0.5 ? CGPoint(x: rect.midX, y: rect.maxY - 6) : CGPoint(x: rect.midX, y: rect.midY)
    p.addArc(center: c, radius: max(r, 1), startAngle: .degrees(from * 360), endAngle: .degrees((from + span) * 360), clockwise: false)
    return p
  }
}

/// fl_chart-like smooth line (no overshoot) through the points.
struct NxCurve: Shape {
  let points: [CGPoint]
  func path(in rect: CGRect) -> Path {
    var p = Path()
    guard let first = points.first else { return p }
    p.move(to: first)
    for i in 1..<max(1, points.count) where i < points.count {
      let a = points[i - 1], b = points[i]
      let dx = (b.x - a.x) * 0.35
      p.addCurve(to: b, control1: CGPoint(x: a.x + dx, y: a.y), control2: CGPoint(x: b.x - dx, y: b.y))
    }
    return p
  }
}

/// The won-amount sparkline with its soft fill.
struct NxSpark: View {
  let values: [Double]
  let color: Color
  var body: some View {
    GeometryReader { g in
      let maxV = max(values.max() ?? 1, 1), minV = values.min() ?? 0
      let span = max(maxV - minV, 1)
      let pts = values.enumerated().map { CGPoint(x: g.size.width * CGFloat($0.offset) / CGFloat(max(1, values.count - 1)), y: g.size.height * (1 - ($0.element - minV) / span) * 0.85 + 2) }
      ZStack {
        NxCurve(points: pts + [CGPoint(x: g.size.width, y: g.size.height), CGPoint(x: 0, y: g.size.height)])
          .fill(LinearGradient(colors: [color.opacity(0.22), color.opacity(0)], startPoint: .top, endPoint: .bottom))
        NxCurve(points: pts).stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
      }
    }
  }
}

// MARK: - Widget hosting

/// Draws a stored `view` as the whole widget: the card frame is the widget's container background
/// (so iOS clips it to the widget shape), the card link is the widget URL.
struct NxViewWidget: View {
  let view: NxJSON
  let chart: Bool
  @Environment(\.colorScheme) var scheme

  var body: some View {
    let t = NxTheme(scheme)
    Group {
      if chart { NxChartCardView(view: view) } else { NxCardView(view: view) }
    }
    .widgetURL(nxURL(view.s("link", "/main") == "configure" ? "/main" : view.s("link", "/main")))
    .containerBackground(for: .widget) { NxCardBackground(t: t, radius: 0, page: view.s("frame") == "page") }
  }
}

extension NxStore {
  /// The stored server payload for [id] (sections by id, charts by "chart:period").
  static func raw(_ id: String) -> NxJSON? {
    guard let data = defaults?.data(forKey: "data"),
          let all = try? JSONSerialization.jsonObject(with: data) as? NxJSON else { return nil }
    return all[id] as? NxJSON
  }

  /// The range the chips of [section] are on (all widgets of one kind share it on iOS).
  static func range(_ section: String) -> String? { defaults?.string(forKey: "range_\(section)") }

  /// The card view to draw for a section; "ล่าสุด" gets the rows the app recorded on this phone.
  static func sectionView(_ id: String) -> NxJSON? {
    let th = lang != "en"
    let local: NxJSON? = id == "recent" ? [
      "frame": "page", "pad": [0, 0, 0, 0], "link": "/main",
      "blocks": [["t": "title", "text": th ? "เปิดล่าสุด" : "Recently opened"], ["t": "recent", "rows": []]],
      "empty": th ? "รายการที่เปิดล่าสุดในแอปจะแสดงที่นี่" : "Records you open in the app show here",
    ] : nil
    let stored = raw(id)
    let chosen = range(id).flatMap { (stored?["views"] as? NxJSON)?[$0] as? NxJSON }
    guard var v = chosen ?? (stored?["view"] as? NxJSON) ?? local else { return nil }
    // chips that switch range need to know which widget kind they belong to
    v["blocks"] = (v["blocks"] as? [NxJSON] ?? []).map { b -> NxJSON in
      guard b["t"] as? String == "chips", b["links"] != nil else { return b }
      var nb = b
      nb["section"] = id
      return nb
    }
    if id == "recent" {
      let rows = (defaults?.string(forKey: "recent")).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [NxJSON] } ?? []
      v["blocks"] = (v["blocks"] as? [NxJSON] ?? []).map { b -> NxJSON in
        guard b["t"] as? String == "recent" else { return b }
        if rows.isEmpty { return ["t": "empty", "text": v["empty"] ?? "", "style": "plain", "pv": 8] }
        var nb = b
        nb["rows"] = Array(rows.prefix(6))
        return nb
      }
    }
    return v
  }
}

/// Tapping a range chip (iOS 17 interactive widget): remember the range; WidgetKit redraws the widget.
struct NxSetRangeIntent: AppIntent {
  static var title: LocalizedStringResource = "Switch range"
  static var isDiscoverable: Bool = false

  @Parameter(title: "Section") var section: String
  @Parameter(title: "Range") var range: String

  init() {}
  init(section: String, range: String) {
    self.section = section
    self.range = range
  }

  func perform() async throws -> some IntentResult {
    NxStore.defaults?.set(range, forKey: "range_\(section)")
    return .result()
  }
}

// MARK: - Lock screen (accessory families) — วันนี้ and นัดหมายถัดไป

/// Lock-screen widgets follow the system look (monochrome, system font) with the same facts as the
/// Home card: clock-in state + next appointment, or the next appointments.
struct NxLockView: View {
  let section: String
  let payload: NxPayload?
  let signedIn: Bool
  @Environment(\.widgetFamily) var family

  private var th: Bool { NxStore.lang != "en" }
  private var blocks: [NxJSON] { (NxStore.raw(section)?["view"] as? NxJSON)?["blocks"] as? [NxJSON] ?? [] }
  private func block(_ t: String) -> NxJSON? { blocks.first { $0["t"] as? String == t } }

  var body: some View {
    content
      .widgetURL(nxURL(link))
      .containerBackground(for: .widget) {
        if family == .accessoryCircular { AccessoryWidgetBackground() } else { Color.clear }
      }
  }

  private var link: String {
    guard signedIn, payload != nil else { return "/main" }
    if section == "today", let a = block("attend") {
      let action = a.s("action")
      return action == "in" || action == "out" ? "punch:\(action)" : a.s("link", "/hr/attendance")
    }
    if section == "upcoming", let first = payload?.rows.first, !first.deeplink.isEmpty { return first.deeplink }
    return payload?.deeplink ?? "/main"
  }

  @ViewBuilder private var content: some View {
    if !signedIn || payload == nil || payload?.locked == true {
      let msg = !signedIn ? (th ? "เปิด NEXTX เพื่อเข้าสู่ระบบ" : "Open NEXTX to sign in") : payload?.locked == true ? (payload?.emptyText ?? "") : (th ? "กำลังโหลด…" : "Loading…")
      switch family {
      case .accessoryCircular: Image(systemName: "n.circle").font(.title2)
      default: Text(msg).font(.caption).lineLimit(2)
      }
    } else if section == "today" {
      today
    } else {
      upcoming
    }
  }

  // ── วันนี้: clock-in state (tap = quick punch) + next appointment ──
  @ViewBuilder private var today: some View {
    let a = block("attend")
    let action = a?.s("action") ?? ""
    let status = a?.s("status") ?? (payload?.statValue ?? "")
    let next = block("dotrow")
    let icon = action == "in" ? "clock" : action == "out" ? "clock.badge.checkmark" : "checkmark.circle"
    switch family {
    case .accessoryCircular:
      VStack(spacing: 1) {
        Image(systemName: icon).font(.system(size: 17, weight: .semibold))
        Text(action == "in" ? (th ? "เข้า" : "In") : action == "out" ? (th ? "ออก" : "Out") : "✓")
          .font(.system(size: 11, weight: .semibold)).lineLimit(1)
      }
      .widgetAccentable()
    case .accessoryInline:
      Label(status, systemImage: icon)
    default:
      VStack(alignment: .leading, spacing: 1) {
        Label(a?.s("cta") ?? (th ? "ลงเวลา" : "Clock in"), systemImage: icon)
          .font(.headline).widgetAccentable().lineLimit(1)
        Text(status).font(.caption).lineLimit(1)
        if let n = next {
          Text("\(n.s("label").components(separatedBy: " · ").last ?? "") \(n.s("title"))")
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  // ── นัดหมายถัดไป: the next one or two appointments ──
  @ViewBuilder private var upcoming: some View {
    let rows = payload?.rows ?? []
    switch family {
    case .accessoryCircular:
      VStack(spacing: 0) {
        Image(systemName: "calendar").font(.system(size: 15, weight: .semibold))
        Text("\(rows.count)").font(.system(size: 16, weight: .bold)).lineLimit(1)
      }
      .widgetAccentable()
    case .accessoryInline:
      if let r = rows.first {
        Label("\(r.time) \(r.title)", systemImage: "calendar")
      } else {
        Label(payload?.emptyText ?? "", systemImage: "calendar")
      }
    default:
      VStack(alignment: .leading, spacing: 1) {
        Label(th ? "นัดหมายถัดไป" : "Up next", systemImage: "calendar").font(.headline).widgetAccentable().lineLimit(1)
        if rows.isEmpty {
          Text(payload?.emptyText ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        ForEach(Array(rows.prefix(2).enumerated()), id: \.offset) { _, r in
          Text("\(r.time)  \(r.title)").font(.caption).lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
