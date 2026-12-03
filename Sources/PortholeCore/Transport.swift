// SPDX-License-Identifier: Apache-2.0
// Byte streams (Tailcat or Tailscale/TCP) and the framed message channel on top.

import Foundation
import Network
import TailcatKit

/// A reliable, ordered byte stream. `receive()` returns empty Data at EOF.
public protocol ByteStream: AnyObject, Sendable {
    func send(_ data: Data) async throws
    func receive() async throws -> Data
    func close() async
}

// MARK: - Tailcat

public final class TailcatStream: ByteStream, @unchecked Sendable {
    public let connection: Connection
    /// Keeps the owning TailcatClient/Server alive for the stream's lifetime.
    private let owner: AnyObject?

    public init(_ connection: Connection, owner: AnyObject? = nil) {
        self.connection = connection
        self.owner = owner
    }

    public func send(_ data: Data) async throws {
        try await connection.send(data)
    }

    public func receive() async throws -> Data {
        try await connection.receive(maxLength: 256 * 1024)
    }

    public func close() async {
        await connection.close()
    }
}

// MARK: - TCP via Network.framework (used over Tailscale)

public final class NWStream: ByteStream, @unchecked Sendable {
    public let connection: NWConnection
    private static let queue = DispatchQueue(label: "porthole.nwstream")

    /// Wraps an already-started, ready connection (e.g. from NWListener after `start`).
    public init(_ connection: NWConnection) {
        self.connection = connection
    }

    public static func tcpParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        return NWParameters(tls: nil, tcp: tcp)
    }

    /// Starts `connection` and waits until it is ready.
    public static func start(_ connection: NWConnection, timeout: TimeInterval = 10) async throws -> NWStream {
        let once = OnceFlag()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() { cont.resume() }
                case .failed(let error):
                    if once.claim() { cont.resume(throwing: error) }
                case .waiting(let error):
                    // e.g. host unreachable on the tailnet; don't hang.
                    if once.claim() { connection.cancel(); cont.resume(throwing: error) }
                case .cancelled:
                    if once.claim() { cont.resume(throwing: WireError.closed) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                if once.claim() {
                    connection.cancel()
                    cont.resume(throwing: WireError.unexpected("connect timed out"))
                }
            }
        }
        return NWStream(connection)
    }

    public static func connect(host: String, port: UInt16, timeout: TimeInterval = 10) async throws -> NWStream {
        guard let p = NWEndpoint.Port(rawValue: port) else { throw WireError.unexpected("bad port") }
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: tcpParameters())
        return try await start(c, timeout: timeout)
    }

    public func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    public func receive() async throws -> Data {
        // Cancelling (a timeout) must end the wait, or a silent peer holds it forever.
        try await withTaskCancellationHandler {
            try await receiveOnce()
        } onCancel: {
            connection.cancel()
        }
    }

    private func receiveOnce() async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    cont.resume(returning: data)
                } else if let error {
                    cont.resume(throwing: error)
                } else {
                    // isComplete (EOF) or nothing more to read.
                    _ = isComplete
                    cont.resume(returning: Data())
                }
            }
        }
    }

    public func close() async {
        connection.cancel()
    }
}

/// Thread-safe "first caller wins" flag for one-shot continuations.
public final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    public init() {}
    public func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

// MARK: - Message channel

/// Framed messages over a ByteStream.
///
/// * Sends are queued and written by one writer task, so callers on any thread
///   can send without overlapping writes (TailcatKit forbids overlapping sends).
/// * Video frames are sent as "droppable": if the network falls behind, new
///   frames are dropped instead of building latency.
/// * `nextFrame()` must be called from a single reader at a time.
public final class MessageChannel: @unchecked Sendable {
    public let stream: ByteStream
    private var decoder = FrameDecoder()

    private struct Outgoing {
        let data: Data
        let droppable: Bool
        var sound = false
    }

    private let lock = NSLock()
    private var pending = 0
    private var pendingSound = 0
    private var queuedBytes = 0
    /// A peer that stops reading must not fill this device's memory.
    private static let maxQueuedBytes = 64 * 1024 * 1024
    private var closed = false
    private var finalized = false
    private var continuation: AsyncStream<Outgoing>.Continuation?
    private var writer: Task<Void, Never>?

    /// Called once when the channel is torn down (write error, EOF handling, or `close()`).
    public var onClose: (@Sendable () -> Void)?

