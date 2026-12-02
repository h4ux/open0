// SPDX-License-Identifier: Apache-2.0
// Porthole for Mac: a menu bar app. No Dock icon (LSUIElement).

import PortholeHostKit
import SwiftUI

@main
struct PortholeMacApp: App {
    @StateObject private var model = HostModel()

    var body: some Scene {
        MenuBarExtra {
            MenuPanel()
                .environmentObject(model)
        } label: {
            Image(systemName: menuIcon)
        }
        .menuBarExtraStyle(.window)

        Window("Add a Device", id: "pairing") {
            PairingView()
                .environmentObject(model)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }

    private var menuIcon: String {
        if model.snapshot?.session != nil { return "circle.circle.fill" }
        if !model.permissionsOK || model.startError != nil { return "exclamationmark.circle" }
        return "circle.circle"
    }
}

// MARK: - Shared bits

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct StatusDot: View {
    var color: Color
    var pulsing = false
    @State private var on = false
    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .overlay(Circle().stroke(color.opacity(0.5), lineWidth: 4).scaleEffect(on ? 1.8 : 1).opacity(pulsing ? (on ? 0 : 1) : 0))
            .onAppear {
                guard pulsing else { return }
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { on = true }
            }
    }
}

struct AppGlyph: View {
    var size: CGFloat = 34
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.45, blue: 0.98), Color(red: 0.42, green: 0.25, blue: 0.95)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().strokeBorder(.white.opacity(0.95), lineWidth: size * 0.09).padding(size * 0.2)
            Circle().fill(.white.opacity(0.35)).padding(size * 0.36)
        }
        .frame(width: size, height: size)
    }
}

extension PairedDevice {
    var symbol: String {
        let n = name.lowercased()
        if n.contains("ipad") { return "ipad" }
        if n.contains("mac") { return "laptopcomputer" }
        return "iphone"
    }
}

func relative(_ date: Date) -> String {
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .full
    return f.localizedString(for: date, relativeTo: Date())
}
