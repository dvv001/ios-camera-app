import SwiftUI
import UIKit

// Translated from HaruApp/App.xaml (MIT, FriendsNone/Haru) and the
// Windows Phone theme resources it references. WP design width 480px
// -> iPhone 390pt, scale x0.8125; SF is wider than Segoe WP so large
// sizes are trimmed slightly (see METRO-REPORT.md conversion table).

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

    static let margin: CGFloat = 20 // PivotItem 12 + Haru 12 = 24px scaled
}

// App.xaml LabelTextStyle: SemiBold, PhoneFontSizeSmall, PhoneSubtleBrush
struct HaruLabel: View {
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

// App.xaml ConditionTextStyle: SemiLight, ExtraLarge, PhoneAccentBrush
struct HaruConditionText: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: Metro.fontExtraLarge, weight: .light))
            .foregroundStyle(Metro.accent)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

// MainPage.xaml LargeValueTextStyle: Normal family, PhoneFontSizeLarge
struct HaruLargeValue: View {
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

// toolkit:SlideInEffect.LineIndex — staggered slide-in per line index.
struct SlideIn: ViewModifier {
    let lineIndex: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown ? 0 : 60)
            .onAppear {
                withAnimation(.easeOut(duration: 0.35)
                    .delay(Double(max(lineIndex - 1, 0)) * 0.06)) {
                    shown = true
                }
            }
    }
}

extension View {
    func slideIn(_ lineIndex: Int) -> some View {
        modifier(SlideIn(lineIndex: lineIndex))
    }
}

// Search/Favorites/Settings page header (Margin 12,17,0,28):
// PhoneTextNormalStyle app title over PhoneTextTitle1Style page title
// offset Margin 9,-7,0,0.
struct HaruPageHeader: View {
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(HaruStrings.appTitle)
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

// App.xaml TurnstilePageTransition approximation for sheet pages:
// rotate in around the leading edge like a turnstile.
struct TurnstileIn: ViewModifier {
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(shown ? 0 : -55),
                              axis: (x: 0, y: 1, z: 0),
                              anchor: .leading,
                              perspective: 0.6)
            .opacity(shown ? 1 : 0.2)
            .onAppear {
                withAnimation(.easeOut(duration: 0.38)) { shown = true }
            }
    }
}

extension View {
    func turnstileIn() -> some View { modifier(TurnstileIn()) }
}
