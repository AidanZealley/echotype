import Foundation

extension Provider {
  /// Runs pinned open models on this Mac.
  @MainActor public static let local = {
    let dictation = LocalModels(
      [ParakeetManifests.recogniser, ParakeetManifests.keywordSpotting, CleanupModel.manifest]
    ) { directories in
      async let parakeet = ParakeetModel.load(recogniser: directories[0], keywordSpotting: directories[1])
      async let cleanup = CleanupModel.load(from: directories[2])
      return try await (parakeet: parakeet, cleanup: cleanup)
    }
    let speech = LocalModels([KokoroManifests.english]) { try await KokoroModel.load(from: $0[0]) }
    return Provider(
      id: .local, name: "Local", summary: "Free. Runs on this Mac and works offline once its models are downloaded.",
      transcription: TranscriptionService { try await dictation.loaded().parakeet.transcribe($0) },
      // The model runs one request at a time.
      cleanup: CleanupService(concurrency: 1) { try await dictation.loaded().cleanup.revise($0) },
      voice: VoiceService(voices: KokoroModel.voices, speedRange: 0.5...2) { try await speech.loaded().speak($0) },
      models: [.dictation: dictation, .readAloud: speech])
  }()
}
