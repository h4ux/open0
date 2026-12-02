// SPDX-License-Identifier: Apache-2.0
// One live session: connect, receive video, send input, measure latency/path.

import Foundation
import PortholeCore
#if os(iOS)
import UIKit
#endif

enum PointerMode: String, CaseIterable, Identifiable {
    case trackpad = "Trackpad"
    case direct = "Touch"
    var id: String { rawValue }
}

enum TerminalEvent {
    case reset              // a new connection: start from an empty screen
    case replay(Data)       // past output: show it, but don't answer queries in it
    case output(Data)
}

@MainActor
final class SessionModel: ObservableObject {
    enum State: Equatable {
        case connecting
        case connected
        case ended(String)
    }

    @Published var state: State = .connecting
    @Published var route = ""
    @Published var path = ""
    @Published var latencyMs: Int?
    @Published var fps = 0
    /// Connected, but the shell has printed nothing: the Mac may be showing a permission question.
    @Published private(set) var terminalQuiet = false
    private var sawOutput = false
    /// Set once the user picks a mode; nil follows the space available.
    @Published var chosenPointerMode: PointerMode?
    @Published var showHUD = true
    @Published private(set) var quality = QualityLevel.high
    @Published private(set) var suggestion: QualityLevel?
    /// False on Macs whose Porthole can't change quality.
    @Published private(set) var canChangeQuality = false
    /// False when trying again can't help.
    @Published private(set) var canRetry = true
    private var advisor = QualityAdvisor()
    static let suggestKey = "suggestQuality"

    let host: PairedHost
    let kind: SessionKind
    /// The terminal view. Output waits here until it is set.
    var onTerminal: ((TerminalEvent) -> Void)? {
        didSet {
            guard let onTerminal else { return }
            waiting.forEach(onTerminal)
            waiting.removeAll()
        }
    }
    /// The Mac says the last click landed in something to type in, or didn't.
    @Published private(set) var typing: (on: Bool, count: Int) = (false, 0)
    private var waiting: [TerminalEvent] = []
    private var lastPong = Date()
    private var terminalSize = TerminalSize(cols: 80, rows: 24)
    let renderer = VideoRenderer()
    private var session: OpenedSession?
    private var tasks: [Task<Void, Never>] = []

    private let onConnected: () -> Void
    /// The Mac said whether it can open terminals.
    private let onHostsTerminal: (Bool) -> Void

    init(host: PairedHost, kind: SessionKind = .screen, onConnected: @escaping () -> Void = {},
         onHostsTerminal: @escaping (Bool) -> Void = { _ in }) {
        self.host = host
        self.kind = kind
        self.onConnected = onConnected
        self.onHostsTerminal = onHostsTerminal
    }

    func start() {
        stop()
        latencyMs = nil
        suggestion = nil
        canChangeQuality = false
        canRetry = true
        state = .connecting
        tasks.append(Task {
            do {
                let s = try await Connector.connect(host, kind: kind, size: terminalSize)
                if Task.isCancelled {
                    s.channel.close()
                    if let c = s.tailcatClient { await c.close() }
                    return
                }
                session = s
                route = s.route
                state = .connected
                if kind == .terminal { watchForOutput() }
                canChangeQuality = kind == .screen && s.authOK.acceptsQuality == true
                advisor.restart(LockPolicy.now())
                if canChangeQuality, quality != .high { s.channel.send(.quality, json: QualityRequest(level: quality)) }
                onConnected()
                if let hosts = s.authOK.hostsTerminal { onHostsTerminal(hosts) }
                #if os(iOS)
                if s.authOK.via == .tailcat {
                    let host = host
                    Task { await AccessReminder.reschedule(for: host, autoRevokeDays: s.authOK.autoRevokeDays) }
                }
                #endif
                if kind == .terminal {
                    emit(.reset)
                    s.channel.send(.terminalResize, json: terminalSize)   // it may have changed while connecting
                }
                run(s)
                #if os(iOS)
                if s.authOK.acceptsPush == true, let g = await PushModel.shared.grant(hostID: host.id) {
                    s.channel.send(.pushGrant, json: g)
                }
                #endif
            } catch {
                guard !Task.isCancelled else { return }
                if case ConnectorError.noTerminal = error {
                    canRetry = false
                    onHostsTerminal(false)
                }
                state = .ended(Self.describe(error))
            }
        })
    }

    func stop() {
        if kind == .screen { send(.releaseAll) }
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        if let s = session {
            s.channel.close()
            if let client = s.tailcatClient { Task { await client.close() } }
        }
        session = nil
    }

    func send(_ event: InputEvent) {
        session?.channel.send(.input, json: event)
    }

