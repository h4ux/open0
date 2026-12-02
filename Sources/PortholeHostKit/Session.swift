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

    private let injector = InputInjector()
    private let textFocus = TextFocus()
    private var streamer: ScreenStreamer?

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
               acceptsQuality: info.kind == .screen, hostsTerminal: TerminalShell.available)
    }

    private func takePushGrant(_ frame: Frame) {
        guard grantID == nil, let g = try? frame.decodeJSON(PushGrant.self), g.isValid else { return }
        grantLock.withLock { _grantID = g.id }
        onPushGrant?(g)
    }

    /// No screen capture and no input injection here, so neither permission is needed.
    private func runTerminal() async {
        guard let shell else { return }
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

    private func makeStreamer(_ display: SCDisplay, _ level: QualityLevel) -> ScreenStreamer {
        let s = ScreenStreamer(display: display, config: streamConfig.at(level))
        let channel = self.channel
        s.shouldEncode = { channel.pendingDroppable < 2 }
        s.onFormat = { format in channel.send(.videoFormat, format.encoded()) }
        s.onFrame = { frame in channel.send(.videoFrame, frame.encoded(), droppable: true, maxPending: .max) }
        streamer = s
        return s
    }

    private func runScreen() async {
        do {
            let display = try await ScreenStreamer.mainDisplay()
            injector.displayID = display.displayID
            let channel = self.channel, textFocus = self.textFocus
            textFocus.onChange = { channel.send(.textFocus, json: TextFocusState(typing: $0)) }
            injector.onClick = { textFocus.clicked(at: $0) }
            var level = QualityLevel.high
            let first = makeStreamer(display, level)
            channel.send(.authOK, json: authOK(displays: [first.displayInfo]))
            try await first.start()

            while true {
                let frame = try await nextFrame()
                switch frame.type {
                case .input:
                    if let event = try? frame.decodeJSON(InputEvent.self) { injector.handle(event) }
                case .pushGrant:
                    takePushGrant(frame)
                case .ping:
                    channel.pong(frame)
                case .requestKeyframe:
                    streamer?.requestKeyframe()
                case .quality:
                    guard let wanted = try? frame.decodeJSON(QualityRequest.self).level, wanted != level else { break }
                    await streamer?.stop()          // the old frames are all queued before the new format
                    do {
                        try await makeStreamer(display, wanted).start()
                        level = wanted
                    } catch {
                        hostLog("!! Could not change quality: \(error.localizedDescription)")
                        await streamer?.stop()
                        try await makeStreamer(display, level).start()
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
        textFocus.stop()
        injector.releaseEverything()
        await streamer?.stop()
    }
}
