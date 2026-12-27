import SwiftUI
import AppKit

// ---------- the wing (three feathers from the logo, 100x100 box) ----------
struct Feather: Shape {
  let pts: [CGFloat]   // M x y, then (c1x c1y c2x c2y x y) * 4
  func path(in r: CGRect) -> Path {
    let s = min(r.width, r.height) / 100; var p = Path()
    func pt(_ i: Int) -> CGPoint { CGPoint(x: r.minX + pts[i] * s, y: r.minY + pts[i + 1] * s) }
    p.move(to: pt(0)); var i = 2
    while i + 5 < pts.count { p.addCurve(to: pt(i + 4), control1: pt(i), control2: pt(i + 2)); i += 6 }
    p.closeSubpath(); return p
  }
}
let FEATHERS: [[CGFloat]] = [
  [18,84, 20,60,28,44,50,35, 65,28,80,21,91,10, 90,30,78,45,57,51, 42,55,29,63,18,84],
  [27,83, 31,69,39,59,55,55, 65,52,75,50,85,43, 81,57,69,63,55,65, 44,66,35,71,27,83],
  [32,85, 37,77,45,73,57,72, 64,71,71,71,77,67, 73,77,65,81,55,81, 47,81,39,82,32,85]]

struct WingView: View {
  var spread: Double; var bank: Double; var color: Color
  var body: some View {
    ZStack {
      ForEach(0..<3, id: \.self) { i in
        Feather(pts: FEATHERS[i]).fill(color)
          .rotationEffect(.degrees(-Double(i + 1) * spread * 7 + bank * (i == 0 ? 1.3 : 1)), anchor: UnitPoint(x: 0.18, y: 0.84))
          .offset(y: -spread * 2.2 * (i == 0 ? 1.4 : i == 1 ? 1.0 : 0.6) * 0.3)
      }
    }
  }
}

// ---------- live state ----------
enum Phase: Equatable { case idle, pre, listening, ghost, asked, folded, landed }
@MainActor final class Live: ObservableObject {
  @Published var phase: Phase = .idle
  @Published var level: Double = 0
  @Published var bank: Double = 0
  @Published var ghost = ""; @Published var ghostKind = "question"; var ghostDetail = ""
  @Published var folded = ""
  @Published var listening = false; @Published var issue = ""      // issue: why Wingman does not hear everything
  @Published var attention = ""; @Published var recapError = ""
  @Published var micHint = ""; var micCanSwitch = false   // name of the Bluetooth microphone, empty = no hint
  @Published var startedAt: Date?
  @Published var cmdHeld = false
  @Published var nextQ = ""; @Published var nextReady = false
  var nextAnswer = ""; var nextSources: [Source] = []
  @Published var log: [(String, String)] = []
  @Published var brief: Brief?; @Published var showBrief = false; @Published var next = ""      // next: the meeting that comes while Wingman listens
  @Published var recap: Recap?; @Published var recapping = false
  @Published var started = ""
  @Published var showSettings = false; @Published var showToday = false
  @Published var profile = ""
  @Published var showContext = false; @Published var dropHover = false   // a calendar meeting has started and we are not listening
  let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  func spring(_ r: Double = 0.38, _ d: Double = 0.82) -> Animation { reduceMotion ? .easeOut(duration: 0.18) : .spring(response: r, dampingFraction: d) }
  func doBank(_ deg: Double) {
    guard !reduceMotion else { return }
    withAnimation(.spring(response: 0.22, dampingFraction: 0.5)) { bank = deg }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { self.bank = 0 } }
  }
}

struct RecapAction: Decodable, Hashable { let action: String; let due: String?; let draft: String }
struct OtherAction: Decodable, Hashable { let who: String; let action: String }
struct Recap: Decodable { let summary: [String]?; let decisions: [String]?; let my_actions: [RecapAction]?; let others_actions: [OtherAction]?; let questions_to_me: [String]?; let error: String? }

