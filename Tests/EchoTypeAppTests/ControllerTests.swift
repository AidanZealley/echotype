import AppKit
import Foundation
import Synchronization
import Testing

@testable import EchoTypeApp
@testable import EchoTypeCore

/// A microphone the test speaks for.
private final class FakeRecorder: Recording {
  enum End { case heard, silence, failure }
  private let end = AsyncStream.makeStream(of: End.self)
  let level = 0.0

  func stop() { finish(.heard) }
  func finish(_ result: End) { end.continuation.yield(result) }

  func record(to url: URL, from _: String?, onStart: @escaping @Sendable () -> Void) async throws -> Bool {
    try Data("audio".utf8).write(to: url)
    onStart()
    for await result in end.stream {
      if result == .failure { throw Recorder.Failure.noMicrophone }
      return result == .heard
    }
    throw CancellationError()
  }
}

@MainActor private final class FakePlayer: ReadingPlayback {
  var level = 0.0
  var started = false, paused = false, stopped = false
  var played: [Float] = []
  func start(sampleRate _: Int) { started = true }
  func pause() { paused = true }
  func resume() { paused = false }
  func schedule(_ samples: [Float]) async throws { played += samples }
  func finished() async throws {}
  func stop() { stopped = true }
}

private final class FakeSpeech: SpeechStream {
  let audio = AsyncThrowingStream.makeStream(of: SpeechAudio.self)
  func next() async throws -> SpeechAudio? {
    for try await chunk in audio.stream { return chunk }
    try Task.checkCancellation()
    return nil
  }
  func cancel() { audio.continuation.finish() }
}

/// A value shared with the provider's closures.
private final class Shared<Value: Sendable>: Sendable {
  private let mutex: Mutex<Value>
  init(_ value: Value) { mutex = Mutex(value) }
  var value: Value {
    get { mutex.withLock { $0 } }
    set { mutex.withLock { $0 = newValue } }
  }
  func update(_ change: (inout Value) -> Void) { mutex.withLock { change(&$0) } }
}

@MainActor private final class Fixture {
  let store = SettingsStore(defaults: nil)
  var recorders: [FakeRecorder] = []
  let player = FakePlayer()
  let speech = FakeSpeech()
  var isFocused = true
  var clipboard = "before"
  var pasted: [String] = []
  let transcription = Shared<Result<String, ProviderError>>(.success("hello there"))
  let recordings = Shared<[URL]>([])
  let prepared = Shared(0)
  let spoken = Shared<[SpeechRequest]>([])
  private(set) var controller: Controller!

  init(keys: [ProviderID: String] = [.xai: "key"], noticeTime: Duration = .seconds(60)) {
    let field = Destination(
      application: AXUIElementCreateApplication(1), window: AXUIElementCreateApplication(2),
      target: AXUIElementCreateApplication(3), pid: 1)
    let provider = Provider(
      id: .xai, name: "xAI", summary: "", keyPlaceholder: "xai-…",
      transcription: TranscriptionService(prepare: { [prepared] in prepared.value += 1 }) { [transcription, recordings] request in
        recordings.update { $0.append(request.recording) }
        return try transcription.value.get()
      },
      cleanup: CleanupService(concurrency: 1) { $0.text.capitalized },
      voice: VoiceService(voices: [Voice(id: "ara", name: "Ara")], speedRange: 0.7...1.5) { [spoken, speech] request in
        spoken.update { $0.append(request) }
        return speech
      })
    var count = 0
    controller = Controller(
      store: store, keys: KeyStore(keys: keys),
      system: .init(
        provider: { _ in provider },
        recorder: { [unowned self] in
          recorders.append(FakeRecorder())
          return recorders.last!
        },
        player: { [player] in player },
        focus: DestinationFocus(lookup: { [unowned self] in isFocused ? field : nil }),
        clipboard: Clipboard(
          access: .init(
            count: { count }, save: { [] }, restore: { _ in }, read: { "selected text" },
            write: { [unowned self] in clipboard = $0; count += 1 },
            post: { [unowned self] key, _ in
              if key == 9 { pasted.append(clipboard) }
              if key == 8 { count += 1 }
            }, wait: { _ in })),
        noticeTime: (noticeTime, noticeTime)))
  }

  /// Follows the controller until it says what the test expects.
  func until(_ done: @escaping @MainActor (Controller.Activity) -> Bool) async {
    for await isDone in Observations({ [controller] in done(controller!.activity) }) where isDone { return }
  }

