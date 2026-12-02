// KeyPet: a small always-on-top desktop pet that counts key presses system-wide.
// It counts keyDown events only. Which key was pressed is never read or stored.
import AppKit
import Charts
import Combine
import SQLite3
import SwiftUI
import UniformTypeIdentifiers

let defaults = UserDefaults.standard

/// Key presses per local day, in ~/.keypet/keypet.sqlite: `days(day TEXT 'yyyy-MM-dd' PRIMARY KEY, n INTEGER)`.
enum Stats {
  static let db: OpaquePointer? = {
    let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".keypet")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    var db: OpaquePointer?
    guard sqlite3_open(d.appendingPathComponent("keypet.sqlite").path, &db) == SQLITE_OK else { return nil }
    // WAL + NORMAL: one write per key press stays cheap; a crash loses at most the last few presses.
    sqlite3_exec(db, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;"
      + "CREATE TABLE IF NOT EXISTS days(day TEXT PRIMARY KEY, n INTEGER NOT NULL)", nil, nil, nil)
    return db
  }()
  static let add: OpaquePointer? = prepare(
    "INSERT INTO days VALUES (date('now','localtime'), 1) ON CONFLICT(day) DO UPDATE SET n = n + 1")

  static func prepare(_ sql: String) -> OpaquePointer? {
    var st: OpaquePointer?
    sqlite3_prepare_v2(db, sql, -1, &st, nil)
    return st
  }

  static func hit() {
    sqlite3_step(add)
    sqlite3_reset(add)
  }

  enum Range: String, CaseIterable, Identifiable {
    case day = "รายวัน", week = "รายสัปดาห์", month = "รายเดือน"
    var id: Self { self }
    /// Bucket key per row, and how many buckets back to show.
    var sql: (key: String, back: String) {
      switch self {
      case .day: ("day", "-13 days")
      case .week: ("date(day, '-6 days', 'weekday 1')", "-77 days")  // Monday of the week, 12 weeks
      case .month: ("substr(day, 1, 7)", "-11 months")
      }
    }
  }

  /// Totals per bucket, oldest first. Buckets with no presses are absent.
  static func totals(_ r: Range) -> [(label: String, n: Int)] {
    let start = r == .month ? "date('now','localtime','start of month','\(r.sql.back)')"
      : r == .week ? "date('now','localtime','-6 days','weekday 1','\(r.sql.back)')"
      : "date('now','localtime','\(r.sql.back)')"
    guard let st = prepare(
      "SELECT \(r.sql.key) AS k, SUM(n) FROM days WHERE day >= \(start) GROUP BY k ORDER BY k") else { return [] }
    defer { sqlite3_finalize(st) }
    var rows: [(String, Int)] = []
    while sqlite3_step(st) == SQLITE_ROW {
      rows.append((String(cString: sqlite3_column_text(st, 0)), Int(sqlite3_column_int64(st, 1))))
    }
    return rows
  }
}

final class Counter: ObservableObject {
  @Published var count = defaults.integer(forKey: "count")
  @Published var pressed = false
  @Published var listening = false
  /// True while keys keep coming; an animated pet plays only then.
  @Published var typing = false
  /// Words per minute over the last 3s, counting 5 key presses as one word.
  @Published var wpm = 0
  private var recent: [Date] = []
  private var release: DispatchWorkItem?
  private var stop: DispatchWorkItem?

  func hit() {
    count += 1
    defaults.set(count, forKey: "count")
    Stats.hit()
    let now = Date()
    recent = recent.filter { now.timeIntervalSince($0) < 3 } + [now]
    wpm = recent.count * 4  // n keys / 3s * 60s / 5 keys per word
    poke()
  }

  /// Plays the press animation without counting (the preview button uses it).
  func poke() {
    pressed = true
    release?.cancel()
    let w = DispatchWorkItem { [weak self] in self?.pressed = false }
    release = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    typing = true
    stop?.cancel()
    let s = DispatchWorkItem { [weak self] in self?.typing = false }
    stop = s
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: s)
  }

  func reset() {
    count = 0
    defaults.set(0, forKey: "count")
  }
}

