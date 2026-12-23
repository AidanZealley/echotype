import EchoTypeCore
import SwiftUI

/// Loudness smoothed for drawing, carried from one frame to the next. Not observable, because the
/// timeline that advances it already redraws.
private final class VoiceMotion {
  private(set) var level = 0.0
  /// How far the pattern has drifted.
  private(set) var flow = 0.0
  private var last: Date?

  func advance(to now: Date, target: Double) {
    let step = min(last.map(now.timeIntervalSince) ?? 0, 0.1)
    last = now
    // Quick to rise and slower to fall, as a meter should be, at any frame rate.
    let rate = target > level ? 20.0 : 8.0
    level += (target - level) * (1 - exp(-rate * step))
    flow += step * (0.35 + 3.2 * level)
  }
}

/// Nine threads that swell with the voice and drift faster the louder it gets.
struct SilkWave: View {
  let activity: Controller.Activity
  @State private var motion = VoiceMotion()

  var body: some View {
    let (source, tint) = source
    TimelineView(.animation) { timeline in
      Canvas { context, size in
        let time = timeline.date.timeIntervalSinceReferenceDate
        let target =
          switch source {
          case .live(let level): level()
          case .busy: 0.28 + 0.14 * sin(time * 3.75)
          case .still: 0.0
          }
        motion.advance(to: timeline.date, target: target)
        draw(in: context, size: size, tint: tint)
      }
    }
    .accessibilityHidden(true)
  }

  private enum Source { case live(() -> Double), busy, still }

  private var source: (Source, Color) {
    switch activity {
    case .recording(let recorder, _): (.live { recorder.level }, .red)
    case .transcribing: (.busy, .orange)
    case .reading(let reader) where reader.pausedAt != nil: (.still, .blue)
    case .reading(let reader) where reader.startedAt == nil: (.busy, .blue)
    case .reading(let reader): (.live { MainActor.assumeIsolated { reader.level } }, .blue)
    case .idle, .notice: (.still, .orange)
    }
  }

  private func draw(in context: GraphicsContext, size: CGSize, tint: Color) {
    let middle = size.height / 2, reach = size.height * 0.46
    for thread in 0..<9 {
      // From -1 for the lowest thread to 1 for the highest.
      let spread = Double(thread) / 4 - 1
      let strength = motion.level * (0.35 + 0.65 * abs(spread)) * (spread < 0 ? -1 : 1)
      let line = Path { path in
        for x in stride(from: 0, through: size.width, by: 1) {
          let across = x / size.width
          let wave = sin(across * 10 - motion.flow * 4 + spread * 0.9) * pow(sin(across * .pi), 2) * strength
          let point = CGPoint(x: x, y: middle - reach * wave)
          if x == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
      }
      context.stroke(
        line, with: .color(tint.opacity(0.3 + 0.5 * (1 - abs(spread)))),
        style: StrokeStyle(lineWidth: 0.8, lineCap: .round, lineJoin: .round))
    }
  }
}
