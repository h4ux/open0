// SPDX-License-Identifier: Apache-2.0
// An on-screen trackpad: drag to move the other Mac's pointer without leaving the window,
// click to click, scroll to scroll. Buttons stay pressed while held.

import PortholeCore
import SwiftUI

struct MacTrackpad: View {
    let send: (InputEvent) -> Void
    /// Holding a button with the only mouse leaves nothing to move with, so it can stay down.
    @State private var locked = false

    var body: some View {
        VStack(spacing: 6) {
            MacPad(send: send)
                .background(Color.white.opacity(0.1), in: shape)
                .overlay { shape.strokeBorder(Color.white.opacity(0.35)).allowsHitTesting(false) }
                .accessibilityLabel("Trackpad")
            HStack(spacing: 6) {
                button("Click") { click(.left) }
                button("Right-click") { click(.right) }
                button(locked ? "Drop" : "Drag", on: locked) {
                    locked.toggle()
                    send(.button(.left, down: locked, clickCount: 1))
                }
                .help("Hold the button down until you click again")
            }
            .frame(height: TrackpadLayout.buttons - 6)
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onDisappear { release() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in release() }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    private func release() {
        guard locked else { return }
        locked = false
        send(.button(.left, down: false, clickCount: 1))
    }

    private func click(_ b: MouseButton) {
        release()
        send(.button(b, down: true, clickCount: 1))
        send(.button(b, down: false, clickCount: 1))
    }

    private func button(_ title: LocalizedStringKey, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.callout.weight(.semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(on ? Color.accentColor : Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)           // Keys keep going to the other Mac.
    }
}

private struct MacPad: NSViewRepresentable {
    let send: (InputEvent) -> Void
    func makeNSView(context: Context) -> PadView { PadView(send: send) }
    func updateNSView(_ view: PadView, context: Context) { view.send = send }

    final class PadView: NSView {
        var send: (InputEvent) -> Void
        private var moved: CGFloat = 0

        init(send: @escaping (InputEvent) -> Void) {
            self.send = send
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with e: NSEvent) { moved = 0 }
        override func mouseDragged(with e: NSEvent) {
            moved += abs(e.deltaX) + abs(e.deltaY)
            send(.pointerDelta(dx: e.deltaX * 2, dy: e.deltaY * 2))
        }
        override func mouseUp(with e: NSEvent) { if moved < 3 { click(.left, e) } }
        override func rightMouseDown(with e: NSEvent) { click(.right, e) }
        override func scrollWheel(with e: NSEvent) { send(RemoteScreenView.scrollEvent(e)) }

        private func click(_ b: MouseButton, _ e: NSEvent) {
            let n = min(max(e.clickCount, 1), 3)
            send(.button(b, down: true, clickCount: n))
            send(.button(b, down: false, clickCount: n))
        }
    }
}
