# Phase 1 spike — what to test

**Gate to start the MVP:** a direct path works and latency is acceptable.

## Run

```sh
./scripts/bootstrap.sh && swift build -c release && swift test
.build/release/porthole-host --mode both --pair     # or run the PortholeMac app; Settings › General › Both
```

Run the iOS app on a real device (the simulator has no hardware HEVC decode).

## Test matrix

Write results into the plan doc. The HUD shows `route · path · latency · fps`.

| # | Setup | Expect |
| --- | --- | --- |
| 1 | Mac + iPhone on same Wi-Fi, Tailcat | `Tailcat · direct`, RTT < 10 ms, 60 fps when moving windows |
| 2 | iPhone on cellular, Tailcat | ideally `direct`; if `relay …`, note region and fps |
| 3 | Same as 1 with Tailscale on both | `Tailscale · tailnet`, similar RTT |
| 4 | Text readability on iPad (Retina capture, 20 Mbps) | small text legible when zoomed |
| 5 | Input: trackpad mode (iPhone), touch mode (iPad), Magic Keyboard (⌘-Tab via toolbar ⌘ + Tab) | clicks land where expected, double-click works, no stuck keys after disconnect |
| 6 | Kill the app mid-drag | Mac releases the mouse button |
| 7 | Restart `porthole-host` | the phone reconnects without re-pairing (stable Tailcat address) |
| 8 | Unpaired second phone with the same `porthole://` link after it's used | pairing refused |
| 9 | Tailscale: add the Mac by name on a phone with no pairing | connects; Mac menu shows your Tailscale user + device |
| 10 | Tailscale ACL denies port 7300 to that phone | can't connect (and nothing to revoke on the Mac) |
| 11 | Remove a Tailcat device from the Mac menu while it's connected | session ends; it can't reconnect until it re-pairs |
| 12 | Set "remove after" to 7 days; change the device's `lastUsed` in host.json to 8 days ago; restart | device is removed at start |

Latency shown is network round trip. For glass-to-glass, film a stopwatch on
the Mac and the phone together with a 240 fps slow-mo video.

## Pass/fail

- **Pass:** #1 and #3 at ≤ 50 ms glass-to-glass and steady 60 fps; #5–#8 behave.
- **Investigate:** relay-only on #2 → plan the self-hosted DERP option early.
- **Fail:** Tailcat can't run inside the app (crash, App Store-blocking API) → Tailscale-only MVP.

## Known spike limitations

Single display, no audio, no clipboard, no terminal yet (Phase 3), cursor is
drawn into the video, one TCP stream (no QUIC yet), secrets on the Mac in a
file. See SECURITY.md.

## Get Help on a real iPhone (iOS 27)

The simulator has no ScreenCaptureKit and sends a generated picture. The log is under **Details for testing**.

| # | Do | Pass |
|---|----|------|
| 1 | Share, then open other apps for 5 min | Picture keeps moving; no "frozen" in the log |
| 2 | Lock and unlock | Capture resumes, or ends with a clear reason |
| 3 | Turn the phone, play a full-screen video | Picture is upright and not stretched |
| 4 | Switch Wi-Fi to cellular | Recovers, or ends within 20 s |
| 5 | Take a call | Same |
| 6 | Stop from the app, and from the system indicator | Helper's picture ends at once |
| 7 | Share 20 min | Battery under 5%, never hot |
| 8 | Type a password, open a banking app | Note what the helper sees |
| 9 | Upload a build to App Store Connect | `screen-capture` background mode is accepted |
