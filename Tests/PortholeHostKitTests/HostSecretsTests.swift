// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import PortholeCore
@testable import PortholeHostKit

final class HostSecretsTests: XCTestCase {
    private var dir: URL!
    private let service = "app.porthole.test.\(UUID().uuidString)"

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Skip where there is no usable login keychain (some CI machines).
        let probe = SecretVault(account: "probe", service: service)
        do { try probe.write(HostSecrets()) } catch { throw XCTSkip("no login keychain: \(error)") }
        probe.delete()
    }

    override func tearDownWithError() throws {
        if let data = try? Data(contentsOf: dir.appendingPathComponent("host.json")),
           let state = try? JSONDecoder().decode(HostState.self, from: data) {
            SecretVault(account: state.hostID, service: service).delete()
        }
        try? FileManager.default.removeItem(at: dir)
    }

    private func device(_ id: String) -> PairedDevice {
        PairedDevice(id: id, name: id, secret: SessionAuth.randomBytes(32), tailcatPublicKey: nil, pairedAt: Date())
    }

    private func fileText() throws -> String {
        try String(contentsOf: dir.appendingPathComponent("host.json"), encoding: .utf8)
    }

    /// A store is released (and its lock with it) only when the process ends, so each reopen
    /// uses a fresh lock file: copy the state to a new folder.
    private func reopen() throws -> HostStore {
        let next = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: dir.appendingPathComponent("host.json"), to: next.appendingPathComponent("host.json"))
        try? FileManager.default.removeItem(at: dir)
        dir = next
        return try HostStore(directory: dir, service: service)
    }

    func testSecretsStayOutOfTheFile() throws {
        let store = try HostStore(directory: dir, service: service)
        let d = device("phone")
        store.update {
            $0.tailcatIdentityJSON = "{\"private\":\"very secret\"}"
            $0.devices.append(d)
        }
        let text = try fileText()
        XCTAssertFalse(text.contains("very secret"))
        XCTAssertFalse(text.contains(d.secret.base64EncodedString()))
        XCTAssertTrue(text.contains("\"secretsInKeychain\":true"))

        let again = try reopen()
        XCTAssertEqual(again.snapshot.tailcatIdentityJSON, "{\"private\":\"very secret\"}")
        XCTAssertEqual(again.device(id: "phone")?.secret, d.secret)
    }

    func testTheSigningKeyIsMadeOnceAndKeptSecret() throws {
        let store = try HostStore(directory: dir, service: service)
        let key = try XCTUnwrap(store.snapshot.signingKey)
        XCTAssertNotNil(HostProof.publicKey(key))
        XCTAssertFalse(try fileText().contains(key.base64EncodedString()))
        XCTAssertEqual(try reopen().snapshot.signingKey, key)
    }

    func testAnOlderFileMovesIntoTheKeychain() throws {
        var old = HostState()
        old.tailcatIdentityJSON = "{\"private\":\"from before\"}"
        old.devices = [device("ipad")]
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(old).write(to: dir.appendingPathComponent("host.json"))

        let store = try HostStore(directory: dir, service: service)
        XCTAssertEqual(store.device(id: "ipad")?.secret, old.devices[0].secret)
        XCTAssertFalse(try fileText().contains("from before"))
        let decoded = try JSONDecoder().decode(HostState.self, from: Data(contentsOf: dir.appendingPathComponent("host.json")))
        XCTAssertFalse(decoded.hasInlineSecrets)
    }

    func testARemovalIsNeverUndone() throws {
        let store = try HostStore(directory: dir, service: service)
        store.update { $0.devices = [self.device("a"), self.device("b")] }
        let staleFile = try Data(contentsOf: dir.appendingPathComponent("host.json"))
        store.update { $0.devices.removeAll { $0.id == "b" } }
        // As if the Keychain was updated but the file write didn't land.
        try staleFile.write(to: dir.appendingPathComponent("host.json"))
        let again = try reopen()
        XCTAssertEqual(again.snapshot.devices.map(\.id), ["a"])
    }

    func testMissingKeysDropDevicesInsteadOfBreaking() throws {
        let store = try HostStore(directory: dir, service: service)
        store.update { $0.devices = [self.device("a")] }
        SecretVault(account: store.snapshot.hostID, service: service).delete()
        let again = try reopen()
        XCTAssertTrue(again.snapshot.devices.isEmpty)
        XCTAssertNil(again.snapshot.tailcatIdentityJSON)
    }
}
