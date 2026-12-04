// SPDX-License-Identifier: Apache-2.0

import PortholeCore
import PortholeHostKit
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            AccessSettings().tabItem { Label("Access", systemImage: "lock.shield") }
            if !Sandbox.active {
                AISettingsView().tabItem { Label("AI", systemImage: "sparkles") }
            }
            QualitySettings().tabItem { Label("Quality", systemImage: "sparkles.tv") }
            AboutSettings().tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 500)
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject var model: HostModel
    @EnvironmentObject var hosts: HostsModel
    @EnvironmentObject var clipboard: ClipboardHistory
    @State private var portText = ""

    private func applyPort() {
        guard let p = Int(portText), (1024...65535).contains(p) else { return }
        model.update { $0.port = UInt16(p) }
    }

    var body: some View {
        Form {
            Picker("Connect using", selection: binding(\.mode)) {
                Text("Automatic").tag(HostSettings.Mode.auto)
                Text("Tailscale only").tag(HostSettings.Mode.tailscale)
                Text("Tailcat only").tag(HostSettings.Mode.tailcat)
                Text("Both").tag(HostSettings.Mode.both)
            }
            Text(modeHelp).font(.caption).foregroundStyle(.secondary)

            AppearanceSettings()

            Toggle("Open Open0 at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))

            Picker("Keep this Mac awake", selection: binding(\.keepAwake)) {
                Text("Only while a device is connected").tag(HostSettings.KeepAwake.never)
                Text("Whenever it's plugged in").tag(HostSettings.KeepAwake.onPower)
                Text("Always").tag(HostSettings.KeepAwake.always)
            }
            Text("A Mac that is asleep can't be reached. The display may still turn off; connecting turns it back on. Closing a laptop's lid still makes it sleep.")
                .font(.caption).foregroundStyle(.secondary)

            Toggle("Show notifications", isOn: $model.notificationsOn)
            Toggle("Show who is connected on screen", isOn: $model.showInUseBar)
            Text("When a device connects, disconnects, pairs, is removed or is refused. They stay on this Mac.")
                .font(.caption).foregroundStyle(.secondary)

            Toggle("Keep a clipboard history", isOn: $clipboard.enabled)
            Text("Remembers the last \(ClipboardHistory.max) things you copy, in the menu and in a session's toolbar, so you can put one back on the clipboard here and on a Mac you're connected to. Kept in memory only, never saved to disk, and passwords are skipped.")
                .font(.caption).foregroundStyle(.secondary)

            if Backend.current != nil {
                Toggle("Send access notices to phones that ask for them", isOn: binding(\.pushToPhones))
                Toggle("Share anonymous usage", isOn: $model.shareUsage)
                Text("Once a day: a random ID, app version, macOS version and device type. Turning it off deletes what was sent.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            LabeledContent("Port") {
                HStack {
                    TextField("7300", text: $portText)
                        .frame(width: 80)
                        .onSubmit(applyPort)
                    if UInt16(portText) != model.settings.port {
                        Button("Apply", action: applyPort).controlSize(.small)
                            .disabled(!(1024...65535).contains(Int(portText) ?? 0))
                    }
                }
            }
            if let ts = model.snapshot?.tailscale {
                LabeledContent("Tailscale") { Text(ts.summary).foregroundStyle(.secondary) }
            }
            SyncSettings(hosts: hosts)
        }
        .formStyle(.grouped)
        .onAppear { portText = String(model.settings.port) }
    }

    private var modeHelp: String {
        switch model.settings.mode {
        case .auto: return String(localized: "Uses Tailscale when it's running on this Mac. Otherwise uses the built-in Tailcat. To use Tailcat as well, choose Both.")
        case .tailscale: return String(localized: "Only devices on your tailnet that your ACL allows.")
        case .tailcat: return String(localized: "Only devices paired with a QR code. No Tailscale account needed.")
        case .both: return String(localized: "Tailnet devices (ACL) and paired Tailcat devices.")
        }
    }

    private func binding<T>(_ key: WritableKeyPath<HostSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: key] }, set: { v in model.update { $0[keyPath: key] = v } })
    }
}

private struct AccessSettings: View {
    @EnvironmentObject var model: HostModel
    @State private var copied = false
    @State private var diskAccess = false
    @State private var settingRules = false