// ---------- small pieces ----------
let C1 = Color(red: 0.93, green: 0.95, blue: 0.97), C2 = Color(red: 0.78, green: 0.82, blue: 0.88), C3 = Color(red: 0.61, green: 0.65, blue: 0.72), C4 = Color(red: 0.51, green: 0.55, blue: 0.62)     // smallest contrast on the panel colours: 4.5
let BG_PILL = Color(red: 0.035, green: 0.047, blue: 0.071)     // #090C12
let BG_WELL = Color(red: 0.043, green: 0.059, blue: 0.090)     // #0B0F17
let BG_SHEET = Color(red: 0.059, green: 0.075, blue: 0.110)    // #0F131C (Verluna Dark Gallery Slate)
let BG_PANE = Color(red: 0.082, green: 0.106, blue: 0.157)     // #151B28
let BG_RAISED = Color(red: 0.110, green: 0.137, blue: 0.200)   // #1C2333
let BG_ACTIVE = Color(red: 0.141, green: 0.173, blue: 0.239)   // #242C3D
let LIVE = Color(red: 0.15, green: 0.65, blue: 0.27)
let WARN = Color(red: 0.95, green: 0.66, blue: 0.30)
struct Kbd: View { let k: String; var body: some View {
  Text(k).font(.system(size: 10.5, design: .monospaced)).foregroundColor(C2).padding(.horizontal, 5).padding(.vertical, 1)
    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.10))) } }
struct Hint: View { let k: String; let l: String; var act: (() -> Void)? = nil      // a key, and the same as a click
  var body: some View {
    let v = HStack(spacing: 5) { Kbd(k: k); Text(l).font(.system(size: 11.5)).foregroundColor(C3) }.contentShape(Rectangle())
    if let act { Button(action: act) { v }.buttonStyle(.plain).focusable(false) } else { v } } }
/// Start or stop listening: always the same button, in the window and in the pill.
struct ListenBtn: View { let on: Bool; var key = true; let act: () -> Void
  var body: some View {
    Button(action: act) {
      HStack(spacing: 6) {
        if on { RoundedRectangle(cornerRadius: 2).fill(C1).frame(width: 8, height: 8) } else { Circle().fill(LIVE).frame(width: 8, height: 8) }
        Text(on ? "Stop listening" : "Start listening").font(.system(size: 12, weight: .medium)).foregroundColor(C1); if key { Kbd(k: "⌘L") }
      }.padding(.horizontal, 10).padding(.vertical, 5).background(BG_ACTIVE).clipShape(RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
    }.buttonStyle(.plain).focusable(false).accessibilityLabel(on ? "Stop listening" : "Start listening") } }
struct IconBtn: View {
  let symbol: String; let key: String; var on = false; let cmd: Bool; let action: () -> Void
  @State var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: on ? symbol + ".fill" : symbol).font(.system(size: 13, weight: .regular)).foregroundColor(on ? LIVE : C2)
        .frame(width: 30, height: 30).background(hover ? BG_RAISED : .clear).clipShape(RoundedRectangle(cornerRadius: 8))
    }.buttonStyle(.plain).focusable(false).onHover { hover = $0 }
    .overlay(alignment: .bottom) { if cmd { Kbd(k: key).background(BG_PILL).offset(y: 22).transition(.opacity) } }
  }
}