enum Anim: String, CaseIterable, Identifiable {
  case boss, squash, bounce, shake, pop, none
  var id: Self { self }
  var label: String {
    switch self {
    case .boss: "โหด"
    case .squash: "ยุบ"
    case .bounce: "กระโดด"
    case .shake: "ส่าย"
    case .pop: "ขยาย"
    case .none: "นิ่ง"
    }
  }
}

enum Slot: String {
  case idle = "pet.png", press = "pet-press.png"
}

/// Every frame of an image file, with a solid backdrop flood-filled away from the edges.
struct Sprite {
  let frames: [NSImage]
  let delay: Double
  init?(url: URL) {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let cut = (0..<CGImageSourceGetCount(src)).compactMap { CGImageSourceCreateImageAtIndex(src, $0, nil).map(knockOut) }
    // Crop every frame to the union of what's left, so an off-center pet sits centered under its counter.
    let box = cut.map(\.1).reduce(CGRect.null) { $0.union($1) }
    frames = cut.map { img, _ in NSImage(cgImage: box.isEmpty ? img : img.cropping(to: box) ?? img, size: .zero) }
    let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
    let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
    let d = (gif?[kCGImagePropertyGIFUnclampedDelayTime] ?? gif?[kCGImagePropertyGIFDelayTime]) as? Double
    delay = max(d ?? 0.1, 0.02)
    if frames.isEmpty { return nil }
  }
}

/// Clears the opaque backdrop: every pixel connected to the border whose color is close to the top-left pixel.
// ponytail: color-distance flood fill; dark outlines touching a black backdrop can lose a pixel or two.
/// Returns the cleared image and the bounds of its non-transparent pixels (top-left origin, as `cropping(to:)` wants).
func knockOut(_ img: CGImage) -> (CGImage, CGRect) {
  let w = img.width, h = img.height
  let all = CGRect(x: 0, y: 0, width: w, height: h)
  guard let ctx = CGContext(
    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
    let raw = ctx.data
  else { return (img, all) }
  ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
  let px = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)
  guard px[3] == 255 else { return (img, all) }  // already transparent: leave it alone
  let key = (Int(px[0]), Int(px[1]), Int(px[2]))
  func near(_ p: Int) -> Bool {
    let i = p * 4
    return px[i + 3] == 255 && abs(Int(px[i]) - key.0) + abs(Int(px[i + 1]) - key.1) + abs(Int(px[i + 2]) - key.2) < 60
  }
  var stack = [Int]()
  for x in 0..<w { stack += [x, (h - 1) * w + x] }
  for y in 0..<h { stack += [y * w, y * w + w - 1] }
  while let p = stack.popLast() {
    guard near(p) else { continue }
    for k in 0..<4 { px[p * 4 + k] = 0 }
    let x = p % w
    if x > 0 { stack.append(p - 1) }
    if x < w - 1 { stack.append(p + 1) }
    if p >= w { stack.append(p - w) }
    if p < w * (h - 1) { stack.append(p + w) }
  }
  var (x0, y0, x1, y1) = (w, h, -1, -1)
  for y in 0..<h {
    for x in 0..<w where px[(y * w + x) * 4 + 3] > 0 {
      x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
    }
  }
  let box = x1 < 0 ? CGRect.null : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
  return (ctx.makeImage() ?? img, box)
}

let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".keypet")
let skinsDir = dir.appendingPathComponent("skins")

