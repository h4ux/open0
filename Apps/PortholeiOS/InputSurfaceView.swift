// SPDX-License-Identifier: Apache-2.0
// The video view plus everything that turns touches, Pencil, trackpad/mouse and
// keyboards into InputEvents for the Mac.
//
//  Trackpad mode (iPhone default)          Touch mode (iPad default)
//  1-finger drag  move cursor              1-finger drag  drag (click-and-hold)
//  tap            click                    tap            click where you tap
//  2-finger tap   right-click              long press     right-click
//  2-finger drag  scroll                   2-finger drag  scroll
//  tap, then drag drag                     Pencil/pointer hover moves the cursor
//
//  Hardware keyboards send physical keys (HID usages); the soft keyboard sends text.

import AVFoundation
import PortholeCore
import UIKit

final class InputSurfaceView: UIView, UIKeyInput, UIGestureRecognizerDelegate {
    var onEvent: ((InputEvent) -> Void)?
    var mode: PointerMode = .trackpad {
        didSet {
            // Folding mid-drag changes the mode; never leave the Mac's button held.
            guard mode != oldValue, dragging else { return }
            endDrag()
        }
    }
    private var dragging = false
    let renderer: VideoRenderer

    // Click tracking for double/triple clicks.
    private var lastClickTime: TimeInterval = 0
    private var lastClickPoint: CGPoint = .zero
    private var clickCount = 1
    private var lastPan: CGPoint = .zero
    private var lastScroll: CGPoint = .zero
    private var tapThenDrag = false
    private var lastTapTime: TimeInterval = 0
    private var heldModifiers: Set<UInt16> = []
    private var lastTouchType: UITouch.TouchType = .direct

    init(renderer: VideoRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        backgroundColor = .black
        layer.addSublayer(renderer.layer)
        isMultipleTouchEnabled = true
        setUpGestures()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.layer.frame = bounds
        CATransaction.commit()
    }

    /// The rectangle the (aspect-fit) video occupies inside this view.
    private var videoRect: CGRect {
        let size = renderer.videoSize
        guard size.width > 0, size.height > 0 else { return bounds }
        return AVMakeRect(aspectRatio: size, insideRect: bounds)
    }

    private func normalized(_ p: CGPoint) -> (Double, Double) {
        let r = videoRect
        let x = min(max((p.x - r.minX) / r.width, 0), 1)
        let y = min(max((p.y - r.minY) / r.height, 0), 1)
        return (Double(x), Double(y))
    }

    /// Converts view points to Mac points for relative motion.
    private var trackpadGain: Double {
        let r = videoRect
        guard renderer.videoSize.width > 0 else { return 1.5 }
        // Mac points ≈ pixels / 2 on Retina; scale so a swipe across the phone
        // covers roughly the whole Mac screen width.
        let macPoints = renderer.videoSize.width / 2
        return max(1.0, Double(macPoints / r.width)) * 1.2
    }

    // MARK: Gestures

    private func setUpGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        tap.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber,
                                 UITouch.TouchType.pencil.rawValue as NSNumber,
                                 UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        tap.delegate = self
        addGestureRecognizer(tap)

