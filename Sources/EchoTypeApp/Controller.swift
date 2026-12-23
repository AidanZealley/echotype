import AppKit
import EchoTypeCore
import Observation

/// Owns what EchoType is doing. The hotkeys, the menu, the overlay and agents ask it to do things
/// or show what it says; none of them keeps its own version.
@MainActor @Observable final class Controller {
  enum Activity {
    case idle
    /// `since` is nil until the microphone is live.
    case recording(any Recording, since: Date?)
    /// Transcribing and cleaning up, up to the paste.
    case transcribing
    case reading(Reader)
    /// Something to tell the user, for a few seconds.
    case notice(Notice)
  }

  struct Notice: Equatable {
    enum Action: Equatable { case copy, retry }
    var message: String
    var symbol = "exclamationmark.triangle.fill"
    var action: Action?
  }

  /// What reaches outside the app, so that tests can stand in for it.
  @MainActor struct System {
    var provider: @MainActor (ProviderID) -> Provider = { Provider[$0] }
    var recorder: @MainActor () -> any Recording = { Recorder() }
    var player: @MainActor () -> any ReadingPlayback = { SpeechPlayer() }
    var focus = DestinationFocus()
    var clipboard = Clipboard()
    /// How long a notice stays, with and without something to click.
    var noticeTime: (plain: Duration, clickable: Duration) = (.seconds(4), .seconds(8))
  }

  private(set) var activity = Activity.idle { didSet { claimKeys() } }
  /// Kept in memory only.
  private(set) var lastDictation: String?
  /// A recording that could not be transcribed, kept until it is or until the next one starts.
  private(set) var failedRecording: URL?

  private let store: SettingsStore
  private let keys: KeyStore
  private let system: System
  /// The one task behind `activity`. Replacing it cancels what it was doing.
  @ObservationIgnored private var work: Task<Void, Never>?
  @ObservationIgnored private var hotkeys: Hotkeys?
  private static let recordings = URL.temporaryDirectory.appending(
    path: "com.aidanzealley.echotype.recordings", directoryHint: .isDirectory)

  init(store: SettingsStore, keys: KeyStore, system: System = System()) {
    self.store = store
    self.keys = keys
    self.system = system
  }

  /// Starts listening for the hotkeys and for agents, and loads the chosen on-device models.
  func start() {
    Self.removeAbandoned(in: Self.recordings)
    hotkeys = Hotkeys { [weak self] key in
      switch key {
      case .dictate: self?.dictate()
      case .read: self?.readSelection()
      case .escape: self?.cancel()
      case .space: self?.togglePause()
      }
    }
    claimKeys()
    SpeechAdmission.listen { [weak self] in self?.speak($0, unprompted: $1) ?? .busy }
    Task { [store, system] in
      for await settings in Observations({ store.settings }) {
        for feature in Feature.allCases {
          for id in ProviderID.allCases {
            system.provider(id).models[feature]?.keepLoaded(settings.providerID(for: feature) == id)
          }
        }
      }
    }
  }

  private func claimKeys() {
    hotkeys?.active =
      switch activity {
      case .idle, .notice: [.dictate, .read]
      case .recording, .transcribing: [.dictate, .read, .escape]
      case .reading: [.dictate, .read, .escape, .space]
      }
  }

  // MARK: What the user can ask for

  /// Starts a dictation, or finishes the one being recorded.
  func dictate() {
    switch activity {
    case .recording(let recorder, _): recorder.stop()
    case .transcribing: break
    case .idle, .reading, .notice: record()
    }
  }

  /// Reads the selected text aloud, or stops reading.
  func readSelection() {
    switch activity {
    case .recording, .transcribing: break
    case .reading: cancel()
    case .idle, .notice:
      read { [system] in
        guard let text = await system.clipboard.copySelection() else { throw NothingSelected() }
        return text
      }
    }
  }

  /// Reads an agent's text aloud. What the user asked for replaces any reading under way, but never
  /// a dictation, so an agent does not talk over them. An update they did not ask for interrupts
  /// nothing, and they can turn those off.
  func speak(_ text: String, unprompted: Bool = false) -> SpeechDelivery.Outcome {
    if unprompted, !store.settings.spokenUpdates { return .muted }
    switch activity {
    case .recording, .transcribing: return .busy
    case .reading, .notice: if unprompted { return .busy }
    case .idle: break
    }
    read { text }
    return .accepted
  }

  func cancel() {
    work?.cancel()
    activity = .idle
  }

  func togglePause() {
    if case .reading(let reader) = activity { reader.togglePause() }
  }

  func copyLastDictation() {
    guard let lastDictation else { return }
    system.clipboard.copy(lastDictation)
    switch activity {
    case .idle, .notice: show(Notice(message: "Copied", symbol: "checkmark"))
    case .recording, .transcribing, .reading: break
    }
  }

  /// Tries a recording that could not be transcribed again, with whichever provider is chosen now.
  func retry() {
    guard let recording = failedRecording else { return }
    if let problem = problem(with: .dictation) { return show(Notice(message: problem, action: .retry)) }
    begin(.transcribing) { [self] in try await transcribe(recording) }
  }

  /// Why a feature cannot be used until the user changes something, or nil.
  func problem(with feature: Feature) -> String? {
    let provider = system.provider(store.settings.providerID(for: feature))
    if provider.keyPlaceholder != nil, let keys = keys.keys, keys[provider.id] == nil {
      return "Add your \(provider.name) API key in Settings"
    }
    return switch provider.models[feature]?.status {
    case .missing: "Download the \(provider.name) models in Settings"
    case .downloading: "The \(provider.name) models are still downloading"
    case nil, .installed, .loading, .ready, .failed: nil
    }
  }

