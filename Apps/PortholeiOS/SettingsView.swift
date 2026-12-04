// SPDX-License-Identifier: Apache-2.0

import PortholeCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var hosts: HostsModel
    @EnvironmentObject private var clipboard: ClipboardHistory
    @ObservedObject private var push = PushModel.shared
    @ObservedObject private var premium = Premium.shared
    @State private var showPaywall = false
    @AppStorage(SessionView.autoKeyboardKey) private var autoKeyboard = true
    @AppStorage(SessionView.laptopKey) private var laptop = true
    @AppStorage(TrackpadLayout.key) private var trackpad = false
    @AppStorage(SessionView.hingeKey) private var hasHinge = false
    @AppStorage(HomeView.listKey) private var asList = false
    @AppStorage(SystemLinks.key) private var systemLinks = true
    @AppStorage(SessionActivity.key) private var liveActivity = true
    @State private var usage = Usage.enabled
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    AppearanceSettings()
                    Picker("Show Macs as", selection: $asList) {
                        Text("Cards").tag(false)
                        Text("List").tag(true)
                    }
                }
                Section {
                    Toggle("Open keyboard for text fields", isOn: $autoKeyboard)
                    Toggle("Show on-screen trackpad", isOn: $trackpad)
                    if hasHinge { Toggle("Nano mode when half folded", isOn: $laptop) }
                } header: {
                    Text("Screen")
                } footer: {
                    Text("The keyboard opens when you click something to type in on the Mac. Needs Open0 for Mac 0.3.2 or later from GitHub; the Mac App Store version can't tell.")
                }
                Section {
                    Toggle("Keep a clipboard history", isOn: $clipboard.enabled)
                } header: {
                    Text("Clipboard")
                } footer: {
                    Text("Remembers what you paste or copy to a Mac while connected, so you can send a past item again from the session controls. Kept in memory only, never saved to disk.")
                }
                Section {
                    LockSettings()
                } footer: {
                    Text("Opening Open0 asks for \(AppLock.methodName), or your passcode. The time counts from when you leave the app. The picture is hidden in the app switcher while this is on.")
                }
                Section {
                    Toggle("Show my Macs in Siri, Spotlight and widgets", isOn: $systemLinks)
                        .onChange(of: systemLinks) { hosts.publish() }
                    Toggle("Show sessions on the Lock Screen", isOn: $liveActivity)
                } header: {
                    Text("Siri and widgets")
                } footer: {
                    Text("Only the names of your Macs and when you used them, kept on this device. Opening one still asks for your lock. The Lock Screen leaves out the name while the lock is on.")
                }
                SyncSettings(hosts: hosts)
                if Premium.shared.required {
                    Section { Button(premium.plan == .none ? String(localized: "Open0 Premium") : String(localized: "Manage Premium")) { showPaywall = true } }
                }
                if Backend.current != nil { backendSections }
                aboutSection
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("Version", value: AppInfo.version)
                .textSelection(.enabled)
            LabeledContent("Installed from", value: AppInfo.source.rawValue)
            Link("Website", destination: URL(string: "https://open0.dev/")!)
            Link("Email support", destination: URL(string: "mailto:support@open0.dev")!)
            Link("Privacy policy", destination: URL(string: "https://github.com/open0dev/open0/blob/main/PRIVACY.md")!)
            Link("Source code", destination: URL(string: "https://github.com/open0dev/open0")!)
        }
    }

    @ViewBuilder
    private var backendSections: some View {
                Section {
                    Toggle("Notify me about my Macs", isOn: Binding(
                        get: { push.on },
                        set: { on in Task { if on { await push.turnOn() } else { await push.turnOff() } } }))
                        .disabled(!push.available)
                    if let m = push.message { Text(m).font(.footnote).foregroundStyle(.secondary) }
                } footer: {
                    Text("When a device connects to, or is paired with, a Mac you have connected to since turning this on. Messages never name the Mac or the device.")
                }
                Section {
                    Toggle("Share anonymous usage", isOn: $usage)
                        .onChange(of: usage) { _, on in Task { await Usage.setEnabled(on) } }
                } footer: {
                    Text("Once a day: a random ID, app version, iOS version and device type. Never your Macs, network or screen. Turning it off deletes what was sent.")
                }
    }
}

enum AppInfo {
    enum Source: String {
        case store = "App Store", testFlight = "TestFlight", development = "Development build"
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    /// Read from the app itself. Asking StoreKit could show a sign-in box.
    static var source: Source {
        #if targetEnvironment(simulator)
        return .development
        #else
        return source(hasProfile: Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil,
                      receipt: Bundle.main.appStoreReceiptURL?.lastPathComponent)
        #endif
    }

    /// Only builds that didn't come through Apple keep a provisioning profile.
    static func source(hasProfile: Bool, receipt: String?) -> Source {
        if hasProfile { return .development }
        return receipt == "sandboxReceipt" ? .testFlight : .store
    }
}
