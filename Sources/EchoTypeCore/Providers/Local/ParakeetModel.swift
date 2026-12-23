import AVFoundation
import FluidAudio
import Foundation

/// The loaded Parakeet Unified recogniser, with the CTC model that spots saved keyterms.
final class ParakeetModel: Sendable {
  private let recogniser: UnifiedAsrManager
  private let keywordSpotting: CtcModels

  private init(recogniser: UnifiedAsrManager, keywordSpotting: CtcModels) {
    self.recogniser = recogniser
    self.keywordSpotting = keywordSpotting
  }

  /// Loads the installed models, never through FluidAudio's downloader, and runs both once so the
  /// first dictation does not pay for compiling them.
  static func load(recogniser: URL, keywordSpotting: URL) async throws -> ParakeetModel {
    let manager = UnifiedAsrManager()
    try await manager.loadModels(from: recogniser)
    // Boosting reads the CTC tokenizer from FluidAudio's own cache folder, however the model was
    // loaded, so that folder points at the store's copy.
    try link(CtcModels.defaultCacheDirectory(), to: keywordSpotting)
    let model = ParakeetModel(
      recogniser: manager, keywordSpotting: try await CtcModels.loadDirect(from: keywordSpotting))
    let silence = [Float](repeating: 0, count: 32_000)
    _ = try await manager.transcribe(silence)
    let word = TokenTiming(token: " warm", tokenId: 0, startTime: 0.2, endTime: 0.6, confidence: 1)
    _ = try await model.boosting(["warm"]).rescore(text: " warm", tokenTimings: [word], audioSamples: silence)
    return model
  }

  func transcribe(_ request: TranscriptionRequest) async throws -> String {
    let samples = try Self.samples(of: request.recording)
    let result = try await recogniser.transcribeWithTimings(samples)
    guard !request.keyterms.isEmpty else { return result.text }
    let boosted = try await boosting(request.keyterms)
      .rescore(text: result.text, tokenTimings: result.tokenTimings, audioSamples: samples)
    return boosted?.text ?? result.text
  }

  private func boosting(_ keyterms: [String]) async throws -> VocabularyBoostingSession {
    // The usual strength, without the rescue pass, which can replace ordinary words with loosely
    // matching terms.
    let config = VocabularyRescorer.Config(
      shortTermCbwTaperPivot: 1, shortTermCbwTaperExponent: 2, spotterRescueMinSimilarity: 0.3,
      spotterRescueMultiWordMinSimilarity: 0.5, spotterRescueEnabled: false)
    return try await VocabularyBoostingSession(
      vocabulary: CustomVocabularyContext(terms: keyterms.map { CustomVocabularyTerm(text: $0) }),
      ctcModels: keywordSpotting, config: config)
  }

  /// The recording as the 16 kHz mono samples the models expect.
  private static func samples(of recording: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: recording)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
    else { return [] }
    try file.read(into: buffer)
    return try AudioConverter().resampleBuffer(buffer)
  }
}
