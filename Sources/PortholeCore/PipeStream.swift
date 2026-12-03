// SPDX-License-Identifier: Apache-2.0
// Two byte streams joined inside one process, for the demo Mac and tests.

import Foundation

public final class PipeStream: ByteStream, @unchecked Sendable {
    private final class End: @unchecked Sendable {
        let lock = NSLock()
        var data = Data()
        var ended = false
        var waiting: CheckedContinuation<Data, Never>?

        func put(_ d: Data) {
            lock.lock()
            guard !ended else { return lock.unlock() }
            if let w = waiting { waiting = nil; lock.unlock(); w.resume(returning: d) } else { data.append(d); lock.unlock() }
        }
        func end() {
            lock.lock()
            ended = true
            let w = waiting
            waiting = nil
            lock.unlock()
            w?.resume(returning: Data())
        }
        func take() async -> Data {
            await withCheckedContinuation { c in
                lock.lock()
                if !data.isEmpty { let d = data; data = Data(); lock.unlock(); c.resume(returning: d) }
                else if ended { lock.unlock(); c.resume(returning: Data()) }
                else { waiting = c; lock.unlock() }
            }
        }
    }

    private let mine: End, other: End
    private init(_ mine: End, _ other: End) {
        self.mine = mine
        self.other = other
    }

    public static func pair() -> (PipeStream, PipeStream) {
        let a = End(), b = End()
        return (PipeStream(a, b), PipeStream(b, a))
    }

    public func send(_ data: Data) async throws {
        guard !other.lock.withLock({ other.ended }) else { throw WireError.closed }
        other.put(data)
    }
    public func receive() async throws -> Data {
        await withTaskCancellationHandler { await mine.take() } onCancel: { mine.end() }
    }
    public func close() async { mine.end(); other.end() }
}
