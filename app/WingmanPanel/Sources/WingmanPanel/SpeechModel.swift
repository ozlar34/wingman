import Foundation
import FluidAudio

// App settings. macOS keeps UserDefaults.standard in the real home also when CFFIXED_USER_HOME is set, so a test copy uses its own name.
let prefs: UserDefaults = Listener.blocked ? UserDefaults(suiteName: ProcessInfo.processInfo.environment["WINGMAN_PREFS"] ?? "wingman-verify")! : .standard

// The speech model for listening (Settings, General). Both run on this Mac.
//   parakeet  Parakeet TDT Ultra: fastest, uses the vocabulary file. Standard.
//   nano      Cohere Transcribe 2 Nano: fewer mistakes in our test (spikes/asr-ab), about 0.1 s per line. No vocabulary boost; fixes still apply.
enum SpeechModel: String {
  case parakeet, nano
  static var choice: SpeechModel { SpeechModel(rawValue: prefs.string(forKey: "speechModel") ?? "") ?? .parakeet }
  var label: String { self == .nano ? "Nano" : "Parakeet" }

  static var nanoDir: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FluidAudio/Models").appendingPathComponent(Repo.cohereTranscribe2NanoCoreml.folderName)
  }
  private static var marker: URL { nanoDir.appendingPathComponent(".complete") }     // written after a full download only
  static var nanoReady: Bool { FileManager.default.fileExists(atPath: marker.path) }
  static func downloadNano() async throws {
    if nanoReady { return }
    try await ModelHub.download(.cohereTranscribe2NanoCoreml, to: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FluidAudio/Models"))
    FileManager.default.createFile(atPath: marker.path, contents: nil)
  }
}

struct NanoEngine {
  private let pipe = CoherePipeline(); private let models: CoherePipeline.LoadedModels
  init() async throws {
    let d = SpeechModel.nanoDir
    models = try await CoherePipeline.loadModels(encoderDir: d, decoderDir: d, vocabDir: d, model: .transcribe2Nano, wordTimestamps: false)
    _ = try await pipe.transcribe(audio: [Float](repeating: 0, count: 16000), models: models, language: nil)   // the first call is slow: do it before the meeting talks
  }
  func text(_ s: [Float]) async throws -> String { try await pipe.transcribe(audio: s, models: models, language: nil).text }   // nil = finds the language itself
}
