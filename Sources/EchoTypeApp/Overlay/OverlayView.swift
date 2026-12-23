import EchoTypeCore
import SwiftUI

struct OverlayView: View {
  let model: OverlayModel
  let controller: Controller

  var body: some View {
    Group {
      if let notch = model.notch {
        NotchOverlay(size: notch, isShown: model.isShown, activity: model.activity, controller: controller)
          .frame(maxHeight: .infinity, alignment: .top)
      } else {
        CapsuleOverlay(position: model.position, isShown: model.isShown, activity: model.activity, controller: controller)
          .padding(14)
          .frame(maxHeight: .infinity, alignment: model.position == .top ? .top : .bottom)
      }
    }
    .frame(maxWidth: .infinity)
    .ignoresSafeArea()
    // The panel never has the focus, which would otherwise draw its buttons as disabled.
    .environment(\.controlActiveState, .key)
  }
}

/// A glass capsule at the top or bottom of the screen.
private struct CapsuleOverlay: View {
  let position: UserSettings.CapsulePosition
  let isShown: Bool
  let activity: Controller.Activity
  let controller: Controller

  var body: some View {
    // Without a container of its own, content that comes and goes drops out of the glass.
    ZStack {
      if isShown {
        // Also one container, so that the glass stays and only what is on it changes.
        ZStack {
          if case .notice(let notice) = activity {
            NoticeLabel(notice: notice, controller: controller)
          } else {
            WaveAndLabel(activity: activity)
              .transition(.blurReplace)
          }
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 14)
        .frame(height: 36)
        .clipShape(.capsule)
        .glassEffect(in: .capsule)
        .transition(
          .scale(scale: 0.5, anchor: position == .top ? .top : .bottom)
            .combined(with: .opacity).combined(with: .offset(y: position == .top ? -14 : 14)))
      }
    }
    .animation(.spring(duration: 0.35, bounce: 0.25), value: isShown)
    .animation(.smooth(duration: 0.3), value: activity.look)
  }
}

/// The wave and what it stands for, side by side.
private struct WaveAndLabel: View {
  let activity: Controller.Activity

  var body: some View {
    HStack(spacing: 10) {
      SilkWave(activity: activity).frame(width: 68, height: 24)
      Group {
        switch activity {
        case .transcribing: Text("Transcribing")
        case .reading(let reader) where reader.pausedAt != nil: Text("Paused")
        case .reading(let reader) where reader.startedAt == nil: Text("Preparing")
        case .recording(_, let since): Elapsed(since: since)
        case .reading(let reader): Elapsed(since: reader.startedAt)
        case .idle, .notice: EmptyView()
        }
      }
      .transition(.blurReplace)
    }
  }
}

/// Grows out of the physical notch and shrinks back into it.
private struct NotchOverlay: View {
  let size: CGSize
  let isShown: Bool
  let activity: Controller.Activity
  let controller: Controller

  /// How far it grows on each side of the camera.
  private let side: CGFloat = 56

  private var notice: Controller.Notice? {
    if case .notice(let notice) = activity { notice } else { nil }
  }

  var body: some View {
    // The radii match the hardware's, however far it grows. The contents are an overlay, so that
    // hidden ones never make the shape bigger than the notch.
    NotchShape(topRadius: isShown ? 4 : 0, bottomRadius: 10)
      .fill(.black)
      .overlay(alignment: .top) {
        content
          .opacity(isShown ? 1 : 0)
          .blur(radius: isShown ? 0 : 5)
          // In once the shape has made room, and out before it closes.
          .animation(isShown ? Animation.smooth(duration: 0.25).delay(0.14) : .smooth(duration: 0.1), value: isShown)
      }
      .frame(width: size.width + (isShown ? side * 2 : 0), height: size.height + (isShown && notice != nil ? 38 : 0))
      .animation(isShown ? Animation.spring(duration: 0.45, bounce: 0.28) : .smooth(duration: 0.32), value: isShown)
      .animation(.spring(duration: 0.4, bounce: 0.15), value: activity.look)
      .foregroundStyle(.white)
      .environment(\.colorScheme, .dark)
  }

