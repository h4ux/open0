# Architecture

## Components

```mermaid
flowchart LR
  subgraph Device["iPhone / iPad"]
    UI["SwiftUI home + session"] --> Input["InputSurfaceView"]
    Video["VideoRenderer<br/>hardware decode"]
  end
  subgraph Mac
    Host["HostServer<br/>access rules"] --> Session
    Session --> Capture["ScreenStreamer<br/>ScreenCaptureKit + VideoToolbox"]
    Session --> Inject["InputInjector<br/>CGEvent"]
  end
  Input -->|input events| Session
  Capture -->|encoded video| Video
```

Both sides use `PortholeCore` for framing, messages and transports. The menu bar
app and `porthole-host` share `PortholeHostKit`.

## How a device gets in

```mermaid
flowchart TD
  C["Connection"] --> T{"Transport"}
  T -->|Tailscale| N{"Tailnet address?"}
  N -->|no| X["Dropped"]
  N -->|yes| U{"Owner-only on?"}
  U -->|no| S["Session"]
  U -->|yes| W{"whois matches owner?"}
  W -->|yes| S
  W -->|no| X2["Refused"]
  T -->|Tailcat| K{"Device key on allowlist?"}
  K -->|no| X3["No tunnel"]
  K -->|yes| H{"HMAC challenge passes?"}
  H -->|yes| S
  H -->|no| X2
```

The tailnet ACL is applied by Tailscale before a connection reaches Porthole.

## Tailcat pairing

```mermaid
sequenceDiagram
  participant M as Mac
  participant P as Phone
  M->>M: Open throwaway server, 5 minute token
  M-->>P: QR code (address + token)
  P->>M: pairRequest (token, device public key)
  M->>M: Use up token, allow key
  M->>P: pairResponse (device ID, secret, routes)
  M->>M: Close throwaway server
```

## Session

```mermaid
sequenceDiagram
  participant P as Phone
  participant M as Mac
  P->>M: hello
  opt Tailcat
    M->>P: challenge (nonce)
    P->>M: auth (HMAC)
  end
  M->>P: authOK
  M->>P: videoFormat, videoFrame…
  P->>M: input, ping, requestKeyframe
```

Newest session wins. Held keys and buttons are released when a session ends. See
[PROTOCOL.md](PROTOCOL.md) for bytes on the wire.
