import AVFoundation
import EchoTypeCore

/// Records the microphone to a file for one dictation, then is thrown away.
///
/// `AVCaptureSession` rather than `AVAudioRecorder` or `AVAudioEngine`: the recorder cannot choose
/// a microphone, and the engine restarts itself whenever a Bluetooth headset changes profile, which
/// opening its microphone does. The session belongs to `queue`, because starting and stopping it
/// block.
final class Recorder: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
  enum Failure: LocalizedError {
    case microphoneDenied, noMicrophone

    var errorDescription: String? {
      switch self {
      case .microphoneDenied: "Allow the microphone in System Settings"
      case .noMicrophone: "No microphone found"
      }
    }
  }

  /// A forgotten recording stops here and is transcribed like any other.
  private static let limit = CMTime(seconds: 20 * 60, preferredTimescale: 1)

  private let queue = DispatchQueue(label: "com.aidanzealley.echotype.recorder")
  private let session = AVCaptureSession()
  private let output = AVCaptureAudioFileOutput()
  private var onStart: @Sendable () -> Void = {}
  private var recording: CheckedContinuation<Bool, any Error>?
  private var stopped = false

  /// Loudness now, from 0 to 1.
  var level: Double {
    output.connections.first?.audioChannels.first.map { Loudness.level(decibels: Double($0.averagePowerLevel)) } ?? 0
  }

  /// Records until `stop()`, the time limit or the microphone going away, and returns whether there
  /// is anything in the file. Cancelling the task also stops it.
  func record(to url: URL, from deviceID: String?, onStart: @escaping @Sendable () -> Void) async throws -> Bool {
    guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Failure.microphoneDenied }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        queue.async { self.start(url, deviceID, onStart, continuation) }
      }
    } onCancel: {
      stop()
    }
  }

  @objc func stop() {
    queue.async {
      self.stopped = true
      if self.recording != nil { self.output.stopRecording() }
    }
  }

  private func start(
    _ url: URL, _ deviceID: String?, _ onStart: @escaping @Sendable () -> Void,
    _ continuation: CheckedContinuation<Bool, any Error>
  ) {
    guard !stopped else { return continuation.resume(returning: false) }
    do {
      // The chosen microphone may be unplugged, so fall back to the system's.
      guard let device = deviceID.flatMap(AVCaptureDevice.init(uniqueID:)) ?? .default(for: .audio) else {
        throw Failure.noMicrophone
      }
      session.addInput(try AVCaptureDeviceInput(device: device))
      session.addOutput(output)
      // Speech models listen at 16 kHz, and a compressed file uploads quickly on a slow connection.
      output.audioSettings = [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 48_000,
      ]
      output.maxRecordedDuration = Self.limit
      let center = NotificationCenter.default
      center.addObserver(self, selector: #selector(stop), name: AVCaptureDevice.wasDisconnectedNotification, object: device)
      center.addObserver(self, selector: #selector(stop), name: AVCaptureSession.runtimeErrorNotification, object: session)
      self.onStart = onStart
      recording = continuation
      session.startRunning()
      output.startRecording(to: url, outputFileType: .m4a, recordingDelegate: self)
    } catch {
      continuation.resume(throwing: error)
    }
  }

  func fileOutput(_: AVCaptureFileOutput, didStartRecordingTo _: URL, from _: [AVCaptureConnection]) {
    queue.async { self.onStart() }
  }

  func fileOutput(_: AVCaptureFileOutput, didFinishRecordingTo _: URL, from _: [AVCaptureConnection], error: (any Error)?) {
    // Reaching the limit or losing the microphone reports an error for a file that is fine.
    let isUsable = error == nil || (error as? NSError)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
    queue.async {
      self.session.stopRunning()
      if let error, !isUsable, !self.stopped {
        self.recording?.resume(throwing: error)
      } else {
        self.recording?.resume(returning: isUsable)
      }
      self.recording = nil
    }
  }
}
