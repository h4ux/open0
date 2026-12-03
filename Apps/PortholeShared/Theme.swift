// SPDX-License-Identifier: Apache-2.0
// The app's accent color and light or dark look.

import SwiftUI

enum Theme: String, CaseIterable, Identifiable {
    case green, blue, purple, pink, orange, graphite
    var id: String { rawValue }
    var name: String {
        switch self {
        case .green: String(localized: "Green")
        case .blue: String(localized: "Blue")
        case .purple: String(localized: "Purple")
        case .pink: String(localized: "Pink")
        case .orange: String(localized: "Orange")
        case .graphite: String(localized: "Graphite")
        }
    }
    static let key = "appearance.theme"

    /// Nil is the app's own green. Dark enough for white text on it.
    var tint: Color? {
        switch self {
        case .green: nil
        case .blue: Self.pair(0x0A5FC2, 0x2A78DC)
        case .purple: Self.pair(0x6A3FB5, 0x8A5FD6)
        case .pink: Self.pair(0xB02A68, 0xCB4583)
        case .orange: Self.pair(0xA84A00, 0xBF5A0A)
        case .graphite: Self.pair(0x4A5450, 0x6B7772)
        }
    }

    var swatch: Color { tint ?? Color("AccentColor") }

    private static func pair(_ light: Int, _ dark: Int) -> Color {
        func rgb(_ v: Int) -> (CGFloat, CGFloat, CGFloat) {
            (CGFloat(v >> 16 & 255) / 255, CGFloat(v >> 8 & 255) / 255, CGFloat(v & 255) / 255)
        }
        #if os(iOS)
        return Color(UIColor { t in
            let c = rgb(t.userInterfaceStyle == .dark ? dark : light)
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #else
        return Color(NSColor(name: nil) { a in
            let c = rgb(a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #endif
    }
}

enum Look: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var name: String {
        switch self {
        case .system: String(localized: "Automatic")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }
    var scheme: ColorScheme? { self == .system ? nil : (self == .light ? .light : .dark) }
    static let key = "appearance.look"
}

private struct Themed: ViewModifier {
    @AppStorage(Theme.key) private var theme = Theme.green
    @AppStorage(Look.key) private var look = Look.system
    func body(content: Content) -> some View {
        content.tint(theme.tint).preferredColorScheme(look.scheme)
    }
}

extension View {
    func themed() -> some View { modifier(Themed()) }
}

struct AppearanceSettings: View {
    @AppStorage(Theme.key) private var theme = Theme.green
    @AppStorage(Look.key) private var look = Look.system

    var body: some View {
        LabeledContent("Color") {
            HStack(spacing: 10) {
                ForEach(Theme.allCases) { t in
                    Button { theme = t } label: {
                        Circle().fill(t.swatch).frame(width: 24, height: 24)
                            .overlay { if t == theme { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                            .frame(minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t.name)
                    .accessibilityLabel(t.name)
                    .accessibilityAddTraits(t == theme ? .isSelected : [])
                }
            }
        }
        Picker("Look", selection: $look) {
            ForEach(Look.allCases) { Text($0.name).tag($0) }
        }
    }
}
