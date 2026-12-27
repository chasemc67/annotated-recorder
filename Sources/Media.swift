import AVFoundation
import ScreenCaptureKit

struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

func hostTime() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

struct Region {
  let display: CGDirectDisplayID
  let rect: CGRect
  let screen: CGRect
  let scale: CGFloat
  var crop: CGRect {
    CGRect(
      x: rect.minX - screen.minX, y: screen.maxY - rect.maxY,
      width: rect.width, height: rect.height)
  }
  var pixels: (Int, Int) {
    let factor = min(
      scale, 3840 / max(rect.width, rect.height), 2160 / min(rect.width, rect.height))
    return (Int(rect.width * factor) / 2 * 2, Int(rect.height * factor) / 2 * 2)
  }
}

let rate = 48000
let pcm = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!

// Both capture outputs deliver 48 kHz float PCM. Downmix system stereo for narration.
func samples(_ buffer: CMSampleBuffer) -> [Float]? {
  guard let desc = buffer.formatDescription else { return nil }
  let fmt = AVAudioFormat(cmAudioFormatDescription: desc)
  guard
    fmt.commonFormat == .pcmFormatFloat32, fmt.sampleRate == Double(rate),
    buffer.numSamples > 0,
    let copy = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(buffer.numSamples))
  else { return nil }
  copy.frameLength = copy.frameCapacity
  guard
    CMSampleBufferCopyPCMDataIntoAudioBufferList(
      buffer, at: 0, frameCount: Int32(buffer.numSamples),
      into: copy.mutableAudioBufferList) == noErr,
    let p = copy.floatChannelData
  else { return nil }
  let channels = Int(fmt.channelCount)
  return (0..<buffer.numSamples).map { i in
    var value: Float = 0
    for c in 0..<channels { value += fmt.isInterleaved ? p[0][i * channels + c] : p[c][i] }
    return value / Float(channels)
  }
}

func packet(_ data: [Float], at frame: Int) throws -> CMSampleBuffer {
  let count = data.count
  let block = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(count))!
  block.frameLength = block.frameCapacity
  block.floatChannelData![0].update(from: data, count: count)
  var result: CMSampleBuffer?
  guard
    CMAudioSampleBufferCreateWithPacketDescriptions(
      allocator: nil, dataBuffer: nil, dataReady: false,
      makeDataReadyCallback: nil, refcon: nil, formatDescription: pcm.formatDescription,
      sampleCount: count,
      presentationTimeStamp: CMTime(value: Int64(frame), timescale: Int32(rate)),
      packetDescriptions: nil, sampleBufferOut: &result) == noErr, let result,
    CMSampleBufferSetDataBufferFromAudioBufferList(
      result, blockBufferAllocator: nil,
      blockBufferMemoryAllocator: nil, flags: 0, bufferList: block.audioBufferList) == noErr,
    CMSampleBufferSetDataReady(result) == noErr
  else { throw Problem("Cannot prepare audio.") }
  return result
}

// Confined to one serial queue. A rolling buffer allows for different audio delivery latencies.
final class Movie {
  let writer: AVAssetWriter
  let video: AVAssetWriterInput
  let audio: AVAssetWriterInput?
  let adaptor: AVAssetWriterInputPixelBufferAdaptor
  var origin: Double?
  var last = -1.0
  var heldFrame: CVPixelBuffer?
  var ring = [Float](repeating: 0, count: rate * 3)
  var cursor = 0
  var micFrames = 0
  var systemFrames = 0

  init(url: URL, width: Int, height: Int, sound: Bool) throws {
    writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    video = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: max(1_500_000, width * height * 6),
          AVVideoAllowFrameReorderingKey: false,
        ],
      ])
    adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: video, sourcePixelBufferAttributes: nil)
    audio =
      sound
      ? AVAssetWriterInput(
        mediaType: .audio,
        outputSettings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
          AVEncoderBitRateKey: 128000,
        ]) : nil
    for input in [video, audio].compactMap({ $0 }) {
      input.expectsMediaDataInRealTime = true
      guard writer.canAdd(input) else { throw Problem("Unsupported recording format.") }
      writer.add(input)
    }
    guard writer.startWriting() else { throw failure }
    writer.startSession(atSourceTime: .zero)
  }

  var failure: Error {
    writer.error ?? Problem("Could not write the movie. Check available disk space.")
  }

  func picture(_ pixel: CVPixelBuffer, time: Double) throws {
    guard writer.status == .writing else { throw failure }
    guard video.isReadyForMoreMediaData else { return }
    if origin == nil { origin = time }
    let t = time - origin!
    guard t > last else { return }
    guard adaptor.append(pixel, withPresentationTime: CMTime(seconds: t, preferredTimescale: 60000))
    else { throw failure }
    last = t
    heldFrame = pixel
  }

  func mix(_ data: [Float], time: Double, mic: Bool) {
    guard let origin, audio != nil, time.isFinite, abs(time - origin) < 1e8 else { return }
    let start = Int(((time - origin) * Double(rate)).rounded())
    for (i, value) in data.enumerated() {
      let frame = start + i
      if frame >= cursor && frame < cursor + ring.count {
        ring[frame % ring.count] += value
        if mic { micFrames += 1 } else { systemFrames += 1 }
      }
    }
  }

  func flush(until time: Double, final: Bool = false) throws {
    guard writer.status == .writing else { throw failure }
    guard let origin, let audio else { return }
    let target = Int((time - origin) * Double(rate))
    if target - cursor > ring.count { throw Problem("Audio encoder fell behind.") }
    let deadline = hostTime() + 3
    while target - cursor >= (final ? 1 : 1024) {
      if !audio.isReadyForMoreMediaData {
        if !final { return }
        guard hostTime() < deadline else { throw failure }
        Thread.sleep(forTimeInterval: 0.005)
        continue
      }
      let n = min(1024, target - cursor)
      let data = (cursor..<cursor + n).map { frame -> Float in
        let index = frame % ring.count
        defer { ring[index] = 0 }
        return min(1, max(-1, ring[index]))
      }
      guard try audio.append(packet(data, at: cursor)) else { throw failure }
      cursor += n
    }
  }

  func finish(at time: Double, done: @escaping (Error?) -> Void) {
    guard let origin else {
      writer.cancelWriting()
      done(Problem("No screen frames received. Check Screen Recording permission."))
      return
    }
    let end = max(time - origin, last + 1.0 / 30)
    if let heldFrame, end - last > 0.002 {
      let deadline = hostTime() + 2
      while !video.isReadyForMoreMediaData && hostTime() < deadline {
        Thread.sleep(forTimeInterval: 0.005)
      }
      do { try picture(heldFrame, time: origin + end - 0.001) } catch {
        writer.cancelWriting()
        done(error)
        return
      }
    }
    do { try flush(until: origin + end, final: true) } catch {
      writer.cancelWriting()
      done(error)
      return
    }
    writer.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 60000))
    video.markAsFinished()
    audio?.markAsFinished()
    writer.finishWriting { done(self.writer.status == .completed ? nil : self.failure) }
  }
}

enum SaveLocation {
  static let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
  static func read(_ defaults: UserDefaults) -> URL {
    defaults.url(forKey: "recordingFolder") ?? downloads
  }
  static func save(_ folder: URL, in defaults: UserDefaults) {
    defaults.set(folder, forKey: "recordingFolder")
  }
}