final class Prefs: ObservableObject {
  @Published var idle = Sprite(url: dir.appendingPathComponent(Slot.idle.rawValue))
  @Published var press = Sprite(url: dir.appendingPathComponent(Slot.press.rawValue))
  @Published var anim = Anim(rawValue: defaults.string(forKey: "anim") ?? "") ?? .squash {
    didSet { defaults.set(anim.rawValue, forKey: "anim") }
  }
  @Published var size = defaults.object(forKey: "size") as? Double ?? 90 {
    didSet { defaults.set(size, forKey: "size") }
  }
  /// What the โหด mode yells: stopped, slow, normal, fast. Comma-separated lines per tier.
  static let defaultYells = [
    "หยุดทำไม?!, มือว่างเหรอ?!, งานไม่เสร็จเองนะ!, ใครให้พัก?!",
    "ช้าไป!, เต่ายังเร็วกว่า!, เร็วอีก!!, นี่เรียกว่าพิมพ์?!",
    "ยังไม่พอ!, เร่งอีก!, อย่าอู้!, ได้แค่นี้?!",
    "นั่นแหละ! อย่าหยุด!, ดี! ต่อเลย!, ไฟลุกแล้ว! อีก!",
  ]
  @Published var yells = (defaults.stringArray(forKey: "yells")).flatMap { $0.count == 4 ? $0 : nil } ?? Prefs.defaultYells {
    didSet { defaults.set(yells, forKey: "yells") }
  }
  @Published var showCount = defaults.object(forKey: "showCount") as? Bool ?? true {
    didSet { defaults.set(showCount, forKey: "showCount") }
  }
  /// Saved skins are folders in ~/.keypet/skins holding pet.png and maybe pet-press.png.
  @Published var skins = Prefs.listSkins()
  /// The skin the active images came from; "" once they were changed by hand.
  @Published var skin = defaults.string(forKey: "skin") ?? "" {
    didSet { defaults.set(skin, forKey: "skin") }
  }

  static func listSkins() -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: skinsDir.path)) ?? [])
      .filter { !$0.hasPrefix(".") }.sorted()
  }

  /// Copies a saved skin's images into the active slots. A slot the skin lacks ends up empty.
  func use(_ name: String) {
    let fm = FileManager.default
    for slot in [Slot.idle, .press] {
      let dst = dir.appendingPathComponent(slot.rawValue)
      try? fm.removeItem(at: dst)
      try? fm.copyItem(at: skinsDir.appendingPathComponent(name).appendingPathComponent(slot.rawValue), to: dst)
      set(slot, Sprite(url: dst))
    }
    skin = name
  }

  /// Saves the active images as a skin, replacing one with the same name.
  func save(_ raw: String) {
    // The name becomes a folder: no path separators, no leading dot.
    let name = raw.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
    guard !name.isEmpty else { return }
    let fm = FileManager.default
    let d = skinsDir.appendingPathComponent(name)
    try? fm.removeItem(at: d)
    try? fm.createDirectory(at: d, withIntermediateDirectories: true)
    for slot in [Slot.idle, .press] {
      try? fm.copyItem(at: dir.appendingPathComponent(slot.rawValue), to: d.appendingPathComponent(slot.rawValue))
    }
    skins = Self.listSkins()
    skin = name
  }

  func delete(_ name: String) {
    try? FileManager.default.removeItem(at: skinsDir.appendingPathComponent(name))
    skins = Self.listSkins()
    if skin == name { skin = "" }
  }

  // ponytail: images are copied as-is under a fixed name; NSImage reads by content, so the .png name is only a label.
  func pick(_ slot: Slot) {
    let open = NSOpenPanel()
    open.allowedContentTypes = [.image]
    NSApp.activate(ignoringOtherApps: true)
    guard open.runModal() == .OK, let src = open.url, let img = Sprite(url: src) else { return }
    let dst = dir.appendingPathComponent(slot.rawValue)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: dst)
    try? FileManager.default.copyItem(at: src, to: dst)
    set(slot, img)
    skin = ""
  }

  func clear(_ slot: Slot) {
    try? FileManager.default.removeItem(at: dir.appendingPathComponent(slot.rawValue))
    set(slot, nil)
    skin = ""
  }

  private func set(_ slot: Slot, _ img: Sprite?) {
    if slot == .idle { idle = img } else { press = img }
  }
}

