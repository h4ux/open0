// SPDX-License-Identifier: Apache-2.0
// Detects whether this device is on a tailnet by looking for a utun interface
// with an address in Tailscale's CGNAT range (100.64.0.0/10). Works on iOS,
// where apps can't see whether the Tailscale app is installed.

import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum TailscaleInterface {
    /// The local tailnet IPv4 address (e.g. "100.101.102.103"), if Tailscale is up.
    public static func tailnetIPv4() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = ptr.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ptr.pointee.ifa_name)
            guard name.hasPrefix("utun") else { continue }
            let raw = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            let ip = UInt32(bigEndian: raw)
            if isTailnet(ip) {
                return "\(ip >> 24 & 0xff).\(ip >> 16 & 0xff).\(ip >> 8 & 0xff).\(ip & 0xff)"
            }
        }
        return nil
    }

    /// 100.64.0.0/10
    public static func isTailnet(_ ip: UInt32) -> Bool {
        ip >> 22 == (100 << 2 | 1)
    }
}
