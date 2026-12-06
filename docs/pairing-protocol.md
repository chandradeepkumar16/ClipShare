# ClipShare private group pairing

Each installation has a persistent device UUID. A device can become the admin of a private group; a member stores only its admin as trusted. The admin stores each approved member separately. Discovery (`GET /api/ping`, mDNS) remains open so an admin can find nearby unpaired devices. All clipboard, file, media, remote input, and other non-discovery API requests require a trusted device proof.

## Handshake

1. The admin selects an unpaired nearby device. It generates a P-256 ephemeral key pair and UUID request ID, then posts its ID, name, listening port and X9.63 uncompressed public key to `/api/pair/request`.
2. The target displays a local trust prompt. Declining discards the invitation. Accepting generates its own ephemeral key pair and posts its ID, name, port and public key to the admin's `/api/pair/accept`. Invitations expire after two minutes.
3. Both derive `SHA256(ECDH_secret || UTF8("ClipShare pairing v1") || UTF8(requestId))`. The displayed six-digit code is the first four bytes of `SHA256(secret || UTF8("code"))`, interpreted as an unsigned big-endian integer modulo 1,000,000.
4. The user compares both codes and confirms on the admin device. The admin signs `/api/pair/finalize` with the new secret. Only after the target accepts the proof do both persist the pair. A repeated finalize request can recover from a lost HTTP response.
5. The admin can remove a member and a member can leave. Revocation sends a signed `/api/pair/revoke` request and removes the local trust record even when the peer is offline. A peer that remains offline may retain its stale record until it receives revocation or is reset, but the removing side immediately refuses its requests.

## Request authentication

Each trusted HTTP request carries `X-ClipShare-Id`, `X-ClipShare-Time` (Unix milliseconds), `X-ClipShare-Nonce` (12 random bytes as lower-case hex), and `X-ClipShare-Signature`. The signature is lower-case hex HMAC-SHA256 with the pair secret over `METHOD + "\n" + PATH + "\n" + TIME + "\n" + NONCE`. Receivers reject unpaired IDs, signatures outside a 60-second clock window, and replayed nonces. Incoming clipboard sender ID must match the authenticated ID. UDP remote input carries the same proof in `CS1|ID|TIME|NONCE|COMMAND:SIGNATURE`, with method `UDP` and path equal to the command. Admins relay received clipboard text to their other trusted members; members send only to their admin.

## Platform integration

Windows uses `desktop/pairing.js` and local dashboard controls. Android uses `PairingManager.kt`, foreground-service notifications, and Compose controls. iOS and macOS share `shared/PairingManager.swift` and expose approval controls in their device views. The app services on all four platforms validate proofs before processing sensitive API requests. Existing discovery and local app state remain available to support invitation and management.

## Known limits and verification

The current HTTP transport is plain HTTP and the HMAC covers request metadata but **does not cover the request body**. A network attacker who can modify traffic can tamper with payloads after pairing. Keys are stored in local application preferences or files, not hardware-backed secure storage. Code comparison is essential during pairing. This protocol is a first private-group implementation, not a substitute for TLS or a mature authenticated key exchange protocol.

The Windows two-process handshake, code match, signed request, replay rejection and revoke path are covered by `desktop/test-pairing.js`. Android Kotlin compilation passed on Windows. iOS and macOS builds and real Wi-Fi device-to-device tests require Apple hardware and have not yet been run.
