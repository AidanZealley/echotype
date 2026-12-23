import Foundation

extension Provider {
  public static let xAI = Provider(
    id: .xai, name: "xAI", summary: "Paid. Uses your xAI API key.", keyPlaceholder: "xai-…",
    transcription: TranscriptionService(prepare: XAI.connect, transcribe: XAI.Transcription.transcribe),
    cleanup: CleanupService(concurrency: 16, revise: XAI.Cleanup.revise),
    voice: VoiceService(voices: XAI.Speech.voices, speedRange: XAI.Speech.speedRange) { request in
      XAI.Speech.Stream(body: StreamingResponse(XAI.Speech.urlRequest(for: request)))
    })
}

/// The xAI provider's requests.
enum XAI {
  private static let session = URLSession(configuration: .ephemeral)

  /// Opens the connection that the next requests reuse. Any answer will do, so this one carries no
  /// key. It stays open for minutes, longer than most dictations.
  static func connect() async {
    var request = URLRequest(url: URL(string: "https://api.x.ai/")!)
    request.httpMethod = "HEAD"
    _ = try? await session.data(for: request)
  }

  static func post(_ path: String, contentType: String, key: String?, body: Data) -> URLRequest {
    var request = URLRequest(url: URL(string: "https://api.x.ai/v1/")!.appending(path: path))
    request.httpMethod = "POST"
    request.setValue(contentType, forHTTPHeaderField: "Content-Type")
    if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
    request.httpBody = body
    return request
  }

  static func send(_ request: URLRequest) async throws -> Data {
    let (data, response) = try await session.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else { throw ProviderError(httpStatus: status, body: data) }
    return data
  }
}
