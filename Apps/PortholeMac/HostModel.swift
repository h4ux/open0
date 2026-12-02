// SPDX-License-Identifier: Apache-2.0
// Bridges the host engine to SwiftUI.

import AppKit
import CoreGraphics
import PortholeCore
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

    /// Local notifications on this Mac. Nothing is sent to a push service.
    @Published var notificationsOn = UserDefaults.standard.object(forKey: "notifications") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notificationsOn, forKey: "notifications") }
    }
    @Published var shareUsage = Usage.enabled {
        didSet { let on = shareUsage; Task { await Usage.setEnabled(on) } }
    }
    @Published var showInUseBar = UserDefaults.standard.object(forKey: "inUseBar") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showInUseBar, forKey: "inUseBar"); updateInUseBar() }
    }
    private let inUseBar = InUseBarController()
    private var askedAccessibility = false
    private var lastRefusalNotice = Date.distantPast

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
        followScreenLock()
        Task { await start() }
        Task {
            while Backend.current != nil {      // the Mac app stays open for days
                await FeatureFlags.refresh(platform: "macos")
                await Usage.countToday(platform: "macos", device: "mac")
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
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
        updateInUseBar()
    }

    private func updateInUseBar() {
        inUseBar.update(showInUseBar ? snapshot?.session : nil) { [weak self] in self?.disconnect() }
    }

    func setTerminal(_ on: Bool, device: PairedDevice) {
        // Taking access away never asks; giving it does.
        Task {
            if on, !(await AppLock.shared.require("let \(device.name) open a terminal")) { return }
            server?.setTerminalAllowed(on, deviceID: device.id)
            refresh()
        }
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
            notify(s.kind == .terminal ? "\(s.peerName) opened a terminal on this Mac" : "\(s.peerName) is controlling this Mac",
                   "Connected via \(s.viaName). Click the Porthole menu to disconnect.")
        case .error(let message):
            startError = message
        case .sessionEnded(let s):
            notify("\(s.peerName) disconnected", "It can no longer control this Mac until it connects again.")
        case .refused(let reason):
            // A peer can retry quickly, so show at most one a minute.
            if Date().timeIntervalSince(lastRefusalNotice) > 60 {
                lastRefusalNotice = Date()
                notify("Connection refused", reason)
            }
        case .stateChanged:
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

    /// On: alongside Tailscale. Off: Tailscale only.
    func setTailcat(_ on: Bool) {
        Task {
            if on, !(await AppLock.shared.require("turn on Tailcat")) { return }
            update { $0.mode = on ? .both : .tailscale }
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

    private func followScreenLock() {
        let lock: @Sendable (Notification) -> Void = { _ in Task { @MainActor in AppLock.shared.lockNow() } }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: lock)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main, using: lock)
        }
    }

    // MARK: Permissions

    func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() {
            open("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture")
        }
    }

    func requestAccessibility() {
        // The first click shows macOS's own prompt, which also adds Porthole to the list.
        // Opening Settings at the same time would compete with it, so that waits for the next click.
        if askedAccessibility {
            open("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")
        } else {
            askedAccessibility = true
            _ = InputInjector.hasAccessibility(prompt: true)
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
        guard notificationsOn else { return }
        let content = UNMutableNotificationContent()
        content.title = String(title.prefix(100))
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
