import Foundation
import FluidAudio

// asr-ab: the same audio through different speech models.
//   AsrAB clips --model M --manifest m.jsonl --out o.jsonl [--vocab v.json] [--lang auto|given] [--mode verbatim|clean]
//   AsrAB live  --model M --manifest m.jsonl --out o.jsonl      (whole recordings, cut like Wingman's "others" stream)
// M: parakeet | nano | cohere2.  Manifest line: {"id","wav","lang","set"}

protocol Engine { func run(_ s: [Float], lang: String?) async throws -> String }

struct Parakeet: Engine {
  let asr: AsrManager
  init(vocab: [String]) async throws {
    let m = try await AsrModels.downloadAndLoad(version: .ultra)
    asr = AsrManager(config: .default); try await asr.loadModels(m)
    if !vocab.isEmpty { await asr.setCustomVocabulary(vocab.map { CustomVocabularyTerm(text: $0) }) }
  }
  func run(_ s: [Float], lang: String?) async throws -> String {
    var ds = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
    return try await asr.transcribe(s, decoderState: &ds).text
  }
}

struct Cohere: Engine {
  let pipe = CoherePipeline(); let models: CoherePipeline.LoadedModels; let mode: CohereAsrConfig.TranscriptMode
  init(nano: Bool, clean: Bool, root: URL) async throws {
    let repo: Repo = nano ? .cohereTranscribe2NanoCoreml : .cohereTranscribe2Coreml
    let dir = root.appendingPathComponent(repo.folderName)
    if !FileManager.default.fileExists(atPath: dir.appendingPathComponent(".complete").path) {
      try await ModelHub.download(repo, to: root)
      FileManager.default.createFile(atPath: dir.appendingPathComponent(".complete").path, contents: nil)
    }
    models = try await CoherePipeline.loadModels(encoderDir: dir, decoderDir: dir, vocabDir: dir,
                                                 model: nano ? .transcribe2Nano : .transcribe2, wordTimestamps: false)
    mode = clean ? .clean : .verbatim
  }
  func run(_ s: [Float], lang: String?) async throws -> String {
    let l = lang.flatMap { CohereAsrConfig.Language(rawValue: $0) }
    if s.count > 35 * 16000 { return try await pipe.transcribeLong(audio: s, models: models, language: l, transcriptMode: mode).text }
    return try await pipe.transcribe(audio: s, models: models, language: l, transcriptMode: mode).text
  }
}

struct Item: Decodable { let id: String; let wav: String; let lang: String; let set: String }

