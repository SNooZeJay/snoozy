---
name: snoozy-ios-build
description: Build and test the Snoozy iOS app from source on macOS. Use when compiling the SwiftUI app, running SnoozyTests or SnoozyUITests, regenerating the Xcode project, or diagnosing xcodebuild failures.
---

# Snoozy iOS Build

The app is XcodeGen-generated. `ios-native/project.yml` is the source of truth; `Snoozy.xcodeproj` is a build product and is not committed.

## Environment

- Requires macOS with Xcode. The Liquid Glass shaders need the iOS 26 SDK, so select Xcode 26 when it is present.
- There is no `package.json`, npm script, Expo CLI, Gradle, or Android target. Do not run `npm`, `npx expo`, or `./gradlew`.
- Targets: app `Snoozy`, unit tests `SnoozyTests`, UI tests `SnoozyUITests`. Schemes share those names.

## Build and test

```bash
cd ios-native
xcodegen generate

SIM_ID=$(xcrun simctl list devices available -j | jq -r '[.devices[][] | select(.name == "iPhone 17")][0].udid')

xcodebuild test \
  -project Snoozy.xcodeproj \
  -scheme Snoozy \
  -sdk iphonesimulator \
  -destination "platform=iOS Simulator,id=$SIM_ID" \
  -derivedDataPath build/TestDerivedData \
  CODE_SIGNING_ALLOWED=NO
```

Unsigned device build, matching the IPA pipeline:

```bash
cd ios-native
xcodebuild -project Snoozy.xcodeproj -scheme Snoozy -configuration Release -sdk iphoneos \
  -derivedDataPath build/DerivedData ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
  AD_HOC_CODE_SIGNING_ALLOWED=YES clean build
```

## Rules

- Never hand-edit `ios-native/Snoozy.xcodeproj` or the generated values in `ios-native/Info.plist`. Change `project.yml` and regenerate.
- Sources under `ios-native/Snoozy/` are picked up automatically by the `sources: - path: Snoozy` entry. New targets and build settings are not.
- `TARGETED_DEVICE_FAMILY` must stay `1`, and the packaged `Info.plist` must report `UIDeviceFamily == [1]`. The IPA workflow fails otherwise.
- Version numbers live in `project.yml` and are duplicated in the `Info.plist` properties block. Bump both only when the user asks.
- This repository is iOS-only. Do not reintroduce the Expo, React Native, or Kotlin Android apps.

## When there is no Mac

Use the `snoozy-ci-verify` skill and dispatch the GitHub Actions workflows instead of building locally.
