import Foundation

/// The app's two features. Each picks its own provider.
public enum Feature: String, CaseIterable, Sendable {
  case dictation, readAloud
}

/// Stored in settings and used as the Keychain account, so renaming a case resets the choice and
/// loses the saved key.
public enum ProviderID: String, CaseIterable, Codable, Sendable {
  case xai, local
}

/// One provider and the services it supplies. Code outside `Providers/` talks to a provider only
/// through this.
public struct Provider: Identifiable, Sendable {
  public var id: ProviderID
  public var name: String
  /// One line for Settings, such as what it costs and what it needs.
  public var summary: String
  /// What an API key looks like, or nil for a provider that needs none.
  public var keyPlaceholder: String?
  public var transcription: TranscriptionService
  public var cleanup: CleanupService
  public var voice: VoiceService
  /// What each feature has to download first. Empty for a provider that needs nothing.
  public var models: [Feature: any ModelSetup] = [:]

  @MainActor public static subscript(id: ProviderID) -> Provider {
    switch id {
    case .xai: .xAI
    case .local: .local
    }
  }
}

/// A failure a provider reports. `Provider.describe` words it.
public enum ProviderError: Error, Equatable, Sendable {
  case rejectedKey
  case outOfCredit
  case rateLimited
  case unavailable
  /// Anything else, with the provider's own description.
  case failed(String)
}

extension Provider {
  public func describe(_ error: any Error) -> String {
    switch error {
    case ProviderError.rejectedKey: "\(name) rejected the API key"
    case ProviderError.outOfCredit: "\(name) is out of credit"
    case ProviderError.rateLimited: "\(name) is limiting requests. Try again in a moment"
    case ProviderError.unavailable: "\(name) is unavailable"
    case ProviderError.failed(let description): description
    case is URLError: "Couldn’t reach \(name)"
    default: error.localizedDescription
    }
  }
}

// MARK: Transcription

/// Turns one finished recording into text.
public struct TranscriptionService: Sendable {
  /// Called when a recording starts, for whatever would otherwise hold up `transcribe`.
  public var prepare: @Sendable () async -> Void
  public var transcribe: @Sendable (TranscriptionRequest) async throws -> String

  public init(
    prepare: @escaping @Sendable () async -> Void = {},
    transcribe: @escaping @Sendable (TranscriptionRequest) async throws -> String
  ) {
    self.prepare = prepare
    self.transcribe = transcribe
  }
}

public struct TranscriptionRequest: Equatable, Sendable {
  /// The most terms any provider accepts.
  public static let keytermLimit = 100

  /// A mono audio file.
  public var recording: URL
  /// Names and jargon to listen for.
  public var keyterms: [String]
  public var key: String?

  public init(recording: URL, keyterms: [String], key: String?) {
    self.recording = recording
    self.keyterms = Array(keyterms.prefix(Self.keytermLimit))
    self.key = key
  }
}

// MARK: Cleanup

/// Sends one section of a transcript to a language model. `Cleanup` owns the prompt, the sections
/// and the check on each reply.
public struct CleanupService: Sendable {
  /// How many sections to send at once.
  public var concurrency: Int
  public var revise: @Sendable (CleanupRequest) async throws -> String

  public init(concurrency: Int, revise: @escaping @Sendable (CleanupRequest) async throws -> String) {
    self.concurrency = concurrency
    self.revise = revise
  }
}

public struct CleanupRequest: Equatable, Sendable {
  public var prompt: String
  public var text: String
  public var key: String?
}

// MARK: Read aloud

public struct VoiceService: Sendable {
  /// A short list chosen by hand. The first is the default.
  public var voices: [Voice]
  /// The speaking rate as a multiplier, where 1 is normal.
  public var speedRange: ClosedRange<Double>
  public var speak: @Sendable (SpeechRequest) async throws -> any SpeechStream

  public init(
    voices: [Voice], speedRange: ClosedRange<Double>,
    speak: @escaping @Sendable (SpeechRequest) async throws -> any SpeechStream
  ) {
    self.voices = voices
    self.speedRange = speedRange
    self.speak = speak
  }
}

public struct Voice: Hashable, Identifiable, Sendable {
  /// The provider's own name for the voice, stored in settings.
  public var id: String
  public var name: String

  public init(id: String, name: String) {
    self.id = id
    self.name = name
  }
}

public struct SpeechRequest: Equatable, Sendable {
  /// The longest text one reading accepts, in Unicode scalars, which is how xAI may count it.
  public static let maximumCharacters = 60_000

  public var text: String
  public var voice: String
  public var speed: Double
  public var key: String?

  public init(text: String, voice: String, speed: Double, key: String?) {
    self.text = String(text.unicodeScalars.prefix(Self.maximumCharacters))
    self.voice = voice
    self.speed = speed
    self.key = key
  }
}

/// One reading's audio, pulled by a single reader.
///
/// Pulling is the backpressure: while playback is paused the reader stops calling `next()`, and
/// the provider must not read ahead without bound. Every chunk of one stream has the same sample
/// rate and holds at most 100 ms.
public protocol SpeechStream: Sendable {
  /// The next chunk, or nil at the end.
  func next() async throws -> SpeechAudio?
  /// Stops the request and makes a pending `next()` throw. May be called at any time and more than
  /// once.
  func cancel()
}

/// Mono samples in -1...1.
public struct SpeechAudio: Equatable, Sendable {
  public var sampleRate: Int
  public var samples: [Float]

  public init(sampleRate: Int, samples: [Float]) {
    self.sampleRate = sampleRate
    self.samples = samples
  }
}

// MARK: Downloaded models

/// One feature's models on this Mac. Observable, so Settings shows `status` as it changes.
@MainActor public protocol ModelSetup: AnyObject, Sendable {
  var status: ModelStatus { get }
  var parts: [ModelPart] { get }
  /// Downloads what is missing, then loads it. Files that already arrived are kept, so this also
  /// resumes and repairs.
  func download()
  /// Stops a download, keeping the files that finished.
  func cancel()
  func remove()
  /// Whether to load the models ahead of use and hold them in memory.
  func keepLoaded(_ keep: Bool)
}

public enum ModelStatus: Equatable, Sendable {
  case missing
  /// The fraction done.
  case downloading(Double)
  /// On disk and not in memory. The next use loads them.
  case installed
  case loading
  case ready
  case failed(String)
}

public struct ModelPart: Identifiable, Sendable {
  public var id: String { name }
  public var name: String
  public var bytes: Int64
  public var license: String
  public var source: URL
}
