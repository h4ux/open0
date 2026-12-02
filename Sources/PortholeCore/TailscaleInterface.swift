// SPDX-License-Identifier: Apache-2.0
// Detects whether this device is on a tailnet by looking for a utun interface
// with an address in Tailscale's CGNAT range (100.64.0.0/10). Works on iOS,
// where apps can't see whether the Tailscale app is installed.

import Foundation
import Network
#if canImport(Darwin)
import Darwin
#endif

public enum TailscaleInterface {
    /// The local tailnet IPv4 address (e.g. "100.101.102.103"), if Tailscale is up.
    public static func tailnetIPv4() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        // Other VPNs use 100.64.0.0/10 too. Only Tailscale also gives the interface an
        // address in its own IPv6 range.
        let tailscale = Set(sequence(first: first, next: { $0.pointee.ifa_next }).compactMap { ptr -> String? in
            guard let sa = ptr.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET6) else { return nil }
            let bytes = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in withUnsafeBytes(of: p.pointee.sin6_addr) { [UInt8]($0) } }
            return isTailscaleIPv6(bytes) ? String(cString: ptr.pointee.ifa_name) : nil
        })

        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = ptr.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ptr.pointee.ifa_name)
            guard name.hasPrefix("utun"), tailscale.contains(name) else { continue }
            let raw = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            let ip = UInt32(bigEndian: raw)
            if isTailnet(ip) {
                return "\(ip >> 24 & 0xff).\(ip >> 16 & 0xff).\(ip >> 8 & 0xff).\(ip & 0xff)"
            }
        }
        return nil
    }

    /// fd7a:115c:a1e0::/48
    public static func isTailscaleIPv6(_ b: [UInt8]) -> Bool {
        b.count == 16 && b.starts(with: [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0])
    }

    /// The address if it is inside Tailscale's ranges, else nil.
    public static func tailnetIP(_ endpoint: NWEndpoint) -> String? {
        guard case let .hostPort(host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let a):
            let b = [UInt8](a.rawValue)
            guard b.count == 4 else { return nil }
            let ip = b.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            return isTailnet(ip) ? b.map(String.init).joined(separator: ".") : nil
        case .ipv6(let a):
            return isTailscaleIPv6([UInt8](a.rawValue)) ? "\(a)".split(separator: "%").first.map(String.init) : nil
        default:
            return nil
        }
    }

    /// True if `ip` belongs to this device.
    public static func isLocal(_ ip: String) -> Bool {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return true }     // can't tell: refuse
        defer { freeifaddrs(head) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = ptr.pointee.ifa_addr, [UInt8(AF_INET), UInt8(AF_INET6)].contains(sa.pointee.sa_family) else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            if String(cString: text).split(separator: "%").first.map(String.init)?.lowercased() == ip.lowercased() { return true }
        }
        return false
    }

    /// 100.64.0.0/10
    public static func isTailnet(_ ip: UInt32) -> Bool {
        ip >> 22 == (100 << 2 | 1)
    }
}
