# Connect Client

Android VoIP application built with Flutter/Kotlin and our portable C++ audio pipeline.
The Go API lives in [connect-server](https://github.com/bibekjoshi01/connect-server).

Account authentication is connected to **https://connect.bibekjoshi01.com.np**.
Create an account, save its CIDN and recovery codes, then log in with CIDN and
password. Sessions persist securely for up to seven days. Logging in on another
device revokes the previous session.

After login, the app opens to the Keypad tab, followed by Recents, Contacts and
Home. Home contains account settings, your CIDN card and Sign out. Recents shows
calls made and received on this phone only.
Contacts save a name and CIDN securely for each account on this phone. Add, edit,
search, delete or call a contact; contact names do not change account usernames.
Contacts are local to this phone and are not synced to the server or other devices.
Call signaling supports inviting, accepting/rejecting, cancelling and ending calls.
Voice uses native Android I/O and our C++ G.711/RTP/jitter/PLC pipeline through a
trusted TLS relay. Brief established-call interruptions have bounded reconnection. Android Telecom and a foreground call service keep an accepted
call running with the screen locked. Incoming calls use Android call notifications
and optional Firebase push; notification permission and deployment configuration
are required. Grant microphone permission when calling/accepting.
TLS protects each leg; this is not end-to-end encryption. No PostgreSQL,
backend credentials or `.env` belongs in this app.

## Setup

Install Flutter **3.47.8** (bundled Dart **3.13.7**), JDK **21** and the Android SDK:
platform **36**, build-tools **36.0.0**, NDK **28.2.13676358**.
Put Flutter/Dart on `PATH` and configure `JAVA_HOME` and `ANDROID_HOME`.
Run `flutter doctor` to verify your setup.
If SDKs are already installed under this checkout's ignored `.tools/` directory,
the Makefile uses them automatically. Valid SDK environment overrides are retained.

For native development, install a C++20 compiler, CMake **3.22+**, CTest and
clang-format **21.1.8**. Python is optional for installing the pinned formatter:

```bash
python3 -m venv .tools/format
.tools/format/bin/python -m pip install -r native/tooling/requirements.txt
```

## Run and build

Run commands from this repository's root with an emulator running or a phone connected:

```bash
make run
make run ARGS="-d DEVICE_ID"  # Choose a device, if needed
make apk
# Optional HTTPS server override (public URL only):
make run API_BASE_URL=https://your-server.example
```

The debug APK is `app/build/app/outputs/flutter-apk/app-debug.apk`.
For incoming push, follow the release configuration below. Debug builds without
Firebase still support calls while the receiving app is open.

## Commands

```bash
make help         # List commands
make deps         # Resolve locked Flutter dependencies
make run          # Launch the Android app
make apk          # Build the debug APK
make app-check    # Dart formatting, analyzer and widget tests
make android-check # Android unit tests and app lint
make device-qa    # Live Android QA in a separate Connect QA install
make native-test  # Build and run portable C++ tests
make check        # Check and test both components
make build        # Build the native library and debug APK
make format       # Format Dart and C++ source
```

If you installed the formatter above, pass its absolute path:

```bash
make native-check CLANG_FORMAT="$PWD/.tools/format/bin/clang-format"
```

## Layout

```text
app/                 Flutter project, assets, Android host and widget tests
  lib/               Auth API/session state, screens and shared UI
  android/           Kotlin host and Android build configuration
  test/              Flutter widget tests
native/              Portable C++ library, CMake and host tests
docs/development.md  Current behavior, API reference and development notes
Makefile             All development commands
```

## Test together

1. Run `make run`, create an account, and privately save the ten recovery codes.
2. Restart the app: it should restore the session and show the same CIDN.
3. In Home, tap your profile card, rename the username; the CIDN must stay unchanged.
4. Log in on a second device. The first signs out on resume, its next account
   request, or the next foreground check (every 30 seconds while online).
5. Test password changes, code replacement, logout and code-only recovery.
   Password changes require login again. Recovery replaces all old codes and
   returns your CIDN without logging you in. Do not post codes/passwords in logs.

`make app-check` runs transport, session-storage, controller and screen tests
against local contract fixtures. It does not modify production accounts.
Device testing is still required for Android secure storage, clipboard protection,
process restart and multiple-device behavior.

For automated live-device checks, connect and unlock one Android device, then run
`make device-qa` (Python 3 required). It creates a dedicated `qa_...` account on
`API_BASE_URL`, installs **Connect QA** separately from your normal app, and runs
account/UI checks followed by a real process-restart check. It restores the phone's
stay-awake setting and revokes the final test session. The test account remains on
the server because there is no account-deletion API. Sanitized logs are kept in
ignored `.build/qa/`. With multiple devices, use `make device-qa DEVICE=DEVICE_ID`.

Read [development notes](docs/development.md) before adding integration or changing
build configuration. [AGENTS.md](AGENTS.md) contains concise coding-agent guidance.

For calling tests, deploy the updated backend and the WebSocket Nginx location.
Use two accounts on two Android phones. Test ring, answer/reject, cancel, hang-up,
mute/speaker, background and locked-screen audio. Then background/swipe away the
receiving app and test notification Answer/Reject. See the acceptance notes in
[development](docs/development.md). Hardware delivery and acoustic quality require
physical testing; host tests cannot establish them.

## Android release configuration

Minimum Android version is **8.0 / API 26**. Register package
`dev.connect.connect_mobile` in the same Firebase project as the backend.
Download the Android `google-services.json` to
`app/android/app/google-services.json`. The build generates Firebase resources from
that file; no server service-account key belongs in the app. Configure the server's
FCM credentials using its deployment guide, then open Home → Notifications &
sounds on each phone and allow notifications/full-screen alerts as appropriate.

Create a signing key once; keep it and its passwords in your private backup:

```bash
mkdir -p "$HOME/.connect-signing"
keytool -genkeypair -v -keystore "$HOME/.connect-signing/connect-upload.jks" \
  -alias connect -keyalg RSA -keysize 3072 -validity 10000
```

Create the ignored file `app/android/key.properties` with your real absolute path
and passwords (Java properties syntax; escape backslashes if present):

```properties
storeFile=/absolute/private/path/connect-upload.jks
storePassword=YOUR_PRIVATE_STORE_PASSWORD
keyAlias=connect
keyPassword=YOUR_PRIVATE_KEY_PASSWORD
```

```bash
make release
```

Output: `app/build/app/outputs/flutter-apk/app-release.apk`. Release builds refuse
to proceed without signing and Firebase files. Install the same signed build on
both phones; keep the signing key for all later updates. A debug install uses a
different signature, so uninstalling it loses its saved device session and requires
login again. Release APKs contain the public API origin and Firebase Android app
configuration; never backend `.env`, service-account JSON, TLS keys or database credentials.

Android Force stop blocks FCM until the app is opened again. Battery restrictions,
Do Not Disturb and notification settings can silence incoming calls. Google Play
publishing, if chosen, also requires its own policy and signing setup.

Incoming call setup is shown in Home → Notifications & sounds. A device is
ready only after its address has been registered with the backend; temporary
registration failures retry with bounded backoff and provide a Retry action.
Delivery diagnostics show fixed local counters only, never account or device tokens.

Outgoing calls show **Calling** until the recipient confirms its notification,
then **Ringing** with ringback. Deploy the updated backend before installing this
version on both phones; foreground call control alone does not prove background delivery.
For background tests, open Connect once, press Home or swipe it from recents, then
lock the phone. **Settings → Force stop** deliberately disables Android delivery
until you open the app again; it is not a supported background-call test.
