// SPDX-License-Identifier: Apache-2.0
// Picture quality, and when to suggest changing it.

import Foundation

public enum QualityLevel: String, Codable, Sendable, CaseIterable, Identifiable {
    case low, balanced, high
    public var id: String { rawValue }
    public var lower: QualityLevel? { self == .high ? .balanced : self == .balanced ? .low : nil }
    public var higher: QualityLevel? { self == .low ? .balanced : self == .balanced ? .high : nil }
    public var title: String { rawValue.capitalized }
}

public struct QualityRequest: Codable, Sendable {
    public var level: QualityLevel
    public init(level: QualityLevel) { self.level = level }
}

/// Watches latency, sampled once a second, and suggests a level. It never changes one itself.
public struct QualityAdvisor: Sendable {
    public static let slowMs = 150, fastMs = 80
    static let slowSamples = 8, fastSamples = 20
    static let settle: TimeInterval = 5, snooze: TimeInterval = 300

    public private(set) var suggestion: QualityLevel?
    private var samples: [Int] = []
    private var ignoreUntil: TimeInterval = 0
    private var lowerAfter: TimeInterval = 0
    private var raiseAfter: TimeInterval = 0
    private var raisedAt: TimeInterval?
    /// Median when the quality was lowered, until we know whether that helped.
    private var loweredAt: Int?
    /// Lowering left latency here: it comes from distance, so lowering again won't help.
    private var distance: Int?

    public init() {}

    public mutating func add(_ ms: Int, level: QualityLevel, now: TimeInterval) {
        guard now >= ignoreUntil else { return }
        samples.append(ms)
        if samples.count > Self.fastSamples { samples.removeFirst() }
        suggestion = nil

        guard samples.count >= Self.slowSamples else { return }
        let slow = Self.median(samples.suffix(Self.slowSamples))
        if let before = loweredAt {
            loweredAt = nil
            distance = slow > before * 4 / 5 ? slow : nil
        }
        if slow > Self.slowMs {
            if let r = raisedAt, now - r < 60 { raiseAfter = max(raiseAfter, now + 2 * Self.snooze) }
            raisedAt = nil
            if now >= lowerAfter, distance.map({ slow > $0 * 3 / 2 }) ?? true { suggestion = level.lower }
        } else if now >= raiseAfter, samples.count == Self.fastSamples, samples.sorted()[Self.fastSamples - 2] < Self.fastMs {
            suggestion = level.higher           // one outlier is fine
        }
    }

    public mutating func changed(from old: QualityLevel, to new: QualityLevel, now: TimeInterval) {
        guard old != new else { return }
        let lowered = new == old.lower || (old == .high && new == .low)
        loweredAt = lowered && samples.count >= Self.slowSamples ? Self.median(samples.suffix(Self.slowSamples)) : nil
        if let l = loweredAt, l <= Self.slowMs { loweredAt = nil }  // wasn't slow: nothing to learn
        raisedAt = lowered ? nil : now
        if !lowered { distance = nil }
        restart(now)
    }

    /// "Not now": don't repeat this suggestion for a while.
    public mutating func dismissed(level: QualityLevel, now: TimeInterval) {
        if suggestion != nil, suggestion == level.lower { lowerAfter = now + Self.snooze } else { raiseAfter = now + Self.snooze }
        suggestion = nil
    }

    /// A new connection, or a change that needs time to show.
    public mutating func restart(_ now: TimeInterval) {
        samples.removeAll()
        suggestion = nil
        ignoreUntil = now + Self.settle
    }

    private static func median(_ s: ArraySlice<Int>) -> Int { s.sorted()[s.count / 2] }
}
