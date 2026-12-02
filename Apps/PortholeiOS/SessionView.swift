// SPDX-License-Identifier: Apache-2.0
// Full-screen session: the Mac's screen edge to edge, with a floating pill
// that expands into controls and collapses out of the way.

import PortholeCore
import SwiftUI

struct SessionView: View {
    @StateObject var model: SessionModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var surface: InputSurfaceView?
    @State private var expanded = true
    @State private var keyboardShown = false
    @State private var held: Set<UInt16> = []
    @State private var showTutorial = false
    @State private var zoom: CGFloat = 1

    /// Touch where there is room (iPad, open iPhone Duo), trackpad otherwise.
    /// Follows folding and resizing until the user picks a mode.
    private var pointerMode: PointerMode {
        if let chosen = model.chosenPointerMode { return chosen }
        return horizontalSizeClass == .regular && verticalSizeClass == .regular ? .direct : .trackpad
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            SurfaceRepresentable(model: model, mode: pointerMode, onZoom: { zoom = $0 }) { surface = $0 }
                .ignoresSafeArea()

            overlayState
            controls.padding(.top, 8)
            if pointerMode == .trackpad, model.state == .connected, !keyboardShown {
                VStack { Spacer(); clickBar.padding(.bottom, 12) }
            }
            if showTutorial {
                TutorialView(mode: pointerMode) {
                    showTutorial = false
                    _ = surface?.becomeFirstResponder()
                }
                .id(pointerMode)
            }
        }
        .onChange(of: model.state) { _, state in
            if state == .connected, !TutorialStep.seen(pointerMode) { showTutorial = true }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .task {
            // Collapse the controls a few seconds after connecting.
            try? await Task.sleep(for: .seconds(4))
            withAnimation(.snappy) { expanded = false }
        }
    }

