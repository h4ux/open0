// SPDX-License-Identifier: Apache-2.0
// Opens Porthole again after a crash. Standard input is a pipe from the app, which marks it
// when it quits. If it closes without the mark, the app crashed or was killed.

import AppKit

guard CommandLine.arguments.count == 2 else { exit(2) }
let app = URL(fileURLWithPath: CommandLine.arguments[1])
signal(SIGHUP, SIG_IGN)

var quit = false
var byte: UInt8 = 0
while true {
    let n = read(STDIN_FILENO, &byte, 1)
    if n == 1 { quit = byte == UInt8(ascii: "q"); continue }
    if n < 0, errno == EINTR { continue }
    break       // the app is gone
}
guard !quit else { exit(0) }
sleep(2)        // let the system finish with the crashed copy

let configuration = NSWorkspace.OpenConfiguration()
configuration.activates = false
let done = DispatchSemaphore(value: 0)
NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, _ in done.signal() }
exit(done.wait(timeout: .now() + 30) == .success ? 0 : 1)