  /// The overlay goes just before the paste, so this waits for the paste itself.
  func untilPasted() async -> [String] {
    for _ in 0..<1000 where pasted.isEmpty { await Task.yield() }
    return pasted
  }

  func startRecording() async {
    controller.dictate()
    await until { if case .recording(_, .some) = $0 { true } else { false } }
  }
}

extension Controller.Activity {
  fileprivate var isIdle: Bool { if case .idle = self { true } else { false } }
  fileprivate var notice: Controller.Notice? { if case .notice(let notice) = self { notice } else { nil } }
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct DictationTests {
  @Test("A dictation is recorded, transcribed, cleaned and pasted, and its recording deleted")
  func dictation() async throws {
    let fixture = Fixture()
    await fixture.startRecording()
    fixture.controller.dictate()
    await fixture.until(\.isIdle)
    #expect(await fixture.untilPasted() == ["Hello There"])
    #expect(fixture.controller.lastDictation == "Hello There")
    let recording = try #require(fixture.recordings.value.first)
    #expect(!FileManager.default.fileExists(atPath: recording.path))
  }

  @Test("The provider gets ready while the user is still talking")
  func preparation() async {
    let fixture = Fixture()
    await fixture.startRecording()
    for _ in 0..<1000 where fixture.prepared.value == 0 { await Task.yield() }
    #expect(fixture.prepared.value == 1)
    #expect(fixture.recordings.value.isEmpty)
    fixture.controller.cancel()
  }

  @Test("With no field to paste into, it offers a copy")
  func copy() async {
    let fixture = Fixture()
    fixture.isFocused = false
    await fixture.startRecording()
    fixture.controller.dictate()
    await fixture.until { $0.notice?.action == .copy }
    #expect(fixture.pasted.isEmpty)
    fixture.controller.copyLastDictation()
    await fixture.until { $0.notice?.message == "Copied" }
    for _ in 0..<100 where fixture.clipboard == "before" { await Task.yield() }
    #expect(fixture.clipboard == "Hello There")
  }

  @Test("A failed transcription keeps the recording, and trying again uses it")
  func retry() async throws {
    let fixture = Fixture()
    fixture.transcription.value = .failure(.outOfCredit)
    await fixture.startRecording()
    fixture.controller.dictate()
    await fixture.until { $0.notice?.action == .retry }
    #expect(fixture.controller.activity.notice?.message == "xAI is out of credit")
    let recording = try #require(fixture.controller.failedRecording)
    #expect(FileManager.default.fileExists(atPath: recording.path))

    fixture.transcription.value = .success("second time lucky")
    fixture.controller.retry()
    await fixture.until(\.isIdle)
    #expect(await fixture.untilPasted() == ["Second Time Lucky"])
    #expect(fixture.controller.failedRecording == nil)
    #expect(!FileManager.default.fileExists(atPath: recording.path))
  }

  @Test("Launching deletes abandoned recordings but not one another copy may be making")
  func abandonedRecordings() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let old = folder.appending(path: "old.m4a"), recent = folder.appending(path: "recent.m4a")
    for file in [old, recent] { try Data("audio".utf8).write(to: file) }
    try FileManager.default.setAttributes([.modificationDate: Date.now - 7200], ofItemAtPath: old.path)
    Controller.removeAbandoned(in: folder)
    #expect(!FileManager.default.fileExists(atPath: old.path))
    #expect(FileManager.default.fileExists(atPath: recent.path))
  }

  @Test("Escape while trying again keeps the recording")
  func cancelledRetry() async throws {
    let fixture = Fixture()
    fixture.transcription.value = .failure(.outOfCredit)
    await fixture.startRecording()
    fixture.controller.dictate()
    await fixture.until { $0.notice != nil }
    let recording = try #require(fixture.controller.failedRecording)
    fixture.controller.retry()
    fixture.controller.cancel()
    for _ in 0..<100 { await Task.yield() }
    #expect(FileManager.default.fileExists(atPath: recording.path))
    #expect(fixture.controller.failedRecording == recording)
  }

  @Test("Starting a new dictation forgets a failed one")
  func forgetsFailure() async throws {
    let fixture = Fixture()
    fixture.transcription.value = .failure(.unavailable)
    await fixture.startRecording()
    fixture.controller.dictate()
    await fixture.until { $0.notice?.action == .retry }
    let recording = try #require(fixture.controller.failedRecording)
    await fixture.startRecording()
    #expect(fixture.controller.failedRecording == nil)
    #expect(!FileManager.default.fileExists(atPath: recording.path))
    fixture.controller.cancel()
  }

