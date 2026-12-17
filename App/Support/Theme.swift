import SwiftUI

/// Design tokens (see docs/DESIGN.md). Black night sky, one warm "starlight" accent, system type.
enum Theme {
    static let background = Color.black
    /// Grouped rows and the voice sheet sit one step above the sky.
    static let surface = Color(white: 0.075)
    static let separator = Color.white.opacity(0.1)
    /// Warm starlight. Used for the primary action, selection and progress only.
    static let accent = Color(red: 0.95, green: 0.80, blue: 0.52)
    /// Text on accent fills.
    static let onAccent = Color.black
    static let primaryText = Color.white
    static let secondaryText = Color(white: 0.62)
    static let warning = Color(red: 1.0, green: 0.62, blue: 0.35)
    /// Memory badges only: yellow = tight fit, red = won't run here.
    static let tightFit = Color(red: 1.0, green: 0.84, blue: 0.25)
    static let tooLarge = Color(red: 1.0, green: 0.36, blue: 0.33)
    /// The Pro gem (ProGem) and the symbols on the Pro page. Nothing else uses it, so it always means Pro.
    static let gold = Color(red: 1.0, green: 0.80, blue: 0.22)

    enum Radius {
        static let button: CGFloat = 14
        static let sheet: CGFloat = 20
        static let field: CGFloat = 10
    }
}

/// The one primary button style in the app: full width, accent fill, dark label.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.accent.opacity(isEnabled ? 1 : 0.35),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

extension View {
    /// Grouped-list rows over the star field.
    func skyRow() -> some View {
        listRowBackground(Theme.surface)
    }
}
