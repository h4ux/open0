// SPDX-License-Identifier: Apache-2.0
// macOS lists an app under Full Disk Access only after it has tried to open something protected,
// so ask before sending the person there. The file is opened and closed, never read.

import AppKit

enum FullDiskAccess {
    private static let protected = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"

    /// Also what makes macOS add Porthole to the list.
    @discardableResult
    static func check() -> Bool {
        let fd = open(protected, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    static func openSettings() {
        UserDefaults.standard.set(true, forKey: "askedDiskAccess")
        check()
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    static func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
}