  @Test("Escape throws the recording away")
  func cancel() async {
    let fixture = Fixture()
    await fixture.startRecording()
    fixture.controller.cancel()
    #expect(fixture.controller.activity.isIdle)
    try? await Task.sleep(for: .milliseconds(50))
    #expect(fixture.controller.activity.isIdle)
    #expect(fixture.recordings.value.isEmpty)
    #expect(fixture.pasted.isEmpty)
  }

  @Test("Silence and microphone trouble are explained", arguments: [
    (FakeRecorder.End.silence, "Nothing heard"), (.failure, "No microphone found"),
  ])
  fileprivate func trouble(end: FakeRecorder.End, message: String) async {
    let fixture = Fixture()
    await fixture.startRecording()
    fixture.recorders[0].finish(end)
    await fixture.until { $0.notice?.message == message }
  }

  @Test("A missing key is explained before anything is recorded")
  func missingKey() async {
    let fixture = Fixture(keys: [:])
    fixture.controller.dictate()
    #expect(fixture.controller.activity.notice?.message == "Add your xAI API key in Settings")
    #expect(fixture.recorders.isEmpty)
  }

  @Test("A notice goes away by itself")
  func noticeFades() async {
    let fixture = Fixture(keys: [:], noticeTime: .milliseconds(20))
    fixture.controller.dictate()
    await fixture.until(\.isIdle)
  }
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct ReadingTests {
  private let chunk = SpeechAudio(sampleRate: 24_000, samples: [0.5])

  private func startReading(_ fixture: Fixture) async -> Reader? {
    fixture.speech.audio.continuation.yield(chunk)
    await fixture.until { if case .reading(let reader) = $0 { reader.startedAt != nil } else { false } }
    guard case .reading(let reader) = fixture.controller.activity else { return nil }
    return reader
  }

  @Test("The selection is read with the chosen voice, to the end")
  func selection() async {
    let fixture = Fixture()
    fixture.store.settings.reading = ["xai": .init(voice: "ara", speed: 1.1)]
    fixture.controller.readSelection()
    _ = await startReading(fixture)
    fixture.speech.audio.continuation.finish()
    await fixture.until(\.isIdle)
    #expect(fixture.spoken.value == [SpeechRequest(text: "selected text", voice: "ara", speed: 1.1, key: "key")])
    #expect(fixture.player.played == [0.5] && fixture.player.stopped)
  }

  @Test("Space pauses and resumes, and the hotkey stops")
  func pause() async throws {
    let fixture = Fixture()
    #expect(fixture.controller.speak("Hello") == .accepted)
    let reader = try #require(await startReading(fixture))
    fixture.controller.togglePause()
    #expect(fixture.player.paused && reader.pausedAt != nil)
    fixture.controller.togglePause()
    #expect(!fixture.player.paused && reader.pausedAt == nil)
    fixture.controller.readSelection()
    #expect(fixture.controller.activity.isIdle)
    for _ in 0..<1000 where !fixture.player.stopped { await Task.yield() }
    #expect(fixture.player.stopped)
  }

  @Test("A provider failure part way through is explained")
  func failure() async {
    let fixture = Fixture()
    _ = fixture.controller.speak("Hello")
    _ = await startReading(fixture)
    fixture.speech.audio.continuation.finish(throwing: ProviderError.rateLimited)
    await fixture.until { $0.notice?.message == "xAI is limiting requests. Try again in a moment" }
  }

  @Test("An update nobody asked for interrupts nothing, and can be turned off")
  func unprompted() async {
    let fixture = Fixture()
    #expect(fixture.controller.speak("Finished", unprompted: true) == .accepted)
    _ = await startReading(fixture)
    #expect(fixture.controller.speak("Also finished", unprompted: true) == .busy)
    fixture.controller.cancel()
    fixture.store.settings.spokenUpdates = false
    #expect(fixture.controller.speak("Finished", unprompted: true) == .muted)
    #expect(fixture.controller.activity.isIdle)
    #expect(fixture.controller.speak("The reply you asked for") == .accepted)
    fixture.controller.cancel()
  }

  @Test("An agent cannot speak over a dictation, and a dictation stops a reading")
  func dictationWins() async {
    let fixture = Fixture()
    #expect(fixture.controller.speak("First") == .accepted)
    _ = await startReading(fixture)
    await fixture.startRecording()
    #expect(fixture.controller.speak("Second") == .busy)
    fixture.controller.cancel()
  }
}
