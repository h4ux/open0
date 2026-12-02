// SPDX-License-Identifier: Apache-2.0
// porthole-host — headless Mac host (the menu bar app in Apps/PortholeMac uses the same engine).

import CoreGraphics
import Foundation
import PortholeCore
import PortholeHostKit

setvbuf(stdout, nil, _IOLBF, 0)

let usage = """
usage: porthole-host [--pair] [--mode auto|tailscale|tailcat|both] [--port N]
                     [--auto-revoke-days N] [--only-my-user on|off]
                     [--bitrate MBPS] [--fps N] [--max-width PX]

  --tailnet-terminal on|off     let devices on the tailnet open a terminal (default off)
  --allow-terminal NAME         let this paired device open a terminal
  --deny-terminal NAME          take that back

  --pair      show a pairing QR code at start (also: type p + Return any time)
  Settings given here are saved and shared with the menu bar app.
"""

let server: HostServer
do { server = try HostServer() } catch { print("Cannot load state: \(error)"); exit(1) }
var settings = server.settings
var pairAtStart = false
func setTerminal(_ on: Bool) {
    let name: String = next { $0 }
    let matches = server.snapshot().devices.filter { $0.name == name || $0.id == name }
    if matches.isEmpty { print("no paired device named \(name)"); exit(2) }
    if matches.count > 1 {
        print("more than one device is named \(name); use its ID:")
        matches.forEach { print("  \($0.id)") }
        exit(2)
    }
    for d in matches { server.setTerminalAllowed(on, deviceID: d.id) }
}

var it = CommandLine.arguments.dropFirst().makeIterator()
func next<T>(_ parse: (String) -> T?) -> T {
    guard let v = it.next(), let t = parse(v) else { print(usage); exit(2) }
    return t
}
while let arg = it.next() {
    switch arg {
    case "--pair": pairAtStart = true
    case "--mode": settings.mode = next { HostSettings.Mode(rawValue: $0) }
    case "--port": settings.port = next { UInt16($0) }
    case "--auto-revoke-days": settings.autoRevokeDays = next { Int($0).flatMap { $0 >= 0 ? $0 : nil } }
    case "--only-my-user": settings.onlyMyTailnetUser = next { ["on": true, "off": false][$0] }
    case "--tailnet-terminal": settings.tailnetTerminal = next { ["on": true, "off": false][$0] }
    case "--allow-terminal": setTerminal(true)
    case "--deny-terminal": setTerminal(false)
    case "--bitrate": settings.bitrateMbps = next { Int($0).flatMap { $0 > 0 ? $0 : nil } }
    case "--fps": settings.fps = next { Int($0).flatMap { (1...120).contains($0) ? $0 : nil } }
    case "--max-width": settings.maxWidth = next { Int($0).flatMap { $0 >= 320 ? $0 : nil } }
    case "-h", "--help": print(usage); exit(0)
    default: print("unknown option \(arg)\n\(usage)"); exit(2)
    }
}

print("Porthole host\n")
if !CGPreflightScreenCaptureAccess() {
    print("! Screen Recording permission is needed. Approve the prompt, then re-run.")
    _ = CGRequestScreenCaptureAccess()
}
if !InputInjector.hasAccessibility(prompt: true) {
    print("! Accessibility permission is needed for mouse/keyboard control.")
}

final class PendingPairing: @unchecked Sendable {
    private let lock = NSLock()
    private var request: HostServer.PairingRequest?
    func set(_ r: HostServer.PairingRequest) { lock.withLock { request = r } }
    func take() -> HostServer.PairingRequest? { lock.withLock { defer { request = nil }; return request } }
}
let pendingPairing = PendingPairing()

server.onEvent = { event in
    switch event {
    case .pairingOpened(let info):
        if info.kind == .tailcat {
            print("\nScan with Porthole on your iPhone/iPad (valid 5 minutes, one device):\n")
        } else {
            print("\nTailscale: any device your tailnet ACL allows can connect. Optional quick-add link:\n")
        }
        print(QRCode.terminal(info.url) ?? "")
        print(info.url + "\n")
    case .pairingRequested(let r):
        pendingPairing.set(r)
        print("\n\(r.name) wants to pair. Code: \(r.code)\nType y + Return only if that device shows the same code; n to refuse.")
    case .paired(let name): print("✓ Paired \(name)")
    case .revoked(let name, let reason): print("✗ Revoked \(name): \(reason)")
    case .sessionStarted(let s): print("▶︎ \(s.peerName) connected (\(s.kind.rawValue)) via \(s.via.rawValue)")
    case .sessionEnded(let s): print("■ \(s.peerName) disconnected")
    case .refused(let reason): print("! Refused a connection: \(reason)")
    case .error(let message): print("! \(message)")
    case .pairingClosed, .stateChanged: break
    }
}

do {
    try await server.updateSettings(settings)
    try await server.start()
} catch {
    print("Failed to start: \(error)")
    exit(1)
}

let snap = server.snapshot()
print("• \(snap.tailscale.summary)")
if snap.tailscaleActive {
    print("✓ Tailscale: listening on \(snap.tailscaleEndpoint ?? "?") — access is controlled by your tailnet ACL"
          + (snap.settings.onlyMyTailnetUser ? " and limited to \(snap.tailscale.loginName ?? "your user")" : ""))
}
if snap.tailcatActive {
    let revoke = snap.settings.autoRevokeDays > 0 ? "unused devices are revoked after \(snap.settings.autoRevokeDays) days" : "devices never expire"
    print("✓ Tailcat: ready, \(snap.devices.count) paired device(s); \(revoke)")
}
if pairAtStart || (snap.tailcatActive && snap.devices.isEmpty) {
    _ = try? await server.openPairing()
} else {
    print("Type p + Return to pair or add a device.")
}

Thread.detachNewThread {
    while let line = readLine() {
        let answer = line.trimmingCharacters(in: .whitespaces).lowercased()
        if ["y", "n"].contains(answer), let r = pendingPairing.take() {
            server.answerPairing(r, allow: answer == "y")
            continue
        }
        if line.trimmingCharacters(in: .whitespaces).lowercased() == "p" {
            Task { _ = try? await server.openPairing() }
        }
    }
}

while true { try await Task.sleep(for: .seconds(3600)) }
