# Connect Client

Android VoIP application built with Flutter/Kotlin and our portable C++ audio pipeline.
The Go API lives in [connect-server](https://github.com/bibekjoshi01/connect-server).

Account authentication is connected to **https://connect.bibekjoshi01.com.np**.
Create an account, save its CIDN and recovery codes, then log in with CIDN and
password. Sessions persist securely for up to seven days. Logging in on another
device revokes the previous session.

After login, the app opens to Keypad, with Home and Keypad bottom tabs. Home shows
your username and CIDN; account settings are available from the top-right button.
Foreground call signaling supports inviting, accepting/rejecting, cancelling and
ending calls when the updated backend is deployed. Both apps must be open.
Foreground voice uses native microphone/playback and our C++ G.711/RTP pipeline
through a trusted TLS relay. Grant microphone permission when calling/accepting.
Background incoming calls and ringtone/notification preferences remain unimplemented.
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
Release signing and publishing are not configured.

## Commands

```bash
make help         # List commands
make deps         # Resolve locked Flutter dependencies
make run          # Launch the Android app
make apk          # Build the debug APK
make app-check    # Dart formatting, analyzer and widget tests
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
  lib/               Auth API/session state, screens, local preferences and shared UI
  android/           Kotlin host and Android build configuration
  test/              Flutter widget tests
native/              Portable C++ library, CMake and host tests
docs/development.md  Current behavior, API reference and development notes
Makefile             All development commands
```

## Test together

1. Run `make run`, create an account, and privately save the ten recovery codes.
2. Restart the app: it should restore the session and show the same CIDN.
3. In Settings, rename the username; the CIDN must stay unchanged.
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

For foreground call-control testing, first deploy the signaling backend and the
WebSocket Nginx location in the server deployment notes. Open the app on two
phones with different accounts, dial the other CIDN and test accept/reject, cancel
and end. After both audio paths attach and receive packets, the screen shows Connected.
Test speaking both ways, mute, speaker and hang-up. Native acoustic quality and
physical two-phone acceptance must be checked on devices. Leaving
the app ends signaling; a disconnected call is not automatically retried.
