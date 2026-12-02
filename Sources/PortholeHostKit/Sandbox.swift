// SPDX-License-Identifier: Apache-2.0
// The App Store build runs sandboxed: no terminal hosting and no tailscale CLI.

import Foundation

public enum Sandbox {
    public static let active = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
}