        let secondaryClick = UITapGestureRecognizer(target: self, action: #selector(onSecondaryClick(_:)))
        secondaryClick.buttonMaskRequired = .secondary
        // The button mask doesn't apply to fingers, so without this it can take plain taps.
        secondaryClick.allowedTouchTypes = [UITouch.TouchType.indirectPointer.rawValue as NSNumber]
        addGestureRecognizer(secondaryClick)

        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(onTwoFingerTap(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        addGestureRecognizer(twoFingerTap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        longPress.minimumPressDuration = 0.5
        longPress.delegate = self
        addGestureRecognizer(longPress)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)

        let scroll = UIPanGestureRecognizer(target: self, action: #selector(onScroll(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2
        scroll.allowedScrollTypesMask = .all          // trackpad / mouse wheel too
        addGestureRecognizer(scroll)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(onHover(_:)))
        addGestureRecognizer(hover)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        // Pencil and trackpad/mouse taps are absolute in both modes.
        if mode == .direct || lastTouchType == .pencil || lastTouchType == .indirectPointer {
            let (x, y) = normalized(p)
            onEvent?(.pointerMove(x: x, y: y))
        }
        click(.left, at: p)
        lastTapTime = CACurrentMediaTime()
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        lastTouchType = touch.type
        return true
    }

    @objc private func onSecondaryClick(_ g: UITapGestureRecognizer) {
        let (x, y) = normalized(g.location(in: self))
        onEvent?(.pointerMove(x: x, y: y))
        click(.right, at: g.location(in: self))
    }

    @objc private func onTwoFingerTap(_ g: UITapGestureRecognizer) {
        if mode == .direct {
            let (x, y) = normalized(g.location(in: self))
            onEvent?(.pointerMove(x: x, y: y))
        }
        click(.right, at: g.location(in: self))
    }

    @objc private func onLongPress(_ g: UILongPressGestureRecognizer) {
        guard mode == .direct, g.state == .began else { return }
        let (x, y) = normalized(g.location(in: self))
        onEvent?(.pointerMove(x: x, y: y))
        click(.right, at: g.location(in: self))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    /// For on-screen buttons: clicks where the Mac's pointer is.
    func buttonClick(_ button: MouseButton, count: Int = 1) {
        for n in 1...max(1, count) {
            onEvent?(.button(button, down: true, clickCount: n))
            onEvent?(.button(button, down: false, clickCount: n))
        }
        lastClickTime = 0
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func click(_ button: MouseButton, at p: CGPoint) {
        let now = CACurrentMediaTime()
        if now - lastClickTime < 0.45, hypot(p.x - lastClickPoint.x, p.y - lastClickPoint.y) < 30 {
            clickCount = min(clickCount + 1, 3)
        } else {
            clickCount = 1
        }
        lastClickTime = now
        lastClickPoint = p
        onEvent?(.button(button, down: true, clickCount: clickCount))
        onEvent?(.button(button, down: false, clickCount: clickCount))
        if mode == .trackpad { UISelectionFeedbackGenerator().selectionChanged() }
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        let p = g.location(in: self)
        switch mode {
        case .direct:
            let (x, y) = normalized(p)
            switch g.state {
            case .began:
                // Start the drag where the finger first touched.
                let start = CGPoint(x: p.x - g.translation(in: self).x, y: p.y - g.translation(in: self).y)
                let (sx, sy) = normalized(start)
                onEvent?(.pointerMove(x: sx, y: sy))
                beginDrag()
                onEvent?(.pointerMove(x: x, y: y))
            case .changed:
                onEvent?(.pointerMove(x: x, y: y))
            default:
                onEvent?(.pointerMove(x: x, y: y))
                endDrag()
            }
        case .trackpad:
            let t = g.translation(in: self)
            switch g.state {
            case .began:
                lastPan = .zero
                // Tap, then drag within 0.35 s = click-and-drag (like a Mac trackpad).
                tapThenDrag = CACurrentMediaTime() - lastTapTime < 0.35
                if tapThenDrag { beginDrag() }
                fallthrough
            case .changed:
                let d = CGPoint(x: t.x - lastPan.x, y: t.y - lastPan.y)
                lastPan = t
                let gain = trackpadGain
                onEvent?(.pointerDelta(dx: Double(d.x) * gain, dy: Double(d.y) * gain))
            default:
                endDrag()
                tapThenDrag = false
            }
        }
    }

    private func beginDrag() {
        dragging = true
        onEvent?(.button(.left, down: true, clickCount: 1))
    }

    private func endDrag() {
        guard dragging else { return }
        dragging = false
        onEvent?(.button(.left, down: false, clickCount: 1))
    }

    @objc private func onScroll(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        switch g.state {
        case .began:
            lastScroll = .zero
            if mode == .direct {
                let (x, y) = normalized(g.location(in: self))
                onEvent?(.pointerMove(x: x, y: y))
            }
            onEvent?(.scroll(dx: 0, dy: 0, phase: .began))
        case .changed:
            let d = CGPoint(x: t.x - lastScroll.x, y: t.y - lastScroll.y)
            lastScroll = t
            onEvent?(.scroll(dx: Double(d.x), dy: Double(d.y), phase: .changed))
        default:
            onEvent?(.scroll(dx: 0, dy: 0, phase: .ended))
        }
    }

    @objc private func onHover(_ g: UIHoverGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        let (x, y) = normalized(g.location(in: self))
        onEvent?(.pointerMove(x: x, y: y))
    }

    // MARK: Keyboard

    override var canBecomeFirstResponder: Bool { true }

    /// We stay first responder all session (to receive hardware keys); an empty
    /// inputView hides the soft keyboard until the user asks for it.
    private let noKeyboard = UIView(frame: .zero)
    var softKeyboardVisible = false {
        didSet { reloadInputViews() }
    }
    override var inputView: UIView? { softKeyboardVisible ? nil : noKeyboard }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            if let key = press.key {
                onEvent?(.key(hidUsage: UInt16(key.keyCode.rawValue), down: true))
                handled = true
            }
        }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            if let key = press.key {
                onEvent?(.key(hidUsage: UInt16(key.keyCode.rawValue), down: false))
                handled = true
            }
        }
        if !handled { super.pressesEnded(presses, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        pressesEnded(presses, with: event)
    }

    // Soft keyboard (UIKeyInput)
    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var keyboardType: UIKeyboardType = .asciiCapable

    func insertText(_ text: String) {
        if text == "\n" {
            tapKey(KeyMap.HID.returnKey)
        } else if !heldModifiers.isEmpty, text.count == 1, let usage = Self.hidUsage(for: Character(text.lowercased())) {
            // A toolbar modifier is held (e.g. ⌘): send a real key so shortcuts work.
            tapKey(usage)
        } else {
            onEvent?(.text(text))
        }
    }

    func deleteBackward() {
        tapKey(KeyMap.HID.backspace)
    }

    func tapKey(_ usage: UInt16) {
        onEvent?(.key(hidUsage: usage, down: true))
        onEvent?(.key(hidUsage: usage, down: false))
    }

    /// Toolbar modifiers toggle: first tap holds, second tap releases.
    func toggleModifier(_ usage: UInt16) -> Bool {
        if heldModifiers.contains(usage) {
            heldModifiers.remove(usage)
            onEvent?(.key(hidUsage: usage, down: false))
            return false
        }
        heldModifiers.insert(usage)
        onEvent?(.key(hidUsage: usage, down: true))
        return true
    }

    func releaseModifiers() {
        for m in heldModifiers { onEvent?(.key(hidUsage: m, down: false)) }
        heldModifiers.removeAll()
    }

    static func hidUsage(for c: Character) -> UInt16? {
        if let a = c.asciiValue {
            if a >= 97 && a <= 122 { return UInt16(a - 97) + 0x04 }     // a–z
            if a >= 49 && a <= 57 { return UInt16(a - 49) + 0x1E }      // 1–9
            if a == 48 { return 0x27 }                                  // 0
        }
        switch c {
        case " ": return 0x2C
        case "-": return 0x2D
        case "=": return 0x2E
        case "[": return 0x2F
        case "]": return 0x30
        case "\\": return 0x31
        case ";": return 0x33
        case "'": return 0x34
        case "`": return 0x35
        case ",": return 0x36
        case ".": return 0x37
        case "/": return 0x38
        default: return nil
        }
    }
}
