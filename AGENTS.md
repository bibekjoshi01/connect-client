# Client development guidance

Read [README.md](README.md) for commands and [docs/development.md](docs/development.md)
for current behavior, toolchains and the pinned server API.

- Keep Flutter presentation in `app/lib`, Android platform code in `app/android` and portable C++20 in `native/`.
- Keep standard Flutter/CMake layouts and one root Makefile. Avoid speculative modules and abstractions.
- Account auth uses the deployed v1 API. Signed-in navigation has Keypad and Home tabs with settings; Home shows the real username/CIDN. Foreground call signaling uses `app/lib/calling`; audio, background receiving and native integration remain unimplemented. Preferences remain previews.
- `app/lib/auth` owns bounded HTTP requests, secure session persistence and session lifecycle. Recovery codes stay in memory only until acknowledged. Never persist passwords or codes.
- The app owns and disposes its auth controller. Do not retry account mutations automatically, extend session expiry or sign out a valid session merely because a password endpoint returned 401.
- Verify saved sessions on startup, expiry on a timer, and revocation on resume/foreground polling. Ignore stale validation responses after a new auth mutation.
- Canonical API schemas belong to `connect-server`. Coordinate API changes and update the reference pin deliberately.
- Preserve the server's CIDN, session-expiry and atomic revocation rules when implementing integration. CIDNs are ten-digit strings preserving leading zeros; all repeated-digit values are invalid.
- Keep Android lifecycle, Keystore and audio routing behind Kotlin interfaces. Native code must remain independent of Flutter, account storage and the Go backend.
- Never commit or log secrets, tokens, credentials, private keys, audio or signing configuration. Server database credentials and TLS private keys must never enter the APK.
- Connect is a VoIP/communication-systems project: implement our own native calling pipeline, not WebRTC or a complete calling SDK. Keep capture/playback, codec, packet transport, jitter buffering and signal-processing algorithms behind separate interfaces and implement them incrementally.
- Never disable TLS verification or invent cryptography/handshakes. Use reviewed protocol and cryptographic libraries; review peer media identity and trust assumptions before implementation.
- Pin dependencies, validate input, bound resources and use timeouts. Preserve bundled font licenses.
- Run relevant root Makefile checks and report unavailable checks honestly. Backend/host tests do not establish physical-device acceptance or reliable incoming-call delivery.
- Keep calling server-authoritative: no automatic command retries, no fabricated connected audio, no tokens in WebSocket URLs, and no background socket-delivery claims. Disconnect on pause/session loss and ignore stale connections/snapshots.
- `make device-qa` creates live QA accounts and uses the isolated `.qa` Android package. Keep its process-identity guard, secret redaction and real secure-storage checks; never point destructive tests at a personal account or clear normal app data.
