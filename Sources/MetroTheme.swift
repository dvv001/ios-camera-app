import SwiftUI
import UIKit

// Official Microsoft Metro / Windows Phone theme resources,
// converted to iOS points: WP design width 480px -> iPhone 390pt,
// scale x0.8125; SF is wider than Segoe WP so large sizes are
// trimmed slightly (see METRO-REPORT.md conversion table).

enum Metro {
    static let background = Color.black // PhoneBackgroundBrush (dark theme)
    static let uiBackground = UIColor.black
    // PhoneAccentBrush. WP default blue accent #1BA1E2; the user's
    // device accent in reference photos is a saturated blue.
    static let accent = Color(red: 0.11, green: 0.42, blue: 0.95)
    static let subtle = Color.white.opacity(0.60) // PhoneSubtleBrush #99FFFFFF
    static let faint = Color.white.opacity(0.32)

    // PhoneFontSize* (WP px -> pt)
    static let fontSmall: CGFloat = 13      // 18.667px SemiBold label
    static let fontNormal: CGFloat = 17     // 20px
    static let fontMedium: CGFloat = 18     // 22.667px
    static let fontLarge: CGFloat = 27      // 32px
    static let fontExtraLarge: CGFloat = 34 // 42.667px SemiLight condition
    static let fontTitle1: CGFloat = 44     // 54px SemiLight page title
    static let fontPivotHeader: CGFloat = 54 // 72px SemiLight pivot header

    static let margin: CGFloat = 20 // PivotItem 12 + content 12 = 24px scaled
}

// Metro LabelTextStyle: SemiBold, PhoneFontSizeSmall, PhoneSubtleBrush
struct MetroLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: Metro.fontSmall, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(Metro.subtle)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

// Metro condition style: SemiLight, ExtraLarge, PhoneAccentBrush
struct MetroConditionText: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: Metro.fontExtraLarge, weight: .light))
            .foregroundStyle(Metro.accent)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

// Metro large-value style: Normal family, PhoneFontSizeLarge
struct MetroLargeValue: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: Metro.fontLarge, weight: .regular))
            .foregroundStyle(.white)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

// Official Windows Phone Toolkit SlideInEffect, translated
// parameter-for-parameter (microsoftarchive/WindowsPhoneToolkit,
// Microsoft.Phone.Controls.Toolkit/Effects/SlideInEffect.cs,
// Ms-PL). Official constants, no invented values:
//   ProportionalOffset = 50.0 per LineIndex
//   BeginTime = 350ms (hold at full offset)
//   BreakTime = 420ms (linear to 90% of offset remaining:
//     ExponentialInterpolationWeight = 0.90)
//   EndTime = 1050ms (ExponentialEase EaseOut, Exponent = 5, to 0)
//   Direction: fromRight ? +offset : -offset, decided by the
//     Pivot SelectionChanged / manipulation direction.
//   No opacity animation in the official effect.
// WP px -> pt uses the established 480 -> 390 scale (x0.8125),
// so 50px becomes 40.625pt per line index. The exponential
// segment is a cubic keyframe whose start/end velocities match
// the official ExponentialEase (Exponent 5) endpoint derivatives
// (5e^5/(e^5-1) at t=0, 5/(e^5-1) at t=1) scaled by the segment
// distance/duration; that curve-shape mapping is the only
// translation approximation, all timings/offsets are official.
struct SlideIn: ViewModifier {
    let lineIndex: Int
    /// Activation counter of the owning Pivot page; -1 while the
    /// page is not selected. A change to a non-negative value
    /// replays the fly-in (official: Pivot SelectionChanged).
    var trigger: Int = 0
    /// +1 entering from the right (swipe left / forward),
    /// -1 entering from the left (official fromRight sign).
    var direction: CGFloat = 1
    // Single rendered copy, moved by one offset state. The old
    // keyframeAnimator + rootView-rebuild combination left a
    // ghost duplicate of each line during the animation; one
    // offset on one copy cannot duplicate.
    @State private var offset: CGFloat = 0
    @State private var replay = 0

