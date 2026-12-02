// SPDX-License-Identifier: Apache-2.0

import PortholeCore
import SwiftUI

struct PrivacyView: View {
    @ObservedObject private var push = PushModel.shared
    @State private var usage = Usage.enabled
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LockSettings()
                } footer: {
                    Text("Opening Porthole asks for \(AppLock.methodName), or your passcode. The time counts from when you leave the app. The picture is hidden in the app switcher while this is on.")
                }
                if Backend.current != nil { backendSections }
            }
            .navigationTitle("Security and Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
