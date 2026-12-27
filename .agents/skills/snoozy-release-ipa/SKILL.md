---
name: snoozy-release-ipa
description: Ship a Snoozy build to the Sideloadly GitHub Release. Use when cutting a version, producing the unsigned arm64 IPA, updating the v3.4.1 release asset, or changing release versioning in project.yml and the IPA workflow.
---

# Snoozy IPA Release

Snoozy ships as an unsigned arm64 IPA that the user installs on a physical iPhone with Sideloadly. There is no App Store, TestFlight, or code-signing identity in this repository.

## Pipeline

`ios-sideloadly-ipa.yml` does, in order:

1. Install XcodeGen and select `Xcode_26.*`.
2. `xcodegen generate`.
3. Run `SnoozyTests` on an `iPhone 17` simulator.
4. Build `Release` for `iphoneos`, arm64, unsigned.
5. Assemble `Payload/Snoozy.app`: recompile the asset catalog with `actool`, copy the brand logo, the four icon layers, the AppIcon variants, and the bundled TTFs, then assert `UIDeviceFamily == [1]`.
6. Zip to `Snoozy-iOS-Sideloadly.ipa`, upload the `Snoozy-iOS-Sideloadly-IPA` artifact (90 day retention), and upload the IPA to the `v3.4.1` release with `--clobber`.

## Ship it

```bash
gh workflow run ios-sideloadly-ipa.yml --repo SNooZeJay/snoozy \
  --ref <branch> -f publish_release=true
gh run watch <run-id> --repo SNooZeJay/snoozy --exit-status
```

`publish_release=false` builds and uploads the artifact without touching the release. Use it to test a packaging change.

## Version bumps

Three places must agree:

- `ios-native/project.yml`: `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION`, and the `CFBundleShortVersionString` / `CFBundleVersion` entries in the `Info.plist` properties block.
- `.github/workflows/ios-sideloadly-ipa.yml`: the hardcoded `v3.4.1` tag in the `gh release` steps and the release title and notes.
- `docs/IOS_SIDELOADLY.md` and `docs/IOS_PHYSICAL_IPHONE_CHECKLIST.md`, which name the release tag in install instructions.

Do not bump any of them unless the user asks for a new version. Never rename or delete an existing release tag that users already have installed.

## Installation docs

`docs/IOS_SIDELOADLY.md` covers Windows plus Sideloadly steps and the 7-day free-account refresh. `docs/IOS_PHYSICAL_IPHONE_CHECKLIST.md` covers on-device verification: background audio, Lock Screen controls, Files app import, and library rescan.
