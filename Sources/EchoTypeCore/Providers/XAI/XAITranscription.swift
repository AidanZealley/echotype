import Foundation

extension XAI {
  /// Speech to text for a finished recording, in one upload.
  enum Transcription {
    static func transcribe(_ request: TranscriptionRequest) async throws -> String {
      struct Reply: Decodable { let text: String }
      let boundary = UUID().uuidString
      let data = try await send(
        post(
          "stt", contentType: "multipart/form-data; boundary=\(boundary)", key: request.key,
          body: form(for: request, boundary: boundary)))
      return try JSONDecoder().decode(Reply.self, from: data).text
    }

    /// The endpoint cuts longer keyterms short instead of dropping them.
    private static let maximumKeytermLength = 50

    /// The multipart body. The endpoint requires `file` to be the last field.
    static func form(for request: TranscriptionRequest, boundary: String) throws -> Data {
      let fields =
        [("language", "en"), ("format", "true"), ("filler_words", "false")]
        + request.keyterms.map { ("keyterm", String($0.prefix(maximumKeytermLength))) }
      var body = Data()
      for (name, value) in fields {
        body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
      }
      let filename = "recording.\(request.recording.pathExtension)"
      body += Data(
        "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
      body += try Data(contentsOf: request.recording)
      body += Data("\r\n--\(boundary)--\r\n".utf8)
      return body
    }
  }
}
