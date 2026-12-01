import SwiftUI

/// Moodroll's whole look: photo-first, near-black, system type, flat cards, one warm accent.
enum Theme {
    static let background = Color(hex: 0x0B0B0C)
    static let surface = Color(hex: 0x161618)
    static let raised = Color(hex: 0x202023)
    static let hairline = Color.white.opacity(0.09)
    static let ink = Color(hex: 0xF2F0EC)
    static let inkSoft = Color(hex: 0xF2F0EC).opacity(0.62)
    static let inkFaint = Color(hex: 0xF2F0EC).opacity(0.38)
    /// The one accent: picks, the main button, match scores.
    static let accent = Color(hex: 0xE9B48E)
    static let onAccent = Color(hex: 0x1A1210)

    static let corner: CGFloat = 14
    static let gutter: CGFloat = 8
    static let margin: CGFloat = 16
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }

    init(_ lab: LabColor) {
        let c = lab.srgb
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b)
    }
}

extension Font {
    static let wordmark = Font.system(size: 30, weight: .bold).width(.condensed)
    static let screenTitle = Font.system(size: 28, weight: .bold)
    static let cardTitle = Font.system(size: 17, weight: .semibold)
    static let label = Font.system(size: 13, weight: .medium)
    static let caption = Font.system(size: 12, weight: .regular)
}

/// The main action on a screen: full width, accent fill.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(Theme.accent.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35),
                        in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}

/// A quiet secondary action.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(Theme.surface.opacity(configuration.isPressed ? 0.7 : 1),
                        in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Theme.hairline))
    }
}
