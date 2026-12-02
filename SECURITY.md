# Security

Porthole gives a remote device control of your Mac, so security is a core feature.

## Reporting a vulnerability

Please report privately through a GitHub Security Advisory on this repository
(Security tab › Report a vulnerability). Do not open public issues for
vulnerabilities, and leave real hostnames, addresses, keys and QR codes out of the report.
Only the latest code on `main` is supported while Porthole is pre-alpha.

## Keeping this repository clean

A commit hook and CI run `scripts/check-leaks.sh`, which looks for keys, pairing links,
tailnet names, private and tailnet addresses, emails and home paths. It is a safety
net, not a guarantee. If something leaks, rotate it first: removing a commit does not
recall copies. For Porthole itself, remove the affected devices and, if `host.json`
leaked, quit Porthole, delete that file, and pair again.

## Access model

**Tailscale.** The tailnet ACL is the gate. Porthole binds only to the Mac's
tailnet IP, drops any peer outside Tailscale's address ranges, and identifies
every connection with `tailscale whois`. The user and device appear in the menu,
in a notification, and in the log. *Also require my own Tailscale user* adds a
user check on top of the ACL for shared tailnets. Tailscale devices need no
secret, so there is nothing to steal from the phone.

**Tailcat.**

| Layer | What it does |
| --- | --- |
| Pairing | The QR code or link holds a 192-bit one-time token, valid 5 minutes, single use. It points at a throwaway Tailcat server that only speaks pairing and is shut down afterwards. The Mac's long-lived address is sent only over that channel. |
| Device allowlist | Each iPhone/iPad has its own WireGuard key in its Keychain (this-device-only). Pairing adds it to the Mac's Tailcat allowlist. Unpaired keys can't even open a tunnel. |
| Session | HMAC-SHA256 challenge–response with a 256-bit per-device secret, verified in constant time. |
| Expiry | A device stays trusted while it's used. After *N* days without a session (default 30) it's revoked automatically. |
| Revocation | Deletes the secret, then restarts the Tailcat listener without that key (same identity and region, so other devices are unaffected). Takes effect immediately. |

**Always.** One controlling session at a time. A notification and a menu bar
indicator show while someone is connected, with a one-click Disconnect. Held keys
and buttons are released when a session ends.

## Known gaps (to fix before a public release)

- Mac secrets (Tailcat private key, device secrets) are in a 0600 file, not the Keychain.
- No pinned mutual TLS inside the stream yet. Traffic is already WireGuard-encrypted end to end.
- No 6-digit confirmation code (SAS) on pairing, and no optional on-Mac approval prompt.
- No Face ID gate in the iOS app, and no persistent audit log.
- Tailcat's API can add allowlist keys but not remove them, so revocation restarts
  the listener and briefly drops other Tailcat sessions. An upstream `disallow`
  call would remove that step.