  @ViewBuilder private var content: some View {
    if let notice {
      NoticeLabel(notice: notice, controller: controller)
        .font(.callout.weight(.medium))
        .frame(height: 28)
        .padding(.top, size.height)
    } else if activity.look != .idle {
      sides.transition(.blurReplace)
    }
  }

  /// The wave on the left of the camera and the time on its right.
  private var sides: some View {
    HStack(spacing: 0) {
      SilkWave(activity: activity).frame(width: 32, height: 22).frame(width: side)
      Spacer(minLength: 0)
      Group {
        switch activity {
        case .recording(_, let since): Elapsed(since: since)
        case .reading(let reader) where reader.pausedAt != nil: Image(systemName: "pause.fill")
        case .reading(let reader) where reader.startedAt != nil: Elapsed(since: reader.startedAt)
        // The system draws its spinner too dark for a black background.
        case .transcribing, .reading: ProgressView().controlSize(.small).brightness(0.5)
        case .idle, .notice: EmptyView()
        }
      }
      .transition(.blurReplace)
      .font(.caption.weight(.medium))
      .frame(width: side)
    }
    .frame(width: size.width + side * 2, height: size.height)
  }
}

/// A rectangle that hangs from the top edge of the screen, flaring out where it meets it.
struct NotchShape: Shape {
  var topRadius: CGFloat
  var bottomRadius: CGFloat

  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { .init(topRadius, bottomRadius) }
    set { (topRadius, bottomRadius) = (newValue.first, newValue.second) }
  }

  /// The curves at the top sit outside `rect`, so `rect` is the notch itself.
  func path(in rect: CGRect) -> Path {
    let topLeft = CGPoint(x: rect.minX, y: rect.minY), topRight = CGPoint(x: rect.maxX, y: rect.minY)
    let bottomLeft = CGPoint(x: rect.minX, y: rect.maxY), bottomRight = CGPoint(x: rect.maxX, y: rect.maxY)
    return Path { path in
      path.move(to: CGPoint(x: topLeft.x - topRadius, y: topLeft.y))
      path.addArc(tangent1End: topLeft, tangent2End: bottomLeft, radius: topRadius)
      path.addArc(tangent1End: bottomLeft, tangent2End: bottomRight, radius: bottomRadius)
      path.addArc(tangent1End: bottomRight, tangent2End: topRight, radius: bottomRadius)
      path.addArc(tangent1End: topRight, tangent2End: CGPoint(x: topRight.x + topRadius, y: topRight.y), radius: topRadius)
      path.closeSubpath()
    }
  }
}

/// Minutes and seconds since `since`, or since nothing yet.
private struct Elapsed: View {
  let since: Date?

  var body: some View {
    Text(timerInterval: (since ?? .now)...Date.distantFuture, pauseTime: since == nil ? .now : nil, countsDown: false)
      .monospacedDigit()
      .lineLimit(1)
      .fixedSize()
  }
}

private struct NoticeLabel: View {
  let notice: Controller.Notice
  let controller: Controller

  var body: some View {
    HStack(spacing: 10) {
      Label(notice.message, systemImage: notice.symbol)
        .symbolRenderingMode(.multicolor)
        .lineLimit(1)
      switch notice.action {
      case .copy: Button("Copy", action: controller.copyLastDictation)
      case .retry: Button("Try Again", action: controller.retry)
      case nil: EmptyView()
      }
    }
    .buttonStyle(.borderedProminent)
    .buttonBorderShape(.capsule)
    .controlSize(.small)
    // A new notice replaces the last one instead of turning into it.
    .id(notice.message)
    .transition(.blurReplace)
  }
}

extension Controller.Activity {
  /// What tells one appearance of the overlay from another, so that only a change of it animates.
  enum Look: Equatable {
    case idle, recording, transcribing, reading, notice(Controller.Notice)
  }

  var look: Look {
    switch self {
    case .idle: .idle
    case .recording: .recording
    case .transcribing: .transcribing
    case .reading: .reading
    case .notice(let notice): .notice(notice)
    }
  }
}
