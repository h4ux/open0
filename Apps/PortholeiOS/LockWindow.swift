// SPDX-License-Identifier: Apache-2.0
// Covers everything, including open sessions and sheets, and takes the keyboard.

import PortholeCore
import SwiftUI
import UIKit

@MainActor
final class LockWindow {
    private var window: UIWindow?
    private weak var previousKey: UIWindow?

    func update(covered: Bool) {
        if covered { show() } else { hide() }
    }

    private func show() {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        previousKey = scene.windows.first { $0.isKeyWindow }
        previousKey?.endEditing(true)
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .alert + 1
        w.rootViewController = UIHostingController(rootView: LockView())
        w.makeKeyAndVisible()
        window = w
    }

    private func hide() {
        guard let window else { return }
        window.isHidden = true
        self.window = nil
        previousKey?.makeKey()
    }
}

private struct LockView: View {
    @ObservedObject private var lock = AppLock.shared

    var body: some View {
        VStack(spacing: 18) {
            AppGlyph(size: 88)
            if lock.locked {
                Text("Porthole is locked").font(.title3.weight(.semibold))
                Button("Unlock") { Task { await lock.unlockApp() } }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                if let m = lock.message {
                    Text(m).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
    }
}
