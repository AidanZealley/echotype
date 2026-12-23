import Foundation

/// Everything the user can change, as one value. API keys are not here; they live in the Keychain.
///
/// The property names are the stored format, so renaming one resets that setting.
public struct UserSettings: Codable, Equatable, Sendable {
  public enum OverlayStyle: String, Codable, Sendable {
    /// Grows out of the notch. Displays without one show the capsule.
    case notch
    case capsule
  }

  public enum CapsulePosition: String, Codable, Sendable {
    case top, bottom
  }

  public struct Reading: Codable, Equatable, Sendable {
    public var voice: String
    public var speed: Double

    public init(voice: String, speed: Double) {
      self.voice = voice
      self.speed = speed
    }
  }

  public var dictationProvider = ProviderID.xai
  public var readAloudProvider = ProviderID.xai
  /// Names and jargon that dictation should spell as written here.
  public var keyterms: [String] = []
  /// The chosen microphone, or nil to follow the system's.
  public var inputDeviceID: String?
  /// The voice and speed chosen for each provider, by its id.
  public var reading: [String: Reading] = [:]
  public var overlayStyle = OverlayStyle.notch
  public var capsulePosition = CapsulePosition.bottom
  /// Whether agents may speak without being asked to.
  public var spokenUpdates = true

  public init() {}

  /// Each field falls back to its default on its own, so adding a setting or meeting one that no
  /// longer reads never resets the others.
  public init(from decoder: any Decoder) throws {
    let stored = try decoder.container(keyedBy: CodingKeys.self)
    func read<Value: Decodable>(_ key: CodingKeys, into value: inout Value) {
      if let found = try? stored.decode(Value.self, forKey: key) { value = found }
    }
    read(.dictationProvider, into: &dictationProvider)
    read(.readAloudProvider, into: &readAloudProvider)
    read(.keyterms, into: &keyterms)
    read(.inputDeviceID, into: &inputDeviceID)
    read(.reading, into: &reading)
    read(.overlayStyle, into: &overlayStyle)
    read(.capsulePosition, into: &capsulePosition)
    read(.spokenUpdates, into: &spokenUpdates)
  }

  public func providerID(for feature: Feature) -> ProviderID {
    switch feature {
    case .dictation: dictationProvider
    case .readAloud: readAloudProvider
    }
  }

  /// The voice and speed to use with `provider`: the stored ones where it still offers them.
  public func reading(for provider: Provider) -> Reading {
    let stored = reading[provider.id.rawValue]
    let voices = provider.voice.voices
    return Reading(
      voice: voices.first { $0.id == stored?.voice }?.id ?? voices[0].id,
      speed: stored.map(\.speed).flatMap { provider.voice.speedRange.contains($0) ? $0 : nil } ?? 1)
  }
}