  // MARK: Dictation

  private func record() {
    if let problem = problem(with: .dictation) { return show(Notice(message: problem)) }
    forgetFailedRecording()
    let settings = store.settings
    // Whatever the provider can do ahead of time happens while the user is talking: connecting, or
    // loading models that were unloaded to free memory.
    let provider = system.provider(settings.dictationProvider)
    Task { await provider.transcription.prepare() }
    provider.models[.dictation]?.keepLoaded(true)
    // Asking for the focused field early lets apps such as Electron's build what answers it.
    _ = system.focus.capture()
    let recorder = system.recorder()
    let file = Self.recordings.appending(path: "\(UUID().uuidString).m4a")
    begin(.recording(recorder, since: nil)) { [self] in
      let heard: Bool
      do {
        // Every time, because the system clears out temporary folders while the app runs.
        try FileManager.default.createDirectory(at: Self.recordings, withIntermediateDirectories: true)
        heard = try await recorder.record(to: file, from: settings.inputDeviceID) { [weak self] in
          Task { @MainActor in
            if let self, case .recording(let current, _) = self.activity, current === recorder {
              self.activity = .recording(recorder, since: .now)
            }
          }
        }
        try Task.checkCancellation()
      } catch {
        try? FileManager.default.removeItem(at: file)
        throw error
      }
      guard heard else { throw NothingHeard() }
      activity = .transcribing
      try await transcribe(file)
    }
  }

  private func transcribe(_ recording: URL) async throws {
    // Where the text goes is decided when the user stops talking, not when it is ready.
    let destination = system.focus.capture()
    let settings = store.settings
    let provider = system.provider(settings.dictationProvider)
    let key = await keys.key(for: provider.id)
    let transcript: String
    do {
      transcript = try await provider.transcription.transcribe(
        TranscriptionRequest(recording: recording, keyterms: settings.keyterms, key: key))
      try Task.checkCancellation()
    } catch {
      if Task.isCancelled {
        // One being tried again stays, since the menu still offers it.
        if recording != failedRecording { try? FileManager.default.removeItem(at: recording) }
        throw CancellationError()
      }
      failedRecording = recording
      return show(Notice(message: provider.describe(error), action: .retry))
    }
    failedRecording = nil
    try? FileManager.default.removeItem(at: recording)
    let text = await Cleanup.clean(transcript, with: provider.cleanup, key: key)
    try Task.checkCancellation()
    guard !text.isEmpty else { throw NothingHeard() }
    lastDictation = text
    if let destination = destination ?? system.focus.capture(),
      await system.clipboard.insert(
        text, into: destination, verify: system.focus.isFocused, onPaste: { self.activity = .idle })
    {
      return
    }
    try Task.checkCancellation()
    let reason = AXIsProcessTrusted() ? "No text field selected" : "Allow Accessibility to paste"
    show(Notice(message: reason, symbol: "text.cursor", action: .copy))
  }

  /// Deletes what a crash or a quit left behind. Anything touched in the last hour stays, because
  /// another running copy of EchoType may still be using it.
  static func removeAbandoned(in folder: URL) {
    let files = try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
    for file in files ?? [] {
      let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
      if let modified, modified < .now - 3600 { try? FileManager.default.removeItem(at: file) }
    }
  }

  private func forgetFailedRecording() {
    guard let recording = failedRecording else { return }
    try? FileManager.default.removeItem(at: recording)
    failedRecording = nil
  }

  // MARK: Reading

  private func read(_ text: @escaping @MainActor () async throws -> String) {
    if let problem = problem(with: .readAloud) { return show(Notice(message: problem)) }
    let settings = store.settings
    let provider = system.provider(settings.readAloudProvider)
    let reader = Reader(player: system.player())
    begin(.reading(reader)) { [self] in
      do {
        try await reader.run {
          let text = try await text()
          let choice = settings.reading(for: provider)
          return try await provider.voice.speak(
            SpeechRequest(text: text, voice: choice.voice, speed: choice.speed, key: await keys.key(for: provider.id)))
        }
      } catch {
        try Task.checkCancellation()
        return show(Notice(message: provider.describe(error)))
      }
      activity = .idle
    }
  }

  // MARK: Activity

  /// Replaces whatever is going on. `operation` moves `activity` on itself; if it throws, the user
  /// is told why. A cancelled operation says nothing, because something else owns `activity` by then.
  private func begin(_ activity: Activity, _ operation: @escaping @MainActor () async throws -> Void) {
    work?.cancel()
    self.activity = activity
    work = Task {
      do { try await operation() } catch {
        if !Task.isCancelled { show(Notice(message: error.localizedDescription)) }
      }
    }
  }

  private func show(_ notice: Notice) {
    begin(.notice(notice)) { [self] in
      try await Task.sleep(for: notice.action == nil ? system.noticeTime.plain : system.noticeTime.clickable)
      activity = .idle
    }
  }
}

/// One recording of the microphone.
protocol Recording: AnyObject, Sendable {
  var level: Double { get }
  func record(to url: URL, from deviceID: String?, onStart: @escaping @Sendable () -> Void) async throws -> Bool
  func stop()
}

extension Recorder: Recording {}

private struct NothingHeard: LocalizedError { var errorDescription: String? { "Nothing heard" } }
private struct NothingSelected: LocalizedError { var errorDescription: String? { "Nothing selected" } }
