SHELL := /bin/bash
.DEFAULT_GOAL := help
# Quote filesystem checks: GNU Make's wildcard splits paths containing spaces.
FLUTTER ?= $(if $(shell test -x "$(CURDIR)/.tools/flutter/bin/flutter" && echo yes),$(CURDIR)/.tools/flutter/bin/flutter,flutter)
DART ?= $(if $(shell test -x "$(CURDIR)/.tools/flutter/bin/dart" && echo yes),$(CURDIR)/.tools/flutter/bin/dart,dart)
API_BASE_URL ?= https://connect.bibekjoshi01.com.np
ADB ?= $(if $(ANDROID_HOME),$(ANDROID_HOME)/platform-tools/adb,adb)
CLANG_FORMAT ?= clang-format
ROOT_DIR := $(CURDIR)
# Avoid broken incremental installs and Flutter's uninstall-on-failure retry.
export ADB_INSTALL_DEFAULT_INCREMENTAL := false
NATIVE_BUILD_DIR := $(ROOT_DIR)/.build/native
CPP_FILES := $(shell find native/include native/src native/tests -type f \( -name '*.cpp' -o -name '*.hpp' \))

# Use optional local toolchains; retain valid SDK environment overrides.
ifneq ($(shell test -x "$(ROOT_DIR)/.tools/flutter/bin/flutter" && echo yes),)
export PUB_CACHE ?= $(ROOT_DIR)/.cache/pub
endif
ifneq ($(shell test -x "$(ROOT_DIR)/.tools/jdk21/Contents/Home/bin/java" && echo yes),)
export JAVA_HOME ?= $(ROOT_DIR)/.tools/jdk21/Contents/Home
export GRADLE_USER_HOME ?= $(ROOT_DIR)/.cache/gradle
endif
ifneq ($(shell test -x "$(ROOT_DIR)/.tools/android-sdk/platform-tools/adb" && echo yes),)
ifeq ($(shell test -x "$(ANDROID_HOME)/platform-tools/adb" && echo yes),)
export ANDROID_HOME := $(ROOT_DIR)/.tools/android-sdk
endif
endif

.PHONY: help deps run apk release build check app-check android-check privacy-device-test device-qa format app-format native-build native-test native-check native-format native-format-check

help:
	@echo 'Run these commands from the connect-client root:'
	@echo '  make deps          Resolve locked Flutter dependencies'
	@echo '  make run           Run on a device/emulator (optional ARGS="-d DEVICE_ID")'
	@echo '  make apk           Build the Android debug APK'
	@echo '  make release       Build a signed release APK (private Firebase/signing config required)'
	@echo '  make build         Build the native library and debug APK'
	@echo '  make check         Check and test Flutter and native code'
	@echo '  make app-check     Check Dart formatting, analyze and run widget tests'
	@echo '  make android-check Run Android unit tests and app lint'
	@echo '  make privacy-device-test  Test endpoint TLS/Keystore/Opus in Connect QA (no account or microphone)'
	@echo '  make device-qa     Live QA on an isolated Android install (creates a QA account)'
	@echo '  make format        Format Dart and C++ source'
	@echo '  make native-build  Build the portable C++ library'
	@echo '  make native-test   Build and run host C++ tests'
	@echo '  make native-check  Check C++ formatting, build and run host tests'

deps:
	@test -x "$(FLUTTER)" || command -v "$(FLUTTER)" >/dev/null 2>&1 || { \
		echo 'Flutter SDK not found. Install the SDK listed in README.md, or set FLUTTER=/absolute/path/to/flutter/bin/flutter.' >&2; \
		exit 1; \
	}
	cd app && "$(FLUTTER)" pub get --enforce-lockfile

run: deps
	cd app && "$(FLUTTER)" run --dart-define=API_BASE_URL="$(API_BASE_URL)" $(ARGS)

apk: deps
	cd app && "$(FLUTTER)" build apk --debug --no-pub --dart-define=API_BASE_URL="$(API_BASE_URL)"

# Release must let Flutter regenerate the registrant without dev-only plugins.
release: deps
	cd app && "$(FLUTTER)" build apk --release --dart-define=API_BASE_URL="$(API_BASE_URL)"

build: native-build apk

app-check: deps
	cd app && "$(DART)" format --output=none --set-exit-if-changed lib test integration_test
	cd app && "$(FLUTTER)" analyze --no-pub --fatal-infos
	cd app && "$(FLUTTER)" test --no-pub

android-check: deps
	cd app/android && ./gradlew :app:testDebugUnitTest :app:lintDebug --no-daemon --max-workers=2 '-Dorg.gradle.jvmargs=-Xmx2g -XX:MaxMetaspaceSize=1g'

privacy-device-test: deps
	cd app/android && ./gradlew :app:connectedDebugAndroidTest -PconnectQa=true --no-daemon --max-workers=2 '-Dorg.gradle.jvmargs=-Xmx2g -XX:MaxMetaspaceSize=1g'

device-qa: deps
	python3 scripts/device_qa.py --flutter "$(FLUTTER)" --adb "$(ADB)" --device "$(DEVICE)" --api "$(API_BASE_URL)"

check: native-check app-check

app-format:
	cd app && "$(DART)" format lib test integration_test

format: native-format app-format

native-build:
	cmake -S native -B "$(NATIVE_BUILD_DIR)" -DCMAKE_BUILD_TYPE=Debug -DBUILD_TESTING=ON
	cmake --build "$(NATIVE_BUILD_DIR)" --parallel

native-test: native-build
	ctest --test-dir "$(NATIVE_BUILD_DIR)" --output-on-failure -R '^rtc_'

native-format:
	"$(CLANG_FORMAT)" -style=file:native/.clang-format -i $(CPP_FILES)

native-format-check:
	"$(CLANG_FORMAT)" -style=file:native/.clang-format --dry-run --Werror $(CPP_FILES)

native-check: native-format-check native-test
