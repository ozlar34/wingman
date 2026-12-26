import SwiftUI
import AVFoundation
import CoreAudio

// Bluetooth headsets switch to call mode when their microphone is on: lower quality for the microphone and for the sound.
enum Mic {
  private static func get<T>(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ v: T, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
    var a = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain); var x = v; var z = UInt32(MemoryLayout<T>.size)
    return withUnsafeMutablePointer(to: &x) { AudioObjectGetPropertyData(id, &a, 0, nil, &z, $0) } == noErr ? x : nil
  }
  static func transport(_ id: AudioObjectID) -> UInt32 { get(id, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0 }
  static func uid(_ id: AudioObjectID) -> String { (get(id, kAudioDevicePropertyDeviceUID, "" as CFString) as String?) ?? "" }
  static func name(_ id: AudioObjectID) -> String { (get(id, kAudioObjectPropertyName, "" as CFString) as String?) ?? "" }
  static func hasInput(_ id: AudioObjectID) -> Bool {
    var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain); var z: UInt32 = 0
    return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &z) == noErr && z > 0
  }
  /// Short name of the default microphone when it is a Bluetooth headset, else nil.
  static func bluetoothName() -> String? {
    guard let id = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)), id != 0,
          [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport(id)) else { return nil }
    let n = name(id); return n.contains("AirPods") ? "AirPods" : (n.isEmpty ? "Headset" : n)
  }
  /// The microphone in this Mac (a Mac mini or Mac Studio has none).
  static func builtIn() -> AudioObjectID? {
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain); var z: UInt32 = 0
    let sys = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &z) == noErr, z > 0 else { return nil }
    var ids = [AudioObjectID](repeating: 0, count: Int(z) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(sys, &a, 0, nil, &z, &ids) == noErr else { return nil }
    return ids.first { transport($0) == kAudioDeviceTransportTypeBuiltIn && hasInput($0) }
  }
}

/// Records from this Mac's own microphone while the default input stays as it is. AVAudioEngine cannot do this reliably:
/// a device other than the default makes it report a configuration change again and again.
final class MacMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
  private let session = AVCaptureSession(); private let q = DispatchQueue(label: "wingman.macmic"); private var onSamples: (([Float]) -> Void)?
  func start(_ onSamples: @escaping ([Float]) -> Void) throws {
    guard let id = Mic.builtIn(), let dev = AVCaptureDevice(uniqueID: Mic.uid(id)) else { throw NSError(domain: "mic", code: 1, userInfo: [NSLocalizedDescriptionKey: "no Mac microphone"]) }
    let input = try AVCaptureDeviceInput(device: dev), out = AVCaptureAudioDataOutput()
    out.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
    out.setSampleBufferDelegate(self, queue: q)
    guard session.canAddInput(input), session.canAddOutput(out) else { throw NSError(domain: "mic", code: 2, userInfo: [NSLocalizedDescriptionKey: "Mac microphone is not available"]) }
    session.addInput(input); session.addOutput(out)
    q.async { self.onSamples = onSamples; self.session.startRunning() }
  }
  func stop() { q.sync { self.onSamples = nil; self.session.stopRunning() } }
  func captureOutput(_ o: AVCaptureOutput, didOutput b: CMSampleBuffer, from c: AVCaptureConnection) {
    guard let block = CMSampleBufferGetDataBuffer(b) else { return }
    let bytes = CMBlockBufferGetDataLength(block); var s = [Float](repeating: 0, count: bytes / 4)
    guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: s.count * 4, destination: &s) == noErr else { return }
    onSamples?(s)
  }
}

struct MicHintView: View {
  let name: String; let canSwitch: Bool; let onSwitch: () -> Void; let onKeep: () -> Void; let onNever: () -> Void
  private func button(_ t: String, main: Bool, _ act: @escaping () -> Void) -> some View {
    Button(action: act) { Text(t).font(.system(size: 12, weight: .medium)).foregroundColor(main ? BG_PILL : C1).padding(.horizontal, 11).frame(height: 26)
      .background(RoundedRectangle(cornerRadius: 8).fill(main ? LIVE : BG_RAISED)) }.buttonStyle(.plain).focusable(false)
  }
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "mic").font(.system(size: 14)).foregroundColor(LIVE)
      VStack(alignment: .leading, spacing: 2) {
        Text("\(name) microphone in use").font(.system(size: 13, weight: .medium)).foregroundColor(C1).lineLimit(1)
        Text((canSwitch ? "Your Mac's microphone" : "Another microphone") + " usually gives better results.").font(.system(size: 12)).foregroundColor(C2)
      }
      Spacer(minLength: 16)
      if canSwitch { button("Use Mac microphone", main: true, onSwitch) }
      button("Keep \(name.count > 14 ? "headset" : name)", main: false, onKeep)
      Button(action: onNever) { Text("Don't show again").font(.system(size: 11)).foregroundColor(C3) }.buttonStyle(.plain).focusable(false)
    }
    .padding(.horizontal, 16).padding(.vertical, 11).fixedSize()
    .background(RoundedRectangle(cornerRadius: 16).fill(BG_PILL)).overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.10)))
  }
}
