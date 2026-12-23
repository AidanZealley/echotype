import AppKit
import EchoTypeCore
import SwiftUI

/// What the overlay draws and where. `OverlayPanel` is its only writer.
@MainActor @Observable final class OverlayModel {
  /// The physical notch's size, or nil to draw the capsule.
  fileprivate(set) var notch: CGSize?
  fileprivate(set) var position = UserSettings.CapsulePosition.bottom
  fileprivate(set) var isShown = false
  /// Stays as it was while the overlay animates out, then goes idle.
  fileprivate(set) var activity = Controller.Activity.idle
}

/// The window that floats over every app and space while EchoType is doing something.
///
/// It is a fixed transparent canvas. SwiftUI animates the overlay inside it, so nothing measures or
/// resizes a window. It must never take the focus: the field being dictated into would lose it, and
/// the paste would go nowhere.
@MainActor final class OverlayPanel {
  private let controller: Controller
  private let store: SettingsStore
  private let model = OverlayModel()
  private let panel = Panel()

  init(controller: Controller, store: SettingsStore) {
    self.controller = controller
    self.store = store
    panel.contentView = ClickableHostingView(rootView: OverlayView(model: model, controller: controller))
  }

  /// Follows the controller for the life of the app.
  func follow() async {
    for await activity in Observations({ [controller] in controller.activity }) {
      if case .idle = activity {
        model.isShown = false
        // Let the way out finish, unless something new has started by then.
        Task {
          try? await Task.sleep(for: .milliseconds(500))
          guard !model.isShown else { return }
          panel.orderOut(nil)
          // Takes the wave away, which would otherwise go on drawing in a window nobody sees.
          model.activity = .idle
        }
      } else {
        if !model.isShown { place() }
        model.activity = activity
        model.isShown = true
      }
    }
  }

  /// Chooses the screen and the style. They stay put until the overlay has gone.
  private func place() {
    guard let screen = NSScreen.withFocus else { return }
    let settings = store.settings
    model.notch = settings.overlayStyle == .notch ? screen.notch : nil
    model.position = settings.capsulePosition
    let size = CGSize(width: 520, height: 130)
    let area = screen.visibleFrame
    let y =
      if model.notch != nil { screen.frame.maxY - size.height } else {
        switch settings.capsulePosition {
        case .top: area.maxY - size.height
        case .bottom: area.minY
        }
      }
    panel.setFrame(CGRect(origin: CGPoint(x: screen.frame.midX - size.width / 2, y: y), size: size), display: true)
    panel.orderFrontRegardless()
  }
}

/// `ignoresMouseEvents` stays unset. The system then passes clicks through wherever the window is
/// clear, and the overlay's buttons still work.
private final class Panel: NSPanel {
  init() {
    super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    level = .screenSaver
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    hidesOnDeactivate = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
  }
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// The panel is never key, and a view in such a window ignores the click that would focus it.
private final class ClickableHostingView<Content: View>: NSHostingView<Content> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension NSScreen {
  /// The camera housing, on a display that has one.
  fileprivate var notch: CGSize? {
    guard let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea else { return nil }
    return CGSize(width: right.minX - left.maxX, height: safeAreaInsets.top)
  }

  /// The screen holding the frontmost app's focused window, or else the mouse.
  fileprivate static var withFocus: NSScreen? {
    if let window = focusedWindow, let primary = screens.first {
      // Accessibility measures down from the top of the primary screen, AppKit up from its bottom.
      let centre = CGPoint(x: window.midX, y: primary.frame.height - window.midY)
      if let screen = screens.first(where: { $0.frame.contains(centre) }) { return screen }
    }
    return screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? main
  }

  private static var focusedWindow: CGRect? {
    guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
    let element = AXUIElementCreateApplication(app.processIdentifier)
    guard let window: AXUIElement = read(kAXFocusedWindowAttribute, of: element),
      let position: AXValue = read(kAXPositionAttribute, of: window),
      let size: AXValue = read(kAXSizeAttribute, of: window)
    else { return nil }
    var frame = CGRect.zero
    guard AXValueGetValue(position, .cgPoint, &frame.origin), AXValueGetValue(size, .cgSize, &frame.size)
    else { return nil }
    return frame
  }

  /// A short timeout on each read, so an app that has hung cannot hold up the overlay.
  private static func read<Value>(_ attribute: String, of element: AXUIElement) -> Value? {
    AXUIElementSetMessagingTimeout(element, 0.1)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
    return value as? Value
  }
}
