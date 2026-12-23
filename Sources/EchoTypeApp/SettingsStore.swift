import EchoTypeCore
import Foundation
import Observation

/// The app's settings, read from `UserDefaults` at launch and written back on every change.
@MainActor @Observable final class SettingsStore {
  /// Renaming this key would reset every install's settings.
  private static let key = "settings"
  @ObservationIgnored private let defaults: UserDefaults?

  var settings: UserSettings {
    didSet { defaults?.set(try? JSONEncoder().encode(settings), forKey: Self.key) }
  }

  /// Tests pass nil, which keeps settings in memory.
  init(defaults: UserDefaults? = .standard) {
    self.defaults = defaults
    let stored = defaults?.data(forKey: Self.key)
    settings = stored.flatMap { try? JSONDecoder().decode(UserSettings.self, from: $0) } ?? UserSettings()
  }
}