// Fresh install (no pet, no skin choice yet): seed the bundled pwee skin and make it the active pet.
if defaults.object(forKey: "skin") == nil,
   !FileManager.default.fileExists(atPath: dir.appendingPathComponent(Slot.idle.rawValue).path),
   let src = Bundle.main.resourceURL?.appendingPathComponent("skins/pwee") {
  let fm = FileManager.default, dst = skinsDir.appendingPathComponent("pwee")
  try? fm.createDirectory(at: skinsDir, withIntermediateDirectories: true)
  if !fm.fileExists(atPath: dst.path) { try? fm.copyItem(at: src, to: dst) }
  for s in [Slot.idle, .press] { try? fm.copyItem(at: dst.appendingPathComponent(s.rawValue), to: dir.appendingPathComponent(s.rawValue)) }
  defaults.set("pwee", forKey: "skin")
}
let counter = Counter()
let prefs = Prefs()
var tap: CFMachPort?

// Listen-only tap: needs Input Monitoring (System Settings > Privacy & Security), never Accessibility.
func startTap() -> Bool {
  let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
  guard let t = CGEvent.tapCreate(
    tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
    eventsOfInterest: mask,
    callback: { _, type, event, _ in
      if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      } else if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
        counter.hit()
      }
      return Unmanaged.passUnretained(event)
    }, userInfo: nil)
  else { return false }
  tap = t
  CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
  CGEvent.tapEnable(tap: t, enable: true)
  counter.listening = true
  return true
}

let ink = Color(red: 0.17, green: 0.12, blue: 0.09)

/// Default pet: a dango skewer, drawn to fill whatever frame it gets.
struct Dango: View {
  var pressed: Bool
  var body: some View {
    GeometryReader { g in
      let d = g.size.height / 3
      ZStack {
        Capsule().fill(Color(red: 0.72, green: 0.55, blue: 0.36)).frame(width: d / 6)
        VStack(spacing: -d * 0.13) {
          ball(Color(red: 0.96, green: 0.65, blue: 0.73), d)
          ball(Color(red: 1, green: 0.98, blue: 0.94), d).overlay(face(d))
          ball(Color(red: 0.62, green: 0.78, blue: 0.47), d)
        }
      }
      .frame(width: g.size.width, height: g.size.height)
    }
  }
  func ball(_ c: Color, _ d: CGFloat) -> some View {
    Circle().fill(c).overlay(Circle().stroke(ink, lineWidth: d / 12)).frame(width: d, height: d)
  }
  func face(_ d: CGFloat) -> some View {
    HStack(spacing: d / 4) {
      ForEach(0..<2, id: \.self) { _ in
        if pressed {
          Capsule().frame(width: d / 5, height: d / 15)
        } else {
          Circle().frame(width: d / 7.5, height: d / 7.5)
        }
      }
    }.foregroundStyle(ink)
  }
}

