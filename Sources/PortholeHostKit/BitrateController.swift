// SPDX-License-Identifier: Apache-2.0
// Fits the encoder's bitrate to what the connection carries.
//
// The signal is the streamer's own back-pressure: a captured frame is skipped when the last
// ones are still waiting to be sent. Many skips → the link carries less than we encode, so
// cut the bitrate quickly. A calm while → creep back up, never above the quality level's
// bitrate, which stays the ceiling.

import Foundation

struct BitrateController: Sendable {
    static let behind = 0.2             // share of frames skipped in a second
    static let calmSeconds = 3
    static let quietFrames = 5          // fewer frames than this in a second says nothing

    let ceiling: Int
    let floor: Int
    private(set) var current: Int
    private var calm = 0

    init(ceiling: Int) {
        self.ceiling = ceiling
        floor = min(ceiling, max(ceiling / 8, 500_000))
        current = ceiling
    }

    /// One second of capture. Returns the new bitrate when it changes.
    mutating func second(encoded: Int, skipped: Int) -> Int? {
        let total = encoded + skipped
        guard total >= Self.quietFrames else { return nil }     // a still screen proves nothing
        if Double(skipped) > Double(total) * Self.behind {
            calm = 0
            return set(max(floor, current * 7 / 10))
        }
        calm = skipped == 0 ? calm + 1 : 0
        guard calm >= Self.calmSeconds, current < ceiling else { return nil }
        calm = 0
        return set(min(ceiling, current * 23 / 20))
    }

    private mutating func set(_ value: Int) -> Int? {
        guard value != current else { return nil }
        current = value
        return value
    }
}