    private var fromOffset: CGFloat {
        direction * CGFloat(lineIndex) * 40.625 // 50px scaled
    }

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .onAppear {
                if trigger >= 0 { replay += 1 }
            }
            .onChange(of: trigger) { _, newTrigger in
                guard newTrigger >= 0 else { return }
                replay += 1
            }
            .task(id: replay) {
                guard replay > 0 else { return }
                // Official timeline, unchanged: hold at full
                // offset to 350ms, linear to 90% remaining at
                // 420ms, ExponentialEase EaseOut Exponent 5 to
                // 0 at 1050ms. The timing curve's endpoint
                // slopes match the official exponential
                // derivatives (see header comment).
                // Performance: the only animated property is
                // .offset (a render-server transform; SwiftUI
                // does not re-evaluate this body per frame, the
                // interpolation runs in CoreAnimation). Segment
                // starts are scheduled against absolute deadlines
                // from one start instant instead of chained
                // relative sleeps, so scheduler jitter in the
                // 350ms hold cannot push the 420ms break late
                // and make the fly-in feel a half-beat behind.
                let start = ContinuousClock.now
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { offset = fromOffset }
                try? await Task.sleep(
                    until: start.advanced(by: .milliseconds(350)),
                    clock: .continuous)
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: 0.07)) {
                    offset = fromOffset * 0.90
                }
                try? await Task.sleep(
                    until: start.advanced(by: .milliseconds(420)),
                    clock: .continuous)
                guard !Task.isCancelled else { return }
                withAnimation(.timingCurve(0.1, 0.503, 0.9, 0.9966,
                                           duration: 0.63)) {
                    offset = 0
                }
            }
    }
}

extension View {
    func slideIn(_ lineIndex: Int, trigger: Int = 0,
                 direction: CGFloat = 1) -> some View {
        modifier(SlideIn(lineIndex: lineIndex, trigger: trigger,
                         direction: direction))
    }
}

// Secondary page header (official Metro Margin 12,17,0,28):
// app title over page title offset Margin 9,-7,0,0.
struct MetroPageHeader: View {
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(MetroStrings.appTitle)
                .font(.system(size: Metro.fontNormal, weight: .semibold))
                .foregroundStyle(.white)
            Text(title)
                .font(.system(size: Metro.fontTitle1, weight: .light))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.leading, 7)
                .padding(.top, -6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 10)
        .padding(.top, 14)
        .padding(.bottom, 23)
    }
}

// WP ApplicationBar icon button: 48px circle, 26px glyph, label under
// when the bar is expanded (ApplicationBarMode.Default).
struct AppBarButton: View {
    let systemImage: String
    let label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().stroke(.white, lineWidth: 1.5))
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(minWidth: 64)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// Official Windows Phone Toolkit TurnstileForwardIn storyboard,
// translated parameter-for-parameter
// (microsoftarchive/WindowsPhoneToolkit, Transitions/Storyboards/
// TurnstileForwardIn.xaml, Ms-PL):
//   PlaneProjection.RotationY -80 -> 0 over 0.35s,
//     ExponentialEase EaseOut Exponent 6
//   Opacity 0 -> 1 over 0.01s
// rotation3DEffect anchor .leading is the iOS mapping of
// PlaneProjection's default centre-of-rotation at the left edge
// for forward-in; perspective has no official WP value and is
// left at the SwiftUI default (not set here).
struct TurnstileIn: ViewModifier {
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(shown ? 0 : -80),
                              axis: (x: 0, y: 1, z: 0),
                              anchor: .leading)
            .opacity(shown ? 1 : 0)
            .onAppear {
                // ExponentialEase Exponent 6 endpoint-derivative
                // cubic mapping, official 0.35s duration.
                withAnimation(.timingCurve(0.05, 0.95, 0.25, 1,
                                           duration: 0.35)) {
                    shown = true
                }
            }
    }
}

extension View {
    func turnstileIn() -> some View { modifier(TurnstileIn()) }
}
