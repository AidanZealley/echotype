import Foundation

extension ProviderError {
  /// Reads a failed response the way xAI writes them. `body` often says more than the status, such
  /// as when the account has run out of credit.
  init(httpStatus: Int, body: Data = Data()) {
    struct Reply: Decodable { let error: String }
    let message = (try? JSONDecoder().decode(Reply.self, from: body))?.error
    func says(_ phrase: String) -> Bool { message?.localizedCaseInsensitiveContains(phrase) == true }
    self =
      switch httpStatus {
      case _ where says("credits") || says("spending limit"): .outOfCredit
      // A well-formed but wrong key gets 400 rather than 401.
      case 401, 403: .rejectedKey
      case 400 where message == nil || says("API key"): .rejectedKey
      case 429: .rateLimited
      case 500..<600: .unavailable
      default: .failed(message ?? "HTTP \(httpStatus)")
      }
  }
}
