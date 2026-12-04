# Development notes

## Ownership and behavior

`app/lib/auth` owns the v1 HTTP client, session controller, typed account responses
and secure-storage adapter. `app/lib/app` owns navigation and lifecycle polling;
`screens` holds account forms, the dialer/call screen and settings; `models` holds
local preference state; `ui` contains shared widgets. `native/` owns the independent C++20 codec, RTP packetization, jitter buffering
and loss concealment. Kotlin/JNI owns Android capture/playback and lifecycle.

Account signup, CIDN/password login, profile fetch/rename, logout, recovery,
password changes and code replacement use the server. Signup/recovery/replacement
show ten codes and require save acknowledgement. Codes and passwords are never
persisted by the app. Sessions are stored as one encrypted, origin-scoped record
using `flutter_secure_storage` (Android Keystore-backed encryption). Backup and
device transfer are excluded. Android blocks screenshots/recents capture and marks
explicitly copied recovery codes as sensitive; users must still store copies safely.

The app verifies sessions before restoring home, checks their original expiry,
and validates on resume and every 30 seconds in the foreground. A server 401 from
profile/logout/rename invalidates the session. Password endpoints also use 401 for
incorrect current passwords: verify `/v1/me` before deciding to sign out. Network
outages do not erase a saved session. No refresh tokens, sliding expiry or automatic
mutation retries exist. Late profile results cannot overwrite a newer auth mutation.
A failed secure-storage write keeps the current session and signup codes in memory
and warns that login will be needed after restart; there is no plaintext fallback.

Signed-in navigation has Keypad and Home bottom tabs plus a settings button. Keypad
is the initial tab and retains its input across tab changes. Home displays the real
account username and CIDN. Favorites, recents, contacts, contact editing and blocking
are not part of the app. Dialer input and notification/sound preference previews stay in memory and reset
on restart/logout. Call controls use the signaling server. CIDNs throughout the UI are ten-digit strings.
Foreground microphone capture/playback is implemented after call acceptance and
permission. No audible ringtone or background notification delivery is implemented. Native code
must remain independent of account storage. Retain the bundled Inter font license.

## Server contract and configuration

Canonical contracts live in `connect-server`; do not duplicate a master schema.
This integration adopts account API **v1**, document version **1.0.0**, at revision
`3b2ea0b4c019e23ed895bffdc6762e738b0602d7`:

