# CLAUDE.md: Porthole

Screen sharing (terminal coming next) from iPhone/iPad to Macs over **Tailscale**
or the built-in **Tailcat**. No VNC. Owner: h4ux. Plan doc (decisions,
roadmap, risks) lives in Claude Docs: "Mac Remote — iOS screen sharing +
terminal over Tailscale/Tailcat: plan".

## Status (Dec 2, 2026)

The package, tests and both apps build (Xcode 27.2). Both apps launch on a Mac and
the iPhone Duo simulator. A full session and the `docs/SPIKE.md` matrix are still untested.

Public repo: never commit real hostnames, tailnet names, IPs, emails, home paths,
team IDs or pairing links. Run `./scripts/check-leaks.sh --all`.

## Product decisions (don't change without asking)

- **Tailscale mode:** the tailnet ACL is the *only* gate. No pairing, no secret on
  the phone. Host binds only to its tailnet IP, rejects non-tailnet peers, and identifies
  peers with `tailscale whois`. Optional `onlyMyTailnetUser`.
- **Tailcat mode:** pair once via QR/link (5-min, single-use token over a throwaway
  Tailcat server). Device WireGuard key goes on the Tailcat allowlist, plus HMAC
  session auth. Trusted while used; **auto-revoked after N days unused (default 30)**.
  Revoke = delete secret + restart the Tailcat listener (same identity + pinned
  relay region, so the address is stable). Tailcat has no `disallow` API; an upstream
  PR to add one would be welcome.
- Auto mode: Tailscale if running on the Mac, else Tailcat. `both` is available.
- **Open source** (Apache-2.0): Mac host, CLI, protocol, core. **Paid** iPhone/iPad
  app on the App Store funds the project. Mac app ships outside the Mac App Store
  (needs Screen Recording + Accessibility + the tailscale CLI → no sandbox).
- No GPL dependencies (App Store). Don't use "Tailscale"/"Tailcat" in product naming.

## Layout

```
Sources/PortholeCore      wire framing, messages (JSON control + binary video), transports
                          (TailcatStream, NWStream), MessageChannel (single writer task,
                          droppable media frames), pairing links, HMAC, HID→mac keymap
Sources/PortholeHostKit   Mac engine: HostServer (listeners, access rules, pairing,
                          revocation, idle sweep, events + snapshots), Session,
                          ScreenStreamer (ScreenCaptureKit → VideoToolbox HEVC),
                          InputInjector (CGEvent), TailscaleDetector (+ whois), QRCode
Sources/PortholeHost      porthole-host CLI (same engine)
Apps/PortholeMac          SwiftUI MenuBarExtra app (panel, pairing window, settings)
Apps/PortholeiOS          SwiftUI + UIKit app (home cards, add flow, session view,
                          InputSurfaceView gestures/keyboard, VideoRenderer)
Apps/project.yml          XcodeGen spec for both apps → Apps/Porthole.xcodeproj
vendor/tailcat            (gitignored) pinned github.com/tailscale/tailcat; TailcatKit
                          Swift package at vendor/tailcat/swift
docs/PROTOCOL.md          wire protocol v1;  docs/SPIKE.md  test matrix + pass/fail gate
```

## Conventions

- Swift 5 language mode for now (`swiftLanguageModes: [.v5]`); move to Swift 6 later.
- macOS 14+, iOS 17+. Apple frameworks only, plus TailcatKit and later SwiftTerm (MIT).
- `PortholeCore` re-exports TailcatKit (`@_exported import`).
- Every file starts with `// SPDX-License-Identifier: Apache-2.0`.
- Host state: `~/Library/Application Support/Porthole/host.json` (0600). Secrets
  move to the Keychain before release.
- Never drop *encoded* video frames (that breaks the P-frame chain). Back-pressure skips
  encoding instead (`ScreenStreamer.shouldEncode`).

## Next (roadmap)

1. Compile + spike tests (above).
2. Terminal: PTY sessions on the host (persistent, reattachable), SwiftTerm client,
   per-device "terminal allowed" switch (off by default).
3. Security gaps from SECURITY.md: Keychain storage, pinned mutual TLS in stream,
   SAS code on pairing, Face ID gate on iOS, audit log.
4. Transport: QUIC/datagrams for video when TailcatKit exposes UDP; adaptive bitrate.
5. App icons, clipboard sync, multi-display, audio, Pencil hover polish, CI.
