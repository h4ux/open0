// SPDX-License-Identifier: Apache-2.0
// Keeps the Mac and its display awake. A display that is off gives a black picture, and the
// lock screen turns the display off after seconds.

import CoreGraphics
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

/// Held for as long as this object lives.
final class AwakeHold {
    private var id = IOPMAssertionID(0)
    private let held: Bool

    init(display: Bool, reason: String) {
        let type = display ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        held = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           reason as CFString, &id) == kIOReturnSuccess
    }

    deinit { if held { IOPMAssertionRelease(id) } }
}

enum Display {
    /// Turns the display on, as a key press would. It doesn't unlock anything.
    static func wake() {
        var id = IOPMAssertionID(0)
        if IOPMAssertionDeclareUserActivity("Porthole connection" as CFString, kIOPMUserActiveRemote, &id) == kIOReturnSuccess {
            IOPMAssertionRelease(id)
        }
        var local = IOPMAssertionID(0)      // some displays only answer to this one
        if IOPMAssertionDeclareUserActivity("Porthole connection" as CFString, kIOPMUserActiveLocal, &local) == kIOReturnSuccess {
            IOPMAssertionRelease(local)
        }
    }

    static var isAsleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }

    /// Wakes it and waits until it is on. False = still off, as with a closed lid.
    static func ensureAwake() async -> Bool {
        wake()
        for _ in 0..<30 {
            if !isAsleep { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        wake()
        try? await Task.sleep(for: .seconds(1))
        return !isAsleep
    }
}

enum LockScreen {
    /// Locked, and this user's session is the one on the screen.
    static var isShowing: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return d["CGSSessionScreenIsLocked"] as? Bool ?? false && d["kCGSSessionOnConsoleKey"] as? Bool ?? false
    }

    static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}

/// The "keep this Mac awake" setting.
final class KeepAwake: @unchecked Sendable {
    private let lock = NSLock()
    private var hold: AwakeHold?
    private var timer: DispatchSourceTimer?
    private var mode = HostSettings.KeepAwake.never

    static func wanted(_ mode: HostSettings.KeepAwake, onPower: Bool) -> Bool {
        mode == .always || (mode == .onPower && onPower)
    }

    static var onPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return true }
        return source == kIOPSACPowerValue
    }

    func apply(_ new: HostSettings.KeepAwake) {
        lock.withLock {
            mode = new
            timer?.cancel()
            timer = nil
            if new == .onPower {
                let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
                t.schedule(deadline: .now() + 20, repeating: 20, leeway: .seconds(5))
                t.setEventHandler { [weak self] in self?.refresh() }
                t.resume()
                timer = t
            }
        }
        refresh()
    }

    private func refresh() {
        let on = Self.onPower
        lock.withLock {
            let wanted = Self.wanted(mode, onPower: on)
            if wanted, hold == nil { hold = AwakeHold(display: false, reason: "Porthole: keep this Mac reachable") }
            if !wanted { hold = nil }
        }
    }
}