    private var clickBar: some View {
        HStack(spacing: 8) {
            clickButton("Click") { surface?.buttonClick(.left) }
            clickButton("Double") { surface?.buttonClick(.left, count: 2) }
            clickButton("Right") { surface?.buttonClick(.right) }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .foregroundStyle(.white)
    }

    private func clickButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.callout.weight(.semibold))
                .frame(minWidth: 84, minHeight: 44)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label == "Click" ? "Click" : "\(label)-click")
    }

    // MARK: Connecting / ended

    @ViewBuilder
    private var overlayState: some View {
        switch model.state {
        case .connecting:
            VStack(spacing: 14) {
                ProgressView().controlSize(.large).tint(.white)
                Text("Connecting to \(model.host.name)…").foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ended(let reason):
            VStack(spacing: 14) {
                Image(systemName: "bolt.horizontal.circle").font(.system(size: 44)).foregroundStyle(.white.opacity(0.7))
                Text(reason).foregroundStyle(.white).multilineTextAlignment(.center).frame(maxWidth: 320)
                HStack(spacing: 12) {
                    if model.canRetry { Button("Reconnect") { model.start() }.buttonStyle(.borderedProminent) }
                    Button("Close") { close() }.buttonStyle(.bordered).tint(.white)
                }
            }
            .padding(24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .connected:
            EmptyView()
        }
    }

    // MARK: Floating controls

    private var controls: some View {
        VStack(spacing: 8) {
            if expanded {
                expandedBar
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else {
                HStack(spacing: 8) {
                    collapsedPill
                    if zoom > 1 { zoomButton }
                }
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
            QualitySuggestion(model: model)
        }
        .animation(.snappy, value: model.suggestion)
        .animation(.snappy, value: expanded)
    }

    private var collapsedPill: some View {
        Button { expanded = true } label: {
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                if let ms = model.latencyMs { Text("\(ms) ms").monospacedDigit() }
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    /// Zooms in, or back out to the whole screen.
    private var zoomButton: some View {
        Button { surface?.setZoom(zoom > 1 ? 1 : 2.5) } label: {
            HStack(spacing: 5) {
                Image(systemName: zoom > 1 ? "minus.magnifyingglass" : "plus.magnifyingglass")
                Text(zoom > 1 ? "\(Double(zoom).formatted(.number.precision(.fractionLength(1))))×" : "Zoom").monospacedDigit()
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .disabled(model.state != .connected)
        .accessibilityLabel(zoom > 1 ? "Show whole screen" : "Zoom in")
    }

    private var expandedBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(model.host.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Circle().fill(statusColor).frame(width: 6, height: 6)
                Text(hudText).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                zoomButton
            }
            HStack(spacing: 10) {
                if model.canChangeQuality {
                    Menu { QualityMenuItems(model: model) } label: {
                        Image(systemName: "gauge.with.dots.needle.50percent")
                            .font(.callout.weight(.semibold))
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .accessibilityLabel("Quality")
                }
                Picker("Pointer", selection: Binding(get: { pointerMode }, set: { model.chosenPointerMode = $0 })) {
                    Image(systemName: "rectangle.and.hand.point.up.left").tag(PointerMode.trackpad)
                    Image(systemName: "hand.tap").tag(PointerMode.direct)
                }
                .pickerStyle(.segmented)
                .frame(width: 96)
                round("keyboard", active: keyboardShown) { toggleKeyboard() }
                round("questionmark") { surface?.releaseModifiers(); held.removeAll(); showTutorial = true }
                Spacer(minLength: 0)
                round("chevron.up") { expanded = false }
                round("xmark", tint: .red) { close() }
            }
            if keyboardShown || !held.isEmpty {
                keyRow.transition(.opacity)
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .frame(maxWidth: 560)
        .padding(.horizontal, 12)
        .foregroundStyle(.white)
    }

    private var keyRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                modifier("⌃", KeyMap.HID.leftControl)
                modifier("⌥", KeyMap.HID.leftOption)
                modifier("⇧", KeyMap.HID.leftShift)
                modifier("⌘", KeyMap.HID.leftCommand)
                key("esc") { surface?.tapKey(KeyMap.HID.escape) }
                key("tab") { surface?.tapKey(KeyMap.HID.tab) }
                key("←") { surface?.tapKey(KeyMap.HID.left) }
                key("↓") { surface?.tapKey(KeyMap.HID.down) }
                key("↑") { surface?.tapKey(KeyMap.HID.up) }
                key("→") { surface?.tapKey(KeyMap.HID.right) }
            }
        }
    }

    private var statusColor: Color {
        switch model.state {
        case .connected:
            if let ms = model.latencyMs, ms > 120 { return .orange }
            return .green
        case .connecting: return .yellow
        case .ended: return .red
        }
    }

    private var hudText: String {
        model.summary
    }

    // MARK: Buttons

    private func round(_ symbol: String, active: Bool = false, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .frame(width: 34, height: 34)
                .background(active ? Color.accentColor : Color.white.opacity(0.12), in: Circle())
                .foregroundStyle(active ? .white : tint)
        }
        .buttonStyle(.plain)
    }

    private func modifier(_ label: String, _ usage: UInt16) -> some View {
        Button {
            if surface?.toggleModifier(usage) == true { held.insert(usage) } else { held.remove(usage) }
        } label: {
            Text(label).font(.callout.weight(.bold))
                .frame(minWidth: 40, minHeight: 32)
                .background(held.contains(usage) ? Color.accentColor : Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func key(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.callout.weight(.medium))
                .frame(minWidth: 40, minHeight: 32)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func toggleKeyboard() {
        guard let surface else { return }
        keyboardShown.toggle()
        surface.softKeyboardVisible = keyboardShown
        if !surface.isFirstResponder { _ = surface.becomeFirstResponder() }
    }

    private func close() {
        surface?.releaseModifiers()
        held.removeAll()
        model.stop()
        dismiss()
    }
}

struct SurfaceRepresentable: UIViewRepresentable {
    @ObservedObject var model: SessionModel
    let mode: PointerMode
    let onZoom: (CGFloat) -> Void
    let onCreate: (InputSurfaceView) -> Void

    func makeUIView(context: Context) -> InputSurfaceView {
        let view = InputSurfaceView(renderer: model.renderer)
        let m = model
        view.onEvent = { event in m.send(event) }
        view.mode = mode
        view.onZoom = onZoom
        DispatchQueue.main.async {
            onCreate(view)
            // Stay first responder for hardware keys; the soft keyboard stays
            // hidden until the keyboard button is tapped.
            _ = view.becomeFirstResponder()
        }
        return view
    }

    func updateUIView(_ view: InputSurfaceView, context: Context) {
        view.mode = mode
    }
}
