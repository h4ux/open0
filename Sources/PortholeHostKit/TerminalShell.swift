// SPDX-License-Identifier: Apache-2.0
// A login shell on a pseudo-terminal. It outlives a dropped connection so the same
// device can pick it up again, and dies on revoke, when its permission is switched
// off, when the host stops, or after a day unattended.

import Darwin
import Foundation
import PortholeCore

public final class TerminalShell: @unchecked Sendable {
    /// The App Store build is sandboxed, and a shell started there would be too.
    public static var available: Bool { !Sandbox.active }

    static let historyLimit = 256 * 1024
    static let unattendedLimit: TimeInterval = 24 * 3600

    private let lock = NSLock()
    private let fd: Int32
    private let pid: pid_t
    private var history = Data()
    private var sink: MessageChannel?
    private var exitCode: Int32?
    private var detachedAt: Date? = Date()
    private var fdClosed = false
    private let writes = DispatchQueue(label: "porthole.terminal.write")

    /// Called once, when the shell has ended.
    var onExit: (@Sendable () -> Void)?

    var isRunning: Bool { lock.withLock { exitCode == nil } }
    var isStale: Bool { lock.withLock { detachedAt.map { Date().timeIntervalSince($0) > Self.unattendedLimit } ?? false } }

    /// `command` replaces the login shell in tests.
    init(size: TerminalSize, command: [String]? = nil) throws {
        let size = size.clamped
        var master: Int32 = -1, slave: Int32 = -1
        var name = [CChar](repeating: 0, count: 1024)
        var ws = winsize(ws_row: UInt16(size.rows), ws_col: UInt16(size.cols), ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, &name, nil, &ws) == 0 else { throw Self.posix(errno) }
        defer { close(slave) }
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)

        var pw: UnsafeMutablePointer<passwd>?
        var entry = passwd()
        var buffer = [CChar](repeating: 0, count: 16 * 1024)
        getpwuid_r(getuid(), &entry, &buffer, buffer.count, &pw)
        let user = pw.map { String(cString: $0.pointee.pw_name) } ?? NSUserName()
        let home = pw.map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        let shell = pw.map { String(cString: $0.pointee.pw_shell) }.flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        let path = command?.first ?? shell
        // A leading dash makes it a login shell, as Terminal does.
        let argv = command ?? ["-" + (shell as NSString).lastPathComponent]
        // Nothing from the host's own environment is passed on.
        let env = ["HOME=\(home)", "USER=\(user)", "LOGNAME=\(user)", "SHELL=\(shell)", "TERM=xterm-256color",
                   "COLORTERM=truecolor", "LANG=en_US.UTF-8", "PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                   "TERM_PROGRAM=Porthole"]

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        // Opened by path in the new session, so it becomes the controlling terminal.
        posix_spawn_file_actions_addopen(&actions, 0, name, O_RDWR, 0)
        posix_spawn_file_actions_adddup2(&actions, 0, 1)
        posix_spawn_file_actions_adddup2(&actions, 0, 2)
        posix_spawn_file_actions_addchdir_np(&actions, home)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all)
        sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attr, &all)
        posix_spawnattr_setsigmask(&attr, &none)
        // CLOEXEC_DEFAULT: the shell never inherits Porthole's sockets or files.
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT
                                              | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        var cArgv: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) } + [nil]
        var cEnv: [UnsafeMutablePointer<CChar>?] = env.map { strdup($0) } + [nil]
        defer { (cArgv + cEnv).forEach { free($0) } }
        var child: pid_t = 0
        let rc = posix_spawn(&child, path, &actions, &attr, &cArgv, &cEnv)
        guard rc == 0 else { close(master); throw Self.posix(rc) }
        fd = master
        pid = child
        Thread.detachNewThread { [self] in readLoop() }
    }

    private static func posix(_ code: Int32) -> Error { POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }

    // MARK: Client

    /// Sends what was on screen, then everything new. Replaces any earlier client.
    func attach(_ channel: MessageChannel, size: TerminalSize) {
        lock.lock()
        sink = channel
        detachedAt = nil
        // Queued under the lock so new output can't overtake it.
        if !history.isEmpty { channel.send(.terminalReplay, history) }
        let ended = exitCode
        lock.unlock()
        if let ended { channel.send(.terminalExit, json: TerminalExit(code: ended)); return }
        // Two sizes, so full-screen programs always redraw.
        let s = size.clamped
        resize(TerminalSize(cols: s.cols, rows: s.rows - 1))
        resize(s)
    }

    func detach(_ channel: MessageChannel) {
        lock.lock(); defer { lock.unlock() }
        guard sink === channel else { return }
        sink = nil
        detachedAt = Date()
    }

    func resize(_ size: TerminalSize) {
        let s = size.clamped
        var ws = winsize(ws_row: UInt16(s.rows), ws_col: UInt16(s.cols), ws_xpixel: 0, ws_ypixel: 0)
        lock.lock(); defer { lock.unlock() }
        guard !fdClosed else { return }
        _ = ioctl(fd, TIOCSWINSZ, &ws)
    }

    func write(_ data: Data) {
        writes.async { [self] in
            data.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    guard isRunning else { return }
                    let n = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                    if n > 0 { offset += n } else if errno != EINTR { return }
                }
            }
        }
    }

    /// Ends the shell and everything it started in the terminal.
    func kill() {
        guard isRunning else { return }
        var foreground: pid_t = 0
        if ioctl(fd, TIOCGPGRP, &foreground) == 0, foreground > 0, foreground != pid { killpg(foreground, SIGHUP) }
        killpg(pid, SIGHUP)
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in
            guard isRunning else { return }
            if foreground > 0, foreground != pid { killpg(foreground, SIGKILL) }
            killpg(pid, SIGKILL)
        }
    }

    // MARK: Output

    private func readLoop() {
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            // A slow phone slows the program down instead of filling memory.
            while let s = lock.withLock({ sink }), s.pendingDroppable > 32 { usleep(5_000) }
            let n = read(fd, &buffer, buffer.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { break }
            let data = Data(buffer[0..<n])
            lock.lock()
            history.append(data)
            if history.count > Self.historyLimit { history = Data(history.suffix(Self.historyLimit)) }
            sink?.send(.terminalData, data, droppable: true, maxPending: .max)
            lock.unlock()
        }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        lock.lock()
        exitCode = code
        let s = sink
        lock.unlock()
        s?.send(.terminalExit, json: TerminalExit(code: code))
        s?.close()
        writes.async { [self] in
            lock.lock()
            fdClosed = true
            close(fd)
            lock.unlock()
        }
        onExit?()
    }
}