- [Accounts API](https://github.com/bibekjoshi01/connect-server/blob/3b2ea0b4c019e23ed895bffdc6762e738b0602d7/contracts/rest/accounts-v1.openapi.yaml)

The default origin is `https://connect.bibekjoshi01.com.np`. Set a public origin
with `make run API_BASE_URL=https://...` or `make apk API_BASE_URL=https://...`.
Flutter receives it through `--dart-define=API_BASE_URL=...`; no mobile `.env` is
needed. Credentials, database URLs and private TLS keys must never enter the APK.
Origin changes use separate secure session records so tokens cannot cross servers.

Release/profile builds require HTTPS. Debug builds also allow loopback HTTP and
Android emulator `10.0.2.2`, for example:

```bash
make run API_BASE_URL=http://10.0.2.2:8080
```

Use the server's development mode for that local route. TLS verification is never
disabled. HTTP requests have a 5-second connection timeout, 15-second total deadline,
64 KiB response limit, no redirects, no automatic retries, and sanitized errors.
Timeouts can happen after a server-side write; do not assume the action was undone.
Authentication does not establish peer media identity; calling needs separate design.

## Build and validation

Toolchain and commands are in the root README/Makefile. Flutter is pinned in
`app/.flutter-version`, Dart dependencies in `app/pubspec.lock`. Android pins Gradle
9.3.1, AGP 9.1.0 and Kotlin 2.4.0. Ignored `app/android/local.properties` contains
machine-specific SDK paths. Never commit signing credentials. Release signing and
publishing remain unconfigured.

Run `make app-check` for Dart changes and `make apk` for Android/build changes.
Transport tests run the actual Dart client/controller against loopback HTTP fixtures
based on the pinned contract; screen tests inject fake account responses. Neither
establishes production or physical-device acceptance. Host/native checks use
`make native-check`; Android lint and native cross-compilation are also configured
in `.github/workflows/validate.yml`.

`make device-qa` is opt-in live QA, not part of CI or `make app-check`. It runs
`app/integration_test/live_auth_test.dart` and then `restart_test.dart` on an
authorized Android device. Gradle's `connectQa` property gives debug builds a
separate `.qa` application ID and label; each test verifies that process identity
before touching data. The normal app's account and storage are not modified.
QA disables autofill only in that isolated debug activity so generated credentials
cannot enter the user's password manager. Its debug-only privacy probe returns
focus/screenshot/clipboard flags, never clipboard contents. Test diagnostics redact
tokens, generated secrets and recovery codes before writing private ignored logs.

The live suite covers signup/password screening, code acknowledgement/copy,
Home/Keypad navigation, clipboard input, local settings, username changes, logout,
recovery/replay, password changes and independent-client session replacement.
It verifies actual encrypted preferences and restores the same token after an
explicit Android process stop. Offline startup uses an unreachable local test
endpoint; expiry uses an injected future clock without changing the phone clock.
Those checks establish client behavior, not seven days of elapsed production time.
The auth-only device suite deliberately disables signaling and never calls
another account. Background notification delivery and keypad tones remain unimplemented.

Android CI uses `:app:lintDebug` to validate the application. Running unqualified
`lintDebug` also runs each third-party plugin's standalone checks. Secure storage
11.2.0 currently reports missing-permission/API-level errors in its optional
biometric implementation under those standalone checks. This app uses its default
RSA-OAEP/AES-GCM storage, not biometric authentication; no biometric permission or
lint suppression was added. Recheck the plugin's biometric path before enabling it.

Follow README's manual auth flow on Android, including process restart, two devices,
network loss, incorrect credentials, session revocation, code replacement/replay and
recovery without a CIDN. Android force-stop/background restrictions prevent instant
revocation detection while offline and do not guarantee incoming-call delivery.

## Native VoIP direction

Build our own calling pipeline for this communication-systems project, without
WebRTC or a complete calling SDK. Separate Android capture/playback from the
portable encoder/decoder, packet transport, jitter buffer and signal processing.
Keep algorithms replaceable and testable through small interfaces as each part is
implemented. Use reviewed cryptographic/protocol libraries for security rather
than custom encryption or handshakes. Signaling alone does not establish a secure
media path. The native implementation now supplies replaceable G.711 PCMU, RTP framing, jitter
buffering and loss concealment interfaces with independent host tests.

## Foreground call control

`app/lib/calling` owns native Dart WebSocket transport, typed snapshots and a
session-bound controller; `CallScreen` replaces the old sample controls. This uses
the canonical [signaling v1 contract](https://github.com/bibekjoshi01/connect-server/blob/82fa9d0a53500cac520e409b139a87c1a8d74c82/contracts/signaling/v1.md).
The backend and Nginx WebSocket location must be deployed before phone testing;
the public origin alone does not establish that signaling is deployed.

Tokens travel only in the Authorization header. Verified TLS/origin policy is
shared with auth; redirects/compression are disabled. Socket messages are limited
to 4 KiB, commands to 1 KiB, connection/ready/command waits to ten seconds each.
Call state comes from versioned server events. Acceptance is distinct from media connectivity. Mute and speaker reflect native
confirmation; Connected additionally requires incoming packets accepted by native
playout. No sample duration is displayed.
No account IDs, credentials or call payloads are logged.

The app connects after account initialization and recovery-code acknowledgement.
Incoming calls appear over the current route. Hidden/paused/detached lifecycle
states close the socket and end call UI; resume opens a fresh connection. Other
socket failures require an explicit Connect action and trigger session validation.
No mutation is retried. Auth loss clears call/peer data, and late old-connection
responses cannot restore it. Unknown invite outcomes close the socket so a call
created before a lost acknowledgement cannot remain orphaned.

`make app-check` includes local real-WebSocket transport tests, controller races
and call-screen navigation/accessibility. These do not establish deployed-server
or two-phone acceptance. Test both directions on two accounts after deployment,
including call rejection/cancellation, busy/unavailable peers, logout, lock/sleep
and network loss. Background receiving remains a separate milestone.

From the sibling server checkout, `make signaling-interop` runs the real Go
signaling service with two actual Dart calling clients. Synthetic sessions are
passed through a private temporary fixture; no production credentials or accounts
are involved. The test verifies invite/accept/hangup, reverse-direction rejection,
caller cancellation, unavailable peers and disconnect cleanup. Without that
fixture, `signaling_interop_test.dart` is skipped by the ordinary Flutter suite.
This checks protocol interoperability, not PostgreSQL auth, Nginx or acoustic phone acceptance.

## Native foreground voice

Voice uses the server [media v1 contract](https://github.com/bibekjoshi01/connect-server/blob/8553754/contracts/signaling/media-v1.md).
Update the server and Nginx media WebSocket route before testing the current APK.
It is a trusted WSS relay, not P2P or end-to-end encryption. No TURN, Redis, new
server environment key or migration is needed. TCP can increase latency on poor
networks; do not describe this initial transport as loss-independent UDP media.

`native/include/connect/rtc/audio.hpp` separates codec, packet format, playout
buffering and loss concealment. The current implementation is 8 kHz mono G.711
mu-law, 20 ms frames, constrained RTP v2, sixteen jitter slots and a three-frame
startup target. Missing frames repeat/decay briefly then become silence; late and
duplicate packets are discarded and a stalled sequence is resynchronized. The
codec was exhaustively compared against an independent G.711 reference. JNI uses
registry-owned handles with shared lifetime, never raw pointers from Dart.

Kotlin AudioRecord/AudioTrack provides device I/O and OS voice preprocessing. The
native capture starts only after acceptance and microphone permission; PCM never
crosses Flutter. RTP frames cross the platform channel into bounded media queues.
Mute clears queued capture and encodes silence without changing the RTP clock.
Speaker uses Android communication routing; advanced Bluetooth and background
calling are not implemented. Native audio focus loss/background/Activity teardown
stops capture and releases devices. Stale start/stop operations cannot own a new
call. No audio is recorded to files, logs or the database.

`VoiceController` bounds setup, send/receive queues and incoming-media silence.
Media EOF stops capture immediately and waits at most 500 ms for an authoritative
signaling end snapshot, since the two TCP streams can close in either order. A
real failure closes signaling too, preventing orphan calls or automatic retries.

The optional Go/Dart interop now also sends synthetic encoded voice both ways,
checks mute silence and media cleanup. This exercises actual transports with a
synthetic audio-device adapter; it does not prove Android microphone, acoustic
echo quality or speaker routing. `make native-check`, sanitizer tests, `make
app-check`, `make apk` and Android app lint cover their respective boundaries.
Physical acceptance: two updated phones, separate accounts, both apps foreground;
grant mic access, speak both ways, test mute/speaker, reject/cancel/hang-up, deny
permission, interrupt audio focus, minimize/lock, disconnect/reconnect networks and
repeat calls. Keep initial testing in separate rooms/headphones to assess echo.
