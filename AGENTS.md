# Client development guidance

Read [README.md](README.md) for commands and [docs/development.md](docs/development.md)
for current behavior, toolchains and the pinned server API.

- Keep Flutter presentation in `app/lib`, Android platform code in `app/android` and portable C++20 in `native/`.
- Keep standard Flutter/CMake layouts and one root Makefile. Avoid speculative modules and abstractions.
- Account auth uses the deployed v1 API. Bottom tabs follow the Figma Android design: Keypad (default), Recents, Contacts and Home. Home owns account/settings actions; its CIDN card opens My CIDN with the real username/CIDN. Show only controls that work; do not add placeholder video, hold, message or block actions. Call signaling uses `app/lib/calling`; voice uses native Android I/O and our C++ 48 kHz Opus/RTP/jitter/PLC pipeline via ICE/DTLS-SRTP or an opaque WSS relay with endpoint TLS. Android Telecom owns routing and foreground call lifetime. FCM wakes incoming calls through notification hints; configure it during deployment. Android notification channels own ringtone/vibration.
- `app/lib/contacts` stores private names/CIDNs in encrypted storage scoped to server origin and account ID. Contacts are local, bounded to 1,000, and separate from server usernames. Do not overwrite unreadable storage or publish contacts. Confirm deletion and persist edits before updating the list.
- `app/lib/recents` keeps call history on this phone only: encrypted, scoped to server origin and account ID, bounded to 200 records, validated on read and never overwritten when unreadable. Record each call once when it ends; history is never uploaded and failed writes never affect calling.
- `app/lib/auth` owns bounded HTTP requests, secure session persistence and session lifecycle. Recovery codes stay in memory only until acknowledged. Never persist passwords or codes.
- The app owns and disposes its auth controller. Do not retry account mutations automatically, extend session expiry or sign out a valid session merely because a password endpoint returned 401.
- Verify saved sessions on startup, expiry on a timer, and revocation on resume/foreground polling. Ignore stale validation responses after a new auth mutation.
- Canonical API schemas belong to `connect-server`. Coordinate API changes and update the reference pin deliberately.
- Preserve the server's CIDN, session-expiry and atomic revocation rules when implementing integration. CIDNs are ten-digit strings preserving leading zeros; all repeated-digit values are invalid.
- Display CIDNs as `123-456-7890` using `ui/cidn_format.dart`. Input, copy and paste support grouping; normalize at UI submission boundaries. Account/contact models, API requests, native identity and storage retain ten raw digits.
- Keep Android lifecycle, Keystore and audio routing behind Kotlin interfaces. Native code must remain independent of Flutter, account storage and the Go backend.
- Never commit or log secrets, tokens, credentials, private keys, audio or signing configuration. Server database credentials and TLS private keys must never enter the APK.
- Connect is a VoIP/communication-systems project: implement our own native calling pipeline, not WebRTC or a complete calling SDK. Keep capture/playback, codec, packet transport, jitter buffering and signal-processing algorithms behind separate interfaces and implement them incrementally.
- Never disable TLS verification or invent cryptography/handshakes. Use reviewed protocol and cryptographic libraries; review peer media identity and trust assumptions before implementation.
- Pin dependencies, validate input, bound resources and use timeouts. Preserve bundled font licenses.
- Run relevant root Makefile checks and report unavailable checks honestly. Backend/host tests do not establish physical-device acceptance or reliable incoming-call delivery.
- Bump the app patch version and build number in `app/pubspec.yaml` for each delivered app update; follow `.cursor/rules/app-versioning.mdc` and verify the packaged APK version.
- Keep calling server-authoritative: no automatic command retries, connected audio requires both server-connected media and incoming native-accepted packets, no tokens in WebSocket URLs, and no background socket-delivery claims. Close idle sockets on pause; keep an active call in the Android foreground service. Stop on session loss and ignore stale connections/snapshots.
- `make device-qa` creates live QA accounts and uses the isolated `.qa` Android package. Keep its process-identity guard, secret redaction and real secure-storage checks; never point destructive tests at a personal account or clear normal app data.

- Media v2 carries ordered endpoint TLS chunks (1..18,432 bytes). Use the authenticated inner TLS session for UDP negotiation and fallback. Interactive Opus uses 52, 72, 92 or 112-byte RTP/Opus packets, with the protected older profiles available when required. Never drop ciphertext or downgrade to v1. Android Keystore owns account/origin-scoped signing keys. Each call uses a fresh endpoint TLS session. Keep queues bounded and do not retry audio. Audio/socket/session setup must be generation-bound, and microphone capture must stop on call/session/service loss. Background capture requires explicit prior consent and the active foreground call service. Preserve the media-EOF-before-final-signaling grace test.
- Endpoint TLS protects media end to end; the relay must never terminate it or receive media secrets. Do not claim physical acoustic acceptance from synthetic packet or host codec tests.
- Show four call emojis taken from the RFC 9266 TLS exporter on Android 12+/TLS 1.3. Keep the version-1 alphabet fixed and clear the displayed emojis on reconnect or hangup. Callers can compare the emojis themselves. Skip the emojis when the exporter is unavailable.

- Notification actions require the private native nonce plus a matching authenticated live call. Push never accepts a call or starts capture. Firebase server keys and signing configuration stay private; release builds require deployment configuration.