    private func watchForOutput() {
        sawOutput = false
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !self.sawOutput, self.state == .connected else { return }
            self.terminalQuiet = true
        }
    }

    func type(_ data: Data) {
        session?.channel.send(.terminalData, data)
    }

    func resize(cols: Int, rows: Int) {
        let size = TerminalSize(cols: cols, rows: rows)
        guard size != terminalSize else { return }
        terminalSize = size
        session?.channel.send(.terminalResize, json: size)
    }

    func setQuality(_ level: QualityLevel) {
        guard canChangeQuality, level != quality else { return }
        advisor.changed(from: quality, to: level, now: LockPolicy.now())
        quality = level
        suggestion = nil
        session?.channel.send(.quality, json: QualityRequest(level: level))
    }

    func dismissSuggestion() {
        advisor.dismissed(level: quality, now: LockPolicy.now())
        suggestion = nil
    }

    private func watchQuality() {
        guard canChangeQuality, let ms = latencyMs else { return }
        // A late answer is a slow one, even before it arrives.
        let late = Int(Date().timeIntervalSince(lastPong) * 1000) - 1000
        advisor.add(max(ms, late), level: quality, now: LockPolicy.now())
        let wanted = UserDefaults.standard.object(forKey: Self.suggestKey) as? Bool ?? true
        let next = wanted ? advisor.suggestion : nil
        if suggestion != next { suggestion = next }
    }

    private func emit(_ event: TerminalEvent) {
        if case .reset = event {} else { sawOutput = true; terminalQuiet = false }
        if let onTerminal { onTerminal(event) } else { waiting.append(event) }
    }

    // MARK: Loops

    private func run(_ s: OpenedSession) {
        let channel = s.channel
        let renderer = self.renderer
        renderer.onNeedKeyframe = { channel.send(.requestKeyframe) }

        // Reader (off the main actor): video + pongs.
        tasks.append(Task.detached { [weak self] in
            do {
                while !Task.isCancelled {
                    let frame = try await channel.nextFrame()
                    switch frame.type {
                    case .videoFrame:
                        if let f = try? VideoFrame(decoding: frame.payload) { renderer.enqueue(f) }
                    case .videoFormat:
                        if let f = try? VideoFormat(decoding: frame.payload) { renderer.setFormat(f) }
                    case .terminalData:
                        await MainActor.run { self?.emit(.output(frame.payload)) }
                    case .terminalReplay:
                        await MainActor.run { self?.emit(.replay(frame.payload)) }
                    case .terminalExit:
                        await MainActor.run { self?.state = .ended("The shell ended.") }
                        return
                    case .textFocus:
                        if let t = try? frame.decodeJSON(TextFocusState.self) {
                            await MainActor.run { if let self { self.typing = (t.typing, self.typing.count + 1) } }
                        }
                    case .pong:
                        if let p = try? frame.decodeJSON(Ping.self) {
                            let ms = Int((Ping.nowMicros() &- p.t) / 1000)
                            await MainActor.run { self?.latencyMs = ms; self?.lastPong = Date() }
                        }
                    case .ping:
                        channel.pong(frame)
                    case .refused:
                        let reason = (try? frame.decodeJSON(Refused.self).reason) ?? "Refused"
                        await MainActor.run { self?.state = .ended(reason) }
                        return
                    default:
                        break
                    }
                }
            } catch {
                await MainActor.run {
                    // A cancelled reader belongs to an earlier connection.
                    if !Task.isCancelled, self?.state == .connected { self?.state = .ended("Disconnected") }
                }
            }
        })

        // Ping every second; fps counter. A Mac that stops answering is gone.
        lastPong = Date()
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                channel.send(.ping, json: Ping(t: Ping.nowMicros()))
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if Date().timeIntervalSince(self.lastPong) > 10, self.state == .connected {
                    self.stop()
                    self.state = .ended("The connection was lost.")
                    return
                }
                self.fps = renderer.takeFrameCount()
                self.watchQuality()
            }
        })

        // Tailcat path: direct (peer-to-peer) or relayed via DERP.
        if let client = s.tailcatClient {
            tasks.append(Task { [weak self] in
                while !Task.isCancelled {
                    if let info = try? await client.path() {
                        let text = info.isDirect ? "direct" : "relay \(info.relayRegionCode ?? "?")"
                        self?.path = text
                    }
                    try? await Task.sleep(for: .seconds(5))
                }
            })
        } else {
            path = "tailnet"
        }
    }

    static func describe(_ error: Error) -> String {
        if let w = error as? WireError, case .unexpected(let text) = w {
            return text.hasPrefix("refused: ") ? String(text.dropFirst(9)) : text
        }
        return (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }
}
