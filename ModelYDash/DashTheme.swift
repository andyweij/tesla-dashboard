import SwiftUI
import UIKit

/// Calm, warm, minimal palette: ivory / warm charcoal surfaces, one terracotta accent.
enum Theme {
    static let background = Color(light: 0xF5F4EE, dark: 0x1F1E1C)
    static let surface = Color(light: 0xFFFFFF, dark: 0x2A2927)
    static let text = Color(light: 0x1F1E1D, dark: 0xF3F1EA)
    static let secondary = Color(light: 0x76746D, dark: 0xA29F96)
    static let hairline = Color(light: 0xE4E1D6, dark: 0x3A3935)
    static let accent = Color(light: 0xC6613F, dark: 0xDE8565)
    static let regen = Color(light: 0x4F8A5B, dark: 0x7DB487)
    static let warning = Color(light: 0xB7791F, dark: 0xE3A857)
    static let alert = Color(light: 0xC2402F, dark: 0xEE6B57)

    /// Ink-painting scroll on the dashboard: paper, and the ink drawn on it.
    static let paper = Color(light: 0xF8F4E8, dark: 0x2A2927)
    static let ink = Color(light: 0x282624, dark: 0xD9D1BC)

    /// Large readings: a quiet serif with fixed-width digits.
    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .regular, design: .serif).monospacedDigit()
    }

    static let title = Font.system(.title3, design: .serif).weight(.medium)
    static let label = Font.system(.caption).weight(.medium)
    static let body = Font.system(.subheadline)
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

extension View {
    /// Liquid Glass on iOS 26, frosted material with a hairline edge before that.
    @ViewBuilder
    func glass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Theme.hairline, lineWidth: 0.5))
        }
    }

    /// Surface fill for the dashboard's cards; see-through frosted glass over the bamboo-house painting.
    func panel(cornerRadius: CGFloat) -> some View { modifier(Panel(cornerRadius: cornerRadius)) }

    /// Plain card: surface fill, soft corners, hairline border.
    func card() -> some View {
        self.padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
    }
}

/// Small uppercase-style caption used above every reading.
struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Theme.label).tracking(0.6).foregroundColor(Theme.secondary)
    }
}

private struct OnBackdropKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The dashboard is drawn over the bamboo-house painting (no route).
    var onBackdrop: Bool {
        get { self[OnBackdropKey.self] }
        set { self[OnBackdropKey.self] = newValue }
    }
}

private struct Panel: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.onBackdrop) private var onBackdrop

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if onBackdrop {
            content.background(Theme.surface.opacity(0.35), in: shape).background(.ultraThinMaterial, in: shape)
        } else {
            content.background(Theme.surface, in: shape)
        }
    }
}
