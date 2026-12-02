// SPDX-License-Identifier: Apache-2.0
// When the apps ask for Face ID, Touch ID or the passcode.

import Foundation

public struct LockPolicy: Codable, Equatable, Sendable {
    public var on = false
    /// How long an unlock lasts, in seconds. 0 = ask every time.
    public var graceSeconds = 0
    /// Also ask before each connection to a Mac.
    public var everyConnection = false

    public static let choices = [0, 60, 300, 900, 3600, 14_400]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? false
        graceSeconds = try c.decodeIfPresent(Int.self, forKey: .graceSeconds) ?? 0
        everyConnection = try c.decodeIfPresent(Bool.self, forKey: .everyConnection) ?? false
    }

    /// `since`: when the unlocked app was last in use. Nil = not unlocked since it started.
    /// Times are from `now()`, so changing the clock can't extend an unlock.
    public func needsUnlock(since: TimeInterval?, now: TimeInterval) -> Bool {
        guard on else { return false }
        guard let since, now >= since else { return true }
        return now - since >= TimeInterval(max(0, graceSeconds))
    }

    /// Seconds since boot, including sleep.
    public static func now() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }
}
