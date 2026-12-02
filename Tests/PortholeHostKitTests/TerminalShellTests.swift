// SPDX-License-Identifier: Apache-2.0

import Foundation
import PortholeCore
@testable import PortholeHostKit
import XCTest

/// Collects what a shell sends to its client.
private final class SinkStream: ByteStream, @unchecked Sendable {
    private let lock = NSLock()
    private var decoder = FrameDecoder()
    private var text: [MessageType: Data] = [:]
    func send(_ data: Data) async throws {
        lock.withLock {
            decoder.append(data)
            while let f = try? decoder.next() { text[f.type, default: Data()].append(f.payload) }
        }
    }
    func receive() async throws -> Data { try await Task.sleep(for: .seconds(60)); return Data() }
    func close() async {}
    func got(_ t: MessageType) -> String { lock.withLock { String(decoding: text[t] ?? Data(), as: UTF8.self) } }
}

final class TerminalShellTests: XCTestCase {
    private let size = TerminalSize(cols: 91, rows: 33)

    private func waitFor(_ what: String, _ test: () -> Bool) async throws {
        for _ in 0..<500 { if test() { return }; try await Task.sleep(for: .milliseconds(10)) }
        XCTFail("timed out: \(what)")
    }

    private func start(_ script: [String] = ["/bin/sh"]) throws -> (TerminalShell, SinkStream, MessageChannel) {
        let shell = try TerminalShell(size: size, command: script)
        let stream = SinkStream(), channel = MessageChannel(stream)
        shell.attach(channel, size: size)
        return (shell, stream, channel)
    }

    func testRunsWithAControllingTerminalAndTheRightSize() async throws {
        let (shell, out, _) = try start()
        shell.write(Data("stty size; : < /dev/tty && echo has''tty; pwd\n".utf8))
        try await waitFor("size") { out.got(.terminalData).contains("33 91") }
        try await waitFor("tty") { out.got(.terminalData).contains("hastty") }
        shell.resize(TerminalSize(cols: 50, rows: 20))
        shell.write(Data("stty size\n".utf8))
        try await waitFor("resize") { out.got(.terminalData).contains("20 50") }
        shell.kill()
        try await waitFor("exit") { !shell.isRunning }
    }

    func testControlCInterruptsTheForegroundProgram() async throws {
        let (shell, out, _) = try start()
        shell.write(Data("sleep 60; echo in''terrupted\n".utf8))
        try await Task.sleep(for: .milliseconds(500))
        shell.write(Data([3]))
        shell.write(Data("echo al''ive\n".utf8))
        try await waitFor("prompt back") { out.got(.terminalData).contains("alive") }
        shell.kill()
    }

    func testInheritsNoFilesOrEnvironment() async throws {
        setenv("PORTHOLE_TEST_SECRET", "leak", 1)
        let (shell, out, _) = try start()
        shell.write(Data("echo [$PORTHOLE_TEST_SECRET]; ls /dev/fd | tr '\\n' ,; echo do''ne\n".utf8))
        try await waitFor("done") { out.got(.terminalData).contains("done") }
        XCTAssertFalse(out.got(.terminalData).contains("leak"))
        XCTAssertTrue(out.got(.terminalData).contains("[]"))
        let fds = out.got(.terminalData).replacingOccurrences(of: "\r", with: "").split(separator: "\n").first { $0.hasPrefix("0,") }
        XCTAssertNotNil(fds)
        XCTAssertLessThanOrEqual(fds?.split(separator: ",").filter { Int($0) != nil }.count ?? 99, 5)
        shell.kill()
    }

    func testReattachReplaysAndOnlyTheNewClientGetsOutput() async throws {
        let (shell, first, c1) = try start()
        shell.write(Data("echo fi''rst\n".utf8))
        try await waitFor("first") { first.got(.terminalData).contains("first") }
        shell.detach(c1)
        let second = SinkStream(), c2 = MessageChannel(second)
        shell.attach(c2, size: size)
        try await waitFor("replay") { second.got(.terminalReplay).contains("first") }
        shell.write(Data("echo se''cond\n".utf8))
        try await waitFor("second") { second.got(.terminalData).contains("second") }
        XCTAssertFalse(first.got(.terminalData).contains("second"))
        shell.kill()
    }

    func testHistoryIsBounded() async throws {
        let (shell, out, c1) = try start(["/bin/sh", "-c", "yes 0123456789 | head -c 1000000; echo end; sleep 60"])
        try await waitFor("output") { out.got(.terminalData).contains("end") }
        shell.detach(c1)
        let late = SinkStream(), c2 = MessageChannel(late)
        shell.attach(c2, size: size)
        try await waitFor("replay") { late.got(.terminalReplay).contains("end") }
        XCTAssertLessThanOrEqual(late.got(.terminalReplay).utf8.count, TerminalShell.historyLimit)
        shell.kill()
    }

    func testReportsExitAndKillEndsAStubbornProgram() async throws {
        let (shell, out, _) = try start(["/bin/sh", "-c", "exit 7"])
        try await waitFor("exit") { !shell.isRunning }
        try await waitFor("exit code") { out.got(.terminalExit).contains("7") }
        let (stubborn, _, _) = try start(["/bin/sh", "-c", "trap '' HUP TERM; while :; do sleep 1; done"])
        try await Task.sleep(for: .milliseconds(300))
        stubborn.kill()
        try await waitFor("killed") { !stubborn.isRunning }
    }

    func testOldSettingsAndDevicesMayNotOpenATerminal() throws {
        let s = try JSONDecoder().decode(HostSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(s.tailnetTerminal)
        let d = try JSONDecoder().decode(PairedDevice.self, from: Data(#"{"id":"a","name":"b","secret":"AA==","pairedAt":0}"#.utf8))
        XCTAssertNil(d.terminalAllowed)
    }
}
