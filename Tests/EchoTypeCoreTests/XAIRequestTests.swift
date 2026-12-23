import Foundation
import Testing

@testable import EchoTypeCore

@Suite struct XAIRequestTests {
  @Test("The upload carries the options and keyterms, with the recording last")
  func form() throws {
    let recording = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
    try Data("AUDIO".utf8).write(to: recording)
    defer { try? FileManager.default.removeItem(at: recording) }
    let long = String(repeating: "x", count: 60)
    let form = try XAI.Transcription.form(
      for: TranscriptionRequest(recording: recording, keyterms: ["ShadCN", long], key: nil), boundary: "B")
    func field(_ name: String, _ value: String) -> String {
      "--B\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n"
    }
    #expect(
      String(decoding: form, as: UTF8.self)
        == field("language", "en") + field("format", "true") + field("filler_words", "false")
        + field("keyterm", "ShadCN") + field("keyterm", String(long.prefix(50)))
        + "--B\r\nContent-Disposition: form-data; name=\"file\"; filename=\"recording.m4a\"\r\n"
        + "Content-Type: application/octet-stream\r\n\r\nAUDIO\r\n--B--\r\n")
  }

  @Test("A request holds at most 100 keyterms")
  func keytermLimit() {
    let request = TranscriptionRequest(recording: URL(filePath: "/a"), keyterms: (1...120).map(String.init), key: nil)
    #expect(request.keyterms.count == 100)
  }

  @Test("Failures are told apart by status and by what the reply says", arguments: [
    (401, "", ProviderError.rejectedKey),
    (400, "", .rejectedKey),
    (400, #"{"error":"Incorrect API key provided: xx"}"#, .rejectedKey),
    (400, #"{"error":"Audio is too short"}"#, .failed("Audio is too short")),
    (403, #"{"error":"Your team has used all available credits"}"#, .outOfCredit),
    (429, #"{"error":"Slow down"}"#, .rateLimited),
    (503, "", .unavailable),
    (418, "", .failed("HTTP 418")),
  ])
  func failures(status: Int, body: String, expected: ProviderError) {
    #expect(ProviderError(httpStatus: status, body: Data(body.utf8)) == expected)
  }
}
