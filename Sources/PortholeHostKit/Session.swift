// SPDX-License-Identifier: Apache-2.0
// One authenticated client: stream the screen out, apply input coming in.

import Foundation
import PortholeCore
import ScreenCaptureKit

public struct SessionInfo: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public var peerName: String          // "You · iPhone" or the paired device name
    public var via: ConnectionMode
    public var deviceID: String?         // Tailcat-paired device, if any
    public var kind: SessionKind = .screen
    public var startedAt = Date()
}

final class Session: @unchecked Sendable {
    let channel: MessageChannel
    let info: SessionInfo
    let hostID: String
    let hostName: String
    let streamConfig: ScreenStreamer.Config
    let autoRevokeDays: Int?
    /// Set before `run()` for a terminal session.
    var shell: TerminalShell?
    var terminalSize = TerminalSize(cols: 80, rows: 24)

    /// Set before `run()`. Called for a grant the peer sends, at most once per session.
    var onPushGrant: ((PushGrant) -> Void)?
    /// Set before `run()`. Keys shared with devices that saved this Mac's password.
    var onUnlockKey: ((UnlockKey) -> Bool)?
    var unlockKey: ((String) -> UnlockKey?)?
    private let nonce = SessionAuth.randomBytes(32)
    private var unlockUsed = false
    private let grantLock = NSLock()
    private var _grantID: String?
    var grantID: String? { grantLock.lock(); defer { grantLock.unlock() }; return _grantID }

    /// Clients ping every second, so a quiet one is gone.
    static let silenceLimit: TimeInterval = 20
    private let heardLock = NSLock()
    private var lastHeard = Date()
    private var stopped = false

    private func nextFrame() async throws -> Frame {
        let frame = try await channel.nextFrame()
        // After Disconnect nothing more is applied, even what already arrived.
        if heardLock.withLock({ lastHeard = Date(); return stopped }) { throw WireError.closed }
        return frame
    }

    private var level = QualityLevel.high
    private let injector = InputInjector()
    private let textFocus = TextFocus()
    private var streamer: ScreenStreamer?
    private let (restarts, restartSignal) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    /// Serializes starting and stopping capture: quality changes and restarts can meet.
    private let turn = AsyncTurn()

    init(channel: MessageChannel, info: SessionInfo, hostID: String, hostName: String, streamConfig: ScreenStreamer.Config,
         autoRevokeDays: Int? = nil) {
        self.channel = channel
        self.info = info
        self.hostID = hostID
        self.hostName = hostName
        self.streamConfig = streamConfig
        self.autoRevokeDays = autoRevokeDays
    }

    func stop() {
        heardLock.withLock { stopped = true }
        channel.close()
    }

