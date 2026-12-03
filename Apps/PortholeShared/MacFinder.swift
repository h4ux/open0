// SPDX-License-Identifier: Apache-2.0
// Finds Macs with Porthole on the tailnet. A phone can't list its tailnet, so Macs you already
// added are asked for your other Macs, and each answer is checked by connecting to it.

import Foundation
import PortholeCore

@MainActor
final class MacFinder: ObservableObject {
    struct Found: Identifiable, Equatable {
        var name: String
        var endpoint: String
        var id: String
        var symbol: String
    }

    @Published private(set) var found: [Found] = []
    @Published private(set) var searching = false
    /// Whether there was anything to ask.
    @Published private(set) var canSearch = false

    func search(_ model: HostsModel, local: @escaping @Sendable () async -> [TailnetMac]? = { nil }) async {
        guard !searching, TailscaleInterface.tailnetIPv4() != nil else { return }
        let known = model.hosts.filter { $0.activeRoutes.tailscaleEndpoint != nil }
        searching = true
        found = []
        defer { searching = false }
        var names = await local()
        canSearch = names != nil || !known.isEmpty
        if names == nil {
            names = await withTaskGroup(of: [TailnetMac].self) { group in
                for host in known.prefix(8) { group.addTask { (try? await Connector.askForMacs(host)) ?? [] } }
                return await group.reduce(into: []) { $0 += $1 }
            }
        }
        // Only names: the port is Porthole's own, and the connection checks it is on the tailnet.
        let targets = Set((names ?? []).map(\.name).filter(TailnetMac.isValidName)).sorted().prefix(40)
        await withTaskGroup(of: Found?.self) { group in
            for name in targets {
                group.addTask {
                    guard let mac = try? await Connector.addTailnetMac(endpoint: "\(name):7300", port: 7300) else { return nil }
                    return Found(name: mac.name, endpoint: "\(name):7300", id: mac.id, symbol: mac.symbol)
                }
            }
            for await mac in group {
                guard let mac, mac.id != model.ownHostID, !model.hosts.contains(where: { $0.id == mac.id }),
                      !found.contains(where: { $0.id == mac.id }) else { continue }
                found.append(mac)
                found.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }
        }
    }
}
