// SPDX-License-Identifier: Apache-2.0
// Practice for the pointer gestures. Uses the real gesture surface, but its
// events stay here: nothing is sent to a Mac.

import PortholeCore
import SwiftUI

enum TutorialStep: CaseIterable {
    case move, click, doubleClick, rightClick, scroll, drag, zoom

    static func steps(for mode: PointerMode) -> [TutorialStep] {
        mode == .trackpad ? allCases : allCases.filter { $0 != .move }
    }

    static func seen(_ mode: PointerMode) -> Bool { UserDefaults.standard.bool(forKey: "tutorial.\(mode.rawValue)") }
    static func markSeen(_ mode: PointerMode) { UserDefaults.standard.set(true, forKey: "tutorial.\(mode.rawValue)") }

    var symbol: String {
        switch self {
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .click: return "hand.tap"
        case .doubleClick: return "hand.tap.fill"
        case .rightClick: return "contextualmenu.and.cursorarrow"
        case .scroll: return "arrow.up.arrow.down"
        case .drag: return "hand.draw"
        case .zoom: return "plus.magnifyingglass"
        }
    }

    func title(_ mode: PointerMode) -> String {
        switch self {
        case .move: return "Drag one finger to move the pointer"
        case .click: return mode == .trackpad ? "Tap anywhere to click" : "Tap something to click it"
        case .doubleClick: return "Tap twice quickly to double-click"
        case .rightClick: return mode == .trackpad ? "Tap with two fingers to right-click" : "Press and hold to right-click"
        case .scroll: return "Drag two fingers to scroll"
        case .drag: return mode == .trackpad ? "Tap, then quickly drag to move things" : "Drag one finger to move things"
        case .zoom: return mode == .trackpad ? "Pinch to zoom. The view follows the pointer" : "Pinch to zoom, then drag three fingers to look around"
        }
    }
}

struct TutorialView: View {
    let mode: PointerMode
    let onDone: () -> Void
    @State private var index = 0
    @State private var buttonHeld = false

    private var steps: [TutorialStep] { TutorialStep.steps(for: mode) }

    var body: some View {
        ZStack {
            PracticeSurface(mode: mode, onEvent: handle, onZoom: zoomed).ignoresSafeArea()
            VStack(spacing: 18) {
                Spacer()
                Image(systemName: index < steps.count ? steps[index].symbol : "checkmark.circle.fill")
                    .font(.system(size: 56)).foregroundStyle(.mint)
                Text(index < steps.count ? steps[index].title(mode) : "You're ready")
                    .font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                Text(index < steps.count ? "Practice \(index + 1) of \(steps.count). Try it here." : "Open this again from the ? button.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.75))
                Spacer()
            }
            .padding(.horizontal, 28)
            .allowsHitTesting(false)
            VStack {
                Spacer()
                Button(index < steps.count ? "Skip" : "Start") { finish() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .padding(.bottom, 28)
            }
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .accessibilityAction(named: "Skip") { finish() }
    }

    private func finish() {
        TutorialStep.markSeen(mode)
        onDone()
    }

    private func zoomed(_ scale: CGFloat) {
        guard index < steps.count, steps[index] == .zoom, scale > 1.2 else { return }
        withAnimation(.snappy) { index += 1 }
    }

    private func handle(_ event: InputEvent) {
        if case let .button(.left, down, _) = event { buttonHeld = down }
        guard index < steps.count else { return }
        let done: Bool
        switch (steps[index], event) {
        case (.move, .pointerDelta), (.move, .pointerMove): done = true
        case (.click, .button(.left, down: false, clickCount: _)): done = true
        case (.doubleClick, .button(.left, down: false, clickCount: 2)): done = true
        case (.rightClick, .button(.right, down: false, clickCount: _)): done = true
        case (.scroll, .scroll(_, _, phase: .changed)): done = true
        case (.drag, .pointerDelta), (.drag, .pointerMove): done = buttonHeld
        default: done = false
        }
        if done { withAnimation(.snappy) { index += 1 } }
    }
}

private struct PracticeSurface: UIViewRepresentable {
    let mode: PointerMode
    let onEvent: (InputEvent) -> Void
    let onZoom: (CGFloat) -> Void

    func makeUIView(context: Context) -> InputSurfaceView {
        let v = InputSurfaceView(renderer: VideoRenderer())
        v.mode = mode
        v.onEvent = onEvent
        v.onZoom = onZoom
        return v
    }
    func updateUIView(_ v: InputSurfaceView, context: Context) {
        v.mode = mode
        v.onEvent = onEvent
        v.onZoom = onZoom
    }
}