    func run() async {
        hostLog("▶︎ \(info.kind.rawValue) session started: \(info.peerName) via \(info.via.rawValue)")
        heardLock.withLock { lastHeard = Date() }
        let watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled else { return }
                if Date().timeIntervalSince(self.heardLock.withLock({ self.lastHeard })) > Self.silenceLimit {
                    hostLog("!! No sign of \(self.info.peerName); ending the session")
                    self.channel.close()
                    return
                }
            }
        }
        defer { watchdog.cancel() }
        if info.kind == .terminal {
            await runTerminal()
        } else {
            await runScreen()
        }
        channel.close()
        hostLog("■ Session ended: \(info.peerName) after \(Int(Date().timeIntervalSince(info.startedAt)))s")
    }

    private func authOK(displays: [DisplayInfo]) -> AuthOK {
        AuthOK(hostID: hostID, hostName: hostName, via: info.via, peerDescription: info.peerName, displays: displays,
               autoRevokeDays: autoRevokeDays, acceptsPush: PushSender.available, kind: info.kind,
               acceptsQuality: info.kind == .screen, hostsTerminal: TerminalShell.available, acceptsUnlock: info.kind == .screen)
    }

    private func takePushGrant(_ frame: Frame) {
        guard grantID == nil, let g = try? frame.decodeJSON(PushGrant.self), g.isValid else { return }
        grantLock.withLock { _grantID = g.id }
        onPushGrant?(g)
    }

    /// No screen capture and no input injection here, so neither permission is needed.
    private func runTerminal() async {
        guard let shell else { return }
        let awake = AwakeHold(display: false, reason: "Porthole: a device has a terminal open")
        defer { withExtendedLifetime(awake) {} }
        channel.send(.authOK, json: authOK(displays: []))
        shell.attach(channel, size: terminalSize)
        defer { shell.detach(channel) }
        do {
            while true {
                let frame = try await nextFrame()
                switch frame.type {
                case .terminalData: shell.write(frame.payload)
                case .terminalResize:
                    if let s = try? frame.decodeJSON(TerminalSize.self) { shell.resize(s) }
                case .pushGrant: takePushGrant(frame)
                case .ping: channel.pong(frame)
                default: break
                }
            }
        } catch WireError.closed {
            // normal disconnect
        } catch {
            hostLog("!! Session error: \(error)")
        }
    }

    private func watchLock() -> Task<Void, Never> {
        Task { [channel, nonce] in
            var last: Bool?
            while !Task.isCancelled {
                let locked = LockScreen.isLocked
                if locked != last { channel.send(.lockState, json: LockState(locked: locked, nonce: nonce)) }
                last = locked
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func takeUnlock(_ frame: Frame) {
        let channel = self.channel, name = info.peerName
        let reply: @Sendable (UnlockResult.Outcome) -> Void = { outcome in
            hostLog("Saved password from \(name): \(outcome.rawValue)")
            channel.send(.unlockResult, json: UnlockResult(outcome))
        }
        guard !unlockUsed, let r = try? frame.decodeJSON(UnlockRequest.self) else { return reply(.refused) }
        unlockUsed = true                               // a wrong one can't be tried over and over
        guard let key = unlockKey?(r.id), let password = UnlockSeal.open(r.sealed, key: key, nonce: nonce, hostID: hostID) else {
            return reply(.unknownKey)
        }
        injector.unlock(password, done: reply)
    }

    private func makeStreamer(_ display: SCDisplay, _ level: QualityLevel) -> ScreenStreamer {
        let s = ScreenStreamer(display: display, config: streamConfig.at(level))
        let channel = self.channel
        s.shouldEncode = { channel.pendingDroppable < 2 }
        // Not for a stream that has already been replaced.
        s.onStopped = { [weak self, weak s] in if let self, let s, self.streamer === s { self.restartSignal.yield() } }
        s.onFormat = { format in channel.send(.videoFormat, format.encoded()) }
        s.onFrame = { frame in channel.send(.videoFrame, frame.encoded(), droppable: true, maxPending: .max) }
        streamer = s
        return s
    }

    private func runScreen() async {
        // A display that is off gives a black picture, and the lock screen turns it off quickly.
        let awake = AwakeHold(display: true, reason: "Porthole: a device is viewing this Mac")
        defer { withExtendedLifetime(awake) {} }
        var restarter: Task<Void, Never>?
        var lockWatch: Task<Void, Never>?
        defer { restarter?.cancel(); lockWatch?.cancel() }
        do {
            let display = try await ScreenStreamer.awakeDisplay()
            injector.displayID = display.displayID
            let channel = self.channel, textFocus = self.textFocus
            textFocus.onChange = { channel.send(.textFocus, json: TextFocusState(typing: $0)) }
            injector.onClick = { textFocus.clicked(at: $0) }
            let first = makeStreamer(display, level)
            channel.send(.authOK, json: authOK(displays: [first.displayInfo]))
            try await first.start()
            lockWatch = watchLock()
            restarter = Task { [weak self] in
                guard let restarts = self?.restarts else { return }
                for await _ in restarts {
                    guard let self, !Task.isCancelled else { return }
                    await self.restartCapture()
                }
            }

            while true {
                let frame = try await nextFrame()
                switch frame.type {
                case .input:
                    if let event = try? frame.decodeJSON(InputEvent.self) { injector.handle(event) }
                case .pushGrant:
                    takePushGrant(frame)
                case .unlockKey:
                    if let k = try? frame.decodeJSON(UnlockKey.self), onUnlockKey?(k) == true {
                        channel.send(.unlockReady, json: UnlockReady(id: k.id))
                    }
                case .unlock:
                    takeUnlock(frame)
                case .ping:
                    channel.pong(frame)
                case .requestKeyframe:
                    streamer?.requestKeyframe()
                case .quality:
                    guard let wanted = try? frame.decodeJSON(QualityRequest.self).level, wanted != level else { break }
                    await turn.take {
                        let before = level
                        level = wanted
                        await streamer?.stop()          // the old frames are all queued before the new format
                        do {
                            try await makeStreamer(try await ScreenStreamer.awakeDisplay(), wanted).start()
                        } catch {
                            hostLog("!! Could not change quality: \(error.localizedDescription)")
                            level = before
                            restartSignal.yield()
                        }
                    }
                default:
                    break
                }
            }
        } catch WireError.closed {
            // normal disconnect
        } catch {
            hostLog("!! Session error: \(error)")
            if !(error is WireError) {
                channel.send(.refused, json: Refused(reason: "Host error: \(error.localizedDescription)"))
            }
        }
        restarter?.cancel()
        restartSignal.finish()
        textFocus.stop()
        injector.releaseEverything()
        await turn.take { await streamer?.stop() }
    }

    /// Capture ended by itself: bring it back, or say why it can't.
    private func restartCapture() async {
        await turn.take {
            guard !heardLock.withLock({ stopped }) else { return }
            await streamer?.stop()
            for wait in [0.3, 1, 3] {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, !heardLock.withLock({ stopped }) else { return }
                do {
                    let display = try await ScreenStreamer.awakeDisplay()
                    injector.displayID = display.displayID
                    try await makeStreamer(display, level).start()
                    return
                } catch {
                    hostLog("!! Could not restart capture: \(error.localizedDescription)")
                    await streamer?.stop()
                }
            }
            channel.send(.refused, json: Refused(reason: "The Mac's screen can't be captured any more."))
            channel.close()
        }
    }

}

/// One at a time, in order.
actor AsyncTurn {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func take(_ work: () async -> Void) async {
        if busy { await withCheckedContinuation { waiting.append($0) } } else { busy = true }
        await work()
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }
}
