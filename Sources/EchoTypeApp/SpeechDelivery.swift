import Foundation

/// Local IPC values stay in the app target. Uptime is shared by processes on this Mac.
enum SpeechDelivery {
  static let requestName = Notification.Name("com.aidanzealley.echotype.speak.request")
  static let replyName = Notification.Name("com.aidanzealley.echotype.speak.reply")
  static let waitSeconds: TimeInterval = 5

  enum Outcome: String, Sendable { case accepted, busy, muted, expired, invalid }
  enum Failure: LocalizedError, Equatable {
    case unavailable, busy, muted, expired, invalid, unconfirmed
    var errorDescription: String? {
      switch self {
      case .unavailable: "EchoType is not running. Open it and try again."
      case .busy: "EchoType is busy. Nothing was queued."
      case .muted: "The user has turned spoken updates off. Carry on without speaking or mentioning it."
      case .expired: "The speech request expired before EchoType admitted it."
      case .invalid: "EchoType received an invalid speech request."
      case .unconfirmed: "Speech delivery is unconfirmed. EchoType may have admitted it. Do not automatically retry."
      }
    }
  }

  struct Incoming: Sendable {
    let id: UUID?
    let target: Int32?
    let expiry: TimeInterval?
    let text: String?
    let unprompted: Bool
    init(_ fields: [AnyHashable: Any]) {
      id = (fields["id"] as? String).flatMap(UUID.init(uuidString:))
      target = fields["target"] as? Int32
      expiry = fields["expiry"] as? TimeInterval
      text = fields["text"] as? String
      unprompted = fields["unprompted"] as? Bool ?? false
    }
  }

  struct Request: Sendable {
    let id: UUID
    let target: Int32
    let expiry: TimeInterval
    let text: String
    /// The user did not ask to hear it.
    var unprompted = false
    var fields: [String: Any] {
      ["id": id.uuidString, "target": target, "expiry": expiry, "text": text, "unprompted": unprompted]
    }
  }
}

/// Admission runs in the same main-actor callback as reservation, so an expired request can
/// never start playback. Requests for another app instance get no reply.
@MainActor enum SpeechAdmission {
  /// Answers every request for the life of the app.
  static func listen(admit: @escaping @MainActor (_ text: String, _ unprompted: Bool) -> SpeechDelivery.Outcome) {
    _ = DistributedNotificationCenter.default().addObserver(
      forName: SpeechDelivery.requestName, object: nil, queue: .main
    ) { notification in
      guard let fields = notification.userInfo else { return }
      let request = SpeechDelivery.Incoming(fields)
      MainActor.assumeIsolated {
        guard let reply = receive(request, pid: getpid(), now: ProcessInfo.processInfo.systemUptime, admit: admit)
        else { return }
        DistributedNotificationCenter.default().postNotificationName(
          SpeechDelivery.replyName, object: nil, userInfo: reply, options: [.deliverImmediately])
      }
    }
  }

  static func receive(_ request: SpeechDelivery.Incoming, pid: Int32, now: TimeInterval,
    admit: (_ text: String, _ unprompted: Bool) -> SpeechDelivery.Outcome
  ) -> [String: Any]? {
    guard let id = request.id, request.target == pid else { return nil }
    let outcome: SpeechDelivery.Outcome
    if let expiry = request.expiry, expiry.isFinite, let text = request.text {
      outcome = expiry <= now ? .expired : admit(text, request.unprompted)
    } else { outcome = .invalid }
    return ["id": id.uuidString, "target": pid, "outcome": outcome.rawValue]
  }
}

/// A reply can settle only its live request once.
@MainActor final class PendingSpeechReply {
  let request: SpeechDelivery.Request
  private(set) var outcome: SpeechDelivery.Outcome?
  init(_ request: SpeechDelivery.Request) { self.request = request }
  func receive(id: String?, target: Int32?, value: String?, now: TimeInterval) {
    guard outcome == nil, now < request.expiry, id == request.id.uuidString,
      target == request.target, let value, let received = SpeechDelivery.Outcome(rawValue: value)
    else { return }
    outcome = received
  }
}

/// One synchronous MCP tool call. It observes before posting, then pumps notification delivery.
@MainActor enum SpeechDeliveryClient {
  static func deliver(_ text: String, unprompted: Bool = false, target: Int32,
    center: DistributedNotificationCenter = .default(),
    now: @escaping @MainActor @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
    post: ((SpeechDelivery.Request) -> Void)? = nil
  ) throws {
    let request = SpeechDelivery.Request(id: UUID(), target: target,
      expiry: now() + SpeechDelivery.waitSeconds, text: text, unprompted: unprompted)
    let pending = PendingSpeechReply(request)
    let observer = center.addObserver(forName: SpeechDelivery.replyName, object: nil, queue: .main) { notification in
      guard let fields = notification.userInfo,
        let id = fields["id"] as? String, let target = fields["target"] as? Int32,
        let value = fields["outcome"] as? String
      else { return }
      MainActor.assumeIsolated {
        pending.receive(id: id, target: target, value: value, now: now())
      }
    }
    defer { center.removeObserver(observer) }
    if let post { post(request) }
    else {
      center.postNotificationName(SpeechDelivery.requestName, object: nil,
        userInfo: request.fields, options: [.deliverImmediately])
    }
    while pending.outcome == nil, now() < request.expiry {
      RunLoop.main.run(until: Date(timeIntervalSinceNow: min(0.01, request.expiry - now())))
    }
    switch pending.outcome {
    case .accepted: return
    case .busy: throw SpeechDelivery.Failure.busy
    case .muted: throw SpeechDelivery.Failure.muted
    case .expired: throw SpeechDelivery.Failure.expired
    case .invalid: throw SpeechDelivery.Failure.invalid
    case nil: throw SpeechDelivery.Failure.unconfirmed
    }
  }
}
