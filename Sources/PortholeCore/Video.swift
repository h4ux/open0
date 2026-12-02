// SPDX-License-Identifier: Apache-2.0
// Binary video payloads.
//
// VideoFormat: codec u8 | width u16 | height u16 | count u8 | (len u32, bytes)*count
//   parameter sets are HEVC VPS/SPS/PPS (or H.264 SPS/PPS), without start codes.
// VideoFrame:  ptsMicros u64 | flags u8 (bit0 = keyframe) | sample bytes
//   sample bytes are length-prefixed NAL units (4-byte big-endian lengths),
//   exactly as VideoToolbox emits them, so neither side re-packs anything.

import Foundation

public enum VideoCodec: UInt8, Sendable {
    case hevc = 1
    case h264 = 2
}

public struct VideoFormat: Sendable, Equatable {
    public var codec: VideoCodec
    public var width: Int
    public var height: Int
    public var parameterSets: [Data]

    public init(codec: VideoCodec, width: Int, height: Int, parameterSets: [Data]) {
        self.codec = codec
        self.width = width
        self.height = height
        self.parameterSets = parameterSets
    }

    public func encoded() -> Data {
        var d = Data()
        d.append(codec.rawValue)
        d.appendBE(UInt16(clamping: width))
        d.appendBE(UInt16(clamping: height))
        d.append(UInt8(clamping: parameterSets.count))
        for set in parameterSets {
            d.appendBE(UInt32(set.count))
            d.append(set)
        }
        return d
    }

    public init(decoding data: Data) throws {
        var r = ByteReader(data)
        guard let codec = VideoCodec(rawValue: try r.u8()) else { throw WireError.unexpected("codec") }
        self.codec = codec
        self.width = Int(try r.u16())
        self.height = Int(try r.u16())
        let count = Int(try r.u8())
        var sets: [Data] = []
        for _ in 0..<count {
            let len = Int(try r.u32())
            sets.append(try r.bytes(len))
        }
        self.parameterSets = sets
    }
}

public struct VideoFrame: Sendable {
    public var ptsMicros: UInt64
    public var isKeyframe: Bool
    public var sample: Data

    public init(ptsMicros: UInt64, isKeyframe: Bool, sample: Data) {
        self.ptsMicros = ptsMicros
        self.isKeyframe = isKeyframe
        self.sample = sample
    }

    public func encoded() -> Data {
        var d = Data(capacity: 9 + sample.count)
        d.appendBE(ptsMicros)
        d.append(isKeyframe ? 1 : 0)
        d.append(sample)
        return d
    }

    public init(decoding data: Data) throws {
        var r = ByteReader(data)
        self.ptsMicros = try r.u64()
        self.isKeyframe = (try r.u8() & 1) == 1
        self.sample = r.rest()
    }
}

// MARK: - Byte helpers

extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }
}

struct ByteReader {
    private let buf: [UInt8]
    private var i = 0

    init(_ data: Data) { buf = [UInt8](data) }

    mutating func u8() throws -> UInt8 {
        guard i + 1 <= buf.count else { throw WireError.unexpected("short read") }
        defer { i += 1 }
        return buf[i]
    }

    mutating func u16() throws -> UInt16 { UInt16(try uint(2)) }
    mutating func u32() throws -> UInt32 { UInt32(try uint(4)) }
    mutating func u64() throws -> UInt64 { try uint(8) }

    private mutating func uint(_ n: Int) throws -> UInt64 {
        guard i + n <= buf.count else { throw WireError.unexpected("short read") }
        var v: UInt64 = 0
        for k in 0..<n { v = v << 8 | UInt64(buf[i + k]) }
        i += n
        return v
    }

    mutating func bytes(_ n: Int) throws -> Data {
        guard n >= 0, i + n <= buf.count else { throw WireError.unexpected("short read") }
        defer { i += n }
        return Data(buf[i..<(i + n)])
    }

    mutating func rest() -> Data {
        defer { i = buf.count }
        return Data(buf[i...])
    }
}