    var body: some View {
        Form {
            Section("Tailcat (paired devices)") {
                Picker("Remove devices not used for", selection: binding(\.autoRevokeDays)) {
                    Text("7 days").tag(7)
                    Text("14 days").tag(14)
                    Text("30 days").tag(30)
                    Text("60 days").tag(60)
                    Text("90 days").tag(90)
                    Text("Never").tag(0)
                }
                Text("A device stays trusted as long as you keep using it. After this long without use, it's removed and has to scan a new code.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Lock") {
                LockSettings()
                Text("Asks before you control another Mac, add a device, open Settings, or allow more access from the menu. It always asks again after this Mac's screen locks, which also ends sessions to other Macs. Disconnecting or removing a device never asks.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let logins = model.snapshot?.savedLogins, !logins.isEmpty {
                Section("Saved logins") {
                    LabeledContent(logins.count == 1 ? String(localized: "1 device saved this Mac's password") : String(localized: "\(logins.count) devices saved this Mac's password")) {
                        Button("Remove All") { model.removeSavedLogins() }
                    }
                    Text(Set(logins).sorted().joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    Text("They can log in when this Mac is locked. Removing makes their saved passwords useless until saved again.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Connected devices may") {
                Toggle("Copy, paste and exchange files", isOn: binding(\.shareClipboard))
                Toggle("Hear this Mac's sound", isOn: binding(\.shareAudio))
                Toggle("Resize a display while connected", isOn: binding(\.allowResize))
                Text("Nothing is copied or sent until the person asks for it, and never while this Mac is locked. Passwords copied from a password manager are never sent. Files go to Downloads.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let log = model.server?.auditLogURL {
                Section("Activity") {
                    LabeledContent("Connection log") {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([log]) }
                    }
                    Text("Open0 keeps a record on this Mac of when devices and AI apps connect, pair, act or are turned away. It stays on this Mac and is never sent anywhere.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if TerminalShell.available {
                Section("Terminal") {
                    Toggle("Let devices on my tailnet open a terminal", isOn: binding(\.tailnetTerminal))
                    Text("Off by default. A terminal can do anything you can do on this Mac, so turn this on only if you trust every device your tailnet ACL lets in. Paired devices have their own switch in the menu.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text("Full Disk Access (optional)")
                        Spacer()
                        if diskAccess {
                            Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Show in Finder") { FullDiskAccess.showInFinder() }
                            Button("Open System Settings…") { FullDiskAccess.openSettings() }
                        }
                    }
                    Text("macOS asks on this Mac before a terminal opens Documents, Desktop, Downloads and similar places, and the command waits until someone answers. To avoid that, turn on Open0 under Full Disk Access, then quit and reopen Open0. If it isn't listed, choose Show in Finder and drag Open0 into the list. Every device you let open a terminal can then read those places.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Tailscale") {
                Text("Your tailnet ACL decides which devices can reach Open0 on port \(String(model.settings.port)). Tailscale's default policy allows all your own devices.")
                    .font(.callout)
                Toggle("Also require my own Tailscale user", isOn: binding(\.onlyMyTailnetUser))
                    .disabled(Sandbox.active && !model.settings.onlyMyTailnetUser)
                if Sandbox.active {
                    Text("Not available in the App Store version, which can't ask Tailscale who is connecting.").font(.caption).foregroundStyle(.secondary)
                }
                Text("Turn this on if your tailnet is shared, so only devices signed in as \(model.snapshot?.tailscale.loginName ?? "you") can connect.")
                    .font(.caption).foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    Text("To restrict access in your tailnet policy, add this grant:").font(.caption)
                    Text(model.aclSnippet)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    HStack {
                        Button(copied ? String(localized: "Copied") : String(localized: "Copy")) { model.copy(model.aclSnippet); copied = true }
                        Button("Open Access Controls") { model.open("https://login.tailscale.com/admin/acls") }
                    }
                    .controlSize(.small)
                }
                if let ts = model.snapshot?.tailscale, ts.running {
                    DisclosureGroup("Advanced") {
                        HStack {
                            Text("Let Open0 add the rule for you, with a Tailscale key. You see the change before anything is saved.")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Set Up Rules…") { settingRules = true }
                        }
                    }
                    .sheet(isPresented: $settingRules) { TailscaleRulesSheet(status: ts, port: model.settings.port) }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        // Opening Settings alone must not add Porthole to the system's list.
        diskAccess = UserDefaults.standard.bool(forKey: "askedDiskAccess") && FullDiskAccess.check()
    }

    private func binding<T>(_ key: WritableKeyPath<HostSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: key] }, set: { v in model.update { $0[keyPath: key] = v } })
    }
}

private struct QualitySettings: View {
    @EnvironmentObject var model: HostModel

    var body: some View {
        Form {
            LabeledContent("Bitrate") {
                HStack {
                    Slider(value: Binding(get: { Double(model.settings.bitrateMbps) },
                                          set: { v in model.update { $0.bitrateMbps = Int(v) } }),
                           in: 5...60, step: 5)
                    Text("\(model.settings.bitrateMbps) Mbps").monospacedDigit().frame(width: 70, alignment: .trailing)
                }
            }
            Picker("Frame rate", selection: binding(\.fps)) {
                Text("30 fps").tag(30)
                Text("60 fps").tag(60)
            }
            .pickerStyle(.segmented)
            Picker("Max resolution", selection: binding(\.maxWidth)) {
                Text("1920 px wide").tag(1920)
                Text("2560 px wide").tag(2560)
                Text("3024 px wide").tag(3024)
                Text("Native").tag(8192)
            }
            Text("Lower these on slow or relayed connections. Changes apply to the next connection.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private func binding<T>(_ key: WritableKeyPath<HostSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: key] }, set: { v in model.update { $0[keyPath: key] = v } })
    }
}

private struct AboutSettings: View {
    @ObservedObject private var updater = Updater.shared
    @State private var restart = CrashGuard.enabled

    var body: some View {
        Form {
            HStack(spacing: 14) {
                AppGlyph(size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open0").font(.title2.weight(.semibold))
                    Text("Version \(Updater.version) (\(Updater.build))").textSelection(.enabled)
                    Text(updater.source.label).foregroundStyle(.secondary)
                }
            }
            Section("Help") {
                Link("Website", destination: URL(string: "https://open0.dev/")!)
                Link("Email support", destination: URL(string: "mailto:support@open0.dev")!)
                Link("Privacy policy", destination: URL(string: "https://github.com/open0dev/open0/blob/main/PRIVACY.md")!)
                Link("Source code", destination: URL(string: "https://github.com/open0dev/open0")!)
            }
            Section("Updates") {
                HStack {
                    status
                    Spacer()
                    if case .available = updater.state {
                        Button(updateTitle) { updater.updateNow() }.buttonStyle(.borderedProminent)
                    } else if updater.source == .testFlight {
                        Button("Open TestFlight") { updater.updateNow() }
                    } else {
                        Button("Check for Updates") { Task { await updater.check() } }.disabled(working)
                    }
                }
                switch updater.source {
                case .direct:
                    Toggle("Update automatically", isOn: $updater.automatic)
                    Text("Checks GitHub once a day and installs when nobody is connected and no terminal is open. Only versions signed by Open0's developer and checked by Apple are installed.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Get beta updates", isOn: $updater.betas)
                    Text("Also offers release candidates: newer versions that are still being tested.")
                        .font(.caption).foregroundStyle(.secondary)
                case .built:
                    Text("This copy wasn't signed for download, so it can't replace itself. Update Now opens the releases on GitHub.")
                        .font(.caption).foregroundStyle(.secondary)
                case .appStore:
                    Text("Automatic updates are set in the App Store app, under Settings.").font(.caption).foregroundStyle(.secondary)
                case .testFlight:
                    Text("TestFlight installs updates and has the automatic setting.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Reliability") {
                Toggle("Open Open0 again if it crashes", isOn: $restart)
                    .onChange(of: restart) { _, on in CrashGuard.enabled = on }
                Text("Quitting keeps it closed; Force Quit counts as a crash. After three crashes in ten minutes it stays closed.")
                    .font(.caption).foregroundStyle(.secondary)
                if Backend.current != nil { Text("Phones that ask for access notices are told.")
                    .font(.caption).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }

    private var working: Bool {
        switch updater.state { case .checking, .working: return true; default: return false }
    }

    private var updateTitle: String { updater.source == .appStore ? String(localized: "Open App Store") : String(localized: "Update Now") }

    @ViewBuilder private var status: some View {
        switch updater.state {
        case .idle:
            Text(updater.lastCheck.map { String(localized: "Last checked \(relative($0))") } ?? String(localized: "Not checked yet")).foregroundStyle(.secondary)
        case .checking: ProgressView().controlSize(.small); Text("Checking…")
        case .upToDate: Label("Open0 is up to date", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .available(let v): Text("Version \(v) is available").fontWeight(.semibold)
        case .working(let what): ProgressView().controlSize(.small); Text(what)
        case .failed(let why): Text(why).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }
}
