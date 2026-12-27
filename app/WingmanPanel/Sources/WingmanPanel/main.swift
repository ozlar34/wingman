import AppKit
import SwiftUI
import FluidAudio
import Carbon.HIToolbox

struct Source: Identifiable, Decodable { let n: Int; let source: String; let title: String; let date: String; let url: String?; var id: String { "\(n)-\(title)" } }
struct Footer: Decodable { let t_first_word_s: Double?; let t_total_s: Double? }
struct Head: Decodable { let sources: [Source] }

@MainActor final class Model: ObservableObject {
  @Published var question = ""; @Published var answer = ""; @Published var sources: [Source] = []
  @Published var status = ""; @Published var busy = false; @Published var depth = "brief"
  @Published var asked = false; @Published var manual = false
  var live = false; var task: Task<Void, Never>?; var onDone: (() -> Void)?; var lastFirstWord: Double = 0
  var port = ProcessInfo.processInfo.environment["WINGMAN_PORT"] ?? "8787"
  func copy() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(answer, forType: .string); status = "copied" }
  func show(_ q: String, _ a: String, _ s: [Source]) { task?.cancel(); question = q; answer = a; busy = false; withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { sources = Array(s.prefix(30)) }; status = "prefetched · instant" }
  func ask() {
    let q = question.trimmingCharacters(in: .whitespaces); guard !q.isEmpty else { return }
    task?.cancel(); answer = ""; busy = true; status = "searching…"; let t0 = CACurrentMediaTime()
    withAnimation(.easeOut(duration: 0.12)) { sources = [] }
    task = Task {
      var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/ask")!); req.httpMethod = "POST"
      req.setValue("application/json", forHTTPHeaderField: "Content-Type"); req.timeoutInterval = 120
      req.httpBody = try? JSONSerialization.data(withJSONObject: ["q": q, "depth": depth, "live": live])
      do {
        let (bytes, _) = try await URLSession.shared.bytes(for: req)
        var buf = Data(); var head = Data(); var mode = 0  // 0 before header, 1 in header, 2 text, 3 footer
        var footer = Data(); var firstAt: Double?
        for try await b in bytes {
          if Task.isCancelled { return }
          if b == 0x1d { mode = (mode == 1) ? 2 : 1
            if mode == 2, let h = try? JSONDecoder().decode(Head.self, from: head) {
              status = String(format: "sources %.1fs", CACurrentMediaTime() - t0)
              for (i, s) in h.sources.prefix(30).enumerated() {
                if i > 0 && i < 6 { try? await Task.sleep(nanoseconds: 70_000_000) }      // the cards come one by one; the rest must not hold up the answer
                withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) { sources.append(s) } } }
            continue }
          if b == 0x1e { mode = 3; continue }
          switch mode { case 1: head.append(b); case 3: footer.append(b)
          default:
            buf.append(b)
            if let s = String(data: buf, encoding: .utf8) {
              if firstAt == nil && !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { firstAt = CACurrentMediaTime() - t0 }
              answer += s; buf.removeAll()
              if answer.hasPrefix("- ") { answer = "• " + answer.dropFirst(2) }
              answer = answer.replacingOccurrences(of: "\n- ", with: "\n• ") } }
        }
        answer = answer.trimmingCharacters(in: .whitespacesAndNewlines); busy = false
        let f = try? JSONDecoder().decode(Footer.self, from: footer)
        lastFirstWord = firstAt ?? f?.t_first_word_s ?? 0
        status = String(format: "sources · first words %.1fs · total %.1fs", firstAt ?? f?.t_first_word_s ?? 0, CACurrentMediaTime() - t0)
        onDone?()
      } catch { if !Task.isCancelled { busy = false; if answer.isEmpty { answer = "No answer: Wingman's service on this Mac does not reply. Wait a minute and ask again." } else { answer += "\n\n(The answer stopped here: the connection to Wingman's service was lost.)" }; status = "service not reachable on 127.0.0.1:\(port)" } }
    }
  }
}

final class KeyPanel: NSPanel { override var canBecomeKey: Bool { true } }

// dev/demo only: a neutral "video call" backdrop so recordings never show anything else on screen
struct DemoBackdrop: View {
  let names = ["Maya Chen", "Alex Romero", "Jon Park", "Sam Iyer", "Lea Weber", "You"]
  var body: some View {
    GeometryReader { g in
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
        ForEach(names, id: \.self) { n in
          ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 12).fill(Color(white: n == "Maya Chen" ? 0.11 : 0.075))
            Text(n).font(.system(size: 14)).foregroundColor(Color(white: 0.55)).padding(12)
          }.frame(height: (g.size.height - 260) / 2)
        }
      }.padding(.horizontal, 60).padding(.top, 230)
    }.background(Color(red: 0.03, green: 0.035, blue: 0.04))
  }
}

