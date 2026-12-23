import Foundation
import Testing

@testable import EchoTypeCore

@Suite @MainActor struct UserSettingsTests {
  private func decode(_ json: String) throws -> UserSettings {
    try JSONDecoder().decode(UserSettings.self, from: Data(json.utf8))
  }

  @Test("Settings stored by version 0.3 keep every choice that still exists")
  func earlierVersion() throws {
    let settings = try decode(
      """
      {"hotkey":{"keyCode":2,"modifiers":4},"dictationProvider":"xai","readAloudProvider":"local",
       "keyterms":["ShadCN"],"language":"en","inputDeviceID":"BuiltInMicrophoneDevice",
       "readAloudHotkey":{"keyCode":1,"modifiers":4},"reading":{"xai":{"voice":"altair","speed":1.1}},
       "sendReplyRequests":true}
      """)
    var expected = UserSettings()
    expected.readAloudProvider = .local
    expected.keyterms = ["ShadCN"]
    expected.inputDeviceID = "BuiltInMicrophoneDevice"
    expected.reading = ["xai": .init(voice: "altair", speed: 1.1)]
    #expect(settings == expected)
  }

  @Test("One unreadable field resets only itself")
  func unreadableField() throws {
    let settings = try decode(#"{"dictationProvider":"retired","overlayStyle":7,"capsulePosition":"top","keyterms":["Zustand"]}"#)
    #expect(settings.dictationProvider == .xai)
    #expect(settings.overlayStyle == .notch)
    #expect(settings.capsulePosition == .top)
    #expect(settings.keyterms == ["Zustand"])
  }

  @Test("Everything survives being stored")
  func roundTrip() throws {
    var settings = UserSettings()
    settings.dictationProvider = .local
    settings.overlayStyle = .capsule
    settings.capsulePosition = .top
    settings.spokenUpdates = false
    settings.reading = ["local": .init(voice: "af_heart", speed: 1.8)]
    #expect(try JSONDecoder().decode(UserSettings.self, from: JSONEncoder().encode(settings)) == settings)
  }

  @Test("A voice or speed the provider does not offer falls back on its own")
  func reading() {
    var settings = UserSettings()
    #expect(settings.reading(for: .xAI) == .init(voice: "ara", speed: 1))
    settings.reading = ["xai": .init(voice: "retired", speed: 1.2)]
    #expect(settings.reading(for: .xAI) == .init(voice: "ara", speed: 1.2))
    settings.reading = ["xai": .init(voice: "altair", speed: 9)]
    #expect(settings.reading(for: .xAI) == .init(voice: "altair", speed: 1))
  }
}
