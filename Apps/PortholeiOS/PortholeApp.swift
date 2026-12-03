// SPDX-License-Identifier: Apache-2.0

import PortholeCore
import SwiftUI
import VisionKit

@main
struct PortholeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var hosts = HostsModel()
    @State private var incomingLink: PairingInvite?
    @StateObject private var lock = AppLock.shared
    @State private var promptDue = true
    @State private var lockWindow = LockWindow()
    @Environment(\.scenePhase) private var phase

    private func cover(_ phase: ScenePhase) {
        // Hidden as soon as the app isn't in front, so the app switcher shows nothing.
        // Our own Face ID prompt also makes the app inactive; that is no reason to cover it.
        lockWindow.update(covered: lock.locked || (lock.policy.on && phase != .active && !lock.asking))
    }

    var body: some Scene {
        WindowGroup {
            HomeView(incomingLink: $incomingLink)
                .themed()
                .environmentObject(hosts)
                .onAppear { cover(phase) }
                .onChange(of: lock.locked) { cover(phase) }
                .onChange(of: phase) { _, now in
                    if now == .background { lock.left(); if !lock.asking { promptDue = true } }
                    if now == .active { lock.returned() }
                    cover(now)
                    if now == .active, lock.locked, promptDue {
                        promptDue = false       // once: after Cancel the Unlock button stays
                        Task { await lock.unlockApp() }
                    }
                }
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
        Image("Logo")
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct Chip: View {
    let text: String
    let symbol: String
    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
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
    @State private var showPrivacy = false
    @State private var showPaywall = false
    @State private var pendingLink: PairingInvite?      // opened before Premium: added after it
    @State private var checkedLink: PairingInvite?
    @State private var showTutorial = false
    @State private var active: OpenRequest?
    @State private var renaming: PairedHost?
    @State private var newName = ""
    @State private var savingPassword: PairedHost?
    static let listKey = "macs.list"
    @AppStorage(HomeView.listKey) private var asList = false
    @State private var onTailnet = TailscaleInterface.tailnetIPv4() != nil
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: vSize == .regular && hSize == .regular ? 220 : 160, maximum: 320), spacing: 14)] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    tailnetBanner
                    if hosts.hosts.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: asList ? [GridItem(.flexible())] : columns, spacing: 14) {
                            ForEach(hosts.hosts) { host in
                                MacCard(host: host, asList: asList) { kind in
                                    if host.needsPairing { add(); return }
                                    Task {
                                        guard await Premium.shared.check() else { showPaywall = true; return }
                                        if await AppLock.shared.allowConnection(to: host.name) {
                                            active = OpenRequest(host: host, kind: kind)
                                        }
                                    }
                                }
                                    .contextMenu { macMenu(host) }
                                    .overlay(alignment: .topTrailing) {
                                        Menu { macMenu(host) } label: {
                                            Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                                                .frame(width: 44, height: 44).contentShape(Rectangle())
                                        }
                                        .accessibilityLabel("Options for \(host.name)")
                                    }
                            }
                        }
                    }
                    if #available(iOS 27, *) { HelpCard() }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) { if #available(iOS 27, *) { HelpBar() } }
            .navigationTitle("Your Macs")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showTutorial = true } label: { Image(systemName: "questionmark") }
                        .accessibilityLabel("Practice gestures")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showPrivacy = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { add() } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                        .accessibilityLabel("Add a Mac")
                }
            }
            .fullScreenCover(isPresented: $showTutorial) {
                TutorialView(mode: hSize == .regular && vSize == .regular ? .direct : .trackpad) { showTutorial = false }
                    .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $showPrivacy) { SettingsView().themed().environmentObject(hosts) }
            .alert("Rename this Mac", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { host in
                TextField(host.macName ?? host.name, text: $newName)
                Button("Rename") { hosts.rename(host, to: newName) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("Only changes the name in your list. Leave it empty to use the Mac's own name.") }
            .sheet(item: $savingPassword) { SavePasswordSheet(host: $0).themed() }
            .sheet(isPresented: $showAdd) { AddMacView(initial: nil) }
            .sheet(item: $checkedLink) { AddMacView(initial: $0) }
            .sheet(isPresented: $showPaywall, onDismiss: {
                defer { pendingLink = nil }
                if Premium.shared.unlocked { checkedLink = pendingLink }
            }) { PaywallView() }
            .onChange(of: incomingLink?.id, initial: true) { openLink() }
            .fullScreenCover(item: $active) { open in
                let model = { SessionModel(host: open.host, kind: open.kind, onConnected: { hosts.markConnected(open.host) },
                                             onHostsTerminal: { hosts.setHostsTerminal($0, for: open.host) }) }
                switch open.kind {
                case .screen: SessionView(model: model())
                case .terminal: TerminalSessionView(model: model())
                }
            }
            .task {
                await FeatureFlags.refresh(platform: "ios")
                await Usage.countToday(platform: "ios", device: UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone")
                await PushModel.shared.start()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { onTailnet = TailscaleInterface.tailnetIPv4() != nil; hosts.sync() }
            }
        }
    }

    private func add() {
        Task { if await Premium.shared.check() { showAdd = true } else { showPaywall = true } }
    }

    private func openLink() {
        guard let link = incomingLink else { return }
        incomingLink = nil
        Task {
            if await Premium.shared.check() { checkedLink = link } else { pendingLink = link; showPaywall = true }
        }
    }

    @ViewBuilder
    private func macMenu(_ host: PairedHost) -> some View {
        if host.usesTailscale && host.usesTailcat {
            Picker("Connect using", selection: Binding(get: { host.preferredRoute },
                                                       set: { hosts.setPreferredRoute($0, for: host) })) {
                Text("Automatic").tag(ConnectionMode?.none)
                Text("Tailscale").tag(ConnectionMode?.some(.tailscale))
                Text("Tailcat").tag(ConnectionMode?.some(.tailcat))
            }
        }
        UnlockMenuItems(host: host) { savingPassword = host }
        Button { newName = host.name; renaming = host } label: { Label("Rename", systemImage: "pencil") }
        Button(role: .destructive) { hosts.remove(host) } label: {
            Label(hosts.syncOn ? "Forget on All Devices" : "Forget This Mac", systemImage: "trash")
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
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            AppGlyph(size: 72).padding(.top, 40)
            Text("Control your Macs from anywhere").font(.title3.weight(.semibold))
            Text("Install Porthole on your Mac, then add it here. With Tailscale there's no pairing. Without it, scan a code once.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Button { add() } label: {
                Label("Add a Mac", systemImage: "plus").frame(maxWidth: 260)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
    }
}

struct OpenRequest: Identifiable {
    let host: PairedHost
    let kind: SessionKind
    var id: String { host.id + kind.rawValue }
}

struct MacCard: View {
    let host: PairedHost
    var asList = false
    let action: (SessionKind) -> Void

    private func openButton(_ title: String, _ symbol: String, _ kind: SessionKind) -> some View {
        Button { action(kind) } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.callout.weight(.semibold))
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.tint.opacity(kind == .screen ? 1 : 0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .foregroundStyle(kind == .screen ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open \(title.lowercased()) on \(host.name)")
    }

    private var chips: some View {
        HStack(spacing: 6) {
            if host.usesTailscale { Chip(text: "Tailscale", symbol: "point.3.connected.trianglepath.dotted") }
            if host.usesTailcat { Chip(text: "Tailcat", symbol: "bolt.horizontal") }
        }
    }

    private var icon: some View {
        Image(systemName: "desktopcomputer")
            .font(.system(size: 26, weight: .regular))
            .foregroundStyle(.tint)
            .frame(width: 46, height: 46)
            .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var details: some View {
        Group {
            Text(host.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
            ViewThatFits(in: .horizontal) {
                chips
                chips.labelStyle(.iconOnly)         // narrow cards and large text
            }
            Text(host.lastConnected.map { "Used \($0.formatted(.relative(presentation: .named)))" } ?? (host.needsPairing ? "From iCloud. Pair to connect" : "Not used yet"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if host.needsPairing { openButton("Pair", "qrcode", .screen) } else { openButton("Screen", "display", .screen) }
            if !host.needsPairing, host.noTerminal != true { openButton("Terminal", "terminal", .terminal) }
        }
    }

    private var listRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 4) { details }.frame(minWidth: 150, alignment: .leading)
                Spacer(minLength: 8)
                buttons.frame(width: host.noTerminal == true ? 88 : 184).padding(.trailing, 34)     // room for the options button
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    icon
                    VStack(alignment: .leading, spacing: 4) { details }
                }
                .padding(.trailing, 34)
                buttons
            }
        }
    }

    var body: some View {
        Group {
            if asList {
                listRow
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    icon
                    details
                    buttons
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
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
    @State private var pairingCode: String?
    @StateObject private var finder = MacFinder()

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

                if let pairingCode, busy {
                    Text(pairingCode).font(.system(size: 64, weight: .bold, design: .monospaced))
                        .accessibilityLabel(pairingCode.map(String.init).joined(separator: " "))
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
            .task { if initial == nil { await finder.search(hosts) } }
            .navigationTitle("Add a Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    // Tailscale: type the Mac's name. Access is decided by the tailnet ACL.
    private var foundMacs: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Found on your tailnet").font(.subheadline.weight(.semibold))
                Spacer()
                if finder.searching { ProgressView() } else {
                    Button("Search again") { Task { await finder.search(hosts) } }.font(.footnote)
                }
            }
            if !finder.searching, finder.found.isEmpty {
                Text("No other Macs with Porthole found. Macs need Porthole 0.3.3 or later from GitHub to find others.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(finder.found) { mac in
                        Button {
                            run("Connecting to \(mac.name)…") { try await hosts.addTailnetMac(name: mac.endpoint) }
                        } label: {
                            HStack {
                                Label(mac.name, systemImage: "desktopcomputer").lineLimit(1)
                                Spacer()
                                Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                            }
                            .padding(12)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .accessibilityLabel("Add \(mac.name)")
                    }
                }
            }
            .frame(maxHeight: finder.found.isEmpty ? 0 : min(CGFloat(finder.found.count) * 56, 224))
        }
        .padding(.bottom, 6)
    }

    private var tailscaleForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            if TailscaleInterface.tailnetIPv4() == nil {
                Label("Turn on Tailscale on this device first.", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.orange)
            }
            if finder.searching || finder.canSearch { foundMacs }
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
                                         : "Porthole checks that it is on your tailnet. Add it only if you trust where this link came from.")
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
            try await hosts.add(invite) { code in
                pairingCode = code
                status = "Allow it on the Mac if it shows the same code."
            }
        }
    }

    private func run(_ message: String, _ work: @escaping () async throws -> PairedHost) {
        busy = true
        failed = false
        pairingCode = nil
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
