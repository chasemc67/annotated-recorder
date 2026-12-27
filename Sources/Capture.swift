import AVFoundation
import ScreenCaptureKit

// Startup and shutdown are sequential. Media state is confined to queue.
final class Capture: NSObject, @unchecked Sendable, SCStreamDelegate, SCStreamOutput,
  AVCaptureAudioDataOutputSampleBufferDelegate
{
  private let queue = DispatchQueue(label: "recorder.media", qos: .userInitiated)
  private var stream: SCStream?
  private var session: AVCaptureSession?
  private var movie: Movie?
  private var timer: DispatchSourceTimer?
  private var micGain: Float = 1
  private var gameGain: Float = 0.5
  private var peaks: [Float] = [0, 0]
  private var failed = false
  private var micExpected = false
  private var systemExpected = false
  private var began = 0.0
  var levels: (Float, Float) -> Void = { _, _ in }
  var issue: (String) -> Void = { _ in }

  func gains(_ mic: Double, _ game: Double) {
    queue.async {
      self.micGain = Float(mic)
      self.gameGain = Float(game)
    }
  }

  func start(device: AVCaptureDevice?, region: Region?, system: Bool, panel: Int, url: URL)
    async throws
  {
    if let device {
      guard await AVCaptureDevice.requestAccess(for: .audio) else {
        throw Problem("Allow Microphone in Privacy & Security, or turn off the mic.")
      }
      let input = try AVCaptureDeviceInput(device: device)
      let output = AVCaptureAudioDataOutput()
      let session = AVCaptureSession()
      guard session.canAddInput(input) else { throw Problem("Cannot open this microphone.") }
      session.addInput(input)
      guard session.canAddOutput(output) else { throw Problem("Cannot read microphone audio.") }
      session.addOutput(output)
      output.audioSettings = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
        AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
      ]
      output.setSampleBufferDelegate(self, queue: queue)
      self.session = session
      session.startRunning()
      guard session.isRunning else { throw Problem("Microphone unavailable.") }
    }
    if let region {
      let available = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: false)
      guard let display = available.displays.first(where: { $0.displayID == region.display }) else {
        throw Problem("Display unavailable. Select the area again.")
      }
      let excluded = available.windows.filter { Int($0.windowID) == panel }
      let filter = SCContentFilter(display: display, excludingWindows: excluded)
      let config = SCStreamConfiguration()
      (config.width, config.height) = region.pixels
      config.sourceRect = region.crop
      config.showsCursor = true
      config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
      config.queueDepth = 6
      config.pixelFormat = kCVPixelFormatType_32BGRA
      config.capturesAudio = system
      config.excludesCurrentProcessAudio = true
      config.sampleRate = rate
      config.channelCount = 2
      let stream = SCStream(filter: filter, configuration: config, delegate: self)
      try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
      if system { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
      let writer = try Movie(
        url: url, width: config.width, height: config.height, sound: device != nil || system)
      queue.sync {
        self.movie = writer
        self.micExpected = device != nil
        self.systemExpected = system
      }
      self.stream = stream
      try await stream.startCapture()
    }
    queue.sync {
      began = hostTime()
      let ticker = DispatchSource.makeTimerSource(queue: queue)
      ticker.schedule(deadline: .now(), repeating: .milliseconds(70))
      ticker.setEventHandler { [weak self] in self?.tick() }
      timer = ticker
      ticker.resume()
    }
  }

  private func tick() {
    let now = hostTime()
    if let movie, movie.origin == nil && now - began > 5 {
      report("No frames. Check Screen Recording access.")
    }
    do { try movie?.flush(until: now - 0.45) } catch { report(error.localizedDescription) }
    let values = peaks
    peaks = peaks.map { $0 * 0.65 }
    DispatchQueue.main.async { self.levels(values[0], values[1]) }
  }

  private func report(_ message: String) {
    guard !failed else { return }
    failed = true
    DispatchQueue.main.async { self.issue(message) }
  }

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    queue.async { self.report(error.localizedDescription) }
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    guard buffer.isValid, !failed else { return }
    if type == .audio {
      receive(buffer, mic: false)
      return
    }
    guard type == .screen, let pixel = buffer.imageBuffer,
      let info = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]],
      let status = info.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue
    else { return }
    do { try movie?.picture(pixel, time: buffer.presentationTimeStamp.seconds) } catch {
      report(error.localizedDescription)
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    receive(buffer, mic: true)
  }

  private func receive(_ buffer: CMSampleBuffer, mic: Bool) {
    guard buffer.numSamples > 0, !failed else { return }
    guard var data = samples(buffer) else {
      report("Unsupported audio format. Try another input.")
      return
    }
    let gain = mic ? micGain : gameGain
    let index = mic ? 0 : 1
    for i in data.indices {
      data[i] *= gain
      peaks[index] = max(peaks[index], abs(data[i]))
    }
    var t = buffer.presentationTimeStamp.seconds
    let now = hostTime()
    if !t.isFinite || abs(t - now) > 2 { t = now - Double(data.count) / Double(rate) }
    movie?.mix(data, time: t, mic: mic)
  }

  func stop(discard: Bool = false) async throws -> String {
    let end = hostTime()
    if let stream {
      try? await stream.stopCapture()
      self.stream = nil
    }
    session?.stopRunning()
    session = nil
    return try await withCheckedThrowingContinuation { continuation in
      queue.async {
        self.timer?.cancel()
        self.timer = nil
        guard let movie = self.movie else {
          continuation.resume(returning: "")
          return
        }
        self.movie = nil
        if discard {
          movie.writer.cancelWriting()
          continuation.resume(returning: "")
          return
        }
        var missing = [String]()
        if self.micExpected && movie.micFrames == 0 { missing.append("mic") }
        if self.systemExpected && movie.systemFrames == 0 { missing.append("system") }
        let warning = missing.isEmpty ? "" : "No \(missing.joined(separator:" or ")) samples."
        movie.finish(at: end) { error in
          if let error {
            continuation.resume(throwing: error)
          } else {
            continuation.resume(returning: warning)
          }
        }
      }
    }
  }
}
