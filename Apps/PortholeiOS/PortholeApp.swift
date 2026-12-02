// SPDX-License-Identifier: Apache-2.0

import PortholeCore
import SwiftUI
import VisionKit

@main
struct PortholeApp: App {
    @StateObject private var hosts = HostsModel()
    @State private var incomingLink: PairingInvite?

    var body: some Scene {
        WindowGroup {
            HomeView(incomingLink: $incomingLink)
                .environmentObject(hosts)
                .onOpenURL { url in
                    if let invite = PairingInvite(url: url) { incomingLink = invite }
                }
        }
    }
}

extension PairingInvite: Identifiable {
    public var id: String { url.absoluteString }
}

// MARK: - Brand

struct AppGlyph: View {
    var size: CGFloat = 44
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

struct Chip: View {
    let text: String
    let symbol: String
    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.tint.opacity(0.12), in: Capsule())
            .foregroundStyle(.tint)
    }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var hosts: HostsModel
    @Binding var incomingLink: PairingInvite?
    @State private var showAdd = false
    @State private var activeHost: PairedHost?
    @State private var onTailnet = TailscaleInterface.tailnetIPv4() != nil
    @Environment(\.scenePhase) private var scenePhase

    private let columns = [GridItem(.adaptive(minimum: 160, maximum: 260), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    tailnetBanner
                    if hosts.hosts.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(hosts.hosts) { host in
                                MacCard(host: host) { activeHost = host }
                                    .contextMenu {
                                        Button(role: .destructive) { hosts.remove(host) } label: {
                                            Label("Forget This Mac", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Your Macs")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                        .accessibilityLabel("Add a Mac")
                }
            }
            .sheet(isPresented: $showAdd) { AddMacView(initial: nil) }
            .sheet(item: $incomingLink) { AddMacView(initial: $0) }
            .fullScreenCover(item: $activeHost) { host in
                SessionView(model: SessionModel(host: host, onConnected: { hosts.markConnected(host) }))
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { onTailnet = TailscaleInterface.tailnetIPv4() != nil }
            }
        }
    }

    private var tailnetBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .foregroundStyle(onTailnet ? .green : .secondary)
            Text(onTailnet ? "Tailscale is on. Macs on your tailnet connect with no pairing."
                           : "Tailscale is off on this device. Paired (Tailcat) Macs still work.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            AppGlyph(size: 72).padding(.top, 40)
            Text("Control your Macs from anywhere").font(.title3.weight(.semibold))
            Text("Install Porthole on your Mac, then add it here. With Tailscale there's no pairing. Without it, scan a code once.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Button { showAdd = true } label: {
                Label("Add a Mac", systemImage: "plus").frame(maxWidth: 260)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
    }
}

struct MacCard: View {
    let host: PairedHost
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(.tint)
                        .frame(width: 46, height: 46)
                        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Spacer()
                    Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.tint)
                }
                Text(host.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
                HStack(spacing: 6) {
                    if host.usesTailscale { Chip(text: "Tailscale", symbol: "point.3.connected.trianglepath.dotted") }
                    if host.usesTailcat { Chip(text: "Tailcat", symbol: "bolt.horizontal") }
                }
                Text(host.lastConnected.map { "Used \($0.formatted(.relative(presentation: .named)))" } ?? "Not used yet")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Add a Mac

struct AddMacView: View {
    enum Method: String, CaseIterable, Identifiable {
        case tailscale = "On my tailnet"
        case scan = "Scan code"
        var id: String { rawValue }
    }

    @EnvironmentObject var hosts: HostsModel
    @Environment(\.dismiss) private var dismiss
    let initial: PairingInvite?

    @State private var method: Method = TailscaleInterface.tailnetIPv4() != nil ? .tailscale : .scan
    @State private var macName = ""
    @State private var pasted = ""
    @State private var status: String?
    @State private var failed = false
    @State private var busy = false
    @State private var showPaste = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if initial == nil {
                    Picker("Method", selection: $method) {
                        ForEach(Method.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                if let initial {
                    linkConfirmation(initial)
                } else if method == .tailscale {
                    tailscaleForm
                } else {
                    scanForm
                }

                if let status {
                    Label(status, systemImage: failed ? "exclamationmark.triangle.fill" : (busy ? "hourglass" : "checkmark.circle.fill"))
                        .font(.callout)
                        .foregroundStyle(failed ? .orange : (busy ? .secondary : .green))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Add a Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    // Tailscale: type the Mac's name. Access is decided by the tailnet ACL.
    private var tailscaleForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            if TailscaleInterface.tailnetIPv4() == nil {
                Label("Turn on Tailscale on this device first.", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.orange)
            }
            Text("Mac name or Tailscale IP").font(.subheadline.weight(.semibold))
            TextField("studio  or  studio.example.ts.net", text: $macName)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(addByName)
            Text("No pairing. Your tailnet's access rules decide who can connect.")
                .font(.footnote).foregroundStyle(.secondary)
            Button(action: addByName) {
                Text(busy ? "Connecting…" : "Add Mac").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(busy || macName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    // Tailcat: scan once; stays trusted while used.
    private var scanForm: some View {
        VStack(spacing: 12) {
            if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                QRScannerView { text in
                    if !busy, let invite = PairingInvite(string: text) { add(invite) }
                }
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.tint.opacity(0.4), lineWidth: 2))
            }
            Text("On your Mac, open the Porthole menu and choose **Add a Device**.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            DisclosureGroup("Paste a link instead", isExpanded: $showPaste) {
                HStack {
                    TextField("porthole://pair?…", text: $pasted)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Add") {
                        if let invite = PairingInvite(string: pasted) { add(invite) } else { fail("That isn't a Porthole link.") }
                    }
                    .disabled(busy || pasted.isEmpty)
                }
                .padding(.top, 6)
            }
            .font(.footnote)
        }
    }

    private func linkConfirmation(_ invite: PairingInvite) -> some View {
        VStack(spacing: 14) {
            AppGlyph(size: 64)
            Text("Add \(invite.hostName)?").font(.title3.weight(.semibold))
            Text(invite.isTailcatPairing ? "This pairs over Tailcat. The link works once and expires in a few minutes."
                                         : "This Mac is on your tailnet. Your Tailscale access rules decide access.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { add(invite) } label: { Text(busy ? "Connecting…" : "Add Mac").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(busy)
        }
    }

    private func addByName() {
        let name = macName
        run("Connecting to \(name)…") { try await hosts.addTailnetMac(name: name) }
    }

    private func add(_ invite: PairingInvite) {
        run(invite.isTailcatPairing ? "Pairing with \(invite.hostName)…" : "Connecting to \(invite.hostName)…") {
            try await hosts.add(invite)
        }
    }

    private func run(_ message: String, _ work: @escaping () async throws -> PairedHost) {
        busy = true
        failed = false
        status = message
        Task {
            do {
                let host = try await work()
                busy = false
                status = "Added \(host.name)."
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                try? await Task.sleep(for: .milliseconds(800))
                dismiss()
            } catch {
                fail(SessionModel.describe(error))
            }
        }
    }

    private func fail(_ message: String) {
        busy = false
        failed = true
        status = message
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                           qualityLevel: .balanced, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        DispatchQueue.main.async { try? vc.startScanning() }
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                if case .barcode(let code) = item, let text = code.payloadStringValue { onCode(text) }
            }
        }
    }
}