func footprintMB() -> Double {
  var i = task_vm_info_data_t(); var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
  let k = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
  return k == KERN_SUCCESS ? Double(i.phys_footprint) / 1e6 : -1
}
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
func log(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

@main struct Main {
  static func main() async throws {
    let a = CommandLine.arguments; let base: URL
    func opt(_ k: String) -> String? { a.firstIndex(of: "--" + k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
    guard a.count > 1, let model = opt("model"), let mf = opt("manifest"), let out = opt("out") else { log("see the header of main.swift"); exit(2) }
    base = URL(fileURLWithPath: mf).deletingLastPathComponent()
    let vocab = try opt("vocab").map { try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: $0))) } ?? []
    let items = try String(contentsOfFile: mf, encoding: .utf8).split(separator: "\n").map { try JSONDecoder().decode(Item.self, from: Data($0.utf8)) }
    let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FluidAudio/Models")
    let t0 = now(); let e: Engine
    switch model {
    case "parakeet": e = try await Parakeet(vocab: vocab)
    case "nano": e = try await Cohere(nano: true, clean: opt("mode") == "clean", root: root)
    case "cohere2": e = try await Cohere(nano: false, clean: opt("mode") == "clean", root: root)
    default: log("unknown model"); exit(2)
    }
    let load = now() - t0
    FileManager.default.createFile(atPath: out, contents: nil); let h = FileHandle(forWritingAtPath: out)!
    func put(_ d: [String: Any]) throws { h.write(try JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])); h.write(Data("\n".utf8)) }
    func audio(_ i: Item) throws -> [Float] { try AudioConverter().resampleAudioFile(URL(fileURLWithPath: i.wav, relativeTo: base)) }
    // First call compiles / warms the Neural Engine: measured apart, never mixed into the results.
    let warm = Array(try audio(items[0]).prefix(5 * 16000)); let w0 = now(); _ = try? await e.run(warm, lang: nil); let first = now() - w0
    for _ in 0..<3 { _ = try? await e.run(warm, lang: nil) }
    let given = opt("lang") == "given"

    if a[1] == "clips" {
      for (n, i) in items.enumerated() {
        let s = try audio(i); let t = now(); var text = "", err = ""
        do { text = try await e.run(s, lang: given ? i.lang : nil) } catch { err = "\(error)" }
        try put(["id": i.id, "set": i.set, "text": text, "error": err, "ms": (now() - t) * 1000, "audio_s": Double(s.count) / 16000])
        if n % 200 == 0 { log("\(model) \(n)/\(items.count)") }
      }
    } else {
      let vad = try await VadManager(config: VadConfig(defaultThreshold: 0.6))
      for i in items { try await live(i, try audio(i), e, vad, given ? i.lang : nil, put) ; log("\(model) live \(i.id) done") }
    }
    try put(["meta": true, "model": model, "load_s": load, "first_call_s": first, "footprint_mb": footprintMB()])
  }

  // Copy of Segmenter.process (speaker "others") in app/WingmanPanel/Sources/WingmanPanel/Listener.swift, on a simulated clock:
  // audio arrives in real time, `busy` is when the queue is free again, so a slow model builds up a backlog as in the app.
  static func live(_ i: Item, _ x: [Float], _ e: Engine, _ vad: VadManager, _ lang: String?, _ put: ([String: Any]) throws -> Void) async throws {
    var cfg = VadSegmentationConfig.default; cfg.minSilenceDuration = 0.25; cfg.minSpeechDuration = 0.25
    var state = await vad.makeStreamState()
    var seg: [Float] = [], pre: [Float] = [], inSpeech = false, clock = 0.0, segStart = 0.0, busy = 0.0
    var held: (text: String, ms: Double, end: Double)?
    func words(_ s: [Float]) async -> (text: String, ms: Double)? {
      guard s.count > 4800 else { return nil }
      let t = now(); let r = try? await e.run(s, lang: lang); let d = now() - t
      busy = max(busy, clock) + d
      guard let r else { try? put(["id": i.id, "set": i.set, "error": "failed", "start": segStart, "end": clock]); return nil }
      let c = r.trimmingCharacters(in: .whitespaces); return c.isEmpty ? nil : (c, d * 1000)
    }
    func commit(_ t: String, _ ms: Double, _ end: Double) throws {
      try put(["id": i.id, "set": i.set, "start": segStart, "end": end, "text": t, "ms": ms, "lag_s": max(busy, clock) - end])
    }
    var p = 0
    while p + 4096 <= x.count {
      let c = Array(x[p..<p + 4096]); p += 4096; clock += 4096.0 / 16000
      let r = try await vad.processStreamingChunk(c, state: state, config: cfg, returnSeconds: true, timeResolution: 2); state = r.state
      if inSpeech || held != nil { seg += c }
      if !inSpeech { pre = Array((pre + c).suffix(4800)) }
      if let q = held {
        held = nil
        if r.event?.kind == .speechStart { inSpeech = true; continue }
        seg = []; try commit(q.text, q.ms, q.end); continue
      }
      if let ev = r.event {
        if ev.kind == .speechStart && !inSpeech { inSpeech = true; segStart = max(0, clock - 0.556); seg = pre }
        else if ev.kind == .speechEnd && inSpeech { inSpeech = false
          if let t = await words(seg) { if t.text.hasSuffix("?") { seg = []; try commit(t.text, t.ms, clock) } else { held = (t.text, t.ms, clock) } } else { seg = [] } }
      }
      if inSpeech && Double(seg.count) / 16000 > 8 { let s = seg; seg = []; if let t = await words(s) { try commit(t.text, t.ms, clock) }; segStart = clock }
    }
    if let q = held { try commit(q.text, q.ms, q.end) } else if inSpeech, let t = await words(seg) { try commit(t.text, t.ms, clock) }
    try put(["id": i.id, "set": i.set, "recording_s": clock])
  }
}