struct PetView: View {
  @ObservedObject var c: Counter
  @ObservedObject var p: Prefs
  /// What the boss shouts: nags when you stop, and pushes harder the slower you type.
  /// The line changes every 15 presses so it doesn't flicker.
  private var yell: String {
    let tier = !c.typing ? 0 : c.wpm < 40 ? 1 : c.wpm < 80 ? 2 : 3
    let lines = p.yells[tier].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return lines.isEmpty ? "" : lines[(c.count / 15) % lines.count]
  }
  @State private var frame = 0
  @State private var last = Date()
  @State private var hover = false
  private let tick = Timer.publish(every: 0.02, on: .main, in: .common).autoconnect()
  var body: some View {
    let on = c.pressed
    let squash = p.anim == .squash && on
    let pop = p.anim == .pop && on
    let boss = p.anim == .boss && on
    let tilt: Double = (c.count % 2 == 0 ? 1 : -1) * (boss ? 12 : p.anim == .shake && on ? 8 : 0)
    VStack(spacing: 6) {
      if p.anim == .boss {
        Text(yell)
          .font(.system(size: 13, weight: .black, design: .rounded))
          .foregroundStyle(.white)
          .padding(.horizontal, 10).padding(.vertical, 4)
          .background(RoundedRectangle(cornerRadius: 10).fill(Color.red))
          .scaleEffect(boss ? 1.15 : 1)
          .animation(.spring(response: 0.12, dampingFraction: 0.4), value: on)
      }
      pet.frame(width: p.size, height: p.size)
        .scaleEffect(
          x: squash ? 1.08 : pop || boss ? (boss ? 1.22 : 1.15) : 1,
          y: squash ? 0.88 : pop || boss ? (boss ? 1.22 : 1.15) : 1, anchor: .bottom)
        .offset(y: p.anim == .bounce && on ? -p.size * 0.12 : 0)
        .rotationEffect(.degrees(tilt), anchor: .bottom)
        .shadow(color: .red.opacity(boss ? 0.9 : 0), radius: 12)
        .animation(.spring(response: 0.15, dampingFraction: 0.5), value: on)
      if p.showCount {
        HStack(spacing: 4) {
          Text(c.count, format: .number)
          Text("KEYS").font(.system(size: 12, weight: .heavy, design: .rounded)).opacity(0.7)
        }
          .font(.system(size: 14, weight: .bold, design: .rounded)).monospacedDigit()
          .padding(.horizontal, 10).padding(.vertical, 3)
          .background(Capsule().fill(.black.opacity(0.65))).foregroundStyle(.white)
      }
      if p.showCount {
        // Under 40 WPM is slow, 40 to 79 is normal, 80 and up is on fire.
        let (icon, tint): (String, Color) = c.wpm >= 80 ? ("🔥", .red) : c.wpm >= 40 ? ("🐇", .orange) : ("🐢", .green)
        Text("\(icon) \(c.wpm) WPM")
          .font(.system(size: 12, weight: .heavy, design: .rounded)).monospacedDigit()
          .foregroundStyle(tint)
          .padding(.horizontal, 8).padding(.vertical, 2)
          .background(Capsule().fill(.black.opacity(0.65)))
          .opacity(c.typing && c.wpm > 0 ? 1 : 0)
          .animation(.easeOut(duration: 0.2), value: c.typing)
      }
      if !c.listening {
        Text("เปิดสิทธิ์ Input Monitoring ก่อนนะ").font(.system(size: 10, weight: .semibold))
          .padding(4).background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.9)))
          .foregroundStyle(.black)
      }
    }
    .padding(8)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    // Visible resize controls for first-time users; scroll and pinch still work.
    .overlay(alignment: .topTrailing) {
      HStack(spacing: 2) {
        Button { host.grow(-20) } label: { Image(systemName: "minus") }
        Button { host.grow(20) } label: { Image(systemName: "plus") }
      }
      .buttonStyle(.plain)
      .font(.system(size: 12, weight: .heavy))
      .foregroundStyle(.white)
      .frame(width: 56, height: 24)
      .background(Capsule().fill(.black.opacity(0.65)))
      .help("ย่อ/ขยาย (หรือ scroll, pinch บนตัว pet)")
      .padding(4)
      .opacity(hover ? 1 : 0)
    }
    .onHover { hover = $0 }
    // Animated pets advance only while typing and hold their frame otherwise.
    .onReceive(tick) { now in
      guard c.typing, let s = p.idle, now.timeIntervalSince(last) >= s.delay else { return }
      frame += 1
      last = now
    }
  }
  @ViewBuilder var pet: some View {
    if let s = (c.pressed ? p.press : nil) ?? p.idle {
      Image(nsImage: s.frames[frame % s.frames.count]).resizable().scaledToFit()
    } else {
      Dango(pressed: c.pressed)
    }
  }
}

struct StatsSection: View {
  let count: Int  // re-renders, and so re-queries, on every press
  @AppStorage("statsRange") private var range = Stats.Range.day
  var body: some View {
    let rows = Stats.totals(range)
    Section("สถิติ") {
      Picker("ดู", selection: $range) {
        ForEach(Stats.Range.allCases) { Text($0.rawValue).tag($0) }
      }
      .pickerStyle(.segmented)
      LabeledContent(range == .day ? "วันนี้" : range == .week ? "สัปดาห์นี้" : "เดือนนี้",
                     value: (rows.last?.n ?? 0).formatted())
      if rows.isEmpty {
        Text("ยังไม่มีข้อมูล เริ่มนับตั้งแต่ตอนนี้").foregroundStyle(.secondary)
      } else {
        Chart(rows, id: \.label) {
          BarMark(x: .value("ช่วง", short($0.label)), y: .value("ครั้ง", $0.n))
        }
        .frame(height: 140)
      }
    }
  }
  /// "2026-12-02" -> "2/12", "2026-12" -> "12/26".
  func short(_ k: String) -> String {
    let p = k.split(separator: "-").map { String(Int($0) ?? 0) }
    return p.count == 3 ? "\(p[2])/\(p[1])" : "\(p[1])/\(p[0].suffix(2))"
  }
}

