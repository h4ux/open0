// SPDX-License-Identifier: Apache-2.0
// Asks for Touch ID, Apple Watch or the Mac's password before showing a window.

import PortholeCore
import SwiftUI

struct LockGate<Content: View>: View {
    let reason: String
    /// Set for a session window: the name of the Mac to connect to.
    var connectingTo: String?
    @ViewBuilder var content: () -> Content
    @ObservedObject private var lock = AppLock.shared
    @State private var open = false

    var body: some View {
        Group {
            if open {
                content()
            } else {
                VStack(spacing: 14) {
                    AppGlyph(size: 72)
                    Text("Porthole is locked").font(.title3.weight(.semibold))
                    Button("Unlock") { Task { await unlock() } }.buttonStyle(.borderedProminent)
                    if let m = lock.message { Text(m).foregroundStyle(.secondary) }
                }
                .frame(minWidth: 420, maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
                .onAppear { Task { await unlock() } }
            }
        }
        // Screen lock or sleep: hide it, which also ends a session shown in it.
        .onChange(of: lock.generation) { open = false }
        .onDisappear { open = false }
    }

    private func unlock() async {
        if let connectingTo {
            open = await lock.allowConnection(to: connectingTo)
        } else {
            open = await lock.require(reason)
        }
    }
}
