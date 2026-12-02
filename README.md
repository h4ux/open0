# Porthole

Screen sharing for your Macs from iPhone and iPad, with a terminal coming in a later phase.
It runs over **Tailscale** when you have it, or the built-in **Tailcat** when you
don't. No VNC, no port forwarding, nothing exposed to the internet.

> Status: **pre-alpha.** The Mac menu bar app, the iPhone/iPad app and access control
> are in place. The terminal and the security items in SECURITY.md come next.

```mermaid
flowchart LR
  D["iPhone / iPad"] -->|"Tailscale: your tailnet ACL decides"| M["Porthole on your Mac"]
  D -->|"Tailcat: paired once by QR code"| M
  M -->|encoded video| D
```

More diagrams are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Two ways to connect

| | Tailscale | Tailcat (built in) |
| --- | --- | --- |
| Needs | Tailscale on the Mac and the iPhone/iPad, same tailnet | Nothing extra; no account |
| Getting access | **Your tailnet ACL is the only gate.** No pairing. On the phone, type the Mac's name. | **Scan a QR code (or open a link) once.** |
| Staying trusted | As long as your ACL allows it | As long as the device keeps using it |
| Losing access | Change the ACL | Remove it from the Mac's menu, or automatically after **30 days** unused (configurable: 7–90 days or never) |
| Who's connected | The Mac shows the Tailscale user and device | The Mac shows the paired device's name |

Optional: **Also require my own Tailscale user** (Settings › Access) for shared tailnets.
To restrict access in your tailnet policy, add a grant like this (the Mac app generates it for you):

```json
"grants": [
  { "src": ["you@example.com"], "dst": ["you@example.com"], "ip": ["tcp:7300"] }
]
```

## Apps

| App | Price | License | Where |
| --- | --- | --- | --- |
| **Porthole for Mac**: menu bar app, needed on every Mac you want to reach | Free | Apache-2.0 | `Apps/PortholeMac` + `Sources/PortholeHostKit` |
| `porthole-host`: headless CLI with the same engine | Free | Apache-2.0 | `Sources/PortholeHost` |
| **Porthole for iPhone & iPad** | Paid on the App Store; it funds the project | Apache-2.0 (build it yourself if you like) | `Apps/PortholeiOS` |
| Protocol + core library | Free | Apache-2.0 | `Sources/PortholeCore`, `docs/PROTOCOL.md` |

The Mac app is distributed outside the Mac App Store (Developer ID, notarized,
Homebrew cask). It needs Screen Recording and Accessibility, and it calls the
`tailscale` CLI, none of which work inside the App Store sandbox.

## Build

Requirements: macOS 14+ on Apple silicon, Xcode 16+ with the iOS platform,
`brew install go xcodegen`, an iPhone/iPad on iOS 17+.

```sh
./scripts/bootstrap.sh          # builds Tailcat's XCFramework, generates Apps/Porthole.xcodeproj
swift test                      # core unit tests
open Apps/Porthole.xcodeproj
```

* Scheme **PortholeMac**: run it, then allow Screen Recording and Accessibility
  from the menu bar panel.
* Scheme **PortholeiOS**: put your `DEVELOPMENT_TEAM` in `Apps/Local.xcconfig` (gitignored), then run on a real device. The simulator has no
  hardware HEVC decode.
* On the phone, tap **+**. Choose *On my tailnet* (type the Mac's name) or *Scan code*.
  For Scan code, use **Add a Device…** in the Mac's menu to show the code.

## Privacy

- There is no Porthole account, server, analytics or telemetry. Tailscale and Tailcat
  use their own coordination or relay servers, as each describes.
- The Mac's keys and paired devices stay in `~/Library/Application Support/Porthole/host.json`.
  Never share that file. A pairing QR code or link is a credential while it is valid.
- Logs can contain device names and peer addresses. Redact them before posting.

## Layout

```
Sources/PortholeCore      framing, messages, transports (Tailcat + Tailscale/TCP), pairing links, keymap
Sources/PortholeHostKit   Mac engine: access rules, pairing, revocation, capture/encode, input injection
Sources/PortholeHost      porthole-host CLI
Apps/PortholeMac          SwiftUI menu bar app
Apps/PortholeiOS          SwiftUI/UIKit iPhone + iPad app
Apps/project.yml          XcodeGen spec for both apps
```

See [SECURITY.md](SECURITY.md), [docs/PROTOCOL.md](docs/PROTOCOL.md), and
[docs/SPIKE.md](docs/SPIKE.md) for the performance tests.
To contribute, read [CONTRIBUTING.md](CONTRIBUTING.md). Changes are in [CHANGELOG.md](CHANGELOG.md).

## License

[Apache-2.0](LICENSE).