@MainActor final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
  let m = Model(); let live = Live(); let settings = SettingsModel(); let ctx = ContextModel(); let conns = ConnectionsModel(); var panel: KeyPanel!; var hk: EventHotKeyRef?; var hotkeyLabel = "none"
  var statusItem: NSStatusItem!
  let healthItem = NSMenuItem(title: "Ask service: checking…", action: nil, keyEquivalent: "")
  let attentionItem = NSMenuItem(title: "Connections: checking…", action: #selector(App.menuSettings), keyEquivalent: "")
  var attention: [String: [String]] = [:]
  let listener = Listener()
  let listenItem = NSMenuItem(title: "Start listening", action: nil, keyEquivalent: "")
  let listenStatus = NSMenuItem(title: "Listen: idle", action: nil, keyEquivalent: "")
  let userName: String = (ListenConfig.load().user_name ?? "").lowercased()
  var meetingSize = 0; var lastTrigger = Date.distantPast; var lastQuestionAt = Date.distantPast; var ghostTimer: Timer?

  // ----- window -----
  var screenChoice: String { get { prefs.string(forKey: "screen") ?? "mouse" } set { prefs.set(newValue, forKey: "screen") } }
  func targetScreen() -> NSScreen {
    if screenChoice != "mouse", let s = NSScreen.screens.first(where: { $0.localizedName == screenChoice }) { return s }
    let p = NSEvent.mouseLocation
    return NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens[0]
  }
  func place() { let f = targetScreen().visibleFrame; panel.setFrameOrigin(NSPoint(x: f.midX - 440, y: f.maxY - 700 - 6)) }
  func surface(key: Bool) {
    if !panel.isVisible { place(); panel.alphaValue = 1 }
    if key { panel.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) } else { panel.orderFrontRegardless() }
  }
  func hideIfIdle() { if live.phase == .idle { panel.orderOut(nil) } }

  func applicationDidFinishLaunching(_ n: Notification) {
    let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 880, height: 700), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.level = .statusBar
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    p.sharingType = ProcessInfo.processInfo.environment["WINGMAN_ALLOW_CAPTURE"] == "1" ? .readOnly : .none
    p.hidesOnDeactivate = false
    p.contentView = NSHostingView(rootView: IslandView(m: m, live: live, onNext: { [weak self] in self?.askNext() }, onFeedback: { [weak self] up in self?.feedback(up) },
      onSay: { [weak self] q in self?.sayPrepared(q) }, onCopyText: { t in NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string) }, settings: settings, conns: conns, profileList: (ListenConfig.load().profiles ?? []).map { ($0.name, String($0.port)) }, ctx: ctx, onDropFiles: { [weak self] u in self?.dropFiles(u) }, onCloseContext: { [weak self] in self?.closeContext() },
      onMicSwitch: { [weak self] in self?.live.micHint = ""; self?.listener.useMacMicrophone() }, onMicKeep: { [weak self] in self?.live.micHint = ""; self?.micHintDone = true },
      onMicNever: { [weak self] in self?.live.micHint = ""; prefs.set(true, forKey: "noMicHint") }, act: { [weak self] a in self?.act(a) }))
    panel = p
    m.onDone = { [weak self] in self?.afterAnswer(); if let s = self { s.event("answer", ["first_word_s": s.m.lastFirstWord, "kind": s.m.asked ? "asked" : (s.m.live ? "live" : "typed")]) } }
    NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in guard let self else { return e }; return self.key(e) }   // nil = used here, not passed on
    if !Listener.blocked { registerHotKey() }   // a test copy must not take ⌥Space from the real app
    setupStatusItem()
    Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in MainActor.assumeIsolated { self.dropOldPill(); self.refreshMeeting(); self.refreshBrief() } }; refreshMeeting(); refreshBrief()
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--feed"), i + 2 < args.count { listener.feed = (args[i + 1], args[i + 2]) }     // dev: Start uses these two sound files, never the microphone
    if args.contains("--listen") { toggleListen() }
    if let i = args.firstIndex(of: "--selftest-ask"), i + 1 < args.count {
      m.manual = true; surface(key: true); m.question = args[i + 1]; m.ask()
      DispatchQueue.main.asyncAfter(deadline: .now() + 12) { print("SELFTEST " + self.m.status + " · sources \(self.m.sources.count) · chars \(self.m.answer.count)"); fflush(stdout); NSApp.terminate(nil) }
    }
    if let i = args.firstIndex(of: "--selftest-asr"), i + 1 < args.count {   // dev: one sound file through the chosen speech model, no microphone
      let f = URL(fileURLWithPath: args[i + 1])
      Task {
        do {
          let s = try AudioConverter().resampleAudioFile(f), tr = listener.tr; try await tr.load(vocabFile: nil); let t0 = Date(); let (t, _) = try await tr.transcribe(s)
          print("ASR \(await tr.model.rawValue) \(Int(Date().timeIntervalSince(t0) * 1000)) ms · \(await tr.note) · \(t)")
        } catch { print("ASR failed: \(error)") }
        fflush(stdout); NSApp.terminate(nil)
      }
    }
    if let i = args.firstIndex(of: "--selftest-meeting"), i + 3 < args.count, let stop = Double(args[i + 3]) {   // dev: two sound files ("" = none) as a meeting, Stop after N seconds; no microphone
      listener.feed = (args[i + 1], args[i + 2])
      Task { await listener.start(); print("MEETING started \(listener.outPath)"); fflush(stdout)
        DispatchQueue.main.asyncAfter(deadline: .now() + stop) { self.listener.stop { f in print("MEETING written \(f)"); fflush(stdout); NSApp.terminate(nil) } } }
    }
    if let i = args.firstIndex(of: "--demo-phase"), i + 1 < args.count { demo(args[i + 1]) }
    if args.contains("--demo-tour") { tour() }
    if let i = args.firstIndex(of: "--demo-keys"), i + 1 < args.count { demoKeys(args[i + 1]) }
    if let i = args.firstIndex(of: "--demo-drop"), i + 1 < args.count {
      dropFiles([URL(fileURLWithPath: args[i + 1])])
      if let j = args.firstIndex(of: "--demo-note"), j + 1 < args.count {
        let note = args[j + 1]
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if let p = self.ctx.meetings.first(where: { $0.title.contains(ProcessInfo.processInfo.environment["WINGMAN_DEMO_MATCH"] ?? "~") }) { self.ctx.pick = p }; self.ctx.note = note; self.ctx.add() } }
    }
  }

  // ----- keys -----
  func key(_ e: NSEvent) -> NSEvent? {
    if e.type == .flagsChanged { let c = e.modifierFlags.contains(.command); if c != live.cmdHeld { withAnimation(.easeOut(duration: 0.12)) { live.cmdHeld = c } }; return e }
    let cmd = e.modifierFlags.contains(.command)
    switch Int(e.keyCode) {
    case kVK_Escape: escape(); return nil
    case kVK_ANSI_L where cmd: act("listen"); return nil
    case kVK_ANSI_T where cmd: act("today"); return nil
    case kVK_Return where live.showBrief: withAnimation(live.spring()) { live.showBrief = false }; if !listener.active { toggleListen() }; return nil
    case kVK_Tab where !live.nextQ.isEmpty && sheetOpen: askNext(); return nil
    case kVK_ANSI_Comma where cmd: closeOverlays(); settings.startTab = "general"; menuSettings(); return nil
    case kVK_ANSI_1 where cmd && answerOpen: m.depth = "brief"; m.ask(); return nil
    case kVK_ANSI_2 where cmd && answerOpen: m.depth = "say"; m.ask(); return nil
    case kVK_ANSI_3 where cmd && answerOpen, kVK_ANSI_D where cmd && answerOpen: m.depth = "deep"; m.ask(); return nil
    case kVK_ANSI_C where cmd && sheetOpen && (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectedRange().length ?? 0 == 0: m.copy(); return nil
    case kVK_UpArrow where cmd && answerOpen && !m.answer.isEmpty: feedback(true); return nil
    case kVK_DownArrow where cmd && answerOpen && !m.answer.isEmpty: feedback(false); return nil
    default: return e
    }
  }
  /// What the keys do, also as a click: the window often shows without being the active one, and then macOS sends it no keys.
  func act(_ a: String) {
    switch a {
    case "listen": toggleListen()
    case "today": openToday()
    case "settings": closeOverlays(); settings.startTab = "general"; menuSettings()
    case "connections": closeOverlays(); settings.startTab = "connections"; menuSettings()
    case "hotkey": hotkey()
    case "esc": escape()
    case "recap": makeRecap(lastRecap, port: lastPort)
    default: break
    }
  }
  func escape() {
    if live.showContext { closeContext() }
    else if live.showToday { TodayModel.shared.making = []; withAnimation(live.spring()) { live.showToday = false }; settle() }
    else if live.showSettings { withAnimation(live.spring()) { live.showSettings = false }; rebuildListenMode(); settle() }
    else if live.phase == .landed { set(.idle); settle() }
    else if live.phase == .pre && !live.started.isEmpty { dismissedBriefs.insert(startedId); live.started = ""; set(.idle); settle() }
    else if live.phase == .pre { withAnimation(live.spring()) { live.showBrief = false }; if let id = live.brief?.event_id { dismissedBriefs.insert(id) }; set(.idle); settle() }
    else if live.showBrief { withAnimation(live.spring()) { live.showBrief = false }; if let id = live.brief?.event_id { dismissedBriefs.insert(id) }; settle() }
    else { close() }
  }
  /// After a view is closed: back to the listening pill, or away.
  /// The brief of another profile is closed: go back to the profile from before.
  func leaveOpened() { guard let o = opened, !listener.active, !live.showBrief else { return }; opened = nil; activate(o.before) }
  func settle() { leaveOpened(); if listener.active { set(.listening) } else if live.phase == .idle && !m.manual { hideIfIdle() } }
  /// A pill for a meeting that is long under way is only in the way. It cannot get Esc, because it is not the active window.
  var startedAt = Date.distantPast, startedId = ""
  func dropOldPill() {
    guard live.phase == .pre, !live.showBrief, !live.showToday, !live.showSettings, !live.showContext else { return }
    let old = !live.started.isEmpty ? -startedAt.timeIntervalSinceNow > 5 * 60 : (live.brief?.startDate?.timeIntervalSinceNow ?? 0) < -5 * 60
    if old { live.started = ""; set(.idle); hideIfIdle() }
  }
  var sheetOpen: Bool { live.phase == .asked || m.manual }
  // answer keys work only here; in Settings, Today and the file note the keys belong to the text field
  var answerOpen: Bool { sheetOpen && !m.question.isEmpty && !live.showSettings && !live.showToday && !live.showContext && !live.showBrief }
  // ----- context: files dropped on the pill / brief -----
  func dropFiles(_ urls: [URL]) {
    ctx.files = urls; ctx.note = ""; ctx.result = nil; ctx.done = false; ctx.error = ""; ctx.editing = false
    ctx.load(ports: profiles.isEmpty ? [m.port] : profiles.map { String($0.port) }, prefer: live.showBrief ? live.brief?.event_id : nil)
    live.showBrief = false; live.showSettings = false
    withAnimation(live.spring()) { live.showContext = true }; surface(key: true)
  }
  func closeContext() { withAnimation(live.spring()) { live.showContext = false }; refreshBrief(); settle() }
  func close() {
    m.manual = false; leaveOpened()
    if listener.active { set(.listening) } else { set(.idle); m.question = ""; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.hideIfIdle() } }
  }
  func set(_ p: Phase) { withAnimation(live.spring()) { live.phase = p } }

  // ----- hotkey: one key -----
  func openAsk() { m.manual = true; m.asked = false; m.question = ""; m.answer = ""; m.sources = []; surface(key: true) }
  func hotkey() {
    switch live.phase {
    case .pre where !live.started.isEmpty: live.started = ""; toggleListen()
    case .pre where !live.showBrief: withAnimation(live.spring()) { live.showBrief = true }; surface(key: true)
    case .pre: withAnimation(live.spring()) { live.showBrief = false; live.phase = .idle }; openAsk()      // the brief is open: the same key goes on to the question field
    case .idle:
      if let b = live.brief, !dismissedBriefs.contains(b.event_id ?? ""), !m.manual, briefIsCurrent {   // closed with Esc: from then on the key opens Ask
        set(.pre); withAnimation(live.spring()) { live.showBrief = true }; surface(key: true); return }
      if panel.isVisible && m.manual { close() } else { openAsk() }
    case .listening: m.manual = true; m.asked = false; m.question = ""; m.answer = ""; m.sources = []; set(.idle); surface(key: true)
    case .ghost: takeGhost()
    case .asked: surface(key: true)
    case .folded: set(.asked); surface(key: true)
    case .landed: m.manual = false; if listener.active { set(.listening) } else { set(.idle); hideIfIdle() }
    }
    let ps = NSScreen.screens.first(where: { NSMouseInRect(NSPoint(x: panel.frame.midX, y: panel.frame.maxY - 30), $0.frame, false) })
    if screenChoice == "mouse" && ps != targetScreen() { place() }
  }

  // ----- live -----
  // ----- profile router: the profile whose calendar has the current meeting wins; menu can pin one -----
  // WINGMAN_PORT pins one service (demo / dev): no profile routing, so nothing else can show up
  let profiles: [ProfileRef] = ProcessInfo.processInfo.environment["WINGMAN_PORT"] != nil ? [] : (ListenConfig.load().profiles ?? [])
  var profileChoice: String { get { prefs.string(forKey: "profile") ?? "auto" } set { prefs.set(newValue, forKey: "profile") } }
  func activate(_ name: String) {
    guard let p = profiles.first(where: { $0.name == name }), !listener.active else { return }
    if live.profile != p.name { live.profile = p.name; m.port = String(p.port); listener.profile = p; settings.port = String(p.port); live.brief = nil; refreshBrief() }
  }
  func routeProfile(completion: @escaping () -> Void = {}) {
    if live.showBrief, opened?.id == live.brief?.event_id, opened != nil { completion(); return }      // a brief from Today is open: stay in its profile
    if profileChoice != "auto" { activate(profileChoice); completion(); return }
    guard profiles.count > 1 else { if let p = profiles.first { activate(p.name) }; completion(); return }
    let g = DispatchGroup(); var hits: [(String, Date)] = []
    for p in profiles {
      g.enter()
      URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(p.port)/now")!) { d, _, _ in
        if let d, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let s = (j["start"] as? String).flatMap(parseISO) { DispatchQueue.main.async { hits.append((p.name, s)) } }
        g.leave()
      }.resume()
    }
    g.notify(queue: .main) {
      let now = Date(), started = hits.filter { $0.1 <= now }      // a running meeting comes before one that starts soon
      if let best = started.max(by: { $0.1 < $1.1 }) ?? hits.min(by: { $0.1 < $1.1 }) { self.activate(best.0) }
      else if self.live.profile.isEmpty, let p = self.profiles.first { self.activate(p.name) }
      completion()
    }
  }

  // auto-listen: "ask" (default) shows a "Started · ⌥Space listen" pill; "always" starts on its own; "never" does nothing
  var listenMode: String { prefs.string(forKey: "listenMode") ?? "ask" }
  var promptedFor: Set<String> = []
  func refreshMeeting() {
    routeProfile { self.refreshMeetingActive() }
  }
  func refreshMeetingActive() {
    let port = m.port
    URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(m.port)/now")!) { d, _, _ in
      let j = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
      DispatchQueue.main.async {
        guard port == self.m.port else { return }      // the reply of another profile
        self.meetingSize = j["attendees"] as? Int ?? 0
        guard let id = j["id"] as? String, let title = j["title"] as? String, let st = (j["start"] as? String).flatMap(parseISO),
              self.meetingSize >= 2, !self.listener.active, self.listenMode != "never", !self.promptedFor.contains(id) else { return }
        let since = -st.timeIntervalSinceNow
        guard since > -60 && since < 10 * 60 else { return }       // from 1 min before to 10 min after the start
        self.promptedFor.insert(id)
        if self.listenMode == "always" { self.toggleListen(); return }
        if self.live.phase == .idle || self.live.phase == .pre {
          self.live.started = title; self.startedId = id; self.startedAt = Date(); withAnimation(self.live.spring()) { self.live.showBrief = false }; self.set(.pre); self.live.doBank(9); self.surface(key: false)
        }
      }
    }.resume()
  }
  // ----- validation events (local, for the weekly report) -----
  func event(_ type: String, _ extra: [String: Any] = [:]) {
    var req = URLRequest(url: URL(string: "http://127.0.0.1:\(m.port)/event")!); req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type"); req.httpBody = try? JSONSerialization.data(withJSONObject: ["type": type].merging(extra) { a, _ in a })
    URLSession.shared.dataTask(with: req).resume()
  }

  // ----- wingman:// links (desktop widget): brief, recap, copy, today -----
  // A menu bar manager (Thaw, Ice, Bartender) can hide the icon: opening Wingman again (Spotlight, Finder) or ⌘, in the panel shows Settings.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { settings.startTab = "general"; menuSettings(); return false }
  func application(_ application: NSApplication, open urls: [URL]) { for u in urls { handle(u) } }
  func handle(_ u: URL) {
    guard u.scheme == "wingman" else { return }
    let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    let port = q["port"].flatMap { Int($0) != nil ? $0 : nil } ?? m.port
    switch u.host ?? "" {
    case "brief": openBrief(q["event"] ?? "", port)
    case "recap": openRecap(q["id"] ?? "", port)
    case "copy": copyDraft(q["id"] ?? "", port)
    case "today": openToday()
    default: openToday()
    }
  }
  func closeOverlays() { TodayModel.shared.making = []; live.showBrief = false; live.showSettings = false; live.showContext = false; live.showToday = false; m.manual = false }
  func openToday() {
    let t = TodayModel.shared; t.ports = profiles.isEmpty ? [m.port] : profiles.map { String($0.port) }
    t.openBrief = { [weak self] e, p in self?.openBrief(e, p) }; t.openRecap = { [weak self] r, p in self?.openRecap(r, p) }; t.copyDraft = { [weak self] a, p in self?.copyDraft(a, p) }
    t.finished = []; t.making = []; closeOverlays(); if live.phase == .landed || live.phase == .pre { set(.idle) }
    withAnimation(live.spring()) { live.showToday = true }; surface(key: true); t.load()
  }
  var opened: (id: String, profile: String, at: Date, before: String)?       // the brief that was opened in Today
  func openBrief(_ event: String, _ port: String) {
    guard event.range(of: #"^[A-Za-z0-9_\-]+$"#, options: .regularExpression) != nil, let u = URL(string: "http://127.0.0.1:\(port)/brief?event=\(event)") else { return }
    URLSession.shared.dataTask(with: u) { d, _, _ in
      guard let d, let b = try? JSONDecoder().decode(Brief.self, from: d), b.event_id != nil, b.error == nil else { return }
      DispatchQueue.main.async {
        if !self.listener.active, let p = self.profiles.first(where: { String($0.port) == port }) { let before = self.opened?.before ?? self.live.profile; self.activate(p.name); self.opened = (b.event_id ?? "", p.name, Date(), before) }       // Start from this brief records into its profile
        self.closeOverlays(); self.live.brief = b; self.dismissedBriefs.remove(b.event_id ?? ""); if !self.listener.active { self.live.started = ""; self.set(.pre) }
        withAnimation(self.live.spring()) { self.live.showBrief = true }; self.surface(key: true)
      }
    }.resume()
  }
  func openRecap(_ id: String, _ port: String) {
    guard let u = URL(string: "http://127.0.0.1:\(port)/recaps/\(id)") else { return }
    URLSession.shared.dataTask(with: u) { d, _, _ in
      guard let d, let r = try? JSONDecoder().decode(Recap.self, from: d), r.summary != nil else { return }
      DispatchQueue.main.async { self.closeOverlays(); self.live.log = []; self.live.recapping = false; self.live.recap = r; self.set(.landed); self.surface(key: true) }
    }.resume()
  }
  func copyDraft(_ id: String, _ port: String) {
    guard let enc = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics), let u = URL(string: "http://127.0.0.1:\(port)/actions/draft?id=\(enc)") else { return }
    URLSession.shared.dataTask(with: u) { d, _, _ in
      guard let d, let j = try? JSONSerialization.jsonObject(with: d) as? [String: String], let t = j["draft"], !t.isEmpty else { return }
      DispatchQueue.main.async {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string)
        if self.live.phase == .idle && !self.live.showToday {
          self.live.folded = "Draft copied"; self.set(.folded); self.surface(key: false)
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { if self.live.phase == .folded && self.live.folded == "Draft copied" { self.set(.idle); self.hideIfIdle() } }
        }
      }
    }.resume()
  }

  // ----- brief -----
  var talkNo = 0
  var meetingBrief: Brief?                // of the meeting Wingman listens to
  var dismissedBriefs: Set<String> = []   // closed with Esc
  var briefIsCurrent: Bool { guard let d = live.brief?.startDate else { return false }; let s = d.timeIntervalSinceNow; return s < 20 * 60 && s > -120 * 60 }
  func refreshBrief() {
    let ev = ProcessInfo.processInfo.environment["WINGMAN_DEMO_EVENT"].map { "?event=" + $0 } ?? ""
    URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(m.port)/brief" + ev)!) { d, _, _ in
      guard let d, let b = try? JSONDecoder().decode(Brief.self, from: d) else { return }
      guard b.event_id != nil, b.error == nil else {      // no brief any more: forgotten, turned off or cancelled
        DispatchQueue.main.async { self.live.next = ""; if self.listener.active { self.briefForNow(first: false) }; if !self.listener.active && !self.live.showBrief && !self.live.showToday { self.live.brief = nil; if self.live.phase == .pre && self.live.started.isEmpty { self.set(.idle); self.hideIfIdle() } } }
        return
      }
      DispatchQueue.main.async {
        if self.listener.active { self.briefForNow(first: false)      // while listening: only say that the next meeting comes
          if let s = b.startDate?.timeIntervalSinceNow, s > -60, s < 10 * 60, b.event_id != self.meetingBrief?.event_id, let t = b.title { self.live.next = "Next: \(t) " + (s < 60 ? "now" : "in \(Int(s / 60)) min") } else { self.live.next = "" }
          return
        }
        self.live.next = ""
        if self.live.showBrief && self.live.brief?.event_id != b.event_id { return }      // another brief is open on the screen
        self.live.brief = b
        if (prefs.object(forKey: "showBriefPill") as? Bool ?? true) && self.live.phase == .idle && !self.m.manual && self.briefIsCurrent && !self.dismissedBriefs.contains(b.event_id ?? ""),
           let s = b.startDate?.timeIntervalSinceNow, s > -5 * 60 { self.set(.pre); self.surface(key: false) }   // the pill only, never steals focus
      }
    }.resume()
  }
  /// At Start: the brief of the meeting that is running now, not of the next one. None = no brief, never a wrong one.
  /// It is also kept apart from the brief on the screen: Today can show the brief of another meeting while Wingman listens.
  /// Asked again every 30 s: a brief can be forgotten, and in the first minutes the meeting before can still be in the calendar.
  func briefForNow(first: Bool = true) {
    if first { talkNo += 1 }; let talk = talkNo, port = m.port; if first { meetingBrief = nil }
    func json(_ path: String, _ done: @escaping (Data?) -> Void) { URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(port)\(path)")!) { d, _, _ in DispatchQueue.main.async { done(d) } }.resume() }
    func use(_ id: String) {
      json("/brief?event=" + id) { d in
        guard self.listener.active, talk == self.talkNo, let b = d.flatMap({ try? JSONDecoder().decode(Brief.self, from: $0) }) else { return }      // no reply: keep what is there
        let old = self.meetingBrief?.event_id ?? self.live.brief?.event_id
        self.meetingBrief = b.event_id == id && b.error == nil ? b : nil
        if !self.live.showBrief && (first || old == id || self.live.brief?.event_id == old) { self.live.brief = self.meetingBrief }
      }
    }
    if !first, let id = meetingBrief?.event_id, (live.startedAt?.timeIntervalSinceNow ?? 0) < -10 * 60 { use(id); return }
    json("/now") { d in
      guard talk == self.talkNo else { return }      // the reply belongs to the recording before
      let id = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["id"] as? String
      if let id, id.range(of: #"^[A-Za-z0-9_\-]+$"#, options: .regularExpression) != nil { use(id) }
      else if let b = first ? self.live.brief : self.meetingBrief, let s = b.startDate?.timeIntervalSinceNow, let id = b.event_id, abs(s) < 10 * 60 || !first { use(id) }
      else if first { self.live.brief = nil }
    }
  }
  func words(_ t: String) -> [String] { t.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !Self.filler.contains($0) } }
  static let filler = Set("a an the can could would will please so and okay ok well just do does is are of to in for on at".split(separator: " ").map(String.init))
  // A ready answer is only safe when it is really the same question: every word that carries meaning is equal (also "not", "why" and numbers), and no gaps like "[date]" in it.
  func preparedMatch(_ text: String, _ b: Brief?) -> BriefQ? {
    let w = words(text), names = words(userName), key = w.filter { !names.contains($0) }; guard key.count >= 2 else { return nil }
    return (b?.likely_questions ?? []).first { !$0.say.contains("[") && words($0.q).filter { !names.contains($0) } == key }      // the same order too: "from Monday to Friday" is not "from Friday to Monday"
  }
  func sayPrepared(_ q: BriefQ) {
    withAnimation(live.spring()) { live.showBrief = false }
    m.depth = "say"; m.asked = false; m.manual = true; m.show(q.q, q.say, []); m.status = "prepared in the brief · instant"
    if live.phase == .pre { set(.idle) }; surface(key: true)
  }

  func askedScore(_ text: String) -> Double {
    let t = " " + text.lowercased() + " "
    let qWords = ["what", "when", "how", "why", "who", "where", "which", "can", "could", "would", "will", "do", "does", "did", "is", "are", "should"]
    let first = t.split(separator: " ").first.map(String.init) ?? ""
    let question = t.contains("?") || qWords.contains(first)
    guard question else { return 0 }
    var s = 0.3
    if !userName.isEmpty && t.contains(userName) { s += 0.6 }
    if [" you ", " your ", " you?", "can you", "could you", "do you"].contains(where: { t.contains($0) }) { s += 0.2 }
    if meetingSize > 0 && meetingSize <= 3 { s += 0.3 }
    return s
  }
  func onMeetingLine(_ speaker: String, _ text: String) {
    guard speaker == "others" else { return }
    let s = askedScore(text)
    if s < 0.8 { foldAnswer() }
    if s < 0.5 { checkPointer(text) }
    if s >= 0.8, Date().timeIntervalSince(lastTrigger) > 8 {   // a new strong question replaces the current one
      lastTrigger = Date(); answering = false; live.doBank(14); event("asked_trigger")
      m.question = text; m.depth = "say"; m.live = true; m.asked = true; live.nextQ = ""; live.nextReady = false
      set(.asked); surface(key: false)
      if let p = preparedMatch(text, meetingBrief) { m.show(text, p.say, []); m.status = "prepared in the brief · instant"; afterAnswer() } else { m.ask() }
    } else if s >= 0.5, live.phase == .listening || live.phase == .folded {   // also when the last answer is folded
      live.doBank(9); live.ghostKind = "question"; event("question_shown"); withAnimation(live.spring()) { live.ghost = text; live.phase = .ghost }
      ghostTimer?.invalidate(); ghostTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { _ in MainActor.assumeIsolated { if self.live.phase == .ghost { self.set(.listening) } } }
    }
  }
  // topic pointers (only when a brief exists): one per item per meeting, high confidence only
  var shownPointers: Set<String> = []
  func checkPointer(_ text: String) {
    guard live.phase == .listening, meetingBrief != nil, text.split(separator: " ").count >= 6 else { return }
    var req = URLRequest(url: URL(string: "http://127.0.0.1:\(m.port)/pointer")!); req.httpMethod = "POST"; req.timeoutInterval = 10
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text, "event_id": meetingBrief?.event_id ?? ""])
    URLSession.shared.dataTask(with: req) { d, _, _ in
      guard let d, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let it = j["item"] as? [String: Any],
            let title = it["title"] as? String, let detail = it["detail"] as? String else { return }
      DispatchQueue.main.async {
        guard self.live.phase == .listening, !self.shownPointers.contains(title) else { return }
        self.shownPointers.insert(title); self.event("pointer_shown"); self.live.doBank(6); self.live.ghostKind = "topic"; self.live.ghostDetail = detail
        withAnimation(self.live.spring()) { self.live.ghost = title; self.live.phase = .ghost }
        self.ghostTimer?.invalidate(); self.ghostTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { _ in MainActor.assumeIsolated { if self.live.phase == .ghost { self.set(.listening) } } }
      }
    }.resume()
  }
  func takeGhost() {
    event(live.ghostKind == "topic" ? "pointer_opened" : "question_taken")
    if live.ghostKind == "topic" { ghostTimer?.invalidate(); m.depth = "say"; m.asked = false; m.manual = false; m.show(live.ghost, live.ghostDetail, []); m.status = "from your brief · instant"; set(.asked); surface(key: true); return }
    ghostTimer?.invalidate(); m.question = live.ghost; m.depth = "say"; m.live = true; m.asked = true; live.nextQ = ""; live.nextReady = false; set(.asked); surface(key: true); m.ask() }
  func onSpeechStart(_ speaker: String) {
    // The card stays open while I speak, so that I can read; it folds when the others go on (onMeetingLine).
    if speaker == "me", live.phase == .asked, m.asked, !m.answer.isEmpty, !m.manual { answering = true }
  }
  var answering = false
  func foldAnswer() {
    guard answering, live.phase == .asked, m.asked, !m.manual else { return }
    answering = false
    let firstLine = m.answer.replacingOccurrences(of: "• ", with: "").components(separatedBy: CharacterSet(charactersIn: ".\n")).first ?? ""
    live.folded = "“" + String(firstLine.prefix(64)) + "”"; set(.folded)
  }
  func afterAnswer() {
    if m.asked { live.log.append((m.question, m.answer)) }
    guard m.live || m.asked else { return }
    let q = m.question, a = m.answer, talk = talkNo
    live.nextQ = ""; live.nextReady = false
    var req = URLRequest(url: URL(string: "http://127.0.0.1:\(m.port)/next")!); req.httpMethod = "POST"; req.timeoutInterval = 60
    req.setValue("application/json", forHTTPHeaderField: "Content-Type"); req.httpBody = try? JSONSerialization.data(withJSONObject: ["q": q, "answer": a])
    withAnimation(live.spring()) { live.nextQ = "thinking of the next question…" }
    URLSession.shared.dataTask(with: req) { d, _, _ in
      guard let d, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let nq = j["question"] as? String, !nq.isEmpty else { return }
      let srcs = (try? JSONDecoder().decode([Source].self, from: JSONSerialization.data(withJSONObject: j["sources"] ?? []))) ?? []
      DispatchQueue.main.async { guard talk == self.talkNo, self.m.question == q else { return }      // another question or another meeting since then
        self.nextGen = j["gen"] as? Int ?? -1; withAnimation(self.live.spring()) { self.live.nextQ = nq; self.live.nextReady = true }; self.nextAt = Date(); self.live.nextAnswer = (j["answer"] as? String) ?? ""; self.live.nextSources = srcs }
    }.resume()
  }
  var nextGen = -1
  var nextAt = Date.distantPast       // an older ready answer is asked again: a source can be deleted or changed since then
  func askNext() {
    guard !live.nextQ.isEmpty else { return }
    let q = live.nextQ, ready = live.nextReady && -nextAt.timeIntervalSinceNow < 90, a = live.nextAnswer, s = live.nextSources, gen = nextGen, talk = talkNo
    live.nextQ = ""; live.nextReady = false
    guard ready else { m.question = q; m.ask(); return }
    // only when nothing changed in the sources since then: else ask again
    let before = m.question
    var req = URLRequest(url: URL(string: "http://127.0.0.1:\(m.port)/health")!); req.timeoutInterval = 2
    URLSession.shared.dataTask(with: req) { d, _, _ in
      let now = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["gen"] as? Int
      DispatchQueue.main.async { guard talk == self.talkNo, self.m.question == before else { return }      // a newer question is there
        if let now, now == gen { self.m.show(q, a, s); self.m.question = q; self.afterAnswer() } else { self.m.question = q; self.m.ask() } }
    }.resume()
  }
  func feedback(_ up: Bool) {
    let dir = (ListenConfig.load().store as NSString).expandingTildeInPath + "/feedback.jsonl"
    let rec: [String: Any] = ["ts": ISO8601DateFormatter().string(from: Date()), "q": m.question, "answer": m.answer, "depth": m.depth, "helpful": up, "asked": m.asked]
    if let d = try? JSONSerialization.data(withJSONObject: rec) {
      if !FileManager.default.fileExists(atPath: dir) { FileManager.default.createFile(atPath: dir, contents: nil) }
      if let h = FileHandle(forWritingAtPath: dir) { h.seekToEndOfFile(); h.write(d + "\n".data(using: .utf8)!); h.closeFile() } }
    m.status = up ? "helpful · saved" : "not helpful · saved"; event(up ? "feedback_up" : "feedback_down")
  }

  // ----- listening -----
  // Bluetooth headset as microphone: advise once per meeting, never block.
  var micHintDone = false
  func checkMic() {
    guard !micHintDone, !listener.useBuiltIn, Mic.choice.isEmpty, !prefs.bool(forKey: "noMicHint") else { return }
    live.micCanSwitch = Mic.builtIn() != nil; live.micHint = Mic.bluetoothName() ?? ""
  }
  @objc func toggleListen() {
    if Listener.blocked && listener.feed == nil { FileHandle.standardError.write("listening blocked (WINGMAN_NO_LISTEN)\n".data(using: .utf8)!); closeOverlays(); live.started = ""; set(.idle); hideIfIdle(); return }
    if listener.active {
      let recorded = listener.running
      live.micHint = ""; listenItem.title = "Start listening"; m.live = false; closeOverlays(); ghostTimer?.invalidate(); live.listening = false
      guard recorded else { listener.stop(); set(.idle); hideIfIdle(); return }      // stopped while the speech model was loading
      live.recap = nil; live.recapError = ""; live.recapping = true; set(.landed); surface(key: true)
      recapNo += 1; let n = recapNo, port = m.port      // the profile of this recording, also when another one is active at the end
      listener.stop { [weak self] file in guard let self else { return }; self.makeRecap(file, port: port, show: n == self.recapNo) }     // the recap waits for the last words
    } else {
      live.nextQ = ""; live.nextReady = false; live.nextAnswer = ""; live.nextSources = []; talkNo += 1
      closeOverlays(); listenItem.title = "Stop listening"; m.live = true; live.log = []; live.startedAt = Date(); live.started = ""; shownPointers = []; live.listening = true
      if let o = opened, o.id == live.brief?.event_id, -o.at.timeIntervalSinceNow < 15 * 60, live.profile != o.profile { let b = live.brief; activate(o.profile); live.brief = b }
      if let p = profiles.first(where: { $0.name == live.profile }) { listener.profile = p }
      set(.listening); surface(key: false); briefForNow()
      micHintDone = false; listener.onMic = { [weak self] in self?.checkMic() }
      Task { await listener.start(); if !listener.active { listenItem.title = "Start listening"; live.listening = false; m.live = false } }     // did not start: the pill says why
    }
  }
  var lastRecap = "", lastPort = "", recapNo = 0
  /// `show` false: a meeting that ended before the last one. Its recap is made too, and is in Today.
  func makeRecap(_ file: String, port: String, show: Bool = true) {
    if show { lastRecap = file; lastPort = port; live.recapping = true; live.recapError = "" }
    var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/recap")!); req.httpMethod = "POST"; req.timeoutInterval = 300
    req.setValue("application/json", forHTTPHeaderField: "Content-Type"); req.httpBody = try? JSONSerialization.data(withJSONObject: ["file": file])
    URLSession.shared.dataTask(with: req) { d, _, _ in
      let r = d.flatMap { try? JSONDecoder().decode(Recap.self, from: $0) }
      DispatchQueue.main.async { guard show, self.lastRecap == file else { return }; withAnimation(self.live.spring()) { self.live.recap = r?.error == nil ? r : nil; self.live.recapping = false
        self.live.recapError = r == nil ? "Wingman's service does not reply." : r?.error ?? "" } }
    }.resume()
  }
  // dev: press keys through the real handlers, also on a locked screen. "hotkey,esc,hotkey,ask=When is the read-out?"
  func demoKeys(_ list: String) {
    guard Listener.blocked else { print("--demo-keys needs WINGMAN_NO_LISTEN=1"); fflush(stdout); return }
    let codes = ["esc": kVK_Escape, "return": kVK_Return, "tab": kVK_Tab, "cmd+up": kVK_UpArrow, "cmd+3": kVK_ANSI_3, "cmd+comma": kVK_ANSI_Comma, "cmd+l": kVK_ANSI_L, "cmd+t": kVK_ANSI_T]
    for (n, k) in list.components(separatedBy: ",").enumerated() {
      Timer.scheduledTimer(withTimeInterval: 3 + 1.5 * Double(n), repeats: false) { _ in MainActor.assumeIsolated {      // a Timer is exact; asyncAfter may be 10% late, and then two keys come together
        if k == "hotkey" { self.hotkey() } else if k.hasPrefix("ask=") {
          guard self.m.manual, self.live.phase == .idle, self.panel.isVisible else { print("key ask: REFUSED, the question field is not open"); fflush(stdout); return }
          self.m.question = String(k.dropFirst(4)); self.m.asked = false; self.m.ask() }
        else if let c = codes[k], let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: k.hasPrefix("cmd+") ? .command : [], timestamp: 0, windowNumber: self.panel.windowNumber, context: nil,
                                                           characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(c)) { NSApp.postEvent(e, atStart: false) } else {   // through the key monitor, like a real key
          print("key \(k): UNKNOWN"); fflush(stdout); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
          print("key \(k): \(self.live.showBrief ? "brief" : self.live.showToday ? "today" : self.live.showSettings ? "settings" : self.m.manual ? "ask" : "\(self.live.phase)")"); fflush(stdout)
        }
      } }
    }
  }
  func demo(_ p: String) {   // dev: show a phase for screenshots
    live.startedAt = Date()
    switch p {
    case "listening": live.listening = true; set(.listening); surface(key: false)
    case "issue": live.listening = true; live.issue = "no microphone"; set(.listening); surface(key: false)
    case "recap-error": live.recapError = "No answer: the Claude usage limit is reached. Try again after the reset."; set(.landed); surface(key: false)
    case "michint": live.listening = true; live.micHint = "AirPods"; live.micCanSwitch = true; set(.listening); surface(key: false)
    case "ghost": live.listening = true; live.ghost = "what did we decide about the onboarding form?"; set(.ghost); surface(key: false)
    case "asked": m.question = "When is the holdout read-out planned?"; m.depth = "say"; m.asked = true; m.live = true; set(.asked); surface(key: false); m.ask()
    case "brief": refreshBrief(); DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.set(.pre); withAnimation(self.live.spring()) { self.live.showBrief = true }; self.surface(key: false) }
    case "settings": menuSettings()
    case "settings-general": settings.startTab = "general"; menuSettings()
    case "settings-nano":      // chooses Nano and saves, as the buttons do; prints the note until the download ends
      guard Listener.blocked else { print("settings-nano needs WINGMAN_NO_LISTEN=1"); fflush(stdout); return }
      settings.startTab = "general"; menuSettings()
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.settings.speech = "nano"; self.settings.save()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { t in Task { @MainActor in let n = self.settings.speechNote; print("speech: \(n)"); fflush(stdout); if !n.hasPrefix("Downloading") { t.invalidate() } } } }
    case "today": openToday()
    case "tour": tour()
    case "landed":
      live.log = [("Alex, what did you and Maya agree on for the pilot fields?", "")]; live.recapping = true; set(.landed); surface(key: false)
      var req = URLRequest(url: URL(string: "http://127.0.0.1:\(m.port)/recap")!); req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.httpBody = try? JSONSerialization.data(withJSONObject: ["file": ProcessInfo.processInfo.environment["WINGMAN_DEMO_LIVE"] ?? ""])
      URLSession.shared.dataTask(with: req) { d, _, _ in let r = d.flatMap { try? JSONDecoder().decode(Recap.self, from: $0) }
        DispatchQueue.main.async { withAnimation(self.live.spring()) { self.live.recap = r; self.live.recapping = false } } }.resume()
    default: break
    }
  }

  // dev: a scripted ~35 s tour of the real UI on the demo pack (for screenshots and the README video)
  var tourLevel: Timer?
  var backdrop: NSWindow?
  func showBackdrop() {
    let f = targetScreen().frame
    let w = NSWindow(contentRect: f, styleMask: [.borderless], backing: .buffered, defer: false)
    w.level = .floating; w.isOpaque = true; w.backgroundColor = NSColor(red: 0.03, green: 0.035, blue: 0.04, alpha: 1)
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]; w.ignoresMouseEvents = true
    w.contentView = NSHostingView(rootView: DemoBackdrop()); w.setFrame(f, display: true); w.orderFrontRegardless(); backdrop = w
    panel.orderFrontRegardless()
  }
  func tour() {
    let at: (Double, @escaping () -> Void) -> Void = { t, f in DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
    showBackdrop()
    refreshBrief()
    at(1.5) { self.set(.pre); self.surface(key: false) }
    at(4.0) { withAnimation(self.live.spring()) { self.live.showBrief = true } }
    at(10.5) { withAnimation(self.live.spring()) { self.live.showBrief = false }; self.live.startedAt = Date(); self.set(.listening)
      self.tourLevel = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { _ in MainActor.assumeIsolated { self.live.level = Double.random(in: 0.25...0.95) } } }
    at(14.5) { self.live.doBank(9); self.live.ghostKind = "question"; withAnimation(self.live.spring()) { self.live.ghost = "what did we decide about the onboarding form?"; self.live.phase = .ghost } }
    at(18.5) { self.live.doBank(14); self.m.question = "Jordan, when is the pilot read-out planned?"; self.m.depth = "say"; self.m.asked = true; self.m.live = true
      self.set(.asked); self.m.ask() }
    at(28.0) { self.live.folded = "“End of March, on the onboarding play”"; self.set(.folded) }
    at(31.0) { self.tourLevel?.invalidate(); self.live.level = 0; self.live.log = [("Jordan, when is the pilot read-out planned?", "")]; self.live.recapping = true; self.set(.landed)
      var req = URLRequest(url: URL(string: "http://127.0.0.1:\(self.m.port)/recap")!); req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.httpBody = try? JSONSerialization.data(withJSONObject: [:] as [String: Any])
      URLSession.shared.dataTask(with: req) { d, _, _ in let r = d.flatMap { try? JSONDecoder().decode(Recap.self, from: $0) }
        DispatchQueue.main.async { withAnimation(self.live.spring()) { self.live.recap = r; self.live.recapping = false } } }.resume() }
  }

  // ----- menu -----
  let screenMenu = NSMenu(); let micMenu = NSMenu(); let listenModeMenu = NSMenu(); let profileMenu = NSMenu()
  func rebuildProfileMenu() {
    profileMenu.removeAllItems()
    for (k, t) in [("auto", "Auto (from the calendar)")] + profiles.map({ ($0.name, $0.name.capitalized) }) {
      let it = NSMenuItem(title: t, action: #selector(pickProfile(_:)), keyEquivalent: ""); it.target = self; it.representedObject = k
      it.state = k == profileChoice ? .on : .off; profileMenu.addItem(it) }
  }
  @objc func pickProfile(_ s: NSMenuItem) { profileChoice = (s.representedObject as? String) ?? "auto"; rebuildProfileMenu(); routeProfile() }
  func rebuildListenMode() {
    listenModeMenu.removeAllItems()
    for (k, t) in [("ask", "Ask me (pill)"), ("always", "Start listening"), ("never", "Do nothing")] {
      let it = NSMenuItem(title: t, action: #selector(pickListenMode(_:)), keyEquivalent: ""); it.target = self; it.representedObject = k
      it.state = k == listenMode ? .on : .off; listenModeMenu.addItem(it) }
  }
  @objc func pickListenMode(_ s: NSMenuItem) { prefs.set(s.representedObject as? String, forKey: "listenMode"); settings.listenMode = listenMode; rebuildListenMode() }
  func setupStatusItem() {
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    if let b = statusItem.button {
      let img = Bundle.main.image(forResource: "MenuBarIcon") ?? NSImage(systemSymbolName: "airplane", accessibilityDescription: "Wingman")
      img?.size = NSSize(width: 18, height: 18); img?.isTemplate = true; b.image = img; b.toolTip = "Wingman (\(hotkeyLabel))"
    }
    let menu = NSMenu()
    let open = NSMenuItem(title: "Open Wingman  (\(hotkeyLabel))", action: #selector(menuOpen), keyEquivalent: ""); open.target = self; menu.addItem(open)
    let scr = NSMenuItem(title: "Show on", action: nil, keyEquivalent: ""); scr.submenu = screenMenu; rebuildScreenMenu(); menu.addItem(scr)
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { self.rebuildScreenMenu() } }
    listenItem.action = #selector(toggleListen); listenItem.target = self
    listener.onStatus = { [weak self] s in DispatchQueue.main.async { self?.listenStatus.title = "Listen: " + s } }
    listener.onIssue = { [weak self] s in withAnimation { self?.live.issue = s } }
    listener.onLine = { [weak self] sp, tx in DispatchQueue.main.async { self?.onMeetingLine(sp, tx) } }
    listener.onLevel = { [weak self] v in DispatchQueue.main.async { self?.live.level = v } }
    listener.onSpeechStart = { [weak self] sp in DispatchQueue.main.async { self?.onSpeechStart(sp) } }
    menu.addItem(.separator()); menu.addItem(listenItem); menu.addItem(listenStatus)
    let mm = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: ""); mm.submenu = micMenu; micMenu.delegate = self; menu.addItem(mm); settings.onMic = { [weak self] in self?.listener.micChosen() }
    let lm = NSMenuItem(title: "When a meeting starts", action: nil, keyEquivalent: ""); lm.submenu = listenModeMenu; rebuildListenMode(); menu.addItem(lm)
    if profiles.count > 1 { let pm = NSMenuItem(title: "Profile", action: nil, keyEquivalent: ""); pm.submenu = profileMenu; rebuildProfileMenu(); menu.addItem(pm) }
    menu.addItem(.separator()); menu.addItem(healthItem); attentionItem.target = self; menu.addItem(attentionItem)
    let cal = NSMenuItem(title: "Record speaker sample (during a call)", action: #selector(recordSpeakerSample), keyEquivalent: ""); cal.target = self
    menu.addItem(.separator()); menu.addItem(cal)
    let td = NSMenuItem(title: "Today…", action: #selector(menuToday), keyEquivalent: "t"); td.target = self; menu.addItem(td)
    let st = NSMenuItem(title: "Settings…", action: #selector(menuSettings), keyEquivalent: ","); st.target = self
    menu.addItem(.separator()); menu.addItem(st)
    let quit = NSMenuItem(title: "Quit Wingman", action: #selector(menuQuit), keyEquivalent: "q"); quit.target = self
    menu.addItem(.separator()); menu.addItem(quit)
    statusItem.menu = menu
    Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in MainActor.assumeIsolated { self.refreshHealth() } }; refreshHealth()
  }
  func menuNeedsUpdate(_ menu: NSMenu) {     // microphones come and go: read them when the menu opens
    guard menu === micMenu else { return }
    micMenu.removeAllItems()
    var l = [("", "Same as the Mac (\(Mic.defaultName()))")] + Mic.inputs().map { ($0.uid, $0.name) }
    if !l.contains(where: { $0.0 == Mic.choice }) { l.append((Mic.choice, (prefs.string(forKey: "micName") ?? "Microphone") + " (not connected)")) }
    for (uid, title) in l {
      let it = NSMenuItem(title: title, action: #selector(pickMic(_:)), keyEquivalent: ""); it.target = self; it.representedObject = uid; it.state = uid == Mic.choice ? .on : .off; micMenu.addItem(it) }
  }
  @objc func pickMic(_ s: NSMenuItem) { settings.pickMic(s.representedObject as? String ?? "") }
  func rebuildScreenMenu() {
    screenMenu.removeAllItems()
    for (key, title) in [("mouse", "Follow mouse")] + NSScreen.screens.map({ ($0.localizedName, $0.localizedName) }) {
      let it = NSMenuItem(title: title, action: #selector(pickScreen(_:)), keyEquivalent: ""); it.target = self
      it.representedObject = key; it.state = (key == screenChoice) ? .on : .off; screenMenu.addItem(it)
    }
  }
  @objc func pickScreen(_ s: NSMenuItem) { screenChoice = (s.representedObject as? String) ?? "mouse"; rebuildScreenMenu(); if panel.isVisible { place() } }
  @objc func menuOpen() { hotkey() }
  @objc func menuQuit() { NSApp.terminate(nil) }
  @objc func menuToday() { openToday() }
  @objc func recordSpeakerSample() {
    if Listener.blocked { return }
    guard MeetSpeakers.trusted(prompt: true) else { listenStatus.title = "Listen: first allow Device Control and Data Access (before: Accessibility)"; return }
    let dir = (ListenConfig.load().store as NSString).expandingTildeInPath + "/ax-samples"
    var files: [String] = []
    for i in 0..<5 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 2) { files.append(self.listener.meet.dump(to: dir)); if files.count == 5 { self.listenStatus.title = "Listen: speaker sample saved (\(files.count) snapshots)" } } }
  }
  @objc func menuSettings() { m.manual = false; live.showBrief = false; conns.port = m.port; conns.load(); withAnimation(live.spring()) { live.showSettings = true }; surface(key: true) }
  func refreshHealth() {
    // connection attention across all profiles (shown in the menu + menu bar icon)
    for p in profiles.isEmpty ? [ProfileRef(name: "work", port: Int(m.port) ?? 8787, store: "", vocabulary_file: nil)] : profiles {
      URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(p.port)/connections")!) { d, _, _ in
        let l = d.flatMap { try? JSONDecoder().decode(ConnList.self, from: $0) }
        DispatchQueue.main.async {
          self.attention[p.name] = (l?.connections ?? []).filter { $0.connected && ($0.status == "down" || $0.status == "partial") }.map { $0.label }
          let all = self.attention.flatMap { k, v in v.map { "\($0) (\(k))" } }
          self.live.attention = l == nil ? "Wingman's service does not reply" : all.isEmpty ? "" : "Needs attention: " + all.joined(separator: ", ")
          self.attentionItem.title = all.isEmpty ? "Connections: all ok" : "⚠︎ Needs attention: " + all.joined(separator: ", ")
          self.statusItem.button?.appearsDisabled = false
          self.statusItem.button?.toolTip = all.isEmpty ? "Wingman (\(self.hotkeyLabel))" : "Wingman · needs attention: " + all.joined(separator: ", ")
        }
      }.resume()
    }
    URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(m.port)/health")!) { data, _, _ in
      var title = "Ask service: not reachable"
      if let d = data, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let n = j["items"] as? Int {
        let errs = (j["errors"] as? [String: Any])?.count ?? 0; title = "Ask service: \(n) items" + (errs > 0 ? " · \(errs) source error(s)" : " · ok") }
      DispatchQueue.main.async { self.healthItem.title = title }
    }.resume()
  }
  func registerHotKey() {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, ud in
      let me = Unmanaged<App>.fromOpaque(ud!).takeUnretainedValue(); DispatchQueue.main.async { me.hotkey() }; return noErr
    }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    // Wingman owns ⌥Space; fall back to ⌃⌥Space if taken.
    for (i, c) in [(UInt32(kVK_Space), UInt32(optionKey), "⌥Space"), (UInt32(kVK_Space), UInt32(controlKey | optionKey), "⌃⌥Space")].enumerated() {
      let id = EventHotKeyID(signature: OSType(0x57494E47), id: UInt32(i + 1))
      if RegisterEventHotKey(c.0, c.1, id, GetApplicationEventTarget(), 0, &hk) == noErr { hotkeyLabel = c.2; break }
    }
  }
}

MainActor.assumeIsolated {
  let app = NSApplication.shared; let d = App(); app.delegate = d; app.setActivationPolicy(.accessory)
  withExtendedLifetime(d) { app.run() }
}
