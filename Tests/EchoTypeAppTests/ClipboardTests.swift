import AppKit
import EchoTypeCore
@testable import EchoTypeApp
import Testing

@Suite(.timeLimit(.minutes(1))) @MainActor struct ClipboardTests {
  @MainActor final class Board {
    var count = 0
    var items: [NSPasteboardItem] = []
    var text = "original"
    var events: [(CGKeyCode, CGEventFlags)] = []
    var writes: [String] = []
    var restores = 0
    var onWait: (Duration) async -> Void = { _ in }

    init(empty: Bool = false) {
      if !empty {
        let item = NSPasteboardItem()
        item.setString("original", forType: .string)
        item.setData(Data([1, 2]), forType: .html)
        items = [item]
      }
    }

    var access: Clipboard.Access {
      .init(count: { self.count }, save: { self.items },
        restore: { self.restores += 1; self.items = $0; self.count += 1 },
        read: { self.text },
        write: { self.text = $0; self.writes.append($0); self.count += 1 },
        post: { key, flags in
          self.events.append((key, flags))
          if key == 8 { self.text = "selection"; self.count += 1 }
        }, wait: { await self.onWait($0) })
    }
  }

  /// Any destination: the tests decide what focus and the field answer.
  private static let field = Destination(
    application: AXUIElementCreateApplication(1), window: AXUIElementCreateApplication(2),
    target: AXUIElementCreateApplication(3), pid: 1)

  /// Pastes into a field holding `field` with its caret at `caret` once the paste lands, `lag` polls
  /// after it is posted. Until then the caret stays at the anchor. Returns how long it waited.
  private func insert(_ transcript: String, anchor: Int?, field: String, caret: Int, lag: Int = 0, board: Board) async -> Duration {
    var waited = Duration.zero
    var polls = 0
    board.onWait = { waited += $0; polls += 1 }
    let units = Array(field.utf16)
    let inserted = await Clipboard(access: board.access).insert(transcript, into: Self.field, verify: { _ in true },
      selectedRange: { _ in
        polls > lag ? CFRange(location: caret, length: 0) : anchor.map { CFRange(location: $0, length: 0) }
      },
      stringInRange: { _, range in
        // Until the paste lands, only what was before the caret is there.
        guard range.location + range.length <= (polls > lag ? units.count : anchor ?? 0) else { return nil }
        return String(utf16CodeUnits: Array(units[range.location..<range.location + range.length]), count: range.length)
      })
    #expect(inserted)
    return waited
  }

  @Test func losingTheFieldWritesNothing() async {
    let board = Board()
    var pasted = false
    let inserted = await Clipboard(access: board.access).insert(
      "text", into: Self.field, verify: { _ in false }, onPaste: { pasted = true })
    #expect(!inserted && !pasted)
    #expect(board.writes.isEmpty && board.events.isEmpty)
  }

  @Test func pastePutsEveryOriginalFormatBack() async {
    let board = Board()
    _ = await insert("hello", anchor: 0, field: "hello", caret: 5, board: board)
    #expect(board.writes == ["hello"])
    #expect(board.events.map(\.0) == [9])
    #expect(board.events.first?.1 == .maskCommand)
    #expect(board.restores == 1)
    #expect(board.items.first?.data(forType: .html) == Data([1, 2]))
  }

  @Test func confirmsPasteEarlyIncludingNonASCII() async {
    for transcript in ["hello", "hi 👋 café"] {
      let waited = await insert(transcript, anchor: 2, field: "a " + transcript, caret: 2 + transcript.utf16.count, board: Board())
      #expect(waited < .milliseconds(400))
    }
    #expect(await insert("hi", anchor: 2, field: "a hi", caret: 4, lag: 3, board: Board()) == .milliseconds(100))
  }

  @Test func aSpaceSeparatesTheTextFromTheWordBeforeIt() async {
    for (before, expected) in [("transcribe.", " It works"), ("so", " It works"), ("so ", "It works"),
      ("line\n", "It works"), ("(", "It works"), ("src/", "It works"), ("", "It works")]
    {
      let board = Board()
      let anchor = before.utf16.count
      let waited = await insert(
        "It works", anchor: anchor, field: before + expected, caret: anchor + expected.utf16.count, board: board)
      #expect(board.writes == [expected])
      #expect(waited < .milliseconds(400), "the spaced text is what confirms the paste")
    }
  }

  @Test func unconfirmedPasteSpendsTheFullFallback() async {
    #expect(await insert("hi", anchor: 0, field: "hi", caret: 0, board: Board()) == .milliseconds(400))
    #expect(await insert("hi", anchor: 0, field: "ho", caret: 2, board: Board()) == .milliseconds(400))
    #expect(await insert("hi", anchor: nil, field: "hi", caret: 2, board: Board()) == .milliseconds(400))
  }

  @Test func anotherAppsWriteIsNeverReplaced() async {
    let during = Board()
    during.onWait = { _ in during.count += 1 }
    _ = await Clipboard(access: during.access).insert("text", into: Self.field, verify: { _ in true },
      selectedRange: { _ in nil }, stringInRange: { _, _ in nil })
    #expect(during.restores == 0)

    let before = Board()
    _ = await Clipboard(access: before.access).insert("text", into: Self.field, verify: { _ in
      before.text = "external"
      before.count += 1
      return true
    }, selectedRange: { _ in nil }, stringInRange: { _, _ in nil })
    #expect(before.restores == 0)
  }

  @Test func emptyClipboardKeepsTheTranscript() async {
    let board = Board(empty: true)
    _ = await insert("text", anchor: nil, field: "", caret: 0, board: board)
    #expect(board.text == "text" && board.restores == 0)
  }

  @Test func copyingWaitsForAPasteToPutTheClipboardBack() async {
    let board = Board()
    let clipboard = Clipboard(access: board.access)
    let (waiting, signal) = AsyncStream<Void>.makeStream()
    let (release, resume) = AsyncStream<Void>.makeStream()
    var first = true
    board.onWait = { _ in
      guard first else { return }
      first = false
      signal.yield()
      for await _ in release { break }
    }
    let selection = Task { await clipboard.copySelection() }
    for await _ in waiting { break }
    clipboard.copy("recovery")
    #expect(board.writes.isEmpty)
    resume.finish()
    #expect(await selection.value == "selection")
    for _ in 0..<100 where board.writes.isEmpty { await Task.yield() }
    #expect(board.restores == 1)
    #expect(board.text == "recovery")
  }

  @Test func secondWriteDuringCopyInvalidatesRestoration() async {
    let board = Board()
    var waits = 0
    board.onWait = { _ in
      waits += 1
      if waits == 2 { board.text = "external"; board.count += 1 }
    }
    _ = await Clipboard(access: board.access).copySelection()
    #expect(board.restores == 0)
    #expect(board.text == "external")
  }
}
