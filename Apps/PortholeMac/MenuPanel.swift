// SPDX-License-Identifier: Apache-2.0
// The panel that drops down from the menu bar icon.

import PortholeCore
import PortholeHostKit
import SwiftUI

struct MenuPanel: View {
    @EnvironmentObject var model: HostModel
    @EnvironmentObject var clipboard: ClipboardHistory
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var showHistory = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !model.permissionsOK { permissionsCard }
            if let error = model.startError { errorCard(error) }

            sessionCard
            aiCard
            if clipboard.enabled { clipboardCard }
            connectionCard
            if model.snapshot?.tailcatActive == true { devicesCard }

            footer
        }
        .padding(14)
        .frame(width: 340)
    }

    // MARK: Clipboard history

    private var clipboardCard: some View {
        Button { showHistory = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "list.clipboard").frame(width: 20).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Clipboard History").font(.callout)
                    Text(clipboard.items.isEmpty ? String(localized: "Nothing copied yet")
                                                  : String(localized: "\(clipboard.items.count) recent items"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showHistory, arrowEdge: .leading) {
            ClipboardHistoryList(history: clipboard) { clipboard.copyLocal($0) }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            AppGlyph()
            VStack(alignment: .leading, spacing: 2) {
                Text("Open0").font(.headline)
                HStack(spacing: 6) {
                    StatusDot(color: statusColor, pulsing: model.snapshot?.session != nil)
                    Text(statusText).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(model.snapshot?.hostName ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var statusColor: Color {
        if model.startError != nil || !model.permissionsOK { return .orange }
        if model.snapshot?.session != nil { return .green }
        return model.isRunning ? .accentColor : .secondary
    }

    private var statusText: String {
        if !model.permissionsOK { return String(localized: "Needs permission") }
        if model.startError != nil { return String(localized: "Needs attention") }
        if model.snapshot?.session != nil { return String(localized: "In use") }
        if model.busy { return String(localized: "Starting…") }
        return model.isRunning ? String(localized: "Ready") : String(localized: "Stopped")
    }

    // MARK: Permissions / errors

    private var permissionsCard: some View {
        Card {
            Label("Open0 needs two permissions", systemImage: "lock.shield").font(.subheadline.weight(.semibold))
            permissionRow(String(localized: "Screen Recording"), String(localized: "to show your screen"), ok: model.screenRecordingOK) { model.requestScreenRecording() }
            permissionRow(controlPermissionName, String(localized: "to control mouse and keyboard"), ok: model.accessibilityOK) { model.requestAccessibility() }
        }
    }

    /// Recent macOS versions show the Accessibility permission as "Device Control and Data Access".
    private var controlPermissionName: String {
        if #available(macOS 27, *) { return String(localized: "Device Control and Data Access") }
        return String(localized: "Accessibility")
    }

    private func permissionRow(_ title: String, _ why: String, ok: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok ? .green : .secondary)
                .accessibilityLabel(ok ? "Allowed" : "Not allowed yet")
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.callout)
                Text(why).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !ok { Button("Allow…", action: action).controlSize(.small) }
        }
    }

    private func errorCard(_ message: String) -> some View {
        Card {
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Button("Try Again") { Task { await model.restart() } }.controlSize(.small)
        }
    }

    // MARK: Session

    @ViewBuilder
    private var sessionCard: some View {
        if let s = model.snapshot?.session {
            Card {
                HStack(spacing: 10) {
                    Image(systemName: s.device?.symbol ?? s.symbol)
                        .font(.title2).foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.peerName).font(.callout.weight(.semibold)).lineLimit(1)
                        if let what = s.device?.summary { Text(verbatim: what).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text("\(s.activity) · \(s.viaName) · \(s.elapsed)")
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    Spacer()
                    Button("Disconnect", role: .destructive) { model.disconnect() }
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: AI app

    @ViewBuilder
    private var aiCard: some View {
        if let s = model.snapshot?.ai {
            Card {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").font(.title2).foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.peer.name).font(.callout.weight(.semibold)).lineLimit(1)
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text("\(s.activity) · \(s.elapsed)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    Spacer()
                    Button("Stop", role: .destructive) { model.stopAI() }.controlSize(.small)
                }
            }
        }
    }

    // MARK: Connection

    private var connectionCard: some View {
        Card {
            Text("Connection").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let snap = model.snapshot {
                transportRow(icon: "point.3.connected.trianglepath.dotted", title: "Tailscale",
                             detail: snap.tailscaleActive
                                ? String(localized: "\(snap.tailscale.shortName ?? snap.tailscale.ipv4 ?? "") · access set by your tailnet ACL")
                                : snap.tailscale.summary,
                             active: snap.tailscaleActive)
                transportRow(icon: "bolt.horizontal.circle", title: "Tailcat",
                             detail: snap.tailcatActive ? String(localized: "Built in · pair once with a QR code") : String(localized: "Off"),
                             active: snap.tailcatActive,
                             toggle: Binding(get: { snap.tailcatActive }, set: { model.setTailcat($0) }),
                             // Tailcat can't be switched off when it is the only way in.
                             canToggle: !model.busy && (!snap.tailcatActive || snap.tailscale.running))
                if !snap.tailscale.running && snap.tailcatActive {
                    Text("Tip: with Tailscale on this Mac, your devices connect with no pairing at all.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func transportRow(icon: String, title: String, detail: String, active: Bool,
                              toggle: Binding<Bool>? = nil, canToggle: Bool = true) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 20).foregroundStyle(active ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.callout)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if let toggle {
                Toggle(title, isOn: toggle).labelsHidden().toggleStyle(.switch).controlSize(.mini).disabled(!canToggle)
            }
            StatusDot(color: active ? .green : Color.secondary.opacity(0.4))
        }
    }

    // MARK: Devices

    private var devicesCard: some View {
        Card {
            HStack {
                Text("Paired devices").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if model.settings.autoRevokeDays > 0 {
                    Text("Removed after \(model.settings.autoRevokeDays) days unused")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            let devices = model.snapshot?.devices ?? []
            if devices.isEmpty {
                Text("No devices yet.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(devices) { d in
                DeviceRow(device: d, days: model.settings.autoRevokeDays,
                          inUse: model.snapshot?.session?.deviceID == d.id,
                          setTerminal: { model.setTerminal($0, device: d) }) {
                    Task { await model.revoke(d) }
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Button {
                openWindow(id: "pairing")
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Add a Device…", systemImage: "qrcode").lineLimit(1)
            }
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(!model.isRunning)

            Spacer()
            Button { openWindow(id: "macs"); NSApp.activate(ignoringOtherApps: true) } label: { Image(systemName: "desktopcomputer") }
                .help("Control another Mac").accessibilityLabel("Control another Mac")
            Button { openWindow(id: "help"); NSApp.activate(ignoringOtherApps: true) } label: { Image(systemName: "person.2.wave.2") }
                .help("Help someone with their iPhone or iPad")
                .accessibilityLabel("Help someone")
            Button { openSettings(); NSApp.activate(ignoringOtherApps: true) } label: { Image(systemName: "gearshape") }
                .help("Settings").accessibilityLabel("Settings")
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .help("Quit Open0").accessibilityLabel("Quit Open0")
        }
        .buttonStyle(.borderless)
        .controlSize(.regular)
    }

}

struct DeviceRow: View {
    let device: PairedDevice
    let days: Int
    let inUse: Bool
    let setTerminal: (Bool) -> Void
    let revoke: () -> Void
    @State private var hovering = false
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.symbol).frame(width: 20).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(device.name).font(.callout).lineLimit(1)
                if let what = device.info?.summary { Text(verbatim: what).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                Text(detail).font(.caption).foregroundStyle(expiringSoon ? .orange : .secondary)
            }
            Spacer()
            if TerminalShell.available {
                Toggle(isOn: Binding(get: { device.terminalAllowed == true }, set: setTerminal)) { Image(systemName: "terminal") }
                    .toggleStyle(.button).controlSize(.small)
                    .help(device.terminalAllowed == true ? String(localized: "\(device.name) may open a terminal") : String(localized: "Let \(device.name) open a terminal"))
                    .accessibilityLabel("Terminal for \(device.name)")
            }
            if inUse {
                Text("In use").font(.caption2.weight(.semibold)).foregroundStyle(.green)
            } else if hovering {
                Button(role: .destructive) { confirming = true } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Remove \(device.name)").accessibilityLabel("Remove \(device.name)")
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .confirmationDialog("Remove \(device.name)?", isPresented: $confirming) {
            Button("Remove", role: .destructive, action: revoke)
        } message: {
            Text("It will need a new pairing code to connect again.")
        }
    }

    private var expiry: Date? { device.expiry(autoRevokeDays: days) }

    private var expiringSoon: Bool {
        guard let expiry else { return false }
        return expiry.timeIntervalSinceNow < 3 * 86_400
    }

    private var detail: String {
        var parts = [String(localized: "Used \(relative(device.lastActivity))")]
        if let expiry { parts.append("expires \(relative(expiry))") }
        return parts.joined(separator: " · ")
    }
}
