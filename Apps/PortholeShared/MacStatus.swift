// SPDX-License-Identifier: Apache-2.0
// The light next to each Mac: grey when it can't be reached, red when it answers but this device can't use it, green when it can.

import PortholeCore
import SwiftUI

enum MacStatus: Equatable {
    case checking
    /// Grey: off, asleep, or no way to reach it from here.
    case off(String)
    /// Red: it answers, but this device isn't allowed, or Open0 on the Mac lacks a permission.
    case noAccess(String)
    /// Green: on, and this device may use it.
    case ready

    var color: Color {
        switch self {
        case .checking, .off: return .gray
        case .noAccess: return .red
        case .ready: return .green
        }
    }

    var label: String {
        switch self {
        case .checking: return String(localized: "Checking…")
        case .off(let why), .noAccess(let why): return why
        case .ready: return String(localized: "Ready")
        }
    }
}

/// A small dot in the status color. VoiceOver reads the status instead.
struct StatusLight: View {
    let status: MacStatus?

    var body: some View {
        Circle()
            .fill((status ?? .checking).color)
            .frame(width: 9, height: 9)
            .overlay(Circle().strokeBorder(.background.opacity(0.6), lineWidth: 1))
            .opacity(status == .checking || status == nil ? 0.5 : 1)
            .accessibilityElement()
            .accessibilityLabel((status ?? .checking).label)
    }
}

extension HostsModel {
    /// Asks every Mac, at once, whether it's on and whether this device may use it.
    func refreshStatus() {
        statusTask?.cancel()
        let list = hosts.filter { $0.oneTime != true }
        for h in list where status[h.id] == nil { status[h.id] = .checking }
        statusTask = Task { [weak self] in
            await withTaskGroup(of: (PairedHost, Result<AuthOK, Error>?).self) { group in
                for h in list {
                    group.addTask {
                        if h.needsPairing { return (h, nil) }
                        do {
                            let s = try await withTimeout(.seconds(12)) { try await Connector.connect(h, probeOnly: true, timeout: .seconds(8)) }
                            s.channel.close()
                            if let c = s.tailcatClient { await c.close() }
                            return (h, .success(s.authOK))
                        } catch {
                            return (h, .failure(error))
                        }
                    }
                }
                for await (h, result) in group {
                    guard !Task.isCancelled else { return }
                    self?.apply(h, result)
                }
            }
        }
    }

    private func apply(_ h: PairedHost, _ result: Result<AuthOK, Error>?) {
        guard hosts.contains(where: { $0.id == h.id }) else { return }
        switch result {
        case nil:
            status[h.id] = .off(String(localized: "Pair this device to use it"))
        case .success(let ok):
            if ok.hostID != h.id {
                status[h.id] = .noAccess(String(localized: "Another Mac answered at this address"))
            } else if ok.needsApproval == true {
                status[h.id] = .noAccess(String(localized: "Not allowed yet: connect to ask"))
                setAllowed(false, for: h)
            } else {
                let missing = ok.missingPermissions ?? []
                if missing.contains("screenRecording") {
                    status[h.id] = .noAccess(String(localized: "The Mac needs Screen Recording for Open0"))
                } else if missing.contains("accessibility") {
                    status[h.id] = .noAccess(String(localized: "The Mac needs Accessibility for Open0"))
                } else {
                    status[h.id] = .ready
                }
                setAllowed(true, for: h)
            }
        case .failure(let error):
            switch error {
            case ConnectorError.removed:
                // The Mac's person removed this device: forget the Mac, here and, through iCloud, on devices it doesn't allow.
                status[h.id] = nil
                remove(h)
            case ConnectorError.notAllowed(let why), ConnectorError.refused(let why):
                status[h.id] = .noAccess(why)
            case ConnectorError.notThisMac, ConnectorError.notPaired:
                status[h.id] = .noAccess(error.localizedDescription)
            case ConnectorError.noRoute(let why):
                status[h.id] = .off(why)
            default:
                status[h.id] = .off(String(localized: "Not reachable"))
            }
        }
    }

    /// A session or check was told this device was removed.
    func removedByMac(_ host: PairedHost) {
        guard let h = hosts.first(where: { $0.id == host.id }) else { return }
        status[h.id] = nil
        remove(h)
    }
}