// ---------- the island ----------
struct IslandView: View {
  @ObservedObject var m: Model; @ObservedObject var live: Live
  var onNext: () -> Void = {}; var onFeedback: (Bool) -> Void = { _ in }
  var onSay: (BriefQ) -> Void = { _ in }; var onCopyText: (String) -> Void = { _ in }
  var settings: SettingsModel = SettingsModel()
  var conns: ConnectionsModel = ConnectionsModel(); var profileList: [(String, String)] = []
  var ctx: ContextModel = ContextModel(); var onDropFiles: ([URL]) -> Void = { _ in }; var onCloseContext: () -> Void = {}
  var onMicSwitch: () -> Void = {}; var onMicKeep: () -> Void = {}; var onMicNever: () -> Void = {}
  var act: (String) -> Void = { _ in }
  @FocusState var focused: Bool
  @State var vote: Int = 0
  var sheetOpen: Bool { live.phase == .asked || (live.phase == .idle && !m.question.isEmpty) || m.manual }
  var homeOpen: Bool { live.phase == .idle && m.manual && m.answer.isEmpty && !m.busy && m.sources.isEmpty }     // nothing asked yet
  var title: String {
    switch live.phase {
    case .idle: return "Wingman"
    case .pre: return live.started.isEmpty ? "Next · " + (live.brief?.title ?? "meeting") : "Started · " + live.started
    case .listening, .ghost: return live.listening || live.issue.isEmpty ? "Listening" : "Not listening"
    case .asked: return m.asked ? "You were asked" : "Wingman"
    case .folded: return live.folded
    case .landed: return "Landed"
    }
  }
  var body: some View {
    VStack(spacing: 8) {
      pill
      if live.showContext { ContextView(c: ctx, close: onCloseContext).transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top))) }
      else if live.showToday { TodayView(t: TodayModel.shared).transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top))) }
      else if live.showSettings { SettingsView(s: settings, conn: conns, profiles: profileList).transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top))) }
      else if live.showBrief, let b = live.brief { BriefView(listening: live.listening, b: b, onSay: onSay, onCopy: onCopyText).transition(live.reduceMotion ? .opacity : .asymmetric(
          insertion: .scale(scale: 0.97, anchor: .top).combined(with: .opacity).combined(with: .offset(y: -6)), removal: .opacity)) }
      else if homeOpen { home.transition(.opacity) }
      else if sheetOpen { sheet.transition(live.reduceMotion ? .opacity : .asymmetric(
          insertion: .scale(scale: 0.96, anchor: .top).combined(with: .opacity).combined(with: .offset(y: -6)),
          removal: .scale(scale: 0.98, anchor: .top).combined(with: .opacity))) }
      if !live.micHint.isEmpty && !sheetOpen && [.listening, .ghost, .folded].contains(live.phase) {
        MicHintView(name: live.micHint, canSwitch: live.micCanSwitch, onSwitch: onMicSwitch, onKeep: onMicKeep, onNever: onMicNever).transition(.opacity) }
      if live.phase == .landed { summary.transition(.move(edge: .bottom).combined(with: .opacity)) }
      Spacer(minLength: 0)
    }
    .frame(width: 880, height: 700, alignment: .top)
    .animation(live.spring(0.42, 0.8), value: live.showBrief)
    .animation(live.spring(0.42, 0.8), value: live.showSettings)
    .animation(live.spring(0.42, 0.8), value: live.showToday)
    .animation(live.spring(0.42, 0.8), value: live.showContext)
    .onDrop(of: [.fileURL], isTargeted: $live.dropHover) { providers in
      var urls: [URL] = []; let g = DispatchGroup()
      for p in providers { g.enter(); _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { urls.append(u) }; g.leave() } }
      g.notify(queue: .main) { if !urls.isEmpty { onDropFiles(urls) } }
      return true
    }
    .animation(live.spring(0.42, 0.8), value: sheetOpen)
    .animation(live.spring(), value: live.phase)
    .animation(live.spring(), value: live.micHint)
  }

  var pill: some View {
    HStack(spacing: 12) {
      WingView(spread: live.phase == .idle || live.phase == .landed ? 0 : 0.15 + live.level * 0.85, bank: live.bank, color: C1)
        .frame(width: 26, height: 26).animation(live.reduceMotion ? nil : .interpolatingSpring(stiffness: 170, damping: 14), value: live.level)
      if live.dropHover { Text("Drop to add context").font(.system(size: 13.5, weight: .medium)).foregroundColor(LIVE) } else {
      Text(title).font(.system(size: 13.5, weight: .medium)).foregroundColor(m.asked && live.phase == .asked ? LIVE : C1).lineLimit(1).truncationMode(.tail).frame(maxWidth: 360, alignment: .leading).fixedSize(horizontal: title.count < 44, vertical: false) }
      if live.phase == .pre, live.started.isEmpty, let d = live.brief?.startDate {
        TimelineView(.periodic(from: .now, by: 20)) { ctx in
          let mins = Int(d.timeIntervalSince(ctx.date) / 60)
          Text(mins > 0 ? "in \(mins) min" : "now").font(.system(size: 12.5)).foregroundColor(C3) }
        Text("● brief ready").font(.system(size: 12.5)).foregroundColor(LIVE)
      }
      if live.phase != .idle && live.phase != .landed && live.phase != .pre {
        Circle().fill(live.issue.isEmpty ? LIVE : WARN).frame(width: 7, height: 7)
        if live.issue.isEmpty && !live.next.isEmpty && live.phase == .listening { Text(live.next).font(.system(size: 12.5, weight: .medium)).foregroundColor(C1).lineLimit(1).frame(maxWidth: 260).fixedSize() }
        if !live.issue.isEmpty { Text(live.issue).font(.system(size: 12.5, weight: .medium)).foregroundColor(WARN).lineLimit(1) }
        if let s = live.startedAt {
          TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let t = Int(ctx.date.timeIntervalSince(s)); Text(String(format: "%02d:%02d", t / 60, t % 60))
              .font(.system(size: 12, design: .monospaced)).monospacedDigit().foregroundColor(C3).frame(width: 42, alignment: .leading)
          }
        }
      }
      if live.phase == .idle && live.listening { Circle().fill(live.issue.isEmpty ? LIVE : WARN).frame(width: 7, height: 7) }      // the question field is open while Wingman listens
      if live.phase == .ghost {
        (Text(live.ghostKind == "question" ? "Question: " : "Topic: ").foregroundColor(C2) + Text(live.ghostKind == "question" ? "“\(live.ghost)”" : live.ghost).foregroundColor(C1).fontWeight(.medium))
          .font(.system(size: 13)).lineLimit(1).truncationMode(.tail).frame(maxWidth: 460, alignment: .leading)
          .transition(.asymmetric(insertion: .offset(x: -10).combined(with: .opacity), removal: .opacity))
      }
      if live.phase == .idle && sheetOpen {
        TextField("", text: $m.question)
          .overlay(alignment: .leading) { if m.question.isEmpty { Text("Ask… e.g. what did we decide about X?").font(.system(size: 13)).foregroundColor(C3).allowsHitTesting(false) } }      // macOS makes its own placeholder too dark to read
          .textFieldStyle(.plain).foregroundColor(C1).font(.system(size: 13)).focused($focused).frame(width: 420)
          .onSubmit { m.asked = false; m.ask() }
      }
      if !live.profile.isEmpty && live.phase != .idle {
        Text(live.profile.uppercased()).font(.system(size: 9.5, weight: .semibold)).kerning(1.2).foregroundColor(C3)
          .padding(.horizontal, 6).padding(.vertical, 2).overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.10)))
      }
      hints.fixedSize()
    }
    .padding(.horizontal, 14).frame(height: 44).fixedSize()
    .background(Capsule().fill(BG_PILL)).overlay(Capsule().stroke(live.dropHover ? LIVE.opacity(0.7) : Color.white.opacity(0.10), style: StrokeStyle(lineWidth: live.dropHover ? 1.5 : 1, dash: live.dropHover ? [5, 4] : [])))
    .onAppear { focused = true }
  }

  @ViewBuilder var hints: some View {
    switch live.phase {
    case .idle: if sheetOpen { HStack(spacing: 10) { if !homeOpen { ListenBtn(on: live.listening) { act("listen") } }; Hint(k: "esc", l: "close") { act("esc") } } } else { Hint(k: "⌥Space", l: "open") { act("hotkey") } }
    case .pre: if !live.started.isEmpty { HStack(spacing: 10) { Hint(k: "⌥Space", l: "listen") { act("hotkey") }; Button(action: { act("esc") }) { Text("Not now").font(.system(size: 11.5)).foregroundColor(C3).contentShape(Rectangle()) }.buttonStyle(.plain).focusable(false) } }
               else if live.showBrief { HStack(spacing: 10) { Hint(k: "⌥Space", l: "ask") { act("hotkey") }; if live.listening { ListenBtn(on: true) { act("listen") } } else { Hint(k: "↩", l: "start listening") { act("listen") } }; Hint(k: "esc", l: "close") { act("esc") } } } else { Hint(k: "⌥Space", l: "brief") { act("hotkey") } }
    case .listening: HStack(spacing: 10) { Hint(k: "⌥Space", l: "ask") { act("hotkey") }; ListenBtn(on: live.listening, key: false) { act("listen") } }
    case .ghost: Hint(k: "⌥Space", l: live.ghostKind == "question" ? "take it" : "open") { act("hotkey") }
    case .asked: HStack(spacing: 10) { Hint(k: "esc", l: "close") { act("esc") }; Hint(k: "⌘", l: "shortcuts") }
    case .folded: Hint(k: "⌥Space", l: "expand") { act("hotkey") }
    case .landed: if live.listening { ListenBtn(on: true, key: false) { act("listen") } }      // an old recap is open while Wingman listens
    }
  }

  // Nothing asked yet: what Wingman can do, so that nobody needs the menu bar icon.
  func tile(_ symbol: String, _ t: String, _ sub: String, _ key: String, main: Bool = false, _ a: String) -> some View {
    Button(action: { act(a) }) {
      HStack(spacing: 12) {
        Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundColor(main ? LIVE : C2).frame(width: 24)
        VStack(alignment: .leading, spacing: 2) { Text(t).font(.system(size: 13.5, weight: .medium)).foregroundColor(C1); Text(sub).font(.system(size: 11.5)).foregroundColor(C3).lineLimit(1) }
        Spacer(minLength: 6); Kbd(k: key)
      }.padding(.horizontal, 14).frame(maxWidth: .infinity).frame(height: 58).background(main ? BG_ACTIVE : BG_PANE).clipShape(RoundedRectangle(cornerRadius: 11)).contentShape(Rectangle())
    }.buttonStyle(.plain).focusable(false)
  }
  var home: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        tile(live.listening ? "stop.circle" : "waveform", live.listening ? "Stop listening" : "Start listening", live.listening ? "Then you get the recap" : "Live help in a meeting", "⌘L", main: true, "listen")
        tile("calendar", "Today", "Briefs and actions", "⌘T", "today")
        tile("gearshape", "Settings", "Accounts, microphone", "⌘,", "settings")
      }
      if !live.attention.isEmpty {
        Button(action: { act("connections") }) { HStack(spacing: 8) { Image(systemName: "exclamationmark.triangle").foregroundColor(WARN); Text(live.attention).foregroundColor(C1).lineLimit(1); Spacer(); Text("Open").foregroundColor(C2) }
          .font(.system(size: 12.5)).padding(.horizontal, 14).padding(.vertical, 9).background(BG_PANE).clipShape(RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle()) }.buttonStyle(.plain).focusable(false)
      }
      Text("Type a question and press ↩. Drop a file on this window to use it in a meeting.").font(.system(size: 12)).foregroundColor(C3).padding(.horizontal, 4)
    }
    .padding(12).frame(width: 780).background(RoundedRectangle(cornerRadius: 18).fill(BG_SHEET)).overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.08)))
  }

  // "Say it" answers start with one short line, the fact itself: large, so that I can start to speak at once.
  var fact: (head: String?, rest: String) {
    let a = m.answer
    if a.isEmpty { return (nil, m.busy ? "…" : "") }
    guard m.depth == "say" else { return (nil, a) }
    let p = a.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
    guard p[0].count <= 70, p.count == 2 || m.busy else { return (nil, a) }
    return (p[0], p.count == 2 ? p[1].trimmingCharacters(in: .whitespacesAndNewlines) : "")
  }

  /// The cards (6, or 9 in the high window) beside the answer: the sources that the answer names, [S7] too, come before the others.
  var cards: [(Int, Source)] {
    let n = sheetH > 330 ? 9 : 6
    let all = Array(m.sources.enumerated()).map { ($0.offset, $0.element) }; if m.busy || all.count <= n { return Array(all.prefix(n)) }
    let named = all.filter { m.answer.contains("S\($0.0 + 1)]") || m.answer.contains("S\($0.0 + 1),") }, rest = all.filter { x in !named.contains { $0.0 == x.0 } }
    return (named + rest).prefix(n).sorted { $0.0 < $1.0 }
  }
  /// A long answer gets a higher window. What is still below the edge fades out, so it is clear that you can scroll.
  var sheetH: CGFloat { m.answer.count > 420 ? 500 : 330 }
  var fades: Bool { m.answer.count > 850 || m.answer.filter { $0 == "\n" }.count > 14 }
  var sheet: some View {
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 7) {
        Text("SOURCES").font(.system(size: 10, weight: .semibold)).kerning(1.4).foregroundColor(C4)
        ForEach(cards, id: \.1.id) { i, s in
          Button(action: { if let u = s.url, let url = URL(string: u) { NSWorkspace.shared.open(url) } }) {
            VStack(alignment: .leading, spacing: 2) {
              Text("S\(i + 1) · \(s.source.uppercased()) · \(s.date)").font(.system(size: 9.5, weight: .semibold)).kerning(1.0).foregroundColor(C4)
              Text(s.title).font(.system(size: 12)).foregroundColor(C1).lineLimit(2).multilineTextAlignment(.leading)
            }.padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
             .background(BG_PANE).clipShape(RoundedRectangle(cornerRadius: 9))
          }.buttonStyle(.plain).focusable(false)
          .transition(.offset(y: 8).combined(with: .opacity))
        }
        Spacer(minLength: 0)
      }.frame(width: 240, height: sheetH, alignment: .topLeading).clipped()
      VStack(alignment: .leading, spacing: 0) {
        Text(m.question.isEmpty ? " " : "“\(m.question)”").font(.system(size: 12)).foregroundColor(C3).lineLimit(2).padding(.bottom, 8)
        ScrollView {
          if let f = fact.head { Text(f).font(.system(size: 25, weight: .semibold)).foregroundColor(C1).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading).padding(.bottom, 8) }
          Text((try? AttributedString(markdown: fact.rest, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(fact.rest))
            .font(.system(size: 15.5)).foregroundColor(C1).lineSpacing(3.5).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: fades ? 0.88 : 1), .init(color: fades ? .clear : .black, location: 1)], startPoint: .top, endPoint: .bottom))
        if !live.nextQ.isEmpty {
          Group {
            HStack(spacing: 8) {
              Text("↳").foregroundColor(C4); Text(live.nextQ).foregroundColor(C2).lineLimit(1)
              if live.nextReady { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundColor(LIVE) }
              else { ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 12, height: 12) }
              Kbd(k: "⇥")
            }.font(.system(size: 12.5)).padding(.horizontal, 10).padding(.vertical, 6).background(BG_RAISED).clipShape(RoundedRectangle(cornerRadius: 9))
          }.contentShape(Rectangle()).onTapGesture { if live.nextReady { onNext() } }
          .padding(.vertical, 10).transition(.offset(y: 4).combined(with: .opacity))
        }
        HStack(spacing: 6) {
          HStack(spacing: 2) {
            ForEach([("brief", "Brief", "⌘1"), ("say", "Say it", "⌘2"), ("deep", "Deep", "⌘3")], id: \.0) { d in
              Button(action: { m.depth = d.0; m.ask() }) {
                Text(d.1).font(.system(size: 12, weight: .medium)).foregroundColor(m.depth == d.0 ? C1 : C3)
                  .padding(.horizontal, 11).padding(.vertical, 5)
                  .background(m.depth == d.0 ? BG_ACTIVE : .clear).clipShape(RoundedRectangle(cornerRadius: 7))
              }.buttonStyle(.plain).focusable(false)
              .overlay(alignment: .bottom) { if live.cmdHeld { Kbd(k: d.2).background(BG_PILL).offset(y: 22) } }
            }
          }.padding(3).background(BG_WELL).clipShape(RoundedRectangle(cornerRadius: 9))
          Spacer()
          IconBtn(symbol: "doc.on.doc", key: "⌘C", cmd: live.cmdHeld) { m.copy() }
          IconBtn(symbol: "hand.thumbsup", key: "⌘↑", on: vote == 1, cmd: live.cmdHeld) { vote = 1; onFeedback(true) }
          IconBtn(symbol: "hand.thumbsdown", key: "⌘↓", on: vote == -1, cmd: live.cmdHeld) { vote = -1; onFeedback(false) }
        }
        Text(m.status).font(.system(size: 10.5, design: .monospaced)).foregroundColor(C4).padding(.top, 8)
      }
      .padding(.horizontal, 16).padding(.vertical, 14).frame(width: 500, height: sheetH, alignment: .topLeading)
      .background(BG_PANE).clipShape(RoundedRectangle(cornerRadius: 11))
    }
    .padding(12).frame(width: 780, height: sheetH + 24)
    .background(RoundedRectangle(cornerRadius: 18).fill(BG_SHEET))
    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.08)))
    .onChange(of: m.question) { _ in vote = 0 }
  }

  var summary: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("Meeting ended").font(.system(size: 16, weight: .medium)).foregroundColor(C1)
        if live.recapping { ProgressView().controlSize(.small).scaleEffect(0.6); Text("writing the recap…").font(.system(size: 12)).foregroundColor(C3) }
        Spacer(); Hint(k: "esc", l: "close") { act("esc") }
      }.padding(.bottom, 10)
      if !live.recapError.isEmpty {
        HStack(alignment: .top, spacing: 10) {
          VStack(alignment: .leading, spacing: 3) { Text("There is no recap yet. The transcript is saved.").foregroundColor(C1); Text(live.recapError).foregroundColor(C3).lineLimit(3) }.font(.system(size: 13))
          Spacer(); Button(action: { act("recap") }) { Text("Try again").font(.system(size: 12, weight: .medium)).foregroundColor(C1).padding(.horizontal, 10).padding(.vertical, 5).background(BG_ACTIVE).clipShape(RoundedRectangle(cornerRadius: 8)) }.buttonStyle(.plain).focusable(false)
        }
      }
      ViewThatFits(in: .vertical) { recapBody; ScrollView { recapBody } }
      if live.recap != nil && !live.recapping { HStack { Text("Saved. You find it again in Today.").font(.system(size: 11.5)).foregroundColor(C4); Spacer(); Hint(k: "⌘T", l: "Today") { act("today") } }.padding(.top, 12) }
    }
    .padding(18).frame(width: 660, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 18).fill(BG_SHEET))
    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.08)))
  }
  var recapBody: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let r = live.recap {
        if let s = r.summary, !s.isEmpty { section("In short"); ForEach(s.prefix(4), id: \.self) { row(Text($0).foregroundColor(C2)) } }
        else if (r.decisions ?? []).isEmpty && (r.my_actions ?? []).isEmpty && (r.others_actions ?? []).isEmpty { Text("Nothing was heard, so there is no recap.").font(.system(size: 13)).foregroundColor(C2) }
      }
      if let r = live.recap {
        if let d = r.decisions, !d.isEmpty { section("Decisions"); ForEach(d.prefix(4), id: \.self) { row(Text($0).foregroundColor(C2)) } }
        if let a = r.my_actions, !a.isEmpty {
          section("Your actions")
          ForEach(a.prefix(4), id: \.self) { x in
            HStack(alignment: .top) {
              VStack(alignment: .leading, spacing: 2) { Text(x.action).foregroundColor(C1); if let due = x.due, !due.isEmpty { Text(due).font(.system(size: 11.5)).foregroundColor(C3) } }
              Spacer()
              Button("Copy draft") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(x.draft, forType: .string) }
                .buttonStyle(.plain).focusable(false).font(.system(size: 11.5)).foregroundColor(C2).padding(.horizontal, 8).padding(.vertical, 3)
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.10)))
            }.font(.system(size: 13)).padding(.vertical, 7).overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1) }
          }
        }
        if let o = r.others_actions, !o.isEmpty { section("Others"); ForEach(o.prefix(4), id: \.self) { x in row(Text(x.who + " ").foregroundColor(C1).fontWeight(.medium) + Text(x.action).foregroundColor(C3)) } }
      }
      if !live.log.isEmpty { section("Asked to you"); ForEach(Array(live.log.suffix(4).enumerated()), id: \.offset) { _, e in row(Text("“\(e.0)”").foregroundColor(C2)) } }
    }
  }
  func section(_ t: String) -> some View { Text(t.uppercased()).font(.system(size: 10, weight: .semibold)).kerning(1.4).foregroundColor(C4).padding(.top, 10).padding(.bottom, 4) }
  func row(_ t: Text) -> some View { t.font(.system(size: 13)).lineLimit(2).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.05)).frame(height: 1) } }
}
