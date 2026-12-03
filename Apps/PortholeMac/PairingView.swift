// SPDX-License-Identifier: Apache-2.0
// "Add a Device" window: Tailcat pairing QR (5 min, single use), or the
// secret-free Tailscale quick-add link.

import PortholeHostKit
import SwiftUI

struct PairingView: View {
    @EnvironmentObject var model: HostModel
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var copied = false

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                AppGlyph(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add a Device").font(.title2.weight(.semibold))
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }

            if let request = model.pairingRequest {
                approval(request)
            } else if let info = model.pairing {
                content(info)
            } else if let result = model.pairingResult {
                VStack(spacing: 16) {
                    Text(result).font(.title3.weight(.semibold))
                    HStack {
                        Button("New Code") { Task { await model.openPairing() } }
                        Button("Done") { dismissWindow(id: "pairing") }.keyboardShortcut(.defaultAction)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 300)
            } else if let error = model.startError {
                Text(error).foregroundStyle(.secondary).frame(height: 300)
            } else {
                ProgressView("Creating a pairing code…").frame(height: 300)
            }
        }
        .padding(24)
        .frame(width: 460)
        .task { if model.pairing == nil { await model.openPairing() } }
        .onDisappear { Task { await model.closePairing() } }
    }

    private func approval(_ request: HostServer.PairingRequest) -> some View {
        VStack(spacing: 16) {
            Text("\(request.name) wants to control this Mac").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text(request.code).font(.system(size: 64, weight: .bold, design: .monospaced))
                .accessibilityLabel(request.code.map(String.init).joined(separator: " "))
            Text("Allow only if your device shows the same code.").foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Don't Allow", role: .cancel) { model.answerPairing(request, allow: false) }
                    .keyboardShortcut(.cancelAction)
                Button("Codes Match, Allow") { model.answerPairing(request, allow: true) }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, minHeight: 300)
    }

    private var subtitle: String {
        switch model.pairing?.kind {
        case .tailscale: return String(localized: "Your tailnet ACL decides who can connect. No pairing needed.")
        default: return String(localized: "Scan once. The device stays trusted while you use it.")
        }
    }

    @ViewBuilder
    private func content(_ info: PairingInfo) -> some View {
        HStack(alignment: .top, spacing: 20) {
            qr(info.url)
            VStack(alignment: .leading, spacing: 12) {
                step(1, "Open **Porthole** on your iPhone, iPad or other Mac.")
                step(2, info.kind == .tailcat ? "Tap **+**, then **Scan Code**." : "Tap **+** and scan, or type this Mac's name: **\(model.snapshot?.tailscale.shortName ?? "this Mac")**")
                step(3, info.kind == .tailcat ? "Point the camera here. On a Mac, paste the copied link instead." : "Make sure Tailscale is on, on that device.")
                Spacer(minLength: 0)
                if let expires = info.expires {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let left = max(0, Int(expires.timeIntervalSinceNow))
                        Label(left > 0 ? String(localized: "Expires in \(Duration.seconds(left).formatted(.time(pattern: .minuteSecond)))") : String(localized: "Expired"),
                              systemImage: "timer")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(left < 60 ? .orange : .secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        if info.kind == .tailcat {
            footnote(String(localized: "Single use. Devices you don't use for \(daysText) are removed automatically. You can remove one any time from the menu."))
        } else {
            footnote(String(localized: "This link holds no secret, so it can't grant access. Only your tailnet policy can."))
        }

        HStack {
            Button {
                model.copy(info.url)
                copied = true
            } label: {
                Label(copied ? String(localized: "Copied") : String(localized: "Copy Link"), systemImage: copied ? "checkmark" : "link")
            }
            if info.kind == .tailcat {
                Button {
                    Task { await model.openPairing(); copied = false }
                } label: {
                    Label("New Code", systemImage: "arrow.clockwise")
                }
            }
            Spacer()
            Button("Done") { dismissWindow(id: "pairing") }
                .keyboardShortcut(.defaultAction)
        }
    }

    private var daysText: String {
        let d = model.settings.autoRevokeDays
        return d > 0 ? Duration.seconds(d * 86400).formatted(.units(allowed: [.days], width: .wide)) : String(localized: "a long time (never, per your settings)")
    }

    private func qr(_ url: String) -> some View {
        Group {
            if let cg = QRCode.cgImage(url, scale: 8) {
                Image(decorative: cg, scale: 2)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "qrcode").font(.largeTitle)
            }
        }
        .padding(12)
        .frame(width: 210, height: 210)
        .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.caption.weight(.bold)).foregroundStyle(.white)
                .frame(width: 18, height: 18).background(Color.accentColor, in: Circle())
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}
