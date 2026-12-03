// SPDX-License-Identifier: Apache-2.0

import PortholeCore
import XCTest
@testable import Porthole

/// The real Keychain, on a simulator. Skipped in builds without a shared keychain group.
@MainActor
final class SyncTests: XCTestCase {
    private var store: SyncStore!

    override func setUp() async throws {
        guard let s = SyncStore.shared else { throw XCTSkip("no keychain group") }
        // An unsigned build (CODE_SIGNING_ALLOWED=NO) can't use the group a Local.xcconfig names.
        do { try s.removeAll() } catch SyncStore.Failure.keychain(errSecMissingEntitlement) { throw XCTSkip("unsigned build") }
        store = s
        Keychain.delete("hosts")
        UserDefaults.standard.removeObject(forKey: SyncStore.enabledKey)
    }

    override func tearDown() async throws {
        try store?.removeAll()
        Keychain.delete("hosts")
        UserDefaults.standard.removeObject(forKey: SyncStore.enabledKey)
        UserDefaults.standard.removeObject(forKey: "sync.forgotten")
    }

    private func mac(_ id: String) -> SyncedMac {
        SyncedMac(id: id, name: "Studio", tailscaleEndpoint: "studio.example.ts.net:7300", port: 7300, tailcat: false,
                  changed: Date(timeIntervalSinceReferenceDate: 100))
    }

    func testStore() throws {
        try store.write(mac("a"))
        try store.write(mac("b"))
        var b = mac("b"); b.name = "Office"
        try store.write(b)
        XCTAssertEqual(try store.read().macs.sorted { $0.id < $1.id }, [mac("a"), b])
        try store.removeAll()
        XCTAssertEqual(try store.read().macs, [])
    }

    func testOffByDefaultThenAddsRenamesAndForgets() throws {
        try store.write(mac("a"))
        let model = HostsModel()
        XCTAssertEqual(model.hosts.count, 0)
        model.setSync(true)
        XCTAssertEqual(model.hosts.map(\.name), ["Studio"])
        XCTAssertNil(model.hosts[0].deviceSecret)
        model.rename(model.hosts[0], to: "Den")
        XCTAssertEqual(try store.read().macs.first?.name, "Den")
        model.remove(model.hosts[0])
        let left = try store.read().macs
        XCTAssertEqual(left.map(\.deleted), [true])
        XCTAssertNil(left.first?.tailscaleEndpoint)
        model.sync()
        XCTAssertEqual(model.hosts.count, 0)
    }

    func testPairingNeverLeavesThisDevice() throws {
        let host = PairedHost(id: "p", name: "Studio", deviceID: "dev", deviceSecret: Data("secret-value".utf8),
                              routes: HostRoutes(tailcatAddress: "tailcat-address", tailscaleEndpoint: nil), port: 7300, pairedAt: Date())
        Keychain.set(try JSONEncoder().encode([host]), for: "hosts")
        let model = HostsModel()
        model.setSync(true)
        let text = String(decoding: try JSONEncoder().encode(try store.read().macs), as: UTF8.self)
        XCTAssertTrue(text.contains("Studio"))
        for secret in ["tailcat-address", "deviceSecret", "dev\"", Data("secret-value".utf8).base64EncodedString()] { XCTAssertFalse(text.contains(secret)) }
    }

    func testEraseKeepsMacsHere() throws {
        try store.write(mac("a"))
        let model = HostsModel()
        model.setSync(true)
        model.eraseSync()
        XCTAssertFalse(model.syncOn)
        XCTAssertEqual(model.hosts.count, 1)
        XCTAssertEqual(try store.read().macs, [])
    }
}
