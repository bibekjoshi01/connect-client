# Development notes

## Ownership and behavior

`app/lib/auth` owns the v1 HTTP client, session controller, typed account responses
and secure-storage adapter. `app/lib/app` owns navigation and lifecycle polling;
`screens` holds account forms, the tabs, contact pages, the call screen and settings;
`models` holds local preference state, CIDN helpers, the call log, `ConnectStore`
(in-memory contacts and history) and `CallSession` with its `CallDriver` interface;
`ui` contains shared widgets. `ConnectScope` hands the store and session to screens.
`CallDriver` is the calling integration seam: `DemoCallDriver` simulates calls and
`OfflineCallDriver` ends every call as not connected; a real signalling/media driver
can implement the same interface without changing the screens. `native/` is an independent C++20
build/linkage foundation, with no media or Flutter bridge yet.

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

Signed-in navigation has Keypad, Recents, Contacts and Home bottom tabs plus a
settings button. Keypad is the initial tab and retains its input across tab changes;
it suggests saved contacts and offers to save an unknown CIDN. Home displays the real
account username and CIDN, a QR code link and favorite contacts. Recents groups calls
by day with a missed filter, swipe-to-delete with undo and clear. Contacts supports
search, add/rename, favorite, block (hides their calls locally) and delete. A green
bar returns to a call that continues behind other screens; incoming demo calls open
the call screen from anywhere.

Settings → Calling toggles demo calls, simulates an incoming call and resets demo
data. In demo mode calls ring and connect on timers and the call screen menu can act
out busy, no answer, reconnecting, poor connection or the other side hanging up.
Sample contacts use fictional CIDNs. Contacts, history, dialer input, call controls
and notification/sound preferences are local state and reset on restart/logout.
CIDNs throughout the UI are ten-digit strings.
No real calls, sounds, microphone access or notifications are implemented. Native code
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
Calling, audio, notification delivery and keypad tones remain unimplemented.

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
