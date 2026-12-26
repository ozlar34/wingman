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

/// Two large keys: choose the microphone by its picture.
struct MicHintView: View {
  let name: String; let canSwitch: Bool; let onSwitch: () -> Void; let onKeep: () -> Void; let onNever: () -> Void
  private static let mint = Color(red: 0.61, green: 0.94, blue: 0.76)
  private struct Press: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.98 : 1).brightness(c.isPressed ? -0.035 : 0) }
  }
  private func key(_ title: String, _ symbol: String, main: Bool, _ act: @escaping () -> Void) -> some View {
    let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
    return Button(action: act) {
      VStack(spacing: 7) {
        Image(systemName: symbol).font(.system(size: 25, weight: .medium)).frame(height: 29).accessibilityHidden(true)
        Text(title).font(.system(size: 13, weight: main ? .semibold : .medium)).lineLimit(1)
      }
      .foregroundColor(main ? BG_PILL : C1).frame(maxWidth: .infinity).frame(height: 76)
      .background(shape.fill(main ? Self.mint : BG_RAISED)).overlay(shape.strokeBorder(Color.white.opacity(main ? 0.15 : 0.08))).contentShape(shape)
    }.buttonStyle(Press()).focusable(false)
  }
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text("\(name) microphone in use").font(.system(size: 15, weight: .semibold)).foregroundColor(C1).truncationMode(.middle)
          Text((canSwitch ? "Your Mac's microphone" : "Another microphone") + " usually gives better results.").font(.system(size: 13)).foregroundColor(C2)
        }.lineLimit(1).accessibilityElement(children: .combine)
        Spacer(minLength: 0)
        Button(action: onNever) { Text("Don't show again").font(.system(size: 12)).foregroundColor(C3).padding(.horizontal, 5).frame(height: 24).contentShape(Rectangle()) }
          .buttonStyle(Press()).focusable(false).fixedSize()
      }.padding(.horizontal, 4).padding(.top, 3)
      HStack(spacing: 8) {
        key("Keep \(name.count > 14 ? "headset" : name)", name.contains("AirPods") ? "airpods" : "headphones", main: false, onKeep)
        if canSwitch { key("Use Mac microphone", "laptopcomputer", main: true, onSwitch) }
      }
    }
    .padding(12).frame(width: 500).background(shape.fill(BG_PILL)).overlay(shape.strokeBorder(Color.white.opacity(0.13)))
  }
}
