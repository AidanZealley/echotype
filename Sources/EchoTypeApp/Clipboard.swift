import AppKit
import EchoTypeCore

/// One owner for synthetic Copy and paste. Every transaction finishes cleanup even when its
/// caller stops. Public pasteboard change counts detect lost ownership, never writer identity.
@MainActor final class Clipboard {
  struct Access {
    var count: () -> Int
    var save: () -> [NSPasteboardItem]
    var restore: ([NSPasteboardItem]) -> Void
    var read: () -> String?
    var write: (String) -> Void
    var post: (CGKeyCode, CGEventFlags) -> Void
    var wait: (Duration) async -> Void

    static var system: Self {
      let board = NSPasteboard.general
      return Self(
        count: { board.changeCount },
        save: {
          (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
              if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
          }
        },
        restore: { board.clearContents(); if !$0.isEmpty { board.writeObjects($0) } },
        read: { board.string(forType: .string) },
        write: { board.clearContents(); board.setString($0, forType: .string) },
        post: { key, flags in
          for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
          }
        },
        wait: { try? await Task.sleep(for: $0) })
    }
  }

  private let access: Access
  private var pending: Task<Void, Never>?

  init(access: Access = .system) { self.access = access }

  /// The focused app's selected text, read by copying it and putting the clipboard back.
  func copySelection() async -> String? {
    let previous = pending
    let task = Task { () -> String? in
      await previous?.value
      let saved = access.save()
      let before = access.count()
      access.post(8, .maskCommand)
      var copied: String?
      var owned: Int?
      // Keep the full response window after cancellation. A later Copy response can arrive
      // after the first write; a second observed write invalidates attribution and restoration.
      for _ in 0..<30 {
        await access.wait(.milliseconds(10))
        let count = access.count()
        if owned == nil, count != before {
          owned = count
          copied = access.read()
        }
      }
      if let owned, access.count() == owned { access.restore(saved) }
      return copied?.isEmpty == false ? copied : nil
    }
    pending = Task { _ = await task.value }
    return await task.value
  }

  /// Pastes `text` into `destination` and returns whether it did, which is only if that field still
  /// has the focus. `onPaste` runs just before the paste, the point after which it always finishes.
  ///
  /// A space goes first when the text would otherwise run into the word before the caret, as when
  /// one dictation follows another.
  ///
  /// Paste is confirmed by reading back the transcript at the pre-paste caret. Fields that
  /// cannot answer finish after the same fixed window, so confirmation is never required.
  func insert(
    _ text: String, into destination: Destination,
    verify: @escaping @MainActor (Destination) -> Bool,
    selectedRange: @escaping @MainActor (Destination) -> CFRange? = DestinationFocus.selectedRange,
    stringInRange: @escaping @MainActor (Destination, CFRange) -> String? = DestinationFocus.string,
    onPaste: @escaping @MainActor () -> Void = {}
  ) async -> Bool {
    let previous = pending
    // The paste finishes even when the caller is cancelled, so the clipboard is always put back.
    let task = Task { () -> Bool in
      await previous?.value
      let snapshotCount = access.count()
      let saved = access.save()
      guard verify(destination) else { return false }
      onPaste()
      // AX lookup and pasteboard providers can allow another process to invalidate the saved
      // contents before our write. Our later write count cannot prove that snapshot was valid.
      let snapshotValid = access.count() == snapshotCount
      let anchor = selectedRange(destination)?.location
      let before = anchor.flatMap { $0 > 0 ? stringInRange(destination, CFRange(location: $0 - 1, length: 1)) : nil }
      let text = Self.needsSpace(after: before) ? " " + text : text
      access.write(text)
      let owned = access.count()
      access.post(9, .maskCommand)
      await awaitPaste(text, at: anchor, destination: destination,
        selectedRange: selectedRange, stringInRange: stringInRange)
      if snapshotValid, access.count() == owned, !saved.isEmpty { access.restore(saved) }
      return true
    }
    pending = Task { _ = await task.value }
    return await task.value
  }

  /// Whether dictated text needs a space after `before`, the character ahead of the caret. Nil means
  /// the start of the field, or a field that does not say.
  static func needsSpace(after before: String?) -> Bool {
    guard let character = before?.last else { return false }
    return character.isLetter || character.isNumber || ".,;:!?…)]}%”’".contains(character)
  }

  /// Polls for the transcript at the anchor, stopping at the first failed read. Always spends
  /// the full 400 ms window when unconfirmed. Poll iterations are counted, as in `copySelection`.
  /// The string is read only once the caret has moved: before the paste lands, the transcript's
  /// range can extend past the end of the field and fail.
  private func awaitPaste(
    _ text: String, at anchor: Int?, destination: Destination,
    selectedRange: @MainActor (Destination) -> CFRange?,
    stringInRange: @MainActor (Destination, CFRange) -> String?
  ) async {
    let polls = 16
    var elapsed = 0
    let length = text.utf16.count
    while let anchor, elapsed < polls {
      await access.wait(.milliseconds(25))
      elapsed += 1
      guard let caret = selectedRange(destination) else { break }
      guard caret.location == anchor + length, caret.length == 0 else { continue }
      guard let pasted = stringInRange(destination, CFRange(location: anchor, length: length))
      else { break }
      if pasted == text { return }
    }
    if elapsed < polls { await access.wait(.milliseconds(25 * (polls - elapsed))) }
  }

  /// Puts `text` on the clipboard to stay, after any paste still putting the old contents back.
  func copy(_ text: String) {
    let previous = pending
    pending = Task {
      await previous?.value
      access.write(text)
    }
  }
}
