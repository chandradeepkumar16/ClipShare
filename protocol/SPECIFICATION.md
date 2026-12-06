# ClipShare wire protocol (implemented behavior)

This document describes the current private-group protocol implemented by the Windows, Android, macOS, and iOS apps. The handshake and proof format are specified in [the pairing protocol](../docs/pairing-protocol.md). The Kotlin Desktop client currently implements an older, unpaired subset; see [issue #19](https://github.com/chandradeepkumar16/ClipShare/issues/19). Do not treat that client as a conforming private-group peer.

## Discovery

Peers advertise `_clipshare._tcp.local` via mDNS where supported. A peer may also be found through a bounded subnet scan or manual IP. The default listening port is `52520`; clients must use the advertised or ping response port if different. Discovery only identifies candidates: discovery does **not** grant access to clipboard, files, media, or remote control.

`GET /api/ping` is public and returns JSON containing `status: "ok"`, a persistent string `id`, a display `name`, an `os` platform tag, a numeric `port`, and a numeric `version` where implemented. Unknown extra fields must be ignored. A client must not infer trust from this response.

## Pairing and authorization

The admin initiates `POST /api/pair/request`; the candidate accepts or declines locally. Acceptance uses `POST /api/pair/accept`, code confirmation uses `POST /api/pair/finalize`, and revocation uses `POST /api/pair/revoke`. Local UI management routes include `/api/pair/state`, `/api/pair/admin`, `/api/pair/relinquish-admin`, `/api/pair/invite`, `/api/pair/respond`, and `/api/pair/confirm`. These UI routes are for the local application and are not general peer APIs. The complete handshake, signed headers, replay window, and known transport limits are in [the pairing protocol](../docs/pairing-protocol.md).

Non-discovery peer requests require a trusted device proof. The proof uses `X-ClipShare-Id`, `X-ClipShare-Time`, `X-ClipShare-Nonce`, and `X-ClipShare-Signature`. The receiving server rejects untrusted and replayed requests. Current proofs authenticate method, path, timestamp, and nonce; **they do not authenticate the body**, and HTTP remains unencrypted. This is a known security issue tracked in [issue #24](https://github.com/chandradeepkumar16/ClipShare/issues/24).

## Clipboard exchange

`POST /api/clipboard` requires JSON with `text` (string), `senderId` (persistent device UUID), `senderName` (display name), and `timestamp` (Unix milliseconds). The sender ID must match the authenticated peer ID. A successful clipboard write returns HTTP 200 with `status: "received"` and `bytes` equal to the UTF-8 byte length of `text`. A failed write must return an error response; callers must check the status and response rather than treating any HTTP response as success. Receivers suppress echoes. Admin devices relay received text to their other trusted members; members send to their admin.

Other routes, including files, screenshots, media, and remote input, have feature-specific payloads in their platform implementations. API additions should document their exact request and response here and be tested across consumers before release.

## Compatibility checks

- Keep `id` stable across restarts; use the ping response `port` rather than assuming `52520`.
- Treat `bytes` as UTF-8 bytes, not character count. Older clients may disagree; update both ends before depending on the field.
- Do not expose a sensitive route without trusted proof. Do not accept an untrusted peer because it is on the same Wi-Fi network.
- Run `node desktop/test-pairing.js` after changing the pairing or proof contract. Cross-platform device tests are still required for a release.
