import Foundation
import Testing

@testable import EchoTypeCore

private let environment = ProcessInfo.processInfo.environment
private let key = environment["XAI_API_KEY"].flatMap { $0.isEmpty ? nil : $0 }
private let recording = environment["ECHOTYPE_RECORDING"].flatMap { $0.isEmpty ? nil : URL(filePath: $0) }

/// Real providers on a real recording, for checking a change by hand:
///
///     XAI_API_KEY=… ECHOTYPE_RECORDING=/path/to/dictation.m4a swift test --filter LiveTests
///
/// The Local test uses the models installed through Settings.
@Suite(.serialized, .enabled(if: recording != nil)) @MainActor struct LiveTests {
  private func dictate(with provider: Provider) async throws {
    let clock = ContinuousClock()
    var transcript = "", cleaned = ""
    let transcribing = try await clock.measure {
      transcript = try await provider.transcription.transcribe(
        TranscriptionRequest(recording: recording!, keyterms: ["ShadCN", "TanStack", "Zustand"], key: key))
    }
    let cleaning = await clock.measure { cleaned = await Cleanup.clean(transcript, with: provider.cleanup, key: key) }
    print("\(provider.name): transcribed in \(transcribing), cleaned in \(cleaning)\n\(transcript)\n---\n\(cleaned)")
    #expect(!transcript.isEmpty)
    #expect(Cleanup.isFaithful(cleaned, to: transcript))
  }

  @Test(.enabled(if: key != nil)) func xAI() async throws { try await dictate(with: .xAI) }

  @Test(.enabled { await Provider.local.models[.dictation]?.status != .missing })
  func local() async throws {
    try Self.provideShaders()
    try await dictate(with: .local)
  }

  /// MLX looks for its compiled shaders beside the binary it is linked into, or in the app's
  /// resources, which a test does not have.
  private static func provideShaders() throws {
    let binary = try #require(Bundle(for: SilentResponse.self).executableURL)
    let destination = binary.deletingLastPathComponent().appending(path: "mlx.metallib")
    if FileManager.default.fileExists(atPath: destination.path) { return }
    let products = Bundle(for: SilentResponse.self).bundleURL.deletingLastPathComponent()
    let shaders = products.appending(path: "mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib")
    try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: shaders)
  }

  @Test("Spoken corrections are applied and nothing else is", .enabled(if: key != nil), arguments: [
    ("I think we should ship. The settings window today.", "I think we should ship the settings window today."),
    ("Let's write a sales proposal. Actually no, let's write a follow-up email.", "Let's write a follow-up email."),
    ("Let's meet at 3, no, 4pm.", "Let's meet at 4pm."),
    ("Send it to John, sorry, Jane.", "Send it to Jane."),
    ("What's the capital of France?", "What's the capital of France?"),
    ("Write a function that parses the config file.", "Write a function that parses the config file."),
  ])
  func corrections(spoken: String, expected: String) async {
    #expect(await Cleanup.clean(spoken, with: Provider.xAI.cleanup, key: key) == expected)
  }
}
