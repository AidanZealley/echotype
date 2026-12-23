import EchoTypeCore
import Foundation
import Observation

/// One reading: pulls speech from the provider and plays it. Cancelling the task in `run()` stops
/// both.
@MainActor @Observable final class Reader {
  /// When the audio began, moved later by every pause so that the time since is the time spent
  /// reading. Nil until there is audio.
  private(set) var startedAt: Date?
  private(set) var pausedAt: Date?
  @ObservationIgnored private let player: any ReadingPlayback

  init(player: any ReadingPlayback) { self.player = player }

  var level: Double { pausedAt == nil ? player.level : 0 }

  func run(_ open: () async throws -> any SpeechStream) async throws {
    let stream = try await open()
    defer {
      stream.cancel()
      player.stop()
    }
    try Task.checkCancellation()
    // The player takes half a second of audio at a time, so a paused reading stops asking for more.
    while let audio = try await stream.next() {
      if startedAt == nil {
        try player.start(sampleRate: audio.sampleRate)
        startedAt = .now
        if pausedAt != nil { player.pause() }
      }
      try await player.schedule(audio.samples)
    }
    try await player.finished()
  }

  func togglePause() {
    if let pausedAt {
      startedAt = startedAt.map { $0 + Date.now.timeIntervalSince(max($0, pausedAt)) }
      self.pausedAt = nil
      player.resume()
    } else {
      pausedAt = .now
      player.pause()
    }
  }
}
