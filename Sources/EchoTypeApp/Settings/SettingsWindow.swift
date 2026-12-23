import AppKit
import SwiftUI

/// The settings, as a standard toolbar of tabs.
///
/// An AppKit window rather than SwiftUI's `Settings` scene, which forbids its window from joining a
/// full-screen space, so opening it from a full-screen app switched away to the desktop. This one
/// opens over whatever is on screen, and the app needs no Dock icon to show it.
@MainActor final class SettingsWindow {
  private let store: SettingsStore
  private let keys: KeyStore
  private lazy var window = makeWindow()

  init(store: SettingsStore, keys: KeyStore) {
    self.store = store
    self.keys = keys
  }

  func show() {
    NSApp.activate()
    if !window.isVisible { window.center() }
    window.makeKeyAndOrderFront(nil)
    // The system may decline to activate an app that has no Dock icon. This keeps the window in
    // front, where a click focuses it.
    window.orderFrontRegardless()
  }

  private func makeWindow() -> NSWindow {
    let tabs = NSTabViewController()
    tabs.tabStyle = .toolbar
    tabs.addTabViewItem(tab("General", "gearshape", GeneralPage(store: store)))
    tabs.addTabViewItem(tab("Dictation", "mic", DictationPage(store: store, keys: keys)))
    tabs.addTabViewItem(tab("Read Aloud", "speaker.wave.2", ReadAloudPage(store: store, keys: keys)))
    tabs.addTabViewItem(tab("Agents", "terminal", AgentsPage()))
    let window = NSWindow(contentViewController: tabs)
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.toolbarStyle = .preference
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    window.isReleasedWhenClosed = false
    return window
  }

  /// Each page is as tall as its contents, and the window follows.
  private func tab(_ title: String, _ symbol: String, _ page: some View) -> NSTabViewItem {
    let content = page.formStyle(.grouped).scrollDisabled(true).fixedSize(horizontal: false, vertical: true).frame(width: 520)
    let controller = NSHostingController(rootView: content)
    controller.sizingOptions = .preferredContentSize
    controller.title = title
    let item = NSTabViewItem(viewController: controller)
    item.label = title
    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    return item
  }
}
