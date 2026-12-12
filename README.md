# Connect Client

[![Flutter](https://img.shields.io/badge/Flutter-3.47.8-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Kotlin](https://img.shields.io/badge/Kotlin-Android-7F52FF?logo=kotlin&logoColor=white)](https://kotlinlang.org)
[![C++](https://img.shields.io/badge/C++-20-00599C?logo=cplusplus&logoColor=white)](https://isocpp.org)
[![Platform](https://img.shields.io/badge/Android-8.0%2B-3DDC84?logo=android&logoColor=white)](https://developer.android.com)

Connect is an Android VoIP application built with Flutter, Kotlin, and portable C++20. It provides CIDN-based accounts, local contacts and call history, signaling, and encrypted voice transport.

The Android client works with the Go backend in [connect-server](https://github.com/bibekjoshi01/connect-server). The deployed account API is available at `https://connect.bibekjoshi01.com.np`.

> [!IMPORTANT]
> Host tests and synthetic media tests do not prove a deployed server or real two-phone call quality. Use [device QA](#live-device-qa) and the [physical calling checklist](#calling-acceptance) before release.

## Features

- CIDN account signup and login
- Secure, origin-scoped, seven-day sessions
- Profile updates, password changes, logout, and recovery codes
- Keypad, recents, local contacts, and settings
- CIDN grouping such as `123-456-7890`, while APIs and storage retain ten digits
- Android calling UI, Telecom integration, and foreground call lifetime
- 48 kHz Opus voice, RTP/jitter buffering, and packet-loss concealment
- DTLS-SRTP over UDP and an endpoint-TLS-protected WebSocket fallback
- Firebase incoming-call hints and Android notification controls
- Isolated QA package that does not modify normal app data

## Architecture

```text
app/lib/                 Flutter presentation, auth, calling, contacts, and recents
app/android/             Kotlin host, Android lifecycle, Telecom, Keystore, and FCM
native/                  Portable C++20 audio, codec, RTP, jitter, and PLC code
docs/                    Development behavior and integration notes
scripts/                 Live Android QA tooling
Makefile                 Shared development and validation commands
```

For implementation ownership and current behavior, read [development notes](docs/development.md). The [app shell documentation](docs/frontend-architecture.mmd) describes the frontend structure.

## Prerequisites

| Tool | Required version |
| --- | --- |
| Flutter | 3.47.8 |
| Dart | 3.13.7, bundled with Flutter |
| JDK | 21 |
| Android SDK platforms | 35 and 36 |
| Android build-tools | 36.0.0 |
| Android NDK | 28.2.13676358 |
| CMake | 3.22 or newer |
| C++20 compiler | Required for native code |
| CTest | Required for native tests |
| clang-format | 21.1.8 for native formatting |
| Python 3 | Required for live device QA |

Minimum Android runtime: API 26 / Android 8.0.

Configure `JAVA_HOME`, `ANDROID_HOME`, and Flutter on `PATH`, then verify the environment:

```bash
flutter doctor
```

The Makefile can reuse SDK tools in ignored `.tools/` directories. It does not install SDK packages. If Flutter is elsewhere, override the executable:

```bash
make run FLUTTER="/absolute/path/to/flutter/bin/flutter"
```

Native formatting also supports an isolated pinned tool:

```bash
python3 -m venv .tools/format
.tools/format/bin/python -m pip install -r native/tooling/requirements.txt
make native-check CLANG_FORMAT="$PWD/.tools/format/bin/clang-format"
```

## Quick start

Run commands from the repository root with an Android emulator or connected device:

```bash
make deps
make run
```

Choose a device and override the API origin if needed:

```bash
make run ARGS="-d DEVICE_ID"
make run API_BASE_URL=https://your-server.example
make run API_BASE_URL=http://10.0.2.2:8080
```

Release/profile builds require HTTPS. Debug builds may use localhost or the Android emulator loopback address.

Build a debug APK:

```bash
make apk
```

The output is `app/build/app/outputs/flutter-apk/app-debug.apk`.

## Development commands

```bash
make help              # Show all commands
make deps              # Resolve locked Flutter dependencies
make run               # Launch the app
make apk               # Build a debug APK
make release           # Build a signed release APK
make build             # Build native code and a debug APK
make app-check         # Format-check, analyze, and test Flutter
make android-check     # Android unit tests and lint
make native-build      # Build the portable C++ library
make native-test       # Run host C++ tests
make native-check      # Native formatting, build, and tests
make check             # Run Flutter and native checks
make format            # Format Dart and C++ sources
```

Useful targets:

```bash
make run ARGS="-d DEVICE_ID"
make apk API_BASE_URL=https://your-server.example
make native-check CLANG_FORMAT="/absolute/path/to/clang-format"
```

## Project layout

```text
app/
  lib/
    auth/                 HTTP API, secure sessions, and account lifecycle
    app/                  App navigation and foreground lifecycle
    calling/              Signaling and call controller
    contacts/             Encrypted, account-scoped local contacts
    recents/              Encrypted, phone-local call history
    screens/              Account, keypad, call, and settings UI
    ui/                   Shared widgets and CIDN formatting
  android/                Android application and native bridge
  test/                   Flutter and widget tests
  integration_test/       Host and live Android test flows
native/
  include/connect/        Portable C++ interfaces
  src/                    Audio, codec, RTP, jitter, and loss-concealment code
  tests/                  Native host tests
docs/development.md       Canonical development behavior and protocol notes
```

## Validation

Run the smallest relevant check while developing:

```bash
make app-check
make android-check
make native-check
```

Use `make check` for a complete Flutter and native validation pass.

Flutter tests cover authentication, sessions, contacts, recents, dialing, signaling, call state, media transport, accessibility, and widget behavior. Native tests cover portable audio and RTP behavior. Android unit tests cover platform components and Gradle configuration.

These checks use local fixtures and host processes; they do not establish deployment correctness or physical call quality.

### Live device QA

Connect an unlocked Android device and run:

```bash
make device-qa
```

For a specific device:

```bash
make device-qa DEVICE=DEVICE_ID
```

Device QA creates a dedicated `qa_...` account and installs **Connect QA** as `dev.connect.connect_mobile.qa`. It keeps normal app storage untouched and restores the phone's stay-awake setting after the run. QA diagnostics redact secrets and recovery codes.

The test account remains on the server because the account API does not provide account deletion. Live QA scripts require Python 3 and an authorized device.

### Calling acceptance

Calling needs the matching server signaling and media-v2 deployment. Do not install a new normal-app APK against an old production calling server.

Before release, test on two accounts and two physical Android phones:

- Invite, ring, answer, reject, cancel, and hang up
- Busy/unavailable peers and network loss
- Mute, speaker, duration, and reconnect behavior
- Lock, sleep, background, and foreground use
- Firebase notification Answer/Reject actions
- Battery restrictions and notification settings
- Call-emojis verification over a trusted channel
- Microphone and speaker acoustics

Test notification behavior with the app open, in recents, and while locked. Android **Force stop** deliberately disables incoming delivery until the app is opened again.

## Android release configuration

### 1. Configure Firebase

Register `dev.connect.connect_mobile` in the Firebase project used by the backend. Download `google-services.json` as:

```text
app/android/app/google-services.json
```

Configure the server-side FCM credentials privately. Do not place a Firebase service-account key or server credential in the Android project.

### 2. Create an upload key

Keep the keystore and passwords outside the repository:

```bash
mkdir -p "$HOME/.connect-signing"
keytool -genkeypair -v \
  -keystore "$HOME/.connect-signing/connect-upload.jks" \
  -alias connect \
  -keyalg RSA \
  -keysize 3072 \
  -validity 10000
```

Create the ignored file `app/android/key.properties`:

```properties
storeFile=/absolute/private/path/connect-upload.jks
storePassword=YOUR_PRIVATE_STORE_PASSWORD
keyAlias=connect
keyPassword=YOUR_PRIVATE_KEY_PASSWORD
```

Use one signing key for all later app updates. A debug signature is different from the release signature.

### 3. Build and install

```bash
make release
```

The signed release APK is written to `app/build/app/outputs/flutter-apk/app-release.apk`. Release builds require both signing and Firebase configuration.

Release APKs contain only the public API origin and Firebase Android configuration. Never place backend environment files, database credentials, TLS private keys, or service-account JSON in the APK.

## Security and privacy

- Recovery codes and passwords are never persisted by the client.
- Sessions use Android Keystore-backed, origin-scoped encrypted storage.
- CIDNs remain ten raw digits in account, API, native, contact, and storage models.
- Contacts and recents are local, bounded, and excluded from server synchronization.
- Contact and call data are encrypted and scoped to the API origin and account.
- HTTP and signaling have bounded resources, deadlines, and no automatic mutation retries.
- TLS verification is never disabled.
- Media v2 rejects downgrade to v1 or plaintext transport.
- Endpoint TLS protects media from the relay; the relay does not receive media secrets.
- Push hints never start capture or accept a call; Android notification actions require matching private native state.
- Do not commit tokens, private keys, passwords, signing configuration, audio, or credentials.

## API and protocol

The canonical REST and signaling contracts belong to [connect-server](https://github.com/bibekjoshi01/connect-server). This client follows the pinned account API v1 and signaling v1 documentation noted in [development notes](docs/development.md).

Before changing an API, media protocol, or build contract:

1. Coordinate the server and client changes.
2. Update the documented server revision deliberately.
3. Run host and Android checks.
4. Use two phones for physical signaling and media validation.

## Troubleshooting

| Problem | Check |
| --- | --- |
| Flutter or Dart not found | Install Flutter 3.47.8 or set `FLUTTER` to its `flutter/bin/flutter` executable |
| SDK or Gradle errors | Verify `JAVA_HOME` and `ANDROID_HOME`; run `flutter doctor` |
| Device not detected | Enable USB debugging, unlock the phone, and run `adb devices` |
| HTTP blocked in debug | Use an allowed loopback host or public HTTPS origin |
| No incoming call notification | Verify Firebase configuration, server FCM credentials, notification permissions, and battery settings |
| Calls do not ring in the background | Deploy matching signaling/media v2 and test on a physical device; do not use Force stop |
| Release build refused | Add private signing properties and `google-services.json` |

## Contributing

Keep Flutter code under `app/lib`, Android platform code under `app/android`, and portable C++20 under `native/`. Use the root Makefile for shared checks and preserve pinned dependency/configuration files.

Read [AGENTS.md](AGENTS.md) before making repository-wide changes.
