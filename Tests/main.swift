import AVFoundation
import AppKit
import Foundation

setbuf(stdout, nil)
func check(_ ok: Bool, _ label: String) {
  if !ok { fatalError(label) }
  print("PASS", label)
}

let defaults = Bindings()
check(
  defaults.pen.held([.shift, .control]) && defaults.pen.held([.shift, .control, .capsLock])
    && !defaults.pen.held([.control]) && !defaults.pen.held([.shift]) && !defaults.pen.held([]),
  "hold both modifiers and release either to play")
check(defaults.undo.label == "⌃⇧X" && defaults.hold.label == "⌃⇧C", "Undo and Hold defaults")
check(!PenShortcut(modifiers: .controlOption, letter: "R").valid, "record shortcut reserved")
let prefs = UserDefaults(suiteName: "local.recorder.test." + UUID().uuidString)!
check(
  SaveLocation.read(prefs)
    == FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0],
  "Downloads default")
let picked = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
SaveLocation.save(picked, in: prefs)
check(SaveLocation.read(prefs).path == picked.path, "remember chosen folder")
prefs.removeObject(forKey: "recordingFolder")
var custom = Bindings()
custom.pen = .optionShift
custom.undo = PenShortcut(modifiers: .controlOption, letter: "B")
custom.hold = PenShortcut(modifiers: .commandShift, letter: "H")
custom.save(prefs)
let restored = Bindings(prefs)
check(
  restored.pen.held([.shift, .option]) && !restored.pen.held([.shift, .control])
    && restored.undo.label == "⌃⌥B" && restored.hold.label == "⇧⌘H",
  "independent shortcut preferences")
for key in ["penHold", "penActions"] { prefs.removeObject(forKey: key) }
let r = Region(
  display: 1, rect: CGRect(x: -900, y: 200, width: 501, height: 301),
  screen: CGRect(x: -1000, y: 100, width: 1000, height: 600), scale: 2)
check(
  r.crop == CGRect(x: 100, y: 199, width: 501, height: 301) && r.pixels == (1002, 602),
  "secondary display crop")
let path = URL(fileURLWithPath: ".build/fixture-\(UUID().uuidString).mov")
let m = try Movie(url: path, width: 320, height: 180, sound: true)
var px: CVPixelBuffer?
CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &px)
let ink = Ink(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
ink.color = .white
ink.begin(CGPoint(x: 35, y: 90))
ink.extend(CGPoint(x: 285, y: 90))
func renderInk() -> UInt8 {
  let image = px!
  CVPixelBufferLockBaseAddress(image, [])
  defer { CVPixelBufferUnlockBaseAddress(image, []) }
  let row = CVPixelBufferGetBytesPerRow(image)
  let bytes = CVPixelBufferGetBaseAddress(image)!
  let ctx = CGContext(
    data: bytes, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: row,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
      | CGImageAlphaInfo.premultipliedFirst.rawValue)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
  ink.draw(ink.bounds)
  NSGraphicsContext.restoreGraphicsState()
  return bytes.load(fromByteOffset: row * 90 + 4 * 160, as: UInt8.self)
}
check(renderInk() > 200, "freehand stroke")
ink.releasePen(holding: false)
check(renderInk() < 10, "release clears unheld marks")
ink.begin(CGPoint(x: 35, y: 90))
ink.extend(CGPoint(x: 285, y: 90))
ink.releasePen(holding: true)
check(renderInk() > 200, "Hold preserves ink on release")
ink.begin(CGPoint(x: 20, y: 10))
ink.extend(CGPoint(x: 100, y: 10))
ink.releasePen(holding: true)
ink.undo()
check(renderInk() > 200, "undo preserves earlier held stroke")
ink.undo()
check(renderInk() < 10, "undo removes last held stroke")
ink.begin(CGPoint(x: 35, y: 90))
ink.extend(CGPoint(x: 285, y: 90))
ink.releasePen(holding: true)
ink.releasePen(holding: false)
check(renderInk() < 10, "turning Hold off restores auto-clear")
ink.begin(CGPoint(x: 35, y: 90))
ink.endStroke()
ink.extend(CGPoint(x: 285, y: 90))
check(renderInk() < 10, "release cancels active stroke")
ink.undo()
check(renderInk() < 10, "undo")
ink.begin(CGPoint(x: 35, y: 90))
ink.extend(CGPoint(x: 285, y: 90))
check(renderInk() > 200, "redraw")
try m.picture(px!, time: 50)
let wave = (0..<rate).map { Float(sin(Double($0) * 0.05)) * 0.15 }
let decoded = samples(try packet(wave, at: 0))
check(decoded == wave, "PCM conversion")
m.appendMic(wave, time: 50.25)
check(m.ring[40] == 0 && m.ring[12040] == wave[40], "microphone timestamp alignment")
try m.flush(until: 50.5)
try m.picture(px!, time: 50.5)
let failure: Error? = await withCheckedContinuation { continuation in
  m.finish(at: 51.5) { continuation.resume(returning: $0) }
}
check(failure == nil, "finalization")
let asset = AVURLAsset(url: path)
check(abs((try await asset.load(.duration)).seconds - 1.5) < 0.05, "static screen duration")
for kind in [AVMediaType.video, .audio] {
  let reader = try AVAssetReader(asset: asset)
  let track = try await asset.loadTracks(withMediaType: kind)[0]
  let duration = try await track.load(.timeRange).duration.seconds
  let settings: [String: Any] =
    kind == .audio
    ? [
      AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
    ] : [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
  let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
  reader.add(output)
  check(reader.startReading(), "reader")
  var count = 0
  var peak: Float = 0
  while let b = output.copyNextSampleBuffer() {
    if count == 0, let frame = b.imageBuffer {
      CVPixelBufferLockBaseAddress(frame, .readOnly)
      let bytes = CVPixelBufferGetBaseAddress(frame)!
      let row = CVPixelBufferGetBytesPerRow(frame)
      check(
        bytes.load(fromByteOffset: row * 90 + 4 * 160, as: UInt8.self) > 200
          && bytes.load(fromByteOffset: row * 40 + 4 * 160, as: UInt8.self) < 25,
        "ink in decoded H.264")
      CVPixelBufferUnlockBaseAddress(frame, .readOnly)
    }
    count += b.numSamples
    if kind == .audio { peak = max(peak, samples(b)!.max()!) }
  }
  print(kind, count, duration, peak)
  check(
    reader.status == .completed && duration > 1.45
      && (kind == .video ? count >= 2 : count >= rate && peak > 0.10), "decoded media")
}
try FileManager.default.removeItem(at: path)

let silentPath = URL(fileURLWithPath: ".build/silent-\(UUID().uuidString).mov")
let silent = try Movie(url: silentPath, width: 320, height: 180, sound: false)
try silent.picture(px!, time: 0)
let silentError: Error? = await withCheckedContinuation { continuation in
  silent.finish(at: 1) { continuation.resume(returning: $0) }
}
check(silentError == nil, "video-only finalization")
let tracks = try await AVURLAsset(url: silentPath).load(.tracks)
check(tracks.count == 1 && tracks[0].mediaType == .video, "no audio track with microphone off")
try FileManager.default.removeItem(at: silentPath)