    /// `maxFrame` limits what the peer can send. Raise it once the peer is known.
    public init(_ stream: ByteStream, maxFrame: Int = Wire.maxFrameLength) {
        self.stream = stream
        decoder.limit = maxFrame
        var cont: AsyncStream<Outgoing>.Continuation!
        let queue = AsyncStream<Outgoing>(bufferingPolicy: .unbounded) { cont = $0 }
        self.continuation = cont
        self.writer = Task { [stream] in
            for await item in queue {
                do {
                    try await stream.send(item.data)
                    self.didSend(item.data.count)
                } catch {
                    if item.droppable { self.didSendDroppable() }
                    break
                }
                if item.sound { self.didSendSound() }
                if item.droppable { self.didSendDroppable() }
            }
            await self.finalize()
        }
    }

    /// Call from the reader, between frames.
    public func allowLargeFrames() { decoder.limit = Wire.maxFrameLength }

    /// Answers a ping, unless it is suspiciously large.
    public func pong(_ ping: Frame) {
        if ping.payload.count <= Wire.maxPing { send(.pong, ping.payload) }
    }

    private func didSend(_ bytes: Int) {
        lock.lock(); queuedBytes -= bytes; lock.unlock()
    }

    private func didSendDroppable() {
        lock.lock(); pending -= 1; lock.unlock()
    }

    private func didSendSound() {
        lock.lock(); pendingSound -= 1; lock.unlock()
    }

    /// Sound that would arrive late isn't sent. Counted apart from video, so neither starves the other.
    @discardableResult
    public func sendSound(_ payload: Data, maxPending: Int = 12) -> Bool {
        lock.lock()
        let data = Wire.encode(.audioPacket, payload)
        guard !closed, pendingSound < maxPending, queuedBytes + data.count <= Self.maxQueuedBytes else { lock.unlock(); return false }
        pendingSound += 1
        queuedBytes += data.count
        let cont = continuation
        lock.unlock()
        cont?.yield(Outgoing(data: data, droppable: false, sound: true))
        return true
    }

    /// Number of droppable (media) frames queued but not yet written. The host
    /// uses this to skip encoding new video frames when the network is behind.
    public var pendingDroppable: Int {
        lock.lock(); defer { lock.unlock() }
        return pending
    }

    /// Queues a frame. Returns false if the channel is closed, or if `droppable`
    /// and `maxPending` droppable frames are already waiting.
    @discardableResult
    public func send(_ type: MessageType, _ payload: Data = Data(), droppable: Bool = false, maxPending: Int = 2) -> Bool {
        lock.lock()
        if closed { lock.unlock(); return false }
        if droppable {
            if pending >= maxPending { lock.unlock(); return false }
            pending += 1
        }
        let data = Wire.encode(type, payload)
        guard queuedBytes + data.count <= Self.maxQueuedBytes else {
            if droppable { pending -= 1 }
            lock.unlock()
            close()
            return false
        }
        queuedBytes += data.count
        let cont = continuation
        lock.unlock()
        cont?.yield(Outgoing(data: data, droppable: droppable))
        return true
    }

    @discardableResult
    public func send<T: Encodable>(_ type: MessageType, json value: T) -> Bool {
        guard let payload = try? JSONEncoder().encode(value) else { return false }
        return send(type, payload)
    }

    /// Reads the next frame. Throws `WireError.closed` at EOF.
    public func nextFrame() async throws -> Frame {
        while true {
            if let frame = try decoder.next() { return frame }
            let chunk = try await stream.receive()
            if chunk.isEmpty { throw WireError.closed }
            decoder.append(chunk)
        }
    }

    /// Reads the next frame and requires it to be `type`.
    public func expect<T: Decodable>(_ type: MessageType, as: T.Type, timeout: Duration = .seconds(15)) async throws -> T {
        let frame = try await withTimeout(timeout) { try await self.nextFrame() }
        if frame.type == .refused, let r = try? frame.decodeJSON(Refused.self) {
            throw WireError.unexpected("refused: \(r.reason)")
        }
        guard frame.type == type else {
            throw WireError.unexpected("expected \(type), got \(frame.type)")
        }
        return try frame.decodeJSON(T.self)
    }

    /// Graceful close: frames already queued (e.g. a Refused message) are
    /// flushed first; the stream is force-closed after 2 s if the peer stalls.
    public func close() {
        lock.lock()
        closed = true
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.finish()
        Task {
            try? await Task.sleep(for: .seconds(2))
            await self.finalize()
        }
    }

    private func finalize() async {
        lock.lock()
        if finalized { lock.unlock(); return }
        finalized = true
        closed = true
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.finish()
        await stream.close()
        onClose?()
    }
}

/// Runs `body` with a deadline.
public func withTimeout<T: Sendable>(_ timeout: Duration, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await body() }
        group.addTask {
            try await Task.sleep(for: timeout)
            throw WireError.unexpected("timed out")
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}
