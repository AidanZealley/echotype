import Carbon.HIToolbox

/// The system-wide keys, through the system's own hotkey service. It delivers a key only to
/// EchoType and only while it is registered, so Escape and Space work normally in every app except
/// while something is recording or being read.
@MainActor final class Hotkeys {
  enum Key: UInt32, CaseIterable {
    /// ⌥D
    case dictate
    /// ⌥S
    case read
    case escape
    case space

    fileprivate var chord: (code: Int, modifiers: Int) {
      switch self {
      case .dictate: (kVK_ANSI_D, optionKey)
      case .read: (kVK_ANSI_S, optionKey)
      case .escape: (kVK_Escape, 0)
      case .space: (kVK_Space, 0)
      }
    }
  }

  /// Marks EchoType's hotkeys among any others in the process: "Echo".
  private static let signature: OSType = 0x4563_686F

  /// The keys to take now.
  var active: Set<Key> = [] { didSet { register() } }
  private var registered: [Key: EventHotKeyRef] = [:]
  private let onPress: (Key) -> Void

  /// Created once and kept for the life of the app: the handler holds an unretained pointer to it.
  init(onPress: @escaping (Key) -> Void) {
    self.onPress = onPress
    var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        var id = EventHotKeyID()
        GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &id)
        let hotkeys = Unmanaged<Hotkeys>.fromOpaque(context!).takeUnretainedValue()
        // The main event loop calls this.
        MainActor.assumeIsolated { if let key = Key(rawValue: id.id) { hotkeys.onPress(key) } }
        return noErr
      }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
  }

  private func register() {
    for (key, reference) in registered where !active.contains(key) {
      UnregisterEventHotKey(reference)
      registered[key] = nil
    }
    for key in active where registered[key] == nil {
      var reference: EventHotKeyRef?
      RegisterEventHotKey(
        UInt32(key.chord.code), UInt32(key.chord.modifiers), EventHotKeyID(signature: Self.signature, id: key.rawValue),
        GetApplicationEventTarget(), 0, &reference)
      registered[key] = reference
    }
  }
}
