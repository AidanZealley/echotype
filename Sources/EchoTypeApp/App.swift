import AppKit
import EchoTypeCore
import ServiceManagement
import SwiftUI

struct EchoTypeApp: App {
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate

  var body: some Scene {
    MenuBarExtra("EchoType", systemImage: "waveform") {
      let controller = delegate.controller
      @Bindable var store = delegate.store
      if let problem = Feature.allCases.lazy.compactMap(controller.problem).first {
        Text(problem)
        Divider()
      }
      Button("Copy Last Dictation", action: controller.copyLastDictation)
        .disabled(controller.lastDictation == nil)
      if controller.failedRecording != nil {
        Button("Transcribe Last Recording Again", action: controller.retry)
      }
      Divider()
      Toggle("Spoken Updates", isOn: $store.settings.spokenUpdates)
      Button("Settings…", action: delegate.settings.show).keyboardShortcut(",")
      Button("Quit EchoType") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
  }
}

/// Creates the parts of the app and starts them.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  let store = SettingsStore()
  let controller: Controller
  let settings: SettingsWindow
  private let overlay: OverlayPanel

  override init() {
    let keys = KeyStore()
    controller = Controller(store: store, keys: keys)
    settings = SettingsWindow(store: store, keys: keys)
    overlay = OverlayPanel(controller: controller, store: store)
  }

  func applicationDidFinishLaunching(_: Notification) {
    // Shows the system's own request the first time. Pasting and finding the focused field need it.
    // The key is the value of kAXTrustedCheckOptionPrompt, which Swift 6 rejects as a mutable global.
    AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    controller.start()
    Task { await overlay.follow() }
    claimLoginItem()
  }

  /// Opening the app while it is running, which also reaches the settings when the menu bar has no
  /// room for the icon.
  func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
    settings.show()
    return false
  }

  /// `SMAppService.mainApp` answers `status` by bundle identifier, but the login item launches the
  /// copy that last registered it. One enabled from a development build would launch that, so the
  /// installed copy registers again at launch while the item is enabled.
  private func claimLoginItem() {
    guard Bundle.main.bundlePath == "/Applications/EchoType.app" else { return }
    Task.detached {
      if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.register() }
    }
  }
}
