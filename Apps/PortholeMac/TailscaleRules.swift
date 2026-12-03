// SPDX-License-Identifier: Apache-2.0
// Settings › Access › Tailscale › Advanced: adds Porthole's rule to the tailnet policy with a key
// the person pastes. Nothing is saved until they have seen the exact change and confirmed it.

import PortholeHostKit
import SwiftUI

@MainActor
final class TailscaleRulesModel: ObservableObject {
    enum Step: Equatable { case key, preview, saved, undone }

    @Published var key = ""
    @Published var rule = PolicyChange.Rule.ownDevices
    @Published private(set) var step = Step.key
    @Published private(set) var busy = false
    @Published private(set) var problem: String?
    @Published private(set) var change: PolicyChange?
    @Published private(set) var networkChecked = false
    @Published private(set) var canUndo = false
    private var api: TailscaleAPI?
    private var version: String?

    func preview(_ status: TailscaleStatus, port: UInt16) {
        run { [self] in
            let api = try await TailscaleAPI(key: key)
            let policy = try await api.policy(thisMac: status)
            let change = try PolicyChange(policy: policy.text, rule: rule, login: status.loginName, port: port)
            if !change.isEmpty { try await api.validate(change.after) }
            (self.api, self.change, version, networkChecked) = (api, change, policy.version, policy.networkChecked)
            key = ""
            step = .preview
        }
    }

    func apply() {
        guard let api, let change, let version, !change.isEmpty else { return }
        run { [self] in
            let new = try await api.save(change.after, replacing: version)
            (self.version, canUndo) = (new, new != nil)
            step = .saved
        }
    }

    func undo() {
        guard let api, let change, let version, canUndo else { return }
        run { [self] in
            _ = try await api.save(change.before, replacing: version)
            step = .undone
            forget()
        }
    }

    func back() {
        forget()
        change = nil
        problem = nil
        step = .key
    }

    /// Nothing is kept: not the key, and not the policy.
    func forget() {
        (api, version, canUndo) = (nil, nil, false)
        key = ""
    }

    private func run(_ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        problem = nil
        Task {
            do { try await work() } catch {
                problem = (error as? LocalizedError)?.errorDescription
                    ?? String(localized: "Couldn't reach Tailscale. Check this Mac's connection and try again.")
                if let e = error as? TailscaleAPIError, [.changed, .unsure].contains(e) { (version, canUndo) = (nil, false) }
            }
            busy = false
        }
    }

    /// A change that can't be saved any more needs a fresh read.
    var stale: Bool { version == nil }
}

struct TailscaleRulesSheet: View {
    let status: TailscaleStatus
    let port: UInt16
    @StateObject private var model = TailscaleRulesModel()
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Set up Tailscale access").font(.title2.weight(.semibold))
            switch model.step {
            case .key: keyStep
            case .preview: previewStep
            case .saved:
                Label("Saved to your tailnet policy", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Undo puts back the previous policy, unless someone changed it since. It works until you close this window.")
                    .foregroundStyle(.secondary)
                keyReminder
            case .undone:
                Label("The previous policy is back", systemImage: "arrow.uturn.backward.circle.fill")
                keyReminder
            }
            if let problem = model.problem {
                Text(problem).foregroundStyle(.orange).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            buttons
        }
        .fixedSize(horizontal: false, vertical: model.step != .preview)
        .padding(20)
        .frame(width: 560, height: model.step == .preview ? 520 : nil)
        .onDisappear { model.forget() }
        .confirmationDialog("Save this change to your tailnet policy?", isPresented: $confirming) {
            Button("Save to Tailscale") { model.apply() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It affects your whole tailnet, not only this Mac.")
        }
    }

    private var keyStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Porthole can add the rule it needs to your tailnet policy. You see the exact change first, and nothing is saved until you confirm. You need to be an admin of the tailnet.")
            Picker("Rule", selection: $model.rule) {
                Text("My devices only (recommended)").tag(PolicyChange.Rule.ownDevices)
                if status.loginName != nil { Text("Macs tagged \(PolicyChange.tag)").tag(PolicyChange.Rule.tag) }
            }
            Text(model.rule == .ownDevices
                 ? String(localized: "Lets \(status.loginName ?? "each person") reach Porthole on their own devices, on port \(String(port)).")
                 : String(localized: "Adds the tag and lets \(status.loginName ?? "you") reach tagged Macs on port \(String(port)). It doesn't tag this Mac: you do that on Tailscale's Machines page. A tagged Mac no longer belongs to you on Tailscale, so finding your other Macs stops working for it, and undoing that means signing in again on that Mac."))
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("1. Open Tailscale's Keys page and generate an API access token with a short expiry, such as 1 day. Or, for less power, make an OAuth client with only the Policy File write permission and use its secret.")
            Button("Open Tailscale Keys") { NSWorkspace.shared.open(URL(string: "https://login.tailscale.com/admin/settings/keys")!) }
            Text("2. Paste it here.")
            SecureField("API access token or client secret", text: $model.key)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if !model.key.isEmpty { model.preview(status, port: port) } }
            Text("The key goes only to api.tailscale.com. Porthole doesn't store it, and forgets it when you close this window. Besides the policy, it looks up whether this Mac is in the key's tailnet.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var previewStep: some View {
        if let change = model.change {
            if change.isEmpty {
                Label("Your policy already has this rule", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Text("Tailscale checked this change. These lines would change:")
                ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(change.lines.enumerated()), id: \.offset) { _, line in row(line) }
                    }
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
            if change.wideOpen {
                note(String(localized: "Your policy already lets devices reach everything, so this rule doesn't limit anything. To limit access you would also have to remove that broad rule yourself, which can cut off other things you use."))
            }
            if !model.networkChecked {
                note(String(localized: "This key can't list devices, so Porthole couldn't confirm it belongs to the tailnet this Mac is on. Check before saving."))
            }
        }
    }

    private func row(_ line: PolicyChange.Line) -> some View {
        let mark: String, color: Color
        switch line.kind {
        case .added: (mark, color) = ("+", .green)
        case .removed: (mark, color) = ("−", .red)
        case .same, .skipped: (mark, color) = (" ", .secondary)
        }
        return Text("\(mark) \(line.text.replacingOccurrences(of: "\t", with: "    "))")
            .foregroundStyle(color)
            .fixedSize()
            .accessibilityLabel("\(line.kind == .added ? "Added: " : line.kind == .removed ? "Removed: " : "")\(line.text)")
    }

    private func note(_ text: String) -> some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            .font(.callout)
    }

    private var keyReminder: some View {
        HStack {
            Text("Done? Revoke the key on Tailscale if you don't need it.").foregroundStyle(.secondary)
            Button("Open Tailscale Keys") { NSWorkspace.shared.open(URL(string: "https://login.tailscale.com/admin/settings/keys")!) }.controlSize(.small)
        }
    }

    private var buttons: some View {
        HStack {
            if model.busy { ProgressView().controlSize(.small) }
            Spacer()
            switch model.step {
            case .key:
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Show Changes") { model.preview(status, port: port) }
                    .keyboardShortcut(.defaultAction).disabled(model.key.isEmpty || model.busy)
            case .preview:
                Button("Back") { model.back() }.disabled(model.busy)
                if model.change?.isEmpty == true {
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Save to Tailscale…") { confirming = true }.disabled(model.busy || model.stale)
                }
            case .saved:
                Button("Undo") { model.undo() }.disabled(model.busy || !model.canUndo)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            case .undone:
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}
