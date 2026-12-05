// SPDX-License-Identifier: Apache-2.0

import CoreSpotlight
import PortholeCore
import SwiftUI
import TipKit
import VisionKit

@main
struct PortholeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var hosts = HostsModel()
    @StateObject private var clipboard = ClipboardHistory()
    @State private var incomingLink: PairingInvite?
    @StateObject private var lock = AppLock.shared
    @State private var promptDue = true
    @State private var lockWindow = LockWindow()
    @Environment(\.scenePhase) private var phase

    init() {
        // Copies left by an earlier session.
        SessionExtras.emptyInbox()
        Incoming.emptyOutbox()
        SessionActivity.endLeftovers()
        AppTips.start()
        #if DEBUG
        // For screenshots and tests: open the demo at once.
        if let k = UserDefaults.standard.string(forKey: "demo") { HomeView.startDemo = SessionKind(rawValue: k) }
        #endif
    }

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
                .environmentObject(clipboard)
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
                    if let link = OpenLink(url: url) { OpenRouter.shared.wanted = link }
                    else if let invite = PairingInvite(url: url) { incomingLink = invite }
                }
                .onContinueUserActivity(CSSearchableItemActionType) { a in
                    if let id = a.userInfo?[CSSearchableItemActivityIdentifier] as? String { OpenRouter.shared.wanted = OpenLink(mac: id, terminal: false) }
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
    @EnvironmentObject var clipboard: ClipboardHistory
    @ObservedObject private var router = OpenRouter.shared
    @ObservedObject private var lock = AppLock.shared
    @Binding var incomingLink: PairingInvite?
    @State private var showAdd = false
    @State private var showPrivacy = false
    @State private var showPaywall = false
    @State private var pendingLink: PairingInvite?      // opened before Premium: added after it
    @State private var checkedLink: PairingInvite?
    @State private var showTutorial = false
    @State private var askDemo = false
    @State private var active: OpenRequest?
    @State private var renaming: PairedHost?
    @State private var newName = ""
    @State private var savingPassword: PairedHost?
    static let listKey = "macs.list"
    #if DEBUG
    static var startDemo: SessionKind?
    #endif
    @AppStorage(HomeView.listKey) private var asList = false
    @State private var onTailnet = TailscaleInterface.tailnetIPv4() != nil
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: vSize == .regular && hSize == .regular ? 220 : 160, maximum: 320), spacing: 14, alignment: .top)] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    tailnetBanner
                    if !hosts.hosts.isEmpty { TipView(FasterTip()) }
                    if hosts.hosts.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: asList ? [GridItem(.flexible(), alignment: .top)] : columns, spacing: 14) {
                            ForEach(hosts.hosts) { host in
                                MacCard(host: host, asList: asList) { kind in
                                    if host.needsPairing { add(); return }
                                    open(host, kind)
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
                    if !hosts.hosts.isEmpty { demoButton.frame(maxWidth: .infinity) }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .background { macKeys }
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
                        .keyboardShortcut(",")
                        .disabled(busy)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { add() } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                        .accessibilityLabel("Add a Mac")
                        .keyboardShortcut("n")
                        .disabled(busy)
                }
            }
            .fullScreenCover(isPresented: $showTutorial) {
                TutorialView(mode: hSize == .regular && vSize == .regular ? .direct : .trackpad) { showTutorial = false }
                    .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $showPrivacy) { SettingsView { kind in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { active = OpenRequest(host: DemoMac.host, kind: kind) }      // after the sheet closes
                }.themed().environmentObject(hosts).environmentObject(clipboard) }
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
                let model = { SessionModel(host: open.host, kind: open.kind, onConnected: { hosts.markConnected(open.host, device: $0, hostKey: $1, answeredAs: $2) },
                                             onHostsTerminal: { hosts.setHostsTerminal($0, for: open.host) }) }
                switch open.kind {
                case .screen: SessionView(model: model()).environmentObject(clipboard)
                case .terminal: TerminalSessionView(model: model())
                }
            }
            .task {
                #if DEBUG
                if let k = Self.startDemo { Self.startDemo = nil; active = OpenRequest(host: DemoMac.host, kind: k) }
                #endif
                await FeatureFlags.refresh(platform: "ios")
                await Usage.countToday(platform: "ios", device: UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone")
                await PushModel.shared.start()
            }
            .onChange(of: active?.id) { _, now in if now == nil { Incoming.emptyOutbox() } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { onTailnet = TailscaleInterface.tailnetIPv4() != nil; hosts.sync() }
                openWanted()
            }
            .onChange(of: router.wanted, initial: true) { openWanted() }
            .onChange(of: lock.locked) { openWanted() }
        }
    }

    private func open(_ host: PairedHost, _ kind: SessionKind) {
        Task {
            guard await Premium.shared.check() else { showPaywall = true; return }
            if await AppLock.shared.allowConnection(to: host.name) { active = OpenRequest(host: host, kind: kind) }
            else if lock.locked { router.wanted = OpenLink(mac: host.id, terminal: kind == .terminal) }      // after unlocking
        }
    }

    /// From Siri, Spotlight, a widget or Control Center. Waits until the app is unlocked and in front.
    private func openWanted() {
        guard let w = router.wanted, scenePhase == .active, !lock.locked else { return }
        if #available(iOS 27, *), HelpModel.shared.phase != .idle { router.wanted = nil; return }       // never over a help session
        router.wanted = nil
        guard let host = hosts.hosts.first(where: { $0.id == w.mac }) else { return }
        if active?.host.id == host.id, active?.kind == (w.terminal ? .terminal : .screen) { return }     // already there
        if host.needsPairing { return add() }
        renaming = nil
        askDemo = false
        (showAdd, showPrivacy, showPaywall, showTutorial, checkedLink, savingPassword) = (false, false, false, false, nil, nil)
        let kind: SessionKind = w.terminal && host.noTerminal != true ? .terminal : .screen
        if active != nil {
            active = nil                    // one session at a time, as on the Mac
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { open(host, kind) }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { open(host, kind) }      // after any sheet has closed
        }
    }

    /// In a session every key belongs to the Mac.
    private var busy: Bool { active != nil || showAdd || showPrivacy || showPaywall || showTutorial || checkedLink != nil || savingPassword != nil || renaming != nil }

    /// ⌘1 to ⌘9 open the first Macs, on iPads with a keyboard.
    private var macKeys: some View {
        ForEach(Array(hosts.hosts.prefix(9).enumerated()), id: \.element.id) { i, host in
            Button("Open \(host.name)") { if host.needsPairing { add() } else { open(host, .screen) } }
                .keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
                .disabled(busy)
        }
        .opacity(0)
        .accessibilityHidden(true)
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
            Label(hosts.syncOn ? String(localized: "Forget on All Devices") : String(localized: "Forget This Mac"), systemImage: "trash")
        }
    }

    private var tailnetBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted").accessibilityHidden(true)
                .foregroundStyle(onTailnet ? .green : .secondary)
            Text(onTailnet ? String(localized: "Tailscale is on. Macs on your tailnet connect with no pairing.")
                           : String(localized: "Tailscale is off on this device. Paired (Tailcat) Macs still work."))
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
            Text("Install Open0 on your Mac, then add it here. With Tailscale there's no pairing. Without it, scan a code once.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Button { add() } label: {
                Label("Add a Mac", systemImage: "plus").frame(maxWidth: 260)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            demoButton
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
    }

    /// Free, and needs no Mac, network or Premium.
    private var demoButton: some View {
        Button { askDemo = true } label: { Label("Try a demo Mac", systemImage: "play.rectangle") }
            .buttonStyle(.bordered)
            .confirmationDialog("Try a demo Mac", isPresented: $askDemo, titleVisibility: .visible) {
                Button("Screen") { active = OpenRequest(host: DemoMac.host, kind: .screen) }
                Button("Terminal") { active = OpenRequest(host: DemoMac.host, kind: .terminal) }
            } message: { Text("It runs on this device and needs no connection.") }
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

    private func openButton(_ title: LocalizedStringKey, _ name: LocalizedStringKey, _ symbol: String, _ kind: SessionKind) -> some View {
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
        .hoverEffect()
        .accessibilityLabel(name)
    }

    private var chips: some View {
        HStack(spacing: 6) {
            if host.usesTailscale { Chip(text: "Tailscale", symbol: "point.3.connected.trianglepath.dotted") }
            if host.usesTailcat { Chip(text: "Tailcat", symbol: "bolt.horizontal") }
        }
    }

    private var icon: some View {
        Image(systemName: host.symbol)
            .font(.system(size: 26, weight: .regular))
            .foregroundStyle(.tint)
            .frame(width: 46, height: 46)
            .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }

    private var details: some View {
        Group {
            Text(host.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
            ViewThatFits(in: .horizontal) {
                chips
                chips.labelStyle(.iconOnly)         // narrow cards and large text
            }
            if let what = host.device?.summary { Text(verbatim: what).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
            Text(host.lastConnected.map { String(localized: "Used \($0.formatted(.relative(presentation: .named)))") } ?? (host.needsPairing ? String(localized: "From iCloud. Pair to connect") : String(localized: "Not used yet")))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if host.needsPairing { openButton("Pair", "Pair with \(host.name)", "qrcode", .screen) } else { openButton("Screen", "Open screen on \(host.name)", "display", .screen) }
            if !host.needsPairing, host.noTerminal != true { openButton("Terminal", "Open terminal on \(host.name)", "terminal", .terminal) }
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
        case tailscale, scan
        var id: String { rawValue }
        var name: LocalizedStringKey { self == .tailscale ? "On my tailnet" : "Scan code" }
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
                        ForEach(Method.allCases) { Text($0.name).tag($0) }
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
                Text("No other Macs with Open0 found. Macs need Open0 0.3.3 or later from GitHub to find others.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(finder.found) { mac in
                        Button {
                            run(String(localized: "Connecting to \(mac.name)…")) { try await hosts.addTailnetMac(name: mac.endpoint) }
                        } label: {
                            HStack {
                                Label(mac.name, systemImage: mac.symbol).lineLimit(1)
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
                Text(busy ? String(localized: "Connecting…") : String(localized: "Add Mac")).frame(maxWidth: .infinity)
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
            Text("On your Mac, open the Open0 menu and choose **Add a Device**.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            DisclosureGroup("Paste a link instead", isExpanded: $showPaste) {
                HStack {
                    TextField("porthole://pair?…", text: $pasted)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Add") {
                        if let invite = PairingInvite(string: pasted) { add(invite) } else { fail(String(localized: "That isn't an Open0 link.")) }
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
            Text(invite.isTailcatPairing ? String(localized: "This pairs over Tailcat. The link works once and expires in a few minutes.")
                                         : String(localized: "Open0 checks that it is on your tailnet. Add it only if you trust where this link came from."))
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { add(invite) } label: { Text(busy ? String(localized: "Connecting…") : String(localized: "Add Mac")).frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(busy)
        }
    }

    private func addByName() {
        let name = macName
        run(String(localized: "Connecting to \(name)…")) { try await hosts.addTailnetMac(name: name) }
    }

    private func add(_ invite: PairingInvite) {
        run(invite.isTailcatPairing ? String(localized: "Pairing with \(invite.hostName)…") : String(localized: "Connecting to \(invite.hostName)…")) {
            try await hosts.add(invite) { code in
                pairingCode = code
                status = String(localized: "Allow it on the Mac if it shows the same code.")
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
                status = String(localized: "Added \(host.name).")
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