struct SettingsView: View {
  @ObservedObject var c: Counter
  @ObservedObject var p: Prefs
  @State private var skinName = ""
  var body: some View {
    HStack(alignment: .top, spacing: 0) {
      Form {
        Section("ชุดที่บันทึกไว้") {
          Picker("ชุด", selection: Binding(get: { p.skin }, set: { p.use($0) })) {
            if !p.skins.contains(p.skin) { Text("ยังไม่ได้บันทึก").tag(p.skin) }
            ForEach(p.skins, id: \.self) { Text($0).tag($0) }
          }
          HStack {
            TextField("ชื่อชุด", text: $skinName, prompt: Text(p.skin.isEmpty ? "ตั้งชื่อชุดนี้" : p.skin))
            Button("บันทึกชุดนี้") { p.save(skinName.isEmpty ? p.skin : skinName); skinName = "" }
              .disabled(skinName.isEmpty && p.skin.isEmpty)
            if p.skins.contains(p.skin) {
              Button("ลบชุด", role: .destructive) { p.delete(p.skin) }
            }
          }
        }
        Section("รูป") {
          row("ท่าปกติ", p.idle?.frames[0], .idle, fallback: "ดังโงะ (ค่าเริ่มต้น)")
          row("ท่าตอนกดคีย์", p.press?.frames[0], .press, fallback: "ใช้รูปท่าปกติ")
        }
        Section("แอนิเมชัน") {
          Picker("ท่าตอนกด", selection: $p.anim) {
            ForEach(Anim.allCases) { Text($0.label).tag($0) }
          }
          .pickerStyle(.segmented)
          LabeledContent("ขนาด") {
            Slider(value: $p.size, in: 50...220)
          }
          Toggle("แสดงตัวนับ", isOn: $p.showCount)
        }
        if p.anim == .boss {
          Section {
            ForEach(Array(["หยุดพิมพ์", "🐢 ช้า", "🐇 ปกติ", "🔥 เร็ว"].enumerated()), id: \.offset) { i, label in
              TextField(label, text: $p.yells[i])
            }
            Button("คืนค่าเดิม") { p.yells = Prefs.defaultYells }
              .disabled(p.yells == Prefs.defaultYells)
          } header: {
            Text("คำด่าโหมดโหด")
          } footer: {
            Text("คั่นแต่ละประโยคด้วยจุลภาค (,) ข้อความเปลี่ยนทุก 15 คีย์").font(.caption).foregroundStyle(.secondary)
          }
        }
        StatsSection(count: c.count)
        Section("ตัวนับ") {
          LabeledContent("กดไปแล้ว", value: c.count.formatted())
          Button("รีเซ็ตตัวนับ", role: .destructive) { c.reset() }
        }
      }
      .formStyle(.grouped)
      .frame(width: 420)

      VStack(spacing: 12) {
        Text("ตัวอย่าง").font(.headline)
        PetView(c: c, p: p)
          .frame(width: 240, height: 300)
          .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary))
        Button("ลองกด") { c.poke() }
          .keyboardShortcut(.space, modifiers: [])
      }
      .padding(20)
    }
  }

  func row(_ title: String, _ img: NSImage?, _ slot: Slot, fallback: String) -> some View {
    LabeledContent(title) {
      HStack {
        Group {
          if let img {
            Image(nsImage: img).resizable().scaledToFit()
          } else {
            Text(fallback).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
          }
        }
        .frame(width: 56, height: 56)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))
        VStack(alignment: .leading) {
          Button("เลือกรูป…") { p.pick(slot) }
          if img != nil { Button("ใช้ค่าเริ่มต้น") { p.clear(slot) } }
        }
      }
    }
  }
}

