// SPDX-License-Identifier: Apache-2.0
// The Mac's displays, and resizing one for a session.

import AppKit
import CoreGraphics
import PortholeCore

enum MacDisplays {
    static var activeIDs: [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success else { return [] }
        return Array(ids.prefix(Int(n)))
    }

    static func list() async -> [DisplayInfo] {
        let names = await MainActor.run {
            Dictionary(NSScreen.screens.compactMap { s in
                (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { ($0.uint32Value, s.localizedName) }
            }, uniquingKeysWith: { a, _ in a })
        }
        return activeIDs.enumerated().map { i, id in
            let mode = CGDisplayCopyDisplayMode(id)
            return DisplayInfo(id: id, name: names[id] ?? "Display \(i + 1)",
                               pixelWidth: mode?.pixelWidth ?? CGDisplayPixelsWide(id), pixelHeight: mode?.pixelHeight ?? CGDisplayPixelsHigh(id))
        }
    }
}

/// Sizes changed for sessions. Shared, so a session that replaces another knows the real sizes.
/// macOS undoes them by itself if Porthole quits.
final class DisplaySizes: @unchecked Sendable {
    static let shared = DisplaySizes()
    private let lock = NSRecursiveLock()
    private var original: [CGDirectDisplayID: CGDisplayMode] = [:]
    private var owner: ObjectIdentifier?

    func isFitted(_ id: CGDirectDisplayID) -> Bool { lock.withLock { original[id] != nil } }

    /// The new session decides from now on, and starts from the real sizes. True if any changed.
    func take(for session: AnyObject) -> Bool {
        lock.withLock {
            owner = ObjectIdentifier(session)
            let any = !original.isEmpty
            putBack()
            return any
        }
    }

    /// Does nothing if a newer session has taken over.
    func end(for session: AnyObject) {
        lock.withLock {
            guard owner == ObjectIdentifier(session) else { return }
            putBack()
            owner = nil
        }
    }

    private func putBack() { for id in Array(original.keys) { restore(id) } }

    func fit(_ id: CGDirectDisplayID, width: Double, height: Double, for session: AnyObject) -> Bool {
        lock.withLock { owner == ObjectIdentifier(session) && fit(id, width, height) }
    }

    private func fit(_ id: CGDirectDisplayID, _ width: Double, _ height: Double) -> Bool {
        guard let current = CGDisplayCopyDisplayMode(id) else { return false }
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        let modes = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? []).filter {
            $0.isUsableForDesktopGUI() && (current.refreshRate == 0 || $0.refreshRate >= min(current.refreshRate, 59))
        }
        let list = modes.map { DisplayFit.Mode(width: $0.width, height: $0.height, pixelWidth: $0.pixelWidth) }
        guard let i = DisplayFit.best(list, width: width, height: height) else { return false }
        let wanted = modes[i]
        guard wanted.width != current.width || wanted.height != current.height else { return isFitted(id) }
        guard set(id, wanted) else { return false }
        if original[id] == nil { original[id] = current }
        return true
    }

    func restore(_ id: CGDirectDisplayID) {
        lock.withLock {
            guard let mode = original.removeValue(forKey: id) else { return }
            _ = set(id, mode)
        }
    }

    private func set(_ id: CGDirectDisplayID, _ mode: CGDisplayMode) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return false }
        guard CGConfigureDisplayWithDisplayMode(config, id, mode, nil) == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        let ok = CGCompleteDisplayConfiguration(config, .forAppOnly) == .success
        hostLog(ok ? "Display \(id) is now \(mode.width)x\(mode.height)" : "!! Could not resize display \(id)")
        return ok
    }
}
