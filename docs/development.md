# Development notes

## Ownership and behavior

`app/lib/auth` owns the v1 HTTP client, session controller, typed account responses
and secure-storage adapter. `app/lib/app` owns navigation and lifecycle polling;
`screens` holds account forms, the dialer/call screen and settings; `ui` contains shared widgets. `native/` owns the independent C++20 codec, RTP packetization, jitter buffering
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

Signed-in navigation has Keypad, Recents, Contacts and Settings in a floating rounded
bottom bar, with labels below icons and a capsule around the selected item. The bar
reserves its own space so it never covers the keypad's call controls. The shared
Android theme and Recents screen use Telegram-inspired blue accents, native Roboto,
flat list surfaces and regular/medium typography; Connect retains its own identity.
Appearance follows the phone's theme by default. The user's choice (Light, Dark
or Use Device Setting) is saved in Android private app preferences. It loads
before Flutter's first frame and survives
app/process restarts and sign-out. Theme writes are serialized; credentials and
account data do not enter this preference store.
The Settings footer reads the installed Android package version and build number
through `connect/app_info`; it does not use a copied app or native engine version.
Keypad opens by default and retains its input across tab changes. Tap the CIDN
to position the cursor or select digits. The keypad edits at the cursor without
opening the keyboard. Paste CIDN replaces the number on an explicit tap.
Choose Contact searches saved Connect contacts by name or CIDN and fills the
number without starting a call; Call still requires a separate tap. These
shortcuts replace the unused star/hash positions, with zero in the center.
The numeric keypad fits the viewport without
scrolling and places its controls beside the keys in landscape. Recents lists calls
made and received on this phone
(`app/lib/recents`: encrypted, origin/account scoped, at most 200, never uploaded).
Consecutive calls to the same CIDN share a row with a count. Another
caller starts a separate group, including when search or filters hide that caller.
Tapping a recent call asks for confirmation before dialing. Long-pressing an entry
starts multiple selection; confirmed deletion saves the remaining history before
updating the list and is serialized with newly finished calls.
Settings contains account and preference actions; its CIDN card opens My CIDN with the real username
and CIDN. Contacts support add/edit/delete via a contact page, search by name/CIDN and calling. `app/lib/contacts` stores up to
1,000 contacts securely, scoped to API origin and account ID, with no device-address-book
permission or server sync. Failed reads block writes; failed writes preserve saved
data. Local contact names are separate from server usernames; in-app call screens
show both when available. Favorites and blocking are not implemented.
Dialer input stays in memory and resets on restart/logout. Android owns notification
settings. Call controls use the signaling server. CIDNs display as `123-456-7890`;
input/copy/paste supports grouping, while API and storage values keep ten raw digits.
Microphone capture/playback requires explicit local call acceptance and permission. Android Telecom and a foreground call service keep established calls alive while locked/backgrounded. Incoming call notifications use expiring FCM hints. Native code
must remain independent of account storage. Retain the bundled Inter font license.

## Server contract and configuration

Canonical contracts live in `connect-server`; do not duplicate a master schema.
This integration adopts account API **v1**, document version **1.0.0**, at revision
`c4b55ac`:

