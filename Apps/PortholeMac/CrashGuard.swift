// SPDX-License-Identifier: Apache-2.0
// Starts PortholeWatcher, which opens Porthole again unless it was quit. Quitting marks the
// pipe; nothing else does. Signal handlers would miss crashes in the Go code inside Tailcat.

import AppKit

@MainActor
enum CrashGuard {
    private static let key = "restartAfterCrash"
    private static let timesKey = "crashTimes"
    private static var watcher: Process?
    private static var pipeEnd: Int32 = -1
    private static var terminate: DispatchSourceSignal?

    /// True if the last run ended without quitting. Sandboxed apps can't be opened with
    /// arguments, so each run leaves a note and takes it back when it quits.
    private(set) static var restarted = false
    private static let runningKey = "runningSince"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key); newValue ? arm() : disarm() }
    }

    static func start() {
        let defaults = UserDefaults.standard
        if let since = defaults.object(forKey: runningKey) as? Date, since > bootTime { restarted = true }  // not a power cut
        defaults.set(Date(), forKey: runningKey)
        if restarted { UserDefaults.standard.set(recentCrashes() + [Date().timeIntervalSince1970], forKey: timesKey) }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                disarm()
                UserDefaults.standard.removeObject(forKey: runningKey)
                UserDefaults.standard.synchronize()
            }
        }
        signal(SIGTERM, SIG_IGN)            // a polite kill is a quit
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        terminate = source
        if enabled { arm() }
    }

    private static var bootTime: Date {
        var t = timeval()
        var size = MemoryLayout<timeval>.size
        return sysctlbyname("kern.boottime", &t, &size, nil, 0) == 0 ? Date(timeIntervalSince1970: TimeInterval(t.tv_sec)) : .distantFuture
    }

    private static func recentCrashes() -> [TimeInterval] {
        (UserDefaults.standard.array(forKey: timesKey) as? [TimeInterval] ?? []).filter { abs(Date().timeIntervalSince1970 - $0) < 600 }
    }

    private static func arm() {
        // Something that crashes at once would only crash again.
        guard watcher == nil, recentCrashes().count < 3,
              let helper = Bundle.main.url(forAuxiliaryExecutable: "PortholeWatcher") else { return }
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { return }
        for fd in ends { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }       // no other child may hold the pipe open
        _ = fcntl(ends[1], F_SETNOSIGPIPE, 1)
        let p = Process()
        p.executableURL = helper
        p.arguments = [Bundle.main.bundlePath]
        p.standardInput = FileHandle(fileDescriptor: ends[0], closeOnDealloc: false)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        defer { close(ends[0]) }
        do { try p.run() } catch { close(ends[1]); return }
        watcher = p
        pipeEnd = ends[1]
    }

    /// The watcher leaves without doing anything.
    private static func disarm() {
        guard pipeEnd >= 0 else { return }
        var mark = UInt8(ascii: "q")
        _ = write(pipeEnd, &mark, 1)
        close(pipeEnd)
        pipeEnd = -1
        watcher = nil
    }
}
