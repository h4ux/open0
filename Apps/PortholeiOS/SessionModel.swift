// SPDX-License-Identifier: Apache-2.0
// One live session: connect, receive video, send input, measure latency/path.

import Foundation
import PortholeCore
import UIKit

enum PointerMode: String, CaseIterable, Identifiable {
    case trackpad = "Trackpad"
    case direct = "Touch"
    var id: String { rawValue }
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
    /// Set once the user picks a mode; nil follows the space available.
    @Published var chosenPointerMode: PointerMode?
    @Published var showHUD = true

    let host: PairedHost
    let renderer = VideoRenderer()
    private var session: OpenedSession?
    private var tasks: [Task<Void, Never>] = []

    private let onConnected: () -> Void

    init(host: PairedHost, onConnected: @escaping () -> Void = {}) {
        self.host = host
        self.onConnected = onConnected
    }

    func start() {
        state = .connecting
        tasks.append(Task {
            do {
                let s = try await Connector.connect(host)
                session = s
                route = s.route
                state = .connected
                onConnected()
                run(s)
            } catch {
                state = .ended(Self.describe(error))
            }
        })
    }

    func stop() {
        send(.releaseAll)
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
                    case .pong:
                        if let p = try? frame.decodeJSON(Ping.self) {
                            let ms = Int((Ping.nowMicros() &- p.t) / 1000)
                            await MainActor.run { self?.latencyMs = ms }
                        }
                    case .ping:
                        channel.send(.pong, frame.payload)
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
                    if self?.state == .connected { self?.state = .ended("Disconnected") }
                }
            }
        })

        // Ping every second; fps counter.
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                channel.send(.ping, json: Ping(t: Ping.nowMicros()))
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.fps = renderer.takeFrameCount()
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
