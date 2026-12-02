// SPDX-License-Identifier: Apache-2.0
// The panel that drops down from the menu bar icon.

import PortholeCore
import PortholeHostKit
import SwiftUI

struct MenuPanel: View {
    @EnvironmentObject var model: HostModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !model.permissionsOK { permissionsCard }
            if let error = model.startError { errorCard(error) }

            sessionCard
            connectionCard
            if model.snapshot?.tailcatActive == true { devicesCard }

            footer
        }
        .padding(14)
        .frame(width: 340)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            AppGlyph()
            VStack(alignment: .leading, spacing: 2) {
                Text("Porthole").font(.headline)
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
        if !model.permissionsOK { return "Needs permission" }
        if model.startError != nil { return "Needs attention" }
        if model.snapshot?.session != nil { return "In use" }
        if model.busy { return "Starting…" }
        return model.isRunning ? "Ready" : "Stopped"
    }

    // MARK: Permissions / errors

    private var permissionsCard: some View {
        Card {
            Label("Porthole needs two permissions", systemImage: "lock.shield").font(.subheadline.weight(.semibold))
            permissionRow("Screen Recording", "to show your screen", ok: model.screenRecordingOK) { model.requestScreenRecording() }
            permissionRow("Accessibility", "to control mouse and keyboard", ok: model.accessibilityOK) { model.requestAccessibility() }
        }
    }

    private func permissionRow(_ title: String, _ why: String, ok: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok ? .green : .secondary)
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
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.title2).foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.peerName).font(.callout.weight(.semibold)).lineLimit(1)
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text("Controlling this Mac · \(viaName(s.via)) · \(duration(since: s.startedAt))")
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

    // MARK: Connection

    private var connectionCard: some View {
        Card {
            Text("Connection").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let snap = model.snapshot {
                transportRow(icon: "point.3.connected.trianglepath.dotted", title: "Tailscale",
                             detail: snap.tailscaleActive
                                ? "\(snap.tailscale.shortName ?? snap.tailscale.ipv4 ?? "") · access set by your tailnet ACL"
                                : snap.tailscale.summary,
                             active: snap.tailscaleActive)
                transportRow(icon: "bolt.horizontal.circle", title: "Tailcat",
                             detail: snap.tailcatActive ? "Built in · pair once with a QR code" : "Off",
                             active: snap.tailcatActive)
                if !snap.tailscale.running && snap.tailcatActive {
                    Text("Tip: with Tailscale on this Mac, your devices connect with no pairing at all.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func transportRow(icon: String, title: String, detail: String, active: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 20).foregroundStyle(active ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.callout)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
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
                          inUse: model.snapshot?.session?.deviceID == d.id) {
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
                Label("Add a Device…", systemImage: "qrcode")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.isRunning)

            Spacer()
            Button { openSettings(); NSApp.activate(ignoringOtherApps: true) } label: { Image(systemName: "gearshape") }
                .help("Settings")
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .help("Quit Porthole")
        }
        .buttonStyle(.borderless)
        .controlSize(.regular)
    }

    private func viaName(_ via: ConnectionMode) -> String { via == .tailscale ? "Tailscale" : "Tailcat" }

    private func duration(since start: Date) -> String {
        let s = Int(Date().timeIntervalSince(start))
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

struct DeviceRow: View {
    let device: PairedDevice
    let days: Int
    let inUse: Bool
    let revoke: () -> Void
    @State private var hovering = false
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.symbol).frame(width: 20).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(device.name).font(.callout).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(expiringSoon ? .orange : .secondary)
            }
            Spacer()
            if inUse {
                Text("In use").font(.caption2.weight(.semibold)).foregroundStyle(.green)
            } else if hovering {
                Button(role: .destructive) { confirming = true } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Remove \(device.name)")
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
        var parts = ["Used \(relative(device.lastActivity))"]
        if let expiry { parts.append("expires \(relative(expiry))") }
        return parts.joined(separator: " · ")
    }
}
