import SwiftUI

private extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255,
                  green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct JournalStyle {
    let hero: LinearGradient
    let highlight: Color
    let detail: Color
    let apricot = Color(rgb: JournalTheme.apricot)
    let ink: Color
    let tint: Color
    let comparison: Color
    let paper: Color
    // Keep enough contrast for both white labels and white button backgrounds.
    let onWhite: Color

    init(_ theme: JournalTheme, scheme: ColorScheme) {
        let p = theme.palette
        let dark = scheme == .dark
        hero = LinearGradient(colors: [Color(rgb: p.start), Color(rgb: p.end)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
        highlight = Color(rgb: p.highlight)
        detail = Color(rgb: p.detail)
        ink = Color(rgb: dark ? p.nightTint : p.ink)
        tint = Color(rgb: dark ? p.nightTint : p.tint)
        comparison = Color(rgb: dark ? p.nightComparison : p.comparison)
        paper = Color(rgb: dark ? p.nightPaper : p.paper)
        onWhite = Color(rgb: p.ink)
    }
}

private struct JournalStyleKey: EnvironmentKey {
    static let defaultValue = JournalStyle(.pine, scheme: .light)
}

extension EnvironmentValues {
    var journalStyle: JournalStyle {
        get { self[JournalStyleKey.self] }
        set { self[JournalStyleKey.self] = newValue }
    }
}

struct JournalAppearance: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let theme: JournalTheme

    func body(content: Content) -> some View {
        let style = JournalStyle(theme, scheme: scheme)
        content.environment(\.journalStyle, style).tint(style.tint)
    }
}

private struct JournalForm: ViewModifier {
    @Environment(\.journalStyle) private var style

    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background(style.paper)
            .listSectionSpacing(.compact)
    }
}

extension View {
    func journalForm() -> some View { modifier(JournalForm()) }
}