/// Drag moves the pet; a click without movement opens settings.
final class DragHost<V: View>: NSHostingView<V> {
  override var mouseDownCanMoveWindow: Bool { false }
  override func mouseDown(with event: NSEvent) {
    guard let window else { return }
    // The top-right corner holds the zoom buttons (PetView overlay): let SwiftUI handle those clicks.
    let pt = convert(event.locationInWindow, from: nil)
    if pt.x > bounds.width - 64 && (isFlipped ? pt.y < 32 : pt.y > bounds.height - 32) {
      return super.mouseDown(with: event)
    }
    let start = NSEvent.mouseLocation
    let origin = window.frame.origin
    var moved = false
    while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), e.type == .leftMouseDragged {
      let now = NSEvent.mouseLocation
      let dx = now.x - start.x, dy = now.y - start.y
      if moved || abs(dx) > 3 || abs(dy) > 3 {
        moved = true
        window.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy))
      }
    }
    if !moved { actions.settings() }
  }
  // Scroll or pinch on the pet resizes it, same range as the settings slider.
  func grow(_ by: Double) { prefs.size = min(220, max(50, prefs.size + by)) }
  override func scrollWheel(with e: NSEvent) { grow(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.5 : 4)) }
  override func magnify(with e: NSEvent) { grow(e.magnification * 120) }
}

let settingsWindow: NSWindow = {
  let w = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 700, height: 560),
    styleMask: [.titled, .closable], backing: .buffered, defer: true)
  w.title = "ตั้งค่า KeyPet"
  w.isReleasedWhenClosed = false
  w.contentView = NSHostingView(rootView: SettingsView(c: counter, p: prefs))
  w.center()
  return w
}()

final class Actions: NSObject {
  @objc func settings() {
    NSApp.activate(ignoringOtherApps: true)
    settingsWindow.makeKeyAndOrderFront(nil)
  }
  @objc func reset() { counter.reset() }
  @objc func quit() { NSApp.terminate(nil) }
}

// Clicking the Dock icon while running opens settings.
final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    actions.settings()
    return false
  }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate

let panel = NSPanel(
  contentRect: NSRect(x: 0, y: 0, width: 150, height: 170),
  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
panel.isOpaque = false
panel.backgroundColor = .clear
panel.hasShadow = false
panel.level = .floating
panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

let host = DragHost(rootView: PetView(c: counter, p: prefs))
let actions = Actions()
let menu = NSMenu()
for (title, sel) in [
  ("ตั้งค่า…", #selector(Actions.settings)),
  ("รีเซ็ตตัวนับ", #selector(Actions.reset)),
  ("ปิด KeyPet", #selector(Actions.quit)),
] {
  let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
  item.target = actions
  menu.addItem(item)
}
host.menu = menu

let mainMenu = NSMenu()
let appItem = NSMenuItem()
appItem.submenu = NSMenu()
for (title, sel, key) in [
  ("ตั้งค่า…", #selector(Actions.settings), ","),
  ("ปิด KeyPet", #selector(Actions.quit), "q"),
] {
  let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
  item.target = actions
  appItem.submenu?.addItem(item)
}
mainMenu.addItem(appItem)
app.mainMenu = mainMenu
panel.contentView = host

// The panel resizes around its top-right corner, so the −/+ buttons there stay under the cursor.
let resize = prefs.$size.sink { s in
  let old = panel.frame
  let w = max(s + 40, 180), h = s + 140
  panel.setFrame(NSRect(x: old.maxX - w, y: old.maxY - h, width: w, height: h), display: true)
}

if !panel.setFrameUsingName("KeyPet"), let s = NSScreen.main?.visibleFrame {
  panel.setFrameOrigin(NSPoint(x: s.maxX - 200, y: s.minY + 20))
}
panel.setFrameAutosaveName("KeyPet")
panel.orderFrontRegardless()

if !startTap() {
  CGRequestListenEventAccess()
  // Permission is granted outside the app; retry until it lands.
  Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { t in
    if startTap() { t.invalidate() }
  }
}

app.run()
