// SPDX-License-Identifier: Apache-2.0

import ActivityKit
import Foundation

struct SessionAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable { case connected, away, running }
        var phase: Phase
        var since: Date
    }
    /// Nil hides the name, as when the app lock is on.
    var mac: String?
    var terminal: Bool
    var link: URL
}
