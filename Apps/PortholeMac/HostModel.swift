// SPDX-License-Identifier: Apache-2.0
// Bridges the host engine to SwiftUI.

import AppKit
import CoreGraphics
import PortholeHostKit
import ServiceManagement
import SwiftUI
import UserNotifications

@MainActor
final class HostModel: ObservableObject {
    @Published private(set) var snapshot: HostSnapshot?
    @Published private(set) var pairing: PairingInfo?
    @Published private(set) var startError: String?
    @Published private(set) var screenRecordingOK = CGPreflightScreenCaptureAccess()
    @Published private(set) var accessibilityOK = InputInjector.hasAccessibility(prompt: false)
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var busy = false

    let server: HostServer?
    private var permissionTimer: Timer?

    var permissionsOK: Bool { screenRecordingOK && accessibilityOK }
    var settings: HostSettings { snapshot?.settings ?? server?.settings ?? HostSettings() }
    var isRunning: Bool { snapshot?.running == true }

    init() {
        do {
            server = try HostServer()
        } catch {
            server = nil
            startError = "Couldn't load Porthole's settings: \(error.localizedDescription)"
        }
        server?.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        startPermissionPolling()
        Task { await start() }
    }

    // MARK: Engine

    func start() async {
        guard let server else { return }
        busy = true
        defer { busy = false }
        do {
            try await server.start()
            startError = nil
        } catch {
            startError = error.localizedDescription
        }
        refresh()
    }

    func restart() async {
        guard let server else { return }
        busy = true
        defer { busy = false }
        do {
            try await server.restart()
            startError = nil
        } catch {
            startError = error.localizedDescription
        }
        refresh()
    }

    func refresh() {
        snapshot = server?.snapshot()
    }

    private func handle(_ event: HostEvent) {
        switch event {
        case .pairingOpened(let info):
            pairing = info
        case .pairingClosed:
            if pairing?.kind == .tailcat { pairing = nil }
        case .paired(let name):
            notify("Paired \(name)", "It can now connect to this Mac over Tailcat.")
        case .revoked(let name, let reason):
            notify("Removed \(name)", reason)
        case .sessionStarted(let s):
            notify("\(s.peerName) is controlling this Mac", "Connected via \(s.via == .tailscale ? "Tailscale" : "Tailcat"). Click the Porthole menu to disconnect.")
        case .error(let message):
            startError = message
        case .sessionEnded, .refused, .stateChanged:
            break
        }
        refresh()
    }

    // MARK: Actions

    func openPairing() async {
        guard let server else { return }
        do {
            pairing = try await server.openPairing()
        } catch {
            startError = error.localizedDescription
        }
    }

    func closePairing() async {
        pairing = nil
        await server?.cancelPairing()
    }

    func revoke(_ device: PairedDevice) async {
        await server?.revoke(deviceID: device.id)
        refresh()
    }

    func disconnect() {
        server?.disconnectSession()
    }

    func update(_ change: (inout HostSettings) -> Void) {
        guard let server else { return }
        var s = settings
        change(&s)
        let new = s
        Task {
            do { try await server.updateSettings(new) } catch { startError = error.localizedDescription }
            refresh()
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            startError = "Couldn't change the login item: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Permissions

    func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        }
    }

    func requestAccessibility() {
        if !InputInjector.hasAccessibility(prompt: true) {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        }
    }

    private func startPermissionPolling() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let sr = CGPreflightScreenCaptureAccess()
                let ax = InputInjector.hasAccessibility(prompt: false)
                if sr != self.screenRecordingOK { self.screenRecordingOK = sr }
                if ax != self.accessibilityOK { self.accessibilityOK = ax }
            }
        }
    }

    // MARK: Helpers

    func open(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// A Tailscale policy grant limiting port access to the user's own devices.
    var aclSnippet: String {
        let user = snapshot?.tailscale.loginName ?? "you@example.com"
        let port = settings.port
        return """
        "grants": [
          {
            "src": ["\(user)"],
            "dst": ["\(user)"],
            "ip":  ["tcp:\(port)"]
          }
        ]
        """
    }
}
