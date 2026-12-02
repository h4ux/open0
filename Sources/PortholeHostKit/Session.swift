// SPDX-License-Identifier: Apache-2.0
// One authenticated client: stream the screen out, apply input coming in.

import Foundation
import PortholeCore

public struct SessionInfo: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public var peerName: String          // "You · iPhone" or the paired device name
    public var via: ConnectionMode
    public var deviceID: String?         // Tailcat-paired device, if any
    public var startedAt = Date()
}

final class Session: @unchecked Sendable {
    let channel: MessageChannel
    let info: SessionInfo
    let hostID: String
    let hostName: String
    let streamConfig: ScreenStreamer.Config

    private let injector = InputInjector()
    private var streamer: ScreenStreamer?

    init(channel: MessageChannel, info: SessionInfo, hostID: String, hostName: String, streamConfig: ScreenStreamer.Config) {
        self.channel = channel
        self.info = info
        self.hostID = hostID
        self.hostName = hostName
        self.streamConfig = streamConfig
    }

    func stop() {
        channel.close()
    }

    func run() async {
        hostLog("▶︎ Session started: \(info.peerName) via \(info.via.rawValue)")
        do {
            let display = try await ScreenStreamer.mainDisplay()
            let streamer = ScreenStreamer(display: display, config: streamConfig)
            self.streamer = streamer
            injector.displayID = display.displayID

            let channel = self.channel
            streamer.shouldEncode = { channel.pendingDroppable < 2 }
            streamer.onFormat = { format in channel.send(.videoFormat, format.encoded()) }
            streamer.onFrame = { frame in channel.send(.videoFrame, frame.encoded(), droppable: true, maxPending: .max) }

            channel.send(.authOK, json: AuthOK(hostID: hostID, hostName: hostName, via: info.via,
                                               peerDescription: info.peerName, displays: [streamer.displayInfo]))
            try await streamer.start()

            while true {
                let frame = try await channel.nextFrame()
                switch frame.type {
                case .input:
                    if let event = try? frame.decodeJSON(InputEvent.self) { injector.handle(event) }
                case .ping:
                    channel.send(.pong, frame.payload)
                case .requestKeyframe:
                    streamer.requestKeyframe()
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
        injector.releaseAll()
        await streamer?.stop()
        channel.close()
        hostLog("■ Session ended: \(info.peerName) after \(Int(Date().timeIntervalSince(info.startedAt)))s")
    }
}
