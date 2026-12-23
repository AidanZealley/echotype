import Foundation
import Synchronization
import Testing

@testable import EchoTypeCore

@Suite(.timeLimit(.minutes(1))) struct CleanupTests {
  /// Sentences of ten words, each with its number, so a section is eight of them.
  private func transcript(sentences: Int) -> String {
    (1...sentences).map { "Sentence \($0) has exactly ten words in it for tests." }.joined(separator: " ")
  }

  @Test("Only words the speaker said, in order, survive")
  func faithful() {
    #expect(Cleanup.isFaithful("We should ship the settings window today.", to: "We should ship. The settings window today."))
    #expect(Cleanup.isFaithful("Let's meet at 4pm.", to: "Let's meet at 3, no, 4pm."))
    #expect(Cleanup.isFaithful("I'm never sure why.", to: "I-I'm never sure why."))
    #expect(!Cleanup.isFaithful("We should now ship", to: "We should ship"))
    #expect(!Cleanup.isFaithful("We must ship", to: "We should ship"))
    #expect(!Cleanup.isFaithful("Ship we should", to: "We should ship"))
  }

  @Test("Joining a name that was heard as several words is allowed")
  func joinedNames() {
    #expect(Cleanup.isFaithful("Open EchoType now.", to: "open echo type now"))
    #expect(Cleanup.isFaithful("Use ShadCN.", to: "use shad c n"))
    #expect(!Cleanup.isFaithful("Open EchoTypes.", to: "open echo type"))
  }

  @Test("Sections are whole sentences and lose nothing")
  func sections() {
    let long = transcript(sentences: 20)
    let sections = Cleanup.sections(of: long)
    #expect(sections.map { $0.split(separator: " ").count } == [80, 80, 40])
    #expect(sections.joined(separator: " ") == long)
    #expect(Cleanup.sections(of: "Hi.") == ["Hi."])
    #expect(Cleanup.sections(of: "  \n").isEmpty)
  }

  @Test("Each reply goes back in its place, whatever order they arrive in")
  func order() async {
    let service = CleanupService(concurrency: 4) { request in
      // The first section answers last.
      if request.text.hasPrefix("Sentence 1 ") { try await Task.sleep(for: .milliseconds(80)) }
      return request.text.replacingOccurrences(of: " exactly", with: "")
    }
    let long = transcript(sentences: 24)
    let cleaned = await Cleanup.clean(long, with: service, key: nil)
    #expect(cleaned == long.replacingOccurrences(of: " exactly", with: ""))
  }

  @Test("A section that fails, says nothing or changes words stays as transcribed")
  func fallsBack() async {
    let service = CleanupService(concurrency: 1) { request in
      if request.text.hasPrefix("Sentence 1 ") { throw ProviderError.unavailable }
      if request.text.hasPrefix("Sentence 9 ") { return "" }
      if request.text.hasPrefix("Sentence 17 ") { return "Sure! Here is the transcript." }
      return "Sentence 25 has ten words."
    }
    let cleaned = await Cleanup.clean(transcript(sentences: 32), with: service, key: nil)
    #expect(cleaned == transcript(sentences: 24) + " Sentence 25 has ten words.")
  }

  @Test("Running out of time keeps the sections that finished")
  func timeLimit() async {
    let service = CleanupService(concurrency: 1) { request in
      if !request.text.hasPrefix("Sentence 1 ") { try await Task.sleep(for: .seconds(30)) }
      return request.text.replacingOccurrences(of: " exactly", with: "")
    }
    let long = transcript(sentences: 16)
    let cleaned = await Cleanup.clean(long, with: service, key: nil, timeLimit: .milliseconds(200))
    #expect(!cleaned.hasPrefix("Sentence 1 has exactly"))
    #expect(cleaned.hasSuffix(Cleanup.sections(of: long)[1]))
  }

  @Test("No more requests run at once than the provider allows")
  func concurrency() async {
    let running = Mutex((now: 0, most: 0))
    let service = CleanupService(concurrency: 2) { request in
      running.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
      try await Task.sleep(for: .milliseconds(10))
      running.withLock { $0.now -= 1 }
      return request.text
    }
    _ = await Cleanup.clean(transcript(sentences: 60), with: service, key: nil)
    #expect(running.withLock { $0.most } == 2)
  }
}
