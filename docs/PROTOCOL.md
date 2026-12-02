# Porthole protocol v1 (draft)

One reliable byte stream per session (TCP over Tailscale, or a Tailcat TCP
stream). Every message is framed:

```
length: u32 big-endian (type + payload)  |  type: u8  |  payload
```

Unknown types are skipped. Max frame 16 MiB. Control payloads are JSON;
`Data` fields are base64 (Foundation `JSONEncoder` default).

## Adding a Mac

**Tailscale:** no pairing. The device connects to `<mac>:7300` on the tailnet and
sends `hello {probe: true}`. The host replies with `authOK` (Mac ID and name) and
closes. The ACL already decided whether the device could reach the Mac.

**Tailcat:** pair once over the throwaway address in the QR code:

```
client → host   pairRequest  {protocolVersion, token, deviceName, tailcatPublicKey}
host   → client pairResponse {hostID, hostName, deviceID, deviceSecret, routes{tailcatAddress?, tailscaleEndpoint?}, port}
                or refused   {reason}
```

Links: `porthole://pair?v=1&name=…&port=…&tc=<pairing tailcat addr>&t=<token b64url>[&ts=<ip:port>]`
(Tailcat), or `porthole://pair?v=1&name=…&port=…&ts=<ip:port>` (Tailscale quick-add, no secret).

## Session handshake

```
client → host   hello     {protocolVersion, deviceID?, deviceName, probe?}

over Tailscale (ACL already passed; host runs `tailscale whois`):
host   → client authOK    {hostID, hostName, via, peerDescription, displays}

over Tailcat:
host   → client challenge {protocolVersion, hostName, nonce(32)}
client → host   auth      {deviceID, mac = HMAC-SHA256(deviceSecret, nonce ‖ "porthole-v1-session")}
host   → client authOK    {…}
```

Either path may end in `refused {reason}`. With `probe: true` the host sends
`authOK` with no displays and closes without starting a session.

## Session messages

| Type | Dir | Payload |
| --- | --- | --- |
| `ping`/`pong` 16/17 | both | `{t}` sender's monotonic µs, echoed |
| `videoFormat` 32 | host→client | `codec u8 (1 HEVC, 2 H.264) · width u16 · height u16 · n u8 · (len u32 · parameter set)×n` |
| `videoFrame` 33 | host→client | `pts µs u64 · flags u8 (bit0 keyframe) · length-prefixed NAL units (4-byte)` |
| `requestKeyframe` 34 | client→host | empty |
| `input` 48 | client→host | JSON `InputEvent` (see below) |

`InputEvent` (Swift enum, synthesized Codable):
`pointerMove{x,y}` normalized 0…1 · `pointerDelta{dx,dy}` Mac points ·
`button{_0: left|right|middle, down, clickCount}` · `scroll{dx,dy,phase}` points,
dy>0 = fingers moved down · `key{hidUsage, down}` USB HID page 7 ·
`text(String)` · `releaseAll`.

## Planned for v2

Separate QUIC streams (video as datagrams), mutual TLS pinned to paired keys,
terminal channels, clipboard, multiple displays, audio.