- [Accounts API](https://github.com/bibekjoshi01/connect-server/blob/c4b55ac/contracts/rest/accounts-v1.openapi.yaml)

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
machine-specific SDK paths. Never commit signing credentials. Release signing and Firebase configuration are supplied privately as described in README. Publishing is a separate deployment choice.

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
Keypad/Recents/Contacts/Home navigation, clipboard input, local settings, username changes, logout,
recovery/replay, password changes and independent-client session replacement.
It verifies actual encrypted preferences and restores the same token after an
explicit Android process stop. Offline startup uses an unreachable local test
endpoint; expiry uses an injected future clock without changing the phone clock.
Those checks establish client behavior, not seven days of elapsed production time.
The auth-only device suite deliberately disables signaling and never calls
another account. The auth-only QA package omits Firebase; it does not verify incoming call delivery. Keypad tones are not implemented.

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

## Call control

`app/lib/calling` owns native Dart WebSocket transport, typed snapshots and a
session-bound controller; `CallScreen` replaces the old sample controls. This uses
the canonical [signaling v1 contract](https://github.com/bibekjoshi01/connect-server/blob/c4b55ac/contracts/signaling/v1.md).
The backend and Nginx WebSocket location must be deployed before phone testing;
the public origin alone does not establish that signaling is deployed.

Tokens travel only in the Authorization header. Verified TLS/origin policy is
shared with auth; redirects/compression are disabled. Socket messages are limited
to 4 KiB, commands to 1 KiB, connection/ready/command waits to ten seconds each.
Call state comes from versioned server events. Acceptance is distinct from media connectivity. Mute and speaker reflect native
confirmation; Connected additionally requires incoming packets accepted by native
playout. Duration starts when real audio becomes active.
No account IDs, credentials or call payloads are logged.

Calling means an invitation is awaiting device confirmation. Ringing and outgoing
ringback require the server's `alerted=true` snapshot; old servers stay unconfirmed.
The client opts in with `X-Connect-Call-Alerts: 1` so old clients keep their schema.
Android posts the incoming notification before sending the short-lived callee-only
receipt. The synchronous native callback request uses pinned OkHttp 4.12.1 (the
maintained security release compatible with compile SDK 36), verified TLS, no
redirects/retries and a three-second total deadline. It carries no account session
and cannot answer/start audio. Late rejected hints cancel only unverified alerts.
Calling, ringback, cancellation, hang-up and no-answer cues follow Media volume.
Ringback uses transient audio focus until Telecom owns focus. Acceptance, hang-up
and permanent focus loss release the tone. Transient focus loss pauses it.
Local receipt counters and server pipeline counters separate presentation from
Firebase acceptance; physical background/lock-screen delivery still needs testing.

The app connects after account initialization and recovery-code acknowledgement.
Ordinary signaling setup shows progress on the keypad's Call button rather than
a page-wide banner. Contacts and recents remain browsable; attempts to call while
connecting show feedback without sending or queuing an invitation. Connection
failures retain an explicit Connect action. The session still must be verified
before the signed-in shell opens.
Incoming calls appear over the current route. Idle sockets close on pause, while a live call retains the cached Flutter engine under an Android foreground service. Resume verifies the session and reconnects idle signaling.
No mutation is retried. Auth loss clears call/peer data, and late old-connection
responses cannot restore it. Unknown invite outcomes close the socket so a call
created before a lost acknowledgement cannot remain orphaned.

`make app-check` includes local real-WebSocket transport tests, controller races
and call-screen navigation/accessibility. These do not establish deployed-server
or two-phone acceptance. Test both directions on two accounts after deployment,
including call rejection/cancellation, busy/unavailable peers, logout, lock/sleep
and network loss. Push delivery requires Firebase deployment configuration and physical acceptance.

From the sibling server checkout, `make signaling-interop` runs the real Go
signaling service with two actual Dart calling clients. Synthetic sessions are
passed through a private temporary fixture; no production credentials or accounts
are involved. The test verifies invite/accept/hangup, reverse-direction rejection,
caller cancellation, unavailable peers and disconnect cleanup. Without that
fixture, `signaling_interop_test.dart` is skipped by the ordinary Flutter suite.
This checks protocol interoperability, not PostgreSQL auth, Nginx or acoustic phone acceptance.

## Native voice

Voice uses the coordinated server [endpoint-encrypted media v2 contract](../../connect-server/contracts/signaling/media-e2ee-v2.md).
Deploy the server with migration 3 before upgrading both phones. The media
subprotocol is `connect.media.e2ee.v2`; no v1 or plaintext downgrade is allowed.
Accounts/signaling remain v1. The relay forwards a standard mutually authenticated
endpoint TLS stream inside WSS. It never terminates that inner connection or
receives its media secrets. Interactive clients use that same protected stream
to exchange ICE descriptions and short-lived DTLS certificates. Pion ICE tries
UDP host, STUN and TURN candidates. Pion DTLS authenticates the exact peer
certificate from the inner TLS exchange, negotiates AEAD AES-128-GCM SRTP and
exports session keys per RFC 5764. The WebSocket continues carrying encrypted
control, liveness and fallback RTP. WebSocket audio runs during ICE and resumes
if the UDP path cannot deliver audio. Transient UDP loss leaves the existing
datagram path alive and probing so traffic can return when the path recovers.
An authenticated round-trip measurement expires after three seconds. No
plaintext transport is offered.

Android Keystore owns origin/account-scoped P-256 signing keys. EndpointTls uses
platform TLS 1.3, or TLS 1.2 with ECDHE-ECDSA/AES-GCM on older Android versions,
with a fresh SSLContext per media connection. A protected application binding
checks origin, call UUID, reversed CIDNs and codec before starting capture.
Android 12+ TLS 1.3 connections use the first four bytes of the RFC 9266
`tls-exporter` channel binding for four emojis, with the fixed 256-symbol
alphabet. The calls screen shows them as soon as audio connects, with names
available to screen readers. Both endpoints compute them locally. Callers can
compare them and end the call if they differ. Every new TLS connection derives
a fresh code, including during recovery. These display bytes are separate
from the media keys and are never sent by signaling, stored or logged. The
connection stays encrypted if the exporter is unavailable. Reinstallation or
switching phones creates a new signing key and needs no device approval. There
is no server key escrow.

`native/include/connect/rtc/opus_audio.hpp` supplies 48 kHz mono Opus at 960
samples per 20 ms. Android 10 and newer negotiate the interactive profile through ALPN inside
endpoint TLS. Audio stays on the WebSocket relay while ICE and DTLS establish
the UDP path and an authenticated SRTCP probe proves a round trip. The encoder
starts at 32 kbps and adapts between 16 and 40 kbps using receiver loss and
measured delay growth on the active path. Jitter holds rate increases and
adjusts the playout buffer. The delay baseline resets when the path changes.
The encoder uses Opus in-band FEC and rates of 16, 24, 32 and 40 kbps to fill
the existing 40, 60, 80 and 100-byte buckets. The jitter buffer uses smoothed
in-order arrival variation and delay spikes to adjust its 40–160 ms target.
It reorders UDP arrivals and adjusts playout on either route using waveform-matched
crossfades in quiet or periodic audio. Corrections span at most 10 ms and are
spaced at least five frames apart. If the buffer empties after three consecutive
missing frames, it pauses playout and refills from the first new packet. Older
peers use their negotiated adaptive or compatible profile. G.711 is a host-tested
reference.

Call quality measurements are kept in memory for optional reporting. RTT is
measured over the media path using SRTCP or an encrypted WebSocket echo. Loss
counts audio deadlines missed before FEC. Jitter uses the RTP interarrival estimator.
The MOS estimate uses RTT/2, playout target, packetization time and losses left
after FEC in a simplified E-model calculation. Calls without a measurement
leave the corresponding value unavailable. The optional report in Privacy &
Device sends only coarse measurements and connection categories over HTTPS
with no account credential. It defaults to off.

Android builds require Go 1.26.12 for the Pion transport library. Third-party
notices are packaged in the app. Run `go -C native/udp test -race ./...` for
host ICE/DTLS-SRTP and RTT tests, and `make privacy-device-test` for Android.
Opus 1.6.1 is fetched with the upstream SHA-256 pin; its BSD license is bundled in
`app/assets/licenses`. PCM and plaintext Opus/RTP never cross Flutter. Kotlin owns
AudioRecord/AudioTrack and endpoint TLS; Dart transports ciphertext plus public
call emojis. Dart acknowledges each outbound chunk after its WebSocket write,
so a congested sender can skip RTP frames ahead of encryption and preserve
room for TLS control messages. The relay reader pauses WebSocket delivery
while native code processes a chunk, so short bursts drain in TLS order.
Sustained read/write stalls still use bounded recovery for the same call.
Native mute changes future capture frames.

The server keeps no audio, media keys, contacts, local call history or AI data.
Push hints no longer carry caller names/CIDNs; authenticated signaling supplies
those details after a generic incoming alert. Revocation deletes push addresses
transactionally. Migration 3 stops generating unused session device UUIDs using a
reversible constant default without deleting existing values. The server still
sees account relationships, connection IPs, timing and traffic volume. TLS 1.2
may reveal endpoint public certificates in its handshake. Do not claim anonymity,
verified human speech or protection against compromised/recording endpoints.

`VoiceController` bounds setup, send queues, native receives and incoming-media silence.
With a matching server and two clients that advertise media continuity, an
isolated signaling outage keeps the existing authenticated media session alive
during bounded signaling recovery. Audio controls remain available. A two-second
gap in accepted audio can show Reconnecting while the media session stays open.
Fresh audio restores Connected on that session. A gap of at least five seconds
triggers media recovery.
Media transport failure stops capture and waits at most 500 ms for an authoritative
signaling end snapshot, since the two TCP streams can close in either order. An established call can then use a bounded eight-second recovery window. Fresh
signaling must confirm the same reserved call, and fresh endpoint TLS plus RTP must be native-accepted
before Connected returns. Audio resources stop during interruption; local consent,
ID and mute/speaker choices are preserved only within this process/session. Three
backoff attempts are allowed, with no invite/accept/hang-up retries. Timeout,
auth change or user hang-up cancels recovery; no process-death auto-answer exists.

The optional Go/Dart interop now also sends synthetic encoded voice both ways,
checks mute silence and media cleanup. This exercises actual transports with a
synthetic audio-device adapter; it does not prove Android microphone, acoustic
echo quality or speaker routing. `make native-check`, sanitizer tests, `make
app-check`, `make apk` and Android app lint cover their respective boundaries.
Physical acceptance: two updated phones, separate accounts;
grant mic access, speak both ways, test mute/speaker, reject/cancel/hang-up, deny
permission, interrupt audio focus, minimize/lock, disconnect/reconnect networks and
repeat calls. Keep initial testing in separate rooms/headphones to assess echo.

## Android incoming calls and lifecycle

`CallSystem` hosts AndroidX Core-Telecom 1.0.0, CallStyle notifications and route
flows in `OngoingCallService`. The cached Flutter engine outlives the Activity only
as process memory; no call or microphone automatically resumes after process death.
A foreground microphone service starts only after local consent and native Telecom
activation. Wake locks are bounded; proximity screen-off applies only to earpiece
calls. Native packets require acknowledged delivery, so a stalled Dart isolate
cannot keep capture running indefinitely.

Firebase Messaging 26.0.2 delivers data-only high-priority hints with a 30-second
expiry. `IncomingPushService` presents an alert. On an unlocked phone it can
briefly look up the pending invite to label the alert with the local contact name
or username. A notification action needs its private per-call
native nonce and a matching live authenticated snapshot. A revoked/replaced session
cannot adopt an older pending call. Token registration is idempotent, bounded,
generation-bound and cancelled on logout/disposal. Late end hints only cancel
unverified notifications, never a verified call. Notification nonces are not
account credentials. OS Force stop and manufacturer battery rules remain limits.
Call Setup offers Android controls for call notifications, microphone access,
full-screen lock-screen alerts and app battery settings. The lock-screen permission
is optional. A standard notification offers Answer and Decline when full-screen
alerts are unavailable. An incoming alert remains actionable while the app restores
signaling and waits for the authenticated invite.

Notification Answer is retained across Activity resume and signaling reconnect
until a matching call snapshot arrives on the current authenticated connection.
An old locally disconnected snapshot, or the socket's Ready event alone, cannot
consume that consent. Native and Dart action handoffs prioritize End/failure over
Answer and Answer over content/full-screen Open, so opening the UI cannot erase
an Answer tap. Microphone permission and authoritative server acceptance remain
required. A genuine newer terminal snapshot cancels the pending action; changing
accounts or revoking the session also discards it. No call mutation is retried.

The release build reads ignored `app/android/app/google-services.json` and
`app/android/key.properties`; it refuses missing deployment configuration. The
server service-account key never belongs here. Debug without Firebase supports
foreground receiving only. Settings → Notifications & Sounds opens real Android controls;
no preview notification toggles are retained.

References reviewed for architecture (no upstream calling code copied):
[Android Telecom and samples](https://developer.android.com/develop/connectivity/telecom/voip-app/telecom),
[Baresip audio pipeline](https://github.com/baresip/baresip/blob/main/src/audio.c),
[Linphone Android lifecycle](https://github.com/BelledonneCommunications/linphone-android),
[FCM Android delivery](https://firebase.google.com/docs/cloud-messaging/android/receive).

Real Go/Dart interoperability tests also interrupt both media and signaling sockets,
verify that the call ID and mute/speaker choices survive, require fresh incoming
media before Connected, then check normal hang-up. These tests do not simulate
radio handover, actual phone hardware or FCM delivery; verify those on two devices.

Only a server-verified live call may enable Android display-over-lock-screen flags;
push alone cannot expose account/recovery screens over the keyguard. Ending a call
clears those flags. Authenticated idle signaling cancels stale unverified hints.
Native hang-up, setup expiry and audio failure also release the service/wake locks
without waiting for Dart; call-end races invalidate pending capture generations.

Local End/Reject/Cancel invalidates capture consent and stops native audio immediately;
Ending call waits only for server confirmation. An unknown command outcome closes
the transport instead of replaying a mutation. Native notification hang-up works
without waiting for Dart to respond. Normal call ending is distinct from native
failure, so it cannot accidentally trigger recovery or an audio error.

## Background receiving reliability

FCM notification presentation completes inside the messaging callback's lifetime.
A bounded native handoff waits for the main-thread notification task; timeout
cancels queued work. Caller lookup is scoped to the same authenticated ringing
invite and closes its temporary background socket. Locked phones and expired
lookups use a generic alert. Fixed local outcome counters distinguish displayed,
expired, blocked and failed presentation without retaining payloads or identities.
`make android-check` runs callback lifetime, timeout and failure tests plus app lint.

Push registration serializes writes across address rotation, retries idempotent
registration failures with bounded backoff (at most five automatic attempts), and
cancels retries on logout/disposal. Readiness reflects successful backend
registration, rather than only the presence of Firebase build resources. Explicit
Retry can restart failed setup. Token changes still revalidate the session; no
credential mutation or call-control mutation is retried.

Android's stopped state after Settings → Force stop intentionally blocks delivery
until user interaction reopens the app. Provider-accepted push counters are not a
handset-delivery receipt. Test ordinary background/locked-screen operation separately.
References: [FCM callback lifecycle](https://firebase.google.com/docs/cloud-messaging/android-message-priority),
[Android stopped state](https://developer.android.com/about/versions/15/behavior-changes-all).

## Privacy verification commands

`make privacy-device-test` runs Android Keystore + mutual TLS + actual JNI/Opus
round-trip tests in the isolated `.qa` package, without accounts, microphone,
speakers or normal-app data. Test data uses random scopes and removes only its
own keys. Host TLS tests reject tampering, replay and mismatched call bindings,
and allow a new device signing key to establish a fresh encrypted connection. Native tests cover fixed-size mute within each bitrate, timestamp
wrap, loss recovery, adaptive rate changes and full-band audio. Go tests additionally
run a real mutual TLS connection through both authenticated opaque relay sockets.
Go/Dart orchestration interop uses synthetic audio adapters and does not replace
Android TLS or physical acoustic tests. These are implementation checks, not an
independent cryptographic review or two-phone background/acoustic acceptance.
The experimental speech detector analyzes decrypted incoming audio locally when
enabled in Privacy & Device. See the [speech detection integration and evaluation
plan](speech-spoof-detection.md).

Run `ORG_GRADLE_PROJECT_connectQaMinify=true make privacy-device-test` to exercise
the packaged speech model on Android with R8 enabled. The app's
`proguard-rules.pro` keeps the ONNX Runtime classes that JNI looks up by name.
