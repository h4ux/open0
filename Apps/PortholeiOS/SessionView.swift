// SPDX-License-Identifier: Apache-2.0
// Full-screen session: the Mac's screen edge to edge, with a floating pill
// that expands into controls and collapses out of the way.

import GameController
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
    @State private var halfFolded = false
    @State private var upright = true
    @State private var spaceSize = CGSize.zero
    @State private var spaceInsets = EdgeInsets()
    /// Opened by a click on the Mac, so a click elsewhere closes it again.
    @State private var keyboardWasAutomatic = false
    static let autoKeyboardKey = "autoKeyboard", laptopKey = "laptopLayout", hingeKey = "hasHinge"
    @AppStorage(autoKeyboardKey) private var autoKeyboard = true
    @AppStorage(laptopKey) private var laptopAllowed = true
    @AppStorage(TrackpadLayout.key) private var showTrackpad = false
    @AppStorage(hingeKey) private var hasHinge = false

    /// Folded like a small laptop: the hinge runs across the screen.
    private var laptop: Bool { halfFolded && upright && laptopAllowed }

    /// Touch where there is room (iPad, open iPhone Duo), trackpad otherwise.
    /// Follows folding and resizing until the user picks a mode.
    private var pointerMode: PointerMode {
        if laptop { return .trackpad }
        if let chosen = model.chosenPointerMode { return chosen }
        return horizontalSizeClass == .regular && verticalSizeClass == .regular ? .direct : .trackpad
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            SurfaceRepresentable(model: model, mode: pointerMode, laptop: laptop, trackpad: padRect, onZoom: { zoom = $0 }) { surface = $0 }
                .ignoresSafeArea()

            overlayState
            if laptop {
                laptopDeck
            } else {
                controls.padding(.top, 8)
                if keyboardShown {
                    VStack { Spacer(); keyRow.padding(6).background(.ultraThinMaterial) }
                } else if trackpadOpen {
                    trackpadPanel
                } else if pointerMode == .trackpad, model.state == .connected {
                    VStack { Spacer(); clickBar.padding(.bottom, 12) }
                }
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
        .onGeometryChange(for: Bool.self) { $0.size.height > $0.size.width } action: { upright = $0 }
        .background {
            GeometryReader { g in
                Color.clear
                    .onChange(of: g.size, initial: true) { measure(g) }
                    .onChange(of: g.safeAreaInsets) { measure(g) }
            }
        }
        .onHalfFold { half in
            halfFolded = half == true
            if half != nil { hasHinge = true }
        }
        .onChange(of: model.typing.count) { typingChanged(model.typing.on) }
        .onChange(of: laptop) { _, on in if on, keyboardShown { setKeyboard(false) } }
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

    private var trackpadOpen: Bool {
        showTrackpad && !laptop && !keyboardShown && !showTutorial && model.state == .connected
    }

    private var padRect: CGRect? {
        guard trackpadOpen, spaceSize.width > 0 else { return nil }
        return TrackpadLayout.pad(panelRect)
    }

    private var panelRect: CGRect {
        TrackpadLayout.panel(in: spaceSize, bottomInset: spaceInsets.bottom, trailingInset: spaceInsets.trailing)
    }

    private var trackpadPanel: some View {
        let panel = panelRect
        return VStack(spacing: 6) {
            // Only drawn: touches pass through to the session surface.
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.1))
                .strokeBorder(Color.white.opacity(0.3))
                .frame(height: max(panel.height - TrackpadLayout.buttons, 0))
                .allowsHitTesting(false)
            HStack(spacing: 6) {
                PadButton(name: "Click") { surface?.holdButton(.left, down: $0) } tap: { surface?.buttonClick(.left) }
                PadButton(name: "Right-click") { surface?.holdButton(.right, down: $0) } tap: { surface?.buttonClick(.right) }
            }
            .frame(height: TrackpadLayout.buttons - 6)
        }
        .frame(width: panel.width, height: panel.height)
        .background {
            // Over the picture it must stay visible on light windows.
            if !TrackpadLayout.docked(in: spaceSize) {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.ultraThinMaterial).padding(-6).allowsHitTesting(false)
            }
        }
        .position(x: panel.midX, y: panel.midY)
        .ignoresSafeArea()
        .foregroundStyle(.white)
    }

    private var laptopDeck: some View {
        GeometryReader { g in
            VStack(spacing: 6) {
                controls
                if keyboardShown {
                    keyRow.padding(6)
                } else if model.state == .connected {
                    LaptopDeck(held: held, tap: { key in
                        surface?.tapKey(key)
                        surface?.releaseModifiers()     // for one key, as on the iPhone's own keyboard
                        held.removeAll()
                    }, toggle: toggleHeld)
                    // Only drawn: touches pass through to the session surface.
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .strokeBorder(Color.white.opacity(0.14))
                        .frame(maxWidth: 360)
                        .padding(.vertical, 8)
                        .padding(.bottom, g.safeAreaInsets.bottom)
                        .allowsHitTesting(false)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 6)
            .frame(maxWidth: .infinity)
            .frame(height: (g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom) / 2, alignment: .top)
            .offset(y: (g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom) / 2 - g.safeAreaInsets.top)
        }
        .ignoresSafeArea(.keyboard)
        .foregroundStyle(.white)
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
            UnlockBanner(model: model) { _ = surface?.becomeFirstResponder() }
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
                if !laptop { Picker("Pointer", selection: Binding(get: { pointerMode }, set: { model.chosenPointerMode = $0 })) {
                    Image(systemName: "rectangle.and.hand.point.up.left").tag(PointerMode.trackpad)
                    Image(systemName: "hand.tap").tag(PointerMode.direct)
                }
                .pickerStyle(.segmented)
                .frame(width: 96) }
                round("keyboard", active: keyboardShown) { toggleKeyboard() }
                if !laptop {
                    round("computermouse", active: showTrackpad) {
                        if keyboardShown { keyboardWasAutomatic = false; setKeyboard(false); showTrackpad = true } else { showTrackpad.toggle() }
                    }
                    .accessibilityLabel(showTrackpad ? "Hide trackpad" : "Show trackpad")
                }
                round("questionmark") { surface?.releaseModifiers(); held.removeAll(); showTutorial = true }
                Spacer(minLength: 0)
                round("chevron.up") { expanded = false }
                round("xmark", tint: .red) { close() }
            }
            if !keyboardShown, !laptop, !held.isEmpty {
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
            toggleHeld(usage)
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

    private func measure(_ g: GeometryProxy) {
        let s = g.safeAreaInsets
        spaceInsets = s
        spaceSize = CGSize(width: g.size.width + s.leading + s.trailing, height: g.size.height + s.top + s.bottom)
    }

    private func toggleHeld(_ usage: UInt16) {
        if surface?.toggleModifier(usage) == true { held.insert(usage) } else { held.remove(usage) }
    }

    private func toggleKeyboard() {
        keyboardWasAutomatic = false
        setKeyboard(!keyboardShown)
    }

    private func setKeyboard(_ shown: Bool) {
        guard let surface else { return }
        keyboardShown = shown
        surface.softKeyboardVisible = shown
        if !surface.isFirstResponder { _ = surface.becomeFirstResponder() }
    }

    private func typingChanged(_ typing: Bool) {
        guard autoKeyboard, !laptop, !showTutorial, GCKeyboard.coalesced == nil else { return }
        if typing, !keyboardShown {
            setKeyboard(true)
            keyboardWasAutomatic = true
        } else if !typing, keyboardShown, keyboardWasAutomatic {
            setKeyboard(false)
        }
    }

    private func close() {
        surface?.releaseModifiers()
        held.removeAll()
        model.stop()
        dismiss()
    }
}

/// Held down while touched, so another finger can drag with it.
private struct PadButton: View {
    let name: String
    let press: (Bool) -> Void
    let tap: () -> Void
    @GestureState private var touching = false
    @State private var down = false

    var body: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(Color.white.opacity(down ? 0.4 : 0.16))
            .overlay { Text(name).font(.callout.weight(.semibold)) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($touching) { _, on, _ in on = true })
            .onChange(of: touching) { _, on in set(on) }
            .onDisappear { set(false) }
            .accessibilityLabel(name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap() }
    }

    private func set(_ on: Bool) {
        guard on != down else { return }
        down = on
        press(on)
    }
}

struct SurfaceRepresentable: UIViewRepresentable {
    @ObservedObject var model: SessionModel
    let mode: PointerMode
    var laptop = false
    var trackpad: CGRect?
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
        view.laptop = laptop
        view.trackpad = trackpad
        view.mode = mode
    }
}
