// SPDX-License-Identifier: Apache-2.0
// What the clipboard button sends. Only ever on a person's request.

import Foundation

/// Binary: kind u8 | bytes.
public enum ClipboardContent: Sendable, Equatable {
    case text(String)
    case png(Data)
    /// Nothing to send, and why.
    case unavailable(String)

    public static let maxText = 1 << 20
    public static let maxImage = 8 << 20

    /// Nil when it is too large to send.
    public func encoded() -> Data? {
        switch self {
        case .text(let s):
            let d = Data(s.utf8)
            return d.count <= Self.maxText ? Data([1]) + d : nil
        case .png(let d): return d.count <= Self.maxImage ? Data([2]) + d : nil
        case .unavailable(let why): return Data([0]) + Data(why.utf8.prefix(300))
        }
    }

    public init(decoding data: Data) throws {
        guard let kind = data.first else { throw WireError.unexpected("clipboard") }
        let body = Data(data.dropFirst())
        switch kind {
        case 0: self = .unavailable(String(decoding: body.prefix(300), as: UTF8.self))
        case 1:
            guard body.count <= Self.maxText, let s = String(data: body, encoding: .utf8) else { throw WireError.unexpected("clipboard text") }
            self = .text(s)
        case 2:
            guard body.count <= Self.maxImage, body.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { throw WireError.unexpected("clipboard image") }
            self = .png(body)
        default: throw WireError.unexpected("clipboard kind")
        }
    }
}
