import Foundation

extension XAI {
  /// One chat request for each section of a transcript.
  enum Cleanup {
    static func revise(_ request: CleanupRequest) async throws -> String {
      let body = Body(messages: [
        Message(role: "system", content: request.prompt),
        // Marked as a transcript, or this model answers a dictated question instead of cleaning it.
        Message(role: "user", content: "<transcript>\n\(request.text)\n</transcript>"),
      ])
      let data = try await send(
        post("chat/completions", contentType: "application/json", key: request.key, body: JSONEncoder().encode(body)))
      return try JSONDecoder().decode(Reply.self, from: data).choices.first?.message.content ?? ""
    }

    private struct Body: Encodable {
      let model = "grok-4.20-0309-non-reasoning"
      let temperature = 0
      let messages: [Message]
    }

    private struct Message: Codable {
      let role: String
      let content: String
    }

    private struct Reply: Decodable {
      struct Choice: Decodable { let message: Message }
      let choices: [Choice]
    }
  }
}
